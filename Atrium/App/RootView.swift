import SwiftUI

struct RootView: View {
    @State private var selectedChat: Chat?
    @State private var showSearch = false

    var body: some View {
        NavigationSplitView {
            ChatListView(selectedChat: $selectedChat, showSearch: $showSearch)
        } detail: {
            if let chat = selectedChat {
                ChatDetailView(chat: chat).id(chat.id)
            } else {
                EmptyStateView()
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(selectedChat: $selectedChat)
        }
    }
}
