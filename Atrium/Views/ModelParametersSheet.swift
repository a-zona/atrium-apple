import SwiftUI

/// Edits a model's per-model generation parameters (temperature, max tokens,
/// context length). On Save it persists to the shared registry, resets the
/// engine's cached context so the next generation reloads with the new
/// parameters, and calls `onSaved` so the chat rebuilds its view model with a
/// freshly-resolved engine (the composer draft is dropped — the same accepted
/// behavior as switching models; history lives in SwiftData and is kept).
struct ModelParametersSheet: View {
    let model: InstalledModel
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var temperature: Double
    @State private var maxTokens: Double
    @State private var contextLength: Double

    init(model: InstalledModel, onSaved: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        _temperature = State(initialValue: model.temperature ?? 0.7)
        _maxTokens = State(initialValue: Double(model.maxTokens ?? 1024))
        _contextLength = State(initialValue: Double(model.contextLength))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Temperature")
                            Spacer()
                            Text(String(format: "%.1f", temperature))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $temperature, in: 0...2, step: 0.1)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Generation")
                } footer: {
                    Text("Lower is more focused and deterministic; higher is more creative and varied.")
                }

                Section {
                    stepperRow(title: "Max tokens", value: $maxTokens, range: 128...8192, step: 128)
                    stepperRow(title: "Context length", value: $contextLength, range: 1024...131072, step: 1024)
                } header: {
                    Text("Limits")
                } footer: {
                    Text("Context length is fixed when the model loads — changing it reloads the model on the next message. Larger contexts use more memory; fit grading assumes ~4K.")
                }
            }
            .navigationTitle("Model Parameters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
    }

    private func stepperRow(title: String, value: Binding<Double>,
                            range: ClosedRange<Double>, step: Double) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private func save() {
        var updated = model
        updated.temperature = temperature
        updated.maxTokens = Int(maxTokens)
        updated.contextLength = Int(contextLength)
        // Persist through the same registry the engine resolves from, so the
        // rebuilt view model picks the new parameters up.
        try? AppServices.shared.engineProvider.registry.register(updated)
        // Context length / max tokens are fixed at context creation — drop the
        // cached context so the next generation reloads with them.
        LlamaEngine.resetContextCache()
        dismiss()
        onSaved()
    }
}