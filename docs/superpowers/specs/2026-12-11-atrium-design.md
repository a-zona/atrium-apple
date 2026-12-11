# Atrium — Design Spec

**Date:** 2026-12-11
**Status:** Approved through design walkthrough; pending final review
**Platform:** iOS / iPadOS (iOS 26+ floor), SwiftUI, single codebase

## 1. Vision

Atrium ("central hall" of a home) is a private AI assistant for chatting and brainstorming across topics. Core premises:

- **Open source models from HuggingFace** — user-visible catalog of vetted GGUF models, plus bring-your-own GGUF
- **Fully local and private** — inference, dictation, and search never touch the network; the only traffic is catalog metadata and model downloads
- **Typing and voice dictation** — dictation (push-to-talk) in v1; continuous listening and voice-out conversation deferred as additive features
- **Chat organization is first-class** — color-coded tags, time-sectioned lists, instant full-text search

Target hardware: recent, powerful devices first (iPhone 15 Pro/16 series and newer, recent iPads). The app grades each catalog model against detected device resources and guides the user toward what the device can run. Older-device support is a later concern; nothing in the architecture blocks it.

## 2. Validated Design Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| App shape | Native SwiftUI, iOS 26+ | Modern APIs (SwiftData, Liquid Glass), no legacy support burden |
| Layout | Chat-first with drawer (option B) | Immersive chat; organization lives in drawer |
| Drawer organization | Time sections + tag pills (option 1) | Zero-setup organization, native feel, multi-tag-ready schema |
| Dictation v1 | Push-to-talk (option 3/hybrid) | Simplest trustworthy v1; pipeline designed so continuous mode is a settings toggle later |
| Inference stack | Unified GGUF: llama.cpp + whisper.cpp (Approach A) | One model format/download path; proven on iOS; extends to vision/TTS; MLX can slot in later behind the engine protocol |
| Persistence | SwiftData, local-only | Matches privacy premise; CloudKit sync deferred |
| Distribution | Build for TestFlight; App Store post-v1 | Avoids review friction during development; license metadata kept accurate to keep App Store path open |

## 3. Architecture

### 3.1 Layers

1. **UI layer (SwiftUI)** — Chat screen, drawer (chats/tags/search), model library, settings, storage, privacy screens. Views + view models only; no inference knowledge.
2. **Chat domain** — Conversations, messages, tags, colors, search. SwiftData persistence, local only. Full-text search via `#index` on message content and chat titles.
3. **Model catalog & download manager** — Curated catalog manifest; HuggingFace API for search/metadata; background downloads (resume, pause, Wi-Fi-only); checksum verification; local model registry; device-capability grading.
4. **Inference layer** — Swift package wrapping llama.cpp (LLM, streaming) and whisper.cpp (STT). Behind protocols `LanguageModelEngine` and `SpeechToTextEngine` — the seam for a future MLX or other backend.
5. **Model storage** — Application Support directory; per-model registry manifest (ID, variant, path, size, download date); storage screen with sizes and delete.

### 3.2 Key data flows

- **Chat:** user types or dictates → (dictation: audio → whisper.cpp → text into composer, user reviews → sends) → prompt assembled from conversation history + chat's system prompt → streaming tokens render live → message persisted.
- **Download:** user browses catalog → HF API resolves repo files (manifest pins revisions) → background download with progress → checksum verify → register in model registry.

### 3.3 Error-handling posture

- Downloads resumable and retryable; partial downloads cleanable.
- Inference failures (crash, OOM) surface as retryable chat errors with a "try a smaller model" suggestion; user's typed text is never lost.
- Pre-download disk-space check; storage-full guidance.
- Mic permission denied → inline explanation with Settings button.
- STT model missing → first-use prompt to download (~150 MB).

## 4. Model Catalog & Device Guidance

### 4.1 Curated catalog

- Bundled JSON manifest (updatable via GitHub repo or HF dataset) of vetted GGUF repos: popular instruct models (Qwen3, Llama 3.x, Gemma, Mistral, Phi, …), recommended quant variants, expected RAM footprints, license info.
- Manifest pins specific repo revisions — catalog browsing works offline; downloads don't break on repo churn.
- **Bring your own GGUF:** user can paste any HF repo URL/file, with a warning when a model exceeds the device's comfortable range.
- Whisper STT models are a catalog category too (same download manager and storage accounting): **base (~150 MB, default)** and **small (~500 MB, optional accuracy upgrade)**. Multilingual, auto-detected language with manual override.

### 4.2 Device-capability grading

- At launch and on catalog refresh, sample `os_proc_available_memory()` and chip class.
- Grade each entry heuristically (params × quant bytes/token + KV-cache/context overhead):
  - 🟢 **Runs great** — fits with headroom
  - 🟡 **Usable** — fits but tight; suggest shorter context
  - 🔴 **Not recommended** — likely OOM or crawl
- Model picker sorts by fit; default choice is always safe.

### 4.3 Registry & switching

- Multiple models installed simultaneously; active model is **per-chat** with a global default (an "Ideas" chat can run bigger than a quick "Work" chat).
- Mid-chat switching allowed; history re-tokenizes for the new model's tokenizer.
- Per-chat settings: temperature, context length.

### 4.4 Licensing

