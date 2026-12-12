import Foundation

/// Pure URL construction for pinned HuggingFace downloads. Network calls
/// (if ever needed beyond downloads) belong in Task 4's transport layer.
enum HuggingFaceClient {
    static func downloadURL(entry: CatalogEntry) -> URL {
        downloadURL(repoID: entry.repoID, revision: entry.revision, filename: entry.filename)
    }

    static func downloadURL(repoID: String, revision: String, filename: String) -> URL {
        // Built as a string on purpose: repoIDs contain slashes that must stay
        // literal path separators, and URLComponents percent-encodes some of them.
        let string = "https://huggingface.co/\(repoID)/resolve/\(revision)/\(filename)?download=true"
        guard let url = URL(string: string) else {
            fatalError("malformed HF URL for \(repoID)/\(filename)")
        }
        return url
    }
}
