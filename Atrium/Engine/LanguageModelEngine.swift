import Foundation

/// The seam between the app and any on-device inference backend (spec §3.1).
/// Plan 2 adds a llama.cpp-backed engine; a future MLX engine slots in here too.
protocol LanguageModelEngine: Sendable {
    var displayName: String { get }
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error>
}

/// App-wide service locator. Plan 2: engine resolution is per-chat via
/// EngineProvider; the mock remains the no-model fallback.
struct AppServices {
    var engineProvider: EngineProvider
    static let shared = AppServices(
        engineProvider: EngineProvider(registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory))
    )
}
