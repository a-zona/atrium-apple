import Foundation

/// A single file in a HuggingFace repository's file tree, as reported by the
/// `/api/models/{repo}/tree/{revision}` endpoint.
struct HFRepoFile: Sendable, Equatable {
    let path: String
    let sizeBytes: Int64
}

/// Fetches a repository's file tree (path + size) from the public
/// (unauthenticated) HuggingFace API. URLSession is injectable so tests can
/// run without network access (see HFRepoFileServiceTests).
struct HFRepoFileService: Sendable {
    enum RepoFileError: Error, LocalizedError {
        case invalidURL
        case networkError(Error)
        case notFound
        case badServerResponse(Int)
        case parsingError

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "The file list request could not be built. Please try again."
            case .networkError(let error):
                if let urlError = error as? URLError {
                    switch urlError.code {
                    case .notConnectedToInternet, .networkConnectionLost:
                        return "No internet connection. Check your network and try again."
                    case .timedOut:
                        return "The request timed out. Please try again."
                    case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                        return "Could not reach HuggingFace. Please try again."
                    default:
                        return "The file list request failed. Please try again."
                    }
                }
                return "The file list request failed. Please try again."
            case .notFound:
                return "This model repository was not found on HuggingFace."
            case .badServerResponse(let statusCode):
                return "HuggingFace returned an unexpected response (HTTP \(statusCode)). Please try again."
            case .parsingError:
                return "The file list could not be read. Please try again."
            }
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Returns every sized file in the repository's tree, in the API's
    /// response order. GGUF filtering happens downstream (the view model),
    /// not here.
    func files(repoID: String, revision: String = "main") async throws -> [HFRepoFile] {
        let url = try Self.buildURL(repoID: repoID, revision: revision)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw RepoFileError.networkError(error)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw RepoFileError.networkError(URLError(.badServerResponse))
        }
        switch httpResponse.statusCode {
        case 200:
            break
        case 404:
            throw RepoFileError.notFound
        default:
            throw RepoFileError.badServerResponse(httpResponse.statusCode)
        }

        do {
            return try Self.parse(tree: data)
        } catch let error as RepoFileError {
            throw error
        } catch {
            throw RepoFileError.parsingError
        }
    }

    // MARK: - URL building

    /// Path components allow alphanumerics, dots, dashes, underscores and
    /// "/". The raw slash separating owner from repo name is HF's canonical
    /// path form for this endpoint; the percent-encoded "%2F" variant is
    /// rejected with HTTP 400 (verified live 2026-12-14 — evidence in
    /// docs/superpowers/plans/2026-12-14-device-followups-gpu-and-tree-url.md).
    /// Anything else unusual is still percent-encoded defensively. The same
    /// charset applies to `revision` (callers pass "main"; slash-safe for
    /// future branch-style revisions).
    private static let allowedPathCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_/"
    )

    private static func buildURL(repoID: String, revision: String) throws -> URL {
        guard let encodedRepo = repoID.addingPercentEncoding(withAllowedCharacters: allowedPathCharacters),
              let encodedRevision = revision.addingPercentEncoding(withAllowedCharacters: allowedPathCharacters),
              let url = URL(string: "https://huggingface.co/api/models/\(encodedRepo)/tree/\(encodedRevision)") else {
            throw RepoFileError.invalidURL
        }
        return url
    }

    // MARK: - Parsing

    // Internal (not private) so the parse logic can be unit-tested directly,
    // mirroring HuggingFaceSearchClient.parse.
    static func parse(tree data: Data) throws -> [HFRepoFile] {
        guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw RepoFileError.parsingError
        }
        return entries.compactMap { entry in
            guard let path = entry["path"] as? String, !path.isEmpty else {
                // Unexpected shape (missing or empty path): skip the entry.
                return nil
            }
            // Top-level `size` first; LFS-backed files may only report the
            // size under `lfs`. Entries without any size are skipped — an
            // unsized file can't be graded or space-checked.
            guard let size = (entry["size"] as? NSNumber)?.int64Value
                ?? ((entry["lfs"] as? [String: Any])?["size"] as? NSNumber)?.int64Value else {
                return nil
            }
            return HFRepoFile(path: path, sizeBytes: size)
        }
    }
}
