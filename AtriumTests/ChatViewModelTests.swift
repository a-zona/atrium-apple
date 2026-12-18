import Testing
import SwiftData
@testable import Atrium

struct FailingEngine: LanguageModelEngine {
    var displayName: String = "Fail Engine"
    struct Boom: Error {}
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: Boom())
        }
    }
}

/// Yields a control token split across two streamed pieces. The word-by-word
/// MockLanguageModelEngine keeps each token intact within one piece, so it can
/// never catch a regression where split tokens stop being filtered; this engine
/// delivers the end-ofutterance marker as two fragments to exercise the
/// accumulated-text filtering path.
struct SplitTokenEngine: LanguageModelEngine {
    var displayName: String = "Split Token"
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                // Assembled from single-character fragments so the literal marker
                // is never a contiguous string in source.
                continuation.yield("Hello" + "<" + "|im_")
                continuation.yield("end" + "|>" + " world")
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Identity-marker engine: unique displayName lets tests verify the VM rebound
/// to *this* engine. Engines are value types (no `===`), so the displayName
/// plays the identity tag.
struct MarkerEngine: LanguageModelEngine {
    let displayName: String
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@MainActor
struct ChatViewModelTests {
    @Test func sendPersistsUserAndAssistantMessages() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "hello world"
        await vm.send()

        #expect(vm.isGenerating == false)
        #expect(chat.messages.count == 2)
        // Assert order via vm.messages (sorted by createdAt): SwiftData
        // relationship arrays carry no guaranteed ordering.
        #expect(vm.messages[0].role == .user)
        #expect(vm.messages[0].content == "hello world")
        #expect(vm.messages[1].role == .assistant)
        #expect(vm.messages[1].content.contains("hello world"))
        #expect(chat.title == "hello world") // auto-titled via repository
        #expect(vm.draft == "")
        #expect(vm.lastError == nil)
    }

    @Test func emptyDraftIsIgnored() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context,
                               engine: MockLanguageModelEngine(tokenDelayNanoseconds: 0))
        vm.draft = "   "
        await vm.send()
        #expect(chat.messages.isEmpty)
        #expect(vm.isGenerating == false)
    }

    @Test func stopPersistsPartialResponse() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let engine = MockLanguageModelEngine(tokenDelayNanoseconds: 50_000_000) // slow
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "go"
        async let sending: Void = vm.send()

        // Wait until at least one token has streamed in.
        for _ in 0..<200 {
            if !vm.streamingText.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!vm.streamingText.isEmpty)
        vm.stop()
        await sending

        #expect(vm.isGenerating == false)
        #expect(chat.messages.count == 2) // user + partial assistant
        // Sorted view, not raw chat.messages — see comment above.
        #expect(vm.messages[1].role == .assistant)
        #expect(!vm.messages[1].content.isEmpty)
    }

    @Test func engineFailureKeepsUserMessageAndSetsError() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: FailingEngine())

        vm.draft = "trigger failure"
        await vm.send()

        #expect(chat.messages.count == 1) // user message preserved (spec §3.3)
        #expect(chat.messages[0].role == .user)
        #expect(vm.lastError != nil)
        #expect(vm.isGenerating == false)
    }

    @Test func specialTokensAreFilteredFromOutput() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        var engine = MockLanguageModelEngine(tokenDelayNanoseconds: 0)
        // Embed control tokens the way a model would leak them into its reply.
        engine.response = "Hello<|im_end|> world</s>"
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "Test"
        await vm.send()

        let messages = vm.messages
        #expect(messages.count == 2)
        let assistant = messages[1]
        #expect(assistant.role == .assistant)
        // Control tokens are training artifacts and must not reach the UI.
        #expect(!assistant.content.contains("<|im_end|>"))
        #expect(!assistant.content.contains("</s>"))
        // Ordinary words survive filtering.
        #expect(assistant.content.contains("Hello"))
        #expect(assistant.content.contains("world"))
        // Full filtered reply (the mock echoes the prompt, then the response).
        #expect(assistant.content == "You said: Test. — Hello world")
    }

    @Test func splitSpecialTokenAcrossPiecesIsStripped() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: SplitTokenEngine())

        vm.draft = "Test"
        await vm.send()

        let messages = vm.messages
        #expect(messages.count == 2)
        let assistant = messages[1]
        #expect(assistant.role == .assistant)
        // The control token arrived split across two pieces; the accumulated-text
        // filter must reassemble and strip it. If filtering ever regressed to
        // per-piece, the marker would survive and this would not match.
        #expect(assistant.content == "Hello world")
    }

    // MARK: - In-place engine rebind (Task 5: model switches keep drafts)

    @Test func updateEngineKeepsDraft() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context,
                               engine: MockLanguageModelEngine(tokenDelayNanoseconds: 0))
        vm.draft = "hello"

        vm.updateEngine(MarkerEngine(displayName: "Other"))

        // Rebinding the engine must not disturb the composer draft — that is
        // the whole point of in-place rebind (vs. rebuilding the view).
        #expect(vm.draft == "hello")
    }

    @Test func updateEngineSwapsEngine() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let vm = ChatViewModel(chat: chat, modelContext: context,
                               engine: MockLanguageModelEngine(tokenDelayNanoseconds: 0))
        let other = MarkerEngine(displayName: "Swapped In")

        vm.updateEngine(other)

        // Engines are value types, so identity is checked via the marker's
        // unique displayName (private(set) is readable via @testable).
        #expect(vm.engine.displayName == "Swapped In")
    }
}
