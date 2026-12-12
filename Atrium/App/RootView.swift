import SwiftUI

struct RootView: View {
    @State private var selectedChat: Chat?
    @State private var showSearch = false

    var body: some View {
        NavigationSplitView {
            ChatListView(selectedChat: $selectedChat, showSearch: $showSearch)
        } detail: {
            if let chat = selectedChat {
                // Identity includes modelID: switching models recreates
                // ChatDetailView, resetting its @State viewModel so the
                // engine resolved at construction matches the new choice.
                ChatDetailView(chat: chat).id("\(chat.id)-\(chat.modelID ?? "mock")")
            } else {
                EmptyStateView()
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(selectedChat: $selectedChat)
        }
    }
}
