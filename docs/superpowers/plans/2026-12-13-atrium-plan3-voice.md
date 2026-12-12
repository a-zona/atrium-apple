# Atrium Plan 3 — Voice Dictation: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add push-to-talk voice dictation — whisper.cpp behind a `SpeechToTextEngine` protocol, AVAudioEngine capture at 16 kHz mono, STT models as a catalog category reusing the Plan 2 download/registry stack, transcript landing in the composer for review — plus the four quick-hardening items from the Plan 2 final-review backlog.

**Architecture:** whisper.cpp v1.9.6 is vendored as an XCFramework (built locally for all Apple slices by the upstream script, cached by tag stamp). A Swift bridge adapted from the official `examples/whisper.swiftui` `LibWhisper.swift` implements `SpeechToTextEngine` behind an actor (the C API forbids concurrent context access). Audio capture sits behind an `AudioCapturing` protocol seam with an AVAudioEngine implementation (native-rate tap → AVAudioConverter → 16 kHz mono Float32) and a fake for tests. A `DictationViewModel` owns the push-to-talk state machine (idle → recording → transcribing), a 2-minute hard cap enforced on capturer-reported elapsed time, permission handling, retry buffer, and transcript handoff. `STTEngineProvider` mirrors Plan 2's `EngineProvider` (registry-membership resolution, global default in UserDefaults, loud failure → first-use download prompt). The model library grows a "Speech-to-Text" section; `ComposerBar`'s existing disabled mic placeholder becomes the real push-to-talk control.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, whisper.cpp v1.9.6 (XCFramework, Metal on device / CPU on simulator), AVAudioEngine + AVAudioConverter + AVAudioApplication (mic permission), URLSession download stack from Plan 2 (reused unchanged), Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-11-atrium-design.md` — this plan implements spec §6 (Voice Dictation Pipeline: §6.1 engine & capture, §6.2 push-to-talk flow, §6.3 error handling), §4.1's whisper catalog category ("Whisper STT models are a catalog category too — same download manager and storage accounting: base (~150 MB, default) and small (~500 MB, optional accuracy upgrade). Multilingual, auto-detected language with manual override"), §3.1 layer 4's `SpeechToTextEngine` protocol seam, §3.3 error posture, and §7.1 privacy (audio never leaves the device). §6.4 continuous mode and §6.5 TTS are NOT in this plan.

## Global Constraints

- Deployment target: **iOS 26.0 / iPadOS 26.0 only**; Swift language mode 6, strict concurrency on
- whisper.cpp pinned to release tag **v1.9.6** (commit 96ec4d9823e9, verified 2026-12-13); built with the upstream `build-xcframework.sh` **as-is** (no slice-selection flag exists — it builds all 7 Apple platform slices; one-time cost, cached by tag stamp)
- `Vendors/` and `.build/` are gitignored; `Atrium.xcodeproj` stays generated (XcodeGen)
- **No telemetry, no analytics.** Dictation is fully offline: audio capture, transcription, and storage never touch the network. Network remains limited to HF catalog metadata + model downloads (spec §7.1)
- **Simulator runs whisper on CPU**: `params.use_gpu = false` under `#if targetEnvironment(simulator)`; device uses Metal with `flash_attn = true` (the official bridge's exact pattern)
- Whisper models must come from the **ungated** `ggerganov/whisper.cpp` repo, pinned to revision `5359861c739e955e79d9a303bcbc70fb988958b1`
- Tests use Swift Testing; SwiftData tests use in-memory containers; **no unit test may require network, a real model file, or a live microphone** (whisper integration tests are env-gated: `ATRIUM_TEST_WHISPER`; audio is faked via the `AudioCapturing` seam)
- Do not index raw SwiftData relationship arrays for order-sensitive assertions; order-sensitive assertions compare by `.id`, never by `==` on `@Model` objects
- `String(cString:)` is deprecated on the iOS 27 SDK — C-string conversion uses the NUL-truncated `String(decoding:as:)` pattern established in Plan 2 Task 3
- Simulator destination on this machine: `name=iPhone 17 Pro,OS=27.0`
- Commit after every task with a conventional-commit message
- Test output must be pristine (no stray warnings or noise)
- Signatures of existing public APIs change only where a task explicitly says so; no drive-by refactors

## Verified research data (2026-12-13 — trust these, re-verify nothing unless a task fails)

**whisper.cpp (GitHub, tag v1.9.6 / 96ec4d9823e9):**
- `build-xcframework.sh` exists at the tag (574 lines). It builds ALL platform slices unconditionally (ios-sim, ios-device, macos, visionos, visionos-sim, tvos-sim, tvos-device), combines static libraries into frameworks, and outputs `build-apple/whisper.xcframework` (default branch with `-debug-symbols`; `BUILD_STATIC_XCFRAMEWORK=ON` produces a static variant). iOS min OS 16.4. `GGML_METAL=ON`, `GGML_METAL_EMBED_LIBRARY=ON`. No environment override for `BUILD_SHARED_LIBS` (hardcoded OFF) — the produced framework's Mach-O type must be verified in Task 1 (otool) and `embed` set accordingly.
- Official Swift bridge: `examples/whisper.swiftui/whisper.cpp.swift/LibWhisper.swift` (5,284 bytes) — present in the clone at `.build/whisper.cpp-src/examples/whisper.swiftui/whisper.cpp.swift/LibWhisper.swift`. Key API surface (verbatim from the file):
  - `import whisper`; `actor WhisperContext` wrapping `OpaquePointer`, `deinit { whisper_free(context) }`
  - `whisper_context_default_params()` → `params.use_gpu = false` on simulator, `params.flash_attn = true` on device; `whisper_init_from_file_with_params(path, params)` returns nullable pointer → throw on nil
  - `whisper_full_default_params(WHISPER_SAMPLING_GREEDY)` → fields used by the demo: `print_realtime`, `print_progress`, `print_timestamps`, `print_special`, `translate`, `language`, `n_threads` (`max(1, min(8, cpuCount - 2))`), `offset_ms`, `no_context`, `single_segment`
  - `whisper_full(context, params, samples.baseAddress, Int32(samples.count))` ≠ 0 → failure; `whisper_full_n_segments(context)` / `whisper_full_get_segment_text(context, i)` → segment texts
  - The demo hardcodes `params.language = "en"` — Atrium needs multilingual auto-detect (spec §4.1). whisper.h exposes `whisper_lang_auto_detect(ctx, offset_ms, ..., lang_probs)`; the nullptr/`"auto"` semantics of `params.language` in `whisper_full` MUST be confirmed against the cloned source (`src/whisper.cpp`) in Task 3 — the plan's code sketch passes `nil` and Task 3 Step 3 verifies and adjusts if the source disagrees.
- C-interop discipline: all whisper calls confined to the actor (the bridge's own comment: "Don't access from more than one thread at a time").

**Symbol-collision risk (llama.cpp + whisper.cpp both vendor ggml):** llama.xcframework is DYNAMIC (Plan 2 Task 1) and exports its ggml; whisper's framework may statically embed ggml. Mach-O two-level namespace normally keeps these separate, but Task 1 MUST run the full existing suite (including `LlamaEngineTests`, which loads a real llama model) after linking whisper.framework — that run is the collision test. If duplicate-symbol failures appear, the fallback is a fetch-script-local `sed` flip of `BUILD_SHARED_LIBS=OFF`→`ON` before running the whisper script (documented fork drift, same spirit as Plan 2's parser guard).

