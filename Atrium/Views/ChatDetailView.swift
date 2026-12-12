import SwiftUI
import SwiftData
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "ChatDetail")

/// The chat transcript + composer (spec §5.4).
struct ChatDetailView: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ChatViewModel?
    @State private var showPersona = false
    @State private var showPrivacy = false
    @State private var showModelLibrary = false

    var body: some View {
        Group {
            if let viewModel {
                ChatTranscriptView(
                    vm: viewModel,
                    chat: chat,
                    showPersona: $showPersona,
                    showPrivacy: $showPrivacy,
                    showModelLibrary: $showModelLibrary
                )
            } else {
                Color.clear.onAppear {
                    viewModel = ChatViewModel(
                        chat: chat,
                        modelContext: modelContext,
                        engine: AppServices.shared.engineProvider.engine(for: chat)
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
    @Binding var showModelLibrary: Bool
    @Environment(\.modelContext) private var modelContext
    @State private var exportItem: ExportFile?
    @State private var showModelPicker = false

    /// Writes chat.modelID through the context (picker selection), saving
    /// immediately. Upstream, RootView keys ChatDetailView on
    /// "\(chat.id)-\(chat.modelID ?? "mock")", so this rebuilds the view
    /// model with the new engine (composer draft is lost — documented).
    private var modelIDBinding: Binding<String?> {
        Binding(
            get: { chat.modelID },
            set: { newValue in
                chat.modelID = newValue
                do { try modelContext.save() } catch {
                    logger.error("save failed: \(error, privacy: .public)")
                }
            }
        )
    }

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
                    HStack(spacing: 8) {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                        if !vm.isGenerating {
                            Button("Retry") { Task { await vm.retryLast() } }
                                .font(.caption)
                        }
                    }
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
                    Button {
                        showModelPicker = true
                    } label: {
                        Text(AppServices.shared.engineProvider.engine(for: chat).displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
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
                    Menu("Export") {
                        Button("Markdown") { export(chat, as: .markdown) }
                        Button("JSON") { export(chat, as: .json) }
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
        .sheet(item: $exportItem) { item in
            ActivityView(items: [item.url])
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerSheet(modelID: modelIDBinding) {
                showModelLibrary = true
            }
        }
        .sheet(isPresented: $showModelLibrary) {
            ModelLibraryView(viewModel: ModelLibraryViewModel.makeDefault())
        }
    }

    private enum ExportFormat { case markdown, json }

    /// `sheet(item:)` requires an Identifiable payload (iOS 26 SDK); URL is not
    /// Identifiable, so wrap the exported file URL in this small struct.
    private struct ExportFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    private func export(_ chat: Chat, as format: ExportFormat) {
        let fileName = "atrium-\(chat.id.uuidString.prefix(8))"
        do {
            let url: URL
            switch format {
            case .markdown:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).md")
                try ChatExporter.markdown(for: chat).write(to: url, atomically: true, encoding: .utf8)
            case .json:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).json")
                try ChatExporter.jsonData(for: chat).write(to: url)
            }
            exportItem = ExportFile(url: url)
        } catch {
            // Export failure is non-fatal; surface via the existing error channel
            // by leaving exportItem nil. (No alert needed for a convenience action.)
        }
    }
}
