# Manage Models IA Fix Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the Manage Models loaded-state display (#46) and restructure its information architecture (#45): About sheet for app identity, live "In memory" section, timing-independent row capsule.

**Architecture:** Three small changes: a new AboutView sheet (app identity moves out of the Device Info section), a live-state "In memory" section + an onAppear snapshot refresh + debug logging in the library, and a README developer note about env-gated test propagation. The design doc (docs/superpowers/specs/2026-12-19-manage-models-ia-design.md) carries the full investigation; the data chain is proven correct — do NOT touch coordinator/install/matching internals.

**Tech Stack:** Swift 6.0 strict concurrency, SwiftUI, iOS 26.0+, Swift Testing, XcodeGen.

**Spec:** docs/superpowers/specs/2026-12-19-manage-models-ia-design.md (issues #45, #46).

## Global Constraints

- Swift 6.0 strict concurrency, iOS 26.0+. No new package dependencies.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule` — NEVER use method-level `-only-testing` filters. Full suite only, must stay green. Baseline: 260 tests / 46 suites (251 passed + 9 env-gated skips).
- New source files require `xcodegen generate` before building (Atrium.xcodeproj generated + gitignored — commit source only).
- The "In memory" section reads `ModelLoadCoordinator.shared.state` DIRECTLY in the view body (live, Observation-tracked — the picker's proven-good pattern). It must NOT read `viewModel.loadedModelID`.
- Do not modify ModelLoadCoordinator, LlamaEngine/ContextCache, or ModelRegistry internals — the chain is proven correct; the fix is display-layer only.
- Diagnostic logging is debug-level os_log with `.private` privacy on path values (container UUIDs are mildly identifying); zero behavior change.
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Every file you touch ends with a trailing newline.

## Review Focus

1. **The In-memory section's data source** — must be the coordinator state read in the body; a VM-snapshot read would reintroduce the timing bug.
2. **Eject actually frees memory** — the library's Eject calls `ModelLoadCoordinator.shared.unload()` (the proven path); the section disappears live via Observation.
3. **onAppear refresh runs on every presentation** — closing the stale-snapshot gap under any sheet lifecycle; it must not fight the onChange path (both call the same idempotent method).
4. **Log hygiene** — debug level, `.private` on paths; no info-level noise on every render.
5. **Device Info revert completeness** — no dangling AppInfo references or orphaned rows; the section guard and hardware rows untouched.
6. **About sheet values are live** — from AppInfo, never hardcoded strings.

---

### Task 1: About sheet + Device Info revert

**Files:**
- Create: `Atrium/Views/AboutView.swift`
- Modify: `Atrium/Views/ModelLibraryView.swift` (Device & App Info section ~lines 112-143; toolbar ~line 250+)

**Interfaces:**
- Consumes: `AppInfo` (Atrium/Services/AppInfo.swift — versionLine, llamaVersion, githubURL); PrivacyView's sheet structure as the pattern (NavigationStack + ScrollView/VStack + Done toolbar dismiss).
- Produces: `AboutView: View` — no parameters. ModelLibraryView gains `@State private var showAbout = false` + a toolbar `info.circle` button + `.sheet(isPresented: $showAbout) { AboutView() }`.

- [ ] **Step 1: No new unit tests** — view wiring only (repo convention: no view-body tests). The full suite must stay green at 260/46 after the change; state this in the report.

- [ ] **Step 2: Create AboutView.swift** — run `xcodegen generate` after creating. Structure: NavigationStack with a centered VStack: "Atrium" (.title2.bold()), a spacer, `AppInfo.versionLine` (caption), "llama.cpp \(AppInfo.llamaVersion)" (caption), Link("github.com/a-zona/atrium-apple", destination: AppInfo.githubURL) (caption/linked), bottom spacer; navigationTitle("About") + Done (confirmationAction, dismiss). Match the app's existing sheet idiom (PrivacyView). No hardcoded version strings.

- [ ] **Step 3: Revert the ModelLibraryView section** — rename `Section("Device & App Info")` back to `Section("Device Info")`; remove the three LabeledContent rows (App / llama.cpp / GitHub) and restore the section's original comment (device hardware snapshot informs model fit; app identity lives in AboutView, #45). Keep the CPU/GPU, Cores, RAM, Disk Free rows and the `if let info` guard untouched. Add the toolbar info button + sheet wiring per Produces.

- [ ] **Step 4: Run tests** — full suite green (260/46).

- [ ] **Step 5: Commit** — `feat: About sheet — app info moves out of Device Info (#45)`

---

### Task 2: In-memory section + onAppear refresh + diagnostics

**Files:**
- Modify: `Atrium/Views/ModelLibraryView.swift` (new section above Installed; `.onAppear` on the List)
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift` (updateLoadedModelID logging, ~line 217)

**Interfaces:**
- Consumes: `ModelLoadCoordinator.shared.state` (`.loaded(modelID:displayName:modelPath:residentBytes:)`); `Atrium.formatResidentGB` (the picker's formatting convention — ModelPickerSheet.swift uses `Atrium.formatResidentGB(resident.residentBytes)`); `viewModel.refreshLoadedState()` (existing, unit-tested); the VM's existing `logger`.
- Produces: nothing downstream.

- [ ] **Step 1: No new unit tests** — the mechanism (`refreshLoadedState`) is already covered by two tests; the section and onAppear are view wiring (repo convention). Full suite green at 260/46 required; state this in the report.

- [ ] **Step 2: Add the "In memory" section** — directly above `Section("Installed")`, gated on the coordinator state read IN THE BODY: `if case .loaded(_, let displayName, _, let residentBytes) = ModelLoadCoordinator.shared.state { Section("In memory") { ... } }`. Row: VStack(leading) { Text(displayName); Text("\(Atrium.formatResidentGB(residentBytes)) resident").font(.caption).foregroundStyle(.secondary) }, Spacer(), Button("Eject") { ModelLoadCoordinator.shared.unload() }.buttonStyle(.bordered).foregroundStyle(.red). Mirror the picker's row (ModelPickerSheet.swift ~lines 64-79) but WITHOUT a toast (the section disappearing + capsule clearing is the library's feedback).

- [ ] **Step 3: Add the timing fix** — `.onAppear { viewModel.refreshLoadedState() }` on the library's List (same modifier chain as the existing `.onChange`). Idempotent; complements onChange (which covers transitions while installed).

- [ ] **Step 4: Add the diagnostics** — in `updateLoadedModelID()`, after computing: `logger.debug("updateLoadedModelID: loadedPath=\(loadedPath ?? "nil", privacy: .private) installed=\(self.installed.count, privacy: .public) match=\(loadedModelID ?? "nil", privacy: .private)")` (adapt to the VM's existing logger; debug level only). Zero behavior change.

- [ ] **Step 5: Run tests** — full suite green (260/46).

- [ ] **Step 6: Commit** — `fix: live In-memory section + timing-independent loaded-state display (#45 #46)`

---

### Task 3: README — env-gated test propagation note

**Files:**
- Modify: `README.md` (For Developers section, testing paragraph)

**Interfaces:** none.

- [ ] **Step 1: Add the note** — after the test-command paragraph: env-gated real-model tests (`ATRIUM_TEST_MODEL`, `ATRIUM_TEST_MODEL_2`) need the variable visible to the TEST PROCESS: Xcode scheme (Product → Scheme → Edit Scheme → Test → Arguments → Environment Variables) works; `xcodebuild` CLI invocations and `xcrun simctl spawn … launchctl setenv` do NOT propagate to the simulator test host (verified 2026-12-19) — the gated tests silently skip. Set a local .gguf path and verify the gated tests RUN (not skip) before trusting a green suite.

- [ ] **Step 2: Verify** — no product files touched (`git status` shows only README.md); README ends with a trailing newline.

- [ ] **Step 3: Commit** — `docs: README — env-gated test propagation note (#46)`

---
