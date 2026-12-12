import Testing
import Foundation
@testable import Atrium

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
}
