import Foundation
import SwiftData
import Observation
import UIKit

/// A read-only payload surfaced by an informational slash command (/status,
/// /help). Presented as a dismissible sheet; never persisted, never sent to
/// the model.
struct CommandInfo: Identifiable {
    let id = UUID()
    let title: String
    let body: String
}

/// Orchestrates one chat: draft → user message → streamed assistant reply.
/// Error posture (spec §3.3): user text is never lost; failures are retryable.
@MainActor
@Observable
final class ChatViewModel {
    let chat: Chat
    private let modelContext: ModelContext
    /// The engine backing this chat. Rebindable in place (`updateEngine`) so a
    /// model switch doesn't recreate the view — the composer draft survives.
    private(set) var engine: any LanguageModelEngine

    var draft: String = ""
    private(set) var isGenerating = false
    var streamingText: String = ""
    /// Raw engine output for the current generation. The displayed streamingText
    /// is derived from it (think-block + special-token filtering) so a special
    /// token split across pieces is caught once the accumulation reassembles it.
    private var rawStreamText = ""
    var lastError: String?
    /// Informational command output (/status, /help), presented as a sheet.
    var commandInfo: CommandInfo?
    /// True while the /clear confirmation alert is up.
    var confirmingClear = false
    /// Transient one-line feedback from a command (e.g. "Copied", "Nothing to
    /// copy"). nil hides the toast. A new message cancels any pending clear so
    /// rapid commands don't wipe each other out early.
    var commandFeedback: String?
    private var feedbackClearTask: Task<Void, Never>?
    /// Tokens per second over the current/last generation. Not reset in
    /// send(): the last value persists until the next generation publishes
    /// (a fresh chat gets a fresh VM via .id(), so nothing leaks across chats).
    private(set) var generationSpeed: Double?
    /// Latest engine-reported context occupancy, published throttled during
    /// generation and finally on completion/cancellation.
    private(set) var contextUsage: ContextUsage?

    private var generationTask: Task<Void, Never>?

    init(chat: Chat, modelContext: ModelContext, engine: any LanguageModelEngine) {
        self.chat = chat
        self.modelContext = modelContext
        self.engine = engine
    }

    /// Swaps the engine backing this chat. Unconditional: an in-flight
    /// generation keeps its already-created stream (it holds the old engine);
    /// the next generation uses the new one. Nothing else about the VM — draft,
    /// history, stats — is touched.
    func updateEngine(_ newEngine: any LanguageModelEngine) {
        engine = newEngine
    }

    var messages: [Message] {
        chat.messages.sorted { $0.createdAt < $1.createdAt }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        // Slash commands are intercepted here, before the model ever sees the
        // text. Non-commands (including unknown "/foo" and paths) fall through.
        if let command = SlashCommand.parse(text) {
            await handle(command)
            return
        }
        await submit(text)
    }

    /// Re-sends `text` as a brand-new user turn (the transcript's "Send again"
    /// action). Non-destructive: history is appended to, never rewritten. Does
    /// not run slash-command parsing — it re-sends a message the user already
    /// sent — and does not touch the composer draft.
    func resend(_ text: String) async {
        guard !isGenerating else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await submit(trimmed)
    }

    /// Appends `text` as a user message and runs one generation cycle. The
    /// shared body of `send()` and `resend()`.
    private func submit(_ text: String) async {
        lastError = nil
        streamingText = ""
        rawStreamText = ""
        ChatRepository.appendMessage(role: .user, content: text, to: chat, in: modelContext)
        isGenerating = true
        let task = Task { await runGeneration() }
        generationTask = task
        await task.value
    }

    /// Dispatches a parsed slash command. Informational output is staged for
    /// presentation (commandInfo / confirmingClear / commandFeedback); it is
    /// never appended to the transcript or sent to the model (Review Focus 3).
    private func handle(_ command: SlashCommand) async {
        switch command {
        case .help:
            commandInfo = CommandInfo(
                title: "Commands",
                body: SlashCommand.allCases.map { "\($0.invocation) — \($0.summary)" }
                    .joined(separator: "\n")
            )
        case .status:
            await composeStatus()
        case .clear:
            confirmingClear = true
        case .retry:
            guard !messages.isEmpty else {
                showCommandFeedback("Nothing to retry")
                return
            }
            await retryLast()
        case .copy:
            copyLastAssistantReply()
        case .compact:
            await compactConversation()
        }
    }