**HuggingFace models (live API verified 2026-12-13):**
- Repo `ggerganov/whisper.cpp`: `gated: False`, `private: False`, current commit `5359861c739e955e79d9a303bcbc70fb988958b1` (pin THIS revision).
- `ggml-base.bin`: size **147,951,465** bytes, sha256 **60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe** (142 MiB ≈ spec's ~150 MB; fp16; multilingual)
- `ggml-small.bin`: size **487,601,967** bytes, sha256 **1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b** (466 MiB ≈ spec's ~500 MB; fp16; multilingual)
- Resolve URL pattern: `https://huggingface.co/ggerganov/whisper.cpp/resolve/<revision>/ggml-base.bin?download=true` (same shape Plan 2's `HuggingFaceClient.downloadURL` already produces).
- Quantized variants exist (ggml-base-q8_0.bin 81,768,585 B; ggml-small-q5_1.bin 190,085,487 B) — NOT in v1 scope (spec names base + small).

**Current app integration points (verified at main @ b513b15):**
- `ComposerBar` (Atrium/Views/ComposerBar.swift:5) already contains a DISABLED mic placeholder: `Button {} label: { Image(systemName: "mic.fill") ... }.disabled(true)` with accessibilityLabel "Voice dictation — coming soon" — Task 5 replaces this button.
- `project.yml` ALREADY declares `NSMicrophoneUsageDescription: "Atrium records audio on your device for voice dictation. Audio never leaves your device."` — no plist work needed.
- `CatalogEntry` (Atrium/Services/Catalog.swift): `id, name, family, repoID, revision, filename, sizeBytes, quantization, contextLength, estimatedKVBytes, license, sha256` — all `let`, `Codable`. Catalog.json is bundled data regenerated by script → adding a required `kind` field needs no decoder back-compat.
- `CatalogTests.swift:9` asserts `catalog.models.count == 7` → becomes 9 in Task 2.
- `InstalledModel` and `DownloadDescriptor` are kind-agnostic (filename/localPath/contextLength/catalogID/source) → the Plan 2 download+registry stack is reused UNCHANGED for STT models.
- `EngineProvider` (Atrium/Services/EngineProvider.swift) is the pattern to mirror for `STTEngineProvider` (registry-membership-only resolution; UserDefaults key; logged mock fallback becomes a loud `.missingModel` for STT since there is no mock dictation).
- M-1 site (Plan 2 final review): `LlamaContext.completionInit` (Atrium/Engine/LlamaContext.swift, ~line 112): on `llama_process(...) != 0` it sets `isDone = true` with the comment "surface as done-with-empty rather than crash" → Task 6 makes this a loud, retryable error.
- BYO sites: `ModelLibraryViewModel.addBYO(urlString:) -> Bool` (line ~98, no duplicate guard, silent `false` on parse failure); `ModelLibraryView.swift:30-32` `.onDelete` iterates ascending offsets against a mutating array.

## File Structure

```
atrium/
├── project.yml                              # MODIFY: whisper.xcframework dependency (app + tests)
├── Scripts/
│   ├── fetch-llama.sh                       # unchanged
│   ├── fetch-whisper.sh                     # CREATE: clone pinned tag, build xcframework → Vendors/
│   └── refresh-catalog.py                   # MODIFY: kind field + 2 STT entries
├── Vendors/whisper.xcframework              # GENERATED, gitignored
├── Atrium/
│   ├── Engine/
│   │   ├── SpeechToTextEngine.swift         # CREATE: protocol seam + WhisperError
│   │   ├── WhisperEngine.swift              # CREATE: SpeechToTextEngine conformance (actor bridge, adapted from LibWhisper.swift)
│   │   ├── AudioCapturing.swift             # CREATE: capture protocol + CapturedAudio + mic permission seam
│   │   ├── AVAudioCapturer.swift            # CREATE: AVAudioEngine implementation (16 kHz mono, RMS levels)
│   │   ├── LlamaContext.swift               # MODIFY (Task 6 M-1): promptProcessFailed flag
│   │   └── LlamaEngine.swift                # MODIFY (Task 6 M-1): throw on zero-token prompt failure
│   ├── Services/
│   │   ├── STTEngineProvider.swift          # CREATE: mirrors EngineProvider for the global STT default
│   │   ├── Catalog.swift                    # MODIFY: CatalogEntry.kind + CatalogStore.kind filter
│   │   └── ModelLibraryViewModel.swift      # MODIFY (Task 5 STT section; Task 6 BYO guard/feedback)
│   ├── ViewModels/
│   │   └── DictationViewModel.swift         # CREATE: push-to-talk state machine
│   ├── Views/
│   │   ├── ComposerBar.swift                # MODIFY: real mic button, recording/cancel UI, level bars
│   │   ├── ChatDetailView.swift             # MODIFY: owns DictationViewModel; permission/missing-model alerts
│   │   └── ModelLibraryView.swift           # MODIFY: Speech-to-Text section; onDelete fix; BYO error text
│   └── Resources/Catalog.json               # REGENERATE: 9 entries (7 LLM + 2 STT)
└── AtriumTests/
    ├── WhisperLinkageTests.swift            # CREATE (Task 1): import-whisper smoke
    ├── CatalogTests.swift                   # MODIFY (Task 2): count 9, kind assertions, STT fixture data
    ├── WhisperEngineTests.swift             # CREATE (Task 3): provider tests + gated real-model test
    ├── DictationViewModelTests.swift        # CREATE (Task 4): state machine with fakes
    ├── ModelLibraryViewModelTests.swift     # MODIFY (Task 5 STT wiring; Task 6 BYO tests)
    └── LlamaEngineTests.swift               # MODIFY (Task 6): gated test unaffected (regression guard)
```

---

### Task 1: Vendor whisper.cpp XCFramework

**Files:**
- Create: `Scripts/fetch-whisper.sh`
- Modify: `project.yml` (whisper.xcframework dependency, app + tests)
- Create: `AtriumTests/WhisperLinkageTests.swift`
- Verify: `Vendors/whisper.xcframework` (generated, gitignored)

**Interfaces:**
- Consumes: nothing (first task)
- Produces: `import whisper` available in app + test targets; `whisper_lang_max_id()` callable; full suite green WITH both llama and whisper linked (the symbol-collision test)

- [ ] **Step 1: Write `Scripts/fetch-whisper.sh`**

```bash
#!/usr/bin/env bash
# Fetches and builds the pinned whisper.cpp XCFramework (all Apple slices).
# The upstream script has no slice-selection flag — it builds every platform
# (ios-sim, ios-device, macos, visionos, visionos-sim, tvos-sim, tvos-device).
# One-time cost ~30-90 min; skipped when Vendors/.whisper-tag matches WHISPER_TAG.
# Ensure ~5 GB free disk before running.
set -euo pipefail

WHISPER_TAG="${WHISPER_TAG:-v1.9.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.build/whisper.cpp-src"
OUT="$ROOT/Vendors/whisper.xcframework"
STAMP="$ROOT/Vendors/.whisper-tag"

command -v cmake >/dev/null 2>&1 || { echo "error: cmake required (brew install cmake)" >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "error: xcodebuild required" >&2; exit 1; }

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WHISPER_TAG" ] && [ -d "$OUT" ]; then
  echo "whisper.xcframework for $WHISPER_TAG already present — nothing to do"
  exit 0
fi

rm -rf "$SRC"
git clone --depth 1 --branch "$WHISPER_TAG" https://github.com/ggml-org/whisper.cpp "$SRC"

cd "$SRC"
./build-xcframework.sh

BUILD_OUT="$SRC/build-apple/whisper.xcframework"
[ -d "$BUILD_OUT/ios-arm64" ] || { echo "error: missing ios-arm64 slice" >&2; exit 1; }
ls "$BUILD_OUT" | grep -q "simulator" || { echo "error: missing simulator slice" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$ROOT/Vendors"
cp -R "$BUILD_OUT" "$OUT"
# Stamp LAST (Plan 2 Task 1 lesson: a failed check must not leave a poisoned stamp)
echo "$WHISPER_TAG" > "$STAMP"
echo "OK: $OUT built for $WHISPER_TAG"
```

Run it (expect 30–90 minutes; run in background and monitor, do not block on a short timeout):

```bash
chmod +x Scripts/fetch-whisper.sh && ./Scripts/fetch-whisper.sh
```

If the build fails inside the upstream script, capture the failing cmake/xcodebuild invocation and escalate (BLOCKED) — do NOT patch the vendored script except via the documented collision fallback in Step 3.

- [ ] **Step 2: Determine framework linkage type**

```bash
file Vendors/whisper.xcframework/ios-arm64/whisper.framework/whisper
```

- Output contains "dynamically linked shared library" → DYNAMIC: `embed: true, codeSign: true` (llama pattern).
- Output contains "current ar archive" → STATIC: `embed: false` (statically linked into the app; no embed/codeSign).

Record which it is in the report — the collision analysis differs.

- [ ] **Step 3: Wire `project.yml`**

Add the whisper dependency next to the existing llama one in BOTH targets (embed decision from Step 2; tests never embed):

```yaml
# Atrium target dependencies (append):
      - framework: ./Vendors/whisper.xcframework
        embed: <true if dynamic, false if static>
        codeSign: <true if dynamic, omit/false if static>
# AtriumTests target dependencies (append):
      - framework: ./Vendors/whisper.xcframework
        embed: false
```

**Collision fallback (only if Step 4's suite run fails with duplicate ggml symbols or crashes at load):** edit `Scripts/fetch-whisper.sh` to flip the shared-libraries setting before invoking the upstream script, e.g. insert after the clone:

```bash
# Fork drift (documented): upstream hardcodes BUILD_SHARED_LIBS=OFF; a dynamic
# whisper.framework isolates ggml symbols like llama.xcframework does.
sed -i '' 's/^BUILD_SHARED_LIBS=OFF/BUILD_SHARED_LIBS=ON/' build-xcframework.sh
```

then delete `Vendors/whisper.xcframework` + the stamp and re-run. Note the drift in the report. Only do this if actually needed — the two-level namespace usually keeps dynamic llama + static whisper separate.

- [ ] **Step 4: Linkage smoke test + full-suite collision check**

Create `AtriumTests/WhisperLinkageTests.swift`:

```swift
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
```

Verify `whisper_lang_max_id()`'s exact signature against `.build/whisper.cpp-src/include/whisper.h` first (research indicates it takes no arguments and returns an Int; adjust the call if the import differs).

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: 63/63 (62 prior + 1 new), zero compiler warnings, and — critically — `LlamaEngineTests` and `EngineTests` still pass with both frameworks linked (the collision test). If they crash at load with duplicate symbols, apply the Step 3 fallback.

- [ ] **Step 5: Commit**

```bash
git add Scripts/fetch-whisper.sh project.yml AtriumTests/WhisperLinkageTests.swift
git commit -m "feat: vendor whisper.cpp v1.9.6 xcframework for dictation"
```

(`Vendors/` and `.build/` are gitignored — do NOT force-add them.)

---

### Task 2: STT catalog category

**Files:**
- Modify: `Scripts/refresh-catalog.py` (kind field + 2 STT entries)
- Modify: `Atrium/Services/Catalog.swift` (`CatalogModelKind` + `CatalogEntry.kind` + store filter)
- Regenerate: `Atrium/Resources/Catalog.json` (9 entries)
- Modify: `AtriumTests/CatalogTests.swift` (count 7→9, kind assertions, STT fixture data)
- Modify: every test file constructing `CatalogEntry(` (add `kind:` — see Step 2)

**Interfaces:**
- Consumes: nothing beyond Plan 2's catalog stack
- Produces: `CatalogModelKind` enum (`.languageModel` / `.speechToText`); `CatalogEntry.kind`; `CatalogStore.entries(ofKind:in:)`; Catalog.json with 9 entries (7 LLM + `whisper-base`, `whisper-small`); downstream tasks use `sttEntries` filtering

- [ ] **Step 1: Extend `Atrium/Services/Catalog.swift`**

Add above `CatalogEntry`:

```swift
enum CatalogModelKind: String, Codable, Sendable, Equatable {
    case languageModel = "languageModel"
    case speechToText  = "speechToText"
}
```

Add `let kind: CatalogModelKind` to `CatalogEntry` (after `family`). Add the store filter:

```swift
    static func entries(ofKind kind: CatalogModelKind, in catalog: Catalog) -> [CatalogEntry] {
        catalog.models.filter { $0.kind == kind }
    }
```

Catalog.json is bundled data regenerated by script (no older bundles exist in the wild), so `kind` is a REQUIRED field — no decoder back-compat, no optionals.

- [ ] **Step 2: Update every `CatalogEntry(` construction site**

```bash
grep -rn "CatalogEntry(" Atrium/ AtriumTests/ | grep -v "struct CatalogEntry"
```

Every fixture (likely `FitGraderTests.swift`, `ModelLibraryViewModelTests.swift`, `HuggingFaceClientTests.swift`, `CatalogTests.swift` if it builds entries) gains `kind: .languageModel` — LLM fixtures only; STT fixtures come in Step 4. Keep fixture values otherwise unchanged.

- [ ] **Step 3: Extend `Scripts/refresh-catalog.py`**

The `ENTRIES` tuples gain a `kind` element and the two STT entries append at the end (exact verified data — the script re-queries live and will pin whatever revision the repo is at when run; the values below are the 2026-12-13 verification and the committed JSON must match them):

```python
# (id, name, family, repo, filename, quantization, context_length, est_kv_bytes, license, kind)
# ... existing 7 entries each gain "languageModel" as the last element ...
    ("whisper-base", "Whisper Base (multilingual)", "Whisper",
     "ggerganov/whisper.cpp", "ggml-base.bin",
     "fp16", 0, 0, "MIT", "speechToText"),
    ("whisper-small", "Whisper Small (multilingual)", "Whisper",
     "ggerganov/whisper.cpp", "ggml-small.bin",
     "fp16", 0, 0, "MIT", "speechToText"),
```

Update the entry-builder in `main()` to emit `"kind"` into each JSON entry. The script's existing lfs.sha256/size lookup works unchanged for these files (they are LFS). After editing:

```bash
python3 Scripts/refresh-catalog.py
```

Expected: Catalog.json regenerated with 9 entries; the two STT entries carry revision `5359861c739e955e79d9a303bcbc70fb988958b1` (or newer — if newer, note it and keep the script's output; the sha256/size below are the drift canaries), sizeBytes `147951465` / `487601967`, sha256 `60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe` / `1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b`. The 7 LLM entries must be byte-identical to before EXCEPT the added `"kind": "languageModel"` key (diff-check; any other drift = investigate before committing).

- [ ] **Step 4: Tests — `AtriumTests/CatalogTests.swift`**

Update the count assertion (`== 7` → `== 9`) and add:

```swift
    @Test func sttEntriesPresentWithVerifiedData() throws {
        let catalog = try CatalogStore.loadBundled()
        let stt = CatalogStore.entries(ofKind: .speechToText, in: catalog)
        #expect(stt.count == 2)
        let base = try #require(stt.first { $0.id == "whisper-base" })
        #expect(base.repoID == "ggerganov/whisper.cpp")
        #expect(base.filename == "ggml-base.bin")
        #expect(base.sizeBytes == 147_951_465)
        #expect(base.sha256 == "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe")
        let small = try #require(stt.first { $0.id == "whisper-small" })
        #expect(small.filename == "ggml-small.bin")
        #expect(small.sizeBytes == 487_601_967)
        #expect(small.sha256 == "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b")
        // LLM entries keep their kind
        #expect(CatalogStore.entries(ofKind: .languageModel, in: catalog).count == 7)
    }
```

(Within-session drift risk on the hardcoded constants is the same accepted risk Plan 2 noted — if the live repo moved, the script output is truth and the test constants get updated to match, with a report note.)

- [ ] **Step 5: Run suite + commit**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
git add Scripts/refresh-catalog.py Atrium/Services/Catalog.swift Atrium/Resources/Catalog.json AtriumTests/
git commit -m "feat: add speech-to-text catalog category (whisper base + small)"
```

Expected: all green (63 + new test = 64), zero warnings.

---

### Task 3: SpeechToTextEngine protocol + WhisperEngine + STTEngineProvider

**Files:**
- Create: `Atrium/Engine/SpeechToTextEngine.swift`
- Create: `Atrium/Engine/WhisperEngine.swift`
- Create: `Atrium/Services/STTEngineProvider.swift`
- Create: `AtriumTests/WhisperEngineTests.swift`

**Interfaces:**
- Consumes: `import whisper` (Task 1); `ModelRegistry`/`InstalledModel` (Plan 2 Task 4); `CatalogModelKind` (Task 2, for documentation only — resolution is registry-membership like EngineProvider)
- Produces: `SpeechToTextEngine` protocol; `WhisperError`; `WhisperEngine`; `STTEngineProvider` with `Resolution` enum + `defaultSTTModelID` get/set + `engineFactory` test seam; gated test env var `ATRIUM_TEST_WHISPER`

- [ ] **Step 1: Create `Atrium/Engine/SpeechToTextEngine.swift`**

```swift
import Foundation

/// Speech-to-text backend seam (spec §3.1 layer 4) — whisper.cpp today, any
/// future engine (streaming, Apple-native) slots in behind this protocol.
protocol SpeechToTextEngine: Sendable {
    var displayName: String { get }
    /// Transcribe mono PCM samples at `sampleRate`. Returns the transcript
    /// (empty string for silence or unintelligible audio). THROWS on failure —
    /// never returns silently-empty on error (Plan 2 final-review M-1 lesson:
    /// the LLM path now does the same; dictation must not repeat the old sin).
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String
}

enum WhisperError: Error, Equatable {
    case couldNotInitializeContext(path: String)
    case transcriptionFailed(code: Int32)
    case emptyAudio
    case audioTooLong(seconds: Double)
}
```

- [ ] **Step 2: Create `Atrium/Engine/WhisperEngine.swift`**

Adapted from the official bridge `.build/whisper.cpp-src/examples/whisper.swiftui/whisper.cpp.swift/LibWhisper.swift` (v1.9.6). Design deviations from the demo, all deliberate: lazy model load (construction never blocks or throws — the first `transcribe` pays the load, inside `.transcribing` UI state), `print_*` logging off (the app has its own UI), multilingual auto-detect instead of hardcoded `"en"`, throwing failures instead of `print`, and NUL-truncated C-string conversion (`String(cString:)` is deprecated on the iOS 27 SDK — Plan 2 Task 3 pattern).

```swift
import Foundation
import whisper

/// whisper.cpp-backed SpeechToTextEngine. All C access is confined to the
/// WhisperContext actor — the C API forbids concurrent context access (the
/// official bridge's own comment). Model loads lazily on first transcribe.
final class WhisperEngine: SpeechToTextEngine, @unchecked Sendable {
    let displayName: String
    private let modelURL: URL

    /// spec §6.2 hard cap (~2 minutes).
    static let maxAudioSeconds: Double = 120

    init(displayName: String, modelURL: URL) {
        self.displayName = displayName
        self.modelURL = modelURL
    }

    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        guard !samples.isEmpty else { throw WhisperError.emptyAudio }
        let seconds = Double(samples.count) / max(sampleRate, 1)
        guard seconds <= Self.maxAudioSeconds else {
            throw WhisperError.audioTooLong(seconds: seconds)
        }
        // Lazy load: the guards above run before any C call, so the engine is
        // constructible with a bogus path in tests.
        let path = modelURL.path
        if let cached = await ContextCache.get(path) {
            return try await cached.fullTranscribe(samples: samples)
        }
        let ctx = try await WhisperContext.create(path: path) // blocking load, actor-isolated
        await ContextCache.put(path, ctx)
        return try await ctx.fullTranscribe(samples: samples)
    }
}

/// Lazy context cache keyed by model path. Serialized C access lives in the
/// WhisperContext actors; this holder only tracks them. Load happens inside
/// `WhisperContext.create` (actor-isolated, off the main thread).
private actor ContextCache {
    private static var contexts: [String: WhisperContext] = [:]

    static func get(_ path: String) -> WhisperContext? { contexts[path] }
    static func put(_ path: String, _ ctx: WhisperContext) { contexts[path] = ctx }
}

actor WhisperContext {
    private var context: OpaquePointer

    init(context: OpaquePointer) { self.context = context }

    deinit {
        // Actor deinit is nonisolated — Plan 2 Task 5 lesson: nonisolated(unsafe)
        // or direct C call here is the established pattern (no other thread can
        // see the actor once deinit runs).
        nonisolated(unsafe) let ctx = context
        whisper_free(ctx)
    }

    /// Loads the model (blocking C call — runs inside actor isolation, i.e.
    /// off the main thread). `use_gpu = false` on simulator is the official
    /// bridge's pattern; device uses Metal with flash attention.
    static func create(path: String) throws -> WhisperContext {
        var params = whisper_context_default_params()
        #if targetEnvironment(simulator)
        params.use_gpu = false
        #else
        params.flash_attn = true
        #endif
        guard let ctx = whisper_init_from_file_with_params(path, params) else {
            throw WhisperError.couldNotInitializeContext(path: path)
        }
        return WhisperContext(context: ctx)
    }

    func fullTranscribe(samples: [Float]) throws -> String {
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.print_realtime = false
        params.print_progress = false
        params.print_timestamps = false // transcript-only (spec §6.2: text lands in composer)
        params.print_special = false
        params.translate = false
        params.language = nil           // auto-detect (spec §4.1 multilingual) — SEE STEP 3 VERIFICATION
        params.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.processorCount - 2)))
        params.offset_ms = 0
        params.no_context = true
        params.single_segment = false

        let rc = samples.withUnsafeBufferPointer { buf -> Int32 in
            whisper_full(context, params, buf.baseAddress, Int32(buf.count))
        }
        guard rc == 0 else { throw WhisperError.transcriptionFailed(code: rc) }

        var text = ""
        let n = Int(whisper_full_n_segments(context))
        for i in 0..<n {
            text += Self.segmentText(context, i)
        }
        return text
    }

    /// NUL-truncated C-string conversion (deprecation-proof; Plan 2 Task 3 pattern).
    nonisolated static func segmentText(_ context: OpaquePointer, _ i: Int) -> String {
        guard let cstr = whisper_full_get_segment_text(context, Int32(i)) else { return "" }
        var len = 0
        while cstr[len] != 0 { len += 1 }
        let bytes = UnsafeBufferPointer(start: cstr, count: len).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
```

Model switching (a different STT default) simply loads a second cached context; if memory pressure ever matters, the Plan 3 backlog's eviction item covers it. The `@unchecked Sendable` conformance is safe because every mutable touchpoint is the `modelURL` (immutable) and the actor-isolated cache.

- [ ] **Step 3: VERIFY language auto-detect against the cloned source (blocking verification, report the finding)**

The demo hardcodes `"en"`; spec §4.1 requires multilingual auto-detect with manual override. Before finalizing, check what `params.language = nil` actually does in v1.9.6:

```bash
grep -n "language" .build/whisper.cpp-src/src/whisper.cpp | head -30
grep -n "language" .build/whisper.cpp-src/include/whisper.h | head -20
```

Determine: does nullptr language trigger auto-detect (whisper_lang_auto_detect path / LL_AUTO), or must a sentinel like `"auto"` be passed, or is nullptr invalid? Adjust `params.language` accordingly and record the finding (with the source lines) in the report. If auto-detect requires an explicit pre-pass (`whisper_lang_auto_detect` after `whisper_pcm_to_mel`), implement the minimal correct path — do not ship hardcoded English. Manual override = future setting; the engine's language behavior is centralized in `fullTranscribe` so a later override is a one-line change.

- [ ] **Step 4: Create `Atrium/Services/STTEngineProvider.swift`**

Mirror of `EngineProvider` (registry-membership-only resolution; loud failure — but note there is NO mock dictation: missing model resolves to `.missingModel`, which drives spec §6.3's first-use download prompt):

```swift
import Foundation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "STTEngineProvider")

/// Resolves the dictation engine (spec §4.1: one global default STT model;
/// base is the recommended default). Registry-membership-only like
/// EngineProvider: a registered STT model whose file was deleted fails loudly
/// at transcribe time (couldNotInitializeContext) rather than silently swapping.
struct STTEngineProvider: Sendable {
    let registry: ModelRegistry

    /// Test seam: production builds WhisperEngine; tests substitute fakes.
    /// (Mirrors Plan 2's DownloadTransacting seam pattern.)
    var engineFactory: @Sendable (String, URL) -> any SpeechToTextEngine = { name, url in
        WhisperEngine(displayName: name, modelURL: url)
    }

    private static let defaultKey = "atrium.defaultSTTModelID"

    var defaultSTTModelID: String? {
        get { UserDefaults.standard.string(forKey: Self.defaultKey) }
    }

    func setDefaultSTTModelID(_ id: String?) {
        UserDefaults.standard.set(id, forKey: Self.defaultKey)
    }

    /// NOTE: returns the engine handle; the model LOAD is lazy (first
    /// transcribe). nil == no usable STT model → UI shows spec §6.3's
    /// first-use download prompt.
    func resolve() -> (any SpeechToTextEngine)? {
        guard let id = defaultSTTModelID, registry.contains(id: id),
              let model = (try? registry.list())?.first(where: { $0.id == id }) else {
            logger.debug("No installed STT model for dictation; UI should prompt download")
            return nil
        }
        return engineFactory(
            model.displayName,
            (try? registry.modelURL(id: model.id))
                ?? ModelRegistry.defaultDirectory.appendingPathComponent(model.localPath)
        )
    }
}
```

- [ ] **Step 5: Tests — `AtriumTests/WhisperEngineTests.swift`**

Three groups. (a) Engine argument guards need NO model file and NO network — the guards run before any C call, and construction is lazy:

```swift
import Testing
@testable import Atrium

@MainActor struct WhisperEngineGuardTests {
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
```

(Exact `audioTooLong` payload: 121×16000/16000 = 121.0 — adjust the expectation to the computed Double if rounding differs; the POINT is the guard throws before touching the C API.)

(b) Provider tests with a temp-dir `ModelRegistry` (pattern: `ModelRegistryTests`/`EngineProviderTests` fixtures — register an InstalledModel via the registry's own registration API, set/clear `UserDefaults.standard` key `"atrium.defaultSTTModelID"` in the test and RESTORE it after — Plan 2 Task 6 noted UserDefaults pollution; use a `defer` to reset to the original value):

```swift
    @Test func resolveMissingWhenNoDefault() async throws { /* registry with entries, no default set → resolve() == nil */ }
    @Test func resolveReturnsEngineWhenRegistered() async throws {
        // register fixture InstalledModel(id: "whisper-base", ...), setDefaultSTTModelID("whisper-base")
        // → resolve() != nil; with engineFactory substituted, assert displayName passthrough
    }
    @Test func resolveNilWhenDefaultUnregistered() async throws {
        // setDefaultSTTModelID("ghost") without registering → nil (membership-only rule)
    }
```

Use the `engineFactory` seam to assert the factory receives the registered model's displayName and a URL under the registry's models dir.

(c) Gated real-model test (env var `ATRIUM_TEST_WHISPER` — same pattern as Plan 2's `ATRIUM_TEST_MODEL`, including the simulator `launchctl setenv` injection lesson from Task 9 of Plan 2, which the E2E task reuses):

```swift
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
```

The `text.count < 10_000` bound is loose by design — do NOT write a tautology (Plan 1 Task 7 lesson); the no-throw completion is the assertion.

- [ ] **Step 6: Run suite + commit**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
git add Atrium/Engine/SpeechToTextEngine.swift Atrium/Engine/WhisperEngine.swift \
        Atrium/Services/STTEngineProvider.swift AtriumTests/WhisperEngineTests.swift
git commit -m "feat: add whisper.cpp speech-to-text engine and STT provider"
```

Expected: green (gated test skipped without env var), zero warnings. The language auto-detect verification (Step 3) MUST be in the report with source-line evidence.

---

### Task 4: Audio capture seam + DictationViewModel

**Files:**
- Create: `Atrium/Engine/AudioCapturing.swift` (protocol + CapturedAudio + CapturedLevel + permission seams)
- Create: `Atrium/Engine/AVAudioCapturer.swift` (AVAudioEngine implementation)
- Create: `Atrium/ViewModels/DictationViewModel.swift` (push-to-talk state machine)
- Create: `AtriumTests/DictationViewModelTests.swift`

**Interfaces:**
- Consumes: `SpeechToTextEngine` / `STTEngineProvider` (Task 3)
- Produces: `AudioCapturing`, `CapturedAudio`, `CapturedLevel`, `MicPermissionState`, `MicPermissionProviding`, `MicPermissionProvider`, `AVAudioCapturer`, `DictationViewModel` (State, Failure, toggle/cancel/retry/dismissFailure, onTranscript, levels)

- [ ] **Step 1: Create `Atrium/Engine/AudioCapturing.swift`**

```swift
import AVFoundation

/// One level tick from the capturer: RMS loudness (0...1) and elapsed recording
/// time. Elapsed rides the level stream so the 2-minute cap (spec §6.2) is
/// enforced on capturer-reported time — no wall-clock dependency, deterministic
/// in tests.
struct CapturedLevel: Sendable, Equatable {
    let rms: Float
    let elapsed: TimeInterval
}

struct CapturedAudio: Sendable, Equatable {
    let samples: [Float]      // mono PCM, normalized -1...1, 16 kHz
    let sampleRate: Double
    let elapsed: TimeInterval
}

enum MicPermissionState: Sendable, Equatable {
    case notDetermined, authorized, denied, restricted
}

/// Capture seam (spec §6.1: AVAudioEngine at 16 kHz mono, buffer in memory).
/// One capturer instance per recording session — `levels` is a single-consumer
/// stream owned by the session.
protocol AudioCapturing: AnyObject, Sendable {
    func start() throws
    func stop() async -> CapturedAudio
    var levels: AsyncStream<CapturedLevel> { get }
}

enum AudioCapturerError: Error, Equatable {
    case formatUnsupported
    case engineStartFailed(String)
}

/// Mic-permission seam (spec §6.3). denied vs restricted collapse in the UI
/// copy (inline explanation + Settings button either way).
protocol MicPermissionProviding: Sendable {
    var state: MicPermissionState { get }
    @discardableResult func request() async -> MicPermissionState
}

struct MicPermissionProvider: MicPermissionProviding {
    var state: MicPermissionState {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: return .notDetermined
        case .granted: return .authorized
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    func request() async -> MicPermissionState {
        // AVAudioApplication.requestRecordPermission() is the iOS 17+ API;
        // iOS 26 floor makes it safe. Returns Bool (granted/not) — denied vs
        // restricted is not distinguishable here; both map to .denied.
        let granted = await AVAudioApplication.requestRecordPermission()
        return granted ? .authorized : .denied
    }
}
```

Verify `AVAudioApplication.requestRecordPermission()`'s exact async signature against the SDK while building (it may return `Bool` directly or need a completion bridging — adapt and note; the seam isolates the difference from the VM).

- [ ] **Step 2: Create `Atrium/Engine/AVAudioCapturer.swift`**

```swift
import AVFoundation

/// AVAudioEngine capture: taps the input node at its NATIVE format and converts
/// each buffer to 16 kHz mono Float32 via AVAudioConverter (spec §6.1). Audio
/// is accumulated in memory only — it never leaves the device (spec §7.1).
/// One instance per recording session (start → stop).
final class AVAudioCapturer: NSObject, AudioCapturing, @unchecked Sendable {
    static let targetSampleRate: Double = 16_000

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var accumulated: [Float] = []
    private var startDate: Date?
    private let levelStream: AsyncStream<CapturedLevel>
    private let levelContinuation: AsyncStream<CapturedLevel>.Continuation
    let levels: AsyncStream<CapturedLevel>

    override init() {
        var cont: AsyncStream<CapturedLevel>.Continuation!
        levelStream = AsyncStream { cont = $0 }
        levelContinuation = cont
        levels = levelStream
        super.init()
    }

    func start() throws {
        let input = engine.inputNode
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .standardFormat,
                                         sampleRate: Self.targetSampleRate,
                                         channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: native, to: target)
        else { throw AudioCapturerError.formatUnsupported }
        converter = conv
        lock.withLock { accumulated = []; startDate = Date() }

        input.installTap(onBus: 0, bufferSize: 1024, format: native) { [weak self] buffer, _ in
            self?.handle(buffer: buffer, native: native)
        }
        engine.prepare()
        do { try engine.start() } catch {
            throw AudioCapturerError.engineStartFailed(error.localizedDescription)
        }
    }

    func stop() async -> CapturedAudio {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        levelContinuation.finish()
        let (samples, elapsed) = lock.withLock {
            let e = startDate.map { Date().timeIntervalSince($0) } ?? 0
            startDate = nil
            return (accumulated, e)
        }
        return CapturedAudio(samples: samples, sampleRate: Self.targetSampleRate, elapsed: elapsed)
    }

    private func handle(buffer: AVAudioPCMBuffer, native: AVAudioFormat) {
        guard let conv = converter else { return }
        // Convert native → 16 kHz mono. Single input buffer per tap callback:
        // one-shot converter request into a target-format buffer sized for the
        // whole input (ratio-bounded).
        let ratio = Self.targetSampleRate / native.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: conv.outputFormat, frameCapacity: capacity) else { return }
        var converted = false
        var convError: NSError?
        conv.convert(to: out, error: &convError) { _, status in
            if converted { status.pointee = .noDataNow; return nil }
            converted = true
            status.pointee = .haveData
            return buffer
        }
        guard convError == nil, let data = out.floatChannelData?[0] else { return }
        let frames = Int(out.frameLength)
        guard frames > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(start: data, count: frames))
        let elapsed: TimeInterval
        let rms: Float
        lock.withLock {
            accumulated.append(contentsOf: chunk)
            elapsed = startDate.map { Date().timeIntervalSince($0) } ?? 0
        }
        // RMS over the converted chunk (0...1, clamped)
        let sum = chunk.reduce(Float(0)) { $0 + $1 * $1 }
        rms = min(1, (sum / Float(frames)).squareRoot() * 4) // modest gain for UI visibility
        levelContinuation.yield(CapturedLevel(rms: rms, elapsed: elapsed))
    }
}
```

Implementation notes (verify while building, note deviations in the report): the converter one-shot pattern above is the standard single-buffer approach; if `convert` intermittently returns `.noDataNow` mid-tap on real devices, switch to a small ring-buffer drain loop — simulator testing (Task 7) exercises the real engine path via the host Mac mic. `NSLock.withLock` closure returning tuples is fine on Swift 6. `@unchecked Sendable` is justified: all mutable state is lock-confined; `engine`/`converter` are written once in `start()` before the tap can fire… if the implementer disagrees, confine `converter` writes under the same lock.

- [ ] **Step 3: Create `Atrium/ViewModels/DictationViewModel.swift`**

```swift
import Foundation
import Observation

/// Push-to-talk dictation state machine (spec §6.2): tap mic → permission →
/// record (2-minute hard cap) → tap again → transcribe → text lands in the
/// composer for review, NEVER auto-sent. Cancel discards the recording.
/// Failure postures (spec §6.3): permission denied → inline explanation +
/// Settings; STT model missing → first-use download prompt; transcription
/// failure → audio kept in a retry buffer.
@Observable
@MainActor
final class DictationViewModel {
    enum State: Equatable { case idle, recording, transcribing }

    enum Failure: Equatable {
        case permissionDenied
        case sttModelMissing
        case transcriptionFailed(String)
    }

    private(set) var state: State = .idle
    private(set) var failure: Failure?
    /// Live level ticks for the composer's waveform feedback; nil when not recording.
    private(set) var levels: AsyncStream<CapturedLevel>?

    /// Hands the transcript to the composer (caller appends to draft).
    let onTranscript: (String) -> Void

    private let provider: STTEngineProvider
    private let permissionProvider: any MicPermissionProviding
    private let capturerFactory: () -> any AudioCapturing
    var maxDuration: TimeInterval = WhisperEngine.maxAudioSeconds // internal: test seam (spec §6.2 cap)
    private var recording: (any AudioCapturing)?
    private var retryBuffer: CapturedAudio?
    private var sessionTask: Task<Void, Never>?

    init(provider: STTEngineProvider,
         permissionProvider: any MicPermissionProviding = MicPermissionProvider(),
         capturerFactory: @escaping () -> any AudioCapturing = { AVAudioCapturer() },
         onTranscript: @escaping (String) -> Void) {
        self.provider = provider
        self.permissionProvider = permissionProvider
        self.capturerFactory = capturerFactory
        self.onTranscript = onTranscript
    }

    // MARK: Push-to-talk

    func toggle() async {
        switch state {
        case .idle: await beginRecording()
        case .recording: await finishRecording()
        case .transcribing: break // taps ignored mid-transcription
        }
    }

    /// Slide-left / explicit cancel: discard the recording (spec §6.2).
    func cancel() {
        guard state == .recording, let capturer = recording else { return }
        recording = nil
        sessionTask?.cancel()
        sessionTask = nil
        levels = nil
        _ = capturer // stop() is async; a discarded session's buffers simply drop
        state = .idle
    }

    /// spec §6.3: after a transcription failure, retry with the kept audio.
    func retry() async {
        guard state == .idle, let buffer = retryBuffer else { return }
        await runTranscription(buffer)
    }

    func dismissFailure() { failure = nil }

    // MARK: Internals

    private func beginRecording() async {
        failure = nil
        let perm = permissionProvider.state == .notDetermined
            ? await permissionProvider.request()
            : permissionProvider.state
        guard perm == .authorized else { failure = .permissionDenied; return }
        guard provider.resolve() != nil else { failure = .sttModelMissing; return }

        let capturer = capturerFactory()
        do { try capturer.start() } catch {
            failure = .transcriptionFailed(error.localizedDescription)
            return
        }
        recording = capturer
        state = .recording
        // Single consumer fans levels out to the UI and enforces the cap on
        // capturer-reported elapsed time (deterministic under fakes).
        sessionTask = Task { [weak self] in
            guard let self else { return }
            for await level in capturer.levels {
                if Task.isCancelled { break }
                self.levels = level.continuationStream ?? self.levels // placeholder — see below
                if level.elapsed >= self.maxDuration {
                    await self.finishRecording()
                    break
                }
            }
        }
    }

    private func finishRecording() async {
        guard let capturer = recording else { return }
        sessionTask?.cancel()
        sessionTask = nil
        let audio = await capturer.stop()
        recording = nil
        levels = nil
        await runTranscription(audio)
    }

    private func runTranscription(_ audio: CapturedAudio) async {
        state = .transcribing
        defer { state = .idle }
        guard let engine = provider.resolve() else { failure = .sttModelMissing; return }
        do {
            let text = try await engine.transcribe(samples: audio.samples, sampleRate: audio.sampleRate)
            retryBuffer = nil
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { onTranscript(trimmed) }
            // empty transcript: composer untouched, back to idle
        } catch {
            retryBuffer = audio // spec §6.3: audio kept in retry buffer
            failure = .transcriptionFailed(String(describing: error))
        }
    }
}
```

**Levels fan-out fix (implement carefully — the sketch above marks the seam):** `AsyncStream` is single-consumer, but BOTH the UI (waveform) and the cap-watch need the ticks. Resolve by giving the VM its OWN stream: `private var uiLevelContinuation: AsyncStream<CapturedLevel>.Continuation?` created in `beginRecording` (`levels = AsyncStream { uiLevelContinuation = $0 }`), the session task consumes `capturer.levels` and, per tick, yields into `uiLevelContinuation` (so the UI sees every tick) and checks the cap. `finishRecording`/`cancel` finish the UI continuation and nil it. Write it this way — the placeholder line above must not survive into the implementation.

**Cancel semantics note:** `cancel()` does not call the async `stop()` (state must return to idle synchronously for the UI); the capturer's engine tap is removed when the instance deallocates or on the next `stop()` — to avoid a leaked running AVAudioEngine, have `cancel()` hand the capturer to a detached cleanup: `Task { _ = await capturer.stop() }` after clearing state (buffers are discarded by design). Decide the cleanest variant while implementing; the test asserts no transcript and state == .idle.

- [ ] **Step 4: Tests — `AtriumTests/DictationViewModelTests.swift`**

Fakes first (same file or `TestDoubles` additions — follow the file the plan's style guide prefers; keep them in the test file):

```swift
final class FakeCapturer: AudioCapturing, @unchecked Sendable {
    var scriptedAudio = CapturedAudio(samples: [0.1, 0.2], sampleRate: 16_000, elapsed: 0.5)
    var levelScript: [CapturedLevel] = []
    private let stream = AsyncStream<CapturedLevel>.makeStream()
    var levels: AsyncStream<CapturedLevel> { stream.stream }
    var startCalled = false
    var stopCalled = false
    var throwOnStart = false

    func start() throws {
        startCalled = true
        if throwOnStart { throw AudioCapturerError.engineStartFailed("fake") }
        for level in levelScript { stream.continuation.yield(level) }
        // do NOT finish — cap tests rely on the stream staying open
    }
    func stop() async -> CapturedAudio {
        stopCalled = true
        stream.continuation.finish()
        return scriptedAudio
    }
}

final class FakePermission: MicPermissionProviding, @unchecked Sendable {
    var state: MicPermissionState = .authorized
    var requestResult: MicPermissionState?
    func request() async -> MicPermissionState { requestResult ?? state }
}

// Fake STT engine injected via provider.engineFactory:
final class FakeSTTEngine: SpeechToTextEngine, @unchecked Sendable {
    var displayName = "Fake"
    var result: Result<String, any Error> = .success("hello world")
    var receivedSamples: [Float]?
    func transcribe(samples: [Float], sampleRate: Double) async throws -> String {
        receivedSamples = samples
        return try result.get()
    }
}
```

Provider setup per test: temp-dir `ModelRegistry` + a registered fixture model + `setDefaultSTTModelID` (restore the UserDefaults key in `defer` — pollution lesson), `engineFactory = { _, _ in fakeEngine }`.

Required cases (each a real behavioral assertion — no tautologies):

1. `happyPathDeliversTranscriptToComposer`: authorized + registered → `toggle()` → state `.recording`; second `toggle()` → state passes through `.transcribing` and ends `.idle`; `onTranscript` fired with "hello world"; fake engine received the scripted samples; `retryBuffer` gone (indirect: `retry()` is a no-op afterwards — assert via a second engine-call counter staying 1).
2. `permissionDeniedSurfacesFailure`: FakePermission `.denied` → `toggle()` → `failure == .permissionDenied`, capturer.start NOT called.
3. `notDeterminedRequestsPermission`: FakePermission `.notDetermined` + requestResult `.authorized` → request() consulted, recording starts.
4. `missingModelSurfacesPrompt`: no default set → `toggle()` → `failure == .sttModelMissing`, capturer not started.
5. `transcriptionFailureKeepsRetryBuffer`: engine result `.failure(WhisperError.transcriptionFailed(code: -1))` → `failure == .transcriptionFailed(...)`; swap engine result to `.success("recovered")` → `retry()` → onTranscript("recovered"), failure dismissed by next successful cycle (assert `retry()` clears failure OR document the chosen dismissFailure flow — pick one and assert it).
6. `cancelDiscardsRecording`: recording → `cancel()` → state `.idle`, onTranscript never fired, and the fake capturer's stop eventually called (leak guard) — assert via the detached cleanup task completing (bounded wait).
7. `capStopsRecordingAtMaxDuration`: `maxDuration` set to 0.05 (test seam — expose `internal var` or make it settable in tests via `@testable`), levelScript = elapsed 0.01, 0.03, 0.06, ... → after the 0.06 tick the VM auto-stops: state ends idle, engine received the scripted audio, `stopCalled == true`.
8. `emptyTranscriptDoesNotTouchDraft`: engine `.success("   ")` → onTranscript NOT called, state idle, no failure.

- [ ] **Step 5: Run suite + commit**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
git add Atrium/Engine/AudioCapturing.swift Atrium/Engine/AVAudioCapturer.swift \
        Atrium/ViewModels/DictationViewModel.swift AtriumTests/DictationViewModelTests.swift
git commit -m "feat: add dictation capture seam and push-to-talk view model"
```

Expected: green, zero warnings. AVAudioCapturer itself has no unit test (needs a live mic — the no-mic constraint); Task 7's simulator E2E exercises it against the host Mac mic, and the human walkthrough covers it on device. Note this honestly in the report.

---

### Task 5: Dictation UI — composer mic, alerts, model library STT section

**Files:**
- Modify: `Atrium/Views/ComposerBar.swift` (replace disabled mic placeholder)
- Modify: `Atrium/Views/ChatDetailView.swift` (own DictationViewModel; permission/missing-model/failure alerts; wire transcript → draft)
- Modify: `Atrium/App/AtriumApp.swift` or `AppServices` (expose STTEngineProvider — follow wherever engineProvider already lives)
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift` (sttEntries, defaultSTTModelID, setDefaultSTT)
- Modify: `Atrium/Views/ModelLibraryView.swift` (Speech-to-Text section)

**Interfaces:**
- Consumes: `DictationViewModel` (Task 4), `STTEngineProvider` (Task 3), `CatalogStore.entries(ofKind:)` (Task 2), `ModelLibraryViewModel` download stack (Plan 2 Task 7)
- Produces: working push-to-talk in the composer; STT catalog section with download/default/delete; no new test-target files expected (view-layer changes are walkthrough-verified — no UI-test infrastructure in v1, spec §8)

- [ ] **Step 1: Expose the STT provider app-wide**

Find where Plan 2's `EngineProvider` is constructed (`AppServices` / `AtriumApp.swift` — grep `engineProvider`). Add a sibling:

```swift
    let sttProvider = STTEngineProvider(registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory))
```

(match the existing construction pattern exactly — if engineProvider takes its registry from a shared instance, share it; do not create a second registry instance if one is already threaded through.)

- [ ] **Step 2: `DictationViewModel` ownership in `ChatDetailView`**

`ChatDetailView` already builds `ChatViewModel` (Ruling 2 of Plan 2: VM construction stays here, RootView identity `.id("\(chat.id)-\(chat.modelID ?? "mock")")` rebuilds on model switch). Follow the same pattern for dictation — build it where `vm` is built (onAppear/init), wiring the transcript into the chat's draft:

```swift
        _dictation = ... // or a var set in onAppear, mirroring how ChatViewModel is constructed
        let dictation = DictationViewModel(
            provider: services.sttProvider,
            onTranscript: { text in
                vm.draft = vm.draft.isEmpty ? text : vm.draft + " " + text
            }
        )
```

The dictation VM is rebuilt with the chat view (identity change included) — nothing persists across rebuilds, which is correct (a recording in flight when the model switches is discarded; note this in the report as accepted behavior). `ComposerBar` gains `let dictation: DictationViewModel` (passed at the existing construction site, ChatDetailView.swift:106-107 area). Do NOT touch the RootView `.id(...)` line.

- [ ] **Step 3: `ComposerBar` — the real mic control**

Replace the disabled placeholder button (the one with accessibilityLabel "Voice dictation — coming soon") with a state-driven control:

```swift
            // Dictation control (spec §6.2 push-to-talk)
            Button {
                Task { await dictation.toggle() }
            } label: {
                switch dictation.state {
                case .idle:
                    Image(systemName: "mic.fill")
                        .font(.title3)
                        .foregroundStyle(Color(.systemGray2))
                case .recording:
                    DictationLevelBars(levels: dictation.levels)
                        .foregroundStyle(.red)
                case .transcribing:
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 24, height: 24)
                }
            }
            .buttonStyle(.plain)
            .disabled(dictation.state == .transcribing)
            .accessibilityLabel(dictation.state == .recording ? "Stop dictation" : "Start dictation")
            .swipeEdgeGesture(forCancel: dictation) // see below
```

Recording-state UI, all in the same file:

- `DictationLevelBars: View` — 5 vertical bars whose heights animate from the `AsyncStream<CapturedLevel>` (consume via `.task { for await level in levels { ... } }` mapping rms → bar scale, clamped 0.15...1.0). Keep it simple: fixed-width capsules, `.scaleEffect(y:, anchor: .bottom)` per bar.
- Cancel affordance (spec §6.2 "slide-left/cancel discards the recording"): a left-drift `DragGesture` on the mic button area (threshold ≈ -40pt horizontal translation → `dictation.cancel()`), PLUS a small `"xmark.circle.fill"` button shown only while `.recording` (accessibility + discoverability fallback — swipe alone is not accessible). Both call the same `cancel()`.

- [ ] **Step 4: `ChatDetailView` alerts (spec §6.3)**

On the view containing the composer (alongside existing alerts/sheets), add ONE `.alert(item:)`-style or three `.alert` modifiers driven by `dictation.failure`:

- `.permissionDenied` → title "Microphone Access", message "Atrium records audio on your device for voice dictation. Audio never leaves your device. Microphone access is denied — enable it in Settings.", buttons: "Open Settings" (`UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)` — guard-let the URL), "Not Now" (→ `dictation.dismissFailure()`).
- `.sttModelMissing` → title "Dictation Model Needed", message "Voice dictation needs a speech-to-text model (~150 MB, downloaded once over Wi-Fi).", buttons: "Download" (present the model library sheet — reuse the existing `showModelLibrary`/onManageModels presentation path if one exists in this view; else add a local `@State showModelLibrary` + `.sheet` with `ModelLibraryView(viewModel: .makeDefault())`), "Not Now" (dismissFailure).
- `.transcriptionFailed(let message)` → title "Transcription Failed", message + "Your recording is kept — retry or type manually.", buttons: "Retry" (→ `Task { await dictation.retry() }`), "Dismiss" (dismissFailure).

While recording, also surface a subtle "Recording… tap to stop" hint (e.g. `.overlay` caption above the composer or a status pill) — keep it minimal; the level bars already signal active recording.

- [ ] **Step 5: `ModelLibraryViewModel` — STT data**

Add (mirroring the existing catalog/LLM surface):

```swift
    var sttEntries: [CatalogEntry] {
        CatalogStore.entries(ofKind: .speechToText, in: catalog)
    }

    var defaultSTTModelID: String? { sttProvider.defaultSTTModelID }

    func setDefaultSTT(_ entry: CatalogEntry) {
        // Only installed STT models can be the dictation default (spec §4.1:
        // registry-membership resolution). Sets the provider key; the library
        // row shows a checkmark on the current default.
        sttProvider.setDefaultSTTModelID(entry.id)
        refresh()
    }
```

The VM needs an `sttProvider: STTEngineProvider` stored property (add to init + `makeDefault()` — construct with the same registry the VM already uses; if `makeDefault()` builds its own provider, keep that pattern consistent). If an STT model is NOT installed, `setDefaultSTT` should be a no-op guarded by `registry.contains(id:)` — the UI only offers it on installed rows anyway.

- [ ] **Step 6: `ModelLibraryView` — Speech-to-Text section**

Add between the "Catalog" and "Bring your own GGUF" sections:

```swift
                Section("Speech-to-Text") {
                    ForEach(viewModel.sttEntries) { entry in
                        sttRow(entry)
                    }
                }
```

`sttRow(entry)`: name + family ("Whisper"), size via `ByteCountFormatter` from `entry.sizeBytes`, license; then reuse the EXISTING `downloadControl(entry:installed:task:)` and installed-state handling (an installed STT model appears in the "Installed" section too — that's Plan 2's registry-driven behavior, keep it; the STT row additionally shows):
- not installed → download control only (no fit badge — FitGrader grades LLMs against chat RAM; STT models are small and ungraded by design, note in report)
- installed → "Use for dictation" button (→ `viewModel.setDefaultSTT(entry)`) with a checkmark on the row when `viewModel.defaultSTTModelID == entry.id`, plus the existing delete control.

- [ ] **Step 7: Build + suite + commit**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: suite still green (no new unit tests — view layer; ViewModel changes are additive), zero warnings. Build MUST succeed with the new SwiftUI (watch for: AsyncStream consumption in `DictationLevelBars` under `@Observable`, gesture/button hit-area conflicts on the composer).

```bash
git add Atrium/
git commit -m "feat: wire push-to-talk dictation UI and STT model library section"
```

---

### Task 6: Quick hardening batch (Plan 2 final-review backlog items)

**Files:**
- Modify: `Atrium/Engine/LlamaContext.swift` (M-1: promptProcessFailed flag)
- Modify: `Atrium/Engine/LlamaEngine.swift` (M-1: throw on zero-token prompt failure)
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift` (BYO duplicate guard + byoError feedback)
- Modify: `Atrium/Views/ModelLibraryView.swift` (BYO error text; onDelete index-shift fix)
- Modify: `AtriumTests/ModelLibraryViewModelTests.swift` (new/updated BYO tests)

**Interfaces:**
- Consumes: nothing new
- Produces: `LlamaContext.promptProcessFailed`; `LlamaEngineError.generationFailed` (new case); `ModelLibraryViewModel.byoError`; BYO add semantics (duplicate-guarded, feedback-carrying); onDelete resolution-before-mutation

Four independent one-area fixes from the Plan 2 final review's priority backlog. Each is small; they share a review surface and a suite run.

- [ ] **Step 1: M-1 — silent-empty-success becomes a loud retryable error**

Current defect (verified at `LlamaContext.swift` ~line 112): when `llama_process` fails during prompt decode, `completionInit` sets `isDone = true` with the comment "surface as done-with-empty rather than crash" → the engine yields zero tokens, the stream finishes normally, and the user sees a sent message with no reply and no error.

`LlamaContext.swift`:

```swift
    /// True when prompt processing failed (llama_process != 0) — the engine
    /// converts this into a thrown error instead of a silent empty stream.
    private(set) var promptProcessFailed = false
```

In `completionInit`: reset alongside `isDone = false` (`promptProcessFailed = false`), and in the failure branch set BOTH `promptProcessFailed = true` and `isDone = true` (keep isDone — it stops the decode loop; the flag is what the engine checks).

`LlamaEngine.swift`: in `generate(request:)` (the GenerationGate-wrapped cycle), track whether any text piece was yielded (`var yieldedAny = false`; set true wherever pieces are yielded to the continuation). After the generation loop ends and BEFORE finishing the stream normally:

```swift
        if context.promptProcessFailed, !yieldedAny {
            throw LlamaEngineError.generationFailed(
                "prompt processing failed — the model could not consume the conversation"
            )
        }
```

Add `case generationFailed(String)` to `LlamaEngineError` (match the existing case style; if cases carry no payloads today, use the simplest form that fits — e.g. `case generationFailed`). The throw propagates through the stream → `ChatViewModel.runGeneration`'s existing catch → `lastError` → the error banner + Retry affordance (Plan 2 Task 8) — the user gets a retryable error instead of silence. Read the current `generate` body first (it changed in Plan 2 Task 7 with the gate) and place the check so it runs on the NORMAL completion path; a throwing path already surfaces errors.

Test honesty note: the failure path cannot be unit-tested without injecting a llama_process failure (no fault-injection seam exists and adding one is out of scope). The gated `integrationGeneratesAndStops` proves the normal path is unaffected. The reviewer verifies the flag→throw logic by reading. Record this in the report.

- [ ] **Step 2: BYO duplicate-download guard**

Read `ModelLibraryViewModel.startDownload` (~line 54) and `addBYO` (~line 98). Mirror startDownload's guard in addBYO: if a task for the derived id already exists and is NOT in a terminal state, ignore the duplicate (keep `false` return; do not start a second download to the same destination). Read the existing terminal-state handling (`isTerminal` at ~line 138) and match its semantics exactly — a completed/failed BYO re-add should behave like startDownload's re-download behavior (whatever that is), not be silently swallowed.

- [ ] **Step 3: BYO parse-rejection feedback**

`addBYO` currently returns a bare `false` on unparseable input / `downloadURL` throw — the view leaves the field populated with zero feedback (Plan 2 final review M-3). Add:

```swift
    private(set) var byoError: String?
```

Set it on every rejection path (parse nil, downloadURL throw — include the error's localized description), clear it on acceptance and whenever a new BYO add succeeds. In `ModelLibraryView`'s BYO section, render `byoError` as red text below the TextField (reuse the styling of the existing task-failed red text — grep `task.failed` / `.red` in the file), and clear it on TextField change (`.onChange(of: byoInput) { viewModel.byoError = nil }` — or the VM's own input binding if one exists).

- [ ] **Step 4: onDelete index-shift fix**

`ModelLibraryView.swift:30-32` iterates ascending offsets while each `delete` triggers `refresh()` which reassigns `installed` — multi-select deletion would index out of bounds (Plan 2 final review M-6). Resolve the models BEFORE mutating:

```swift
                    .onDelete { offsets in
                        let models = offsets.map { viewModel.installed[$0] }
                        for model in models { viewModel.delete(model) }
                    }
```

- [ ] **Step 5: Tests — `AtriumTests/ModelLibraryViewModelTests.swift`**

Add (fixture pattern: existing `makeVM` with FakeOKTransport + runtime-computed payload sha — Ruling 3 of Plan 2):

```swift
    @Test func byoDuplicateInFlightIsIgnored() async throws {
        // makeVM with a transport that stalls (or drive startDownload-equivalent
        // state); call addBYO twice with the SAME valid URL while the first task
        // is non-terminal → second returns false; tasks[id] is the SINGLE task
        // (assert tasks count / identity), only one download started.
    }

    @Test func byoMalformedURLSetsErrorAndNoTask() async throws {
        // addBYO("not a url") → false; byoError != nil; tasks empty
    }

    @Test func byoSuccessClearsError() async throws {
        // seed byoError via a malformed add, then add a valid URL → byoError == nil, task created
    }
```

Match the exact fake-transport stall mechanism to what `DownloadManagerTests`/existing VM tests already use (read them first — do not invent a new fake). Update any existing addBYO tests whose expectations changed (e.g. a test that added the same URL twice expecting replacement — align with the guard's semantics).

- [ ] **Step 6: Run suite + commit**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
git add Atrium/Engine/LlamaContext.swift Atrium/Engine/LlamaEngine.swift \
        Atrium/ViewModels/ModelLibraryViewModel.swift Atrium/Views/ModelLibraryView.swift \
        AtriumTests/ModelLibraryViewModelTests.swift
git commit -m "fix: loud prompt-failure errors, BYO duplicate guard and feedback, safe onDelete"
```

Expected: all green including the gated-skip integration test compiling unchanged, zero warnings.

---

### Task 7: End-to-End Verification + Final Pass

**Files:**
- Modify: `docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md` (mark resolved, refresh backlog)
- No production code expected — verification task; any fix it forces gets its own mini-treatment (fix + re-test + separate commit) documented in the report

**Interfaces:**
- Consumes: everything above
- Produces: verified real-model dictation pipeline evidence; human tap-through checklist; updated follow-ups doc

- [ ] **Step 1: Run the full suite**

```bash
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: everything green (Plan 2's 62 + Plan 3 additions; gated whisper test skipped without env var).

- [ ] **Step 2: Gated whisper integration test with a real model (simulator)**

1. Download the pinned base model and verify it (sanctioned network use — model download):

```bash
mkdir -p /tmp/atrium-e2e/models
curl -L -o /tmp/atrium-e2e/models/ggml-base.bin \
  "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin?download=true"
shasum -a 256 /tmp/atrium-e2e/models/ggml-base.bin
# expected: 60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe
```

2. Run the gated test. **Plan 2 Task 9 lesson (reuse exactly):** env vars on the xcodebuild line do NOT reach the simulator test process — inject via launchctl on the simulator device xcodebuild actually picks:

```bash
xcrun simctl list devices booted   # identify the booted iPhone 17 Pro UDID
xcrun simctl spawn <UDID> launchctl setenv ATRIUM_TEST_WHISPER /tmp/atrium-e2e/models/ggml-base.bin
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  -only-testing:AtriumTests/WhisperEngineTests
```

Expected: `integrationLoadsModelAndRunsSilenceWithoutThrowing` runs and passes (model load on simulator CPU may take several seconds; whisper_full on 1s of silence is fast). Retain the log. Afterwards: `xcrun simctl spawn <UDID> launchctl unsetenv ATRIUM_TEST_WHISPER` (leave no residue — Plan 2 left one behind on 33B3BD8D; don't repeat). If the test can't run headlessly for any reason, note it — the manual E2E (Step 3) is the primary evidence.

- [ ] **Step 3: Manual E2E — dictation walkthrough (human tap-through)**

Build + install + launch on the simulator (app container path via `xcrun simctl get_app_container booted com.atrium.Atrium data`). The simulator routes the HOST Mac's microphone into the app, so push-to-talk is genuinely exercisable — but taps are not automatable from this environment (no idb, no XCUITest target — same disclosure as Plan 2 Task 9). Produce the checklist for the human partner in the report:

1. Grant/deny flow: first mic tap → system permission prompt; deny → inline explanation + "Open Settings" appears (no crash); re-grant via Settings.
2. Missing-model flow: with no STT model installed, mic tap → "Dictation Model Needed" prompt → Download → library opens on the Speech-to-Text section.
3. Download: Whisper Base row → Download → progress advances → installed state + checkmark; storage total grows ~148 MB; Wi-Fi gate active (downloads require Wi-Fi — the simulator follows the host network; note any cellular-simulation caveat).
4. Set default: "Use for dictation" on the installed Whisper Base row → checkmark moves.
5. Happy path: open a chat → tap mic (recording state: level bars animate, hint visible) → speak a short phrase → tap mic again → transcribing spinner → text lands IN THE COMPOSER (not auto-sent) → edit → send → real LLM reply streams.
6. Cancel: tap mic, speak, slide-left (or tap the X) → recording discarded, composer untouched.
7. Empty speech: tap mic, record ~2s of silence → transcribe completes → composer untouched, no error.
8. Cap: hold record past 2 minutes → auto-stops and transcribes what was captured (if practically testable; otherwise note).
9. Model switch: set Whisper Small as default after downloading it (optional, ~488 MB) → dictation uses it.
10. Concurrent-generation sanity (carried from Plan 2's checklist if not yet done): chat A generating, switch to chat B, send — sequential, non-interleaved.

Headless-verifiable substitutes the implementer SHOULD do: build, install, launch, home-screen screenshot, and (if Step 2's model is on disk) confirm the app container registry/download plumbing by launching with a pre-seeded registry only if trivial — otherwise leave to the human.

- [ ] **Step 4: Update the follow-ups doc**

In `docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md`:
- Mark resolved (Plan 3): voice dictation v1 (spec §6.1-6.3) ✓ Tasks 3-5; STT catalog category (spec §4.1 whisper models) ✓ Task 2; M-1 silent-empty-success ✓ Task 6; BYO duplicate guard ✓ Task 6; BYO parse feedback ✓ Task 6; onDelete index-shift ✓ Task 6.
- Refresh the §4 backlog (remaining, priority order): memory-pressure context eviction (LLM + now STT contexts) → per-chat temperature/context settings UI (spec §4.3; resolve dead dual temperature/maxTokens sources first — M-2) → M-5 picker stale-selection cosmetic → remaining fetch-error logging (SearchService, RootView.resolvedSelectedTag) → STT gate auto-coverage when a user-facing Wi-Fi/cellular toggle lands → continuous dictation mode (spec §6.4, designed-for toggle) → TTS/voice-out (spec §6.5).
- Keep the process-notes section intact (Plan 3 added to the ledger discipline it endorsed).

- [ ] **Step 5: Commit**

```bash
git add docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md
git commit -m "docs: mark Plan 3 dictation items resolved; refresh remaining backlog"
```

(Plus any fix commits Step 2/3 forced, each with its own message.)

---

## Self-Review Notes

**Spec coverage (Plan 3 scope):**
- §6.1 engine & capture: whisper.cpp behind `SpeechToTextEngine` (Task 3), AVAudioEngine 16 kHz mono, buffer in memory, no network in the pipeline (Tasks 3-4) ✅
- §6.2 push-to-talk: tap→permission→record→tap→transcribe→composer for review, never auto-sent (Task 4 VM + Task 5 UI); slide-left/cancel discards (Task 5); long utterances — whisper_full segments internally; ~2-minute hard cap (Task 4, enforced on capturer-reported elapsed); waveform feedback (Task 5 level bars) ✅
- §6.3 error handling: permission denied → inline explanation + Settings button (Task 5); STT model missing → first-use download prompt ~150 MB (Tasks 3-5); transcription failure → audio kept in retry buffer, retry or type manually (Task 4 retry + Task 5 alert) ✅
- §4.1 whisper catalog category: base (~150 MB, default) + small (~500 MB, optional), same download manager/registry/storage accounting, ungated pinned repo (Task 2); multilingual auto-detect with manual-override path centralized (Task 3 Step 3 verification) ✅
- §3.1 layer 4 protocol seam: `SpeechToTextEngine` — future engines slot in (Task 3) ✅
- §3.3 error posture: downloads resumable/retryable (Plan 2, reused); transcription failure retryable; user's typed text never lost (transcript appends to draft; composer untouched on empty/failure) ✅
- §7.1 privacy: audio never leaves device; no new network paths (only catalog download reuses the sanctioned stack) ✅
- §8 testing: VM tests with fakes (Task 4), provider/engine guard tests (Task 3), gated real-model test (Task 3/7), manual walkthrough for inference/mic (Task 7) ✅
- NOT in scope (explicit): §6.4 continuous mode, §6.5 TTS, vision/RAG/MCP, CloudKit, MLX — unchanged from Plan 2's out-of-scope list.

**Type consistency check (cross-task names):**
- `CatalogModelKind` / `CatalogEntry.kind` / `CatalogStore.entries(ofKind:in:)` — Task 2 defines; Task 5 consumes ✅
- `SpeechToTextEngine` / `WhisperError` / `WhisperEngine(displayName:modelURL:)` NON-throwing init + lazy load / `WhisperEngine.maxAudioSeconds` — Task 3 defines; Tasks 4-5 consume (gated test + guard tests construct with bogus path safely because guards precede any C call) ✅
- `STTEngineProvider` (`defaultSTTModelID`, `setDefaultSTTModelID`, `resolve() -> (any SpeechToTextEngine)?`, `engineFactory` seam) — Task 3 defines; Task 4 VM + Task 5 library consume; nil == missing-model prompt ✅
- `AudioCapturing` / `CapturedAudio` / `CapturedLevel(rms:elapsed:)` / `MicPermissionProviding` / `MicPermissionProvider` / `AVAudioCapturer` / `AudioCapturerError` — Task 4 defines and fakes ✅
- `DictationViewModel` (`State`, `Failure.permissionDenied/.sttModelMissing/.transcriptionFailed(String)`, `toggle/cancel/retry/dismissFailure`, `onTranscript`, `levels`, internal `maxDuration`) — Task 4 defines; Task 5's alerts and level bars consume exactly these ✅
- `ModelLibraryViewModel.sttEntries / defaultSTTModelID / setDefaultSTT / byoError` — Tasks 5-6 define; views consume ✅
- `LlamaContext.promptProcessFailed` / `LlamaEngineError.generationFailed` — Task 6 ✅
- Download stack (`DownloadDescriptor`, `DownloadTask`, `downloadControl`) reused UNCHANGED for STT — kind-agnostic verified at plan time ✅

**Known simplifications (accepted):**
- STT default is global (one dictation model), not per-chat — spec §4.1 names base-as-default/small-as-upgrade without per-chat STT; per-chat LLM model selection already exists separately
- Lazy model load means the first transcription after launch pays a multi-second load inside `.transcribing` state
- No waveform "v1.5" niceties: 5-bar RMS indicator, not a scrolling waveform
- STT rows carry no fit badge (FitGrader grades LLM chat RAM, not STT)
- Whisper contexts accumulate in the process-lifetime cache (eviction is backlog item #1)
- Simulator dictation uses the host Mac mic; on-device verification is the human's device pass

**Process note:** carry Plan 2's ledger discipline (pre-flight scan, rulings, per-item deferral rationales). The Plan 2 final-review triage and the dual-agent incident lesson (verify artifacts before concluding an agent was cut off) apply to this plan's execution too.
