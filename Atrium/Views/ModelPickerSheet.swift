import SwiftUI
import SwiftData

/// Per-chat model picker (spec §4.3). Selection writes chat.modelID; the
/// transcript view is keyed on it upstream, so switching models rebuilds the
/// ChatViewModel (composer draft is lost — documented behavior).
struct ModelPickerSheet: View {
    @Binding var modelID: String?
    let onManageModels: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private let provider = AppServices.shared.engineProvider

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
                            modelID = model.id
                            dismiss()
                        } label: {
                            row(title: model.displayName,
                                subtitle: "\(model.sizeBytes / 1_000_000) MB · \(model.source)",
                                selected: modelID == model.id)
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
    }

    private func row(title: String, subtitle: String, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
    }
}
