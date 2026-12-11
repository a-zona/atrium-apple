import Testing
import SwiftData
@testable import Atrium

struct DomainTests {
    @Test @MainActor func chatDefaultsAndRelationships() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = Chat()
        let message = Message(role: .user, content: "hello")
        message.chat = chat
        chat.messages.append(message)
        context.insert(chat)
        try context.save()

        #expect(chat.title == "New Chat")
        #expect(chat.isPinned == false)
        #expect(chat.messages.count == 1)
        #expect(chat.messages.first?.role == .user)

        // Cascade delete: deleting chat removes its messages
        context.delete(chat)
        try context.save()
        let orphans = try context.fetch(FetchDescriptor<Message>())
        #expect(orphans.isEmpty)
    }

    @Test @MainActor func tagAssignmentUpdatesBothSides() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let tag = Tag(name: "Ideas", colorHex: "#AF52DE")
        let chat = Chat()
        chat.tag = tag
        context.insert(tag)
        context.insert(chat)
        try context.save()

        #expect(chat.tag?.name == "Ideas")
        #expect(tag.chats.contains(where: { $0.id == chat.id }))
    }

    @Test func paletteHasUniqueValidHexes() {
        #expect(TagPalette.colors.count == 12)
        #expect(Set(TagPalette.colors).count == 12)
        for hex in TagPalette.colors {
            #expect(hex.hasPrefix("#"))
            #expect(hex.count == 7)
        }
    }
}