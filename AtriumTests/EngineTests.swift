import Synchronization
import Testing
@testable import Atrium

struct EngineTests {
    @Test func mockEngineEchoesLastUserMessage() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let request = ChatRequest(history: [
            ChatTurn(role: .user, content: "ping"),
            ChatTurn(role: .assistant, content: "pong")
        ])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
        }
        #expect(output.contains("ping"))
        #expect(engine.displayName == "Mock Model")
    }

    @Test func mockEngineIncludesSystemPromptAwareness() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let request = ChatRequest(systemPrompt: "You are a teacher.", history: [
            ChatTurn(role: .user, content: "hi")
        ])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
        }
        // Mock doesn't truly condition on the prompt, but must not crash and
        // must produce the standard reply shape:
        #expect(output.contains("You said: hi"))
    }

    @Test func streamStopsWhenConsumerCancels() async throws {
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 20_000_000) // 20ms per token
        let request = ChatRequest(history: [
            ChatTurn(role: .user, content: String(repeating: "word ", count: 60))
        ])
        // Swift 6 region isolation: a mutable local captured by the Task closure
        // is not Sendable, so the counter lives in a Mutex.
        let received = Mutex(0)
        let task = Task {
            do {
                for try await _ in engine.generate(request: request) {
                    received.withLock { $0 += 1 }
                }
            } catch {
                // CancellationError is expected once the consumer task is cancelled;
                // AsyncThrowingStream iteration throws on consumer cancellation.
            }
        }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        await task.value
        let countAtCancel = received.withLock { $0 }
        #expect(countAtCancel > 0)
        #expect(countAtCancel < 60) // stopped early — cancellation propagated
        try await Task.sleep(for: .milliseconds(100))
        #expect(received.withLock { $0 } == countAtCancel) // stream did not grow after cancel
    }
}
