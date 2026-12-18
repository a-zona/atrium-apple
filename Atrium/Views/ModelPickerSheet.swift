import SwiftUI
import SwiftData

/// Per-chat model picker (spec §4.3). Selection writes through the
/// `modelID` binding into ChatTranscriptView's `selectModel` choke point
/// (Task 5): the chat's model id is saved, the engine rebinds in place (the
/// composer draft survives — no view rebuild), and the model load is
/// prefetched through `ModelLoadCoordinator`, so picking a model that is
/// already loaded is instant (`ensureLoaded` is a no-op on a resident model).
///
/// The sheet is state-aware (Task 7):
/// - an "In memory" section (first, hidden when nothing is resident) shows
///   the coordinator's loaded model with an Eject button;
/// - checkmarks track the chat's *resolved* model (`resolvedModelID`,
///   nil = mock resolution), not the raw binding — the Mock row matches a
///   mock-resolved chat;
/// - the "may not run" alert is suppressed for a model that is already
///   resident: it demonstrably loaded on this device, so the fit grade is
///   stale for it.
///
/// Each installed model is graded against the device's available memory
/// (FitGrader) and shown with the shared DeviceFitBadge.
struct ModelPickerSheet: View {
    @Binding var modelID: String?
    /// The chat's resolved model id; `nil` for a mock-resolved chat. Drives
    /// the checkmarks — `nil` matches the Mock row only.
    let resolvedModelID: String?
    /// Ejects the resident model. Chat-side wiring stops generation, unloads
    /// via the coordinator, and toasts; the sheet then dismisses so the toast
    /// is visible.
    let onEject: (() -> Void)?
    let onManageModels: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private let provider = AppServices.shared.engineProvider
    /// Probed once per sheet presentation; FitGrader grades against it.
    private let profile = DeviceProfileProvider.current()
    /// A "Not recommended" model awaiting the user's confirm-before-load choice.
    @State private var pendingOversized: InstalledModel?

    // MARK: Pure rules (internal for @testable tests)

    /// Whether selecting a model must route through the "may not run"
    /// confirmation. True only for a `.notRecommended` fit that is NOT
    /// resident: a resident model loaded successfully on this device, so the
    /// grade is stale for it and selecting it is safe (Task 7 alert
    /// suppression).
    static func shouldConfirmOversized(fit: DeviceFit, isResident: Bool) -> Bool {
        if case .notRecommended = fit { return !isResident }
        return false
    }

    /// Whether a picker row carries the checkmark: its model id equals the
    /// chat's resolved model id. `nil == nil` is the Mock row matching a
    /// mock-resolved chat; a nil resolved id never matches an installed
    /// model's row.
    static func checkmarkMatches(rowModelID: String?, resolvedModelID: String?) -> Bool {
        rowModelID == resolvedModelID
    }

    var body: some View {
        NavigationStack {
            List {
                if let resident {
                    Section("In memory") {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(resident.displayName)
                                Text("\(Atrium.formatResidentGB(resident.residentBytes)) resident")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Eject") {
                                onEject?()
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .foregroundStyle(.red)
                        }
                    }
                }
                Section("Model") {
                    Button {
                        modelID = nil
                        dismiss()
                    } label: {
                        row(title: "Mock (no model)", subtitle: "Plan 1 placeholder engine",
                            checked: Self.checkmarkMatches(rowModelID: nil,
                                                           resolvedModelID: resolvedModelID))
                    }
                    ForEach(provider.installedModels()) { model in
                        Button {
                            select(model)
                        } label: {
                            row(title: model.displayName,
                                subtitle: "\(model.sizeBytes / 1_000_000) MB · \(model.source)",
                                checked: Self.checkmarkMatches(rowModelID: model.id,
                                                               resolvedModelID: resolvedModelID),
                                fit: fit(for: model))
                        }
                    }
                }
                if onManageModels != nil {
                    Section {
                        Button("Manage Models…", action: { dismiss(); onManageModels?() })
                    }
                }
            }
            .navigationTitle("Model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert("This model may not run", isPresented: confirmingOversized) {
            Button("Select anyway") {
                if let model = pendingOversized {
                    modelID = model.id
                }
                pendingOversized = nil
                dismiss()
            }
            Button("Cancel", role: .cancel) { pendingOversized = nil }
        } message: {
            Text("It looks too large for the memory available to Atrium, so loading it may fail. A smaller quantization is more likely to run.")
        }
    }

    /// The resident model when the coordinator's state is `.loaded` — drives
    /// the "In memory" section (hidden otherwise). Read on the MainActor in
    /// `body`, so Observation tracks state transitions and the section
    /// appears/disappears live.
    private var resident: (displayName: String, residentBytes: Int64)? {
        if case .loaded(_, let displayName, _, let residentBytes) = ModelLoadCoordinator.shared.state {
            return (displayName, residentBytes)
        }
        return nil
    }

    /// Selects a model. A "Not recommended" model that is NOT resident routes
    /// through the confirmation first (it is likely to fail to load); a
    /// resident model selects directly regardless of its grade.
    private func select(_ model: InstalledModel) {
        let isResident = ModelLoadCoordinator.shared.state.loadedModelPath == modelPath(model)
        if Self.shouldConfirmOversized(fit: fit(for: model), isResident: isResident) {
            pendingOversized = model
        } else {
            modelID = model.id
            dismiss()
        }
    }

    /// The on-disk path of an installed model. The coordinator keys residency
    /// on path (its cache identity), so `.loaded`'s `modelPath` is compared
    /// against this — not the display name or model id.
    private func modelPath(_ model: InstalledModel) -> String {
        provider.registry.modelsDirectory
            .appendingPathComponent(model.localPath).path
    }

    private func fit(for model: InstalledModel) -> DeviceFit {
        FitGrader.grade(fileSizeBytes: model.sizeBytes, profile: profile)
    }

    private var confirmingOversized: Binding<Bool> {
        Binding(get: { pendingOversized != nil },
                set: { if !$0 { pendingOversized = nil } })
    }

    private func row(title: String, subtitle: String, checked: Bool, fit: DeviceFit? = nil) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if checked {
                    Text("Used by this chat").font(.caption2).foregroundStyle(.secondary)
                }
                if let fit {
                    DeviceFitBadge(fit: fit)
                }
            }
            Spacer()
            if checked { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
    }
}