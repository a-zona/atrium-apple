import SwiftUI

/// The model status chip in the chat nav bar (spec §Chip): replaces the old
/// model-name caption with a live readout of the chat's resolved model's load
/// state — resident (green dot + GB readout), loading (spinner + percent when
/// the engine reports progress), failed (red triangle), or not loaded (hollow
/// circle; a brief transient before the chat-open auto-load kicks in). The
/// whole chip is the tap target and opens the model picker.
///
/// Pure by construction (Task 6 ruling): the caller supplies the display name
/// and the resolved model id from the engine it resolved — `nil` for a
/// mock-resolved chat, the registry id otherwise. The chip itself only reads
/// the coordinator's observable state: `ModelLoadCoordinator` is `@Observable`
/// and `body` reads `coordinator.state`, so Observation tracks the dependency
/// and any load transition re-renders the chip.
struct ModelStatusChip: View {
    let displayName: String
    /// The chat's resolved model id; `nil` for a mock-resolved chat, which
    /// renders `.plain` (name only — there is no real model to track).
    let resolvedModelID: String?
    let onTap: () -> Void

    private let coordinator = ModelLoadCoordinator.shared

    init(displayName: String, resolvedModelID: String?, onTap: @escaping () -> Void) {
        self.displayName = displayName
        self.resolvedModelID = resolvedModelID
        self.onTap = onTap
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                leadingIndicator
                Text(displayName)
                trailingDetail
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    /// The chip's presentation kind for this state and the chat's model —
    /// read here (MainActor) so Observation tracks `coordinator.state`.
    private var chipKind: ModelChipKind {
        coordinator.state.chipKind(for: resolvedModelID)
    }

    @ViewBuilder
    private var leadingIndicator: some View {
        switch chipKind {
        case .loaded:
            Circle()
                .fill(.green)
                .frame(width: 6, height: 6)
        case .loading(let progress):
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.red)
        case .notLoaded:
            Circle()
                .strokeBorder(.secondary, lineWidth: 1)
                .frame(width: 6, height: 6)
        case .plain:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingDetail: some View {
        switch chipKind {
        case .loaded(let residentBytes):
            Text(" · " + Atrium.formatResidentGB(residentBytes))
        case .loading(let progress):
            if let progress {
                Text(" \(Int((progress * 100).rounded()))%")
            }
        case .failed:
            Text(" · Load failed")
                .foregroundStyle(.red)
        case .notLoaded, .plain:
            EmptyView()
        }
    }
}