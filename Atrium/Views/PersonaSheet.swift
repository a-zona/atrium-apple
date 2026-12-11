import SwiftUI
import SwiftData

/// Per-chat system prompt with built-in presets (spec §5.5).
struct PersonaSheet: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: String

    init(chat: Chat) {
        self.chat = chat
        _prompt = State(initialValue: chat.systemPrompt ?? "")
    }

    private static let presets: [(name: String, prompt: String)] = [
        ("General", ""),
        ("Brainstorm", "You are a supportive brainstorming partner. Generate diverse ideas, build on the user's thinking, and ask clarifying questions."),
        ("Teacher", "You are a patient teacher. Explain concepts clearly with examples and check understanding."),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ForEach(Self.presets, id: \.name) { preset in
                        Button {
                            prompt = preset.prompt
                        } label: {
                            HStack {
                                Text(preset.name)
                                Spacer()
                                if prompt == preset.prompt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Section("Custom prompt") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 120)
                }
            }
            .navigationTitle("Persona")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        ChatRepository.setSystemPrompt(
                            trimmed.isEmpty ? nil : trimmed,
                            for: chat,
                            in: modelContext
                        )
                        dismiss()
                    }
                }
            }
        }
    }
}
