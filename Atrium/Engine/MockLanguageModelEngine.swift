import Foundation

/// Deterministic fake engine for Plan 1: echoes the last user message and
/// streams a fixed reply one word at a time so the chat UI can be exercised
/// end to end without any ML dependency.
struct MockLanguageModelEngine: LanguageModelEngine {
    var displayName: String = "Mock Model"
    var response: String = "This is a mocked reply from Atrium's placeholder engine, streamed one word at a time."
    var tokenDelayNanoseconds: UInt64 = 20_000_000

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let lastUser = request.history.last(where: { $0.role == .user })?.content ?? ""
                let reply = "You said: \(lastUser). — " + response
                for word in reply.split(separator: " ") {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: tokenDelayNanoseconds)
                    continuation.yield(String(word) + " ")
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
