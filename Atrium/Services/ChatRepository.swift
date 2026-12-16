import Foundation
import SwiftData
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "Repository")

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
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
        return chat
    }

    @discardableResult
    static func appendMessage(
        role: MessageRole,
        content: String,
        to chat: Chat,
        in context: ModelContext,
        modelName: String? = nil,
        generationSeconds: Double? = nil,
        tokenCount: Int? = nil
    ) -> Message {
        let isFirstUserMessageOfUntitledChat =
            role == .user && chat.title == "New Chat" && chat.messages.isEmpty
        let message = Message(role: role, content: content)
        message.modelName = modelName
        message.generationSeconds = generationSeconds
        message.tokenCount = tokenCount
        message.chat = chat
        chat.messages.append(message)
        if isFirstUserMessageOfUntitledChat {
            chat.title = autoChatTitle(from: content)
        }
        chat.updatedAt = .now
        context.insert(message)
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
        return message
    }

    static func rename(_ chat: Chat, to title: String, in context: ModelContext) {
        chat.title = title
        chat.updatedAt = .now
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    static func updateTag(_ tag: Tag, name: String, colorHex: String, in context: ModelContext) {
        tag.name = name
        tag.colorHex = colorHex
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    static func setTag(_ tag: Tag?, for chat: Chat, in context: ModelContext) {
        chat.tag = tag
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    static func togglePin(_ chat: Chat, in context: ModelContext) {
        chat.isPinned.toggle()
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    static func setSystemPrompt(_ prompt: String?, for chat: Chat, in context: ModelContext) {
        chat.systemPrompt = prompt
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    static func delete(_ chat: Chat, in context: ModelContext) {
        context.delete(chat)
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }

    /// Deletes every message in `chat` (the /clear command). The chat itself —
    /// title, tag, persona — is kept; only the transcript is removed.
    static func clearMessages(_ chat: Chat, in context: ModelContext) {
        for message in chat.messages {
            context.delete(message)
        }
        // Reset the compaction summary too — a stale summary would otherwise
        // keep getting injected into the system context of an emptied chat.
        chat.compactedSummary = nil
        chat.updatedAt = .now
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
    }
}
