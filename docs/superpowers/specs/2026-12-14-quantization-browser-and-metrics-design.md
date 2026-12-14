# Quantization Browser & Live Metrics — Design

Date: 2026-12-14 · Status: approved in chat (Dmitry, 2026-12-14)
Plan: `docs/superpowers/plans/2026-12-14-quantization-browser-and-metrics.md`

## Intent & why

Manual device testing after the UX search/monitor plan surfaced four gaps:

1. HuggingFace search results are dead ends — tapping one does nothing.
2. Quantization choice is opaque: nothing shows which GGUF variants a repo
   offers or which one the device can run.
3. The floating RAM badge covers the detail view's `(...)` toolbar menu
   (`ellipsis.circle` at `.topBarTrailing`, ChatDetailView.swift).
4. The resource monitor is a static RAM snapshot; nothing live during chat.

This round makes search actionable (browse quantizations → see what fits →
download), informative (capability badges), and the monitor live (CPU, context
usage, token speed).

## Goals

1. Tapping a search result opens a **quantization browser**: every GGUF file
   in the repo, with size, a fit badge, and a per-file download button.
2. Search rows show **capability badges** (pipeline tag + notable tags).
3. The floating badge no longer covers toolbar buttons and shows **RAM + CPU
   utilization**.
4. **Generation stats** (context used / max, tokens/sec) appear above the
   composer during and after generation.

## Non-goals

- **GPU utilization** — iOS has no public API for it; stated to the user and
  explicitly out.
- Cross-repo quantization aggregation (search already lists repos separately;
  quantizer repos like `bartowski/*` appear as their own results).
- Downloading non-GGUF files (safetensors etc.) — the browser filters to
  `.gguf` and hints otherwise.
- Draggable badge (fixed reposition; revisit only if device verification shows
  the offset is fragile).
- Per-process CPU (system-wide only).

## Anti-goals

- No analytics or telemetry (local-first promise); HF metadata is fetched
  on demand only.
- No new package dependencies.
- No always-on sampling beyond the existing 5s badge tick.

## Constraints

- iOS 26.0+, Swift 6.0 strict concurrency, iPhone + iPad (project.yml).
- All network code unit-testable without network: injectable `URLSession`,
  following the `MockHuggingFaceURLProtocol` pattern in
  `AtriumTests/HuggingFaceSearchClientTests.swift`.
- `Atrium.xcodeproj/` is **generated** (XcodeGen, gitignored): after adding
  files run `xcodegen generate`; never hand-edit the pbxproj.
- `LanguageModelEngine` is the only engine contract `ChatViewModel` sees —
  stats must flow through it; `MockLanguageModelEngine` stays unchanged.

## Approaches considered

### Quantization file source
- **A (chosen): per-repo tree endpoint** `GET /api/models/{repoID}/tree/{revision}`
  — verified live: returns `path` + `size` (with `lfs` detail) for every file.
- B: model-info endpoint `siblings` — verified live: filenames only, **no
  sizes**. Rejected.
- C: scrape the model card / README for quantization tables — fragile,
  unstructured. Rejected.

### Fit grading for arbitrary files
- **A (chosen): reuse `FitGrader` thresholds** with a nominal KV allowance
  (512 MB ≈ 4K-context KV for the 7–9B class that dominates on-device). One
  grading language across catalog and search; same *Runs great / Usable /
  Not recommended* badges.
- B: size-only heuristic — invents a second, inconsistent grading system.
  Rejected.

### Stats placement
- **A (chosen): device stats in the floating badge; generation stats above
  the composer.** Context usage and tok/s are chat-scoped; the badge is
  app-wide. The user offered "or some of these above the prompt text box" —
  this split honors that.
- B: everything in the badge — grows the capsule until it covers more UI.
  Rejected.

### Exposing engine stats
- **A (chosen): protocol method `contextUsage() async -> ContextUsage?` with
  a default-`nil` extension.** The mock engine and any future engine get the
  default for free; `LlamaEngine` queries its cached context **without ever
  force-loading a model** for stats.
- B: downcast `engine as? LlamaEngine` in the view model — breaks the seam
  spec §3.1 exists to protect. Rejected.

## Design decisions (pinned)

1. **Browser opens as a push** destination in the model library's existing
   `NavigationStack` (the library is itself a sheet; push keeps the sheet
   alive and gives a native back gesture).
2. **GGUF filter**: path suffix `.gguf` (case-insensitive); rows sorted by
   size ascending — smallest-first reads as "easiest to run first".
3. **Quantization label**: extracted from the filename (`Q4_K_M`, `IQ2_M`,
   `UD-Q4_K_XL`, `F16`, `F32`, `BF16` patterns, case preserved as matched);
   fallback = filename stem.
4. **Fit for a file**: `required = fileSize + runtimeOverheadBytes (250 MB) +
   nominalKVBytes (512 MB)`, same 45% / 75% thresholds as the catalog.
5. **Download reuses the BYO pipeline shape**: no SHA-256 (arbitrary repos),
   `source: "huggingface"`, `contextLength: 4096`, destination
   `modelsRoot/<id>/<filename>`, id = `hf-<repoID slashes→dash>-<filename
   slashes→dash>`, display name = `<quantization label> · <repoID>`. Progress,
   cancel, and the Installed list all come for free.
6. **Capability badges**: humanized pipeline tag (small dictionary:
   text-generation → "Text generation", image-text-to-text → "Multimodal",
   automatic-speech-recognition → "Speech-to-text", text-to-image → "Image
   generation"; else humanize) + up to 2 whitelist chips derived from tags
   (GGUF, Vision, Audio, Tools); deduped, max 3 total, pipeline first.
7. **Badge reposition**: top padding 8 → 52 pt (44 pt toolbar + 8 pt gap),
   keeping the top-right placement the user referenced; verify on iPhone and
   iPad during the device pass. Draggable is the fallback if the offset proves
   fragile.
8. **CPU utilization**: system-wide via `host_processor_info` deltas at the
   badge's 5s tick; first sample returns nil → badge shows RAM only. Pure
   delta math is unit-tested; the host call sits behind an injectable provider.
9. **tok/s**: yielded engine pieces ÷ wall time (ContinuousClock), published
   at most every 0.5s during generation, final value persisted until the next
   generation. Zero-piece generation → nil (no division, no nonsense number).
10. **Context usage**: `LlamaContext` exposes its current token occupancy and
    `nCtx`; `LlamaEngine.contextUsage()` returns nil when no model is loaded
    (never loads one for stats). The strip shows it only when available.
11. **Stats strip**: first row of the bottom `safeAreaInset` in
    ChatDetailView, above the composer; visible while generating or when a
    speed/context value exists (persists after completion, resets when the
    chat/model changes — the view model is recreated by the `.id()` identity).

## What's left to the builder

- Exact `nCur` semantics inside `LlamaContext`'s decode loop (verify it is
  live-updated during generation; if not, update it there).
- Regex details for quantization labels beyond the pinned pattern families.
- Chip visual styling (caption2 capsule, consistent with existing badges).
- Error/retry copy for the repo-files fetch.

## Verification

- Unit: full suite green via the XcodeGen-generated project
  (`SWIFT_COMPILATION_MODE=wholemodule` override, see plan Global Constraints).
- Manual (user's device pass): tap a result → browser lists quantizations with
  fit badges → download lands in Installed; badge sits below the toolbar on
  iPhone and iPad; strip shows context + tok/s during generation; CPU % moves.