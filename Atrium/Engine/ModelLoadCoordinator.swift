import Foundation
import Observation
import Synchronization

/// The single source of truth for "what is resident": which model the app
/// currently has loaded (or is loading), and what it costs. Every load-state
/// surface — the status chip, the coordinator's transitions, error surfacing —
/// reads from this, never from ad-hoc flags. (Issue #35.)
enum ModelLoadState: Equatable, Sendable {
    /// Nothing loaded; no load in flight.
    case idle
    /// A load is in flight. `progress` is 0...1 when the engine reports one,
    /// `nil` when it does not.
    case loading(modelID: String, displayName: String, modelPath: String, progress: Double?)
    /// A model is fully resident. `residentBytes` is its footprint once loaded.
    case loaded(modelID: String, displayName: String, modelPath: String, residentBytes: Int64)
    /// A load attempt failed. `message` is user-facing.
    case error(modelID: String, displayName: String, message: String)

    /// The modelID of the currently-resident model. Non-nil only for `.loaded`.
    var loadedModelID: String? {
        if case .loaded(let modelID, _, _, _) = self { return modelID }
        return nil
    }

    /// The on-disk path of the currently-resident model. Non-nil only for
    /// `.loaded`. Cache identity is the path, not the display name.
    var loadedModelPath: String? {
        if case .loaded(_, _, let modelPath, _) = self { return modelPath }
        return nil
    }
}

/// The coordinator's bookkeeping, extracted as a pure function for
/// testability: given the current state and the path the user just asked for,
/// what should the coordinator do? Rules key on **path** (cache identity):
/// re-requesting the resident model is a no-op, awaiting an in-flight load of
/// the same model attaches to it, and anything else starts or replaces a load.
enum ModelLoadRules {
    /// What the load coordinator should do in response to a request.
    enum LoadAction: Equatable {
        /// The requested model is already resident — do nothing.
        case alreadyLoaded
        /// The requested model is already loading — await the existing load.
        case awaitExisting
        /// A different model is loading — cancel it and start the new one.
        case cancelAndReplace
        /// Nothing relevant is resident or loading — start a fresh load.
        case startFresh
    }

    static func action(current: ModelLoadState, requestedPath: String) -> LoadAction {
        switch current {
        case .loaded(_, _, let modelPath, _):
            return modelPath == requestedPath ? .alreadyLoaded : .startFresh
        case .loading(_, _, let modelPath, _):
            return modelPath == requestedPath ? .awaitExisting : .cancelAndReplace
        case .idle, .error:
            return .startFresh
        }
    }
}

/// How the status chip (`ModelStatusChip`, Task 6) should render for a given
/// state and the model the chat actually asked for. `.plain` is the mock-chat
/// case (no real model behind it); `.notLoaded` means the chat wants a model
/// that is neither resident nor loading.
enum ModelChipKind: Equatable {
    case loaded(residentBytes: Int64)
    case loading(progress: Double?)
    case failed
    case notLoaded
    case plain
}

extension ModelLoadState {
    /// The chip presentation for this state, given the chat's requested model
    /// ID (`nil` for mock chat). Only the states whose `modelID` matches
    /// `requestedModelID` earn their own kind — anything else (idle, an error
    /// or a loaded model belonging to a *different* model) reads as
    /// `.notLoaded`.
    func chipKind(for requestedModelID: String?) -> ModelChipKind {
        guard let requestedModelID else { return .plain }
        switch self {
        case .loaded(let modelID, _, _, let residentBytes) where modelID == requestedModelID:
            return .loaded(residentBytes: residentBytes)
        case .loading(let modelID, _, _, let progress) where modelID == requestedModelID:
            return .loading(progress: progress)
        case .error(let modelID, _, _) where modelID == requestedModelID:
            return .failed
        default:
            return .notLoaded
        }
    }
}

/// Formats a resident-model footprint for display, e.g. `4_200_000_000` →
/// `"4.2 GB"` (decimal GB, one fraction digit).
func formatResidentGB(_ bytes: Int64) -> String {
    String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
}

/// Whether opening a chat should auto-start the load for its resolved model
/// (spec §Chat lifecycle: "Opening a chat auto-starts the load if its model
/// isn't resident"). True only when ALL of:
/// - the chat is backed by a real engine (not the mock fallback),
/// - resolution produced a model id (`nil` = mock resolution),
/// - the current state does not already cover that model — `.loaded`/
///   `.loading` with the same modelID. An `.error` for the same model does
///   NOT cover it, so reopening the chat retries a failed load. A state
///   covering a *different* model does not cover this one either (the
///   coordinator's cancelAndReplace handles the swap),
/// - the device fit grades as runnable — `.notRecommended` models load only
///   through the picker, where the "may not run" alert can fire (no
///   minutes-long doomed load on chat open).
enum ModelAutoLoadRule {
    static func shouldLoad(isMock: Bool, resolvedModelID: String?, state: ModelLoadState, fit: DeviceFit) -> Bool {
        guard !isMock, let resolvedModelID else { return false }
        switch state {
        case .loaded(let modelID, _, _, _), .loading(let modelID, _, _, _):
            if modelID == resolvedModelID { return false }
        case .idle, .error:
            break
        }
        if case .notRecommended = fit { return false }
        return true
    }
}

