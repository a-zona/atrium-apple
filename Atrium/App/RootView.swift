import SwiftUI
import SwiftData

struct RootView: View {
    @State private var selectedChat: Chat?
    @State private var showSearch = false
    /// Drawer tag filter, owned here so search can respect it (spec §5.3).
    @State private var selectedTagID: UUID?
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        ZStack(alignment: .top) {
            NavigationSplitView {
                ChatListView(selectedChat: $selectedChat, showSearch: $showSearch, selectedTagID: $selectedTagID)
            } detail: {
                if let chat = selectedChat {
                    // Identity is the chat alone: switching models no longer
                    // recreates the view — ChatTranscriptView.selectModel
                    // rebinds the engine in place (Task 5), so the composer
                    // draft survives a model switch.
                    ChatDetailView(chat: chat).id(chat.id)
                } else {
                    EmptyStateView()
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView(selectedChat: $selectedChat, tag: resolvedSelectedTag)
            }

            // Floating RAM badge overlay (Task 6): top-right, above all content.
            FloatingBadgeView()
        }
    }

    /// Resolves the drawer's active tag filter to a `Tag` for `SearchView`.
    private var resolvedSelectedTag: Tag? {
        guard let selectedTagID else { return nil }
        // Capture in a local: #Predicate cannot resolve the optional binding.
        let tagID = selectedTagID
        let descriptor = FetchDescriptor<Tag>(predicate: #Predicate<Tag> { $0.id == tagID })
        return (try? modelContext.fetch(descriptor))?.first
    }
}
