import Foundation
import Observation

// MARK: - Errors, descriptors, state

// NOTE: `Sendable` and `network(any Error & Sendable)` deviate from the brief's
// `network(Error)` sketch because the tests' FakeTransport stores a
// DownloadError inside its Behavior and must conform to DownloadTransacting's
// Sendable requirement, and because errors cross actor boundaries here.
enum DownloadError: Error, Sendable {
    case insufficientDiskSpace(available: Int64, required: Int64)
    case checksumMismatch(expected: String, actual: String)
    case httpStatus(Int)
    case network(any Error & Sendable)
    case cancelled
    case destinationExists
}

struct DownloadDescriptor: Sendable {
    let id: String
    let sourceURL: URL
    let destinationURL: URL
    let expectedSHA256: String?
    let requiredFreeBytes: Int64
    /// Caller-supplied registration metadata (displayName, repoID, revision,
    /// catalogID, contextLength, source, filename). The manager overwrites id,
    /// sizeBytes, localPath, and installedAt at registration time.
    /// `displayName` is derived canonically at the registration sites
    /// (`<repoID>-<quantization>` via ModelNaming); STT entries keep the
    /// catalog's friendly name (phase-11, spec user rulings).
    let model: InstalledModel
}

enum DownloadState: Equatable, Sendable {
    case queued
    case downloading(Double)
    case verifying
    case completed
    case failed(String)
    case cancelled
}

@MainActor
@Observable
final class DownloadTask {
    let id: String
    private(set) var state: DownloadState = .queued

    init(id: String) { self.id = id }

    /// Applies a state transition. Terminal states are sticky: progress
    /// callbacks may land after the terminal hop, and late updates must not
    /// regress a completed/failed/cancelled task. Internal (not fileprivate)
    /// so the Task 7 view model can mark tasks cancelled.
    func update(_ newState: DownloadState) {
        switch state {
        case .completed, .failed, .cancelled:
            return
        case .queued, .downloading, .verifying:
            state = newState
        }
    }
}

// MARK: - Transport seam

protocol DownloadTransacting: Sendable {
    /// Downloads `source` to `destination`, reporting 0...1 progress.
    /// Implementations are responsible for resume support.
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

protocol FileSpaceProviding: Sendable {
    func availableBytes(for url: URL) -> Int64?
}

struct VolumeSpaceProvider: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? {
        // This SDK imports the resource keys as URLResourceKey static members
        // (no URLResourceKeys struct surface).
        let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
        guard let values = try? url.resourceValues(forKeys: [key]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }
}

/// Persists URLSession resumeData between attempts (in-memory for the session;
/// downloads that outlive app termination restart from zero — acceptable v1).
final class ResumeStore: @unchecked Sendable {
    static let shared = ResumeStore()
    private var storage: [String: Data] = [:]
    private let lock = NSLock()
    func save(_ data: Data, forKey key: String) { lock.lock(); storage[key] = data; lock.unlock() }
    func data(forKey key: String) -> Data? { lock.lock(); defer { lock.unlock() }; return storage[key] }
    func remove(forKey key: String) { lock.lock(); storage[key] = nil; lock.unlock() }
}

/// Ephemeral-session download transport. The sketch's `URLSession.DownloadResult`
/// / `task.value` API does not exist in the SDK; this is the delegate-based
/// equivalent: progress and completion arrive via URLSessionDownloadDelegate,
/// the file is moved inside `didFinishDownloadingTo` (the only place the temp
/// file is guaranteed to exist), and resumeData is persisted in ResumeStore so
/// the manager's single retry can resume.
struct URLSessionDownloadTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let resumeKey = destination.path
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        // Spec §3.1 layer 3: model downloads are Wi-Fi-only (hard gate in v1;
        // no user-facing Wi-Fi/cellular setting). Gated at the session level so
        // the resumeData path — which takes no URLRequest — is covered too.
        // Pause-UI and across-termination resume (background sessions) are
        // recorded Plan 3 deferrals.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsCellularAccess = false
        let session = URLSession(configuration: configuration,
                                 delegate: delegate,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let task: URLSessionDownloadTask
        if let resumeData = ResumeStore.shared.data(forKey: resumeKey) {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            var request = URLRequest(url: source)
            request.setValue("Atrium/2.0", forHTTPHeaderField: "User-Agent")
            request.allowsCellularAccess = false
            task = session.downloadTask(with: request)
        }

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    delegate.attach(continuation)
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as DownloadError {
            throw error
        } catch {
            throw DownloadError.network(error as NSError)
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?

    init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func attach(_ continuation: CheckedContinuation<Void, any Error>) {
        lock.lock(); self.continuation = continuation; lock.unlock()
    }

    /// Resumes the attached continuation exactly once (success arrives via
    /// didFinishDownloadingTo; errors via didCompleteWithError).
    private func finish(with result: Result<Void, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
            finish(with: .failure(DownloadError.httpStatus(http.statusCode)))
            return
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: location, to: destination)
            ResumeStore.shared.remove(forKey: destination.path)
            finish(with: .success(()))
        } catch {
            finish(with: .failure(DownloadError.network(error as NSError)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return } // success already resumed in didFinishDownloadingTo
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                finish(with: .failure(DownloadError.cancelled))
                return
            }
            if let resumeData = urlError.downloadTaskResumeData, !resumeData.isEmpty {
                ResumeStore.shared.save(resumeData, forKey: destination.path)
            }
            finish(with: .failure(DownloadError.network(urlError)))
            return
        }
        finish(with: .failure(DownloadError.network(error as NSError)))
    }
}

