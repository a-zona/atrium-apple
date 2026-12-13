import Testing
import SwiftData
import Foundation
@testable import Atrium

@MainActor
struct DrawerViewModelTests {
    @Test func filtersChatsBySelectedTag() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let work = Tag(name: "Work", colorHex: "#FF9500")
        let ideas = Tag(name: "Ideas", colorHex: "#AF52DE")
        context.insert(work); context.insert(ideas)
        let workChat = ChatRepository.createChat(in: context, tag: work)
        let ideasChat = ChatRepository.createChat(in: context, tag: ideas)
        let untagged = ChatRepository.createChat(in: context)

        let vm = DrawerViewModel(modelContext: context)
        #expect(vm.filteredChats().count == 3)

        vm.selectedTagID = ideas.id
        let filtered = vm.filteredChats()
        #expect(filtered.count == 1)
        #expect(filtered.first?.id == ideasChat.id)

        vm.selectedTagID = nil
        #expect(vm.filteredChats().count == 3)
        _ = workChat; _ = untagged
    }

    @Test func sectionsReflectFilterAndOrdering() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let old = ChatRepository.createChat(in: context)
        // 120 days back guarantees an earlier-month chat regardless of run date
        // (30 days could still land in the current month near month boundaries).
        old.updatedAt = Date().addingTimeInterval(-86_400 * 120)
        let fresh = ChatRepository.createChat(in: context)
        fresh.updatedAt = Date()

        let vm = DrawerViewModel(modelContext: context)
        let sections = vm.sections()
        #expect(sections.first?.kind == .today)
        #expect(sections.first?.chats.first?.id == fresh.id)
        #expect(sections.last?.kind == .older)
    }

    @Test func createdTagAppearsInAllTags() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let viewModel = DrawerViewModel(modelContext: context)

        // Initially no tags
        #expect(viewModel.allTags.isEmpty)

        // Create a tag
        viewModel.createTag(name: "Test", colorHex: "#FF0000")

        // Tag should appear immediately
        #expect(viewModel.allTags.count == 1)
        #expect(viewModel.allTags.first?.name == "Test")
    }

    @Test func createTagPersists() throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let vm = DrawerViewModel(modelContext: context)
        let tag = vm.createTag(name: "Personal", colorHex: "#34C759")
        #expect(vm.allTags.map(\.name) == ["Personal"])
        #expect(tag.colorHex == "#34C759")
    }
}
