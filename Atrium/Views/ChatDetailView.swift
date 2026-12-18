import SwiftUI
import SwiftData
import UIKit
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "ChatDetail")

/// Maps the raw failure payload (`String(describing:)` of a whisper/capture
/// error — machine-ish text like `transcriptionFailed(code: -1)`) to
/// human-facing alert copy. The raw payload is logged at the failure site,
/// never rendered.
///
/// The matched substring ties to `WhisperError.couldNotInitializeContext`
/// (WhisperBridge/SpeechToTextEngine.swift, public enum with derived
/// `String(describing:)` → `couldNotInitializeContext(path: "...")`, thrown
/// from WhisperEngine.swift at context-init failure). If the bridge case is
/// ever renamed, this match silently degrades to the generic copy below —
/// update it alongside the rename.
private func friendlyFailureCopy(_ raw: String, recordingKept: Bool) -> String {
    if raw.contains("couldNotInitializeContext") {
        return "The dictation model file could not be read. It may be corrupted — re-download it in the model library, or type manually for now."
    }
    if recordingKept {
        return "Transcription failed — your recording is kept. Retry or type manually."
    }
    // No retry buffer: e.g. the capture never started. Don't claim audio is
    // kept when none exists (review fix round 1, Finding 2).
    return "Dictation failed — type your message manually."
}

/// The chat transcript + composer (spec §5.4).
struct ChatDetailView: View {
    let chat: Chat
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ChatViewModel?
    @State private var dictation: DictationViewModel?
    @State private var showPersona = false
    @State private var showPrivacy = false
    @State private var showModelLibrary = false

    var body: some View {
        Group {
            if let viewModel, let dictation {
                ChatTranscriptView(
                    vm: viewModel,
                    chat: chat,
                    dictation: dictation,
                    showPersona: $showPersona,
                    showPrivacy: $showPrivacy,
                    showModelLibrary: $showModelLibrary,
                    onModelConfigChanged: { editedModelID in
                        // Rebind only when the edited model is the one this chat
                        // uses — tweaking another model's parameters shouldn't
                        // affect this chat (review I-3). In-place rebind keeps
                        // the composer draft; an in-flight generation keeps its
                        // already-created stream (Task 5).
                        let chatModelID = chat.modelID
                            ?? AppServices.shared.engineProvider.defaultModelID
                        guard editedModelID == chatModelID else { return }
                        viewModel.updateEngine(
                            AppServices.shared.engineProvider.engine(for: chat))
                    }
                )
            } else {
                Color.clear.onAppear {
                    let engine = AppServices.shared.engineProvider.engine(for: chat)
                    let vm = ChatViewModel(
                        chat: chat,
                        modelContext: modelContext,
                        engine: engine
                    )
                    viewModel = vm
                    // A recording in flight when this chat view is destroyed
                    // (navigated away, or the chat itself deleted) is discarded
                    // via the .onDisappear cancel below: the VM is retained by
                    // its own session task (strong self for the loop's
                    // duration), so teardown must cancel it explicitly —
                    // otherwise the mic stays hot with no visible UI.
                    dictation = DictationViewModel(
                        provider: AppServices.shared.sttProvider,
                        onTranscript: { text in
                            vm.draft = vm.draft.isEmpty ? text : vm.draft + " " + text
                        }
                    )
                    autoLoadIfNeeded(engine)
                }
            }
        }
        .onDisappear {
            // Cancel any recording in flight when this chat view is destroyed
            // or pushed away. cancel() returns state to idle synchronously and
            // stops the capturer in a detached task. NOTE: onDisappear also
            // fires on navigation pushes (the chat detail stays in the stack) —
            // acceptable by design: the dictation UI is gone with the view, and
            // push-to-talk is transient (spec §6.2).
            if let dictation, dictation.state == .recording { dictation.cancel() }
        }
    }

