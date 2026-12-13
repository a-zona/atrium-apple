# Atrium Plan 1 — Follow-ups & Verification Gate

Produced by the final whole-branch review (2026-12-11/12, branch `atrium-foundation`, 7e59312..46b8e8c).
Verdict: ready to merge, with the manual walkthrough below as a mandatory gate.

## 1. Mandatory human walkthrough (cannot be verified headlessly)

Run the app in Xcode (iPhone + iPad simulators or device) and check:

1. Streaming render + auto-scroll with a long mock reply
2. Stop mid-stream → partial reply persists, no error banner appears
3. Search → tap a result → the correct chat opens
4. Export Markdown/JSON → share sheet presents correctly — **especially iPad** (embedded `UIActivityViewController` popover anchoring inside a SwiftUI sheet)
5. iPad split view:
   - Switch chats mid-generation (transcript must reset to the new chat — `.id(chat.id)` fix)
   - **Delete a non-selected chat** → row disappears promptly (final-review Important #1: drawer re-render after delete is observation-driven, not guaranteed; if stale, switch `ChatListView` to `@Query` or add explicit invalidation in `DrawerViewModel`)
   - **Re-tag a chat while that tag's filter is active** → list updates (same reactivity risk)
6. iPhone: drawer collapse/expand, back navigation
7. Streaming auto-scroll with a long transcript (SwiftUI `scrollTo` can no-op on not-yet-laid-out lazy rows; if observed, switch to `.task(id:)` or async scroll)

## 2. Resolved in Plan 2

- **Search ignores the active tag filter** (spec §5.3) — ✓ resolved in Task 8: `RootView` lifts `selectedTagID` from `DrawerViewModel` and `SearchView` wires it into `SearchService.search(query:tag:)`.
- **No retry affordance on the error banner** (spec §5.4) — ✓ resolved in Task 8: retry affordance on the error banner (covered by `ChatViewModelRetryTests`). Note: spec §3.3's "try a smaller model" suggestion half was silently dropped when retry landed — recorded as a Plan 3 item in §3.
- **Save-error hardening** — partially resolved in Task 8: `ChatRepository` now logs *save* errors instead of silent `try?`, but *fetch* errors are still swallowed silently (`SearchService.search`, `RootView.resolvedSelectedTag`). Remaining fetch-error logging is a Plan 3 item (§4).
- **Per-chat model reference** (spec §4.3) — ✓ resolved in Task 6: per-chat model selection with `EngineProvider` and picker sheet. (The original note's "tokenizer-aware `ChatRequest`" was imprecise: `ChatRequest` carries no tokenizer — tokenization happens per-engine at generation time.)

## 3. Remaining for Plan 3 / later

- **Generation continues after chat switch** (iPhone): reply persists to the right chat, but no way to stop it. Design decision deferred: cancel-on-disappear vs complete-in-background — matters when real engines stream for minutes.
- **Markdown export escaping**: `#`, `**`, `-` in message content can corrupt export structure.
- **`#index`/predicate search** if Swift-side filtering ever gets slow (documented in `SearchService`; fine at personal scale).
- **Download pause/resume UI**: v1 has one automatic resume retry (`ResumeStore` + resumeData) but no user-facing pause/resume controls in the download UI.
- **Across-termination download resume**: resumeData is in-memory only; downloads that outlive app termination restart from zero. Needs background download sessions (`URLSessionConfiguration.background`).
- **Wi-Fi/cellular user setting**: v1 ships a hard Wi-Fi-only gate (`allowsCellularAccess = false` on the download session configuration and initial request, spec §3.1); a user-facing toggle is deferred.
- **Spec §3.3 "try a smaller model" suggestion** (M-4 code half): dropped when the retry affordance landed; on a fit failure the error banner should suggest a smaller model that fits the device.
- Optional polish: `textSelection(.enabled)` on message bubbles; non-empty guard on rename Save; `ChatRepository.createTag` (DrawerViewModel.createTag bypasses the repository contract); post-dismissal cleanup of temp export files; fix the export-failure comment (failure is silent, not "surfaced via error channel"); trailing-newline sweep in 9 early files.

## 4. Plan 3 backlog (priority order)

### Resolved in Plan 3 (2026-12-13, commits be02f91..b172749)

- **Voice dictation v1** (spec §6.1-6.3) — ✓ Tasks 3-5: whisper.cpp behind the `SpeechToTextEngine` seam (`WhisperCShim` C shim → `WhisperBridge` Swift engine, lazy load, multilingual auto-detect); `AVAudioCapturer` + `DictationViewModel` push-to-talk (record → transcribe → text lands in the composer for review, never auto-sent; slide-left/X cancel; ~2-minute cap; retry buffer on transcription failure); ComposerBar mic + permission/model-missing/failure alerts; ModelLibrary Speech-to-Text section.
- **STT catalog category** (spec §4.1 whisper models) — ✓ Task 2: `CatalogModelKind` with base (~148 MB, default) + small (~488 MB, optional) entries in the same download manager/registry/storage accounting, ungated pinned repo.
- **M-1 — silent empty success on prompt-processing failure** — ✓ Task 6: `LlamaContext.promptProcessFailed` flag read inside the generation gate (b172749) so a zero-token prompt failure throws instead of finishing normally.
- **BYO duplicate-download guard** — ✓ Task 6 (`addBYO` mirrors `startDownload` terminal-state semantics; same file twice is rejected).
- **BYO parse-rejection feedback** (M-3) — ✓ Task 6 (`byoError` surfaced as red text, cleared on accept/new input).
- **`onDelete` reversed() index-shift fix** (M-6) — ✓ Task 6 (resolve model before mutating the delete offsets).

### Remaining backlog (priority order)

1. **Memory-pressure context eviction** — the static `ContextCache` holds multi-GB models resident (LLM and, since Plan 3, STT contexts); wire the `didReceiveMemoryPressure` path to evict.
2. **Per-chat temperature/context settings UI** (spec §4.3) — after resolving the dead dual temperature/maxTokens sources (M-2) first.
3. **Picker stale-selection cosmetic** (M-5).
4. **Remaining fetch-error logging as touched** (M-7 half: `SearchService.search`, `RootView.resolvedSelectedTag`).
5. **STT gate auto-coverage** when a user-facing Wi-Fi/cellular toggle lands (v1 ships the hard Wi-Fi gate; simulator downloads follow the host network).
6. **Continuous dictation mode** (spec §6.4 — designed-for toggle).
7. **TTS / voice-out** (spec §6.5).
8. **abort_callback plumbing so an in-flight `whisper_full` is cancellable** — spec §6.4 continuous mode will need it; the batch `transcribe(samples:sampleRate:)` seam cannot express cancellation.
9. **Context eviction extended to cover STT contexts** — `WhisperContextCache` (WhisperBridge/WhisperEngine.swift) holds whisper contexts with no eviction path; item 1's memory-pressure wiring covers the LLM `ContextCache` only.
10. **Backgrounding-during-recording decision** (durable minor: §6 Task 4/final-review M-2) — AVAudioEngine interrupts on suspend and the cap runs on capturer-elapsed time, so the first post-resume tick can trip the cap and transcribe truncated audio; decide pause vs stop-and-transcribe in the device pass.
11. **Settings line for spec §4.1's "manual override" language setting** — currently scoped as future (auto-detect only); the language plumbing is centralized at `WhisperCShim.c:38`.
12. **Tags not saving on iPad** — user-reported bug (2026-12-13): tags are not being saved when editing on iPad. Likely SwiftUI state management or SwiftData context issue specific to iPad layout (split view, navigation). Investigate and fix.

Deferred review minors from Plan 3 execution are listed in §6.

## 5. Process notes (Plans 2-3)

- Keep the pre-flight plan scan + ledger ruling discipline (it caught 4 real plan defects before coding in Plan 1).
- Simulator destination on this machine: `name=iPhone 17 Pro,OS=27.0` (bare name is ambiguous across runtimes).
- `xcodegen generate` is a post-clone step (generated `Atrium.xcodeproj` is gitignored; `Atrium/Info.plist` is committed and regenerable from `project.yml`).
- Do not index raw SwiftData relationship arrays for order-sensitive assertions — they are unordered (Plan 1 Task 8 lesson).
- **False-green test filters (Plan 3 Task 7 lesson):** suite-level `-only-testing:AtriumTests/<Suite>` filters run 0 Swift Testing tests yet xcodebuild still prints `** TEST SUCCEEDED **`. Verify any specific/gated test by name in a FULL-TARGET run log — never trust a filtered run's verdict. Related: env vars on the xcodebuild command line do not reach the simulator test process; inject via `xcrun simctl spawn <UDID> launchctl setenv` and unset afterwards (Plan 2 Task 9 + Plan 3 Task 7).
- **Review verdicts must enumerate their minors into the ledger (or §6)** — a count without content leaves the durable record incomplete (Plan 3 Task 7 lesson).
- **Incremental-batch macro ghost (Plan 3 merge-gate, Dec 2026):** on this machine, Xcode 27.2's incremental batch compilation began silently dropping a SECONDARY file's `@Model`-generated `Identifiable` conformance (error: "requires that 'Tag' conform to 'Identifiable'" at the ForEach), while the same source compiled green in whole-module mode and in earlier incremental builds — a state-triggered compiler defect, not a source defect (bisect: overlays/const-gather/plugin-resolution all innocent; other macros expanded fine; minimal in-process repro green). Workaround used for verification: `SWIFT_COMPILATION_MODE=wholemodule` as a command-line override (never a project change). A seconds-scale repro invocation is preserved at `.superpowers/sdd/2026-12-13-atrium-plan3-voice/repro-batch-raw.txt` — if the ghost persists after a reboot on a clean machine, file it as a Swift compiler bug with that repro. A reboot clears the daemon state that likely triggered it.

## 6. Plan 3 deferred polish

Committed record of review minors deferred during Plan 3 execution — the SDD ledger that spawned them is gitignored scratch, so this section is the durable record. Skipped: minors fixed during the plan itself (Task 4's capture-start-failure copy and raw-payload mapping, fixed by the Task 5 UI work; Task 6's YieldFlag comment, fixed in b172749); and Task 4's "stop()-race claim over-tight" minor, which is a correction to a past report's claim rather than polish work (the NSLock keeps the code safe; worst case one trailing buffer dropped).

- **Task 1:** `scripts/fetch-whisper.sh` missing trailing newline (cosmetic).
- **Task 2:** `AtriumTests/CatalogTests.swift` `sttEntriesPresentWithVerifiedData` pins filename/size/sha256 but not the HF revision (`5359861c…`) — the sha256 assertions make silent drift nearly impossible.
- **Task 2:** `scripts/refresh-catalog.py` fetches `ggerganov/whisper.cpp` twice per run (both STT entries share the repo); memoize if same-repo entries grow.
- **Task 3:** `WhisperBridge/WhisperEngine.swift:134` — `Int32(buf.count)` traps on >2^31 samples with an absurd sampleRate; a one-line guard would make the guard family total (practically unreachable).
- **Task 3:** all 7 files added by the whisper commit lack trailing newlines (POSIX convention).
- **Task 3:** `project.yml:70` — `-lWhisperCShim` couples the link flag to the static-library product name; a comment should note the coupling (failure mode is loud).
- **Task 3:** `WhisperCShim/include/WhisperCShim.h:36` — "-1 on allocation failure" is imprecise (`whisper_full` can also return -1; both surface as `transcriptionFailed(code:-1)`, nothing is swallowed).
- **Task 4:** `DictationViewModel.beginRecording` — theoretical double-entry across the permission `request()` suspension (unreachable in production: the system alert blocks the UI; an in-flight guard would future-proof).
- **Task 4:** mid-session model loss drops a fresh recording while a stale `retryBuffer` stays retryable; routing fresh audio into the retry buffer would better serve §6.3.
- **Task 4:** `AVAudioCapturer` never pre-reserves `accumulated` — `reserveCapacity(targetSampleRate * 120)` in `start()` is a one-line fix; plausible audio-glitch source on device.
- **Task 5:** `ChatDetailView` renders the Retry button even on the no-buffer path (`canRetry` scopes the copy, not the visibility; `if dictation.canRetry` would be fully clean — cosmetic; the tap still just dismisses).
- **Task 5:** `beginRecording` does not clear `retryBuffer` — a capture-start failure after an earlier kept-buffer failure shows `canRetry` from the stale take (pre-existing, self-consistent, copy not false).
- **Task 5:** `canRetry` untested (one-line derivation, excluded explicitly).
- **Task 5:** the defaulted `sttProvider` init param is verified benign (construction touches no disk/UserDefaults); residual: a future test calling `setDefaultSTT` on a fixture VM would write the global key.
- **Task 6:** `HuggingFaceError` is not `LocalizedError` → generic Foundation text on the downloadURL-throw path (near-unreachable; no parse-valid input deterministically throws).
- **Task 5/final-review M-1:** orphaned transcription continues after view teardown during `.transcribing` (ChatDetailView.swift:83 cancels only `.recording`; harmless — draft not persisted, mic stopped; bounded 1-3s CPU waste; cancelling the transcription task on teardown would need an exposed Task handle).
- **Task 4/final-review M-2:** backgrounding during recording is unspecified — AVAudioEngine interrupts on suspend and elapsed is wall-clock from startDate, so the first post-resume tick trips the cap and may transcribe truncated audio; decide behavior (pause vs stop-and-transcribe) in the device pass (backlog item 10).
- **Merge-gate fix (bc8ba8d):** `AtriumTests/WhisperLinkageTests.swift` lacks a trailing newline (joins the Task-3 sweep).
- **Clean builds (any):** compiling `WhisperCShim.c` fresh surfaces ~14 vendor-header warnings (`-Wquoted-include-in-framework-header` from whisper.framework's headers). Prior "zero warnings" runs were incremental (shim precompiled). If pristine-clean-build output matters, suppress via `-Wno-quoted-include-in-framework-header` on the shim target or mark the framework headers as system includes.