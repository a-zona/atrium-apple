import Testing
import Foundation
@testable import Atrium

// Serialized: the Task 8 refreshLoadedState tests assert against the
// process-wide LlamaEngine context cache and the shared ModelLoadCoordinator,
// which parallel suites also mutate (same reasoning as LlamaEngineTests and
// ModelLoadCoordinatorTests, review I-6).
@MainActor
@Suite(.serialized)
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
                         sha256: payloadSHA),
            // STT fixture (final review I-1): must surface in sttEntries only,
            // never in the LLM catalogEntries. Values mirror the real
            // whisper-base catalog entry's shape.
            CatalogEntry(id: "whisper-base", name: "Whisper Base (multilingual)", family: "Whisper",
                         kind: .speechToText, repoID: "ggerganov/whisper.cpp", revision: "r1",
                         filename: "ggml-base.bin", sizeBytes: 147_951_465, quantization: "fp16",
                         contextLength: 0, estimatedKVBytes: 0, license: "MIT",
                         sha256: payloadSHA)
        ])
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakePlentySpace())
        let vm = ModelLibraryViewModel(catalog: catalog, registry: registry,
                                       downloadManager: manager,
                                       profile: DeviceProfile(totalRAMBytes: 4_000_000_000,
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

    // Final review I-1: the LLM catalog section must not render STT entries
    // (FitGrader would grade whisper models against chat RAM and contradict
    // the "STT models are ungraded by design" intent). Separate @Test so the
    // sort test above keeps its single concern; the shared makeVM fixture now
    // carries one whisper entry.
    @Test func catalogEntriesExcludesSTTModels() throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let llmIDs = vm.catalogEntries.map(\.id)
        #expect(llmIDs == ["small", "huge"]) // LLM fixtures present, STT absent
        #expect(vm.sttEntries.map(\.id) == ["whisper-base"]) // STT surfaces in its own section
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

    private static let validBYOURL = "bartowski/SmolLM2-135M-Instruct-GGUF/SmolLM2-135M-Instruct-Q4_K_M.gguf"

    @Test func byoDuplicateInFlightIsIgnored() async throws {
        let transport = FakeCountingTransport()
        let (vm, _, dir) = try makeVM(transport: transport)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.addBYO(urlString: Self.validBYOURL) == true)
        let firstTask = vm.tasks.values.first!
        // Second add in the SAME main-actor turn: the first task is still
        // .queued (non-terminal), so the duplicate must be ignored — mirroring
        // startDownload's in-flight guard.
        #expect(vm.addBYO(urlString: Self.validBYOURL) == false)
        #expect(vm.tasks.count == 1)
        #expect(vm.tasks[firstTask.id] === firstTask) // not replaced by a second task
        for _ in 0..<200 {
            if vm.tasks[firstTask.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.tasks[firstTask.id]?.state == .completed)
        #expect(transport.runCount == 1) // the duplicate never started a second download
    }

    @Test func byoReAddAfterCompletionStartsFreshDownload() async throws {
        let transport = FakeCountingTransport()
        let (vm, _, dir) = try makeVM(transport: transport)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.addBYO(urlString: Self.validBYOURL) == true)
        let firstTask = vm.tasks.values.first!
        for _ in 0..<200 {
            if vm.tasks[firstTask.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.tasks[firstTask.id]?.state == .completed)
        // Terminal-state re-add is NOT swallowed: like startDownload's
        // re-download, a fresh task replaces the completed one and runs again.
        #expect(vm.addBYO(urlString: Self.validBYOURL) == true)
        let secondTask = vm.tasks[firstTask.id]!
        #expect(secondTask !== firstTask)
        for _ in 0..<200 {
            if vm.tasks[firstTask.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.tasks[firstTask.id]?.state == .completed)
        #expect(transport.runCount == 2)
    }

    @Test func byoMalformedURLSetsErrorAndNoTask() async throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.addBYO(urlString: "not a url") == false)
        #expect(vm.byoError != nil)
        #expect(vm.tasks.isEmpty)
    }

    @Test func byoSuccessClearsError() async throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Seed the rejection feedback, then accept a valid URL.
        #expect(vm.addBYO(urlString: "not a url") == false)
        #expect(vm.byoError != nil)
        #expect(vm.addBYO(urlString: Self.validBYOURL) == true)
        #expect(vm.byoError == nil)
        #expect(vm.tasks.count == 1)
        vm.cancelDownload(id: vm.tasks.keys.first ?? "none")
    }

    private func model(id: String, localPath: String) -> InstalledModel {
        InstalledModel(id: id, displayName: id, repoID: "a/b", revision: "r",
                       filename: "m.gguf", sizeBytes: 100, localPath: localPath,
                       installedAt: .now, source: "catalog", catalogID: id,
                       contextLength: 4096)
    }

    /// #19 / review I-1: the loaded model is matched by its constructed file path
    /// (in-memory, no per-render registry re-read); nil loadedPath = nothing loaded.
    @Test func isModelLoadedMatchesByConstructedPath() {
        let dir = URL(fileURLWithPath: "/models")
        let m = model(id: "m1", localPath: "models/m1/m.gguf")
        let expected = dir.appendingPathComponent("models/m1/m.gguf").path
        #expect(ModelLibraryViewModel.isModelLoaded(m, modelsDirectory: dir, loadedPath: expected))
        #expect(!ModelLibraryViewModel.isModelLoaded(m, modelsDirectory: dir,
                                                     loadedPath: dir.appendingPathComponent("models/m2/m.gguf").path))
        #expect(!ModelLibraryViewModel.isModelLoaded(m, modelsDirectory: dir, loadedPath: nil))
    }

    // MARK: - Live loaded-state refresh (Task 8, issue #35)
    //
    // refreshLoadedState() re-derives loadedModelID from the engine's loaded
    // path without re-reading the registry; the library view calls it on every
    // ModelLoadCoordinator state change so the Loaded capsule and the Unload
    // menu item react while the sheet is open.

    @Test func refreshLoadedStateClearsLoadedIDAfterContextReset() throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        LlamaEngine.resetContextCache()
        vm.refreshLoadedState()
        #expect(vm.loadedModelID == nil)
    }

    // Env-gated like LlamaEngineTests: needs the real ATRIUM_TEST_MODEL file
    // for a genuine load through the shared coordinator.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func refreshLoadedStatePicksUpLoadedModelID() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        // Hardlink the real weights into a fresh temp registry layout instead
        // of copying gigabytes: loadedModelID matching is a STRING comparison
        // (modelsDirectory + localPath), so the loaded path must be the link's.
        // The hardlink keeps every side effect inside a temp directory — no
        // registry.json written next to the real model. (Requires the model to
        // live on the same volume as the temp directory.)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let gatedDir = dir.appendingPathComponent("models/gated", isDirectory: true)
        try FileManager.default.createDirectory(at: gatedDir, withIntermediateDirectories: true)
        let linkURL = gatedDir.appendingPathComponent("m.gguf")
        do {
            try FileManager.default.linkItem(atPath: path, toPath: linkURL.path)
        } catch {
            Issue.record("hardlink failed (\(error.localizedDescription)): ATRIUM_TEST_MODEL must live on the same volume as the temp directory")
            return
        }
        defer { try? FileManager.default.removeItem(at: dir) }
        defer { ModelLoadCoordinator.shared.unload() }
        let registry = ModelRegistry(modelsDirectory: dir)
        try registry.register(model(id: "gated", localPath: "models/gated/m.gguf"))
        // Built while nothing matching is resident: the VM's own init snapshot
        // must start at nil, so the expect below proves refreshLoadedState() —
        // not construction — did the work.
        let vm = ModelLibraryViewModel(
            catalog: Catalog(version: 1, updatedAt: "2026-12-18T00:00:00+00:00", models: []),
            registry: registry,
            downloadManager: DownloadManager(registry: registry, transport: FakeOKTransport(),
                                             fileSpaceProbe: FakePlentySpace()),
            profile: DeviceProfile(totalRAMBytes: 4_000_000_000, chipName: "test", isSimulator: false))
        #expect(vm.loadedModelID == nil)
        let engine = LlamaEngine(displayName: "Gated", modelURL: linkURL,
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7,
                                 modelID: "gated")
        // Load through the shared coordinator exactly like the app does; the
        // engine's modelURL is the link, so LlamaEngine.loadedModelPath is the
        // path the registry entry above matches.
        _ = try await ModelLoadCoordinator.shared.ensureLoaded(for: engine)
        #expect(LlamaEngine.loadedModelPath == linkURL.path)
        vm.refreshLoadedState()
        #expect(vm.loadedModelID == "gated")
    }
}

// Shared fakes (also usable by other suites — keep private-per-file to avoid collisions)
private struct FakeOKTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
        try Data("modelbytes".utf8).write(to: destination)
    }
}

// Counts transport runs so the BYO duplicate-guard tests can prove exactly
// one (or two) downloads started. `final class` + runCount mirrors
// DownloadManagerTests' FakeTransport: reference semantics across the
// manager's copy; @unchecked Sendable because runCount is only touched
// sequentially (tests await task completion before reading it).
private final class FakeCountingTransport: DownloadTransacting, @unchecked Sendable {
    var runCount = 0
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        runCount += 1
        progress(1.0)
        try Data("modelbytes".utf8).write(to: destination)
    }
}

private struct FakePlentySpace: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? { 100_000_000_000 }
}
