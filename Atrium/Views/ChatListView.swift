import SwiftUI
import SwiftData

/// The drawer: search field, tag filter pills, time-sectioned chat list (spec §5.2).
struct ChatListView: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var selectedChat: Chat?
    @Binding var showSearch: Bool

    @State private var viewModel: DrawerViewModel?
    @State private var showTagEditor = false
    @State private var tagToEdit: Tag?

    var body: some View {
        Group {
            if let viewModel {
                drawerContent(viewModel)
            } else {
                ProgressView()
            }
        }
        .task {
            if viewModel == nil {
                viewModel = DrawerViewModel(modelContext: modelContext)
            }
        }
    }

    @ViewBuilder
    private func drawerContent(_ vm: DrawerViewModel) -> some View {
        List {
            // Search field pinned at top (tap → full-screen search, spec §5.3)
            Section {
                Button {
                    showSearch = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        Text("Search all chats…")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }

            // Tag filter pills
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        TagPill(label: "All", isSelected: vm.selectedTagID == nil) {
                            vm.selectedTagID = nil
                        }
                        ForEach(vm.allTags()) { tag in
                            TagPill(
                                label: tag.name,
                                colorHex: tag.colorHex,
                                isSelected: vm.selectedTagID == tag.id
                            ) {
                                vm.selectedTagID = vm.selectedTagID == tag.id ? nil : tag.id
                            }
                            .contextMenu {
                                Button("Edit…") { tagToEdit = tag; showTagEditor = true }
                            }
                        }
                        Button {
                            tagToEdit = nil
                            showTagEditor = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption)
                                .padding(6)
                                .background(.quaternary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }

            // Time-sectioned chats
            ForEach(vm.sections()) { section in
                Section(header: Text(section.kind.title).font(.caption)) {
                    ForEach(section.chats) { chat in
                        ChatRowView(chat: chat)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedChat = chat }
                            .contextMenu {
                                Button(chat.isPinned ? "Unpin" : "Pin") {
                                    ChatRepository.togglePin(chat, in: modelContext)
                                }
                                Button("Rename…") { renameChat(chat) }
                                Menu("Move to tag") {
                                    Button("None") { ChatRepository.setTag(nil, for: chat, in: modelContext) }
                                    ForEach(vm.allTags()) { tag in
                                        Button(tag.name) { ChatRepository.setTag(tag, for: chat, in: modelContext) }
                                    }
                                }
                                Button("Delete", role: .destructive) {
                                    ChatRepository.delete(chat, in: modelContext)
                                    if selectedChat?.id == chat.id { selectedChat = nil }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Atrium")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let chat = ChatRepository.createChat(in: modelContext)
                    selectedChat = chat
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showTagEditor) {
            TagEditorSheet(existingTag: tagToEdit) { name, colorHex in
                if let tagToEdit {
                    tagToEdit.name = name
                    tagToEdit.colorHex = colorHex
                    try? modelContext.save()
                } else {
                    vm.createTag(name: name, colorHex: colorHex)
                }
            }
        }
        .alert("Rename chat", isPresented: $showRenameAlert) {
            TextField("Title", text: Binding(
                get: { renamingChat?.title ?? "" },
                set: { if $0 != renamingChat?.title { renamingChat?.title = $0 } }
            ))
            Button("Save") {
                if let chat = renamingChat {
                    ChatRepository.rename(chat, to: chat.title, in: modelContext)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func renameChat(_ chat: Chat) {
        // Simple rename via alert-free approach: reuse the tag editor pattern would be
        // overkill; present a system alert through a state flag.
        renamingChat = chat
        showRenameAlert = true
    }

    @State private var renamingChat: Chat?
    @State private var showRenameAlert = false

    // Alert is declared on the List via a separate modifier below.
}

/// Tag filter pill used in the drawer.
struct TagPill: View {
    let label: String
    var colorHex: String? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isSelected ? (colorHex.map { Color(hex: $0) } ?? Color.accentColor) : Color(.systemGray5), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
