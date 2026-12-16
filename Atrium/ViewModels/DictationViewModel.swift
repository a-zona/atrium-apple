import Foundation
import Observation
import WhisperBridge

/// Push-to-talk dictation state machine (spec §6.2): tap mic → permission →
/// record (2-minute hard cap) → tap again → transcribe → text lands in the
/// composer for review, NEVER auto-sent. Cancel discards the recording.
/// Failure postures (spec §6.3): permission denied → inline explanation +
/// Settings; STT model missing → first-use download prompt; transcription
/// failure → audio kept in a retry buffer.
@Observable
@MainActor
final class DictationViewModel {
    enum State: Equatable { case idle, recording, transcribing }

    enum Failure: Equatable {
        case permissionDenied
        /// Native dictation's speech-recognition authorization was denied —
        /// distinct from the microphone so the alert names the right permission
        /// and Settings pane (review I-3).
        case speechPermissionDenied
        case sttModelMissing
        case transcriptionFailed(String)
    }

    private(set) var state: State = .idle
    private(set) var failure: Failure?
    /// Live level ticks for the composer's waveform feedback. The stream is
    /// finished when the recording ends (buffered ticks still drain), and the
    /// property is nil'd once no session owns it.
    private(set) var levels: AsyncStream<CapturedLevel>?

    /// Hands the transcript to the composer (caller appends to draft).
    let onTranscript: (String) -> Void

    private let provider: STTEngineProvider
    private let permissionProvider: any MicPermissionProviding
    private let speechPermissionProvider: any SpeechPermissionProviding
    private let capturerFactory: () -> any AudioCapturing
    /// internal: test seam (spec §6.2 cap; default = whisper's hard limit).
    var maxDuration: TimeInterval = WhisperEngine.maxAudioSeconds
    private var recording: (any AudioCapturing)?
    private var retryBuffer: CapturedAudio?
    private var sessionTask: Task<Void, Never>?
    /// The VM's OWN UI-facing level stream. The capturer's single-consumer
    /// `levels` stream is fanned out here by the session task, which is also
    /// what enforces the cap on capturer-reported elapsed time.
    private var uiLevelContinuation: AsyncStream<CapturedLevel>.Continuation?

    init(provider: STTEngineProvider,
         permissionProvider: any MicPermissionProviding = MicPermissionProvider(),
         speechPermissionProvider: any SpeechPermissionProviding = SpeechPermissionProvider(),
         capturerFactory: @escaping () -> any AudioCapturing = { AVAudioCapturer() },
         onTranscript: @escaping (String) -> Void) {
        self.provider = provider
        self.permissionProvider = permissionProvider
        self.speechPermissionProvider = speechPermissionProvider
        self.capturerFactory = capturerFactory
        self.onTranscript = onTranscript
    }

    // MARK: Push-to-talk

    func toggle() async {
        switch state {
        case .idle: await beginRecording()
        case .recording: await finishRecording()
        case .transcribing: break // taps ignored mid-transcription
        }
    }

    /// Slide-left / explicit cancel: discard the recording (spec §6.2). State
    /// returns to idle synchronously for the UI; the discarded capturer is
    /// handed to a detached cleanup task so its AVAudioEngine cannot leak
    /// (the recorded buffers drop by design).
    func cancel() {
        guard state == .recording, let capturer = recording else { return }
        recording = nil
        sessionTask?.cancel()
        sessionTask = nil
        uiLevelContinuation?.finish()
        uiLevelContinuation = nil
        levels = nil
        state = .idle
        Task.detached { _ = await capturer.stop() }
    }

    /// spec §6.3: after a transcription failure, retry with the kept audio.
    func retry() async {
        guard state == .idle, let buffer = retryBuffer else { return }
        await runTranscription(buffer)
    }

    /// Clears a surfaced failure (permission / model-missing banners). A
    /// successful transcription cycle clears `failure` on its own, so retry
    /// needs no explicit dismiss step.
    func dismissFailure() { failure = nil }

    /// Whether a kept-audio retry buffer exists (spec §6.3). The UI conditions
    /// its transcription-failure copy on this: capture-start failures surface
    /// as `.transcriptionFailed` with NO buffer, so "your recording is kept"
    /// would be false on that path.
    var canRetry: Bool { retryBuffer != nil }

    // MARK: Internals

    private func beginRecording() async {
        failure = nil
        let perm = permissionProvider.state == .notDetermined
            ? await permissionProvider.request()
            : permissionProvider.state
        guard perm == .authorized else { failure = .permissionDenied; return }
        guard let engine = provider.resolve() else { failure = .sttModelMissing; return }
        // Native dictation also needs speech-recognition authorization (#25);
        // whisper doesn't. Denied reuses .permissionDenied (Settings is the fix
        // either way); the copy can be made speech-specific later.
        if engine.requiresSpeechAuthorization {
            let speech = speechPermissionProvider.state == .notDetermined
                ? await speechPermissionProvider.request()
                : speechPermissionProvider.state
            guard speech == .authorized else { failure = .speechPermissionDenied; return }
        }

        let capturer = capturerFactory()
        do { try capturer.start() } catch {
            failure = .transcriptionFailed(error.localizedDescription)
            return
        }
        recording = capturer
        state = .recording
        levels = AsyncStream { uiLevelContinuation = $0 }
        // Single consumer fans levels out to the UI and enforces the cap on
        // capturer-reported elapsed time (deterministic under fakes — no
        // wall-clock timers).
        sessionTask = Task { [weak self] in
            guard let self else { return }
            for await level in capturer.levels {
                if Task.isCancelled { break }
                self.uiLevelContinuation?.yield(level)
                if level.elapsed >= self.maxDuration {
                    await self.finishRecording()
                    break
                }
            }
        }
    }

    private func finishRecording() async {
        // Guard on state so a tap landing during the async stop hop (or a
        // second finish path) cannot stop the capturer twice.
        guard state == .recording, let capturer = recording else { return }
        state = .transcribing
        sessionTask?.cancel()
        sessionTask = nil
        uiLevelContinuation?.finish()
        uiLevelContinuation = nil
        levels = nil
        let audio = await capturer.stop()
        recording = nil
        await runTranscription(audio)
    }

    private func runTranscription(_ audio: CapturedAudio) async {
        state = .transcribing
        defer { state = .idle }
        guard let engine = provider.resolve() else { failure = .sttModelMissing; return }
        do {
            let text = try await engine.transcribe(samples: audio.samples, sampleRate: audio.sampleRate)
            retryBuffer = nil
            failure = nil // a successful cycle dismisses any prior failure banner
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { onTranscript(trimmed) }
            // empty transcript: composer untouched, back to idle
        } catch {
            retryBuffer = audio // spec §6.3: audio kept in retry buffer
            failure = .transcriptionFailed(String(describing: error))
        }
    }
}
