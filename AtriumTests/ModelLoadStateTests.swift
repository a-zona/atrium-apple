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

    // MARK: Auto-load rule matrix (chat-open auto-load, Task 6)

    @Test func autoLoadSkipsMockChat() {
        // A mock-resolved chat has no real model to load — the chip renders
        // .plain and no load starts.
        #expect(ModelAutoLoadRule.shouldLoad(isMock: true, resolvedModelID: "m1",
                                             state: .idle, fit: .great) == false)
    }

    @Test func autoLoadSkipsNilResolvedModelID() {
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: nil,
                                             state: .idle, fit: .great) == false)
    }

    @Test func autoLoadSkipsAlreadyLoadedModel() {
        let loaded = ModelLoadState.loaded(modelID: "m1", displayName: "M1", modelPath: "/a", residentBytes: 100)
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: loaded, fit: .great) == false)
    }

    @Test func autoLoadSkipsAlreadyLoadingModel() {
        let loading = ModelLoadState.loading(modelID: "m1", displayName: "M1", modelPath: "/a", progress: 0.5)
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: loading, fit: .great) == false)
    }

    @Test func autoLoadSkipsNotRecommendedFit() {
        // Spec: notRecommended-graded models load only through the picker,
        // where the "may not run" alert can fire — never via chat-open
        // auto-load (no minutes-long doomed load).
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: .idle,
                                             fit: .notRecommended("too big")) == false)
    }

    @Test func autoLoadTrueForRecommendedModelWhenIdle() {
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: .idle, fit: .great) == true)
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: .idle, fit: .usable) == true)
    }

    @Test func autoLoadTrueWhenAnotherModelIsResidentOrLoading() {
        // The state covers a *different* model, so it does not cover this
        // chat's model — ensureLoaded's cancelAndReplace handles the swap.
        let otherLoaded = ModelLoadState.loaded(modelID: "m2", displayName: "M2", modelPath: "/b", residentBytes: 10)
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: otherLoaded, fit: .usable) == true)
        let otherLoading = ModelLoadState.loading(modelID: "m2", displayName: "M2", modelPath: "/b", progress: nil)
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: otherLoading, fit: .great) == true)
    }

    @Test func autoLoadTrueAfterErrorForSameModel() {
        // .error does not *cover* the model — only .loaded/.loading do — so
        // reopening the chat retries the failed load.
        let failed = ModelLoadState.error(modelID: "m1", displayName: "M1", message: "boom")
        #expect(ModelAutoLoadRule.shouldLoad(isMock: false, resolvedModelID: "m1",
                                             state: failed, fit: .great) == true)
    }
}
