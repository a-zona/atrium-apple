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