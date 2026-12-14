import Foundation

/// Maps a HuggingFace model's `pipeline_tag` and repo tags to a short list of
/// display badges for search rows. Pure function: no I/O, no side effects.
enum CapabilityBadges {
    private static let pipelineNames: [String: String] = [
        "text-generation": "Text generation",
        "image-text-to-text": "Multimodal",
        "automatic-speech-recognition": "Speech-to-text",
        "text-to-image": "Image generation"
    ]

    /// Chip whitelist in fixed scan order; each entry maps to the lowercased
    /// substrings that trigger it. At most one chip per entry.
    private static let chipWhitelist: [(chip: String, needles: [String])] = [
        ("GGUF", ["gguf"]),
        ("Vision", ["vision"]),
        ("Audio", ["audio", "speech"]),
        ("Tools", ["tool", "function-calling"])
    ]

    static func badges(pipelineTag: String?, tags: [String]) -> [String] {
        var result: [String] = []
        if let pipelineTag, !pipelineTag.isEmpty {
            result.append(pipelineNames[pipelineTag] ?? humanize(pipelineTag))
        }

        let loweredTags = tags.map { $0.lowercased() }
        var chipCount = 0
        for (chip, needles) in chipWhitelist {
            guard chipCount < 2, result.count < 3 else { break }
            guard !result.contains(chip) else { continue }
            let matched = loweredTags.contains { tag in
                needles.contains { tag.contains($0) }
            }
            if matched {
                result.append(chip)
                chipCount += 1
            }
        }
        return result
    }

    /// Replaces `-` with spaces and uppercases the first character; everything
    /// else is kept verbatim.
    private static func humanize(_ value: String) -> String {
        let spaced = value.replacingOccurrences(of: "-", with: " ")
        guard let first = spaced.first else { return spaced }
        return first.uppercased() + spaced.dropFirst()
    }
}
