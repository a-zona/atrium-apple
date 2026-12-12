import Testing
import whisper

/// Smoke: the vendored whisper framework links into BOTH the app and the test
/// bundle, and the C API is callable. Also serves as the ggml symbol-collision
/// check alongside the rest of the suite (llama.framework stays linked).
@Suite struct WhisperLinkageTests {
    @Test func whisperModuleLinksAndReportsLanguageCount() {
        #expect(whisper_lang_max_id() > 0)
    }
}
