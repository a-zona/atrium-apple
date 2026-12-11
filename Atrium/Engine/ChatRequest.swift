import Foundation

struct ChatTurn: Sendable, Equatable {
    let role: MessageRole
    let content: String
}

struct ChatRequest: Sendable {
    var systemPrompt: String?
    var history: [ChatTurn]
    var temperature: Double = 0.7
    var maxTokens: Int = 1024
}
