import Testing
import Foundation
@testable import Atrium

struct ChatSectionTests {
    /// Fixed reference point so month boundaries are deterministic.
    private static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }()

    @Test func autoTitleTruncatesAndTrims() {
        #expect(autoChatTitle(from: "  hello world  ") == "hello world")
        let long = String(repeating: "x", count: 50)
        #expect(autoChatTitle(from: long) == String(repeating: "x", count: 40) + "…")
        #expect(autoChatTitle(from: "first line\nsecond line") == "first line")
        #expect(autoChatTitle(from: "   \n  ") == "New Chat")
    }

    @Test @MainActor func sectionsBucketChatsByRecency() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        func makeChat(_ title: String, daysAgo: Int, pinned: Bool = false) -> Chat {
            let chat = Chat(title: title)
            chat.updatedAt = Self.calendar.date(byAdding: .day, value: -daysAgo, to: Self.now)!
            chat.isPinned = pinned
            context.insert(chat)
            return chat
        }
        let pinned = makeChat("Pinned one", daysAgo: 30, pinned: true)
        let today = makeChat("Today", daysAgo: 0)
        let threeDays = makeChat("Three days", daysAgo: 3)
        let tenth = makeChat("Ten days", daysAgo: 10)      // same month, older than 7 days
        let older = makeChat("Older", daysAgo: 90)          // previous month
        try context.save()

        let sections = makeChatSections(
            from: [pinned, today, threeDays, tenth, older],
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(sections.map(\.kind) == [.pinned, .today, .week, .month, .older])
        // Compare by id: @Model classes are not Equatable, so array == won't compile.
        #expect(sections.first?.chats.map(\.id) == [pinned.id])
        #expect(sections[1].chats.map(\.id) == [today.id])
        #expect(sections[2].chats.map(\.id) == [threeDays.id])
        #expect(sections[3].chats.map(\.id) == [tenth.id])
        #expect(sections[4].chats.map(\.id) == [older.id])
    }

    @Test @MainActor func emptySectionsAreOmitted() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = Chat(title: "Only")
        chat.updatedAt = Self.now
        context.insert(chat)
        let sections = makeChatSections(from: [chat], now: Self.now, calendar: Self.calendar)
        #expect(sections.map(\.kind) == [.today])
    }
}
