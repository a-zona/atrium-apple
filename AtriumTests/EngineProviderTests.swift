import Testing
import Foundation
import SwiftData
@testable import Atrium

@MainActor
struct EngineProviderTests {
    // Returns the container (not just its mainContext) so callers keep it
    // alive for the duration of the test — a released container crashes
    // SwiftData on insert/save.
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Chat.self, Message.self, Tag.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func registryWith(id: String, dir: URL) throws -> ModelRegistry {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        try registry.register(InstalledModel(
            id: id, displayName: "Test \(id)", repoID: "a/b", revision: "r",
            filename: "m.gguf", sizeBytes: 100, localPath: "models/\(id)/m.gguf",
            installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096))
        return registry
    }

    @Test func nilModelIDFallsBackToMock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let provider = EngineProvider(registry: ModelRegistry(modelsDirectory: dir))
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        #expect(provider.engine(for: chat) is MockLanguageModelEngine)
    }

    @Test func installedModelResolvesToLlamaEngine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "m1", dir: dir)
        let provider = EngineProvider(registry: registry)
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "m1"
        let engine = provider.engine(for: chat)
        #expect(engine is LlamaEngine)
        #expect(engine.displayName == "Test m1")
    }

    /// Resolution checks REGISTRY MEMBERSHIP ONLY (Step 1 note): an id that is
    /// not registered falls back to mock; a registered id whose file was
    /// deleted yields a LlamaEngine that fails loudly at generate time.
    @Test func unregisteredIDFallsBackToMock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "ghost", dir: dir) // registered, but not referenced below
        let provider = EngineProvider(registry: registry)
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "not-in-registry"
        #expect(provider.engine(for: chat) is MockLanguageModelEngine)
    }

    @Test func defaultModelIDUsedWhenChatHasNone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "def", dir: dir)
        let provider = EngineProvider(registry: registry)
        provider.setDefaultModelID("def")
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        #expect(provider.engine(for: chat) is LlamaEngine)
        // Chat-level choice wins over default
        let other = ChatRepository.createChat(in: context)
        other.modelID = nil
        #expect(provider.engine(for: other) is LlamaEngine) // falls to default
    }

    @Test func modelParametersFlowIntoEngine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        var model = InstalledModel(id: "p1", displayName: "P", repoID: "a/b", revision: "r",
                                   filename: "m.gguf", sizeBytes: 100, localPath: "models/p1/m.gguf",
                                   installedAt: .now, source: "catalog", catalogID: "p1", contextLength: 4096)
        model.temperature = 0.3
        model.maxTokens = 512
        model.topK = 50
        model.topP = 0.9
        model.seed = 42
        try registry.register(model)

        let provider = EngineProvider(registry: registry)
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "p1"
        let engine = provider.engine(for: chat) as? LlamaEngine
        #expect(engine?.temperature == 0.3)
        #expect(engine?.maxTokens == 512)
        #expect(engine?.topK == 50)
        #expect(engine?.topP == 0.9)
        #expect(engine?.seed == 42)
    }

    // MARK: - engine(forModelID:) (Task 4: resolution lifted out of engine(for:))

    /// The registry fixture registers with sizeBytes: 100 — the engine must
    /// carry both the model id and the file size (the coordinator publishes
    /// fileSizeBytes as the .loaded resident footprint).
    @Test func engineForModelIDResolvesInstalledModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "rid", dir: dir)
        let provider = EngineProvider(registry: registry)
        let engine = provider.engine(forModelID: "rid") as? LlamaEngine
        #expect(engine != nil)
        #expect(engine?.modelID == "rid")
        #expect(engine?.fileSizeBytes == 100)
    }

    @Test func engineForModelIDFallsBackToMock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "known", dir: dir)
        let provider = EngineProvider(registry: registry)
        #expect(provider.engine(forModelID: "unknown-id") is MockLanguageModelEngine)
    }

    /// nil → the persisted default's engine; with no default at all → mock.
    /// Sets and clears the default explicitly so the test is order-independent
    /// against other tests that write "atrium.defaultModelID".
    @Test func engineForNilModelIDUsesDefault() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: dir)
        }
        let registry = try registryWith(id: "dflt", dir: dir)
        let provider = EngineProvider(registry: registry)
        provider.setDefaultModelID("dflt")
        defer { provider.setDefaultModelID(nil) }
        let engine = provider.engine(forModelID: nil) as? LlamaEngine
        #expect(engine?.modelID == "dflt")
        // No default persisted → mock fallback.
        provider.setDefaultModelID(nil)
        #expect(provider.engine(forModelID: nil) is MockLanguageModelEngine)
    }

    @Test func missingParametersUseEngineDefaults() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "d1", dir: dir) // registered without params
        let provider = EngineProvider(registry: registry)
        let container = try makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "d1"
        let engine = provider.engine(for: chat) as? LlamaEngine
        #expect(engine?.temperature == 0.7)
        #expect(engine?.maxTokens == 1024)
        #expect(engine?.topK == 0)
        #expect(engine?.topP == 1.0)
        #expect(engine?.seed == 1234)
    }
}
