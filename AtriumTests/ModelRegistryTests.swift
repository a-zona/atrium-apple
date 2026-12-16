import Testing
import Foundation
@testable import Atrium

@MainActor
struct ModelRegistryTests {
    private func makeRegistry() throws -> (ModelRegistry, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("registry-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (ModelRegistry(modelsDirectory: dir), dir)
    }

    private func sample(id: String = "m1", size: Int64 = 1000) -> InstalledModel {
        InstalledModel(id: id, displayName: "M", repoID: "a/b", revision: "r",
                       filename: "m.gguf", sizeBytes: size, localPath: "models/\(id)/m.gguf",
                       installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096)
    }

    @Test func registerListAndTotal() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try registry.list().isEmpty)
        try registry.register(sample(id: "a", size: 500))
        try registry.register(sample(id: "b", size: 700))
        let list = try registry.list()
        #expect(list.map(\.id).sorted() == ["a", "b"])
        #expect(try registry.totalSizeBytes() == 1200)
        #expect(registry.contains(id: "a"))
    }

    @Test func unregisterDeletesFileWhenAsked() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = sample()
        try registry.register(model)
        let fileURL = dir.appendingPathComponent(model.localPath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: fileURL)
        try registry.unregister(id: model.id, deleteFile: true)
        #expect(try registry.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func modelURLPointsInsideModelsDirectory() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = sample(id: "zz")
        try registry.register(model)
        let url = try registry.modelURL(id: "zz")
        #expect(url.path.hasPrefix(dir.path))
        #expect(url.lastPathComponent == "m.gguf")
    }

    @Test func parametersRoundTripAndOldEntriesDecodeToNil() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Round-trip: parameters set on a model survive register → list.
        var model = sample(id: "p1")
        model.temperature = 0.3
        model.maxTokens = 512
        model.topK = 50
        model.topP = 0.9
        model.seed = 42
        try registry.register(model)
        let loaded = try registry.list().first { $0.id == "p1" }
        #expect(loaded?.temperature == 0.3)
        #expect(loaded?.maxTokens == 512)
        #expect(loaded?.topK == 50)
        #expect(loaded?.topP == 0.9)
        #expect(loaded?.seed == 42)

        // Migration (Review Focus 4): a registry entry written before these
        // fields existed — no temperature/maxTokens keys — decodes to nil,
        // not a crash and not a silently-applied default.
        let legacyEntry: [String: Any] = [
            "id": "legacy", "displayName": "Legacy", "repoID": "a/b", "revision": "r",
            "filename": "m.gguf", "sizeBytes": 100, "localPath": "models/legacy/m.gguf",
            "installedAt": "2026-01-01T00:00:00Z", "source": "catalog",
            "catalogID": "legacy", "contextLength": 4096,
        ]
        let data = try JSONSerialization.data(withJSONObject: [legacyEntry])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([InstalledModel].self, from: data)
        #expect(decoded.first?.temperature == nil)
        #expect(decoded.first?.maxTokens == nil)
        #expect(decoded.first?.topK == nil)
        #expect(decoded.first?.topP == nil)
        #expect(decoded.first?.seed == nil)
    }
}
