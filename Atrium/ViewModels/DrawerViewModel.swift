import Foundation
import SwiftData
import Observation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "Drawer")

/// Backs the chat-list drawer (spec §5.2): tag filtering, time sections, tag creation.
@MainActor
@Observable
final class DrawerViewModel {
    let modelContext: ModelContext
    var selectedTagID: UUID?

    /// Tag list kept in sync with the store so creation triggers observation
    /// and the UI refreshes immediately (spec §5.2).
    private(set) var allTags: [Tag] = []

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        refreshTags()
    }

    private func refreshTags() {
        do {
            allTags = try modelContext.fetch(
                FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name)])
            )
        } catch {
            logger.error("tag fetch failed: \(error, privacy: .public)")
            allTags = []
        }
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
        do { try modelContext.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
        refreshTags()
        return tag
    }
}