Catalog records each model's license (Apache, MIT, Llama community, …). Informational in personal use; mandatory accuracy if an App Store release is ever pursued (Apple requires license compliance; some licenses carry usage restrictions).

## 5. Chat Organization, Search & Drawer

### 5.1 Data model (SwiftData)

- `Chat` — title (auto-generated from first exchange, editable), color tag, pinned flag, system prompt/persona, active model reference, timestamps.
- `Message` — role, content, timestamp, token count; `#index` on content.
- `Tag` — name + color (curated palette of ~10 hues + custom). One tag per chat in v1; schema leaves room for multi-tag later.

### 5.2 Drawer (behind ☰)

- Search field pinned at top → full-screen search.
- Tag filter pills: **All** + one per tag + **+ New**; tap filters instantly.
- Time-sectioned list: **Pinned / Today / Previous 7 days / Earlier this month / Older**. Rows: title, colored dot, relative time, message count, model in use.
- Long-press/swipe context menu: Set color, Move to tag, Pin, Rename, Change model, Delete.
- No drag-reordering in v1 (time sections make it redundant).
- iPad: drawer as collapsible sidebar column. iPhone: full-screen overlay.

### 5.3 Search

- Full-screen, over chat titles **and** message content (both indexed), grouped by chat with highlighted snippet.
- Respects active tag filter; as-you-type; per-chat result cap with pagination.

### 5.4 Chat screen

- Nav bar: title + color pill (tap → quick re-tag/rename); ☰ opens drawer; model indicator (tap → switch model for this chat).
- Composer: text field + mic (push-to-talk). Typed text survives dictation interruptions and backgrounding.
- Streaming responses token-by-token with stop button; failed generations keep the user's message and show retry.

### 5.5 Personas

Each chat carries a system prompt; built-in presets: General, Brainstorm, Teacher, Custom. Text editor only — no prompt-management UI.

## 6. Voice Dictation Pipeline

### 6.1 Engine & capture

- whisper.cpp behind `SpeechToTextEngine`. Capture via `AVAudioEngine` at 16 kHz mono; buffer in memory; transcribe.
- Audio never leaves the device — no network calls in this pipeline.

### 6.2 Push-to-talk flow (v1)

1. Tap mic → microphone permission check → recording starts; waveform feedback in composer.
2. Tap again → stop, transcribe (typically 1–3 s for short utterances on A17+), text lands **in the composer for review — not auto-sent**; user edits and sends.
3. Slide-left/cancel discards the recording.
- Long utterances chunked and transcribed sequentially; hard cap ~2 minutes.

### 6.3 Error handling

- Permission denied → inline explanation + Settings button.
- STT model missing → first-use download prompt (~150 MB); dictation opt-in by download keeps first launch instant.
- Transcription failure → audio kept in retry buffer; retry or type manually.

### 6.4 Path to continuous mode (deferred)

Input-layer change only, not a rewrite: VAD gate (energy-based v1, small VAD model later) for speech start/stop; rolling-window transcription streaming into composer; auto-send-after-pause as a settings toggle (conservative default ~2.5 s silence). Reuses every v1 component.

### 6.5 Future TTS (not in v1)

Voice-out (Piper/Parler-class models) slots in as a third engine behind its own protocol when the conversation loop is built. Nothing in v1 blocks it.

## 7. Privacy, Storage & Distribution

### 7.1 Privacy

- No telemetry/analytics; crash reporting at most opt-in, default off.
- Only network traffic: HF API metadata + model downloads. Chat, dictation, search are fully offline.
- A "Privacy" screen states this explicitly.
- All data in app sandbox; nothing shared between apps.

### 7.2 Storage & backup

- Storage screen: total usage, per-model sizes, one-tap delete; pre-download space check.
- Chat DB and settings eligible for backup; **model files excluded** (`URLIsExcludedFromBackup`) — re-downloadable weights don't bloat backups.
- Chat export as Markdown/JSON (per chat or bulk). Model/settings export deferred.

### 7.3 Distribution

- **TestFlight from day one** (paid developer account, $99/yr, when ready). Personal sideload (free ID) only for quick own-device testing (7-day expiry).
- **App Store post-v1 decision:** adds generative-AI review expectations, license compliance, age rating, export compliance. Architecture is unaffected; catalog license metadata kept accurate to keep the path open.

### 7.4 Named risks

- **Thermals/battery** on long generations → context-length caps; optional performance mode.
- **HF API changes / repo churn** → manifest pins revisions.
- **Model quality variance** → fit badges manage expectations; per-chat temperature/context settings.

## 8. Testing Strategy

- Unit tests: chat domain (tagging, time sections, search queries), download manager (mocked HF API), model-fit grading heuristics.
- Integration test: tiny GGUF model (e.g., Qwen3-0.6B) end-to-end on device/simulator.
- View-model tests for drawer filtering/search state; manual on-device testing for inference performance (not meaningfully testable in CI).

## 9. Out of Scope for v1 (explicitly deferred)

- Continuous dictation mode (designed-for, toggle later)
- Voice-out / TTS / conversation loop
- Vision models, RAG over documents, MCP/tool use
- CloudKit sync, multi-tag chats, drag-reorder
- MLX backend (protocol seam exists)
- macOS/visionOS expansion (single codebase makes it layout work later)
- App Store release