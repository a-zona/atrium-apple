import Testing
import SwiftData
import Foundation
@testable import Atrium

struct ChatExporterTests {
    @Test @MainActor func markdownContainsTitleAndRoles() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Test chat"
        ChatRepository.appendMessage(role: .user, content: "question?", to: chat, in: context)
        ChatRepository.appendMessage(role: .assistant, content: "answer!", to: chat, in: context)

        let md = ChatExporter.markdown(for: chat)
        #expect(md.contains("# Test chat"))
        #expect(md.contains("**You**"))
        #expect(md.contains("**Atrium**"))
        #expect(md.contains("question?"))
        #expect(md.contains("answer!"))
    }

    @Test @MainActor func jsonRoundTrips() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Export me"
        ChatRepository.appendMessage(role: .user, content: "data", to: chat, in: context)

        let data = try ChatExporter.jsonData(for: chat)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ChatExporter.ExportedChat.self, from: data)
        #expect(decoded.title == "Export me")
        #expect(decoded.messages.count == 1)
        #expect(decoded.messages.first?.role == "user")
        #expect(decoded.messages.first?.content == "data")
        #expect(decoded.model == nil)
    }

    @Test @MainActor func jsonIncludesModelName() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "With model"
        ChatRepository.appendMessage(role: .user, content: "hi", to: chat, in: context)

        let data = try ChatExporter.jsonData(for: chat, modelName: "Qwen3 4B Instruct")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ChatExporter.ExportedChat.self, from: data)
        #expect(decoded.model == "Qwen3 4B Instruct")
    }

    @Test @MainActor func markdownIncludesModelName() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Test chat"
        ChatRepository.appendMessage(role: .user, content: "hi", to: chat, in: context)

        let md = ChatExporter.markdown(for: chat, modelName: "Qwen3 4B Instruct")
        #expect(md.contains("Qwen3 4B Instruct"))
    }

    @Test @MainActor func jsonAttributesEachReplyToItsModel() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Multi-model"
        ChatRepository.appendMessage(role: .user, content: "q", to: chat, in: context)
        ChatRepository.appendMessage(role: .assistant, content: "a", to: chat, in: context, modelName: "Model X")

        let data = try ChatExporter.jsonData(for: chat)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ChatExporter.ExportedChat.self, from: data)
        let userMsg = decoded.messages.first { $0.role == "user" }
        let assistantMsg = decoded.messages.first { $0.role == "assistant" }
        #expect(userMsg?.model == nil)
        #expect(assistantMsg?.model == "Model X")
    }
}
