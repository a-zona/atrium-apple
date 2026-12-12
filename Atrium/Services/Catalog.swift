import Foundation

struct CatalogEntry: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let family: String
    let repoID: String
    let revision: String
    let filename: String
    let sizeBytes: Int64
    let quantization: String
    let contextLength: Int
    let estimatedKVBytes: Int64
    let license: String
    let sha256: String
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

    enum CatalogError: Error { case missingManifest }
}
