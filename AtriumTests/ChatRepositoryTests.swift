import Testing
import SwiftData
import Foundation
@testable import Atrium

struct ChatRepositoryTests {
    @Test @MainActor func createChatPersists() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        #expect(chat.title == "New Chat")
        #expect(try context.fetch(FetchDescriptor<Chat>()).count == 1)
    }

    @Test @MainActor func appendMessageBumpsUpdatedAtAndAutoTitles() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let before = chat.updatedAt
        Thread.sleep(forTimeInterval: 0.01)
        ChatRepository.appendMessage(role: .user, content: "Brainstorm app names for a privacy tool", to: chat, in: context)

        #expect(chat.title == "Brainstorm app names for a privacy tool")
        #expect(chat.updatedAt > before)
        #expect(chat.messages.count == 1)
    }

    @Test @MainActor func autoTitleAppliesOnlyToFirstUserMessageOfUntitledChat() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context, systemPrompt: nil)
        chat.title = "Custom title"
        ChatRepository.appendMessage(role: .user, content: "first", to: chat, in: context)
        ChatRepository.appendMessage(role: .assistant, content: "reply", to: chat, in: context)
        ChatRepository.appendMessage(role: .user, content: "second", to: chat, in: context)
        #expect(chat.title == "Custom title")
        #expect(chat.messages.count == 3)
    }

    @Test @MainActor func tagPinRenameDelete() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let tag = Tag(name: "Work", colorHex: "#FF9500")
        context.insert(tag)

        ChatRepository.setTag(tag, for: chat, in: context)
        #expect(chat.tag?.name == "Work")

        ChatRepository.togglePin(chat, in: context)
        #expect(chat.isPinned)

        ChatRepository.rename(chat, to: "Invoice draft", in: context)
        #expect(chat.title == "Invoice draft")

        ChatRepository.delete(chat, in: context)
        #expect(try context.fetch(FetchDescriptor<Chat>()).isEmpty)
    }
}
