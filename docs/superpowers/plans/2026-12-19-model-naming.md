# Consistent model naming — plan (phase-11, #48)

Spec: `docs/superpowers/specs/2026-12-19-model-naming-design.md` (read it
first — it carries the user rulings: canonical format for language models,
friendly names kept for STT/whisper).

Verification command (always the FULL suite, never `-only-testing`):

```
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  SWIFT_COMPILATION_MODE=wholemodule
```

Baseline: 260 tests / 46 suites (251 passed + 9 env-gated skips). New tests
must not change the skip count. After adding any new file run
`xcodegen generate`; never commit `Atrium.xcodeproj`. Every file ends with a
newline.

---

## Task 1 — `ModelNaming` service + unit tests (TDD)

**Files:**
- Create `Atrium/Services/ModelNaming.swift`
- Create `AtriumTests/ModelNamingTests.swift`
- Run `xcodegen generate` (new files).

**API:**

```swift
enum ModelNaming {
    /// "<repoID>-<quantization>", quantization verbatim (catalog fields are
    /// authoritative and conventionally uppercase).
    static func canonical(repoID: String, quantization: String) -> String

    /// Filename-derived: quantization via QuantizationLabel.parse; when a
    /// real label matched (result != file stem) it is uppercased, so
    /// filename-variant spellings ("q4_k_m") agree with catalog fields.
    /// Stem fallback keeps the stem verbatim.
    static func canonical(repoID: String, filename: String) -> String
}
```

Stem for the comparison = `(filename as NSString).lastPathComponent` minus
path extension (same derivation `QuantizationLabel.parse` uses internally —
mirror it; do not modify QuantizationLabel).

**Test cases (write first, red → green):**
- verbatim: `("unsloth/Qwen3.5-9B-GGUF", "Q3_K_M")` →
  `unsloth/Qwen3.5-9B-GGUF-Q3_K_M` (the user's example shape)
- filename label: `("bartowski/SmolLM2-135M-Instruct-GGUF",
  "SmolLM2-135M-Instruct-Q4_K_M.gguf")` →
  `bartowski/SmolLM2-135M-Instruct-GGUF-Q4_K_M`
- filename lowercase label uppercased: `("mlabonne/gemma-3-12b-it-abliterated-GGUF",
  "gemma-3-12b-it-abliterated.q4_k_m.gguf")` →
  `mlabonne/gemma-3-12b-it-abliterated-GGUF-Q4_K_M`
- UD label: `("unsloth/Qwen3-32B-GGUF", "Qwen3-32B-UD-Q4_K_XL.gguf")` →
  `unsloth/Qwen3-32B-GGUF-UD-Q4_K_XL`
- stem fallback verbatim: `("a/b", "MyModel.gguf")` → `a/b-MyModel`
- mmproj stem: `("a/b", "mmproj-BF16.gguf")` → `a/b-mmproj-BF16`
- whisper .bin stem: `("ggerganov/whisper.cpp", "ggml-base.bin")` →
  `ggerganov/whisper.cpp-ggml-base` (documents the fallback; STT display is
  exempt by ruling — this only matters for odd search installs)

**Acceptance:** suite green (260 + new); no other deps; newline at EOF.

## Task 2 — `CatalogEntry.canonicalName` + registration sites

**Files:**
- `Atrium/Services/Catalog.swift` — add computed property on `CatalogEntry`:
  `var canonicalName: String { ModelNaming.canonical(repoID: repoID, quantization: quantization) }`
  with a doc comment (canonical display name for language-model rows; STT rows
  intentionally keep `name` — see spec).
- `Atrium/ViewModels/ModelLibraryViewModel.swift`:
  - `startDownload` (~:158): `displayName: entry.name` →
    `displayName: entry.kind == .languageModel ? entry.canonicalName : entry.name`
  - `addBYO` (~:246-274): delete the local `displayName` computation
    (`.replacingOccurrences` chain); pass
    `displayName: ModelNaming.canonical(repoID: parsed.repoID, filename: parsed.filename)`
  - `startSearchDownload` (~:435): pass
    `displayName: ModelNaming.canonical(repoID: repoID, filename: filename)`
    (replaces `"\(QuantizationLabel.parse(...)) · \(repoID)"`)
- `Atrium/Services/DownloadManager.swift` (~:25): update the comment listing
  registration metadata (`displayName` is now derived canonically at the
  registration sites; STT keeps the catalog friendly name).

**Acceptance:** full suite green; new catalog/BYO/search installs carry
canonical names (LM) or friendly names (STT); no view changes yet.

## Task 3 — Legacy normalization in `ModelRegistry` + consistency pin

**Files:**
- `Atrium/Services/ModelRegistry.swift`:
  - Add a private normalization helper (spec rules, in order):
    1. `catalogID` resolves in the bundled catalog → LM: `entry.canonicalName`;
       STT: `entry.name`.
    2. else `source != "catalog"` → `ModelNaming.canonical(repoID:filename:)`.
    3. else → stored name kept (catalog entry no longer bundled).
  - `list()` applies it in memory after decode (no write-back on read).
  - `register()` normalizes before saving (re-registration self-heals the file).
  - Bundled catalog: cache once (e.g. `static let` / lazy with `try?`), so
    `list()` doesn't re-read+decode Catalog.json per call. Bundle read failure
    → empty lookup table → rule 1 never fires, rules 2/3 still apply.
- `AtriumTests/ModelRegistryTests.swift` (locate the file; if absent, create
  with `xcodegen generate`): normalization tests per spec test plan — legacy
  catalog LM → canonicalName; catalog STT → entry.name; byo/search →
  canonical(repoID:filename:); unknown catalogID → kept; register() persists
  the normalized name. Use temp directories like existing tests.
- `AtriumTests/CatalogTests.swift` — consistency pin: for every
  `languageModel` entry whose filename ends `.gguf`,
  `QuantizationLabel.parse(fromFilename: entry.filename).uppercased() ==
  entry.quantization`. If any entry fails, STOP and report — do not edit
  catalog data.
- Update expectations in existing tests that assert `displayName` on models
  flowing through `list()` (e.g. `ModelLibraryViewModelTests`,
  `DictationViewModelTests` fixtures): prefer realistic repoID/filename
  fixtures over weakening rules; the normalization is the feature.

**Acceptance:** full suite green; skip count unchanged; installed legacy
models display canonical names everywhere without any user action.

## Task 4 — Display sweep: catalog LM rows canonical

**Files:**
- `Atrium/Views/ModelLibraryView.swift`:
  - `catalogRow` (~:345): `Text(entry.name)` → `Text(entry.canonicalName)`;
    subtitle (~:346) drops the quantization token →
    `"\(entry.family) · \(entry.sizeBytes / 1_000_000) MB · \(entry.license)"`
  - `sttRow` (~:371, ~:401): **unchanged** (friendly names by ruling).
- Audit: `grep -rn "entry\.name" Atrium --include="*.swift"` → only sttRow
  sites remain. Also confirm no other surface renders a raw model name that
  bypasses `displayName`/`canonicalName`.

**Acceptance:** full suite green; device-pass items for the PR body:
catalog LM rows canonical; Installed rows canonical (legacy included);
subtitle no longer repeats quant; STT rows friendly; chat/chip/feedback/export
canonical.

---

## Sequencing

T1 → T2 → T3 → T4 (each leaves the suite green). Final whole-branch review
after T4, then PR + merge-if-green.