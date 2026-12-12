import SwiftUI
import SwiftData

/// Full-screen cross-chat search (spec §5.3). Tapping a result opens that chat.
struct SearchView: View {
    @Binding var selectedChat: Chat?
    /// Active drawer tag filter (spec §5.3); nil searches across all chats.
    let tag: Tag?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [ChatSearchResult] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { result in
                    Section(result.chat.title) {
                        ForEach(result.matches) { match in
                            Button {
                                selectedChat = match.message.chat
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(match.message.role == .user ? "You" : "Atrium")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(match.snippet)
                                        .font(.body)
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                if query.isEmpty {
                    Text("Search across all your chats")
                        .foregroundStyle(.secondary)
                } else if results.isEmpty {
                    Text("No results")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onChange(of: query) { _, newValue in
                results = SearchService(modelContext: modelContext).search(query: newValue, tag: tag)
            }
        }
    }
}
