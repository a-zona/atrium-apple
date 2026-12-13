import Foundation
import WhisperCShim

// The WhisperBridge framework: whisper interop lives HERE — and reaches whisper
// only through WhisperCShim, a ggml-free C module. llama.framework and
// whisper.framework each vendor a different ggml.h (ggml_op: 102 vs 100
// enumerators), and a Swift module whose compile loads both Clang modules
// fails Clang's ODR check on ggml_op. The app imports llama directly, so this
// bridge must not pull whisper's Clang module into the app's compile closure:
// WhisperCShim.h exposes only opaque pointers and plain C types, so the app
// sees shim.pcm (ggml-free) instead of whisper.pcm. whisper.h is compiled only
// inside WhisperCShim.c, which never sees llama. The public surface below is
// Swift-only (protocol, error, engine) — no shim or whisper types leak.

/// whisper.cpp-backed SpeechToTextEngine. All C access is confined to the
/// WhisperContext actor — the C API forbids concurrent context access (the
/// official bridge's own comment). Model loads lazily on first transcribe.
public final class WhisperEngine: SpeechToTextEngine, @unchecked Sendable {
    public let displayName: String
    private let modelURL: URL

    /// spec §6.2 hard cap (~2 minutes).
    public static let maxAudioSeconds: Double = 120

    /// Lazy context cache keyed by model path (see WhisperContextCache).
    private static let contextCache = WhisperContextCache()

    public init(displayName: String, modelURL: URL) {
        self.displayName = displayName
        self.modelURL = modelURL
    }

    public func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        guard !samples.isEmpty else { throw WhisperError.emptyAudio }
        let seconds = Double(samples.count) / max(sampleRate, 1)
        guard seconds <= Self.maxAudioSeconds else {
            throw WhisperError.audioTooLong(seconds: seconds)
        }
        // Lazy load: the guards above run before any C call, so the engine is
        // constructible with a bogus path in tests.
        let path = modelURL.path
        if let cached = Self.contextCache.get(path) {
            return try await cached.fullTranscribe(samples: samples)
        }
        // Blocking load. `create` is a nonisolated static on the actor, so it
        // runs on the caller's executor — off the main thread, because this
        // nonisolated async method runs on the global concurrent executor.
        let ctx = try WhisperContext.create(path: path)
        Self.contextCache.put(path, ctx)
        return try await ctx.fullTranscribe(samples: samples)
    }
}

/// Lazy context cache keyed by model path. Serialized C access lives in the
/// WhisperContext actors; this holder only tracks them. Adapted from the
/// brief's `actor` + `static var` sketch to the Plan 2 ContextCache pattern:
/// Swift 6 rejects a mutable `static var` inside an actor as nonisolated global
/// shared state. Named `WhisperContextCache` (not `ContextCache`) so it stays
/// unambiguous next to the app's own LLM ContextCache under @testable imports.
/// NSLock guards the dictionary; loads are not serialized against each other
/// (a concurrent first transcribe of the same model may load twice — bounded,
/// and the backlog's eviction item covers the memory question).
private final class WhisperContextCache: @unchecked Sendable {
    private let lock = NSLock()
    private var contexts: [String: WhisperContext] = [:]

    func get(_ path: String) -> WhisperContext? {
        lock.lock(); defer { lock.unlock() }
        return contexts[path]
    }

    func put(_ path: String, _ ctx: WhisperContext) {
        lock.lock(); defer { lock.unlock() }
        contexts[path] = ctx
    }
}

/// whisper.cpp context, adapted from the official bridge
/// (.build/whisper.cpp-src/examples/whisper.swiftui/whisper.cpp.swift/LibWhisper.swift,
/// v1.9.6). Deliberate deviations from the demo: lazy model load, print_*
/// logging off, multilingual auto-detect instead of hardcoded "en", throwing
/// failures instead of print. Parameter construction lives in WhisperCShim.c
/// (see its file header for the auto-detect verification); this actor only
/// owns the handle lifetime and string conversion.
/// INTERNAL on purpose: the raw context handle must not appear in the
/// bridge's public interface (see file header).
actor WhisperContext {
    // The C handle is non-Sendable, so it cannot be read from the nonisolated
    // deinit unless marked `nonisolated(unsafe)`. Sound here: deinit runs only
    // when the actor has no other references, and the handle is set once at
    // init and never mutated. (Plan 2 Task 5 / LlamaContext pattern.)
    nonisolated(unsafe) private let context: UnsafeMutableRawPointer

    init(context: UnsafeMutableRawPointer) { self.context = context }

    deinit { whisper_shim_context_destroy(context) }

    /// Loads the model (blocking C call — runs on the caller's executor, off
    /// the main thread). Platform flags preserve the pre-shim behavior exactly:
    /// whisper_context_default_params is use_gpu=true, flash_attn=true
    /// (src/whisper.cpp:3721-3722); the old code set use_gpu=false on
    /// simulator and left flash_attn at its default on both paths.
    static func create(path: String) throws -> WhisperContext {
        #if targetEnvironment(simulator)
        let useGPU: Int32 = 0 // CPU inference on simulator (official bridge pattern)
        #else
        let useGPU: Int32 = 1 // Metal on device
        #endif
        let flashAttn: Int32 = 1 // whisper.cpp default, both paths
        guard let ctx = whisper_shim_context_create(path, useGPU, flashAttn) else {
            throw WhisperError.couldNotInitializeContext(path: path)
        }
        return WhisperContext(context: ctx)
    }

    func fullTranscribe(samples: [Float]) throws -> String {
        let threads = Int32(max(1, min(8, ProcessInfo.processInfo.processorCount - 2)))
        return try Self.transcribe(context: context, samples: samples, threads: threads)
    }

    /// The C call lives in a `nonisolated` helper: the shim's `char **`
    /// out-param is an `inout` local, and Swift 6 region isolation forbids
    /// sending one from an actor-isolated frame to a nonisolated C function
    /// (verified: #RegionIsolation::SendingRisksDataRace). `context` is
    /// nonisolated(unsafe) — set once at init, never mutated — and the actor
    /// still serializes callers, so no concurrent C access happens.
    nonisolated private static func transcribe(
        context: UnsafeMutableRawPointer,
        samples: [Float],
        threads: Int32
    ) throws -> String {
        var outText: UnsafeMutablePointer<CChar>?
        let rc = samples.withUnsafeBufferPointer { buf -> Int32 in
            whisper_shim_transcribe(context, buf.baseAddress, Int32(buf.count), threads, &outText)
        }
        guard rc == 0 else { throw WhisperError.transcriptionFailed(code: rc) }
        defer { whisper_shim_string_free(outText) }
        // NUL-truncated C-string conversion (String(cString:) is deprecated on
        // the iOS 27 SDK; Plan 2 Task 3 pattern). Unreachable empty case:
        // the shim only returns 0 after setting *out_text.
        guard let outText else { return "" }
        var len = 0
        while outText[len] != 0 { len += 1 }
        let bytes = UnsafeBufferPointer(start: outText, count: len).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}