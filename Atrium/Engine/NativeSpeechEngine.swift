import AVFoundation
import Foundation
import Speech
import WhisperBridge

/// Errors from Apple-native dictation (#25). Mirrors WhisperError's posture:
/// fail loudly, never silently-empty.
enum NativeSpeechError: Error, Equatable {
    case emptyAudio
    case recognizerUnavailable
    case audioBufferFailed
    case recognitionFailed(String)
}

/// Speech-recognition permission state — mirrors `MicPermissionState`. Native
/// dictation needs this authorization in addition to the microphone.
enum SpeechPermissionState: Sendable, Equatable {
    case notDetermined, authorized, denied, restricted
}

/// Speech-permission seam (mirrors `MicPermissionProviding`) so DictationViewModel
/// can gate + be tested without touching the real recognizer.
protocol SpeechPermissionProviding: Sendable {
    var state: SpeechPermissionState { get }
    @discardableResult func request() async -> SpeechPermissionState
}

struct SpeechPermissionProvider: SpeechPermissionProviding {
    var state: SpeechPermissionState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }

    func request() async -> SpeechPermissionState {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                switch status {
                case .authorized: continuation.resume(returning: .authorized)
                case .denied: continuation.resume(returning: .denied)
                case .restricted: continuation.resume(returning: .restricted)
                case .notDetermined: continuation.resume(returning: .notDetermined)
                @unknown default: continuation.resume(returning: .denied)
                }
            }
        }
    }
}

/// Apple-native on-device dictation (SFSpeechRecognizer) — loads no model, so it
/// saves whisper's ~148–488 MB resident context (#25). Slots behind the same
/// `SpeechToTextEngine` seam as whisper; the user can switch back to whisper.
///
/// Recognition itself is device-verified (the simulator has no usable speech
/// path); the selection / permission logic around it is unit-tested via seams.
struct NativeSpeechEngine: SpeechToTextEngine {
    let displayName = "Apple Dictation"
    var requiresSpeechAuthorization: Bool { true }

    /// Whether on-device recognition is supported — the local-first default.
    /// `supportsOnDeviceRecognition` is an instance property, so probe a
    /// default-locale recognizer; when it's false the provider falls back to
    /// whisper rather than dictating over the network.
    static var isAvailable: Bool {
        guard let recognizer = SFSpeechRecognizer() else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        guard !samples.isEmpty else { throw NativeSpeechError.emptyAudio }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw NativeSpeechError.recognizerUnavailable
        }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw NativeSpeechError.audioBufferFailed
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?.pointee.update(from: source.baseAddress!, count: source.count)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        request.append(buffer)
        request.endAudio()

        return try await withCheckedThrowingContinuation { continuation in
            let once = SingleResume()
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    once.resume {
                        continuation.resume(throwing:
                            NativeSpeechError.recognitionFailed(error.localizedDescription))
                    }
                } else if let result, result.isFinal {
                    once.resume {
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    }
                }
            }
        }
    }
}

/// Ensures the recognition continuation resumes exactly once — the task callback
/// can fire for partial results, the final result, and/or an error.
private final class SingleResume: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func resume(_ block: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { block() }
    }
}