/// Thread-safe abort flag for ONE in-flight load. The progress callback
/// (llama.cpp's C load thread) reads it; the coordinator (MainActor) writes
/// it on replace/cancel/unload. `Mutex` makes it `Sendable` without an
/// `@unchecked` hole — mirrors `YieldCounter` in MockLanguageModelEngine.
/// Per-load (not shared): when load B replaces load A, only A's flag flips,
/// so B's progress keeps flowing.
private final class LoadAbortFlag: Sendable {
    private let mutex = Mutex(false)

    func requestAbort() {
        mutex.withLock { $0 = true }
    }

    var isAborted: Bool {
        mutex.withLock { $0 }
    }
}

/// The observable state machine's driver: the single source of truth for
/// which model is resident, plus the one idempotent entry point (`ensureLoaded`)
/// and the eject operation (`unload`) shared by every caller — picker
/// selection, chat-open auto-load, and the send path. (Issue #35.)
///
/// Load orchestration lives here so `generate()` stops owning loads: the
/// synchronous llama.cpp init runs OFF the MainActor (on it, every load would
/// freeze the UI), progress is published by hopping onto the MainActor, and
/// the finished context is installed into `LlamaEngine`'s cache under the
/// cache lock — never across an await.
@MainActor @Observable
final class ModelLoadCoordinator {
    static let shared = ModelLoadCoordinator()

    private(set) var state: ModelLoadState = .idle

    /// The in-flight load, if any. `task` carries the result to awaiters;
    /// `abort` is the flag that load's progress callback consults (returning
    /// false is the only way to cancel a synchronous `llama_model_load_from_file`).
    private struct InFlightLoad {
        let task: Task<LlamaContext, any Error>
        let abort: LoadAbortFlag
    }
    private var inFlight: InFlightLoad?

    /// Monotonic load identity. Every beginLoad/unload bumps it; a load whose
    /// captured generation no longer matches has been superseded and must not
    /// publish (.loading/.loaded/.error) or install into the cache — a load
    /// that failed (or even succeeded) after being replaced is not a state
    /// change for the user.
    private var loadGeneration = 0

    /// Idempotent load entry point. Returns the live context for
    /// `engine.modelURL`.
    ///
    /// - alreadyLoaded: returns the cached context; throws
    ///   `LlamaEngineError.modelLoadFailed` if the cache was externally
    ///   invalidated underneath (rare race, retryable) — rather than silently
    ///   resurrecting a model the user may have deliberately ejected.
    /// - awaitExisting: awaits the in-flight load, then re-evaluates (the
    ///   load installs its context before completing, so the next trip sees
    ///   alreadyLoaded; a failed load surfaces its error to this caller).
    /// - cancelAndReplace: aborts the in-flight load (its progress callback
    ///   returns false → llama aborts), then starts a fresh load.
    /// - startFresh: loads off the MainActor, publishing .loading(progress)
    ///   → .loaded/.error.
    func ensureLoaded(for engine: LlamaEngine) async throws -> LlamaContext {
        let requestedPath = engine.modelURL.path
        // Re-evaluate the rules every trip: state can move between decision
        // and await (another caller's beginLoad/unload), and the
        // checkCancellation between awaits is the escape hatch for a caller
        // cancelled while its load was in flight.
        while true {
            try Task.checkCancellation()
            switch ModelLoadRules.action(current: state, requestedPath: requestedPath) {
            case .alreadyLoaded:
                guard let context = LlamaEngine.cachedContext(for: engine) else {
                    throw LlamaEngineError.modelLoadFailed(requestedPath)
                }
                return context
            case .awaitExisting:
                guard let task = inFlight?.task else {
                    // Defensive fallback — unreachable by construction:
                    // beginLoad sets .loading and inFlight in the same
                    // MainActor step, and the progress hop only publishes
                    // .loading while inFlight is non-nil. Start fresh rather
                    // than spin if the invariant is ever broken.
                    _ = try await beginLoad(for: engine).value
                    continue
                }
                _ = try await task.value
                continue
            case .cancelAndReplace, .startFresh:
                _ = try await beginLoad(for: engine).value
                continue
            }
        }
    }

