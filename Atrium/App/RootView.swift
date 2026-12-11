import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var selectedChat: Chat?
    @State private var showSearch = false

    var body: some View {
        NavigationSplitView {
            ChatListView(selectedChat: $selectedChat, showSearch: $showSearch)
        } detail: {
            if let chat = selectedChat {
                ChatDetailPlaceholder(chat: chat)
            } else {
                EmptyStateView()
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchPlaceholder()
        }
    }
}

// Replaced by ChatDetailView in Task 11; keeps the shell compilable now.
struct ChatDetailPlaceholder: View {
    let chat: Chat
    var body: some View {
        Text(chat.title)
            .navigationTitle(chat.title)
    }
}

struct SearchPlaceholder: View {
    var body: some View {
        Text("Search")
    }
}
