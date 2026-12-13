import Foundation

/// The seam between the app and any on-device inference backend (spec §3.1).
/// Plan 2 adds a llama.cpp-backed engine; a future MLX engine slots in here too.
protocol LanguageModelEngine: Sendable {
    var displayName: String { get }
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error>
}

/// App-wide service locator. Plan 2: engine resolution is per-chat via
/// EngineProvider; the mock remains the no-model fallback. Plan 3: the STT
/// provider sits alongside it, sharing the same ModelRegistry instance.
struct AppServices {
    var engineProvider: EngineProvider
    var sttProvider: STTEngineProvider
    static let shared: AppServices = {
        let registry = ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory)
        return AppServices(
            engineProvider: EngineProvider(registry: registry),
            sttProvider: STTEngineProvider(registry: registry)
        )
    }()
}
