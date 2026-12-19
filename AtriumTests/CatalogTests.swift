import Testing
import Foundation
@testable import Atrium

struct CatalogTests {
    @Test func bundledCatalogLoadsAndIsValid() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.version >= 1)
        #expect(catalog.models.count == 17)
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
        #expect(CatalogStore.entries(ofKind: .languageModel, in: catalog).count == 15)
    }

    // MARK: - Catalog expansion (issue #39, phase 8)

    @Test func catalogVersionIsBumped() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.version == 2)
    }

    @Test func catalogIdsAreUnique() throws {
        let catalog = try CatalogStore.loadBundled()
        let ids = catalog.models.map(\.id)
        #expect(Set(ids).count == ids.count) // no duplicates, no shadowing
        let newIDs = [
            "qwen3-8b-q4",
            "gemma-3-12b-qat",
            "llama-3.1-8b-q4",
            "ministral-3-8b-q4",
            "qwen3-4b-abliterated-q4",
            "qwen3-8b-abliterated-q4",
            "dolphin3-8b-q4",
            "gemma-3-12b-abliterated-q4",
        ]
        let idSet = Set(ids)
        for id in newIDs {
            #expect(idSet.contains(id), "missing new catalog entry: \(id)")
        }
    }

    @Test func allSha256AreFullLfsOids() throws {
        let catalog = try CatalogStore.loadBundled()
        for entry in catalog.models {
            #expect(
                entry.sha256.wholeMatch(of: /^[0-9a-f]{64}$/) != nil,
                "sha256 is not a full 64-char lowercase-hex LFS oid: \(entry.id)"
            )
        }
    }

    /// Phase-11 consistency pin: the quantization a `.gguf` language-model
    /// filename parses to (uppercased) must equal the entry's authoritative
    /// `quantization` field — so the catalog-displayed canonical name equals
    /// the name a search/BYO-installed copy of the same file carries. STT is
    /// exempt (GGML `.bin` files carry no quantization; friendly names by user
    /// ruling).
    @Test func ggufLanguageModelQuantizationMatchesFilename() throws {
        let catalog = try CatalogStore.loadBundled()
        for entry in catalog.models
        where entry.kind == .languageModel && entry.filename.hasSuffix(".gguf") {
            #expect(
                QuantizationLabel.parse(fromFilename: entry.filename).uppercased() == entry.quantization,
                "filename quantization disagrees with entry.quantization: \(entry.id)"
            )
        }
    }

    @Test func catalogCountsAfterExpansion() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.models.count == 17)
        #expect(CatalogStore.entries(ofKind: .languageModel, in: catalog).count == 15)
        #expect(CatalogStore.entries(ofKind: .speechToText, in: catalog).count == 2)
    }
}