    /// Auto-load on chat open (spec §Chat lifecycle): start the resolved
    /// model's load unless the coordinator's state already covers it or the
    /// device fit grades `.notRecommended` (such models load only through the
    /// picker, where the "may not run" alert can fire). `onAppear` may refire
    /// (navigation pushes) — `ensureLoaded` is idempotent, so refiring is
    /// safe. Mock-resolved chats load nothing.
    private func autoLoadIfNeeded(_ engine: any LanguageModelEngine) {
        let llama = engine as? LlamaEngine
        let resolvedModelID = llama?.modelID
        // Grade against the installed model's file size; if the registry
        // entry vanished between resolution and here, skip auto-load
        // conservatively — a missing file fails loudly at generation time.
        var fit: DeviceFit = .notRecommended("model file missing")
        if let resolvedModelID,
           let model = AppServices.shared.engineProvider.installedModels()
               .first(where: { $0.id == resolvedModelID }) {
            fit = FitGrader.grade(fileSizeBytes: model.sizeBytes,
                                  profile: DeviceProfileProvider.current())
        }
        guard ModelAutoLoadRule.shouldLoad(isMock: engine is MockLanguageModelEngine,
                                           resolvedModelID: resolvedModelID,
                                           state: ModelLoadCoordinator.shared.state,
                                           fit: fit) else { return }
        guard let llama else { return }
        Task { try? await ModelLoadCoordinator.shared.ensureLoaded(for: llama) }
    }
}

/// The transcript + composer, in its own view so `vm` can be @Bindable
/// (required for the `$vm.draft` binding in ComposerBar — a plain function
/// parameter cannot project bindings).
struct ChatTranscriptView: View {
    @Bindable var vm: ChatViewModel
    let chat: Chat
    let dictation: DictationViewModel
    @Binding var showPersona: Bool
    @Binding var showPrivacy: Bool
    @Binding var showModelLibrary: Bool
    /// Rebinds the chat's engine after a model's parameters are edited in
    /// Manage Models, carrying that model's id so the chat ignores edits to
    /// models it doesn't use (review I-3). ChatDetailView owns the view model
    /// and supplies this.
    let onModelConfigChanged: (String) -> Void
    @Environment(\.modelContext) private var modelContext
    @State private var exportItem: ExportFile?
    @State private var showModelPicker = false
    @State private var showCompactSummary = false
    @State private var showFeedback = false
    /// Transient "Model unloaded" toast after an eject from the picker
    /// (Task 7). Mirrors ChatViewModel.commandFeedback's pattern.
    @State private var unloadToast: String?
    @State private var unloadToastClearTask: Task<Void, Never>?

    /// Picker selection writes through `selectModel` — the single choke point
    /// for model switches (Task 5).
    private var modelIDBinding: Binding<String?> {
        Binding(
            get: { chat.modelID },
            set: { newValue in selectModel(newValue) }
        )
    }

    /// The single choke point for model selection: writes `chat.modelID`,
    /// saves, cancels any in-flight generation (spec §Chat lifecycle: a reply
    /// from the old model must not keep streaming under the new model's chip —
    /// the cancelled reply's partial output still persists), rebinds the
    /// engine in place (the composer draft survives — no view rebuild), and
    /// prefetches the model load through `ModelLoadCoordinator`. The prefetch
    /// is idempotent — an already-loaded model returns instantly, and it
    /// dedupes with the auto-load on send and with re-selection of the same
    /// model. Mock selection (`nil`) starts no load.
    private func selectModel(_ newValue: String?) {
        chat.modelID = newValue
        do { try modelContext.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
        let resolved = AppServices.shared.engineProvider.engine(forModelID: newValue)
        vm.stop()
        vm.updateEngine(resolved)
        guard newValue != nil, let llama = resolved as? LlamaEngine else { return }
        Task { try? await ModelLoadCoordinator.shared.ensureLoaded(for: llama) }
    }

    /// The chat's resolved model id for the picker's checkmarks (the Task 6
    /// chip convention): `nil` when the engine resolves to the mock — a
    /// mock-resolved chat checkmarks only the picker's Mock row. Covers the
    /// unregistered-model-id fallback too: `engine(for:)` resolves it to the
    /// mock, so the picker shows no checkmark on any installed model.
    private var resolvedModelID: String? {
        let provider = AppServices.shared.engineProvider
        guard !(provider.engine(for: chat) is MockLanguageModelEngine) else { return nil }
        return chat.modelID ?? provider.defaultModelID
    }

    /// Flashes the eject confirmation toast, auto-clearing after 1.5s —
    /// mirrors ChatViewModel.showCommandFeedback (any pending clear is
    /// cancelled first, so a rapid second eject isn't wiped out early).
    private func showUnloadToast() {
        unloadToast = "Model unloaded"
        unloadToastClearTask?.cancel()
        unloadToastClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            unloadToast = nil
        }
    }

