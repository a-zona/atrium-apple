import Testing
import Foundation
@testable import Atrium

@MainActor
struct ModelLibraryViewModelTests {
    private func makeVM(transport: any DownloadTransacting = FakeOKTransport()) throws -> (ModelLibraryViewModel, ModelRegistry, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        // FakeOKTransport writes Data("modelbytes"); the catalog fixtures must
        // carry that file's REAL sha256 or checksum verification fails the tests.
        let payload = dir.appendingPathComponent("payload-input")
        try Data("modelbytes".utf8).write(to: payload)
        let payloadSHA = try FileChecksum.sha256(of: payload)
        try FileManager.default.removeItem(at: payload)
        let catalog = Catalog(version: 1, updatedAt: "2026-12-12T00:00:00+00:00", models: [
            CatalogEntry(id: "small", name: "Small", family: "F", kind: .languageModel,
                         repoID: "a/small", revision: "r1",
                         filename: "s.gguf", sizeBytes: 100_000_000, quantization: "Q4_K_M",
                         contextLength: 4096, estimatedKVBytes: 50_000_000, license: "MIT",
                         sha256: payloadSHA),
            CatalogEntry(id: "huge", name: "Huge", family: "F", kind: .languageModel,
                         repoID: "a/huge", revision: "r2",
                         filename: "h.gguf", sizeBytes: 8_000_000_000, quantization: "Q4_K_M",
                         contextLength: 4096, estimatedKVBytes: 900_000_000, license: "MIT",
                         sha256: payloadSHA)
        ])
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakePlentySpace())
        let vm = ModelLibraryViewModel(catalog: catalog, registry: registry,
                                       downloadManager: manager,
                                       profile: DeviceProfile(availableRAMBytes: 4_000_000_000,
                                                              chipName: "test", isSimulator: false))
        return (vm, registry, dir)
    }

    @Test func catalogSortsByFitThenSize() throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        // great (small) must precede notRecommended (huge)
        let ids = vm.catalogEntries.map(\.id)
        #expect(ids == ["small", "huge"])
    }

    @Test func downloadLifecycleUpdatesTasksAndRegistry() async throws {
        let (vm, registry, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = vm.catalog.models[0]
        vm.startDownload(entry)
        // Drive the async manager to completion. Wait for BOTH task completion
        // and the follow-up refresh() that repopulates `installed` — the poll
        // can otherwise exit between the two, flaking totalInstalledBytes.
        for _ in 0..<200 {
            if vm.tasks[entry.id]?.state == .completed && !vm.installed.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.tasks[entry.id]?.state == .completed)
        #expect(registry.contains(id: entry.id))
        #expect(vm.totalInstalledBytes > 0)
    }

    @Test func deleteRemovesFromRegistryAndList() async throws {
        let (vm, registry, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = vm.catalog.models[0]
        vm.startDownload(entry)
        for _ in 0..<200 {
            if vm.tasks[entry.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let installed = try registry.list().first!
        vm.delete(installed)
        #expect(vm.installed.isEmpty)
        #expect(try registry.list().isEmpty)
    }

    @Test func addBYORejectsGarbageAndAcceptsValidURL() async throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.addBYO(urlString: "not a url") == false)
        #expect(vm.addBYO(urlString: "https://example.com/x.gguf") == false)
        #expect(vm.addBYO(urlString: "bartowski/SmolLM2-135M-Instruct-GGUF/SmolLM2-135M-Instruct-Q4_K_M.gguf") == true)
        // BYO download started (task exists); let it finish or cancel — either is fine
        vm.cancelDownload(id: vm.tasks.keys.first ?? "none")
    }
}

// Shared fakes (also usable by other suites — keep private-per-file to avoid collisions)
private struct FakeOKTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
        try Data("modelbytes".utf8).write(to: destination)
    }
}

private struct FakePlentySpace: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? { 100_000_000_000 }
}
