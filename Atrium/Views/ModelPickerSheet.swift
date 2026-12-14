import SwiftUI
import SwiftData

/// Per-chat model picker (spec §4.3). Selection writes chat.modelID; the
/// transcript view is keyed on it upstream, so switching models rebuilds the
/// ChatViewModel (composer draft is lost — documented behavior).
///
/// Each installed model is graded against the device's available memory
/// (FitGrader) and shown with the shared DeviceFitBadge. Selecting a
/// "Not recommended" model asks for confirmation first — it is likely to fail
/// to load with an out-of-memory error.
struct ModelPickerSheet: View {
    @Binding var modelID: String?
    let onManageModels: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private let provider = AppServices.shared.engineProvider
    /// Probed once per sheet presentation; FitGrader grades against it.
    private let profile = DeviceProfileProvider.current()
    /// A "Not recommended" model awaiting the user's confirm-before-load choice.
    @State private var pendingOversized: InstalledModel?

    var body: some View {
        NavigationStack {
            List {
                Section("Model") {
                    Button {
                        modelID = nil
                        dismiss()
                    } label: {
                        row(title: "Mock (no model)", subtitle: "Plan 1 placeholder engine",
                            selected: modelID == nil)
                    }
                    ForEach(provider.installedModels()) { model in
                        Button {
                            select(model)
                        } label: {
                            row(title: model.displayName,
                                subtitle: "\(model.sizeBytes / 1_000_000) MB · \(model.source)",
                                selected: modelID == model.id,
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

    /// Selects a model, routing a "Not recommended" one through a confirmation
    /// first because it is likely to fail to load.
    private func select(_ model: InstalledModel) {
        if case .notRecommended = fit(for: model) {
            pendingOversized = model
        } else {
            modelID = model.id
            dismiss()
        }
    }

    private func fit(for model: InstalledModel) -> DeviceFit {
        FitGrader.grade(fileSizeBytes: model.sizeBytes, profile: profile)
    }

    private var confirmingOversized: Binding<Bool> {
        Binding(get: { pendingOversized != nil },
                set: { if !$0 { pendingOversized = nil } })
    }

    private func row(title: String, subtitle: String, selected: Bool, fit: DeviceFit? = nil) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if let fit {
                    DeviceFitBadge(fit: fit)
                }
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
    }
}