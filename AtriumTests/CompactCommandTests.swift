import Testing
import SwiftData
import Foundation
@testable import Atrium

// MARK: - Compaction test infrastructure

/// Thread-safe log of the ChatRequests a test engine was asked to generate from.
final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ChatRequest] = []
    var requests: [ChatRequest] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func record(_ request: ChatRequest) {
        lock.lock(); stored.append(request); lock.unlock()
    }
}

struct CompactTestError: Error {}

/// Records every request and returns a fixed summary (or fails), so compaction
/// tests can assert what was summarized and what context later turns carry.
struct CapturingEngine: LanguageModelEngine {
    var displayName: String = "Capturing"
    let summary: String
    var error: (any Error)?
    let log: RequestLog

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        log.record(request)
        if let error {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(summary)
            continuation.finish()
        }
    }
}

/// Thread-safe monotonically increasing counter.
final class TokenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() -> Int { lock.lock(); value += 1; lock.unlock(); return value }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

/// Streams many short tokens with small delays so a test can interrupt
/// mid-generation; stops yielding once its producing task is cancelled
/// (via onTermination). Used to verify Stop aborts an in-flight /compact.
struct SlowStreamEngine: LanguageModelEngine {
    var displayName: String = "SlowStream"
    var tokenCount: Int = 100
    var delayNanoseconds: UInt64 = 20_000_000
    let yielded: TokenCounter

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                var i = 0
                while i < tokenCount {
                    if Task.isCancelled { break }
                    continuation.yield("w\(i) ")
                    yielded.bump()
                    i += 1
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}

/// Returns `summaries[i]` on the i-th generate call, so a test can observe
/// state that changes between compactions (e.g. summary replacement).
struct SequencedCapturingEngine: LanguageModelEngine {
    var displayName: String = "Sequenced"
    let summaries: [String]
    let log: RequestLog
    private let counter = TokenCounter()

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        log.record(request)
        let i = counter.bump() - 1
        let summary = summaries.indices.contains(i) ? summaries[i] : (summaries.last ?? "")
        return AsyncThrowingStream { continuation in
            continuation.yield(summary)
            continuation.finish()
        }
    }
}

@MainActor
struct CompactCommandTests {
    /// Appends `count` messages with strictly increasing createdAt (base + i) so
    /// the sorted order — and therefore which turns /compact keeps — is
    /// deterministic. Roles alternate by global index; content is "message <i>".
    private func seed(_ count: Int, base: Int = 0, in chat: Chat, _ context: ModelContext) {
        for i in 0..<count {
            let index = base + i
            let message = Message(role: index % 2 == 0 ? .user : .assistant, content: "message \(index)")
            message.createdAt = Date(timeIntervalSince1970: Double(index))
            message.chat = chat
            chat.messages.append(message)
            context.insert(message)
        }
        try? context.save()
    }

    @Test func compactSummarizesOlderMessagesAndKeepsRecent() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let engine = CapturingEngine(summary: "CONDENSED SUMMARY", log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(chat.compactedSummary == "CONDENSED SUMMARY")
        #expect(vm.messages.count == ChatViewModel.keepRecent)
        #expect(vm.messages.map(\.content) == ["message 2", "message 3", "message 4", "message 5"])
    }

    @Test func compactOnShortChatIsNoOp() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(ChatViewModel.keepRecent, in: chat, context) // nothing older than the kept window
        let engine = CapturingEngine(summary: "unused", log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(vm.commandFeedback != nil)
        #expect(vm.messages.count == ChatViewModel.keepRecent)
        #expect(chat.compactedSummary == nil)
    }

    @Test func compactFailureLeavesChatUntouched() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let engine = CapturingEngine(summary: "unused", error: CompactTestError(), log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(vm.lastError != nil)
        #expect(vm.messages.count == 6) // nothing deleted
        #expect(chat.compactedSummary == nil)
    }

    @Test func recompactFoldsExistingSummary() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, base: 0, in: chat, context)
        let log = RequestLog()
        // Distinct summaries per call so replacement is observable (F7).
        let engine = SequencedCapturingEngine(summaries: ["SUMMARY ONE", "SUMMARY TWO"], log: log)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()
        #expect(chat.compactedSummary == "SUMMARY ONE")

        // Grow the conversation again, then compact a second time.
        seed(3, base: 6, in: chat, context)
        await vm.compactConversation()

        // The second summarization must have seen the first summary folded in…
        #expect(log.requests.count == 2)
        let second = log.requests[1]
        #expect(second.history.contains { $0.content.contains("SUMMARY ONE") })
        // …and replaced it outright, rather than keeping or appending to it (F7).
        #expect(chat.compactedSummary == "SUMMARY TWO")
    }

    @Test func compactedSummaryIsInjectedIntoContext() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let log = RequestLog()
        let engine = CapturingEngine(summary: "SUMMARY", log: log)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()
        vm.draft = "hello"
        await vm.send()

        // The next generation's request carries the summary in its system context.
        let generation = log.requests.last
        #expect(generation?.systemPrompt?.contains("SUMMARY") == true)
    }

    @Test func systemContextCombinesPersonaAndSummary() {
        let combined = ChatViewModel.systemContext(persona: "You are helpful.", summary: "S1")
        #expect(combined?.contains("You are helpful.") == true)
        #expect(combined?.contains("S1") == true)
        #expect(ChatViewModel.systemContext(persona: nil, summary: nil) == nil)
        #expect(ChatViewModel.systemContext(persona: "P", summary: nil) == "P")
        #expect(ChatViewModel.systemContext(persona: nil, summary: "S")?.contains("S") == true)
    }

    @Test func compactSummaryStripsThinkBlock() async throws {
        // Final-review F2: the summary is injected into every later system
        // prompt, so it must go through the same filter pipeline as replies —
        // a reasoning model's think block must not be persisted into it.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let raw = "Real summary." + AssistantTextFilter.plainThinkOpen
            + "hidden chain of thought" + AssistantTextFilter.plainThinkClose + " tail"
        let engine = CapturingEngine(summary: raw, log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(chat.compactedSummary == "Real summary. tail")
    }

    @Test func emptySummaryShowsFeedbackAndLeavesChatUntouched() async throws {
        // F4: a model that returns an empty/whitespace-only summary must not
        // vanish silently — the user gets feedback and the chat is untouched.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let engine = CapturingEngine(summary: "  \n ", log: RequestLog()) // blank after trim
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(vm.commandFeedback != nil)
        #expect(chat.compactedSummary == nil)
        #expect(vm.messages.count == 6) // nothing deleted
    }

    @Test func stopCancelsInFlightCompaction() async throws {
        // F3: Stop must abort a long-running /compact. The engine streams many
        // tokens slowly; once a couple have arrived we stop and assert the chat
        // is left untouched and generation ends cleanly.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let counter = TokenCounter()
        let engine = SlowStreamEngine(yielded: counter) // 100 × 20ms ≈ 2s uninterrupted
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        let compactTask = Task { await vm.compactConversation() }
        while counter.count < 2 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        vm.stop()
        await compactTask.value

        #expect(chat.compactedSummary == nil)
        #expect(vm.messages.count == 6)  // nothing deleted
        #expect(vm.isGenerating == false) // stopped cleanly
    }

    @Test func compactedSummaryTrimsSurroundingWhitespace() async throws {
        // F9 regression: the summary is injected into every later system prompt,
        // so stray leading/trailing newlines must not be persisted into it.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        seed(6, in: chat, context)
        let engine = CapturingEngine(summary: "\n\n  Real summary.  \n\n", log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()

        #expect(chat.compactedSummary == "Real summary.")
    }
}