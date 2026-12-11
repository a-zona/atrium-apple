import Foundation

/// The seam between the app and any on-device inference backend (spec §3.1).
/// Plan 2 adds a llama.cpp-backed engine; a future MLX engine slots in here too.
protocol LanguageModelEngine: Sendable {
    var displayName: String { get }
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error>
}

/// App-wide service locator. Plan 2 replaces the mock engine here.
struct AppServices {
    var engine: any LanguageModelEngine
    static let shared = AppServices(engine: MockLanguageModelEngine())
}
