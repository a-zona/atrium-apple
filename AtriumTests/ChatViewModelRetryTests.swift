import Testing
import SwiftData
import Synchronization
@testable import Atrium

@MainActor
struct ChatViewModelRetryTests {
    @Test func retryLastRerunsGenerationWithoutNewUserMessage() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        // Plan 1's FailingEngine (ChatViewModelTests.swift) already has the
        // exact shape needed — fails every attempt — so it is reused here.
        let engine = FailingEngine()
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "try me"
        await vm.send()
        #expect(vm.lastError != nil)
        #expect(chat.messages.count == 1) // only the user message

        await vm.retryLast()
        #expect(chat.messages.count == 1) // still no new user message
        #expect(chat.messages[0].content == "try me")
        // Engine was asked again: FailingEngine throws each time, error persists
        #expect(vm.lastError != nil)
    }

    @Test func retryLastSucceedsWhenEngineRecovers() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let flaky = FlakyEngine(failuresBeforeSuccess: 1)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: flaky)

        vm.draft = "hello"
        await vm.send()
        #expect(vm.lastError != nil)
        await vm.retryLast()
        #expect(vm.lastError == nil)
        #expect(chat.messages.count == 2) // user + assistant
        // Assert order via vm.messages (sorted by createdAt): raw relationship
        // arrays carry no guaranteed ordering.
        #expect(vm.messages[1].role == .assistant)
    }

    @Test func resendAppendsUserMessageAndGenerates() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        var engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        engine.response = "reply"
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        // Seed one user + one assistant turn.
        vm.draft = "first prompt"
        await vm.send()
        #expect(vm.messages.count == 2)

        // Re-send the first prompt as a brand-new turn (non-destructive).
        await vm.resend("first prompt")

        // History grew by a fresh user + assistant turn; the originals are intact.
        #expect(vm.messages.count == 4)
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].content == "first prompt")
        #expect(vm.messages[2].role == .user)
        #expect(vm.messages[2].content == "first prompt")
        #expect(vm.messages[3].role == .assistant)
    }
}

/// Fails the first N attempts, then streams a fixed reply.
struct FlakyEngine: LanguageModelEngine {
    var displayName: String = "Flaky"
    let failuresBeforeSuccess: Int
    /// Attempt counter boxed in a class: `Mutex` is not Copyable, so the
    /// engine struct cannot hold one directly (precedent: `YieldCounter` in
    /// MockLanguageModelEngine.swift).
    private let attempts = AttemptCounter()

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        let attempt = attempts.increment()
        let shouldFail = attempt <= failuresBeforeSuccess
        return AsyncThrowingStream { continuation in
            if shouldFail {
                continuation.finish(throwing: FailingEngine.Boom())
            } else {
                continuation.yield("recovered ")
                continuation.finish()
            }
        }
    }
}

/// Mutex-guarded attempt counter; Sendable so `FlakyEngine` stays a Sendable
/// value type conforming to `LanguageModelEngine`.
private final class AttemptCounter: Sendable {
    private let mutex = Mutex(0)

    func increment() -> Int {
        mutex.withLock { $0 += 1; return $0 }
    }
}