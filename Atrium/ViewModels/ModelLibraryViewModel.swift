import Foundation
import Observation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "ModelLibrary")

/// Drives the model library UI (spec §4.1): installed-model management,
/// catalog downloads with fit grading, and bring-your-own GGUF references.
@MainActor
@Observable
final class ModelLibraryViewModel {
    let catalog: Catalog
    let registry: ModelRegistry
    let downloadManager: DownloadManager
    let profile: DeviceProfile
    /// Dictation default-model state (spec §4.1). Defaults to a provider over
    /// the app's real models directory so existing call sites keep compiling;
    /// `makeDefault()` passes one sharing the VM's own registry.
    let sttProvider: STTEngineProvider

    private(set) var installed: [InstalledModel] = []
    private(set) var tasks: [String: DownloadTask] = [:]
    /// User-facing feedback for a rejected BYO add (unparseable input or a
    /// malformed download URL). Cleared on acceptance and on new input.
    private(set) var byoError: String?

    // MARK: Device info (UX monitor feature, Task 5)

    private let deviceInfoService = DeviceInfoService()
    private(set) var deviceInfo: DeviceInfo?

    func refreshDeviceInfo() {
        deviceInfo = deviceInfoService.getDeviceInfo()
    }

    // MARK: HuggingFace search (UX search feature, Task 2)

    /// Search client for the HF `/api/models` endpoint. Injectable so tests
    /// run without network (global plan constraint); defaults to the real
    /// client in production wiring.
    private let searchClient: HuggingFaceSearchClient

    // The task brief specified `private(set)` for the search state, but the
    // search UI (Task 3) binds searchQuery to a TextField and the view model's
    // own tests seed searchQuery/searchResults — `private(set)` blocks both
    // from other files even under `@testable import`. search()/clearSearch()
    // remain the mutating entry points; isSearching/searchError stay
    // write-private as brief.
    /// Raw query text as typed. `search()` reads it on demand — debouncing is
    /// a UI concern (brief: Task 2 design).
    var searchQuery: String = ""
    /// In-memory results of the last successful search; never persisted.
    var searchResults: [HuggingFaceSearchResult] = []
    /// Sort applied to searches; the search UI's sort control writes this.
    var searchSort: HuggingFaceSearchSort = .downloads
    private(set) var isSearching: Bool = false
    /// User-facing failure message for the last search; nil on success.
    private(set) var searchError: String?

