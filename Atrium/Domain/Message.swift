import Foundation
import SwiftData

@Model
final class Message {
    @Attribute(.unique) var id: UUID
    var role: MessageRole
    var content: String
    var createdAt: Date
    /// Display name of the model that produced this reply. nil for user messages
    /// and for assistant replies that predate per-message attribution.
    var modelName: String?
    var chat: Chat?

    init(role: MessageRole, content: String) {
        self.id = UUID()
        self.role = role
        self.content = content
        self.createdAt = .now
    }
}