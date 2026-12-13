import Foundation
import Testing
import WhisperBridge

/// STT-stack linkage smoke — REWRITTEN from Plan 3 Task 1's whisper-module smoke
/// (merge-gate fix, ruling P3-3). The original asserted `whisper_lang_max_id() > 0`
/// via a direct `import whisper`. After rulings P3-1/P3-2 moved all whisper C
/// interop behind WhisperCShim/WhisperBridge, no app- or test-module file may
/// import whisper directly: the AtriumTests module closure already carries
/// llama.pcm (via @testable Atrium), and loading whisper.pcm alongside it is a
/// compile-time ggml ODR collision (diverged ggml.h between llama.cpp b13171 and
/// whisper.cpp v1.9.6). Do NOT "restore" the whisper import — it breaks clean
/// builds deterministically while incremental caches can mask it.
///
/// Linkage proof chain after the rewrite: this test loads WhisperBridge → dyld
/// loads whisper.framework via its LC_LOAD_DYLIB (a green test run IS the test-
/// bundle linkage proof); the ATRIUM_TEST_WHISPER-gated integration test in
/// WhisperEngineTests executes real whisper_full against a real model — strictly
/// stronger evidence than the old version call; app-bundle embedding is
/// review-verified. This test keeps an always-on smoke of the Swift-facing stack.
@Suite struct WhisperLinkageTests {
    @Test func sttStackLinksAndEngineConstructs() {
        // Constructing the engine touches no C (lazy load; guards precede any
        // C contact) — the bogus path is safe and intentional.
        let engine = WhisperEngine(displayName: "linkage-smoke", modelURL: URL(fileURLWithPath: "/nonexistent"))
        #expect(engine.displayName == "linkage-smoke")
        #expect(WhisperEngine.maxAudioSeconds == 120)
    }
}