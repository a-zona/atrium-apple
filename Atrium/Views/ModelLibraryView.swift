import SwiftUI

/// Model library: installed models + storage, curated catalog with fit badges,
/// and bring-your-own GGUF (spec §4.1).
struct ModelLibraryView: View {
    @State private var viewModel: ModelLibraryViewModel
    @State private var byoInput = ""
    // True only once a search for the *current* query has completed. Prevents
    // "No results found" flashing during the debounce window (or any gap)
    // before a search starts.
    @State private var hasSearchedCurrentQuery = false
    /// Search result whose repo the user tapped; drives the navigation to the
    /// quantization browser (`.navigationDestination(item:)` below).
    @State private var selectedRepo: HuggingFaceSearchResult?
    @Environment(\.dismiss) private var dismiss
    /// Installed model whose parameters are being edited (drives the params sheet).
    @State private var paramsModel: InstalledModel?
    /// Drives the About sheet (app identity, #45).
    @State private var showAbout = false
    /// Called after the user saves a model's parameters here, carrying that
    /// model's id, so an open chat re-resolves its engine — but only if it's the
    /// chat's own model (#18, review I-3). Nil when presented outside a chat.
    let onConfigChanged: ((String) -> Void)?

    init(viewModel: ModelLibraryViewModel, onConfigChanged: ((String) -> Void)? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.onConfigChanged = onConfigChanged
    }

