import Foundation
import SwiftData

@Model
final class Chat {
    @Attribute(.unique) var id: UUID
    var title: String
    var isPinned: Bool
    var systemPrompt: String?
    /// Condensed summary of older messages, set by /compact. Injected into the
    /// system context on subsequent turns so the model runs on the compacted
    /// history. nil when the conversation hasn't been compacted.
    var compactedSummary: String?
    /// InstalledModel id (ModelRegistry) this chat uses; nil → app default → mock.
    var modelID: String?
    var createdAt: Date
    var updatedAt: Date
    var tag: Tag?
    @Relationship(deleteRule: .cascade, inverse: \Message.chat)
    var messages: [Message] = []

    init(title: String = "New Chat", systemPrompt: String? = nil) {
        self.id = UUID()
        self.title = title
        self.isPinned = false
        self.systemPrompt = systemPrompt
        self.modelID = nil
        self.createdAt = .now
        self.updatedAt = .now
    }
}