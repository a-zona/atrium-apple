import Testing
import Foundation
@testable import Atrium

// MARK: - Mock transport
//
// The global test constraint forbids live network calls, so these tests
// inject a URLSession whose URLProtocol routes requests deterministically
// based on the query string. Each test uses a unique `search` marker so the
// recorded-request log can be filtered without cross-test coupling (Swift
// Testing runs tests in parallel).

final class MockHuggingFaceURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) static var recordedRequests: [URLRequest] = []

    static func record(_ request: URLRequest) {
        lock.lock()
        recordedRequests.append(request)
        lock.unlock()
    }

    static func requests(forMarker marker: String) -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests.filter { $0.url?.query?.contains(marker) == true }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.record(request)

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }

        // Every request must carry sort and limit; anything else is a 400.
        guard let sort = value("sort"), let limit = value("limit"),
              let search = value("search") else {
            respond(url: url, status: 400, data: Data())
            return
        }

        switch search {
        case "xyznonexistent123":
            respond(url: url, status: 200, data: Data("[]".utf8))
        case "servererror":
            respond(url: url, status: 500, data: Data())
        case "malformedjson":
            respond(url: url, status: 200, data: Data("not json".utf8))
        case "wrongshape":
            respond(url: url, status: 200, data: Data(#"{"id": "not-an-array"}"#.utf8))
        default:
            // Covers the "Qwen4" and "Qwen 4/B" markers: URLComponents
            // percent-encoded the query, and we decoded it back here, so a
            // match on the raw marker proves the round trip.
            respond(url: url, status: 200, data: Self.qwen4FixtureJSON)
        }
        _ = sort
    }

    override func stopLoading() {}

    private func respond(url: URL, status: Int, data: Data) {
        let response = HTTPURLResponse(url: url, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    static let qwen4FixtureJSON = Data("""
    [{"_id":"unsloth/Qwen4-7B-Chat-GGUF","modelId":"unsloth/Qwen4-7B-Chat-GGUF",
      "author":"unsloth","downloads":12345,"likes":67,
      "lastModified":"2026-12-01T10:00:00.000Z",
      "tags":["gguf","llama.cpp","chat"],
      "siblings":[{"rfilename":"Qwen4-7B-Chat-Q4_K_M.gguf","size":4350000000},
                  {"rfilename":"README.md"}]}]
    """.utf8)
}

private func makeMockClient() -> HuggingFaceSearchClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockHuggingFaceURLProtocol.self]
    return HuggingFaceSearchClient(session: URLSession(configuration: config))
}

// MARK: - Tests

struct HuggingFaceSearchClientTests {
    @Test func searchReturnsResults() async throws {
        let client = makeMockClient()
        // Unique marker: the shared recorded-request log also receives
        // "Qwen4" queries from ModelLibrarySearchTests (at limit=20), so a
        // plain "Qwen4" filter could pick up another suite's request and make
        // the limit assertion below flaky.
        let results = try await client.search(query: "Qwen4-returns-results", sort: .downloads, limit: 10)
        #expect(!results.isEmpty)
        #expect(results[0].id.contains("Qwen4"))

        let result = try #require(results.first)
        #expect(result.id == "unsloth/Qwen4-7B-Chat-GGUF")
        #expect(result.author == "unsloth")
        #expect(result.downloads == 12345)
        #expect(result.likes == 67)
        #expect(result.lastModified == "2026-12-01T10:00:00.000Z")
        #expect(result.tags == ["gguf", "llama.cpp", "chat"])
        #expect(result.siblings.count == 2)
        #expect(result.siblings[0].filename == "Qwen4-7B-Chat-Q4_K_M.gguf")
        #expect(result.siblings[0].size == 4_350_000_000)
        // Files without a reported size (e.g. LFS pointers omitted) stay nil.
        #expect(result.siblings[1].size == nil)

        // The request must carry the sort and limit we asked for.
        let requests = MockHuggingFaceURLProtocol.requests(forMarker: "Qwen4-returns-results")
        let query = try #require(requests.last?.url).query ?? ""
        #expect(query.contains("sort=downloads"))
        #expect(query.contains("limit=10"))
    }

    @Test func searchHandlesEmptyResults() async throws {
        let client = makeMockClient()
        let results = try await client.search(query: "xyznonexistent123", sort: .downloads, limit: 10)
        #expect(results.isEmpty)
    }

