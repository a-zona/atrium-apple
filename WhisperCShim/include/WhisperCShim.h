// WhisperCShim — a ggml-free C API over whisper.cpp.
//
// WHY THIS EXISTS: llama.framework and whisper.framework vendor different
// ggml.h files (llama's ggml_op has 102 enumerators, whisper's has 100).
// Any Swift module whose compile loads BOTH Clang modules fails Clang's ODR
// check on ggml_op. The app imports llama directly, so WhisperBridge must not
// pull whisper's Clang module into the app's compile closure. This shim's
// header exposes ONLY opaque pointers and plain C types (void*, int,
// const char*, float*) and never includes whisper.h — so the app's closure
// sees shim.pcm (ggml-free) instead of whisper.pcm. whisper.h is compiled
// only inside WhisperCShim.c, whose closure contains no llama module.
//
// MEMORY: whisper_shim_transcribe allocates *out_text with malloc; the caller
// must release it with whisper_shim_string_free. Contexts are created and
// destroyed in pairs (whisper_shim_context_create / _destroy).
//
// THREAD SAFETY: a context must not be used concurrently (whisper.cpp C API
// restriction); the Swift WhisperContext actor serializes access.

#ifndef WHISPER_C_SHIM_H
#define WHISPER_C_SHIM_H

#ifdef __cplusplus
extern "C" {
#endif

/// Creates a whisper context from a GGML model file.
/// Returns NULL on failure. use_gpu / flash_attn: nonzero to enable — the
/// Swift layer decides per platform (simulator: CPU inference; device: Metal
/// with flash attention).
void *whisper_shim_context_create(const char *model_path, int use_gpu, int flash_attn);

/// Transcribes `n_samples` mono float samples (whisper expects 16 kHz input)
/// with greedy decoding and automatic language detection.
/// Returns whisper_full()'s return code (0 = success), or -1 on allocation
/// failure. On success *out_text receives a NUL-terminated malloc'd UTF-8
/// concatenation of all segment texts — release it with
/// whisper_shim_string_free. On failure *out_text is set to NULL.
///
/// DESIGN NOTE (segment concatenation lives here, in C, rather than crossing
/// the boundary as a segment array): the bridge consumes whole text, and a
/// single malloc'd char* is the simplest ABI that keeps every whisper/ggml
/// type out of this header.
int whisper_shim_transcribe(void *ctx,
                            const float *samples,
                            int n_samples,
                            int n_threads,
                            char **out_text);

/// Frees a string returned by whisper_shim_transcribe. NULL-safe.
void whisper_shim_string_free(char *text);

/// Destroys a context created by whisper_shim_context_create (whisper_free).
void whisper_shim_context_destroy(void *ctx);

#ifdef __cplusplus
}
#endif

#endif /* WHISPER_C_SHIM_H */