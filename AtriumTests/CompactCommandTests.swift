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
        let engine = CapturingEngine(summary: "SUMMARY ONE", log: log)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        await vm.compactConversation()
        #expect(chat.compactedSummary == "SUMMARY ONE")

        // Grow the conversation again, then compact a second time.
        seed(3, base: 6, in: chat, context)
        await vm.compactConversation()

        // The second summarization must have seen the first summary folded in.
        #expect(log.requests.count == 2)
        let second = log.requests[1]
        #expect(second.history.contains { $0.content.contains("SUMMARY ONE") })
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
}