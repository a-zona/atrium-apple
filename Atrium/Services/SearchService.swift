import Foundation
import SwiftData

struct MessageMatch: Identifiable {
    let message: Message
    let snippet: AttributedString
    var id: UUID { message.id }
}

struct ChatSearchResult: Identifiable {
    let chat: Chat
    let matches: [MessageMatch]
    var id: UUID { chat.id }
}

/// Window of text around a match, with ellipses where text was trimmed (spec §5.3).
func makeSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> String {
    let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
    var snippet = String(text[start..<end])
    if start > text.startIndex { snippet = "…" + snippet }
    if end < text.endIndex { snippet += "…" }
    return snippet
}

/// Snippet with the matched text strongly emphasized (rendered bold by SwiftUI).
func makeHighlightedSnippet(around range: Range<String.Index>, in text: String, radius: Int = 60) -> AttributedString {
    let plain = makeSnippet(around: range, in: text, radius: radius)
    let matchString = String(text[range])
    guard let matchRange = plain.range(of: matchString, options: .caseInsensitive) else {
        return AttributedString(plain)
    }
    // Build by segments rather than mutating a shared AttributedString's
    // subscript: AttributedString.Index and String.Index are not interchangeable.
    let before = String(plain[plain.startIndex..<matchRange.lowerBound])
    let after = String(plain[matchRange.upperBound..<plain.endIndex])
    var match = AttributedString(matchString)
    match.inlinePresentationIntent = .stronglyEmphasized
    var result = AttributedString(before)
    result.append(match)
    result.append(AttributedString(after))
    return result
}

/// Cross-chat full-text search (spec §5.3). Case/diacritic-insensitive; matches
/// chat titles and message content; max 5 message matches per chat.
///
/// Performance note: filters in Swift over fetched chats rather than a SQL
/// predicate — fine at personal scale (hundreds of chats); revisit if slow.
struct SearchService {
    let modelContext: ModelContext

    func search(query: String, tag: Tag?) -> [ChatSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var descriptor = FetchDescriptor<Chat>(
            sortBy: [SortDescriptor(\Chat.updatedAt, order: .reverse)]
        )
        if let tag {
            // Capture the UUID in a local: #Predicate cannot resolve
            // `tag.id` through the optional binding inside the macro.
            let tagID = tag.id
            descriptor.predicate = #Predicate<Chat> { $0.tag?.id == tagID }
        }
        let chats = (try? modelContext.fetch(descriptor)) ?? []

        return chats.compactMap { chat in
            let titleMatches = chat.title.localizedStandardContains(trimmed)
            let messageMatches = chat.messages
                .filter { $0.content.localizedStandardContains(trimmed) }
                .prefix(5)
                .map { message -> MessageMatch in
                    let range = message.content.range(of: trimmed, options: .caseInsensitive)
                    let snippet = range
                        .map { makeHighlightedSnippet(around: $0, in: message.content) }
                        ?? AttributedString(message.content.prefix(120))
                    return MessageMatch(message: message, snippet: snippet)
                }
            guard titleMatches || !messageMatches.isEmpty else { return nil }
            return ChatSearchResult(chat: chat, matches: Array(messageMatches))
        }
    }
}