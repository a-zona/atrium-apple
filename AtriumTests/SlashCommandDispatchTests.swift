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
}