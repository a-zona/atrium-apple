import SwiftUI
import SwiftData

/// The drawer: search field, tag filter pills, time-sectioned chat list (spec §5.2).
struct ChatListView: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var selectedChat: Chat?
    @Binding var showSearch: Bool
    /// Drawer tag filter, owned by RootView so search can respect it
    /// (spec §5.3). Synced into `DrawerViewModel.selectedTagID`, which
    /// remains the filter predicate's backing store.
    @Binding var selectedTagID: UUID?

    @State private var viewModel: DrawerViewModel?
    @State private var showTagEditor = false
    @State private var tagToEdit: Tag?
    @State private var showModelLibrary = false
    @State private var showSettings = false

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
                let vm = DrawerViewModel(modelContext: modelContext)
                vm.selectedTagID = selectedTagID
                viewModel = vm
            }
        }
        .onChange(of: selectedTagID) { _, newValue in
            viewModel?.selectedTagID = newValue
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
                        TagPill(label: "All", isSelected: selectedTagID == nil) {
                            selectedTagID = nil
                        }
                        // Explicit id keypath, not the Identifiable-based init:
                        // in thin/incremental compilation this expression's
                        // type-checking complexity made the compiler fail to
                        // resolve Tag's macro-generated Identifiable conformance
                        // (whole-module builds and tests were unaffected).
                        // Tag.id is the persistent unique id — same identity.
                        ForEach(vm.allTags, id: \.id) { tag in
                            TagPill(
                                label: tag.name,
                                colorHex: tag.colorHex,
                                isSelected: selectedTagID == tag.id
                            ) {
                                selectedTagID = selectedTagID == tag.id ? nil : tag.id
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
                                    ForEach(vm.allTags) { tag in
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
        // Settings gear pinned at the drawer's lower-left corner (#49 ruling).
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .navigationTitle("Atrium")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showModelLibrary = true
                } label: {
                    Image(systemName: "cube.box")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let chat = ChatRepository.createChat(in: modelContext)
                    selectedChat = chat
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .sheet(isPresented: $showModelLibrary) {
            ModelLibraryView(viewModel: .makeDefault())
        }
        .sheet(isPresented: $showTagEditor) {
            TagEditorSheet(existingTag: tagToEdit) { name, colorHex in
                if let tagToEdit {
                    ChatRepository.updateTag(tagToEdit, name: name, colorHex: colorHex, in: modelContext)
                } else {
                    vm.createTag(name: name, colorHex: colorHex)
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .alert("Rename chat", isPresented: $showRenameAlert) {
            TextField("Title", text: $renameText)
            Button("Save") {
                if let chat = renamingChat {
                    ChatRepository.rename(chat, to: renameText, in: modelContext)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func renameChat(_ chat: Chat) {
        // Draft the new title in state; the alert's Cancel discards it.
        renameText = chat.title
        renamingChat = chat
        showRenameAlert = true
    }

    @State private var renamingChat: Chat?
    @State private var renameText = ""
    @State private var showRenameAlert = false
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
