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
    }
}
