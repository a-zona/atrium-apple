import Testing
import Foundation
@testable import Atrium

// Serialized: loadedModelPathIsNilWithoutALoadedModel asserts against the
// process-wide LlamaEngine.contextCache, which integrationGeneratesAndStops
// also mutates when ATRIUM_TEST_MODEL is set. Parallel runs could interleave
// and make the assertion flaky (review I-6).
@Suite(.serialized)
struct LlamaEngineTests {
    @Test func generateThrowsWhenModelFileMissing() async {
        let engine = LlamaEngine(displayName: "Missing",
                                 modelURL: URL(fileURLWithPath: "/nonexistent/model.gguf"),
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7)
        var caught: (any Error)?
        do {
            for try await _ in engine.generate(request: ChatRequest(history: [])) {}
        } catch {
            caught = error
        }
        #expect(caught is LlamaEngineError)
    }

    @Test func contextInitErrorHintsAtMemory() {
        // The out-of-memory failure that motivated this surfaces as contextInitFailed;
        // the message must point at memory / a smaller quantization, not the bare
        // "could not initialize" string.
        let description = LlamaEngineError.contextInitFailed.errorDescription
        #expect(description?.lowercased().contains("memory") == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func integrationGeneratesAndStops() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let engine = LlamaEngine(displayName: "Test", modelURL: URL(fileURLWithPath: path),
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7)
        let request = ChatRequest(history: [ChatTurn(role: .user, content: "Say hello in one word.")])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
            #expect(output.count < 5000, "runaway generation")
        }
        #expect(!output.isEmpty)
    }

    @Test func resetContextCacheIsSafeWithoutALoadedModel() {
        // Infrastructure smoke: dropping the cache is safe and repeatable even
        // with no model loaded. The full reload-with-new-params path needs a
        // real model and is verified in the device pass (Task 6).
        LlamaEngine.resetContextCache()
        LlamaEngine.resetContextCache()
    }

    @Test func loadedModelPathIsNilWithoutALoadedModel() {
        // #19: with no model loaded there is nothing for the eject control to
        // target. (The loaded case needs a real model — device pass, like
        // integrationGeneratesAndStops.)
        LlamaEngine.resetContextCache()
        #expect(LlamaEngine.loadedModelPath == nil)
    }

    @Test func llamaEngineSamplerDefaultsAreOff() {
        // Defaults must reproduce today's behavior exactly: top-k 0 and top-p
        // 1.0 are llama.cpp's "off" values, and 1234 is the seed the chain has
        // always used. (Review Focus 3.) The live chain is device-verified via
        // integrationGeneratesAndStops when ATRIUM_TEST_MODEL is set.
        let engine = LlamaEngine(displayName: "T", modelURL: URL(fileURLWithPath: "/dev/null"),
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7)
        #expect(engine.topK == 0)
        #expect(engine.topP == 1.0)
        #expect(engine.seed == 1234)
    }

    @Test func samplerParamsCarryAllKnobs() {
        let params = SamplerParams(temperature: 0.3, topK: 50, topP: 0.9, seed: 42)
        #expect(params.temperature == 0.3)
        #expect(params.topK == 50)
        #expect(params.topP == 0.9)
        #expect(params.seed == 42)
    }
}

// MARK: - GenerationGate (Task 5 carry-forward: concurrent generate() calls
// on one cached LlamaContext must complete sequentially, never interleaved)

struct GenerationGateTests {
    private actor EventLog {
        private(set) var events: [String] = []
        func record(_ event: String) { events.append(event) }
    }

    @Test func concurrentSectionsDoNotInterleave() async throws {
        let gate = GenerationGate()
        let log = EventLog()
        await withThrowingTaskGroup(of: Void.self) { group in
            for name in ["a", "b", "c"] {
                group.addTask {
                    try await gate.run {
                        await log.record("\(name)-start")
                        try await Task.sleep(for: .milliseconds(20))
                        await log.record("\(name)-end")
                    }
                }
            }
        }
        let events = await log.events
        #expect(events.count == 6)
        // Every "-start" must be immediately followed by its own "-end":
        // sections run one at a time, with no interleaving between them.
        for (index, event) in events.enumerated() where event.hasSuffix("-start") {
            let name = event.dropLast("-start".count)
            #expect(index + 1 < events.count)
            #expect(events[index + 1] == "\(name)-end")
        }
    }

    @Test func cancelledQueuedCallerBailsWithoutRunning() async throws {
        let gate = GenerationGate()
        let log = EventLog()
        let first = Task {
            try await gate.run {
                await log.record("first-start")
                try await Task.sleep(for: .milliseconds(100))
                await log.record("first-end")
            }
        }
        // Let the first section acquire the gate, then queue (and cancel) a second.
        try await Task.sleep(for: .milliseconds(20))
        let second = Task {
            try await gate.run {
                await log.record("second")
            }
        }
        second.cancel()
        _ = try await first.value
        // The cancelled waiter is resumed on its turn but must throw
        // CancellationError without ever running its body.
        await #expect(throws: CancellationError.self) {
            try await second.value
        }
        let events = await log.events
        #expect(events == ["first-start", "first-end"])
    }
}