    /// Composes the /status payload: model, live context occupancy, RAM
    /// used/total, and the latest generation speed (when available).
    private func composeStatus() async {
        let modelName = engine is MockLanguageModelEngine ? "Mock (no model)" : engine.displayName
        let usage = await engine.contextUsage()
        let contextLine = usage.map { "ctx \($0.usedTokens)/\($0.maxTokens)" } ?? "ctx n/a"
        let info = DeviceInfoService().getDeviceInfo()
        let ramLine = "RAM \(formatGB(info.systemRamUsed))/\(formatGB(info.ramTotal)) GB"
        var lines = ["Model: \(modelName)", contextLine, ramLine]
        if let speed = generationSpeed {
            lines.append(String(format: "%.1f tok/s", speed))
        }
        commandInfo = CommandInfo(title: "Status", body: lines.joined(separator: "\n"))
    }

    /// Copies the most recent assistant reply to the pasteboard. Flashes a
    /// confirmation, or — when there is no assistant reply yet — notes that
    /// there was nothing to copy (never a silent no-op).
    private func copyLastAssistantReply() {
        guard let last = messages.last(where: { $0.role == .assistant }) else {
            showCommandFeedback("Nothing to copy")
            return
        }
        UIPasteboard.general.string = last.content
        showCommandFeedback("Copied")
    }

