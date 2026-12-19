# Manage Models IA Fix — Design (phase-10)

Status: proposed to Dmitry 2026-12-19 (design decisions for the two features pre-approved via conversation; bug-fix approach stated as my call with reasoning — correctable).
Issues: follow-ups from the #36 device pass + UX review. Tracked as a GitHub issue per the phase process.

## Intent

Three related complaints about the model-management UI, one root theme — **residency and app identity are surfaced through fragile or misplaced channels**:

1. App info (version, llama.cpp version, GitHub link) is mixed with hardware resources in Manage Models — confusing; hardware belongs there (it informs fit), app identity does not. **Decision (Dmitry): dedicated About sheet.**
2. Manage Models doesn't show what's loaded in memory, while the chat picker does. **Decision (Dmitry): mirror the picker's "In memory" section.**
3. **Bug (runtime, on device):** the Installed row's "Loaded" capsule never appeared even though the picker's "In memory" section showed the resident model and generation worked — on the latest main build, opened from the chat area.

## Investigation findings (bug #3)

Phase 1–2 of systematic debugging, complete:

- **The data chain is proven correct.** Every link verified statically (install stores `engine.modelURL.path`; `loadedPath` getter; VM match reconstructs `modelsDirectory + localPath` from the same `registry.json`; both registries built from `ModelRegistry.defaultDirectory`; all three download paths share the destination convention; no invalidation callers fire in the load→generate→open-library flow; no lifecycle hooks) — then **proven dynamically**: the never-executed discriminating test (`refreshLoadedStatePicksUpLoadedModelID`) was un-gated locally with a real 105MB SmolLM2-135M GGUF (downloaded from HF, sha256-verified against the catalog entry) and **PASSES** against a real coordinator load. The VM chain works.
- **Test-infrastructure finding:** the repo's `ATRIUM_TEST_MODEL` convention silently no-ops for `xcodebuild` simulator CLI runs — the env var does not reach the test host process, and `simctl spawn … launchctl setenv` does not either (verified: `launchctl getenv` shows the value; the test still skips). This is why the discriminating test never ran locally and the bug reached production review. (Xcode GUI scheme env vars are the working path; the README dev section will document this.)
- **Remaining hypotheses for the device symptom** (the chain being proven good moves the fault to timing or observation):
  - **H1 (leading): presentation-timing gap.** The row capsule reads `viewModel.loadedModelID` — a snapshot derived at VM *construction* (sheet presentation) and refreshed only by `.onChange(of: coordinator.state)` *while the view is installed*. If the VM was constructed before the load finished (e.g., Manage Models opened during/before a download, or SwiftUI reusing sheet content across presentations) and the transitions happened while the view wasn't installed, the snapshot stays nil forever. The picker is immune because its "In memory" section reads the live `@Observable` coordinator state in its body.
  - **H2: the library was checked while nothing was resident.** (Notably, the chat's ellipsis menu has no "Manage Models…" item — the reported entry point doesn't exist as described, so the session sequence is uncertain. If so, there is no bug to fix — but the display is still timing-fragile, and H1's fix is correct regardless.)
- **Safety note:** the delete flow (`isModelLoaded` at ModelLibraryViewModel.swift:186) reads `loadedModelPath` *live*, not the snapshot — a stale snapshot cannot strand a loaded context. The defect class is display-only.

## Ruling (my call, correctable)

Fix the **defect class**, not a guessed instance: make the library's residency display construction-timing-independent, and add debug logging so a recurrence is pinned by evidence in one device round. Rationale: the fix is correct under H1 *and* harmless under H2; a diagnostics-first round-trip costs a device cycle for a display-only issue whose robust fix is already user-requested (the "In memory" section reads the proven-good live state source). Cost if wrong: if the true mechanism was something else, the logging names it on the next occurrence.

## Design

### 1. About sheet (feature, approved)

- New `AboutView` sheet: app name + icon-less header, `AppInfo.versionLine` (app version + build), `AppInfo.llamaVersion` (llama.cpp), GitHub `Link`, and the device line is NOT duplicated (it stays in Device Info where it informs fit).
- Entry: `info.circle` toolbar button in ModelLibraryView → sheet.
- ModelLibraryView's "Device & App Info" section reverts to **"Device Info"** (hardware rows only); the three app rows move to AboutView. `AppInfo` service untouched.

### 2. "In memory" section in Manage Models (feature, approved)

- New first-class section placed directly above "Installed", visible only when `ModelLoadCoordinator.shared.state` is `.loaded` (read **directly in the view body** — live, Observation-tracked, same source as the picker; NOT the VM snapshot): resident `displayName`, `formatResidentGB(residentBytes) + " resident"` subtitle, trailing **Eject** button (bordered, red) calling `ModelLoadCoordinator.shared.unload()`. No toast in the library — the section disappearing plus the capsule clearing is the feedback (the picker's toast lives in the chat scope).
- The per-row "Loaded" capsule + Unload menu item stay as secondary indicators, now fed by a timing-independent snapshot (below).

### 3. Badge timing fix + diagnostics (bug fix)

- `.onAppear { viewModel.refreshLoadedState() }` on the library's List — re-derives the snapshot on EVERY presentation, closing the H1 gap under any SwiftUI sheet lifecycle semantics (fresh or cached content). One line; `refreshLoadedState()` is already unit-tested.
- Debug-level os_log in `updateLoadedModelID()`: the observed `loadedPath` (privacy: .private), installed count, and the resulting `loadedModelID` — if the symptom ever recurs, Console output discriminates "nothing resident" (loadedPath nil) from "path mismatch" (loadedPath set, no match) in one round. Zero behavior change.

### 4. README dev-section note (hygiene)

One paragraph in "For Developers": env-gated real-model tests need `ATRIUM_TEST_MODEL` visible to the *test process* — Xcode scheme (Test → Arguments → Environment Variables) works; `xcodebuild` CLI and `simctl launchctl setenv` do not propagate to the simulator test host (verified 2026-12-19). Prevents the next contributor from trusting a silently-skipped gate.

## Non-goals

- No change to the picker (its In-memory section works — proven on device).
- No change to `loadedModelPath`/install/matching internals (proven correct).
- No UI-test target (repo convention: no view-body tests; the fix's testable surface — `refreshLoadedState` — is already covered).
- The env-gated tests stay env-gated (the fix is documentation, not re-plumbing).

## Testing

- Suite stays green (baseline 260/46). No new unit tests are required for view wiring (repo convention); `refreshLoadedState` (the mechanism the onAppear fix calls) is already covered by two tests, one of which now has a proven-real-load companion. The full suite is re-run on the merge head per the phase process.
- Device pass addition: "Manage Models shows the In memory section while a model is resident; Eject clears it live; the Installed row capsule appears for the resident model (and if it ever doesn't, the debug log names the side that failed)."
