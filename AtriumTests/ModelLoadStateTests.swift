import Testing
import Foundation
@testable import Atrium

/// Pure state-machine tests for the model-load UX (issue #35): transition
/// rules keyed on model path, chip-kind matrix, and resident-byte formatting.
struct ModelLoadStateTests {
    // MARK: Rules: path-keyed transitions

    @Test func rulesAlreadyLoadedOnPathMatch() {
        let state = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(ModelLoadRules.action(current: state, requestedPath: "/a") == .alreadyLoaded)
    }

    @Test func rulesAwaitExistingWhileLoadingSamePath() {
        let state = ModelLoadState.loading(modelID: "m1", displayName: "M1", modelPath: "/a", progress: 0.5)
        #expect(ModelLoadRules.action(current: state, requestedPath: "/a") == .awaitExisting)
    }

    @Test func rulesCancelAndReplaceOnDifferentPath() {
        let state = ModelLoadState.loading(modelID: "m1", displayName: "M1", modelPath: "/a", progress: nil)
        #expect(ModelLoadRules.action(current: state, requestedPath: "/b") == .cancelAndReplace)
    }

    @Test func rulesStartFreshFromIdleErrorAndOtherLoaded() {
        #expect(ModelLoadRules.action(current: .idle, requestedPath: "/a") == .startFresh)
        let error = ModelLoadState.error(modelID: "m1", displayName: "M1", message: "boom")
        #expect(ModelLoadRules.action(current: error, requestedPath: "/a") == .startFresh)
        let otherLoaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 10)
        #expect(ModelLoadRules.action(current: otherLoaded, requestedPath: "/b") == .startFresh)
    }

    // MARK: Chip kind matrix

    @Test func chipKindMatchesLoadedLoadingError() {
        let loaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(loaded.chipKind(for: "m1") == .loaded(residentBytes: 100))
        let loading = ModelLoadState.loading(modelID: "m1", displayName: "M1", modelPath: "/a", progress: 0.25)
        #expect(loading.chipKind(for: "m1") == .loading(progress: 0.25))
        let failed = ModelLoadState.error(modelID: "m1", displayName: "M1", message: "boom")
        #expect(failed.chipKind(for: "m1") == .failed)
    }

    @Test func chipKindPlainForNilModelID() {
        let loaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(loaded.chipKind(for: nil) == .plain)
        #expect(ModelLoadState.idle.chipKind(for: nil) == .plain)
    }

    @Test func chipKindNotLoadedForOtherModelResident() {
        let loaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(loaded.chipKind(for: "m2") == .notLoaded)
        let failed = ModelLoadState.error(modelID: "m1", displayName: "M1", message: "boom")
        #expect(failed.chipKind(for: "m2") == .notLoaded)
        #expect(ModelLoadState.idle.chipKind(for: "m2") == .notLoaded)
    }

    // MARK: Loaded accessors

    @Test func loadedAccessorsExposeResidentModel() {
        let loaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(loaded.loadedModelID == "m1")
        #expect(loaded.loadedModelPath == "/a")
        #expect(ModelLoadState.idle.loadedModelID == nil)
        #expect(ModelLoadState.idle.loadedModelPath == nil)
        let loading = ModelLoadState.loading(modelID: "m1", displayName: "M1", modelPath: "/a", progress: nil)
        #expect(loading.loadedModelID == nil)
        #expect(loading.loadedModelPath == nil)
        let failed = ModelLoadState.error(modelID: "m1", displayName: "M1", message: "boom")
        #expect(failed.loadedModelID == nil)
        #expect(failed.loadedModelPath == nil)
    }

    // MARK: Formatting

    @Test func formatResidentGB() {
        // Qualified: the test method itself shadows the global function inside
        // this struct's scope.
        #expect(Atrium.formatResidentGB(4_200_000_000) == "4.2 GB")
        #expect(Atrium.formatResidentGB(0) == "0.0 GB")
    }
}