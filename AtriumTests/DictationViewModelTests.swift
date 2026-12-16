import Foundation
import Synchronization
import Testing
import WhisperBridge
@testable import Atrium

// MARK: - Fakes
//
// NO test here touches a live microphone or the network: capture, permission,
// and STT behavior all flow through these seams. AVAudioCapturer itself is
// intentionally untested at unit level (it needs a live mic) — Task 7's
// simulator E2E exercises the real engine path against the host Mac mic, and
// the human walkthrough covers it on device.

/// Scriptable capture double. `start()` flushes `levelScript` into the level
/// stream and deliberately does NOT finish it (the cap test relies on the
/// stream staying open until `stop()`).
private final class FakeCapturer: AudioCapturing, @unchecked Sendable {
    var scriptedAudio = CapturedAudio(samples: [0.1, 0.2], sampleRate: 16_000, elapsed: 0.5)
    var levelScript: [CapturedLevel] = []
    var throwOnStart = false

    private struct Flags {
        var startCalled = false
        var stopCalled = false
    }
    private let flags = Mutex(Flags())
    private let levelStream = AsyncStream<CapturedLevel>.makeStream()

    var levels: AsyncStream<CapturedLevel> { levelStream.stream }
    var startCalled: Bool { flags.withLock { $0.startCalled } }
    var stopCalled: Bool { flags.withLock { $0.stopCalled } }

    func start() throws {
        flags.withLock { $0.startCalled = true }
        if throwOnStart { throw AudioCapturerError.engineStartFailed("fake") }
        for level in levelScript { levelStream.continuation.yield(level) }
        // do NOT finish — cap tests rely on the stream staying open
    }

    func stop() async -> CapturedAudio {
        flags.withLock { $0.stopCalled = true }
        levelStream.continuation.finish()
        return scriptedAudio
    }
}

private final class FakePermission: MicPermissionProviding, @unchecked Sendable {
    private struct Box {
        var state: MicPermissionState = .authorized
        var requestResult: MicPermissionState?
        var requestCalled = false
    }
    private let box = Mutex(Box())

    var state: MicPermissionState {
        get { box.withLock { $0.state } }
        set { box.withLock { $0.state = newValue } }
    }
    var requestResult: MicPermissionState? {
        get { box.withLock { $0.requestResult } }
        set { box.withLock { $0.requestResult = newValue } }
    }
    var requestCalled: Bool { box.withLock { $0.requestCalled } }

    func request() async -> MicPermissionState {
        box.withLock {
            $0.requestCalled = true
            return $0.requestResult ?? $0.state
        }
    }
}

/// Fake STT engine injected via `STTEngineProvider.engineFactory`. The gate
/// suspends `transcribe` until `releaseTranscribe()` so tests can observe the
/// VM's transient `.transcribing` state deterministically (the release is a
/// buffered stream yield: releasing before entry never deadlocks).
private final class FakeSTTEngine: SpeechToTextEngine, @unchecked Sendable {
    let displayName = "Fake"

    private struct Script {
        var result: Result<String, any Error> = .success("hello world")
        var gateTranscribe = false
        var receivedSamples: [Float]?
        var callCount = 0
    }
    private let script = Mutex(Script())
    private let gate = AsyncStream<Bool>.makeStream()

    init(result: Result<String, any Error> = .success("hello world")) {
        script.withLock { $0.result = result }
    }

    var result: Result<String, any Error> {
        get { script.withLock { $0.result } }
        set { script.withLock { $0.result = newValue } }
    }
    var receivedSamples: [Float]? { script.withLock { $0.receivedSamples } }
    var callCount: Int { script.withLock { $0.callCount } }

    func armGate() { script.withLock { $0.gateTranscribe = true } }
    func releaseTranscribe() { gate.continuation.yield(true) }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        let (result, gated) = script.withLock {
            $0.receivedSamples = samples
            $0.callCount += 1
            return ($0.result, $0.gateTranscribe)
        }
        if gated {
            for await _ in gate.stream { break } // wait for releaseTranscribe()
        }
        return try result.get()
    }
}

