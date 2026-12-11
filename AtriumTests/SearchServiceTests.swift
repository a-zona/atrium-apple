import Testing
import SwiftData
@testable import Atrium

struct SearchServiceTests {
    @Test @MainActor func findsMessageMatchesCaseInsensitivelyWithSnippet() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Nature notes"
        ChatRepository.appendMessage(
            role: .user,
            content: "We saw an ELEPHANT at the safari yesterday afternoon near the lake",
            to: chat, in: context
        )
        ChatRepository.appendMessage(role: .user, content: "Nothing else happened", to: chat, in: context)

        let results = SearchService(modelContext: context).search(query: "elephant", tag: nil)
        #expect(results.count == 1)
        #expect(results.first?.chat.id == chat.id)
        #expect(results.first?.matches.count == 1)
        let snippetText = (results.first?.matches.first?.snippet).map { String($0.characters) } ?? ""
        #expect(snippetText.contains("ELEPHANT"))
    }

    @Test @MainActor func titleMatchesReturnChatWithoutMessageSnippets() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.title = "Recipe swap ideas"
        ChatRepository.appendMessage(role: .user, content: "hello", to: chat, in: context)

        let results = SearchService(modelContext: context).search(query: "recipe", tag: nil)
        #expect(results.count == 1)
        #expect(results.first?.matches.isEmpty == true)
    }

    @Test @MainActor func tagFilterRestrictsResults() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let work = Tag(name: "Work", colorHex: "#FF9500")
        let ideas = Tag(name: "Ideas", colorHex: "#AF52DE")
        context.insert(work); context.insert(ideas)
        let workChat = ChatRepository.createChat(in: context, tag: work)
        let ideasChat = ChatRepository.createChat(in: context, tag: ideas)
        ChatRepository.appendMessage(role: .user, content: "shared keyword", to: workChat, in: context)
        ChatRepository.appendMessage(role: .user, content: "shared keyword", to: ideasChat, in: context)

        let results = SearchService(modelContext: context).search(query: "shared", tag: ideas)
        #expect(results.count == 1)
        #expect(results.first?.chat.id == ideasChat.id)
    }

    @Test func snippetAddsEllipsesAndHighlight() {
        let text = String(repeating: "a", count: 100) + " TARGET " + String(repeating: "b", count: 100)
        let range = text.range(of: "TARGET")!
        let snippet = makeSnippet(around: range, in: text, radius: 10)
        #expect(snippet.contains("TARGET"))
        #expect(snippet.hasPrefix("…"))
        #expect(snippet.hasSuffix("…"))

        let highlighted = makeHighlightedSnippet(around: range, in: text, radius: 10)
        let emphasized = highlighted.runs.filter {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }
        #expect(!emphasized.isEmpty)
    }

    @Test @MainActor func emptyQueryReturnsNothing() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        ChatRepository.appendMessage(role: .user, content: "anything", to: ChatRepository.createChat(in: context), in: context)
        #expect(SearchService(modelContext: context).search(query: "   ", tag: nil).isEmpty)
    }
}