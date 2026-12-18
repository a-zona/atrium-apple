import Foundation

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