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

    // MARK: - Raw registry.json helpers (legacy-fixture patterns)

    private func registryFileURL(_ dir: URL) -> URL {
        dir.appendingPathComponent("registry.json")
    }

    private func writeRawRegistry(_ entries: [[String: Any]], in dir: URL) throws {
        try JSONSerialization.data(withJSONObject: entries).write(to: registryFileURL(dir))
    }

    /// displayName per id, read straight from disk — bypasses list()'s
    /// in-memory normalization so tests can tell persisted from normalized.
    private func rawDisplayNames(in dir: URL) throws -> [String: String] {
        let data = try Data(contentsOf: registryFileURL(dir))
        let objects = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        var result: [String: String] = [:]
        for object in objects {
            if let id = object["id"] as? String, let name = object["displayName"] as? String {
                result[id] = name
            }
        }
        return result
    }

    private func legacyEntry(id: String, displayName: String, source: String,
                             catalogID: String?, filename: String, repoID: String) -> [String: Any] {
        var entry: [String: Any] = [
            "id": id, "displayName": displayName, "repoID": repoID, "revision": "r",
            "filename": filename, "sizeBytes": 100, "localPath": "models/\(id)/\(filename)",
            "installedAt": "2026-01-01T00:00:00Z", "source": source, "contextLength": 4096,
        ]
        if let catalogID { entry["catalogID"] = catalogID }
        return entry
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

    // MARK: - Legacy normalization (phase-11, #48)

    @Test func legacyCatalogLanguageModelNormalizesToCanonicalName() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeRawRegistry([legacyEntry(
            id: "smollm2-135m-q4", displayName: "SmolLM2 135M Instruct", source: "catalog",
            catalogID: "smollm2-135m-q4", filename: "SmolLM2-135M-Instruct-Q4_K_M.gguf",
            repoID: "bartowski/SmolLM2-135M-Instruct-GGUF")], in: dir)
        let models = try registry.list()
        let model = try #require(models.first)
        #expect(model.displayName == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        // No write-back on read: the file still carries the legacy name.
        #expect(try rawDisplayNames(in: dir)["smollm2-135m-q4"] == "SmolLM2 135M Instruct")
    }

    @Test func catalogSpeechToTextKeepsFriendlyName() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Legacy entry with a stale shorthand name — STT resolves to the
        // catalog's friendly `name`, never a quantization format (user ruling).
        try writeRawRegistry([legacyEntry(
            id: "whisper-base", displayName: "Whisper base", source: "catalog",
            catalogID: "whisper-base", filename: "ggml-base.bin",
            repoID: "ggerganov/whisper.cpp")], in: dir)
        let model = try #require(try registry.list().first)
        #expect(model.displayName == "Whisper Base (multilingual)")
    }

    @Test func byoAndSearchEntriesNormalizeFromFilename() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeRawRegistry([
            // BYO: old format was filename-minus-.gguf with `_`→space.
            legacyEntry(id: "byo1", displayName: "SmolLM2-135M-Instruct-Q4 K M", source: "byo",
                        catalogID: nil, filename: "SmolLM2-135M-Instruct-Q4_K_M.gguf",
                        repoID: "bartowski/SmolLM2-135M-Instruct-GGUF"),
            // Search: old format was "<quant> · <repoID>" (reversed).
            legacyEntry(id: "search1", displayName: "Q4_K_M · bartowski/SmolLM2-135M-Instruct-GGUF",
                        source: "huggingface", catalogID: nil,
                        filename: "SmolLM2-135M-Instruct-Q4_K_M.gguf",
                        repoID: "bartowski/SmolLM2-135M-Instruct-GGUF"),
            // Lowercase filename variant: the real label is uppercased so a
            // search-installed gemma matches the catalog-displayed name.
            legacyEntry(id: "search2", displayName: "Q4_K_M · mlabonne/gemma-3-12b-it-abliterated-GGUF",
                        source: "huggingface", catalogID: nil,
                        filename: "gemma-3-12b-it-abliterated.q4_k_m.gguf",
                        repoID: "mlabonne/gemma-3-12b-it-abliterated-GGUF"),
            // No real label matched: the stem survives verbatim.
            legacyEntry(id: "byo2", displayName: "Old readable name", source: "byo",
                        catalogID: nil, filename: "MyHomebrew.gguf", repoID: "user/model"),
        ], in: dir)
        let names = try registry.list().reduce(into: [String: String]()) { $0[$1.id] = $1.displayName }
        #expect(names["byo1"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        #expect(names["search1"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        #expect(names["search2"] == "mlabonne/gemma-3-12b-it-abliterated-GGUF-Q4_K_M")
        #expect(names["byo2"] == "user/model-MyHomebrew")
    }

    @Test func unknownCatalogIDKeepsStoredName() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Catalog entry that is no longer bundled: there is nothing to resolve
        // against, so the stored name is kept as-is (spec rule 3).
        try writeRawRegistry([legacyEntry(
            id: "retired", displayName: "Retired Bundled Model", source: "catalog",
            catalogID: "no-longer-in-catalog", filename: "old.gguf", repoID: "x/y")], in: dir)
        let model = try #require(try registry.list().first)
        #expect(model.displayName == "Retired Bundled Model")
    }

    @Test func registerPersistsNormalizedName() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Legacy-shaped catalog model (old friendly name stored) + a BYO model:
        // register() must normalize BEFORE saving so registry.json self-heals.
        let catalogModel = InstalledModel(
            id: "smollm2-135m-q4", displayName: "SmolLM2 135M Instruct",
            repoID: "bartowski/SmolLM2-135M-Instruct-GGUF", revision: "r",
            filename: "SmolLM2-135M-Instruct-Q4_K_M.gguf", sizeBytes: 100,
            localPath: "models/smollm2-135m-q4/SmolLM2-135M-Instruct-Q4_K_M.gguf",
            installedAt: .now, source: "catalog", catalogID: "smollm2-135m-q4", contextLength: 4096)
        try registry.register(catalogModel)
        let byoModel = InstalledModel(
            id: "byo1", displayName: "SmolLM2-135M-Instruct-Q4 K M",
            repoID: "bartowski/SmolLM2-135M-Instruct-GGUF", revision: "r",
            filename: "SmolLM2-135M-Instruct-Q4_K_M.gguf", sizeBytes: 100,
            localPath: "models/byo1/SmolLM2-135M-Instruct-Q4_K_M.gguf",
            installedAt: .now, source: "byo", catalogID: nil, contextLength: 4096)
        try registry.register(byoModel)
        // The persisted file carries canonical names (self-heal), not the
        // legacy strings handed to register().
        let persisted = try rawDisplayNames(in: dir)
        #expect(persisted["smollm2-135m-q4"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        #expect(persisted["byo1"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        // And list() agrees.
        let names = try registry.list().reduce(into: [String: String]()) { $0[$1.id] = $1.displayName }
        #expect(names["smollm2-135m-q4"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
        #expect(names["byo1"] == "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M")
    }
}
