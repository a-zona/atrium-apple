import Foundation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "EngineProvider")

/// Resolves which engine backs a chat (spec §4.3: per-chat model with global
/// default). Rule: chat.modelID → persisted defaultModelID → mock fallback.
/// Resolution checks REGISTRY MEMBERSHIP ONLY; a registered model whose file
/// was deleted fails loudly at generation time (LlamaEngineError.modelLoadFailed)
/// rather than silently swapping engines mid-conversation.
struct EngineProvider: Sendable {
    let registry: ModelRegistry

    private static let defaultKey = "atrium.defaultModelID"

    var defaultModelID: String? {
        get { UserDefaults.standard.string(forKey: Self.defaultKey) }
    }

    func setDefaultModelID(_ id: String?) {
        UserDefaults.standard.set(id, forKey: Self.defaultKey)
    }

    func installedModels() -> [InstalledModel] {
        (try? registry.list()) ?? []
    }

    func engine(for chat: Chat) -> any LanguageModelEngine {
        engine(forModelID: chat.modelID ?? defaultModelID)
    }

    /// The full resolution rule (chat modelID → persisted default → mock
    /// fallback), lifted out of `engine(for:)` so Tasks 5-7 can resolve an
    /// engine from a bare model id (e.g. the picker's selection) without a
    /// Chat. A nil `modelID` falls back to `defaultModelID`.
    func engine(forModelID modelID: String?) -> any LanguageModelEngine {
        let candidate = modelID ?? defaultModelID
        guard let candidate, registry.contains(id: candidate),
              let model = (try? registry.list())?.first(where: { $0.id == candidate }) else {
            if modelID != nil {
                logger.debug("Chat references unregistered model \(modelID ?? "?", privacy: .public); using mock")
            }
            return MockLanguageModelEngine()
        }
        return LlamaEngine(
            displayName: model.displayName,
            modelURL: (try? registry.modelURL(id: model.id))
                ?? ModelRegistry.defaultDirectory.appendingPathComponent(model.localPath),
            contextLength: model.contextLength,
            maxTokens: model.maxTokens ?? 1024,
            temperature: model.temperature ?? 0.7,
            topK: model.topK ?? 0,
            topP: model.topP ?? 1.0,
            seed: model.seed ?? 1234,
            modelID: model.id,
            fileSizeBytes: model.sizeBytes
        )
    }
}