    /// The nav bar's model status chip (Task 6): live load state of this
    /// chat's resolved model. The caller supplies the display name and the
    /// resolved model id (nil = mock resolution) from one engine resolution,
    /// keeping the chip view pure — it only reads the coordinator's
    /// observable state. Tapping opens the picker (same target as the old
    /// name caption).
    @ViewBuilder
    private var modelChip: some View {
        let engine = AppServices.shared.engineProvider.engine(for: chat)
        ModelStatusChip(
            displayName: engine.displayName,
            resolvedModelID: (engine as? LlamaEngine)?.modelID,
            onTap: { showModelPicker = true }
        )
    }

    /// Auto-captured feedback context (#38), built when the sheet opens: the
    /// chat's visible error, the resolved model (nil for the mock — its
    /// "Mock Model" displayName is a dev placeholder, omitted like export
    /// does), and a fresh memory snapshot at presentation time.
    private var feedbackContext: FeedbackContext {
        let engine = AppServices.shared.engineProvider.engine(for: chat)
        let modelDisplayName = engine is MockLanguageModelEngine ? nil : engine.displayName
        return FeedbackContext.make(errorText: vm.lastError,
                                    modelDisplayName: modelDisplayName,
                                    deviceInfo: DeviceInfoService().getDeviceInfo())
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if chat.compactedSummary != nil {
                        Button {
                            showCompactSummary = true
                        } label: {
                            Label("Conversation compacted", systemImage: "text.bubble")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(vm.messages) { message in
                        VStack(spacing: 2) {
                            MessageBubble(
                                role: message.role,
                                content: message.content,
                                onCopy: { UIPasteboard.general.string = message.content },
                                onResend: message.role == .user
                                    ? { Task { await vm.resend(message.content) } }
                                    : nil
                            )
                            if message.role == .assistant,
                               let caption = MessageBubble.statsCaption(generationSeconds: message.generationSeconds,
                                                                       tokenCount: message.tokenCount) {
                                HStack {
                                    Text(caption)
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Spacer(minLength: 40)
                                }
                                .padding(.horizontal, 12)
                            }
                        }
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
                if vm.isGenerating || vm.generationSpeed != nil || vm.contextUsage != nil {
                    HStack(spacing: 8) {
                        if let usage = vm.contextUsage {
                            Text("ctx \(usage.usedTokens)/\(usage.maxTokens)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if let speed = vm.generationSpeed {
                            Text(String(format: "%.1f tok/s", speed))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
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
                if dictation.state == .recording {
                    // Subtle status pill (spec §6.2) — the level bars already
                    // signal active recording; this teaches tap-to-stop.
                    Text("Recording… tap to stop")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 2)
                }
                ComposerBar(
                    draft: $vm.draft,
                    isGenerating: vm.isGenerating,
                    onSend: { Task { await vm.send() } },
                    onStop: { vm.stop() },
                    dictation: dictation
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
                    modelChip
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
                    Button {
                        showFeedback = true
                    } label: {
                        Label("Send Feedback…", systemImage: "exclamationmark.bubble")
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
        .sheet(isPresented: $showCompactSummary) {
            if let summary = chat.compactedSummary {
                NavigationStack {
                    ScrollView {
                        Text(summary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("Compacted Summary")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showCompactSummary = false }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
        .sheet(isPresented: $showPrivacy) {
            PrivacyView()
        }
        .sheet(isPresented: $showFeedback) {
            FeedbackView(context: feedbackContext)
        }
        .sheet(item: $exportItem) { item in
            ActivityView(items: [item.url])
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerSheet(
                modelID: modelIDBinding,
                resolvedModelID: resolvedModelID,
                onEject: {
                    vm.stop()
                    ModelLoadCoordinator.shared.unload()
                    showUnloadToast()
                },
                onManageModels: {
                    showModelLibrary = true
                }
            )
        }
        .sheet(isPresented: $showModelLibrary) {
            ModelLibraryView(
                viewModel: ModelLibraryViewModel.makeDefault(),
                onConfigChanged: onModelConfigChanged
            )
        }
        // Spec §6.3 failure alerts. The three cases are mutually exclusive (one
        // `failure` enum), so three constant-driven `.alert`s suffice.
        .onChange(of: dictation.failure) { _, new in
            if case .transcriptionFailed(let raw) = new {
                // Raw payload is machine-ish (`String(describing: error)`) —
                // log it privately, never render it (Task-4 review carry-in).
                logger.error("transcription failed: \(raw, privacy: .private)")
            }
        }
        .alert("Microphone Access", isPresented: .constant(dictation.failure == .permissionDenied)) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                dictation.dismissFailure()
            }
            Button("Not Now", role: .cancel) { dictation.dismissFailure() }
        } message: {
            Text("Atrium records audio on your device for voice dictation. Audio never leaves your device. Microphone access is denied — enable it in Settings.")
        }
        .alert("Speech Recognition Access", isPresented: .constant(dictation.failure == .speechPermissionDenied)) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                dictation.dismissFailure()
            }
            Button("Not Now", role: .cancel) { dictation.dismissFailure() }
        } message: {
            Text("Atrium uses Apple's on-device speech recognition for native dictation. Speech Recognition access is denied — enable it in Settings, or switch the dictation engine back to Whisper.")
        }
        .alert("Dictation Model Needed", isPresented: .constant(dictation.failure == .sttModelMissing)) {
            Button("Download") {
                dictation.dismissFailure()
                showModelLibrary = true
            }
            Button("Not Now", role: .cancel) { dictation.dismissFailure() }
        } message: {
            Text("Voice dictation needs a speech-to-text model (~150 MB, downloaded once over Wi-Fi).")
        }
        .alert("Transcription Failed", isPresented: .constant(isTranscriptionFailed)) {
            Button("Retry") {
                // Dismiss FIRST: with a `.constant` presentation binding the
                // alert cannot self-dismiss on tap, and retry() no-ops when no
                // buffer was kept (capture-start failures) — without this the
                // button is dead and the alert lingers. A re-failure
                // re-surfaces the alert naturally.
                dictation.dismissFailure()
                Task { await dictation.retry() }
            }
            Button("Dismiss", role: .cancel) { dictation.dismissFailure() }
        } message: {
            Text(transcriptionFailureCopy)
        }
        // Slash-command presentation. Informational output (/status, /help) is
        // a dismissible sheet; /clear is a destructive-confirmation alert; /copy
        // flashes a brief toast. None of it touches the transcript.
        .sheet(item: $vm.commandInfo) { info in
            NavigationStack {
                ScrollView {
                    Text(info.body)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle(info.title)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { vm.commandInfo = nil }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert("Delete all messages?", isPresented: $vm.confirmingClear) {
            Button("Delete All", role: .destructive) {
                ChatRepository.clearMessages(chat, in: modelContext)
                vm.confirmingClear = false
            }
            Button("Cancel", role: .cancel) { vm.confirmingClear = false }
        } message: {
            Text("This removes every message in this chat. It cannot be undone.")
        }
        .overlay(alignment: .bottom) {
            if let feedback = vm.commandFeedback {
                Text(feedback)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 90)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.commandFeedback)
        // Task 7: eject confirmation toast (bottom overlay, same visual
        // language as the command feedback above).
        .overlay(alignment: .bottom) {
            if let unloadToast {
                Text(unloadToast)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 90)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: unloadToast)
    }

    // MARK: Dictation failure surfacing (spec §6.3)

    private var isTranscriptionFailed: Bool {
        if case .transcriptionFailed = dictation.failure { true } else { false }
    }

    private var transcriptionFailureCopy: String {
        if case .transcriptionFailed(let raw) = dictation.failure {
            return friendlyFailureCopy(raw, recordingKept: dictation.canRetry)
        }
        return ""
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
        // Same resolution as the chat header's model label, so the export names
        // the model the user is actually talking to. EngineProvider falls back to
        // the mock engine when no real model is registered for this chat; omit the
        // model rather than write that dev placeholder into the user's file.
        let engine = AppServices.shared.engineProvider.engine(for: chat)
        let modelName = engine is MockLanguageModelEngine ? nil : engine.displayName
        do {
            let url: URL
            switch format {
            case .markdown:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).md")
                try ChatExporter.markdown(for: chat, modelName: modelName).write(to: url, atomically: true, encoding: .utf8)
            case .json:
                url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(fileName).json")
                try ChatExporter.jsonData(for: chat, modelName: modelName).write(to: url)
            }
            exportItem = ExportFile(url: url)
        } catch {
            // Export failure is non-fatal; surface via the existing error channel
            // by leaving exportItem nil. (No alert needed for a convenience action.)
        }
    }
}
