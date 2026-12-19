import Foundation

/// Builds the canonical model display name `<repoID>-<quantization>`.
///
/// Catalog fields are authoritative and conventionally uppercase, so
/// `canonical(repoID:quantization:)` joins them verbatim. Filename-derived
/// names route the quantization through `QuantizationLabel.parse`; a real
/// label is uppercased so filename-variant spellings ("q4_k_m") agree with
/// catalog fields, while the stem fallback keeps the stem verbatim so
/// readable BYO names survive.
enum ModelNaming {
    static func canonical(repoID: String, quantization: String) -> String {
        "\(repoID)-\(quantization)"
    }

    static func canonical(repoID: String, filename: String) -> String {
        let name = (filename as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let label = QuantizationLabel.parse(fromFilename: filename)
        if stem.isEmpty || label == stem {
            // No real label matched — `QuantizationLabel.parse` fell back to
            // the stem (or the filename when the stem is empty); keep verbatim.
            return canonical(repoID: repoID, quantization: stem.isEmpty ? filename : stem)
        }
        return canonical(repoID: repoID, quantization: label.uppercased())
    }
}