    /// Shows a transient one-line command toast, auto-clearing after a moment.
    /// Cancels any pending clear first, so a rapid second command isn't wiped
    /// out early by the first command's timer.
    private func showCommandFeedback(_ message: String) {
        commandFeedback = message
        feedbackClearTask?.cancel()
        feedbackClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            commandFeedback = nil
        }
    }

    private func formatGB(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(bytes) / 1_000_000_000)
    }

    // MARK: - Conversation compaction (/compact)

    /// Number of most-recent messages /compact keeps verbatim; the older turns
    /// are folded into `Chat.compactedSummary`.
    static let keepRecent = 4

    private static let summarizationInstruction =
        "Summarize the conversation so far into a concise context block. Preserve key facts, decisions, user preferences, and open threads. Be brief — this replaces the full history."

    /// Builds the system context for a turn: the persona plus the compacted
    /// summary (when present), so the model runs on the condensed history.
    static func systemContext(persona: String?, summary: String?) -> String? {
        var parts: [String] = []
        if let persona, !persona.isEmpty { parts.append(persona) }
        if let summary, !summary.isEmpty {
            parts.append("[Summary of the conversation so far]:\n\(summary)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Summarizes the conversation's older messages into `Chat.compactedSummary`,
    /// keeping the most recent `keepRecent` turns verbatim. Messages are deleted
    /// only after the summary generates successfully — a failure leaves the chat
    /// untouched (Review Focus 1).
    func compactConversation() async {
        let all = messages
        guard all.count > Self.keepRecent else {
            showCommandFeedback("Nothing to compact")
            return
        }
        isGenerating = true
        defer { isGenerating = false }

        let splitIndex = all.count - Self.keepRecent
        let older = Array(all[..<splitIndex])
        let request = Self.summarizationRequest(older: older, existing: chat.compactedSummary)

        // Run the summary inside the cancellable generation task so Stop can
        // abort an in-flight /compact (F3). The task captures only Sendable
        // data — self (a @MainActor class), the request, and the result box; the
        // summary comes back via the box.
        let box = SummaryBox()
        let task = Task { box.value = await self.generateSummary(request: request) }
        generationTask = task
        await task.value
        generationTask = nil

        guard let summaryText = box.value else {
            return // generation failed (lastError set) or cancelled by the user
        }
        guard !summaryText.isEmpty else {
            showCommandFeedback("Couldn't summarize — try again") // F4: not a silent no-op
            return
        }

        chat.compactedSummary = summaryText
        for message in older {
            modelContext.delete(message)
        }
        chat.updatedAt = .now
        // No rollback on save failure (deliberate — review F8): the older Messages
        // are already deleted from the context and can't be easily resurrected, and
        // the divergence self-heals — the next successful save (e.g. appending the
        // next message) persists the pending compaction. Surfacing the error is the
        // improvement over the old silent `try?`.
        do {
            try modelContext.save()
        } catch {
            lastError = "Compaction couldn't be saved: \(error.localizedDescription)"
        }
    }

    /// Builds the summarization request from the messages to condense plus any
    /// existing summary (folded in on re-compact). `ChatRequest` is Sendable, so
    /// the cancellable task in `compactConversation` can capture it safely.
    private static func summarizationRequest(older: [Message], existing: String?) -> ChatRequest {
        var turns: [ChatTurn] = []
        if let existing, !existing.isEmpty {
            turns.append(ChatTurn(role: .assistant, content: "[Previous summary]: \(existing)"))
        }
        for message in older {
            turns.append(ChatTurn(role: message.role, content: message.content))
        }
        return ChatRequest(systemPrompt: summarizationInstruction, history: turns)
    }

    /// Streams the condensed summary. Returns nil on failure (lastError set) or
    /// user cancellation, so the caller leaves the chat untouched.
    private func generateSummary(request: ChatRequest) async -> String? {
        var summary = ""
        do {
            for try await token in engine.generate(request: request) {
                if Task.isCancelled { return nil } // F3: Stop was pressed
                summary += token
            }
        } catch is CancellationError {
            return nil // F3: cancelled — not an error; the chat stays untouched
        } catch {
            lastError = error.localizedDescription
            return nil
        }
        if Task.isCancelled { return nil }
        // The summary is injected into every later system prompt, so run it
        // through the same filter pipeline as assistant replies — a think block
        // or leaked special token must not be persisted into it.
        let cleaned = filterSpecialTokens(from: AssistantTextFilter.filter(summary))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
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
        rawStreamText = ""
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
            systemPrompt: Self.systemContext(persona: chat.systemPrompt, summary: chat.compactedSummary),
            history: messages.map { ChatTurn(role: $0.role, content: $0.content) }
        )
        // Monotonic timing (spec decision 9): wall-clock Date can jump with
        // NTP corrections or user changes; ContinuousClock can't.
        let start = ContinuousClock().now
        var pieceCount = 0
        var lastPublish = start
        do {
            for try await token in engine.generate(request: request) {
                if Task.isCancelled { break }
                // Count ENGINE pieces (pre-filter): the unit is what the
                // engine yielded, including pieces that are pure special
                // tokens.
                pieceCount += 1
                let now = ContinuousClock().now
                if now - lastPublish >= .seconds(0.5) {
                    lastPublish = now
                    publishSpeed(start: start, pieceCount: pieceCount)
                    contextUsage = await engine.contextUsage()
                }
                rawStreamText += token
                streamingText = filterSpecialTokens(from: AssistantTextFilter.filter(rawStreamText))
            }
            persistAssistantResponse(start: start, pieceCount: pieceCount)
            publishSpeed(start: start, pieceCount: pieceCount)
            contextUsage = await engine.contextUsage()
        } catch is CancellationError {
            // User pressed stop: persist whatever streamed so far (spec §5.4).
            // AsyncThrowingStream may throw CancellationError on consumer
            // cancellation instead of finishing normally — handle both.
            persistAssistantResponse(start: start, pieceCount: pieceCount)
            // Both paths that persist partial output publish final stats.
            publishSpeed(start: start, pieceCount: pieceCount)
            contextUsage = await engine.contextUsage()
        } catch {
            // Error path leaves stats untouched — the error banner is the
            // user's signal.
            lastError = error.localizedDescription
            streamingText = ""
        }
    }

    /// Synchronous stats publish: tokens/sec since generation started,
    /// measured on the monotonic ContinuousClock. Zero pieces (or an
    /// implausibly short window) leaves the speed nil.
    private func publishSpeed(start: ContinuousClock.Instant, pieceCount: Int) {
        guard pieceCount > 0, let seconds = Self.elapsedSeconds(from: start) else { return }
        generationSpeed = Double(pieceCount) / seconds
    }

    /// Seconds since `start` on the monotonic clock, or nil for an implausibly
    /// short window (≤1ms). Shared by the live speed publish and the per-message
    /// stats (#23).
    private static func elapsedSeconds(from start: ContinuousClock.Instant) -> Double? {
        let elapsed = ContinuousClock().now - start
        let seconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18
        return seconds > 0.001 ? seconds : nil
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

    private func persistAssistantResponse(start: ContinuousClock.Instant, pieceCount: Int) {
        let finished = streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finished.isEmpty {
            // Stamp the reply with the model that produced it. The mock engine's
            // placeholder is never recorded (mirrors the export guard).
            let modelName = engine is MockLanguageModelEngine ? nil : engine.displayName
            ChatRepository.appendMessage(role: .assistant, content: finished, to: chat, in: modelContext,
                                         modelName: modelName,
                                         generationSeconds: Self.elapsedSeconds(from: start),
                                         tokenCount: pieceCount > 0 ? pieceCount : nil)
        }
        streamingText = ""
    }
}

/// Carries the compaction summary out of the cancellable task in
/// `compactConversation` (F3). Written inside the task and read only after the
/// task completes — never concurrently — hence @unchecked Sendable.
private final class SummaryBox: @unchecked Sendable {
    var value: String?
}