/// Distinguishable native engine for #25 tests — `requiresSpeechAuthorization`
/// is true, so DictationViewModel gates recording on speech permission.
private final class FakeNativeEngine: SpeechToTextEngine, @unchecked Sendable {
    let displayName = "Fake Native"
    var requiresSpeechAuthorization: Bool { true }
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String { "native transcript" }
}

/// Scriptable speech-permission double (mirrors FakePermission).
private final class FakeSpeechPermission: SpeechPermissionProviding, @unchecked Sendable {
    private struct Box {
        var state: SpeechPermissionState = .authorized
        var requestResult: SpeechPermissionState?
        var requestCalled = false
    }
    private let box = Mutex(Box())

    var state: SpeechPermissionState {
        get { box.withLock { $0.state } }
        set { box.withLock { $0.state = newValue } }
    }
    var requestResult: SpeechPermissionState? {
        get { box.withLock { $0.requestResult } }
        set { box.withLock { $0.requestResult = newValue } }
    }
    var requestCalled: Bool { box.withLock { $0.requestCalled } }

    func request() async -> SpeechPermissionState {
        box.withLock {
            $0.requestCalled = true
            return $0.requestResult ?? $0.state
        }
    }
}

// MARK: - Helpers

/// Bounded wait for a condition (this toolchain's Testing has no withTimeout).
/// Returns false on timeout so callers turn it into a clean #expect instead of
/// hanging the suite.
private func waitFor(_ condition: @escaping @Sendable () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

// MARK: - Suite
//
// .serialized: tests suspend at real await points while the global STT-default
// UserDefaults key is set; running them concurrently would let one test's
// defer-restore clobber another's key (Plan 2 pollution lesson).

@MainActor
@Suite(.serialized)
struct DictationViewModelTests {
    private static let defaultKey = "atrium.defaultSTTModelID"

    /// Temp-dir registry with one registered STT model + fake engine factory.
    /// Returns the provider and the temp dir (caller removes it in defer).
    private func makeRegisteredProvider(_ engine: FakeSTTEngine) throws -> (STTEngineProvider, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        try registry.register(InstalledModel(
            id: "whisper-base", displayName: "Test base", repoID: "a/b", revision: "r",
            filename: "ggml-base.bin", sizeBytes: 100, localPath: "models/whisper-base/ggml-base.bin",
            installedAt: .now, source: "catalog", catalogID: "whisper-base", contextLength: 4096))
        var provider = STTEngineProvider(registry: registry)
        provider.engineFactory = { _, _ in engine }
        // Force the whisper path: these tests predate native dictation and must
        // stay deterministic (the real NativeSpeechEngine.isAvailable is not
        // CI-stable). Native tests opt in by overriding this seam.
        provider.isNativeAvailable = { false }
        return (provider, dir)
    }

    /// Sets the global default STT model id for the duration of `body`, then
    /// restores the original value so tests don't pollute UserDefaults
    /// (async variant of the WhisperEngineTests pattern).
    private func withDefaultSTTModelID(_ value: String?,
                                       _ body: () async throws -> Void) async rethrows {
        let original = UserDefaults.standard.string(forKey: Self.defaultKey)
        defer { UserDefaults.standard.set(original, forKey: Self.defaultKey) }
        UserDefaults.standard.set(value, forKey: Self.defaultKey)
        try await body()
    }

    // 1
    @Test func happyPathDeliversTranscriptToComposer() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        var transcripts: [String] = []
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { transcripts.append($0) })
            await vm.toggle()
            #expect(vm.state == .recording)
            #expect(capturer.startCalled)

            // Second tap: the gated engine holds the VM in .transcribing so
            // the intermediate state is observed deterministically.
            engine.armGate()
            let finishTask = Task { await vm.toggle() }
            var sawTranscribing = false
            for _ in 0..<400 { // ~2 s budget at 5 ms
                if vm.state == .transcribing { sawTranscribing = true; break }
                try? await Task.sleep(for: .milliseconds(5))
            }
            #expect(sawTranscribing, "state must pass through .transcribing")
            engine.releaseTranscribe()
            await finishTask.value

            #expect(vm.state == .idle)
            #expect(vm.failure == nil)
            #expect(transcripts == ["hello world"])
            #expect(engine.receivedSamples == capturer.scriptedAudio.samples)

            // retryBuffer must be gone after success: retry() is a no-op.
            await vm.retry()
            #expect(engine.callCount == 1)
        }
    }

    // 2
    @Test func permissionDeniedSurfacesFailure() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        let permission = FakePermission()
        permission.state = .denied
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: permission,
                                        capturerFactory: { capturer },
                                        onTranscript: { _ in })
            await vm.toggle()
            #expect(vm.failure == .permissionDenied)
            #expect(vm.state == .idle)
            #expect(!capturer.startCalled)
            #expect(!permission.requestCalled) // denied is terminal: no re-prompt
        }
    }

    // MARK: Native dictation (#25)

    @Test func resolveReturnsNativeByDefaultWhenAvailable() throws {
        let (registered, dir) = try makeRegisteredProvider(FakeSTTEngine())
        defer { try? FileManager.default.removeItem(at: dir) }
        var provider = registered
        provider.isNativeAvailable = { true }
        provider.makeNativeEngine = { FakeNativeEngine() }
        // dictationEngine defaults to .native, so native wins when available.
        #expect(provider.resolve() is FakeNativeEngine)
    }

    @Test func resolveFallsBackToWhisperWhenNativeUnavailable() async throws {
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(FakeSTTEngine())
            defer { try? FileManager.default.removeItem(at: dir) }
            // makeRegisteredProvider forces isNativeAvailable = false → whisper.
            #expect(provider.resolve() is FakeSTTEngine)
        }
    }

    @Test func nativeDictationGatesOnSpeechPermissionDenied() async throws {
        let capturer = FakeCapturer()
        let speech = FakeSpeechPermission()
        speech.state = .notDetermined
        speech.requestResult = .denied
        let (registered, dir) = try makeRegisteredProvider(FakeSTTEngine())
        defer { try? FileManager.default.removeItem(at: dir) }
        var provider = registered
        provider.isNativeAvailable = { true }
        provider.makeNativeEngine = { FakeNativeEngine() }
        let vm = DictationViewModel(provider: provider,
                                    permissionProvider: FakePermission(), // mic authorized
                                    speechPermissionProvider: speech,
                                    capturerFactory: { capturer },
                                    onTranscript: { _ in })
        await vm.toggle()
        #expect(vm.failure == .speechPermissionDenied) // distinct from mic denial (I-3)
        #expect(vm.state == .idle)
        #expect(!capturer.startCalled)
        #expect(speech.requestCalled) // native engine requested it (was notDetermined)
    }

    @Test func nativeDictationProceedsWhenSpeechAuthorized() async throws {
        let capturer = FakeCapturer()
        let speech = FakeSpeechPermission() // authorized by default
        let (registered, dir) = try makeRegisteredProvider(FakeSTTEngine())
        defer { try? FileManager.default.removeItem(at: dir) }
        var provider = registered
        provider.isNativeAvailable = { true }
        provider.makeNativeEngine = { FakeNativeEngine() }
        let vm = DictationViewModel(provider: provider,
                                    permissionProvider: FakePermission(),
                                    speechPermissionProvider: speech,
                                    capturerFactory: { capturer },
                                    onTranscript: { _ in })
        await vm.toggle()
        #expect(vm.state == .recording)
        #expect(capturer.startCalled)
    }

    // 3
    @Test func notDeterminedRequestsPermission() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        let permission = FakePermission()
        permission.state = .notDetermined
        permission.requestResult = .authorized
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: permission,
                                        capturerFactory: { capturer },
                                        onTranscript: { _ in })
            await vm.toggle()
            #expect(permission.requestCalled)
            #expect(vm.failure == nil)
            #expect(vm.state == .recording)
            #expect(capturer.startCalled)
        }
    }

    // 4
    @Test func missingModelSurfacesPrompt() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        try await withDefaultSTTModelID(nil) { // registry populated, no default set
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { _ in })
            await vm.toggle()
            #expect(vm.failure == .sttModelMissing)
            #expect(vm.state == .idle)
            #expect(!capturer.startCalled)
        }
    }

    // 5 — chosen dismiss flow: a SUCCESSFUL retry clears the failure banner
    // (no explicit dismissFailure() step between failure → retry).
    @Test func transcriptionFailureKeepsRetryBuffer() async throws {
        let engine = FakeSTTEngine(result: .failure(WhisperError.transcriptionFailed(code: -1)))
        let capturer = FakeCapturer()
        var transcripts: [String] = []
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { transcripts.append($0) })
            await vm.toggle()
            await vm.toggle()

            guard case .transcriptionFailed(let message)? = vm.failure else {
                Issue.record("expected .transcriptionFailed, got \(String(describing: vm.failure))")
                return
            }
            #expect(!message.isEmpty)
            #expect(vm.state == .idle)

            engine.result = .success("recovered")
            await vm.retry()
            #expect(transcripts == ["recovered"])
            #expect(vm.failure == nil, "successful retry must dismiss the failure banner")
            #expect(vm.state == .idle)
            #expect(engine.callCount == 2)

            // retryBuffer consumed: a second retry() is a no-op.
            await vm.retry()
            #expect(engine.callCount == 2)
        }
    }

    // 6
    @Test func cancelDiscardsRecording() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        var transcripts: [String] = []
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { transcripts.append($0) })
            await vm.toggle()
            #expect(vm.state == .recording)
            vm.cancel()
            #expect(vm.state == .idle) // synchronous return to idle
            #expect(vm.levels == nil)
            #expect(transcripts.isEmpty) // discarded audio is never transcribed
            #expect(engine.callCount == 0)
            // Leak guard: the detached cleanup must stop the capturer.
            let stopped = await waitFor { capturer.stopCalled }
            #expect(stopped, "detached cleanup must call stop() so the engine cannot leak")
        }
    }

    // 7 — cap enforced on capturer-reported elapsed (test seam maxDuration);
    // also asserts the levels fan-out: every tick the session consumed reached
    // the VM's UI-facing stream.
    @Test func capStopsRecordingAtMaxDuration() async throws {
        let engine = FakeSTTEngine()
        let capturer = FakeCapturer()
        capturer.levelScript = [
            CapturedLevel(rms: 0.1, elapsed: 0.01),
            CapturedLevel(rms: 0.2, elapsed: 0.03),
            CapturedLevel(rms: 0.3, elapsed: 0.06),
        ]
        var transcripts: [String] = []
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { transcripts.append($0) })
            vm.maxDuration = 0.05
            await vm.toggle()
            #expect(vm.state == .recording)
            // Capture the UI stream reference synchronously: the property is
            // nil'd when recording ends, but the stream object survives and
            // drains its buffered ticks after finish.
            let uiStream = try #require(vm.levels)
            #expect(await waitFor({ capturer.stopCalled }),
                    "elapsed >= maxDuration must auto-stop the recording")
            var uiTicks: [CapturedLevel] = []
            for await tick in uiStream { uiTicks.append(tick) }
            #expect(uiTicks == capturer.levelScript, "UI level stream must receive every tick")
            #expect(vm.state == .idle)
            // The cap feeds the normal transcription chain.
            #expect(transcripts == ["hello world"])
            #expect(engine.receivedSamples == capturer.scriptedAudio.samples)
        }
    }

    // 8
    @Test func emptyTranscriptDoesNotTouchDraft() async throws {
        let engine = FakeSTTEngine(result: .success("   "))
        let capturer = FakeCapturer()
        var transcripts: [String] = []
        try await withDefaultSTTModelID("whisper-base") {
            let (provider, dir) = try makeRegisteredProvider(engine)
            defer { try? FileManager.default.removeItem(at: dir) }
            let vm = DictationViewModel(provider: provider,
                                        permissionProvider: FakePermission(),
                                        capturerFactory: { capturer },
                                        onTranscript: { transcripts.append($0) })
            await vm.toggle()
            await vm.toggle()
            #expect(transcripts.isEmpty) // whitespace-only: composer untouched
            #expect(vm.state == .idle)
            #expect(vm.failure == nil)
            #expect(engine.callCount == 1)
        }
    }
}
