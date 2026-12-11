import Foundation
import SwiftData

/// Single entry point for all chat-domain mutations (spec §5). Views and view
/// models never mutate SwiftData objects directly.
enum ChatRepository {
    @discardableResult
    static func createChat(
        in context: ModelContext,
        tag: Tag? = nil,
        systemPrompt: String? = nil
    ) -> Chat {
        let chat = Chat(systemPrompt: systemPrompt)
        chat.tag = tag
        context.insert(chat)
        try? context.save()
        return chat
    }

    @discardableResult
    static func appendMessage(
        role: MessageRole,
        content: String,
        to chat: Chat,
        in context: ModelContext
    ) -> Message {
        let isFirstUserMessageOfUntitledChat =
            role == .user && chat.title == "New Chat" && chat.messages.isEmpty
        let message = Message(role: role, content: content)
        message.chat = chat
        chat.messages.append(message)
        if isFirstUserMessageOfUntitledChat {
            chat.title = autoChatTitle(from: content)
        }
        chat.updatedAt = .now
        context.insert(message)
        try? context.save()
        return message
    }

    static func rename(_ chat: Chat, to title: String, in context: ModelContext) {
        chat.title = title
        chat.updatedAt = .now
        try? context.save()
    }

    static func updateTag(_ tag: Tag, name: String, colorHex: String, in context: ModelContext) {
        tag.name = name
        tag.colorHex = colorHex
        try? context.save()
    }

    static func setTag(_ tag: Tag?, for chat: Chat, in context: ModelContext) {
        chat.tag = tag
        try? context.save()
    }

    static func togglePin(_ chat: Chat, in context: ModelContext) {
        chat.isPinned.toggle()
        try? context.save()
    }

    static func setSystemPrompt(_ prompt: String?, for chat: Chat, in context: ModelContext) {
        chat.systemPrompt = prompt
        try? context.save()
    }

    static func delete(_ chat: Chat, in context: ModelContext) {
        context.delete(chat)
        try? context.save()
    }
}
