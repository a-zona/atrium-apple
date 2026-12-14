import Testing
import Foundation
@testable import Atrium

// MARK: - Mock transport
//
// The global test constraint forbids live network calls, so these tests
// inject a URLSession whose URLProtocol routes requests deterministically
// based on the repo ID embedded in the request path. Each test uses a unique
// repo-ID marker so routing and recorded-URL lookups can't cross tests
// (Swift Testing runs tests in parallel).

final class MockHFRepoFileURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) static var recordedURLs: [URL] = []

    static func record(_ url: URL) {
        lock.lock()
        recordedURLs.append(url)
        lock.unlock()
    }

    static func recordedURLs(contains marker: String) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs.filter { $0.absoluteString.contains(marker) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.record(url)

        let absolute = url.absoluteString
        if absolute.contains("transporterror") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if absolute.contains("notfound") {
            respond(url: url, status: 404, data: Data())
            return
        }
        if absolute.contains("servererror") {
            respond(url: url, status: 500, data: Data())
            return
        }
        if absolute.contains("invalidjson") {
            respond(url: url, status: 200, data: Data("not json".utf8))
            return
        }
        if absolute.contains("nosizerepo") {
            respond(url: url, status: 200, data: Self.noSizeFixtureJSON)
            return
        }
        respond(url: url, status: 200, data: Self.treeFixtureJSON)
    }

    override func stopLoading() {}

    private func respond(url: URL, status: Int, data: Data) {
        let response = HTTPURLResponse(url: url, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    static let treeFixtureJSON = Data("""
    [{"path":"model-Q4_K_M.gguf","size":300,"lfs":{"size":300}},
      {"path":"model-Q8_0.gguf","size":100},
      {"path":"README.md","size":10}]
    """.utf8)

    static let noSizeFixtureJSON = Data("""
    [{"path":"a.gguf","lfs":{"size":42}},{"path":"b.gguf"}]
    """.utf8)
}

private func makeMockService() -> HFRepoFileService {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockHFRepoFileURLProtocol.self]
    return HFRepoFileService(session: URLSession(configuration: config))
}

// MARK: - Tests

struct HFRepoFileServiceTests {
    @Test func fetchParsesTreeEntries() async throws {
        let service = makeMockService()
        let files = try await service.files(repoID: "test/tree")

        // Response order preserved; all sized files returned (GGUF filtering
        // happens in the VM, Task 4).
        #expect(files == [
            HFRepoFile(path: "model-Q4_K_M.gguf", sizeBytes: 300),
            HFRepoFile(path: "model-Q8_0.gguf", sizeBytes: 100),
            HFRepoFile(path: "README.md", sizeBytes: 10)
        ])
    }

    @Test func fetchFallsBackToLfsSizeAndSkipsSizelessEntries() async throws {
        let service = makeMockService()
        let files = try await service.files(repoID: "nosizerepo")

        // "a.gguf" has no top-level size, only lfs.size; "b.gguf" has no size
        // at all and must be skipped (an unsized file can't be graded).
        #expect(files == [HFRepoFile(path: "a.gguf", sizeBytes: 42)])
    }

    @Test func urlKeepsRepoIDSlashesRaw() async throws {
        let service = makeMockService()
        _ = try? await service.files(repoID: "bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF")

        // The owner/name slash stays raw: that is HF's canonical path form,
        // and the %2F-encoded variant is rejected with HTTP 400 (verified
        // live 2026-12-14, see plan header). Dots and dashes preserved.
        let urls = MockHFRepoFileURLProtocol.recordedURLs(contains: "Stheno")
        let url = try #require(urls.last)
        #expect(url.absoluteString ==
                "https://huggingface.co/api/models/bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF/tree/main")
    }

    @Test func throwsNotFoundOn404() async {
        let service = makeMockService()
        do {
            _ = try await service.files(repoID: "notfoundrepo")
            Issue.record("Expected RepoFileError.notFound")
        } catch let error as HFRepoFileService.RepoFileError {
            guard case .notFound = error else {
                Issue.record("Expected .notFound, got \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test func throwsBadServerResponseOn500() async {
        let service = makeMockService()
        do {
            _ = try await service.files(repoID: "servererrorrepo")
            Issue.record("Expected RepoFileError.badServerResponse")
        } catch let error as HFRepoFileService.RepoFileError {
            guard case let .badServerResponse(statusCode) = error else {
                Issue.record("Expected .badServerResponse, got \(error)")
                return
            }
            #expect(statusCode == 500)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test func throwsParsingErrorOnInvalidJSON() async {
        let service = makeMockService()
        do {
            _ = try await service.files(repoID: "invalidjsonrepo")
            Issue.record("Expected RepoFileError.parsingError")
        } catch let error as HFRepoFileService.RepoFileError {
            guard case .parsingError = error else {
                Issue.record("Expected .parsingError, got \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test func networkErrorWrapsTransportFailure() async {
        let service = makeMockService()
        do {
            _ = try await service.files(repoID: "transporterrorrepo")
            Issue.record("Expected RepoFileError.networkError")
        } catch let error as HFRepoFileService.RepoFileError {
            guard case let .networkError(underlying) = error else {
                Issue.record("Expected .networkError, got \(error)")
                return
            }
            #expect((underlying as? URLError)?.code == .notConnectedToInternet)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    // Sibling precedent: HuggingFaceSearchClientTests'
    // searchErrorsHaveLocalizedDescriptions. Every case must carry a
    // user-facing description; the generic bridged message must never leak.
    @Test func repoFileErrorsHaveLocalizedDescriptions() {
        let errors: [HFRepoFileService.RepoFileError] = [
            .invalidURL,
            .networkError(URLError(.notConnectedToInternet)),
            .networkError(URLError(.timedOut)),
            .notFound,
            .badServerResponse(500),
            .parsingError
        ]
        for error in errors {
            let description = error.localizedDescription
            #expect(!description.isEmpty)
            // The generic bridged message must never leak to the UI.
            #expect(!description.contains("The operation couldn't be completed"))
        }
    }
}
