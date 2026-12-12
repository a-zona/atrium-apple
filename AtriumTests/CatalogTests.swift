import Testing
import Foundation
@testable import Atrium

struct CatalogTests {
    @Test func bundledCatalogLoadsAndIsValid() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.version >= 1)
        #expect(catalog.models.count == 9)
        let ids = Set(catalog.models.map(\.id))
        #expect(ids.count == catalog.models.count) // unique ids
        for entry in catalog.models {
            #expect(!entry.id.isEmpty)
            #expect(entry.repoID.contains("/"))
            #expect(!entry.revision.isEmpty)
            #expect(entry.sizeBytes > 0)
            #expect(!entry.license.isEmpty)
            #expect(entry.sha256.count == 64) // full SHA-256 hex
            if entry.kind == .languageModel {
                #expect(entry.filename.hasSuffix(".gguf"))
                #expect(entry.estimatedKVBytes > 0)
                #expect(entry.contextLength >= 2048)
            }
        }
    }

    @Test func knownEntriesResolve() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(CatalogStore.entry(id: "smollm2-135m-q4", in: catalog)?.sizeBytes == 105_454_432)
        #expect(CatalogStore.entry(id: "gemma-3-4b-qat", in: catalog)?.quantization == "Q4_0")
        #expect(CatalogStore.entry(id: "nope", in: catalog) == nil)
    }

    @Test func sttEntriesPresentWithVerifiedData() throws {
        let catalog = try CatalogStore.loadBundled()
        let stt = CatalogStore.entries(ofKind: .speechToText, in: catalog)
        #expect(stt.count == 2)
        let base = try #require(stt.first { $0.id == "whisper-base" })
        #expect(base.repoID == "ggerganov/whisper.cpp")
        #expect(base.filename == "ggml-base.bin")
        #expect(base.sizeBytes == 147_951_465)
        #expect(base.sha256 == "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe")
        let small = try #require(stt.first { $0.id == "whisper-small" })
        #expect(small.filename == "ggml-small.bin")
        #expect(small.sizeBytes == 487_601_967)
        #expect(small.sha256 == "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b")
        // LLM entries keep their kind
        #expect(CatalogStore.entries(ofKind: .languageModel, in: catalog).count == 7)
    }
}
