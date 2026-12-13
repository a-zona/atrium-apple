import Foundation
import SwiftData
import Observation

/// Orchestrates one chat: draft → user message → streamed assistant reply.
/// Error posture (spec §3.3): user text is never lost; failures are retryable.
@MainActor
@Observable
final class ChatViewModel {
    let chat: Chat
    private let modelContext: ModelContext
    private let engine: any LanguageModelEngine

    var draft: String = ""
    private(set) var isGenerating = false
    var streamingText: String = ""
    var lastError: String?

    private var generationTask: Task<Void, Never>?

    init(chat: Chat, modelContext: ModelContext, engine: any LanguageModelEngine) {
        self.chat = chat
        self.modelContext = modelContext
        self.engine = engine
    }

    var messages: [Message] {
        chat.messages.sorted { $0.createdAt < $1.createdAt }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        lastError = nil
        streamingText = ""
        ChatRepository.appendMessage(role: .user, content: text, to: chat, in: modelContext)
        isGenerating = true
        let task = Task { await runGeneration() }
        generationTask = task
        await task.value
    }

    func stop() {
        generationTask?.cancel()
    }

    /// Re-runs generation from persisted history without appending a new user
    /// message (spec §5.4 retry). Clears lastError first.
    func retryLast() async {
        guard !isGenerating else { return }
        lastError = nil
        streamingText = ""
        isGenerating = true
        let task = Task { await runGeneration() }
        generationTask = task
        await task.value
    }

    private func runGeneration() async {
        defer {
            isGenerating = false
            generationTask = nil
        }
        let request = ChatRequest(
            systemPrompt: chat.systemPrompt,
            history: messages.map { ChatTurn(role: $0.role, content: $0.content) }
        )
        do {
            for try await token in engine.generate(request: request) {
                if Task.isCancelled { break }
                let cleaned = filterSpecialTokens(from: token)
                if !cleaned.isEmpty {
                    streamingText += cleaned
                }
            }
            persistAssistantResponse()
        } catch is CancellationError {
            // User pressed stop: persist whatever streamed so far (spec §5.4).
            // AsyncThrowingStream may throw CancellationError on consumer
            // cancellation instead of finishing normally — handle both.
            persistAssistantResponse()
        } catch {
            lastError = error.localizedDescription
            streamingText = ""
        }
    }

    /// Strips common special/control tokens that models leak into generated
    /// text (training artifacts such as `<|im_end|>`, `</s>`, `<|eot_id|>`).
    /// Applied per streamed token so they never surface in the UI.
    private func filterSpecialTokens(from text: String) -> String {
        let specialTokens = [
            "<|im_end|>", "<|im_start|>", "<|eot_id|>", "<|eot_code|>",
            "</s>", "<s>", "<|endoftext|>", "<|end_of_text|>",
            "[INST]", "[/INST]", "<<SYS>>", "<</SYS>>"
        ]

        var filtered = text
        for token in specialTokens {
            filtered = filtered.replacingOccurrences(of: token, with: "")
        }
        return filtered
    }

    private func persistAssistantResponse() {
        let finished = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finished.isEmpty {
            ChatRepository.appendMessage(role: .assistant, content: finished, to: chat, in: modelContext)
        }
        streamingText = ""
    }
}
