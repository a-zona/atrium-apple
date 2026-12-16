import Foundation
import os
import WhisperBridge

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "STTEngineProvider")

/// Resolves the dictation engine (spec §4.1: one global default STT model;
/// base is the recommended default). Registry-membership-only like
/// EngineProvider: a registered STT model whose file was deleted fails loudly
/// at transcribe time (couldNotInitializeContext) rather than silently swapping.
struct STTEngineProvider: Sendable {
    let registry: ModelRegistry

    /// Test seam: production builds WhisperEngine; tests substitute fakes.
    /// (Mirrors Plan 2's DownloadTransacting seam pattern.)
    var engineFactory: @Sendable (String, URL) -> any SpeechToTextEngine = { name, url in
        WhisperEngine(displayName: name, modelURL: url)
    }

    /// Which dictation engine the user has chosen (#25). Defaults to native
    /// (on-device, loads no model); whisper stays selectable and is the
    /// automatic fallback when native isn't available.
    enum DictationEngine: String, Sendable {
        case native, whisper
    }

    private static let engineKey = "atrium.dictationEngine"

    var dictationEngine: DictationEngine {
        get { DictationEngine(rawValue: UserDefaults.standard.string(forKey: Self.engineKey) ?? "") ?? .native }
        // Writes only UserDefaults (no stored mutation), so it's settable on a
        // `let` provider — the VM holds sttProvider as a `let`.
        nonmutating set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.engineKey) }
    }

    /// Test seams for the native path (mirrors `engineFactory`).
    var isNativeAvailable: @Sendable () -> Bool = { NativeSpeechEngine.isAvailable }
    var makeNativeEngine: @Sendable () -> any SpeechToTextEngine = { NativeSpeechEngine() }

    private static let defaultKey = "atrium.defaultSTTModelID"

    var defaultSTTModelID: String? {
        get { UserDefaults.standard.string(forKey: Self.defaultKey) }
    }

    func setDefaultSTTModelID(_ id: String?) {
        UserDefaults.standard.set(id, forKey: Self.defaultKey)
    }

    /// NOTE: returns the engine handle; the model LOAD is lazy (first
    /// transcribe). nil == no usable STT model → UI shows spec §6.3's
    /// first-use download prompt.
    func resolve() -> (any SpeechToTextEngine)? {
        // Native first when chosen (the default) and available — it loads no
        // model (#25). Whisper is both the explicit alternative and the
        // automatic fallback when native isn't available.
        if dictationEngine == .native, isNativeAvailable() {
            return makeNativeEngine()
        }
        guard let id = defaultSTTModelID, registry.contains(id: id),
              let model = (try? registry.list())?.first(where: { $0.id == id }) else {
            logger.debug("No installed STT model for dictation; UI should prompt download")
            return nil
        }
        return engineFactory(
            model.displayName,
            (try? registry.modelURL(id: model.id))
                ?? ModelRegistry.defaultDirectory.appendingPathComponent(model.localPath)
        )
    }
}