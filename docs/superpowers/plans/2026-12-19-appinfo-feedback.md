# App Info & Richer Feedback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Surface app identity (version, llama.cpp version, GitHub link) in Manage Models, and make in-app feedback capture chat errors, the resolved model, and memory utilization automatically.

**Architecture:** A small pure `AppInfo` service wraps bundle/version/llama facts; ModelLibraryView's existing Device Info section gains rows. Feedback gains an optional `FeedbackContext` value built at the presentation site (ChatDetailView) and merged into the existing pure `FeedbackReporter` composition. No new navigation, no dependencies, local-first design from #26 unchanged.

**Tech Stack:** Swift 6.0 strict concurrency, SwiftUI, iOS 26.0+, Swift Testing, vendored llama.xcframework (`llama_version()`), XcodeGen.

**Spec:** docs/superpowers/specs/2026-12-18-model-state-ux-design.md is NOT the spec for this plan; the requirements are GitHub issues #38 and #40 (phase-7 batch). This plan is its own argument.

## Global Constraints

- Swift 6.0 strict concurrency, iOS 26.0+. No new package dependencies.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule` — NEVER use method-level `-only-testing` filters. Full suite only, must stay green. Baseline: 248 tests / 45 suites (239 passed + 9 env-gated skips).
- New source files require `xcodegen generate` before building (Atrium.xcodeproj is generated and gitignored — commit source only, never the pbxproj).
- App info values come from live sources (Bundle, `llama_version()`), never hardcoded strings.
- The feedback flow keeps its #26 design: no GitHub credentials in-app; the user reviews and submits the pre-filled issue in the browser.
- The pre-filled body must stay within the existing URL-length caps (`titleCap`/`descriptionCap` logic in FeedbackReporter).
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Every file you create or touch must end with a trailing newline.

## Review Focus

The five failure modes most likely to bite a user, with the test that pins each:
1. **Feedback opened with no chat error must not gain an empty "Error:" section** — pinned in Task 2's composition tests (absent-error case).
2. **A very long chat error must not blow the URL cap / truncate the user's own description away** — pinned in Task 2 (error text capped before composition; description cap behavior unchanged).
3. **llama version read must not crash or return empty on simulator/device** — pinned in Task 1 (non-empty assertion, unconditional test).
4. **Feedback from a mock chat must show the mock line, not a stale real model** — pinned in Task 2 (context built from the resolved engine at presentation time).
5. **Adding rows to Device Info must not break the section when deviceInfo is nil** (simulator edge) — pinned by Task 1's view guard unchanged + composition tests for the row values.

---

### Task 1: AppInfo service + Device & App Info section

**Files:**
- Create: `Atrium/Services/AppInfo.swift`
- Modify: `Atrium/Views/ModelLibraryView.swift` (Device Info section, ~lines 111-131)
- Test: `AtriumTests/AppInfoTests.swift` (new)

**Interfaces:**
- Consumes: vendored llama `llama_version()` (declared in `Vendors/llama.xcframework/*/llama.framework/Headers/llama.h` — follow the existing llama import/link pattern used by `Atrium/Engine/LlamaContext.swift`; if LlamaContext uses a module import, use the same).
- Produces (Task 2 and views consume): `enum AppInfo` with `static var appVersion: String` (CFBundleShortVersionString, "?" fallback), `static var buildNumber: String` (CFBundleVersion, "?" fallback), `static var llamaVersion: String` (llama_version() CString, "unknown" fallback on nil/empty), `static var versionLine: String` ("1.0 (build 1)" shape — pure formatting of the two bundle values, unit-testable via an injectable-pure inner function `static func versionLine(short: String, build: String) -> String`), `static var githubURL: URL` (https://github.com/a-zona/atrium-apple).

- [ ] **Step 1: Write the failing tests** — `AtriumTests/AppInfoTests.swift`:
  - `appVersionMatchesBundle` — AppInfo.appVersion equals Bundle.main's CFBundleShortVersionString (non-empty; the app bundle always has it).
  - `llamaVersionIsNonEmpty` — `AppInfo.llamaVersion` is non-empty and != "unknown" (llama_version() is a static C function; works with no model loaded, on simulator too — unconditional test).
  - `versionLineFormatsShortAndBuild` — `versionLine(short: "1.0", build: "1") == "1.0 (build 1)"`; empty build → just short.
  - `githubURLIsRepo` — exact URL match.

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error "cannot find 'AppInfo' in scope".

- [ ] **Step 3: Implement `Atrium/Services/AppInfo.swift`** per the Produces block. `llamaVersion` must be safe under strict concurrency (llama_version() is a pure C getter — no state); run `xcodegen generate` after creating the file.

- [ ] **Step 4: Extend the ModelLibraryView "Device Info" section** — rename the section title to "Device & App Info" and append three rows inside the existing `if let info = viewModel.deviceInfo` block: `LabeledContent("App") { Text(AppInfo.versionLine) }`, `LabeledContent("llama.cpp") { Text(AppInfo.llamaVersion) }`, and `LabeledContent("GitHub") { Link("atrium-apple", destination: AppInfo.githubURL) }`. Keep the existing CPU/GPU/Cores/RAM/Disk rows unchanged. Update the section's comment to mention app info (#40). If deviceInfo is nil the whole section hides — acceptable (pre-existing guard), do not restructure it.

- [ ] **Step 5: Run tests to verify they pass** — full suite green (baseline 248/45 + 4 new AppInfo tests).

- [ ] **Step 6: Commit** — `feat: app info surface — version, llama.cpp version, GitHub link (#40)`

---

### Task 2: Feedback context — chat errors, model, memory utilization

**Files:**
- Modify: `Atrium/Services/FeedbackReporter.swift` (add `FeedbackContext`; extend `composeBody`)
- Modify: `Atrium/Views/FeedbackView.swift` (init takes context; deviceInfoLine gains model + memory lines)
- Modify: `Atrium/Views/ChatDetailView.swift` (build context at the FeedbackView presentation site, ~line 386; scope has `vm` with `lastError` and the resolved engine)
- Test: `AtriumTests/FeedbackReporterTests.swift` (extend — check existing file name first; extend whatever file currently tests FeedbackReporter, else create)

**Interfaces:**
- Consumes: `DeviceInfo` from `Atrium/Services/DeviceInfoService.swift` (systemRamUsed, ramAvailable); `ChatViewModel.lastError`; the resolved engine's `displayName` (ChatDetailView already resolves the engine for the chip/picker wiring from Task 5/6 of the model-state branch).
- Produces: `struct FeedbackContext: Sendable, Equatable` with `var errorText: String?`, `var modelLine: String?`, `var memoryLine: String?` and `static var empty`; `FeedbackContext.make(errorText:modelDisplayName:deviceInfo:)` — pure factory formatting the memory line ("Memory: X.X GB used · Y.Y GB available to app" from systemRamUsed/ramAvailable bytes, decimal GB like the existing Device Info rows); `FeedbackReporter.composeBody` gains a `context: FeedbackContext = .empty` parameter (default keeps existing call sites compiling).

- [ ] **Step 1: Write the failing tests** — extend the FeedbackReporter test file:
  - `composeBodyIncludesErrorSectionWhenPresent` — body contains "**Error:**" and the exact error text when context.errorText set; absent when nil (no empty section).
  - `composeBodyErrorCapped` — a 10,000-char error is truncated (cap the error text at 1,000 chars with a trailing "…" marker in the factory or composer — pick one place, test it) and the user's description survives untruncated below the cap.
  - `composeBodyIncludesModelAndMemoryLines` — model and memory lines appear when set; error section appears BEFORE the description (maintainers see it first).
  - `feedbackContextMemoryLineFormatting` — `make(...)` with fixture bytes produces the exact "Memory: …" string (pure formatting test).
  - Existing FeedbackReporter tests keep passing (default `.empty` context = byte-identical bodies to today).

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile errors on FeedbackContext.

- [ ] **Step 3: Implement** — `FeedbackContext` + factory in FeedbackReporter.swift; extend `composeBody` (error section first, then Type/Summary, description, then the device/model/memory context block, then the screenshot hint — keep the existing ordering of everything already there, inserting the new lines around it); `FeedbackView` init gains `let context: FeedbackContext = .empty` and merges `context.modelLine`/`context.memoryLine` into the device info line area (the static `deviceInfoLine()` becomes instance-aware or takes the context — keep CPU·iOS·version as-is); ChatDetailView builds the context at presentation: `errorText: vm.lastError`, `modelLine` from the resolved engine's displayName (nil for mock → the existing mock label convention from the chip/picker wiring), `memoryLine` from a fresh `DeviceInfoService().getDeviceInfo()` at presentation time.

- [ ] **Step 4: Run tests to verify they pass** — full suite green; record final counts vs the 248/45 baseline.

- [ ] **Step 5: Commit** — `feat: feedback captures chat errors, model, and memory utilization (#38)`

---