    @Test func searchHandlesSpecialCharacters() async throws {
        let client = makeMockClient()
        // Spaces and slashes must survive URL construction: the mock decodes
        // the query items back and only matches the marker if encoding
        // round-tripped correctly.
        let results = try await client.search(query: "Qwen 4/B", sort: .downloads, limit: 10)
        #expect(!results.isEmpty)

        let requests = MockHuggingFaceURLProtocol.requests(forMarker: "Qwen%204")
        #expect(!requests.isEmpty)
        let url = try #require(requests.last?.url)
        let searchItem = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "search" })
        #expect(searchItem?.value == "Qwen 4/B")
    }

    @Test func searchThrowsOnServerError() async throws {
        let client = makeMockClient()
        await #expect(throws: HuggingFaceSearchClient.SearchError.self) {
            _ = try await client.search(query: "servererror", sort: .downloads, limit: 10)
        }
    }

    @Test func searchThrowsOnMalformedJSON() async throws {
        let client = makeMockClient()
        await #expect(throws: HuggingFaceSearchClient.SearchError.self) {
            _ = try await client.search(query: "malformedjson", sort: .downloads, limit: 10)
        }
    }

    @Test func searchThrowsOnWrongJSONShape() async throws {
        let client = makeMockClient()
        await #expect(throws: HuggingFaceSearchClient.SearchError.self) {
            _ = try await client.search(query: "wrongshape", sort: .downloads, limit: 10)
        }
    }

    @Test func sortRawValuesMatchHFAPISorting() {
        #expect(HuggingFaceSearchSort.lastModified.rawValue == "lastModified")
        #expect(HuggingFaceSearchSort.downloads.rawValue == "downloads")
        // `created` is rejected by the live HF API (HTTP 400); `createdAt` is the
        // parameter the API actually accepts.
        #expect(HuggingFaceSearchSort.created.rawValue == "createdAt")
        #expect(HuggingFaceSearchSort.likes.rawValue == "likes")
    }

    @Test func searchSendsLikesSort() async throws {
        // #22: the likes sort reaches the API as `sort=likes`.
        let client = makeMockClient()
        _ = try await client.search(query: "Qwen4-likes-sort", sort: .likes, limit: 5)
        let requests = MockHuggingFaceURLProtocol.requests(forMarker: "Qwen4-likes-sort")
        let query = try #require(requests.last?.url).query ?? ""
        #expect(query.contains("sort=likes"))
    }

    @Test func parseUsesReadableModelId() throws {
        let json = """
        [{
          "_id": "661f97d0b00f5f1f620c4f25",
          "id": "meta-llama/Meta-Llama-3-8B-Instruct",
          "modelId": "meta-llama/Meta-Llama-3-8B-Instruct",
          "author": "meta-llama",
          "downloads": 558685,
          "likes": 7268,
          "lastModified": "2024-04-17T09:35:12.000Z",
          "tags": ["llama"],
          "siblings": []
        }]
        """
        let data = json.data(using: .utf8)!
        let results = try HuggingFaceSearchClient.parse(models: data)

        #expect(results.count == 1)
        #expect(results[0].id == "meta-llama/Meta-Llama-3-8B-Instruct")
    }

    @Test func parseReadsPipelineTag() throws {
        let json = """
        [{
          "id": "meta-llama/Meta-Llama-3-8B-Instruct",
          "pipeline_tag": "text-generation",
          "siblings": []
        }, {
          "id": "stabilityai/sd-turbo",
          "siblings": []
        }]
        """
        let data = json.data(using: .utf8)!
        let results = try HuggingFaceSearchClient.parse(models: data)

        #expect(results.count == 2)
        #expect(results[0].pipelineTag == "text-generation")
        #expect(results[1].pipelineTag == nil)
    }

    @Test func searchErrorsHaveLocalizedDescriptions() {
        let errors: [HuggingFaceSearchClient.SearchError] = [
            .invalidURL,
            .networkError(URLError(.notConnectedToInternet)),
            .networkError(URLError(.timedOut)),
            .parsingError(URLError(.badServerResponse)),
            .noResults
        ]
        for error in errors {
            let description = error.localizedDescription
            #expect(!description.isEmpty)
            // The generic bridged message must never leak to the UI.
            #expect(!description.contains("The operation couldn't be completed"))
        }
    }
}