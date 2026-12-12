import Foundation

/// Parses user-supplied HuggingFace references into a pinned download.
/// Accepts full URLs (repo, /tree/<rev>/<file>, /resolve/<rev>/<file>) or the
/// bare "<repo>/<file>" form. Returns nil for anything not clearly an HF
/// GGUF file reference.
enum HFGGUFURLParser {
    struct Parsed: Equatable, Sendable {
        let repoID: String
        let revision: String
        let filename: String
    }

    static func parse(_ input: String) -> Parsed? {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip any query string (pasted resolve URLs often carry ?download=true)
        if let q = trimmed.firstIndex(of: "?") { trimmed = String(trimmed[..<q]) }
        for prefix in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/"] {
            if trimmed.hasPrefix(prefix) {
                trimmed = String(trimmed.dropFirst(prefix.count))
                break
            }
        }
        // A leftover scheme means a non-HF URL (e.g. https://example.com/x.gguf),
        // which would otherwise split into owner-looking components.
        if trimmed.contains("://") { return nil }
        // An HF repo id is "owner/name", so a file path has either 3 components
        // (owner, name, file) or 5 (owner, name, tree|resolve, rev, file).
        let parts = trimmed.split(separator: "/").map(String.init)
        let repoID: String
        let revision: String
        let filename: String
        switch parts.count {
        case 3:
            repoID = "\(parts[0])/\(parts[1])"
            revision = "main"
            filename = parts[2]
        case 5 where parts[2] == "tree" || parts[2] == "resolve":
            repoID = "\(parts[0])/\(parts[1])"
            revision = parts[3]
            filename = parts[4]
        default:
            return nil
        }
        guard filename.hasSuffix(".gguf"), !revision.isEmpty else { return nil }
        return Parsed(repoID: repoID, revision: revision, filename: filename)
    }
}
