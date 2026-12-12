import Testing
import Foundation
import Observation
@testable import Atrium

// NOTE: `final class`, not the brief's `struct`: the fake must observe runCount
// mutations across the manager's copy (reference semantics), and a struct's
// non-mutating protocol method cannot mutate `runCount` anyway.
// `@unchecked Sendable`: runCount is only touched sequentially (tests await
// manager.start before reading it).
private final class FakeTransport: DownloadTransacting, @unchecked Sendable {
    enum Behavior { case success, fail(DownloadError), resumeThenSuccess }
    let behavior: Behavior
    var runCount = 0
    init(behavior: Behavior) { self.behavior = behavior }
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        runCount += 1
        switch behavior {
        case .fail(let error): throw error
        case .success, .resumeThenSuccess:
            // `if case`, not `==`: Behavior can't be Equatable because
            // DownloadError.network carries a non-Equatable Error.
            if case .resumeThenSuccess = behavior, runCount == 1 {
                throw DownloadError.network(URLError(.timedOut))
            }
            progress(0.5); progress(1.0)
            try Data("modelbytes".utf8).write(to: destination)
        }
    }
}

private struct FakeSpace: FileSpaceProviding {
    let available: Int64?
    func availableBytes(for url: URL) -> Int64? { available }
}

@MainActor
struct DownloadManagerTests {
    // Caller-supplied registration metadata (Step 7 note 3): everything except
    // id/sizeBytes/localPath/installedAt, which the manager fills at registration.
    private func sampleModel(id: String) -> InstalledModel {
        InstalledModel(id: id, displayName: "M", repoID: "a/b", revision: "r",
                       filename: "m.gguf", sizeBytes: 0, localPath: "",
                       installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096)
    }

    private func descriptor(dir: URL, id: String = "d1", sha: String? = nil,
                            model: InstalledModel? = nil) -> DownloadDescriptor {
        DownloadDescriptor(id: id,
                           sourceURL: URL(string: "https://huggingface.co/a/b/resolve/r/m.gguf")!,
                           destinationURL: dir.appendingPathComponent("models/\(id)/m.gguf"),
                           expectedSHA256: sha,
                           requiredFreeBytes: 1_000,
                           model: model ?? sampleModel(id: id))
    }

    @Test func successfulDownloadVerifiesAndRegisters() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        // Compute the sha256 of the exact bytes FakeTransport writes ("modelbytes"):
        let data = Data("modelbytes".utf8)
        let tmp = dir.appendingPathComponent("tmp-input")
        try data.write(to: tmp)
        let expected = try FileChecksum.sha256(of: tmp)
        try FileManager.default.removeItem(at: tmp)

        let manager = DownloadManager(registry: registry,
                                      transport: FakeTransport(behavior: .success),
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d1")
        let url = try await manager.start(descriptor(dir: dir, sha: expected), task: task)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try registry.list().map(\.id) == ["d1"])
        #expect(task.state == .completed)
    }

    @Test func checksumMismatchDeletesFileAndFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let manager = DownloadManager(registry: registry,
                                      transport: FakeTransport(behavior: .success),
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d2")
        let badSHA = String(repeating: "0", count: 64)
        let desc = descriptor(dir: dir, id: "d2", sha: badSHA)
        await #expect(throws: DownloadError.self) {
            _ = try await manager.start(desc, task: task)
        }
        #expect(try registry.list().isEmpty)
        // The mismatched file must be deleted, not just unregistered.
        #expect(!FileManager.default.fileExists(atPath: desc.destinationURL.path))
        if case .failed = task.state {} else { #expect(Bool(false), "task must be failed") }
    }

    @Test func diskSpaceCheckRunsBeforeDownload() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let transport = FakeTransport(behavior: .success)
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakeSpace(available: 10))
        let task = DownloadTask(id: "d3")
        await #expect(throws: DownloadError.self) {
            _ = try await manager.start(descriptor(dir: dir, id: "d3"), task: task)
        }
        #expect(transport.runCount == 0) // never started the transfer
    }

    @Test func resumeRetryUsesResumeDataOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let transport = FakeTransport(behavior: .resumeThenSuccess)
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d4")
        _ = try await manager.start(descriptor(dir: dir, id: "d4"), task: task)
        #expect(transport.runCount == 2)
        #expect(task.state == .completed)
    }
}