    var body: some View {
        NavigationStack {
            List {
                // HuggingFace search (Task 3): search bar, sort picker, and
                // results live above the installed models and curated catalog.
                Section {
                    HStack {
                        TextField("Search HuggingFace...", text: $viewModel.searchQuery)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                Task {
                                    await viewModel.search()
                                    hasSearchedCurrentQuery = true
                                }
                            }

                        if !viewModel.searchQuery.isEmpty {
                            Button {
                                viewModel.clearSearch()
                                hasSearchedCurrentQuery = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onChange(of: viewModel.searchQuery) { _, newValue in
                        hasSearchedCurrentQuery = false
                        Task {
                            try? await Task.sleep(nanoseconds: 500_000_000)  // 500ms debounce
                            if viewModel.searchQuery == newValue {
                                await viewModel.search()
                                hasSearchedCurrentQuery = true
                            }
                        }
                    }
                }

                if !viewModel.searchQuery.isEmpty {
                    Section {
                        Picker("Sort by", selection: $viewModel.searchSort) {
                            Text("Most Downloads").tag(HuggingFaceSearchSort.downloads)
                            Text("Most Likes").tag(HuggingFaceSearchSort.likes)
                            Text("Recently Updated").tag(HuggingFaceSearchSort.lastModified)
                            Text("Recently Published").tag(HuggingFaceSearchSort.created)
                        }
                        .pickerStyle(.menu)
                        .onChange(of: viewModel.searchSort) { _, _ in
                            Task {
                                await viewModel.search()
                                hasSearchedCurrentQuery = true
                            }
                        }
                    }
                }

                if viewModel.isSearching {
                    Section("Search Results") {
                        HStack {
                            ProgressView()
                            Text("Searching...")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let error = viewModel.searchError {
                    Section("Search Results") {
                        Text("Search failed: \(error)")
                            .foregroundStyle(.red)
                    }
                } else if !viewModel.searchResults.isEmpty {
                    Section("Search Results") {
                        ForEach(viewModel.searchResults) { result in
                            searchResultRow(result)
                        }
                    }
                } else if !viewModel.searchQuery.isEmpty && hasSearchedCurrentQuery {
                    Section("Search Results") {
                        Text("No results found")
                            .foregroundStyle(.secondary)
                    }
                }

                // Device info (Task 5): static hardware snapshot above the
                // installed models — it informs model fit. App identity (app
                // version, llama.cpp version, repo link) lives in the About
                // sheet instead (#45). Refreshed once at view-model init. If
                // deviceInfo is nil the whole section hides (pre-existing
                // guard — not restructured).
                if let info = viewModel.deviceInfo {
                    Section("Device Info") {
                        // Apple Silicon: CPU and GPU are the same chip, so one
                        // row reads cleaner than two (#11). cpuType is already
                        // the mapped chip name (e.g. "Apple M3").
                        LabeledContent("CPU/GPU") {
                            Text(info.cpuType)
                        }
                        LabeledContent("Cores") {
                            Text(String(info.coreCount))
                        }
                        LabeledContent("RAM") {
                            Text("\(info.ramTotal / 1_000_000_000) GB")
                        }
                        LabeledContent("Disk Free") {
                            Text("\(info.diskFree / 1_000_000_000) GB / \(info.diskTotal / 1_000_000_000) GB")
                        }
                    }
                }

                // In memory (Task 2, #46): live view of what the engine
                // currently holds, read directly from the coordinator in the
                // body (Observation-tracked, same pattern as the picker's
                // resident row). Ejecting here gives no toast — the section
                // disappearing plus the Loaded capsule clearing is the
                // feedback.
                if case .loaded(_, let displayName, _, let residentBytes) = ModelLoadCoordinator.shared.state {
                    Section("In memory") {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(displayName)
                                Text("\(Atrium.formatResidentGB(residentBytes)) resident")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Eject") {
                                ModelLoadCoordinator.shared.unload()
                            }
                            .buttonStyle(.bordered)
                            .foregroundStyle(.red)
                        }
                    }
                }

                Section("Installed") {
                    if viewModel.installed.isEmpty {
                        Text("No models yet — download one below").foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.installed) { model in
                        HStack {
                            VStack(alignment: .leading) {
                                HStack(spacing: 6) {
                                    Text(model.displayName)
                                    if viewModel.loadedModelID == model.id {
                                        Text("Loaded")
                                            .font(.caption2).fontWeight(.semibold)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text("\(model.sizeBytes / 1_000_000) MB · \(model.source)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu {
                                Button {
                                    paramsModel = model
                                } label: {
                                    Label("Parameters…", systemImage: "slider.horizontal.3")
                                }
                                if viewModel.loadedModelID == model.id {
                                    Button(role: .destructive) {
                                        viewModel.unloadLoadedModel()
                                    } label: {
                                        Label("Unload", systemImage: "eject")
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        // Resolve the models BEFORE deleting: each delete
                        // triggers refresh(), which reassigns `installed` and
                        // would shift the remaining offsets out of range.
                        let models = offsets.map { viewModel.installed[$0] }
                        for model in models { viewModel.delete(model) }
                    }
                    if !viewModel.installed.isEmpty {
                        Text("Total: \(viewModel.totalInstalledBytes / 1_000_000) MB")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Catalog") {
                    ForEach(viewModel.catalogEntries) { entry in
                        catalogRow(entry)
                    }
                }

                // Plan 3, spec §4.1: dictation model management. Installed STT
                // models also appear in "Installed" above (registry-driven,
                // Plan 2 behavior — kept); rows here add download + the
                // "Use for dictation" default picker. No fit badges: FitGrader
                // grades LLMs against chat RAM; STT models are small and
                // ungraded by design.
                Section("Speech-to-Text") {
                    Picker("Dictation Engine", selection: Binding(
                        get: { viewModel.dictationEngine },
                        set: { viewModel.setDictationEngine($0) }
                    )) {
                        Text("Apple (on-device)").tag(STTEngineProvider.DictationEngine.native)
                        Text("Whisper (model)").tag(STTEngineProvider.DictationEngine.whisper)
                    }
                    ForEach(viewModel.sttEntries) { entry in
                        sttRow(entry)
                    }
                }

                Section("Bring your own GGUF") {
                    TextField("huggingface.co/owner/repo/model-Q4_K_M.gguf", text: $byoInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: byoInput) { _, _ in viewModel.clearBYOError() }
                        .onSubmit {
                            if viewModel.addBYO(urlString: byoInput) { byoInput = "" }
                        }
                    Button("Add") {
                        if viewModel.addBYO(urlString: byoInput) { byoInput = "" }
                    }
                    .disabled(byoInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let byoError = viewModel.byoError {
                        Text(byoError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Models")
            // Live loaded-state (Task 8, issue #35): the Installed section's
            // Loaded capsule and Unload menu item read viewModel.loadedModelID,
            // a snapshot refreshed only by refresh(). Watching the coordinator's
            // state re-derives it whenever a background prefetch load, picker
            // eject, or param-change invalidation moves what's resident — no
            // visual change to the screen (spec non-goal).
            .onChange(of: ModelLoadCoordinator.shared.state) { _, _ in
                viewModel.refreshLoadedState()
            }
            // Presentation-timing fix (#46): re-derive the loaded snapshot on
            // every presentation — a load that completed before the sheet
            // opened would otherwise leave the capsule stale until the next
            // state transition. Idempotent; complements the onChange above.
            .onAppear {
                viewModel.refreshLoadedState()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAbout = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("About")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(item: $selectedRepo) { result in
                RepoQuantizationsView(viewModel: viewModel, repo: result)
            }
            .sheet(item: $paramsModel) { model in
                ModelParametersSheet(model: model, onSaved: {
                    viewModel.refresh()
                    onConfigChanged?(model.id)
                })
            }
            .sheet(isPresented: $showAbout) {
                AboutView()
            }
        }
    }

    @ViewBuilder
    private func searchResultRow(_ result: HuggingFaceSearchResult) -> some View {
        let badges = CapabilityBadges.badges(pipelineTag: result.pipelineTag, tags: result.tags)
        Button {
            selectedRepo = result
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.id).font(.body)
                        Text("\(result.author) · \(result.downloads) downloads · \(result.lastModified)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !badges.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(badges, id: \.self) { badge in
                                    Text(badge)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color(.systemGray5), in: Capsule())
                                }
                            }
                        }
                    }
                    Spacer()
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func catalogRow(_ entry: CatalogEntry) -> some View {
        let installed = viewModel.installed.contains { $0.id == entry.id }
        let task = viewModel.tasks[entry.id]
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.body)
                    Text("\(entry.family) · \(entry.quantization) · \(entry.sizeBytes / 1_000_000) MB · \(entry.license)")
                        .font(.caption).foregroundStyle(.secondary)
                    fitBadge(entry)
                }
                Spacer()
                downloadControl(entry: entry, installed: installed, task: task)
            }
            if let task, case .downloading(let fraction) = task.state {
                ProgressView(value: fraction)
            }
            if let task, case .failed(let message) = task.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func sttRow(_ entry: CatalogEntry) -> some View {
        let installed = viewModel.installed.contains { $0.id == entry.id }
        let task = viewModel.tasks[entry.id]
        let isDefault = viewModel.defaultSTTModelID == entry.id
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.body)
                    Text("\(entry.family) · \(Self.sttSizeFormatter.string(fromByteCount: Int64(entry.sizeBytes))) · \(entry.license)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                downloadControl(entry: entry, installed: installed, task: task)
            }
            if let task, case .downloading(let fraction) = task.state {
                ProgressView(value: fraction)
            }
            if let task, case .failed(let message) = task.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            if installed {
                HStack {
                    if isDefault {
                        Label("Dictation default", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.tint)
                    } else {
                        Button("Use for dictation") { viewModel.setDefaultSTT(entry) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Spacer()
                    if let model = viewModel.installed.first(where: { $0.id == entry.id }) {
                        Button(role: .destructive) { viewModel.delete(model) } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .accessibilityLabel("Delete \(entry.name)")
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private static let sttSizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    @ViewBuilder
    private func fitBadge(_ entry: CatalogEntry) -> some View {
        DeviceFitBadge(fit: viewModel.fit(for: entry))
    }

    @ViewBuilder
    private func downloadControl(entry: CatalogEntry, installed: Bool, task: DownloadTask?) -> some View {
        if installed {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
        } else if let task, !isTerminal(task.state) {
            Button("Cancel") { viewModel.cancelDownload(id: entry.id) }
                .buttonStyle(.bordered)
        } else {
            Button("Download") { viewModel.startDownload(entry) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func isTerminal(_ state: DownloadState) -> Bool {
        if case .completed = state { return true }
        if case .failed = state { return true }
        if case .cancelled = state { return true }
        return false
    }
}

/// Device-fit badge shared by the library catalog rows and the quantization
/// browser: three cases (Runs great / Usable / reason) with the same labels,
/// icons, colors, and fonts the catalog rows have always used.
struct DeviceFitBadge: View {
    let fit: DeviceFit

    var body: some View {
        switch fit {
        case .great:
            Label("Runs great", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
        case .usable:
            Label("Usable", systemImage: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(.orange)
        case .notRecommended(let reason):
            Label(reason, systemImage: "xmark.circle.fill").font(.caption2).foregroundStyle(.red)
        }
    }
}
