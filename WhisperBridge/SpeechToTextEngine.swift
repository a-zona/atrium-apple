import Foundation

// Public Swift-only seam of the WhisperBridge framework. The bridge exists so
// the app module never loads whisper's Clang module (its ggml.h collides with
// llama's at compile time); therefore NOTHING in this public surface may
// reference a whisper C type. WhisperContext/whisper_full_params/OpaquePointer
// stay internal to the bridge.

/// Speech-to-text backend seam (spec §3.1 layer 4) — whisper.cpp today, any
/// future engine (streaming, Apple-native) slots in behind this protocol.
public protocol SpeechToTextEngine: Sendable {
    var displayName: String { get }
    /// Whether transcribing requires Apple speech-recognition authorization
    /// (the native engine does; whisper does not). DictationViewModel requests
    /// it before recording when true. Defaults to false — see the extension.
    var requiresSpeechAuthorization: Bool { get }
    /// Transcribe mono PCM samples at `sampleRate`. Returns the transcript
    /// (empty string for silence or unintelligible audio). THROWS on failure —
    /// never returns silently-empty on error (Plan 2 final-review M-1 lesson:
    /// the LLM path now does the same; dictation must not repeat the old sin).
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String
}

extension SpeechToTextEngine {
    public var requiresSpeechAuthorization: Bool { false }
}

public enum WhisperError: Error, Equatable {
    case couldNotInitializeContext(path: String)
    case transcriptionFailed(code: Int32)
    case emptyAudio
    case audioTooLong(seconds: Double)
}