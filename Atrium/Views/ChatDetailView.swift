import SwiftUI
import SwiftData

/// The chat transcript + composer (spec §5.4).
struct ChatDetailView: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ChatViewModel?
    @State private var showPersona = false
    @State private var showPrivacy = false

    var body: some View {
        Group {
            if let viewModel {
                ChatTranscriptView(
                    vm: viewModel,
                    chat: chat,
                    showPersona: $showPersona,
                    showPrivacy: $showPrivacy
                )
            } else {
                Color.clear.onAppear {
                    viewModel = ChatViewModel(
                        chat: chat,
                        modelContext: modelContext,
                        engine: AppServices.shared.engine
                    )
                }
            }
        }
    }

}

/// The transcript + composer, in its own view so `vm` can be @Bindable
/// (required for the `$vm.draft` binding in ComposerBar — a plain function
/// parameter cannot project bindings).
struct ChatTranscriptView: View {
    @Bindable var vm: ChatViewModel
    let chat: Chat
    @Binding var showPersona: Bool
    @Binding var showPrivacy: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(vm.messages) { message in
                        MessageBubble(role: message.role, content: message.content)
                            .id(message.id)
                    }
                    if vm.isGenerating {
                        MessageBubble(role: .assistant, content: vm.streamingText)
                            .id("streaming")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: vm.messages.count) { _, _ in
                if let last = vm.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: vm.streamingText) { _, _ in
                if vm.isGenerating { proxy.scrollTo("streaming", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let error = vm.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }
                ComposerBar(
                    draft: $vm.draft,
                    isGenerating: vm.isGenerating,
                    onSend: { Task { await vm.send() } },
                    onStop: { vm.stop() }
                )
            }
        }
        .navigationTitle(chat.title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    HStack(spacing: 6) {
                        if let tag = chat.tag {
                            Circle().fill(Color(hex: tag.colorHex)).frame(width: 8, height: 8)
                        }
                        Text(chat.title).font(.headline).lineLimit(1)
                    }
                    Text(AppServices.shared.engine.displayName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showPersona = true
                    } label: {
                        Label("Persona…", systemImage: "person.crop.square")
                    }
                    Button {
                        showPrivacy = true
                    } label: {
                        Label("Privacy", systemImage: "lock.shield")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showPersona) {
            PersonaSheet(chat: chat)
        }
        .sheet(isPresented: $showPrivacy) {
            PrivacyView()
        }
    }
}
