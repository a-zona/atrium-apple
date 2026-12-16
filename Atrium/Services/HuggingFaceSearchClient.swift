import Foundation

/// A model returned by the HuggingFace `/api/models` search endpoint.
struct HuggingFaceSearchResult: Identifiable, Sendable, Hashable {
    let id: String  // model id (e.g., "unsloth/Qwen4-7B-Chat-GGUF")
    let author: String
    let downloads: Int
    let likes: Int
    let pipelineTag: String?  // HF task tag, e.g. "text-generation"; absent on older payloads
    let lastModified: String  // ISO 8601 date string
    let tags: [String]  // includes quantization info
    let siblings: [Sibling]  // files in the repo

    struct Sibling: Sendable, Hashable {
        let filename: String
        let size: Int64?  // bytes, may be nil for large files
    }
}

enum HuggingFaceSearchSort: String, Sendable {
    case lastModified = "lastModified"
    case downloads = "downloads"
    // The live HF API rejects `sort=created` (HTTP 400); the accepted
    // parameter is `createdAt`. Verified against https://huggingface.co/api/models.
    case created = "createdAt"
    case likes = "likes"  // verified: the API's default direction is descending for `sort=likes` (#22)
}

/// Queries the public (unauthenticated) HuggingFace model search API with
/// partial matching and sorting. URLSession is injectable so tests can run
/// without network access (see HuggingFaceSearchClientTests).
struct HuggingFaceSearchClient: Sendable {
    enum SearchError: Error, LocalizedError {
        case invalidURL
        case networkError(Error)
        case parsingError(Error)
        case noResults

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "The search request could not be built. Please try again."
            case .networkError(let error):
                if let urlError = error as? URLError {
                    switch urlError.code {
                    case .notConnectedToInternet, .networkConnectionLost:
                        return "No internet connection. Check your network and try again."
                    case .timedOut:
                        return "The search timed out. Please try again."
                    case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                        return "Could not reach HuggingFace. Please try again."
                    default:
                        return "The search request failed. Please try again."
                    }
                }
                return "The search request failed. Please try again."
            case .parsingError:
                return "The search results could not be read. Please try again."
            case .noResults:
                return "No models matched your search."
            }
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(query: String, sort: HuggingFaceSearchSort, limit: Int = 20) async throws -> [HuggingFaceSearchResult] {
        let url = try buildURL(query: query, sort: sort, limit: limit)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw SearchError.networkError(error)
        }
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw SearchError.networkError(URLError(.badServerResponse))
        }

        do {
            return try Self.parse(models: data)
        } catch let error as SearchError {
            throw error
        } catch {
            throw SearchError.parsingError(error)
        }
    }

    // MARK: - URL building

    private func buildURL(query: String, sort: HuggingFaceSearchSort, limit: Int) throws -> URL {
        var components = URLComponents(string: "https://huggingface.co/api/models")!
        components.queryItems = [
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components.url else { throw SearchError.invalidURL }
        return url
    }

    // MARK: - Parsing

    private enum PayloadError: Error {
        case notAnArray
        case missingModelID
    }

    // Internal (not private) so the parse logic can be unit-tested directly.
    static func parse(models data: Data) throws -> [HuggingFaceSearchResult] {
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SearchError.parsingError(PayloadError.notAnArray)
        }
        return try objects.map { object in
            // Prefer the readable repo id ("meta-llama/Meta-Llama-3-8B-Instruct");
            // `_id` is an opaque hash and only a last-resort fallback.
            guard let id = (object["id"] as? String) ?? (object["modelId"] as? String) ?? (object["_id"] as? String) else {
                throw SearchError.parsingError(PayloadError.missingModelID)
            }
            return HuggingFaceSearchResult(
                id: id,
                author: object["author"] as? String ?? "",
                downloads: object["downloads"] as? Int ?? 0,
                likes: object["likes"] as? Int ?? 0,
                pipelineTag: object["pipeline_tag"] as? String,
                lastModified: object["lastModified"] as? String ?? "",
                tags: object["tags"] as? [String] ?? [],
                siblings: parseSiblings(object["siblings"])
            )
        }
    }

    /// Sibling entries carry the repo filename under `rfilename`; `size` is
    /// optional (LFS-backed files may omit it) and, when present under `lfs`,
    /// needs a second lookup.
    private static func parseSiblings(_ raw: Any?) -> [HuggingFaceSearchResult.Sibling] {
        guard let entries = raw as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let filename = (entry["rfilename"] as? String) ?? (entry["filename"] as? String) else {
                return nil
            }
            let size = (entry["size"] as? NSNumber)?.int64Value
                ?? ((entry["lfs"] as? [String: Any])?["size"] as? NSNumber)?.int64Value
            return HuggingFaceSearchResult.Sibling(filename: filename, size: size)
        }
    }
}