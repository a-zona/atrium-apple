import Foundation
import SwiftData
import Observation

/// Backs the chat-list drawer (spec §5.2): tag filtering, time sections, tag creation.
@MainActor
@Observable
final class DrawerViewModel {
    let modelContext: ModelContext
    var selectedTagID: UUID?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func allTags() -> [Tag] {
        (try? modelContext.fetch(
            FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name)])
        )) ?? []
    }

    func filteredChats() -> [Chat] {
        var descriptor = FetchDescriptor<Chat>(
            sortBy: [SortDescriptor(\Chat.updatedAt, order: .reverse)]
        )
        if let selectedTagID {
            descriptor.predicate = #Predicate<Chat> { $0.tag?.id == selectedTagID }
        }
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func sections() -> [ChatListSection] {
        makeChatSections(from: filteredChats())
    }

    @discardableResult
    func createTag(name: String, colorHex: String) -> Tag {
        let tag = Tag(name: name, colorHex: colorHex)
        modelContext.insert(tag)
        try? modelContext.save()
        return tag
    }
}
