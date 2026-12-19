import Foundation

struct InstalledModel: Codable, Identifiable, Sendable {
    var id: String
    var displayName: String
    var repoID: String
    var revision: String
    var filename: String
    var sizeBytes: Int64
    /// Path relative to the registry's modelsDirectory.
    var localPath: String
    var installedAt: Date
    /// "catalog", "byo", or "huggingface" (search-result downloads)
    var source: String
    var catalogID: String?
    var contextLength: Int
    /// Per-model generation + sampling parameters. Optional + defaulted to nil
    /// so existing registry.json entries (written before these existed) decode
    /// cleanly; EngineProvider applies the engine defaults (temperature 0.7,
    /// maxTokens 1024, topK 0, topP 1.0, seed 1234) when nil.
    var temperature: Double? = nil
    var maxTokens: Int? = nil
    var topK: Int? = nil
    var topP: Double? = nil
    var seed: UInt32? = nil
}

/// Index of installed models (JSON) plus the on-disk file layout.
/// Files live at <modelsDirectory>/models/<id>/<filename>.
struct ModelRegistry {
    let modelsDirectory: URL

    init(modelsDirectory: URL = ModelRegistry.defaultDirectory) {
        self.modelsDirectory = modelsDirectory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AtriumModels", isDirectory: true)
    }

    /// Bundled catalog indexed by id, read + decoded ONCE (phase-11) so
    /// `list()` never re-reads Catalog.json. Read/decode failure yields an
    /// empty table: the catalog-name rule then never fires, while the
    /// non-catalog and keep-stored rules still apply.
    private static let bundledCatalogByID: [String: CatalogEntry] = {
        let catalog = try? CatalogStore.loadBundled()
        var table: [String: CatalogEntry] = [:]
        for entry in catalog?.models ?? [] {
            table[entry.id] = entry
        }
        return table
    }()

    private var indexURL: URL { modelsDirectory.appendingPathComponent("registry.json") }

    /// Root directory for model weight files: `<modelsDirectory>/models`.
    /// Public so the model library can build download destination URLs.
    func modelsRootURL() -> URL {
        modelsDirectory.appendingPathComponent("models", isDirectory: true)
    }

    func list() throws -> [InstalledModel] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        let data = try Data(contentsOf: indexURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Legacy display names are normalized in memory only — no write-back
        // on read (spec: normalization is deterministic and needs no migration).
        return try decoder.decode([InstalledModel].self, from: data).map { normalized($0) }
    }

    /// Phase-11 legacy normalization (in order):
    /// 1. `catalogID` resolves in the bundled catalog → language models take
    ///    `entry.canonicalName`; STT keeps the friendly `entry.name` (user
    ///    ruling — whisper GGML files carry no quantization).
    /// 2. else non-catalog sources (byo/search) → canonical
    ///    `<repoID>-<filename quantization>`.
    /// 3. else (catalog entry no longer bundled) → stored name kept.
    private func normalized(_ model: InstalledModel) -> InstalledModel {
        var model = model
        if let catalogID = model.catalogID, let entry = Self.bundledCatalogByID[catalogID] {
            model.displayName = entry.kind == .languageModel ? entry.canonicalName : entry.name
            return model
        }
        if model.source != "catalog" {
            model.displayName = ModelNaming.canonical(repoID: model.repoID, filename: model.filename)
        }
        return model
    }

    func register(_ model: InstalledModel) throws {
        try ensureModelsDirectory()
        var all = try list()
        all.removeAll { $0.id == model.id }
        // Normalize before saving so re-registration self-heals registry.json.
        all.append(normalized(model))
        try save(all)
    }

    func unregister(id: String, deleteFile: Bool) throws {
        var all = try list()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let model = all[index]
        all.remove(at: index)
        try save(all)
        if deleteFile {
            // Computed from the removed record, not modelURL(id:) — the entry
            // is already gone from the index at this point.
            let url = modelsDirectory.appendingPathComponent(model.localPath)
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    func modelURL(id: String) throws -> URL {
        let model = try list().first { $0.id == id }
        guard let model else { throw RegistryError.notFound(id) }
        return modelsDirectory.appendingPathComponent(model.localPath)
    }

    func totalSizeBytes() throws -> Int64 {
        try list().reduce(0) { $0 + $1.sizeBytes }
    }

    func contains(id: String) -> Bool {
        (try? list().contains(where: { $0.id == id })) ?? false
    }

    private func ensureModelsDirectory() throws {
        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        // Spec §7.2: multi-GB re-downloadable weights must not bloat
        // iCloud/device backups. Tolerate failure on platforms or simulator
        // configurations where the attribute is not supported. (This SDK has
        // no URL.setResourceValue/URLResourceKeys surface; URLResourceValues
        // is the equivalent, warning-free API.)
        var directory = modelsDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }

    private func save(_ models: [InstalledModel]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        // Atomic write: a crash mid-write must not corrupt the sole index of
        // multi-GB model files.
        try encoder.encode(models).write(to: indexURL, options: .atomic)
    }

    enum RegistryError: Error { case notFound(String) }
}
