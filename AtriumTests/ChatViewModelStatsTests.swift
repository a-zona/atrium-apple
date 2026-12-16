import Testing
import SwiftData
@testable import Atrium

/// Stub engine that yields a fixed piece list at a fixed delay and reports a
/// fixed context usage — exercises the stats publishing paths without any ML
/// dependency.
private struct StubStatsEngine: LanguageModelEngine {
    var displayName: String = "Stub"
    var pieces: [String] = ["alpha", "beta", "gamma", "delta", "epsilon"]
    var usage: ContextUsage? = ContextUsage(usedTokens: 123, maxTokens: 4096)
    var delayNanoseconds: UInt64 = 5_000_000
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for piece in pieces {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                    continuation.yield(piece)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func contextUsage() async -> ContextUsage? { usage }
}

@MainActor
struct ChatViewModelStatsTests {
    @Test func speedAndContextPublishedAfterGeneration() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: StubStatsEngine())

        vm.draft = "hi"
        await vm.send()

        // Loose bound only — the value is timing-dependent; no upper bound.
        #expect(vm.generationSpeed != nil)
        #expect(vm.generationSpeed! > 0)
        #expect(vm.contextUsage == ContextUsage(usedTokens: 123, maxTokens: 4096))
    }

    @Test func zeroPieceGenerationLeavesSpeedNil() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: StubStatsEngine(pieces: []))

        vm.draft = "hi"
        await vm.send()

        #expect(vm.generationSpeed == nil)
        // The final context publish runs regardless of piece count.
        #expect(vm.contextUsage == ContextUsage(usedTokens: 123, maxTokens: 4096))
    }

    @Test func defaultContextUsageIsNil() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        // MockLanguageModelEngine does not implement contextUsage() — the
        // protocol's default-nil extension must cover it untouched.
        let vm = ChatViewModel(chat: chat, modelContext: context,
                               engine: MockLanguageModelEngine())

        vm.draft = "hi"
        await vm.send()

        #expect(vm.contextUsage == nil)
        #expect(vm.generationSpeed != nil)
    }

    @Test func assistantReplyPersistsGenerationStats() async throws {
        // #23: each assistant reply records how long generation took and how
        // many pieces (the token approximation) it produced.
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: StubStatsEngine()) // 5 pieces

        vm.draft = "hi"
        await vm.send()

        let assistant = try #require(vm.messages.last(where: { $0.role == .assistant }))
        #expect(assistant.tokenCount == 5)
        // #require (not a force-unwrap): a nil here fails the test gracefully
        // instead of crashing the process and taking every suite down with it.
        let seconds = try #require(assistant.generationSeconds)
        #expect(seconds > 0)
    }

    @Test func statsCaptionFormatsOrReturnsNil() {
        #expect(MessageBubble.statsCaption(generationSeconds: 4.0, tokenCount: 40) == "4.0s · 10.0 tok/s · 40 tokens")
        #expect(MessageBubble.statsCaption(generationSeconds: nil, tokenCount: 40) == nil)
        #expect(MessageBubble.statsCaption(generationSeconds: 4.0, tokenCount: nil) == nil)
        #expect(MessageBubble.statsCaption(generationSeconds: 0, tokenCount: 40) == nil)
        #expect(MessageBubble.statsCaption(generationSeconds: 4.0, tokenCount: 0) == nil)
    }
}
