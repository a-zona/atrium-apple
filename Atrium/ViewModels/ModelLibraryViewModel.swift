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

    private(set) var installed: [InstalledModel] = []
    private(set) var tasks: [String: DownloadTask] = [:]

    init(catalog: Catalog, registry: ModelRegistry, downloadManager: DownloadManager, profile: DeviceProfile) {
        self.catalog = catalog
        self.registry = registry
        self.downloadManager = downloadManager
        self.profile = profile
        refresh()
    }

    func refresh() {
        installed = (try? registry.list()) ?? []
    }

    var totalInstalledBytes: Int64 {
        installed.reduce(0) { $0 + $1.sizeBytes }
    }

    /// Catalog sorted: fit (great → usable → notRecommended), then size ascending.
    var catalogEntries: [CatalogEntry] {
        func rank(_ fit: DeviceFit) -> Int {
            switch fit { case .great: 0; case .usable: 1; case .notRecommended: 2 }
        }
        // Explicit `return`: a getter containing a nested declaration does
        // not get Swift's single-expression implicit return (brief deviation).
        return catalog.models.sorted { a, b in
            let ra = rank(fit(for: a)), rb = rank(fit(for: b))
            if ra != rb { return ra < rb }
            return a.sizeBytes < b.sizeBytes
        }
    }

    func fit(for entry: CatalogEntry) -> DeviceFit {
        FitGrader.grade(entry: entry, profile: profile)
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
        guard let parsed = HFGGUFURLParser.parse(urlString) else { return false }
        let id = "byo-\(parsed.repoID.replacingOccurrences(of: "/", with: "-"))-\(parsed.filename)"
        let displayName = parsed.filename
            .replacingOccurrences(of: ".gguf", with: "")
            .replacingOccurrences(of: "_", with: " ")
        guard let sourceURL = try? HuggingFaceClient.downloadURL(repoID: parsed.repoID,
                                                                 revision: parsed.revision,
                                                                 filename: parsed.filename) else {
            logger.error("malformed BYO URL for \(id, privacy: .public)")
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
        return true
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
    static func makeDefault() -> ModelLibraryViewModel {
        let registry = ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory)
        return ModelLibraryViewModel(
            catalog: try! CatalogStore.loadBundled(),
            registry: registry,
            downloadManager: DownloadManager(registry: registry,
                                             transport: URLSessionDownloadTransport()),
            profile: DeviceProfileProvider.current()
        )
    }
}
