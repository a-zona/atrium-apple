import Foundation

/// Derives a chat title from its first user message (spec §5.4: auto-generated, editable).
func autoChatTitle(from content: String) -> String {
    let firstLine = content.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "New Chat" }
    if trimmed.count <= 40 { return trimmed }
    let index = trimmed.index(trimmed.startIndex, offsetBy: 40)
    return String(trimmed[..<index]) + "…"
}

enum ChatSectionKind: String, CaseIterable, Identifiable {
    case pinned, today, week, month, older

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: return "Pinned"
        case .today: return "Today"
        case .week: return "Previous 7 Days"
        case .month: return "Earlier This Month"
        case .older: return "Older"
        }
    }
}

struct ChatListSection: Identifiable {
    let kind: ChatSectionKind
    var id: ChatSectionKind { kind }
    let chats: [Chat]
}

/// Groups chats into time sections (spec §5.2). Pinned first; remaining chats sorted
/// by updatedAt descending; empty sections omitted.
func makeChatSections(
    from chats: [Chat],
    now: Date = .now,
    calendar: Calendar = .current
) -> [ChatListSection] {
    let sorted = chats.sorted { $0.updatedAt > $1.updatedAt }
    let pinned = sorted.filter(\.isPinned)
    var buckets: [ChatSectionKind: [Chat]] = [:]
    for chat in sorted where !chat.isPinned {
        let kind: ChatSectionKind
        if calendar.isDate(chat.updatedAt, inSameDayAs: now) {
            kind = .today
        } else if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now),
                  chat.updatedAt >= weekAgo {
            kind = .week
        } else if calendar.component(.year, from: chat.updatedAt) == calendar.component(.year, from: now),
                  calendar.component(.month, from: chat.updatedAt) == calendar.component(.month, from: now) {
            kind = .month
        } else {
            kind = .older
        }
        buckets[kind, default: []].append(chat)
    }
    var result: [ChatListSection] = []
    if !pinned.isEmpty {
        result.append(ChatListSection(kind: .pinned, chats: pinned))
    }
    for kind: ChatSectionKind in [.today, .week, .month, .older] {
        if let chats = buckets[kind], !chats.isEmpty {
            result.append(ChatListSection(kind: kind, chats: chats))
        }
    }
    return result
}