    /// Frees the resident model and cancels any in-flight load. State → .idle.
    /// Safe to call at any time, including with nothing loaded.
    func unload() {
        // Bump the generation FIRST: any late publish from an in-flight load
        // (a queued progress hop, a terminal hop) is now stale and gets dropped.
        loadGeneration += 1
        // The abort flag is the real cancellation for the synchronous C load;
        // Task.cancel() is cooperative and only unwinds the await machinery.
        inFlight?.abort.requestAbort()
        inFlight?.task.cancel()
        inFlight = nil
        // Drops the resident context — its deinit frees the llama resources.
        // Direct invalidate, NOT resetContextCache(): Task 4 makes
        // resetContextCache schedule a coordinator unload, so going through it
        // here would recurse (unload → resetContextCache → unload → …).
        LlamaEngine.invalidateContextCache()
        state = .idle
    }

    /// Starts (or replaces) the load for `engine` and returns the task that
    /// carries its result. Sets `.loading` and `inFlight` before returning,
    /// with no suspension in between, so no observer ever sees one without
    /// the other. Supersedes any in-flight load first: its abort flag flips
    /// (progress returns false → llama aborts) and its terminal publish is
    /// generation-guarded, so it cannot clobber this load's state.
    private func beginLoad(for engine: LlamaEngine) -> Task<LlamaContext, any Error> {
        inFlight?.abort.requestAbort()
        inFlight?.task.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let abort = LoadAbortFlag()
        let coordinator = self
        let modelID = engine.modelID ?? "unknown"
        let path = engine.modelURL.path

        let task: Task<LlamaContext, any Error> = Task.detached {
            do {
                // The synchronous llama.cpp load runs HERE, off the MainActor.
                let context = try LlamaContext(
                    modelURL: engine.modelURL,
                    maxTokens: Int32(engine.maxTokens),
                    nCtx: Int32(engine.contextLength),
                    progress: { value in
                        // Runs on the C load thread — it cannot await. Abort
                        // first: returning false is the only way to cancel a
                        // synchronous llama_model_load_from_file. Then hop to
                        // the MainActor to publish progress.
                        guard !abort.isAborted else { return false }
                        Task { @MainActor in
                            // Drop stale hops. Generation guard: a replaced or
                            // unloaded load's .loading would clobber the newer
                            // load's state. The inFlight check closes the
                            // same-generation reorder: publishLoaded publishes
                            // .loaded and clears inFlight WITHOUT bumping the
                            // generation, and MainActor jobs enqueued from
                            // different threads are not FIFO — a hop queued
                            // from the C load thread can land after .loaded.
                            // (A matching generation with inFlight non-nil is
                            // necessarily THIS load's entry: only beginLoad
                            // installs inFlight, and only alongside a bumped
                            // generation.)
                            guard generation == coordinator.loadGeneration,
                                  coordinator.inFlight != nil else { return }
                            coordinator.state = .loading(
                                modelID: modelID, displayName: engine.displayName,
                                modelPath: path, progress: value)
                        }
                        return true
                    }
                )
                // The hop is AWAITED, so this task does not complete — and its
                // awaiters do not resume — until the cache and state reflect
                // this load. Install happens under the cache lock only, never
                // across an await.
                try await coordinator.publishLoaded(context, engine: engine, generation: generation)
                return context
            } catch {
                await coordinator.publishError(engine, generation: generation,
                                               message: error.localizedDescription)
                throw error
            }
        }
        inFlight = InFlightLoad(task: task, abort: abort)
        state = .loading(modelID: modelID, displayName: engine.displayName,
                         modelPath: path, progress: nil)
        return task
    }

    /// Publishes the terminal `.loaded` state and installs the context —
    /// awaited from the detached load task, so task completion is ordered
    /// AFTER the cache and state reflect this load. Throws CancellationError
    /// when this load's generation has been superseded (replaced/unloaded): a
    /// superseded load must not become resident, and its awaiter learns it
    /// was cancelled.
    private func publishLoaded(_ context: LlamaContext, engine: LlamaEngine, generation: Int) throws {
        guard generation == loadGeneration else { throw CancellationError() }
        LlamaEngine.installContext(context, path: engine.modelURL.path)
        state = .loaded(modelID: engine.modelID ?? "unknown",
                        displayName: engine.displayName,
                        modelPath: engine.modelURL.path,
                        residentBytes: engine.fileSizeBytes)
        inFlight = nil
    }

    /// Publishes the terminal `.error` state. A load whose generation has been
    /// superseded (replaced/unloaded) is not a user-facing error — it
    /// publishes nothing; only the newest load owns `.error`.
    private func publishError(_ engine: LlamaEngine, generation: Int, message: String) {
        guard generation == loadGeneration else { return }
        state = .error(modelID: engine.modelID ?? "unknown",
                       displayName: engine.displayName,
                       message: message)
        inFlight = nil
    }
}
