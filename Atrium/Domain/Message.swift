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
    /// Wall-clock seconds the reply's generation took and how many engine pieces
    /// (the token approximation used for tok/s) it produced — persisted per
    /// assistant reply so the transcript can show elapsed / tokens-per-second
    /// (#23). nil for user messages and replies that predate per-message stats.
    var generationSeconds: Double?
    var tokenCount: Int?
    var chat: Chat?

    init(role: MessageRole, content: String) {
        self.id = UUID()
        self.role = role
        self.content = content
        self.createdAt = .now
    }
}