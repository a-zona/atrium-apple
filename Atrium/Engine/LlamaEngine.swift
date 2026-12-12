import Foundation

/// Lock-serialized single-active-context cache (Swift 6 resolution for the
/// engine's static state: the brief's `static var` pair moved into a small
/// class so `LlamaEngine` stays a Sendable value type). `@unchecked Sendable`
/// is sound here because every access to the mutable state is serialized by
/// `lock`. Loading a different model releases the previous context — its
/// deinit frees the llama resources — bounding RAM by design.
final class ContextCache: @unchecked Sendable {
    private let lock = NSLock()
    private var context: LlamaContext?
    private var path: String?

    func context(for engine: LlamaEngine) throws -> LlamaContext {
        lock.lock()
        defer { lock.unlock() }
        if path == engine.modelURL.path, let context {
            return context
        }
        let context = try LlamaContext(
            modelURL: engine.modelURL,
            maxTokens: Int32(engine.maxTokens),
            nCtx: Int32(engine.contextLength)
        )
        self.context = context
        self.path = engine.modelURL.path
        return context
    }
}

/// Real-inference implementation of Plan 1's LanguageModelEngine protocol
/// (spec §3.1 layer 4 seam). Loads one model at a time; loading a different
/// model releases the previous context (bounded RAM by design).
struct LlamaEngine: LanguageModelEngine {
    let displayName: String
    let modelURL: URL
    let contextLength: Int
    let maxTokens: Int
    let temperature: Double

    private static let contextCache = ContextCache()

    init(displayName: String, modelURL: URL, contextLength: Int, maxTokens: Int, temperature: Double) {
        self.displayName = displayName
        self.modelURL = modelURL
        self.contextLength = contextLength
        self.maxTokens = maxTokens
        self.temperature = temperature
    }

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let context = try Self.contextCache.context(for: self)
                    await context.clear()
                    let template = try await context.chatTemplate()
                    let prompt = try ChatTemplate.apply(
                        template: template,
                        systemPrompt: request.systemPrompt,
                        history: request.history
                    )
                    await context.completionInit(text: prompt, temperature: Float(request.temperature))
                    while !Task.isCancelled {
                        let piece = await context.completionLoop()
                        if !piece.isEmpty { continuation.yield(piece) }
                        if await context.isDone { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
