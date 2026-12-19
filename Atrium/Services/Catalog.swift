import Foundation

enum CatalogModelKind: String, Codable, Sendable, Equatable {
    case languageModel = "languageModel"
    case speechToText  = "speechToText"
}

struct CatalogEntry: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let family: String
    let kind: CatalogModelKind
    let repoID: String
    let revision: String
    let filename: String
    let sizeBytes: Int64
    let quantization: String
    let contextLength: Int
    let estimatedKVBytes: Int64
    let license: String
    let sha256: String

    /// Canonical display name `<repoID>-<quantization>` for language-model
    /// rows (phase-11). STT rows intentionally keep `name` — the whisper rows
    /// carry only a uniform `fp16` quantization and share a repoID, so a
    /// canonical join would collapse both to the same name and could not
    /// distinguish base from small (spec: user rulings).
    var canonicalName: String {
        ModelNaming.canonical(repoID: repoID, quantization: quantization)
    }
}

struct Catalog: Codable, Sendable {
    let version: Int
    let updatedAt: String
    let models: [CatalogEntry]
}

enum CatalogStore {
    static func loadBundled() throws -> Catalog {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json") else {
            throw CatalogError.missingManifest
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Catalog.self, from: data)
    }

    static func entry(id: String, in catalog: Catalog) -> CatalogEntry? {
        catalog.models.first { $0.id == id }
    }

    static func entries(ofKind kind: CatalogModelKind, in catalog: Catalog) -> [CatalogEntry] {
        catalog.models.filter { $0.kind == kind }
    }

    enum CatalogError: Error { case missingManifest }
}
