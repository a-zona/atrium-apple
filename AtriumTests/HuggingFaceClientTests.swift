import Testing
import Foundation
@testable import Atrium

struct HuggingFaceClientTests {
    @Test func downloadURLIsPinnedAndDownloadFlagged() throws {
        let entry = CatalogEntry(
            id: "x", name: "X", family: "F", kind: .languageModel,
            repoID: "some/repo-GGUF", revision: "abc123def456",
            filename: "Model-Q4_K_M.gguf", sizeBytes: 1, quantization: "Q4_K_M",
            contextLength: 2048, estimatedKVBytes: 1, license: "MIT",
            sha256: String(repeating: "a", count: 64)
        )
        let url = try HuggingFaceClient.downloadURL(entry: entry)
        // Clean catalog data must be unchanged by path-segment encoding.
        #expect(url.absoluteString ==
            "https://huggingface.co/some/repo-GGUF/resolve/abc123def456/Model-Q4_K_M.gguf?download=true")
    }

    @Test func byoFilenameWithSpaceProducesEncodedURL() throws {
        let url = try HuggingFaceClient.downloadURL(repoID: "a/b", revision: "main",
                                                    filename: "My Model Q4_K_M.gguf")
        #expect(url.absoluteString ==
            "https://huggingface.co/a/b/resolve/main/My%20Model%20Q4_K_M.gguf?download=true")
    }

    @Test func delimiterCharactersInFilenameAreEncodedNotInterpreted() throws {
        // Without path-segment encoding, a "?" in the filename would start the
        // query and a "#" would start the fragment, corrupting the download
        // URL. (iOS 26's lenient URL parser auto-encodes spaces, so the
        // throwing branch of downloadURL is defense-in-depth rather than
        // reachable via BYO input on this deployment target.)
        let url = try HuggingFaceClient.downloadURL(repoID: "a/b", revision: "main",
                                                    filename: "we?ird#name.gguf")
        #expect(url.absoluteString ==
            "https://huggingface.co/a/b/resolve/main/we%3Fird%23name.gguf?download=true")
        #expect(url.query == "download=true")
    }
}

struct HFGGUFURLParserTests {
    @Test func parsesRepoTreeResolveAndBareForms() {
        let tree = HFGGUFURLParser.parse("https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/tree/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf")
        #expect(tree?.repoID == "bartowski/Llama-3.2-1B-Instruct-GGUF")
        #expect(tree?.revision == "main")
        #expect(tree?.filename == "Llama-3.2-1B-Instruct-Q4_K_M.gguf")

        let resolve = HFGGUFURLParser.parse("https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/23749fef/Qwen3-0.6B-Q8_0.gguf")
        #expect(resolve?.revision == "23749fef")

        let repo = HFGGUFURLParser.parse("https://huggingface.co/unsloth/Llama-3.2-3B-Instruct-GGUF")
        #expect(repo == nil) // repo without a .gguf file is not a BYO download

        let bare = HFGGUFURLParser.parse("bartowski/SmolLM2-135M-Instruct-GGUF/SmolLM2-135M-Instruct-Q4_K_M.gguf")
        #expect(bare?.repoID == "bartowski/SmolLM2-135M-Instruct-GGUF")
        #expect(bare?.revision == "main")

        #expect(HFGGUFURLParser.parse("not a url") == nil)
        #expect(HFGGUFURLParser.parse("https://example.com/foo.gguf") == nil)
    }
}
