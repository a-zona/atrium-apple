import SwiftUI

struct TagEditorSheet: View {
    let existingTag: Tag?
    let onSave: (String, String) -> Void  // (name, colorHex)
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var colorHex: String

    init(existingTag: Tag? = nil, onSave: @escaping (String, String) -> Void) {
        self.existingTag = existingTag
        self.onSave = onSave
        _name = State(initialValue: existingTag?.name ?? "")
        _colorHex = State(initialValue: existingTag?.colorHex ?? TagPalette.colors[6])
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Tag name", text: $name)
                Section("Color") {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 12), count: 6), spacing: 12) {
                        ForEach(TagPalette.colors, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay {
                                    if hex == colorHex {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { colorHex = hex }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(existingTag == nil ? "New Tag" : "Edit Tag")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onSave(trimmed, colorHex)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
