import Foundation
import Synchronization

/// Test observation instrument: counts the chunks yielded by any in-flight
/// `generate` call so tests can verify that consumer cancellation reaches the
/// producer through `onTermination`. Not part of the engine contract. Boxed in
/// a class because `Mutex` is not Copyable and the engine struct must stay Copyable.
final class YieldCounter: Sendable {
    private let mutex = Mutex(0)

    func increment() {
        mutex.withLock { $0 += 1 }
    }

    var value: Int {
        mutex.withLock { $0 }
    }
}

/// Deterministic fake engine for Plan 1: echoes the last user message and
/// streams a fixed reply one word at a time so the chat UI can be exercised
/// end to end without any ML dependency.
struct MockLanguageModelEngine: LanguageModelEngine {
    var displayName: String = "Mock Model"
    var response: String = "This is a mocked reply from Atrium's placeholder engine, streamed one word at a time."
    var tokenDelayNanoseconds: UInt64 = 20_000_000

    /// Counts yielded chunks; see `YieldCounter`.
    let yieldedCount = YieldCounter()

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let lastUser = request.history.last(where: { $0.role == .user })?.content ?? ""
                let reply = "You said: \(lastUser). — " + response
                for word in reply.split(separator: " ") {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: tokenDelayNanoseconds)
                    continuation.yield(String(word) + " ")
                    yieldedCount.increment()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