// MARK: - Manager

actor DownloadManager {
    private let registry: ModelRegistry
    private let transport: any DownloadTransacting
    private let fileSpaceProbe: any FileSpaceProviding
    private var running: [String: Task<URL, any Error>] = [:]

    init(registry: ModelRegistry,
         transport: any DownloadTransacting,
         fileSpaceProbe: any FileSpaceProviding = VolumeSpaceProvider()) {
        self.registry = registry
        self.transport = transport
        self.fileSpaceProbe = fileSpaceProbe
    }

    func start(_ descriptor: DownloadDescriptor, task: DownloadTask) async throws -> URL {
        let work = Task<URL, any Error> {
            try await self.run(descriptor, task: task)
        }
        running[descriptor.id] = work
        defer { running[descriptor.id] = nil }
        do {
            let url = try await work.value
            await task.update(.completed)
            return url
        } catch is CancellationError {
            // start's caller was cancelled; stop the underlying work too.
            work.cancel()
            await task.update(.cancelled)
            throw DownloadError.cancelled
        } catch {
            if case DownloadError.cancelled = error {
                await task.update(.cancelled)
            } else {
                await task.update(.failed(String(describing: error)))
            }
            throw error
        }
    }

    func cancel(_ id: String) {
        running[id]?.cancel()
    }

    private func run(_ descriptor: DownloadDescriptor, task: DownloadTask) async throws -> URL {
        do {
            try Task.checkCancellation()

            // 1. Disk space pre-check (spec §4.1)
            if let available = fileSpaceProbe.availableBytes(for: descriptor.destinationURL),
               available < descriptor.requiredFreeBytes {
                throw DownloadError.insufficientDiskSpace(available: available,
                                                          required: descriptor.requiredFreeBytes)
            }

            // 2. Transfer (exactly one resume retry). The manager owns the
            // destination layout, so ensure the parent directory exists —
            // transports (including test fakes) can write straight to it.
            try FileManager.default.createDirectory(at: descriptor.destinationURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            await task.update(.downloading(0))
            try await transferWithRetry(descriptor, task: task)

            // 3. Verify checksum
            try Task.checkCancellation()
            await task.update(.verifying)
            if let expected = descriptor.expectedSHA256 {
                let actual = try FileChecksum.sha256(of: descriptor.destinationURL)
                guard actual == expected else {
                    try? FileManager.default.removeItem(at: descriptor.destinationURL)
                    throw DownloadError.checksumMismatch(expected: expected, actual: actual)
                }
            }

            // 4. Register (manager fills sizeBytes/localPath/installedAt)
            try Task.checkCancellation()
            try registry.register(finalModel(for: descriptor))
            return descriptor.destinationURL
        } catch is CancellationError {
            throw DownloadError.cancelled
        }
    }

    private func transferWithRetry(_ descriptor: DownloadDescriptor, task: DownloadTask) async throws {
        let progress = Self.progressHandler(for: task)
        do {
            try await transport.run(source: descriptor.sourceURL,
                                    destination: descriptor.destinationURL,
                                    progress: progress)
        } catch let error as DownloadError {
            guard case .network = error else { throw error }
            // Exactly one retry; the transport picks up saved resumeData.
            try await transport.run(source: descriptor.sourceURL,
                                    destination: descriptor.destinationURL,
                                    progress: progress)
        }
    }

    /// Bridges the transport's synchronous @Sendable progress callback to the
    /// MainActor-isolated DownloadTask. Late arrivals are absorbed by
    /// DownloadTask.update's sticky-terminal rule.
    private static func progressHandler(for task: DownloadTask) -> @Sendable (Double) -> Void {
        { fraction in
            Task { await task.update(.downloading(fraction)) }
        }
    }

    private func finalModel(for descriptor: DownloadDescriptor) throws -> InstalledModel {
        var model = descriptor.model
        let destination = descriptor.destinationURL
        if let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path),
           let size = attributes[.size] as? Int64 {
            model.sizeBytes = size
        }
        model.id = descriptor.id
        model.localPath = Self.localPath(of: destination, relativeTo: registry.modelsDirectory)
        model.installedAt = .now
        return model
    }

    private static func localPath(of destination: URL, relativeTo directory: URL) -> String {
        let base = directory.standardizedFileURL.path
        let full = destination.standardizedFileURL.path
        guard full.hasPrefix(base), full.count > base.count else {
            return destination.lastPathComponent
        }
        return String(full.dropFirst(base.count).drop(while: { $0 == "/" }))
    }
}
