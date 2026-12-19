import Testing
import Foundation
import WhisperBridge
@testable import Atrium

// MARK: - (a) Engine argument guards — NO model file, NO network. The guards
// run before any C call and the engine is constructed lazily, so a bogus model
// path is never handed to whisper.

@MainActor
struct WhisperEngineGuardTests {
    @Test func emptyAudioThrows() async throws {
        let engine = WhisperEngine(displayName: "test", modelURL: URL(fileURLWithPath: "/nonexistent"))
        await #expect(throws: WhisperError.emptyAudio) {
            _ = try await engine.transcribe(samples: [], sampleRate: 16_000)
        }
    }

    @Test func overCapAudioThrows() async throws {
        let engine = WhisperEngine(displayName: "test", modelURL: URL(fileURLWithPath: "/nonexistent"))
        let samples = [Float](repeating: 0, count: Int(121 * 16_000)) // 121 s > 120 s cap
        await #expect(throws: WhisperError.audioTooLong(seconds: 121.0)) {
            _ = try await engine.transcribe(samples: samples, sampleRate: 16_000)
        }
    }
}

// MARK: - (b) Provider resolution — temp-dir ModelRegistry, registry-membership
// only. UserDefaults default is set/restored around each test (Plan 2 Task 6:
// avoid UserDefaults pollution).

/// Minimal STT engine exercising STTEngineProvider's engineFactory seam.
private struct FakeSTTEngine: SpeechToTextEngine {
    let displayName: String
    let modelURL: URL
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String { "" }
}

@MainActor
struct STTEngineProviderTests {
    private static let defaultKey = "atrium.defaultSTTModelID"

    private func makeRegistry(id: String, dir: URL) throws -> ModelRegistry {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        try registry.register(InstalledModel(
            id: id, displayName: "Test \(id)", repoID: "a/b", revision: "r",
            filename: "ggml-base.bin", sizeBytes: 100, localPath: "models/\(id)/ggml-base.bin",
            installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096))
        return registry
    }

    /// Sets the global default STT model id for the duration of `body`, then
    /// restores the original value so tests don't pollute UserDefaults.
    private func withDefaultSTTModelID(_ value: String?, _ body: () -> Void) {
        let original = UserDefaults.standard.string(forKey: Self.defaultKey)
        defer { UserDefaults.standard.set(original, forKey: Self.defaultKey) }
        UserDefaults.standard.set(value, forKey: Self.defaultKey)
        body()
    }

    @Test func resolveMissingWhenNoDefault() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try makeRegistry(id: "whisper-base", dir: dir)
        var provider = STTEngineProvider(registry: registry)
        provider.isNativeAvailable = { false } // exercise the whisper path deterministically (I-1)
        withDefaultSTTModelID(nil) {
            #expect(provider.resolve() == nil)
        }
    }

    @Test func resolveReturnsEngineWhenRegistered() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try makeRegistry(id: "whisper-base", dir: dir)
        var provider = STTEngineProvider(registry: registry)
        provider.engineFactory = { name, url in FakeSTTEngine(displayName: name, modelURL: url) }
        provider.isNativeAvailable = { false } // exercise the whisper path deterministically (I-1)
        withDefaultSTTModelID("whisper-base") {
            let engine = provider.resolve()
            #expect(engine != nil)
            // Phase-11: the fixture's catalogID resolves in the bundled
            // catalog, so list() normalization serves the STT entry's
            // friendly catalog name instead of the stored fixture string.
            #expect(engine?.displayName == "Whisper Base (multilingual)")
            let fake = engine as? FakeSTTEngine
            #expect(fake?.modelURL.path.hasPrefix(registry.modelsDirectory.path) == true)
        }
    }

    @Test func resolveNilWhenDefaultUnregistered() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try makeRegistry(id: "whisper-base", dir: dir) // registered, not referenced below
        var provider = STTEngineProvider(registry: registry)
        provider.isNativeAvailable = { false } // exercise the whisper path deterministically (I-1)
        withDefaultSTTModelID("ghost") {
            #expect(provider.resolve() == nil) // membership-only rule
        }
    }
}

// MARK: - (c) Gated real-model integration (env: ATRIUM_TEST_WHISPER). Skipped
// without the env var; Task 7 runs it with a real ggml model via simulator
// `launchctl setenv` injection.

struct WhisperEngineIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_WHISPER"] != nil))
    func integrationLoadsModelAndRunsSilenceWithoutThrowing() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_WHISPER"])
        let engine = WhisperEngine(displayName: "test", modelURL: URL(fileURLWithPath: path))
        let silence = [Float](repeating: 0, count: 16_000) // 1 s @ 16 kHz
        let text = try await engine.transcribe(samples: silence, sampleRate: 16_000)
        // Silence has no deterministic transcript ("" or sparse tokens); the
        // contract under test is: load + whisper_full complete without throwing.
        #expect(text.count < 10_000)
    }
}