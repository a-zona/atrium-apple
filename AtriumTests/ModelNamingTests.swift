import Testing
import Foundation
@testable import Atrium

@Suite struct ModelNamingTests {
    @Test func canonicalJoinsRepoIDAndQuantizationVerbatim() {
        #expect(
            ModelNaming.canonical(repoID: "unsloth/Qwen3.5-9B-GGUF", quantization: "Q3_K_M")
                == "unsloth/Qwen3.5-9B-GGUF-Q3_K_M"
        )
    }

    @Test(arguments: [
        // Filename carries a real label: uppercase it so filename-variant
        // spellings agree with the catalog's conventionally-uppercase field.
        (
            "bartowski/SmolLM2-135M-Instruct-GGUF",
            "SmolLM2-135M-Instruct-Q4_K_M.gguf",
            "bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M"
        ),
        (
            "mlabonne/gemma-3-12b-it-abliterated-GGUF",
            "gemma-3-12b-it-abliterated.q4_k_m.gguf",
            "mlabonne/gemma-3-12b-it-abliterated-GGUF-Q4_K_M"
        ),
        (
            "unsloth/Qwen3-32B-GGUF",
            "Qwen3-32B-UD-Q4_K_XL.gguf",
            "unsloth/Qwen3-32B-GGUF-UD-Q4_K_XL"
        ),
        // No real label: stem fallback keeps the stem verbatim.
        ("a/b", "MyModel.gguf", "a/b-MyModel"),
        ("a/b", "mmproj-BF16.gguf", "a/b-mmproj-BF16"),
        // GGML .bin has no quantization; documents the fallback (STT display
        // is exempt by ruling — this only matters for odd search installs).
        ("ggerganov/whisper.cpp", "ggml-base.bin", "ggerganov/whisper.cpp-ggml-base"),
    ])
    func canonicalDerivesQuantizationFromFilename(repoID: String, filename: String, expected: String) {
        #expect(ModelNaming.canonical(repoID: repoID, filename: filename) == expected)
    }
}
