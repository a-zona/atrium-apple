import Foundation

/// Exports chats as Markdown or JSON (spec §7.2: "your data is yours").
enum ChatExporter {
    struct ExportedMessage: Codable {
        let role: String
        let content: String
        let date: Date
        /// Model that produced this message (assistant replies only; nil for user
        /// messages and legacy replies).
        let model: String?
    }

    struct ExportedChat: Codable {
        let title: String
        /// Display name of the model that produced this chat (nil when unknown,
        /// e.g. an export taken before a model was selected).
        let model: String?
        let messages: [ExportedMessage]
    }

    static func markdown(for chat: Chat, modelName: String? = nil, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.calendar = calendar
        var lines = ["# \(chat.title)", ""]
        if let modelName, !modelName.isEmpty {
            lines.append("*Model: \(modelName)*")
            lines.append("")
        }
        for message in chat.messages.sorted(by: { $0.createdAt < $1.createdAt }) {
            let speaker = message.role == .user ? "You" : "Atrium"
            lines.append("**\(speaker)** · \(formatter.string(from: message.createdAt))")
            lines.append("")
            lines.append(message.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func jsonData(for chat: Chat, modelName: String? = nil) throws -> Data {
        let exported = ExportedChat(
            title: chat.title,
            model: modelName,
            messages: chat.messages
                .sorted { $0.createdAt < $1.createdAt }
                .map { ExportedMessage(role: $0.role.rawValue, content: $0.content, date: $0.createdAt, model: $0.modelName) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(exported)
    }
}
