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
        let task = Task {
            do {
                for try await _ in engine.generate(request: request) {}
            } catch {
                // CancellationError is expected once the consumer task is cancelled;
                // AsyncThrowingStream iteration throws on consumer cancellation.
            }
        }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        await task.value
        // Let the producer observe its cancellation and stop yielding.
        try await Task.sleep(for: .milliseconds(50))
        let yieldedAtCancel = engine.yieldedCount.value
        #expect(yieldedAtCancel > 0)
        #expect(yieldedAtCancel < 60) // stopped early — cancellation reached the producer
        try await Task.sleep(for: .milliseconds(100))
        // Asserted against the producer's own yield counter, so this can only
        // hold if `onTermination` actually cancelled the producer task; a
        // consumer-side count would prove nothing about that wiring.
        #expect(engine.yieldedCount.value == yieldedAtCancel)
    }
}
