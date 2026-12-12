import Foundation

/// Pure URL construction for pinned HuggingFace downloads. Network calls
/// (if ever needed beyond downloads) belong in Task 4's transport layer.
enum HuggingFaceClient {
    enum HuggingFaceError: Error {
        case malformedURL(repoID: String, filename: String)
    }

    static func downloadURL(entry: CatalogEntry) throws -> URL {
        try downloadURL(repoID: entry.repoID, revision: entry.revision, filename: entry.filename)
    }

    static func downloadURL(repoID: String, revision: String, filename: String) throws -> URL {
        // Built as a string on purpose: repoIDs contain slashes that must stay
        // literal path separators, and URLComponents percent-encodes some of them.
        // The revision and filename are percent-encoded as URL path segments so
        // user-parsed (BYO) references containing spaces or other special
        // characters produce a valid URL instead of crashing; for clean,
        // script-validated catalog data the encoding is a no-op.
        guard let revisionPart = Self.encodedPathSegment(revision),
              let filenamePart = Self.encodedPathSegment(filename) else {
            throw HuggingFaceError.malformedURL(repoID: repoID, filename: filename)
        }
        let string = "https://huggingface.co/\(repoID)/resolve/\(revisionPart)/\(filenamePart)?download=true"
        guard let url = URL(string: string) else {
            throw HuggingFaceError.malformedURL(repoID: repoID, filename: filename)
        }
        return url
    }

    private static func encodedPathSegment(_ segment: String) -> String? {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
    }
}
