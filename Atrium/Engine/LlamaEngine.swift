import Foundation

/// Mutual-exclusion gate that serializes whole async sections (Task 5
/// carry-forward). The LlamaContext actor serializes individual method calls
/// but NOT the completionInit→loop cycle: a second generation's completionInit
/// would free the sampler chain the first generation is sampling. LlamaEngine
/// wraps its entire cycle in `run`, so generations sharing the cached context
/// complete sequentially with non-interleaved output.
///
/// Cancellation: a caller cancelled while queued is resumed on its turn and
/// immediately throws CancellationError without running its body, so it never
/// touches the shared context. A caller cancelled while inside the body relies
/// on the body's own cancellation checks (the generate loop checks
/// Task.isCancelled per token).
actor GenerationGate {
    private var running = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Runs `body` exclusively — no other `run` is inside its body at the same
    /// time. Waiters are admitted FIFO; the gate is released if `body` throws.
    func run(_ body: @Sendable () async throws -> Void) async throws {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        try await body()
    }

    private func acquire() async {
        if !running {
            running = true
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    private func release() {
        if !waiters.isEmpty {
            // Hand the gate directly to the next waiter (FIFO): ownership
            // transfers, so `running` stays true.
            waiters.removeFirst().resume()
        } else {
            running = false
        }
    }
}

/// Tracks whether the current generation cycle yielded any text piece. A
/// class (not a captured `var`): Swift 6 rejects mutating a captured var
/// inside the gate's @Sendable closure. Sound without a lock via TASK
/// CONFINEMENT: the closure body and the post-loop read both execute on the
/// generating task (awaits preserve task identity), and each `generate` call
/// creates a fresh flag. Do NOT extend this reasoning to state that is not
/// task-confined the same way — e.g. LlamaContext.promptProcessFailed is
/// actor state that another cycle's completionInit resets, so its read must
/// happen INSIDE the gate's critical section (see generate below).
private final class YieldFlag: @unchecked Sendable {
    var yieldedAny = false
}

/// Lock-serialized single-active-context cache (Swift 6 resolution for the
/// engine's static state: the brief's `static var` pair moved into a small
/// class so `LlamaEngine` stays a Sendable value type). `@unchecked Sendable`
/// is sound here because every access to the mutable state is serialized by
/// `lock`. Loading a different model releases the previous context — its
/// deinit frees the llama resources — bounding RAM by design.
final class ContextCache: @unchecked Sendable {
    private let lock = NSLock()
    private var context: LlamaContext?
    private var path: String?

    /// Serializes whole generation cycles across every engine sharing this
    /// cache (the cache holds exactly one active context at a time). Acquired
    /// AFTER the context lookup, so model loads keep going through `lock`
    /// alone — no new concurrent-load path.
    let generationGate = GenerationGate()

    /// The cached context, but ONLY on a path match — never creates or loads
    /// a context. Stats queries must not force a model load (nil = no model
    /// loaded for this engine's path).
    func cachedContext(for engine: LlamaEngine) -> LlamaContext? {
        lock.lock(); defer { lock.unlock() }
        return path == engine.modelURL.path ? context : nil
    }

    /// Installs a freshly loaded context, replacing (and freeing) any resident
    /// one — ModelLoadCoordinator's fresh-load path calls this when the load
    /// finishes. The lock is held for the pointer swap only, never across an
    /// await: loads run off the MainActor and install exactly once, at the end.
    func install(_ context: LlamaContext, path: String) {
        lock.lock()
        defer { lock.unlock() }
        self.context = context
        self.path = path
    }

    /// Drops the cached context so the next generation rebuilds it — used when
    /// per-model parameters change (context length / max tokens are fixed at
    /// context creation). An in-flight generation holds its own strong
    /// reference, so it is unaffected; only the NEXT load sees the new params.
    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        context = nil
        path = nil
    }

    /// The file path of the model currently held in memory, or nil if none is
    /// loaded. Lets Manage Models show which model occupies memory and offer an
    /// eject control (#19).
    var loadedPath: String? {
        lock.lock(); defer { lock.unlock() }
        return context != nil ? path : nil
    }
}

/// Real-inference implementation of Plan 1's LanguageModelEngine protocol
/// (spec §3.1 layer 4 seam). Loads one model at a time; loading a different
/// model releases the previous context (bounded RAM by design).
struct LlamaEngine: LanguageModelEngine {
    let displayName: String
    let modelURL: URL
    let contextLength: Int
    let maxTokens: Int
    let temperature: Double
    let topK: Int
    let topP: Double
    let seed: UInt32
    /// Stable identifier of the model this engine loads (the registry's model
    /// id); nil for ad-hoc/test engines. Task 4 wires EngineProvider to pass
    /// the registry's real value.
    let modelID: String?
    /// On-disk size of the GGUF file, published as the `.loaded` resident
    /// footprint; 0 for ad-hoc/test engines. Task 4 wires the real value.
    let fileSizeBytes: Int64

    private static let contextCache = ContextCache()

    /// Forces the next generation to rebuild the model context, picking up
    /// changed per-model parameters. Safe to call with no model loaded.
    ///
    /// Also unloads the coordinator (scheduled on the MainActor) so the
    /// observable load state never claims a model is resident after its
    /// context was dropped — param-change/delete/eject call sites keep both
    /// in sync. The scheduled unload calls `invalidateContextCache()` (not
    /// this method), so there is no recursion: the cache is already empty
    /// and re-invalidating is a harmless no-op.
    static func resetContextCache() {
        contextCache.invalidate()
        Task { @MainActor in
            ModelLoadCoordinator.shared.unload()
        }
    }

    /// Drops the cached context directly — ModelLoadCoordinator.unload() uses
    /// this instead of resetContextCache(), which (Task 4) schedules a
    /// coordinator unload; going through it here would recurse
    /// (unload → resetContextCache → unload → …). Same cache effect;
    /// safe to call with no model loaded.
    static func invalidateContextCache() {
        contextCache.invalidate()
    }

    /// The file path of the model currently held in memory, or nil if none is
    /// loaded (#19 eject). Safe to read at any time.
    static var loadedModelPath: String? {
        contextCache.loadedPath
    }

    /// Installs a freshly loaded context into the process-wide cache,
    /// replacing any resident one. Door for ModelLoadCoordinator — the cache
    /// itself is private to the engine layer.
    static func installContext(_ context: LlamaContext, path: String) {
        contextCache.install(context, path: path)
    }

    /// The live context for this engine's model, if it is already resident.
    /// Never forces a load (nil otherwise). Door for
    /// ModelLoadCoordinator.ensureLoaded's alreadyLoaded branch.
    static func cachedContext(for engine: LlamaEngine) -> LlamaContext? {
        contextCache.cachedContext(for: engine)
    }

    init(displayName: String, modelURL: URL, contextLength: Int, maxTokens: Int, temperature: Double,
         topK: Int = 0, topP: Double = 1.0, seed: UInt32 = 1234,
         modelID: String? = nil, fileSizeBytes: Int64 = 0) {
        self.displayName = displayName
        self.modelURL = modelURL
        self.contextLength = contextLength
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.topK = topK
        self.topP = topP
        self.seed = seed
        self.modelID = modelID
        self.fileSizeBytes = fileSizeBytes
    }

    /// Stats never force a model load: nil unless this engine's model is the
    /// one currently cached.
    func contextUsage() async -> ContextUsage? {
        guard let context = Self.contextCache.cachedContext(for: self) else { return nil }
        return await context.usage()
    }

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // Load (or attach to an in-flight load of) this engine's
                    // model THROUGH the coordinator, BEFORE the gate is
                    // acquired — the spec's deadlock guard: never await the
                    // coordinator while holding the generationGate, or a load
                    // triggered by a queued generation could never start.
                    // Throws LlamaEngineError.modelLoadFailed on a missing
                    // file, surfaced to the stream's consumer as before.
                    let context = try await ModelLoadCoordinator.shared.ensureLoaded(for: self)
                    // The whole clear→template→init→loop cycle runs inside the
                    // gate so concurrent generations on the shared cached
                    // context complete sequentially (Task 5 carry-forward).
                    // If a different model is swapped into the cache while this
                    // stream generates, it keeps running on the context instance
                    // it holds a strong reference to (the cache drops its own
                    // reference; deinit is deferred) — temporary double memory,
                    // accepted behavior.
                    let yielded = YieldFlag()
                    try await Self.contextCache.generationGate.run {
                        await context.clear()
                        let template = try await context.chatTemplate()
                        let prompt = try ChatTemplate.apply(
                            template: template,
                            systemPrompt: request.systemPrompt,
                            history: request.history
                        )
                        // The engine's own per-model sampler params are the
                        // source of truth; ChatRequest.temperature is no longer
                        // consulted.
                        let samplerParams = SamplerParams(temperature: self.temperature, topK: self.topK,
                                                          topP: self.topP, seed: self.seed)
                        await context.completionInit(text: prompt, params: samplerParams)
                        while !Task.isCancelled {
                            let piece = await context.completionLoop()
                            if !piece.isEmpty {
                                continuation.yield(piece)
                                yielded.yieldedAny = true
                            }
                            if await context.isDone { break }
                        }
                        // Normal-completion path only: a throw inside the gate
                        // body (or before it) already propagates via catch →
                        // finish(throwing:). If prompt processing failed and
                        // nothing was yielded, the stream would otherwise finish
                        // "successfully" with zero tokens — the user's message
                        // would get a silent empty reply. Throw instead so
                        // ChatViewModel surfaces the error banner + Retry.
                        // The flag read MUST stay inside the gate's critical
                        // section: a later cycle's completionInit resets
                        // promptProcessFailed, and reading it after `run`
                        // returns (post-release) could observe that reset and
                        // finish the stream empty — the exact silent-empty
                        // failure this check exists to prevent.
                        if await context.promptProcessFailed, !yielded.yieldedAny {
                            throw LlamaEngineError.generationFailed(
                                "prompt processing failed — the model could not consume the conversation"
                            )
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
