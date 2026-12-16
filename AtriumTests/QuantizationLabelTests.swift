import Testing
import Foundation
@testable import Atrium

struct QuantizationLabelTests {
    @Test(arguments: [
        ("Llama-3.1-8B-Stheno-v3.4-Q4_K_M.gguf", "Q4_K_M"),
        ("llama-3-8b.iq2_m.gguf", "iq2_m"), // case preserved as matched
        ("Qwen2.5-7B-Instruct-UD-Q4_K_XL.gguf", "UD-Q4_K_XL"),
        ("model-f16.gguf", "f16"),
        ("model-BF16.gguf", "BF16"),
        ("subdir/model-Q8_0.gguf", "Q8_0"), // path tolerated
        ("Qwen4-7B.gguf", "Qwen4-7B"),      // "Qwen4" is a name, not a label: stem fallback
        ("weights.gguf", "weights"),        // stem fallback
        ("README", "README"),               // no extension, no match
        ("mmproj-BF16.gguf", "mmproj-BF16"),// vision projector, not a quant (#21): stem
        ("mmproj-F32.gguf", "mmproj-F32"),
    ])
    func parseExtractsQuantizationLabel(filename: String, expected: String) {
        #expect(QuantizationLabel.parse(fromFilename: filename) == expected)
    }
}
