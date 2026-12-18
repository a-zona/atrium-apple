import Foundation
import llama

enum LlamaEngineError: Error, LocalizedError {
    case modelLoadFailed(String)
    case contextInitFailed
    case chatTemplateFailed
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let path): return "Could not load model at \(path)"
        case .contextInitFailed: return "Couldn't initialize this model — it may be too large for the memory available to Atrium. Try a smaller quantization (e.g. Q3 or lower)."
        case .chatTemplateFailed: return "Could not apply the model's chat template"
        case .generationFailed(let reason): return "Generation failed: \(reason)"
        }
    }
}

/// Box carrying the progress closure across the C `userData` boundary
/// (mirrors the YieldCounter boxing pattern in MockLanguageModelEngine).
/// Sendable by construction: the closure is immutable after init, and only
/// the synchronous `llama_model_load_from_file` call invokes it while
/// `LlamaContext.init` holds the sole references.
private final class ProgressCallbackBox: Sendable {
    let progress: @Sendable (Double) -> Bool
    init(_ progress: @escaping @Sendable (Double) -> Bool) {
        self.progress = progress
    }
}

/// Actor-wrapped llama.cpp context, adapted from llama.cpp's official
/// examples/llama.swiftui bridge (tag b13171), with these deliberate changes:
/// - per-generation sampler chain (temperature is a completionInit parameter)
/// - no benchmarking/printing code
/// - backend lifetime owned by LlamaBackend (never freed here)
/// - completionInit takes an already-templated prompt
actor LlamaContext {
    // The C handles are non-Sendable, so they cannot be read from the
    // nonisolated deinit unless marked `nonisolated(unsafe)`. Sound here:
    // deinit runs only when the actor has no other references, and every
    // mutation happens under actor isolation.
    nonisolated(unsafe) private let model: OpaquePointer
    nonisolated(unsafe) private let context: OpaquePointer
    nonisolated(unsafe) private let vocab: OpaquePointer
    nonisolated(unsafe) private let batch: OpaquePointer
    nonisolated(unsafe) private var sampling: UnsafeMutablePointer<llama_sampler>?
    private var tokensList: [llama_token] = []
    private var temporaryInvalidCChars: [CChar] = []

    private(set) var isDone = false
    /// True when prompt processing failed (llama_process != 0) — the engine
    /// converts this into a thrown error instead of a silent empty stream.
    private(set) var promptProcessFailed = false
    var nLen: Int32
    private var nCur: Int32 = 0
    /// Total context capacity (prompt + generation), stored for stats.
    private let nCtx: Int32

    /// - Parameter progress: optional load-progress callback, invoked from the
    ///   synchronous llama.cpp load thread with values in 0...1. Returning
    ///   `false` immediately aborts the load — `llama_model_load_from_file`
    ///   then returns null and this init throws `.modelLoadFailed`. The
    ///   closure runs on the C thread: it must NOT hop actors itself here
    ///   (callers own thread-hopping). `nil` (the default) leaves
    ///   `progress_callback` disabled — no behavior change for existing callers.
    init(modelURL: URL, maxTokens: Int32, nCtx: Int32,
         progress: (@Sendable (Double) -> Bool)? = nil) throws {
        self.nLen = maxTokens
        self.nCtx = nCtx
        LlamaBackend.ensureInitialized()

        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0   // CPU on simulator; Metal on device
        #else
        modelParams.n_gpu_layers = 999 // full Metal offload on device
        #endif

        // Progress plumbing: the closure crosses into C via an Unmanaged-passed
        // box. The trampoline is capture-free (converts to a C function
        // pointer) and calls the closure on the load thread, returning its Bool
        // verbatim — `false` aborts the load per llama.h's contract.
        var progressUserData: UnsafeMutableRawPointer?
        if let progress {
            let box = ProgressCallbackBox(progress)
            modelParams.progress_callback = { progressValue, userData in
                guard let userData else { return true }
                let box = Unmanaged<ProgressCallbackBox>.fromOpaque(userData).takeUnretainedValue()
                return box.progress(Double(progressValue))
            }
            // Retain for the duration of the synchronous load; the trampoline
            // only ever takes unretained references, so the single release in
            // the defer below (function scope — runs after the load, on both
            // the success and throw paths) balances passRetained exactly:
            // no leak, no over-release.
            progressUserData = Unmanaged.passRetained(box).toOpaque()
        }
        defer {
            if let progressUserData {
                Unmanaged<ProgressCallbackBox>.fromOpaque(progressUserData).release()
            }
        }

        guard let model = llama_model_load_from_file(modelURL.path, modelParams) else {
            throw LlamaEngineError.modelLoadFailed(modelURL.path)
        }
        self.model = model

        let nThreads = max(1, min(8, ProcessInfo.processInfo.processorCount - 2))
        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = UInt32(self.nCtx)
        ctxParams.n_threads = Int32(nThreads)
        ctxParams.n_threads_batch = Int32(nThreads)

        guard let context = llama_init_from_model(model, ctxParams) else {
            llama_model_free(model)
            throw LlamaEngineError.contextInitFailed
        }
        self.context = context
        guard let vocab = llama_model_get_vocab(model),
              let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            llama_model_free(model)
            throw LlamaEngineError.contextInitFailed
        }
        self.vocab = vocab
        self.batch = batch
    }

    deinit {
        if let sampling { llama_sampler_free(sampling) }
        llama_batch_ext_free(batch)
        llama_model_free(model)
        llama_free(context)
    }

    func chatTemplate() throws -> String {
        guard let cTemplate = llama_model_chat_template(model, nil) else {
            throw LlamaEngineError.chatTemplateFailed
        }
        return decode(cString: cTemplate)
    }

    func completionInit(text: String, params: SamplerParams) {
        LlamaBackend.ensureInitialized()
        if let sampling { llama_sampler_free(sampling) }
        let sparams = llama_sampler_chain_default_params()
        let chain = llama_sampler_chain_init(sparams)
        // Chain order follows the vendored llama.cpp "Sample usage" (llama.h):
        // top-k, top-p, temperature, then the final sampler. top-k <= 0 and
        // top-p >= 1.0 are llama.cpp's "off" values, so the defaults reduce to
        // today's temperature → dist behavior.
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(Int32(params.topK)))
        llama_sampler_chain_add(chain, llama_sampler_init_top_p(Float(params.topP), 1))
        llama_sampler_chain_add(chain, llama_sampler_init_temp(Float(params.temperature)))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(params.seed))
        sampling = chain

        isDone = false
        promptProcessFailed = false
        nCur = 0
        tokensList = tokenize(text: text, addBOS: true)
        temporaryInvalidCChars = []

        llama_batch_ext_clear(batch)
        for (i, token) in tokensList.enumerated() {
            _ = addBatch(token: token, pos: Int32(i), logits: i == tokensList.count - 1)
        }
        if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
            // Prompt processing failed — don't crash, and don't let the engine
            // surface a silent empty stream either: isDone stops the decode loop
            // and promptProcessFailed is what the engine checks to throw a
            // retryable error (LlamaEngine.generate).
            promptProcessFailed = true
            isDone = true
        }
        nCur = Int32(tokensList.count)
    }

    /// Returns the next decoded text piece; "" once generation is done.
    func completionLoop() -> String {
        guard let sampling, !isDone else { return "" }
        let token = llama_sampler_sample(sampling, context, -1)
        if llama_vocab_is_eog(vocab, token) || nCur >= nLen {
            isDone = true
            let tail = String(decoding: temporaryInvalidCChars.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            temporaryInvalidCChars.removeAll()
            return tail
        }
        let piece = tokenToPiece(token: token)
        temporaryInvalidCChars.append(contentsOf: piece)
        if let string = String(validating: temporaryInvalidCChars, as: UTF8.self) {
            temporaryInvalidCChars.removeAll()
            // Feed the next token
            llama_batch_ext_clear(batch)
            _ = addBatch(token: token, pos: nCur, logits: true)
            nCur += 1
            if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
                isDone = true
                return ""
            }
            return string
        }
        // Partial UTF-8: wait for more bytes. If the accumulation can no longer
        // resolve to a valid sequence (UTF-8 sequences are at most 4 bytes),
        // drop it rather than grow without bound.
        if temporaryInvalidCChars.count > 8 {
            temporaryInvalidCChars.removeAll()
        }
        llama_batch_ext_clear(batch)
        _ = addBatch(token: token, pos: nCur, logits: true)
        nCur += 1
        if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
            isDone = true
            return ""
        }
        return ""
    }

    func clear() {
        tokensList.removeAll()
        temporaryInvalidCChars.removeAll()
        isDone = false
        nCur = 0
        llama_memory_clear(llama_get_memory(context), true)
    }

    /// Live context occupancy for the stats strip. `nCur` is maintained by
    /// `completionLoop` (incremented per accepted generated token), so this
    /// reflects the current generation, not just the prompt.
    func usage() -> ContextUsage {
        ContextUsage(usedTokens: Int(nCur), maxTokens: Int(nCtx))
    }

    // MARK: - Private helpers (adapted in behavior from the example)

    private func addBatch(token: llama_token, pos: llama_pos, logits: Bool) -> Int32 {
        let idx = llama_batch_ext_add_token(batch, 0, token)
        if idx < 0 { return idx }
        var mutablePos = pos
        llama_batch_ext_set_pos(batch, idx, &mutablePos)
        llama_batch_ext_set_output_logits(batch, idx, logits)
        return idx
    }

    private func tokenize(text: String, addBOS: Bool) -> [llama_token] {
        let utf8Count = text.utf8.count
        let capacity = utf8Count + (addBOS ? 1 : 0) + 1
        let tokens = UnsafeMutablePointer<llama_token>.allocate(capacity: capacity)
        defer { tokens.deallocate() }
        // parse_special MUST be true: `text` is an already-templated chat prompt
        // whose <|im_start|>/<|im_end|> markers are special tokens. With
        // parse_special=false they tokenize as ordinary subword fragments, so the
        // model never sees the chat structure — it echoes the template instead of
        // answering, and the end-of-token never fires (generation runs to the cap).
        // The raw-completion example this was adapted from passes false because it
        // has no template; chat templating requires true.
        let count = llama_tokenize(vocab, text, Int32(utf8Count), tokens, Int32(capacity), addBOS, true)
        guard count > 0 else { return [] }
        return UnsafeBufferPointer(start: tokens, count: Int(count)).map { $0 }
    }

    /// - Note: The result does not contain a null terminator.
    private func tokenToPiece(token: llama_token) -> [CChar] {
        var buffer = [CChar](repeating: 0, count: 16)
        var length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        if length < 0 {
            buffer = [CChar](repeating: 0, count: Int(-length) + 1)
            length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        }
        guard length > 0 else { return [] }
        return Array(buffer.prefix(Int(length)))
    }

    /// Decodes a NUL-terminated C string without `String(cString:)`, per the
    /// project's byte-buffer-to-String standard.
    private func decode(cString pointer: UnsafePointer<CChar>) -> String {
        let length = strlen(pointer)
        let bytes = UnsafeBufferPointer(start: pointer, count: length).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