    init(catalog: Catalog, registry: ModelRegistry, downloadManager: DownloadManager, profile: DeviceProfile,
         sttProvider: STTEngineProvider = STTEngineProvider(registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory)),
         searchClient: HuggingFaceSearchClient = HuggingFaceSearchClient()) {
        self.catalog = catalog
        self.registry = registry
        self.downloadManager = downloadManager
        self.profile = profile
        self.sttProvider = sttProvider
        self.searchClient = searchClient
        refresh()
        refreshDeviceInfo()
    }

    func refresh() {
        installed = (try? registry.list()) ?? []
    }

    var totalInstalledBytes: Int64 {
        installed.reduce(0) { $0 + $1.sizeBytes }
    }

    /// LLM catalog entries only, sorted: fit (great → usable → notRecommended),
    /// then size ascending. STT entries render in their own "Speech-to-Text"
    /// section and are never fit-graded — filtering here keeps whisper rows out
    /// of the LLM catalog, where FitGrader would hand them green "Runs great"
    /// badges against chat RAM (final review I-1).
    var catalogEntries: [CatalogEntry] {
        func rank(_ fit: DeviceFit) -> Int {
            switch fit { case .great: 0; case .usable: 1; case .notRecommended: 2 }
        }
        // Explicit `return`: a getter containing a nested declaration does
        // not get Swift's single-expression implicit return (brief deviation).
        return catalog.models.filter { $0.kind == .languageModel }.sorted { a, b in
            let ra = rank(fit(for: a)), rb = rank(fit(for: b))
            if ra != rb { return ra < rb }
            return a.sizeBytes < b.sizeBytes
        }
    }

    func fit(for entry: CatalogEntry) -> DeviceFit {
        FitGrader.grade(entry: entry, profile: profile)
    }

    // MARK: Speech-to-text (Plan 3, spec §4.1)

    /// STT catalog rows (whisper base/small). Deliberately NOT fit-graded:
    /// FitGrader grades LLMs against chat RAM; STT models are small and
    /// ungraded by design.
    var sttEntries: [CatalogEntry] {
        CatalogStore.entries(ofKind: .speechToText, in: catalog)
    }

    /// The model currently backing dictation (nil until the user picks one —
    /// `STTEngineProvider.resolve()` then drives the first-use download prompt).
    var defaultSTTModelID: String? { sttProvider.defaultSTTModelID }

    func setDefaultSTT(_ entry: CatalogEntry) {
        // Only installed STT models can be the dictation default (spec §4.1:
        // registry-membership resolution). The UI only offers this on installed
        // rows; the guard keeps direct callers honest too.
        guard registry.contains(id: entry.id) else { return }
        sttProvider.setDefaultSTTModelID(entry.id)
        refresh()
    }

    func startDownload(_ entry: CatalogEntry) {
        guard tasks[entry.id] == nil || isTerminal(tasks[entry.id]!.state) else { return }
        guard let sourceURL = try? HuggingFaceClient.downloadURL(entry: entry) else {
            logger.error("malformed catalog URL for \(entry.id, privacy: .public)")
            return
        }
        let task = DownloadTask(id: entry.id)
        tasks[entry.id] = task
        let descriptor = DownloadDescriptor(
            id: entry.id,
            sourceURL: sourceURL,
            destinationURL: registry.modelsRootURL().appendingPathComponent("\(entry.id)/\(entry.filename)"),
            expectedSHA256: entry.sha256,
            requiredFreeBytes: entry.sizeBytes + FitGrader.runtimeOverheadBytes,
            model: InstalledModel(id: entry.id, displayName: entry.name, repoID: entry.repoID,
                                  revision: entry.revision, filename: entry.filename, sizeBytes: 0,
                                  localPath: "", installedAt: .now, source: "catalog",
                                  catalogID: entry.id, contextLength: entry.contextLength)
        )
        Task {
            do {
                _ = try await downloadManager.start(descriptor, task: task)
                refresh()
            } catch is CancellationError {
                logger.debug("download \(entry.id, privacy: .public) cancelled")
            } catch DownloadError.cancelled {
                logger.debug("download \(entry.id, privacy: .public) cancelled")
            } catch {
                logger.error("download \(entry.id, privacy: .public) failed: \(error, privacy: .public)")
            }
        }
    }

    func cancelDownload(id: String) {
        Task { await downloadManager.cancel(id) }
        if let task = tasks[id] { task.update(.cancelled) }
    }

    func delete(_ model: InstalledModel) {
        try? registry.unregister(id: model.id, deleteFile: true)
        refresh()
    }

    @discardableResult
    func addBYO(urlString: String) -> Bool {
        guard let parsed = HFGGUFURLParser.parse(urlString) else {
            byoError = "Couldn't read that link — expected a huggingface.co owner/repo/file.gguf URL"
            return false
        }
        let id = "byo-\(parsed.repoID.replacingOccurrences(of: "/", with: "-"))-\(parsed.filename)"
        let displayName = parsed.filename
            .replacingOccurrences(of: ".gguf", with: "")
            .replacingOccurrences(of: "_", with: " ")
        // In-flight duplicate guard, mirroring startDownload: a task that
        // exists and is NOT terminal means the download is already running —
        // ignore the duplicate rather than start a second download to the same
        // destination. A terminal (completed/failed/cancelled) task falls
        // through and behaves like startDownload's re-download: a fresh task
        // replaces it.
        guard tasks[id] == nil || isTerminal(tasks[id]!.state) else { return false }
        let sourceURL: URL
        do {
            sourceURL = try HuggingFaceClient.downloadURL(repoID: parsed.repoID,
                                                          revision: parsed.revision,
                                                          filename: parsed.filename)
        } catch {
            logger.error("malformed BYO URL for \(id, privacy: .public): \(error, privacy: .public)")
            byoError = error.localizedDescription
            return false
        }
        let task = DownloadTask(id: id)
        tasks[id] = task
        let descriptor = DownloadDescriptor(
            id: id,
            sourceURL: sourceURL,
            destinationURL: registry.modelsRootURL().appendingPathComponent("\(id)/\(parsed.filename)"),
            expectedSHA256: nil,
            requiredFreeBytes: FitGrader.runtimeOverheadBytes,
            model: InstalledModel(id: id, displayName: displayName, repoID: parsed.repoID,
                                  revision: parsed.revision, filename: parsed.filename, sizeBytes: 0,
                                  localPath: "", installedAt: .now, source: "byo",
                                  catalogID: nil, contextLength: 4096)
        )
        Task {
            do {
                _ = try await downloadManager.start(descriptor, task: task)
                refresh()
            } catch is CancellationError {
                logger.debug("BYO download \(id, privacy: .public) cancelled")
            } catch DownloadError.cancelled {
                logger.debug("BYO download \(id, privacy: .public) cancelled")
            } catch {
                logger.error("BYO download \(id, privacy: .public) failed: \(error, privacy: .public)")
            }
        }
        byoError = nil
        return true
    }

    /// Clears BYO rejection feedback when the user starts typing again
    /// (the view's TextField change handler).
    func clearBYOError() { byoError = nil }

    /// Runs a search against the HF models API for the current `searchQuery`
    /// (brief: Task 2). On-demand only — no debounce here, that's a UI
    /// concern. An empty/whitespace query clears results without a request.
    func search() async {
        guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchResults = []
            searchError = nil
            return
        }

        isSearching = true
        searchError = nil

        do {
            searchResults = try await searchClient.search(query: searchQuery, sort: searchSort)
        } catch {
            searchResults = []
            searchError = error.localizedDescription
        }

        isSearching = false
    }

    /// Resets search state; the library view calls this when it goes away
    /// (brief: "clear search when leaving model library").
    func clearSearch() {
        searchQuery = ""
        searchResults = []
        searchError = nil
    }

    private func isTerminal(_ state: DownloadState) -> Bool {
        if case .completed = state { return true }
        if case .failed = state { return true }
        if case .cancelled = state { return true }
        return false
    }
}

extension ModelLibraryViewModel {
    /// Default wiring for the library sheet: the bundled catalog, the app's
    /// real models directory, and the current device profile. Catalog.json
    /// ships with the app target, so a missing manifest is a packaging bug.
    /// `searchClient` defaults to the live HF client; tests inject a
    /// mock-session client (see ModelLibrarySearchTests).
    static func makeDefault(searchClient: HuggingFaceSearchClient = HuggingFaceSearchClient()) -> ModelLibraryViewModel {
        let registry = ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory)
        return ModelLibraryViewModel(
            catalog: try! CatalogStore.loadBundled(),
            registry: registry,
            downloadManager: DownloadManager(registry: registry,
                                             transport: URLSessionDownloadTransport()),
            profile: DeviceProfileProvider.current(),
            sttProvider: STTEngineProvider(registry: registry),
            searchClient: searchClient
        )
    }
}
