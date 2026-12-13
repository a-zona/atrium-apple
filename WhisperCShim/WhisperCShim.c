// WhisperCShim implementation — the only translation unit in the whisper
// closure that sees whisper.h (and through it, ggml). See
// include/WhisperCShim.h for why this indirection exists.
//
// Parameter construction mirrors the pre-shim Swift WhisperContext exactly:
// greedy sampling, all print_* off, translate off, language = NULL for
// automatic detection, offset_ms = 0, no_context, multi-segment. (Language
// auto-detect: whisper.cpp treats a NULL — or ""/"auto" — language as "detect
// it", src/whisper.cpp:7004; the default-params struct hardcodes "en",
// src/whisper.cpp:6132, so the explicit NULL is REQUIRED, not cosmetic.)
#include "include/WhisperCShim.h"

#include <whisper/whisper.h>

#include <stdlib.h>
#include <string.h>

void *whisper_shim_context_create(const char *model_path, int use_gpu, int flash_attn) {
    // whisper.h declares these structs without a typedef (whisper.cpp's own
    // sources use the struct tag, e.g. src/whisper.cpp:3719) — C needs it too.
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu = use_gpu != 0;
    params.flash_attn = flash_attn != 0;
    return (void *)whisper_init_from_file_with_params(model_path, params);
}

int whisper_shim_transcribe(void *ctx, const float *samples, int n_samples,
                            int n_threads, char **out_text) {
    *out_text = NULL;

    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_realtime = false;
    params.print_progress = false;
    params.print_timestamps = false; // transcript-only (spec §6.2: text lands in composer)
    params.print_special = false;
    params.translate = false;
    // Automatic language detection — see file header.
    params.language = NULL;
    params.n_threads = n_threads;
    params.offset_ms = 0;
    params.no_context = true;
    params.single_segment = false;
    // abort_callback stays at its whisper_full_default_params value (NULL);
    // it is a ggml-typed field and must not surface in the shim header.

    struct whisper_context *context = (struct whisper_context *)ctx;
    int rc = whisper_full(context, params, samples, n_samples);
    if (rc != 0) {
        return rc;
    }

    int n_segments = whisper_full_n_segments(context);

    // Exact allocation: 1 + sum of segment lengths (space for the NUL).
    size_t total = 1;
    for (int i = 0; i < n_segments; i++) {
        const char *text = whisper_full_get_segment_text(context, i);
        if (text != NULL) {
            total += strlen(text);
        }
    }
    char *out = (char *)malloc(total);
    if (out == NULL) {
        return -1;
    }
    out[0] = '\0';
    for (int i = 0; i < n_segments; i++) {
        const char *text = whisper_full_get_segment_text(context, i);
        if (text != NULL) {
            strcat(out, text);
        }
    }
    *out_text = out;
    return 0;
}

void whisper_shim_string_free(char *text) {
    free(text);
}

void whisper_shim_context_destroy(void *ctx) {
    whisper_free((struct whisper_context *)ctx);
}