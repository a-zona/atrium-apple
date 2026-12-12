import Testing
import Foundation
@testable import Atrium

struct CatalogTests {
    @Test func bundledCatalogLoadsAndIsValid() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.version >= 1)
        #expect(catalog.models.count == 7)
        let ids = Set(catalog.models.map(\.id))
        #expect(ids.count == catalog.models.count) // unique ids
        for entry in catalog.models {
            #expect(!entry.id.isEmpty)
            #expect(entry.repoID.contains("/"))
            #expect(!entry.revision.isEmpty)
            #expect(entry.filename.hasSuffix(".gguf"))
            #expect(entry.sizeBytes > 0)
            #expect(entry.estimatedKVBytes > 0)
            #expect(entry.contextLength >= 2048)
            #expect(!entry.license.isEmpty)
            #expect(entry.sha256.count == 64) // full SHA-256 hex
        }
    }

    @Test func knownEntriesResolve() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(CatalogStore.entry(id: "smollm2-135m-q4", in: catalog)?.sizeBytes == 105_454_432)
        #expect(CatalogStore.entry(id: "gemma-3-4b-qat", in: catalog)?.quantization == "Q4_0")
        #expect(CatalogStore.entry(id: "nope", in: catalog) == nil)
    }
}
