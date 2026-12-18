import Testing
import Foundation
@testable import Atrium

/// Task 3 (issue #35): ModelLoadCoordinator — the observable single source of
/// truth for which model is resident, plus the idempotent ensureLoaded /
/// unload entry points every caller shares.
///
/// Serialized: the coordinator and LlamaEngine's context cache are
/// process-wide, so parallel suites mutating them would make assertions
/// flaky (same reasoning as LlamaEngineTests, review I-6).
@MainActor
@Suite(.serialized)
struct ModelLoadCoordinatorTests {
    // Env gating inlines the lookup (like LlamaEngineTests): the .enabled(if:)
    // autoclosure is nonisolated and cannot reference MainActor-isolated state.
    private func makeEngine(modelID: String, path: String,
                            fileSizeBytes: Int64 = 0) -> LlamaEngine {
        LlamaEngine(displayName: "Coordinator Test",
                    modelURL: URL(fileURLWithPath: path),
                    contextLength: 2048, maxTokens: 64, temperature: 0.7,
                    modelID: modelID, fileSizeBytes: fileSizeBytes)
    }

    // MARK: - Unconditional (no model file required)

    @Test func unloadFromIdleIsSafe() {
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        coordinator.unload()   // repeated unload stays safe
        #expect(coordinator.state == .idle)
        #expect(LlamaEngine.loadedModelPath == nil)
    }

    @Test func ensureLoadedMissingModelPublishesErrorAndUnloadClearsIt() async {
        // The only non-idle state reachable without a model file: a load that
        // can never succeed (missing path) drives the coordinator to .error —
        // proving the failure path publishes state and that unload() resets
        // it. (The .loaded variant of the brief's unloadClearsLoadedState
        // needs a real model — covered by the gated unloadFreesCache below.)
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        let engine = makeEngine(modelID: "missing-model", path: "/nonexistent/model.gguf")
        var caught: (any Error)?
        do {
            _ = try await coordinator.ensureLoaded(for: engine)
            Issue.record("expected ensureLoaded to throw for a missing model file")
        } catch {
            caught = error
        }
        guard let error = caught as? LlamaEngineError else {
            Issue.record("expected LlamaEngineError, got \(String(describing: caught))")
            return
        }
        guard case .modelLoadFailed = error else {
            Issue.record("expected .modelLoadFailed, got \(error)")
            return
        }
        guard case .error(let modelID, _, let message) = coordinator.state else {
            Issue.record("expected .error state, got \(coordinator.state)")
            return
        }
        #expect(modelID == "missing-model")
        #expect(!message.isEmpty)
        coordinator.unload()
        #expect(coordinator.state == .idle)
        #expect(LlamaEngine.loadedModelPath == nil)
    }

    // MARK: - Real-model integration (env-gated, like LlamaEngineTests)

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func ensureLoadedPublishesLoadedState() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        // fileSizeBytes is a sentinel: Task 4 wires the registry's real value;
        // this test proves the plumbing into .loaded.
        let engine = makeEngine(modelID: "coordinator-test", path: path, fileSizeBytes: 4_096)
        _ = try await coordinator.ensureLoaded(for: engine)
        guard case .loaded(let modelID, let displayName, let modelPath, let residentBytes) = coordinator.state else {
            Issue.record("expected .loaded, got \(coordinator.state)")
            return
        }
        #expect(modelID == "coordinator-test")
        #expect(displayName == "Coordinator Test")
        #expect(modelPath == path)
        #expect(residentBytes == 4_096)
        #expect(LlamaEngine.loadedModelPath == path)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func ensureLoadedSameModelDoesNotReload() async throws {
        // Preflight ruling: rules key on PATH (cache identity), so the same
        // file under a different modelID is alreadyLoaded — the SAME context
        // instance comes back, not a reload. (A true cancel-and-replace needs
        // two distinct paths; see the gated test below.)
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        let contextA = try await coordinator.ensureLoaded(
            for: makeEngine(modelID: "instance-a", path: path))
        let contextB = try await coordinator.ensureLoaded(
            for: makeEngine(modelID: "instance-b", path: path))
        #expect(contextA === contextB)
        #expect(coordinator.state.loadedModelPath == path)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil
                 && ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL_2"] != nil))
    func ensureLoadedDifferentModelReplaces() async throws {
        let pathA = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let pathB = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL_2"])
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        _ = try await coordinator.ensureLoaded(for: makeEngine(modelID: "model-a", path: pathA))
        _ = try await coordinator.ensureLoaded(for: makeEngine(modelID: "model-b", path: pathB))
        #expect(coordinator.state.loadedModelPath == pathB)
        #expect(LlamaEngine.loadedModelPath == pathB)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func unloadFreesCache() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let coordinator = ModelLoadCoordinator.shared
        coordinator.unload()
        _ = try await coordinator.ensureLoaded(for: makeEngine(modelID: "to-free", path: path))
        #expect(LlamaEngine.loadedModelPath == path)
        coordinator.unload()
        #expect(coordinator.state == .idle)
        #expect(LlamaEngine.loadedModelPath == nil)
    }
}
