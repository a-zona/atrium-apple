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
}
