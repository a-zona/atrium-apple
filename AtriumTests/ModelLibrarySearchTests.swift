import Testing
import Foundation
@testable import Atrium

// MARK: - Search-state tests (UX search feature, Task 2)
//
// Two documented deviations from the task brief, both forced:
//
// 1. No live network. The brief's tests construct the VM via `makeDefault()`
//    with the brief's hard-coded `HuggingFaceSearchClient()`, which would hit
//    huggingface.co from the test runner. The global plan constraint forbids
//    network calls in tests ("mock or inject dependencies"), so the VM takes
//    its search client as an injectable init parameter (default = the real
//    client) and these tests inject a mock-session client built on
//    `MockHuggingFaceURLProtocol` — the same fixture
//    `HuggingFaceSearchClientTests` uses.
//
// 2. Settable state. The brief declared the search properties `private(set)`,
//    but its own tests assign `vm.searchQuery` / `vm.searchResults` from this
//    file; `private(set)` does not compile across files even with
//    `@testable import` (testable raises internal, never private).
//    searchQuery/searchResults/searchSort are therefore plain `var`s;
//    isSearching/searchError stay `private(set)`.
//
// All #expect assertions are verbatim from the brief; one additional test at
// the bottom proves the mock round trip (the brief's searchUpdatesState would
// also pass if search() did nothing).

@MainActor
struct ModelLibrarySearchTests {
    private func makeMockClient() -> HuggingFaceSearchClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockHuggingFaceURLProtocol.self]
        return HuggingFaceSearchClient(session: URLSession(configuration: config))
    }

    @Test func searchUpdatesState() async throws {
        let vm = ModelLibraryViewModel.makeDefault(searchClient: makeMockClient())
        #expect(vm.searchQuery == "")
        #expect(vm.searchResults.isEmpty)
        #expect(vm.isSearching == false)

        vm.searchQuery = "Qwen4"
        await vm.search()

        #expect(vm.isSearching == false)  // search completed
        // Results may be empty in the test environment, but state should be consistent
    }

    @Test func clearSearchResetsState() async throws {
        let vm = ModelLibraryViewModel.makeDefault(searchClient: makeMockClient())
        vm.searchQuery = "test"
        vm.searchResults = []  // simulate having results
        vm.clearSearch()

        #expect(vm.searchQuery == "")
        #expect(vm.searchResults.isEmpty)
        #expect(vm.searchError == nil)
    }

    @Test func searchWithEmptyQueryClearsResults() async throws {
        let vm = ModelLibraryViewModel.makeDefault(searchClient: makeMockClient())
        vm.searchQuery = ""
        await vm.search()

        #expect(vm.searchResults.isEmpty)
        #expect(vm.searchError == nil)
    }

    // Addition beyond the brief: with the mock client the round trip is
    // deterministic, so prove a successful search actually populates state
    // through the VM. Unique marker keeps the shared request log decoupled
    // from searchUpdatesState's "Qwen4" requests (tests run in parallel).
    @Test func successfulSearchPopulatesResults() async throws {
        let vm = ModelLibraryViewModel.makeDefault(searchClient: makeMockClient())
        vm.searchQuery = "Qwen4-vm-roundtrip"
        await vm.search()

        #expect(vm.isSearching == false)
        #expect(vm.searchError == nil)
        #expect(!vm.searchResults.isEmpty)
        #expect(vm.searchResults.first?.id == "unsloth/Qwen4-7B-Chat-GGUF")
        let requests = MockHuggingFaceURLProtocol.requests(forMarker: "Qwen4-vm-roundtrip")
        #expect(requests.count == 1)
    }
}