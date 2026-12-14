import Testing
import Foundation
@testable import Atrium

// MARK: - Repo-browsing state + search downloads (quantization browser, Task 4)
//
// The VM is built the way ModelLibrarySearchTests builds it — mock
// URLProtocol session, no live network — but with a temp-directory
// ModelRegistry and an injected DownloadManager (as ModelLibraryViewModelTests
// does) so the search-download test never touches the real models directory.
//
// The download test uses the brief's cancel-immediately path: the task is
// registered synchronously inside startSearchDownload, so a synchronous test
// turn can assert the non-terminal -> .cancelled transition deterministically
// (DownloadTask's sticky-terminal rule keeps .cancelled stable afterwards).

// MARK: - Mock transport

// Routes on the repo ID embedded in the request path. A local fixture (not
// HFRepoFileServiceTests' shared mock) because this suite needs its own tree
// shape: b.gguf/a.gguf/c.gguf/README.md with distinct sizes.
private final class MockRepoTreeURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if url.absoluteString.contains("notfound") {
            respond(url: url, status: 404, data: Data())
        } else {
            respond(url: url, status: 200, data: Self.treeFixtureJSON)
        }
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
    [{"path":"b.gguf","size":300},
      {"path":"a.gguf","size":100},
      {"path":"c.gguf","size":200},
      {"path":"README.md","size":10}]
    """.utf8)
}

// The cancel-immediately download test never lets the transfer run; if a
// late manager work item does reach the transport, failing fast keeps the
// task in its cancelled state without writing any files.
private struct CancelImmediatelyTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        throw CancellationError()
    }
}

private struct FakePlentySpace: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? { 100_000_000_000 }
}

// MARK: - Tests

@MainActor
struct ModelLibraryRepoFilesTests {
    private func makeVM() throws -> (ModelLibraryViewModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        let catalog = Catalog(version: 1, updatedAt: "2026-12-14T00:00:00+00:00", models: [])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRepoTreeURLProtocol.self]
        let service = HFRepoFileService(session: URLSession(configuration: config))
        let manager = DownloadManager(registry: registry,
                                      transport: CancelImmediatelyTransport(),
                                      fileSpaceProbe: FakePlentySpace())
        let vm = ModelLibraryViewModel(catalog: catalog, registry: registry,
                                       downloadManager: manager,
                                       profile: DeviceProfile(availableRAMBytes: 4_000_000_000,
                                                              chipName: "test", isSimulator: false),
                                       repoFileService: service)
        return (vm, dir)
    }

    @Test func openRepoFilesPopulatesSortedGGUFFiles() async throws {
        let (vm, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }

        await vm.openRepoFiles(repoID: "sortedrepo")

        #expect(vm.repoFiles?.count == 4)
        #expect(vm.ggufFiles.map(\.sizeBytes) == [100, 200, 300])
        #expect(vm.isLoadingRepoFiles == false)
        #expect(vm.repoFilesError == nil)
    }

    @Test func openRepoFilesReportsNotFound() async throws {
        let (vm, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }

        await vm.openRepoFiles(repoID: "notfoundrepo")

        #expect(vm.repoFiles == nil)
        #expect(vm.repoFilesError != nil)
        #expect(vm.isLoadingRepoFiles == false)
    }

    @Test func startSearchDownloadRegistersTaskWithExpectedID() throws {
        let (vm, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = HFRepoFile(path: "model-Q4_K_M.gguf", sizeBytes: 5_000_000_000)
        let repoID = "bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF"

        #expect(vm.searchDownloadID(file: file, repoID: repoID) ==
                "hf-bartowski-Llama-3.1-8B-Stheno-v3.4-GGUF-model-Q4_K_M.gguf")

        vm.startSearchDownload(file, repoID: repoID)
        let id = vm.searchDownloadID(file: file, repoID: repoID)
        #expect(vm.tasks[id] != nil)
        // Registered synchronously; in this same main-actor turn nothing else
        // has run, so the task is still queued (non-terminal).
        #expect(vm.tasks[id]?.state == .queued)

        vm.cancelDownload(id: id)
        #expect(vm.tasks[id]?.state == .cancelled)
    }

    @Test func closeRepoFilesResetsState() async throws {
        let (vm, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }

        await vm.openRepoFiles(repoID: "sortedrepo")
        #expect(vm.repoFiles != nil) // precondition: the open succeeded

        vm.closeRepoFiles()

        #expect(vm.repoFiles == nil)
        #expect(vm.repoFilesError == nil)
        #expect(vm.isLoadingRepoFiles == false)
    }
}