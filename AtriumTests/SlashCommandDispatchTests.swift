import Testing
import SwiftData
import UIKit
@testable import Atrium

@MainActor
struct SlashCommandDispatchTests {
    /// Default mock engine (echoes the prompt; generates a non-empty reply).
    private func makeVM(_ chat: Chat, _ context: ModelContext) -> ChatViewModel {
        ChatViewModel(chat: chat, modelContext: context,
                      engine: MockLanguageModelEngine(tokenDelayNanoseconds: 0))
    }

    @Test func statusCommandShowsInfoWithoutPersistingMessages() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = makeVM(chat, context)

        vm.draft = "/status"
        await vm.send()

        #expect(chat.messages.isEmpty)     // command output is never persisted
        #expect(vm.commandInfo != nil)      // a status payload is produced
        #expect(vm.isGenerating == false)
    }

    @Test func helpCommandListsCommands() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = makeVM(chat, context)

        vm.draft = "/help"
        await vm.send()

        #expect(chat.messages.isEmpty)
        #expect(vm.commandInfo != nil)
    }

    @Test func unknownSlashMessageReachesTheModel() async throws {
        // Review Focus 3 regression guard: a message that begins with "/" but
        // is not a command must be sent to the model, never swallowed.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = makeVM(chat, context)

        vm.draft = "/usr/bin"
        await vm.send()

        #expect(vm.commandInfo == nil)
        #expect(chat.messages.count == 2) // user + assistant
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].content == "/usr/bin")
    }

    @Test func clearCommandAsksBeforeDeleting() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        var engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        engine.response = "reply"
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "hello"
        await vm.send()
        #expect(chat.messages.count == 2)

        vm.draft = "/clear"
        await vm.send()

        #expect(vm.confirmingClear == true) // asks for confirmation first
        #expect(chat.messages.count == 2)   // nothing deleted yet

        ChatRepository.clearMessages(chat, in: context) // the alert's confirm action
        #expect(chat.messages.isEmpty)
    }

    @Test func copyCommandPutsLastAssistantReplyOnPasteboard() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        var engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        engine.response = "the answer"
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "question"
        await vm.send()
        let lastAssistant = try #require(vm.messages.last(where: { $0.role == .assistant })?.content)

        UIPasteboard.general.string = nil
        vm.draft = "/copy"
        await vm.send()

        #expect(UIPasteboard.general.string == lastAssistant)
        #expect(chat.messages.count == 2) // /copy persisted nothing new
    }

    @Test func retryOnEmptyChatIsNoOp() async throws {
        // F3: /retry with nothing to retry must not fabricate an assistant
        // reply from an empty history — and must tell the user, not vanish.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = makeVM(chat, context)

        vm.draft = "/retry"
        await vm.send()

        #expect(chat.messages.isEmpty)
        #expect(vm.commandFeedback != nil)
        #expect(vm.isGenerating == false)
    }

    @Test func retryWithHistoryRunsGeneration() async throws {
        // F9: /retry dispatch coverage — with history it re-runs generation
        // (appending a fresh assistant turn), it is not the no-op path.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        var engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        engine.response = "reply"
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "hello"
        await vm.send()
        #expect(vm.messages.count == 2) // user + assistant

        vm.draft = "/retry"
        await vm.send()

        #expect(vm.messages.count == 3)
        #expect(vm.messages.last?.role == .assistant)
        #expect(vm.commandFeedback == nil) // not the "nothing to retry" path
    }

    @Test func copyWithNoAssistantReplyShowsFeedback() async throws {
        // F4: /copy with nothing to copy must give feedback, not silently vanish.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = makeVM(chat, context)
        UIPasteboard.general.string = "untouched"

        vm.draft = "/copy"
        await vm.send()

        #expect(UIPasteboard.general.string == "untouched") // nothing copied
        #expect(vm.commandFeedback != nil)                  // feedback shown
    }

    @Test func compactCommandTriggersCompaction() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        for i in 0..<6 {
            ChatRepository.appendMessage(role: i % 2 == 0 ? .user : .assistant,
                                         content: "message \(i)", to: chat, in: context)
        }
        let engine = CapturingEngine(summary: "CONDENSED", log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "/compact"
        await vm.send()

        #expect(chat.compactedSummary == "CONDENSED")
        #expect(vm.messages.count == ChatViewModel.keepRecent)
    }

    @Test func compactCommandOnShortChatShowsFeedback() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        for i in 0..<4 {
            ChatRepository.appendMessage(role: i % 2 == 0 ? .user : .assistant,
                                         content: "message \(i)", to: chat, in: context)
        }
        let engine = CapturingEngine(summary: "unused", log: RequestLog())
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "/compact"
        await vm.send()

        #expect(vm.commandFeedback != nil)
        #expect(vm.messages.count == 4)
        #expect(chat.compactedSummary == nil)
    }

    @Test func clearMessagesAlsoClearsCompactedSummary() throws {
        // Final-review F1: /clear must reset the compaction summary too, or a
        // stale summary keeps getting injected into the system context of an
        // emptied chat (and the "compacted" indicator lingers over nothing).
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        ChatRepository.appendMessage(role: .user, content: "hi", to: chat, in: context)
        chat.compactedSummary = "STALE SUMMARY"
        try context.save()

        ChatRepository.clearMessages(chat, in: context)

        #expect(chat.compactedSummary == nil)
        #expect(chat.messages.isEmpty)
    }
}
