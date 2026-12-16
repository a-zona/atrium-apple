import Foundation

/// Extracts a human-readable quantization label (Q4_K_M, IQ2_M, UD-Q4_K_XL,
/// F16, …) from a GGUF filename. When no label matches, falls back to the
/// file's stem so every result still shows a meaningful name.
enum QuantizationLabel {
    /// One case-insensitive pattern; the alternation order matters:
    /// 1. UD-prefixed forms (UD-Q4_K_XL) must win over the bare Q/IQ form.
    /// 2. The Q/IQ form requires at least one `_`-segment, so a name like
    ///    "Qwen4" (no digit directly after Q, no `_` segment) can never match.
    /// 3. F16/F32/BF16 only when not glued to other alphanumeric characters.
    /// The matched text is returned verbatim, preserving its case.
    private static let pattern = try! NSRegularExpression(
        pattern: #"UD-(?:IQ|Q)\d+(?:_[A-Z0-9]+)+|(?:IQ|Q)\d+(?:_[A-Z0-9]+)+|(?<![A-Za-z0-9])(?:F16|F32|BF16)(?![A-Za-z0-9])"#,
        options: [.caseInsensitive]
    )

    static func parse(fromFilename filename: String) -> String {
        let name = (filename as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        // `mmproj-*` files are multimodal vision projectors, not quantizations.
        // The F16/F32/BF16 pattern matches inside "mmproj-BF16" and would drop
        // the prefix, mislabeling the projector as a quant (#21) — return the stem.
        if stem.lowercased().hasPrefix("mmproj-") {
            return stem.isEmpty ? filename : stem
        }
        let range = NSRange(name.startIndex..., in: name)
        if let match = pattern.firstMatch(in: name, options: [], range: range),
           let matched = Range(match.range, in: name) {
            return String(name[matched])
        }
        return stem.isEmpty ? filename : stem
    }
}
