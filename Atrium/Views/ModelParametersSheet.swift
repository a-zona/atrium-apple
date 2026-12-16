import SwiftUI

/// Edits a model's per-model generation and sampling parameters (temperature,
/// top-k, top-p, seed, max tokens, context length). On Save it persists to the
/// shared registry, resets the engine's cached context when a reload-affecting
/// parameter changed (context length or max tokens — samplers and temperature
/// are picked up per generation), and calls `onSaved` so the chat rebuilds its
/// view model with a freshly-resolved engine (the composer draft is dropped —
/// the same accepted behavior as switching models; history lives in SwiftData
/// and is kept).
struct ModelParametersSheet: View {
    let model: InstalledModel
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var temperature: Double
    @State private var maxTokens: Double
    @State private var contextLength: Double
    @State private var topK: Double
    @State private var topP: Double
    @State private var seedText: String
    /// Set when the registry write fails; the sheet stays open so the user
    /// isn't shown stale parameters as if they had saved.
    @State private var saveError: String?

    init(model: InstalledModel, onSaved: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        _temperature = State(initialValue: model.temperature ?? 0.7)
        _maxTokens = State(initialValue: Double(model.maxTokens ?? 1024))
        _contextLength = State(initialValue: Double(model.contextLength))
        _topK = State(initialValue: Double(model.topK ?? 0))
        _topP = State(initialValue: model.topP ?? 1.0)
        _seedText = State(initialValue: String(model.seed ?? 1234))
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
                    stepperRow(title: "Top-k", value: $topK, range: 0...200, step: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Top-p")
                            Spacer()
                            Text(String(format: "%.2f", topP))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $topP, in: 0...1, step: 0.05)
                    }
                    .padding(.vertical, 4)
                    HStack {
                        Text("Seed")
                        Spacer()
                        TextField("1234", text: $seedText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                    }
                } header: {
                    Text("Sampling")
                } footer: {
                    Text("Top-k and top-p trim the candidate tokens before sampling — 0 and 1.0 turn them off. The seed makes sampling deterministic; 1234 is the default.")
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
            .onChange(of: contextLength) { _, newValue in
                // Keep max tokens within the context length as it changes, so
                // the steppers never present an unusable combination.
                if maxTokens > newValue { maxTokens = newValue }
            }
            .alert("Save Failed", isPresented: .constant(saveError != nil)) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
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

    /// Parses the seed field. Blank text means "use `fallback`"; otherwise the
    /// text must be a whole number in UInt32's range, else nil — the caller
    /// surfaces an error rather than silently saving a fallback (F5, #14).
    static func resolveSeed(_ text: String, fallback: UInt32) -> UInt32? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return fallback }
        return UInt32(trimmed)
    }

    private func save() {
        var updated = model
        let newContextLength = Int(contextLength)
        // A completion can't usefully run past the physical context, so clamp
        // max tokens to the context length.
        let newMaxTokens = min(Int(maxTokens), newContextLength)
        updated.temperature = temperature
        updated.maxTokens = newMaxTokens
        updated.contextLength = newContextLength
        updated.topK = Int(topK)
        updated.topP = topP
        guard let seedValue = Self.resolveSeed(seedText, fallback: model.seed ?? 1234) else {
            saveError = "Seed must be a whole number between 0 and 4,294,967,295."
            return
        }
        updated.seed = seedValue

        do {
            try AppServices.shared.engineProvider.registry.register(updated)
        } catch {
            // Surface the failure and keep the sheet open — never dismiss as if
            // the change stuck when the registry write failed.
            saveError = "Couldn't save these parameters: \(error.localizedDescription)"
            return
        }

        // Only a context-length or max-tokens change needs a reload (both are
        // fixed at context creation). A temperature-only change is read per
        // generation, so skip the reload for it.
        let limitsChanged = newContextLength != model.contextLength
            || newMaxTokens != (model.maxTokens ?? 1024)
        if limitsChanged {
            LlamaEngine.resetContextCache()
        }
        dismiss()
        onSaved()
    }
}
