# Model Memory UX, Output Filtering & Model Attribution — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the RAM badge report actually-available memory, surface a helpful error when a model is too large, strip Qwen3 thinking blocks from generated output, attribute each assistant reply to the model that wrote it, and warn before selecting an oversized model.

**Architecture:** Five focused changes. (1) `DeviceInfo` gains `ramAvailable` from `os_proc_available_memory()`; the floating badge shows it instead of the misleading footprint/total ratio. (2) Output filtering moves from a per-piece band-aid to a pure function over the accumulated stream — stripping special tokens (now robust to split tokens) and whole thinking blocks. (3) `Message` gains an optional `modelName`, stamped at persist time and surfaced per-message in exports. (4) Model-load errors get memory-aware copy. (5) The model picker shows the fit grade and warns on "Not recommended."

**Tech Stack:** Swift 6 / SwiftUI / SwiftData / Swift Testing / XcodeGen.

**Spec:** none — follow-up improvements round (same pattern as the 2026-12-14 device-bugfixes plan). Decisions approved by Dmitry in chat, 2026-12-15 ("use recommendations and proceed"): badge shows available memory; think blocks stripped whole; per-message model stamping.

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency. No new package dependencies.
- `Atrium.xcodeproj/` is generated and gitignored. Run `xcodegen generate` after adding any new file. Never hand-edit `project.pbxproj`.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - The wholemodule override is a required workaround (Xcode 27.2 batch-build defect); never move it into project settings.
  - NEVER use method-level `-only-testing` filters (false-green trap). Full suite only.
- Suite baseline entering this plan: 137 tests / 36 suites, green on `main` @ f7dc951.
- SwiftData: adding an **optional** property to `Message` migrates via lightweight migration (existing rows read `nil`); no manual migration plan, no versioned schema.
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Verification claims in reports must cite the command that produced them.

## Review Focus

1. The badge must show **available** memory, not the footprint/total ratio — the misleading "RAM 0.2/8.0" must not regress. (Task 1)
2. An **unterminated** thinking block mid-stream must be fully suppressed (open tag to end) with no partial reasoning leaking. (Task 2)
3. Special tokens **split across streamed pieces** must still be stripped — the move to accumulated-text filtering must not regress the `parse_special`-era fix. (Task 2)
4. Pre-stamping messages and user messages must export cleanly; `modelName` is `nil` for them and the exporter must not crash on an old store. (Task 3)
5. Selecting a "Not recommended" model must **warn**, not silently start a load guaranteed to OOM. (Task 5)

---

### Task 1: RAM badge shows available memory

**Files:**
- Modify: `Atrium/Services/DeviceInfoService.swift` (`DeviceInfo` struct + getter)
- Modify: `Atrium/Views/FloatingBadgeView.swift` (`badgeText`)
- Test: `AtriumTests/DeviceInfoServiceTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `DeviceInfo.ramAvailable: Int64` (bytes). `ramUsed` is **removed** (its only consumer was the badge); `ramTotal` stays (the Device Info section's "RAM" row uses it). Badge text becomes `RAM <avail> GB avail`.

- [ ] **Step 1: Write the failing test** — in `AtriumTests/DeviceInfoServiceTests.swift`:
  ```swift
  @Test func deviceInfoRamAvailableIsPositive() {
      let info = DeviceInfoService().getDeviceInfo()
      #expect(info.ramAvailable > 0)
  }
  ```
- [ ] **Step 2: Run the suite to verify it fails** (compile error: `ramAvailable` undefined).
- [ ] **Step 3: Implement**
  - `DeviceInfoService.swift`: add `import os`. In `DeviceInfo`, replace `let ramUsed: Int64` with `let ramAvailable: Int64  // bytes this process may still allocate before jetsam`. Delete `getRamUsed()`; add `private func getRamAvailable() -> Int64 { os_proc_available_memory() }`; wire `ramAvailable` into `getDeviceInfo()` (keep `ramTotal`).
  - `FloatingBadgeView.swift`: `badgeText` first line becomes `var text = "RAM \(formatGB(info.ramAvailable)) GB avail"`.
  - Grep `DeviceInfo(` first; if any test constructs it directly, update for the removed `ramUsed` / added `ramAvailable`.
- [ ] **Step 4: Run the full suite** — expect PASS (138 tests).
- [ ] **Step 5: Commit** — `git add` the three files (+ any updated construction sites); message `fix: show available memory in the RAM badge (not footprint/total)`.

---

### Task 2: Strip thinking blocks + robust special-token filtering

**Files:**
- Create: `Atrium/Services/AssistantTextFilter.swift`
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (streaming loop; remove `filterSpecialTokens`)
- Test: `AtriumTests/AssistantTextFilterTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `enum AssistantTextFilter { static func filter(_ raw: String) -> String }` — strips whole thinking blocks (tags + content, including an unterminated trailing block) and the existing special-token list. `ChatViewModel` accumulates the raw stream and sets `streamingText = AssistantTextFilter.filter(rawStreamText)`.

- [ ] **Step 1: Write the failing tests** — `AtriumTests/AssistantTextFilterTests.swift`:
  - `stripsCompleteThinkBlock`: `"answer <|think>hidden reasoning<|/think> tail"` → `"answer  tail"`.
  - `stripsUnterminatedThinkBlock`: `"answer <|think>reasoning so far"` → `"answer "`.
  - `emptyThinkBlockLeavesAnswer`: `"\n\n<|think|>\n\n<|/think|>\n\nAs an AI"` → contains `"As an AI"`, contains neither tag.
  - `stripsSplitSpecialToken`: concatenating `"<|im_"` + `"start|>"` (as the stream would deliver) → `""`.
  - `plainTextUnchanged`: `"Hello world"` → `"Hello world"`.
- [ ] **Step 2: Run the suite to verify it fails** (compile error: `AssistantTextFilter` undefined).
- [ ] **Step 3: Implement** `AssistantTextFilter.filter(_:)`:
  - Think blocks: single pass toggling an `inThink` flag on the think open/close markers; copy only non-think segments; an open tag with no close suppresses to the end.
  - Special tokens: reuse the existing list (`<|im_end|>`, `<|im_start|>`, `<|eot_id|>`, `<|eot_code|>`, `</s>`, `<s>`, `<|endoftext|>`, `<|end_of_text|>`, `[INST]`, `[/INST]`, `<<SYS>>`, `<</SYS>>`) via `replacingOccurrences`.
  - **Note:** the think open/close markers are the Qwen3 thinking delimiters per the reported Qwen3.5 output. Build them in code by concatenation (e.g. `"<|" + "think|>"`) so the literal special-token form is never a contiguous string, and confirm the exact delimiters against a real capture; extend the pair list if a model variant differs.
  - `ChatViewModel`: add `private var rawStreamText = ""`; reset it alongside `streamingText` in `send()`/`retryLast()`; in the loop `rawStreamText += token` then `streamingText = AssistantTextFilter.filter(rawStreamText)`; delete `filterSpecialTokens`. Keep `pieceCount` counting raw engine pieces.
- [ ] **Step 4: Run the full suite** — expect PASS. The existing `specialTokensAreFilteredFromOutput` test must stay green.
- [ ] **Step 5: Commit** — new filter file + ChatViewModel + tests (run `xcodegen generate` for the new file); message `feat: strip Qwen3 thinking blocks and harden output token filtering`.

---

### Task 3: Per-message model attribution

**Files:**
- Modify: `Atrium/Domain/Message.swift` (add `modelName`)
- Modify: `Atrium/Services/ChatRepository.swift` (`appendMessage`)
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (`persistAssistantResponse`)
- Modify: `Atrium/Services/ChatExporter.swift` (`ExportedMessage`)
- Test: `AtriumTests/ChatExporterTests.swift` (+ repository/message test as fits)

**Interfaces:**
- Consumes: nothing.
- Produces: `Message.modelName: String?`; `ChatRepository.appendMessage(role:content:to:in:modelName:)` (default `nil`); `ChatExporter.ExportedMessage.model: String?`.

- [ ] **Step 1: Write the failing tests**
  - Exporter: an assistant message stamped `"Model X"` exports with `model == "Model X"`; a user message exports `model == nil`; an unstamped (legacy) message exports `model == nil` without crashing.
  - Repository: `appendMessage(role: .assistant, ..., modelName: "Model X")` persists `message.modelName == "Model X"`; default call leaves it `nil`.
- [ ] **Step 2: Run the suite to verify it fails.**
- [ ] **Step 3: Implement**
  - `Message.swift`: add `var modelName: String?` (optional → lightweight migration).
  - `ChatRepository.appendMessage`: add `modelName: String? = nil`; set it on the new `Message`.
  - `ChatViewModel.persistAssistantResponse`: pass `modelName: engine is MockLanguageModelEngine ? nil : engine.displayName` (mirror the export guard so the mock placeholder is never stamped).
  - `ChatExporter.ExportedMessage`: add `let model: String?`; map `message.modelName`. Keep the existing top-level `ExportedChat.model` (current model) for context.
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — message `feat: attribute each assistant reply to its model in exports`.

---

### Task 4: Memory-aware model-load error

**Files:**
- Modify: `Atrium/Engine/LlamaContext.swift` (`LlamaEngineError` descriptions)
- Test: `AtriumTests/LlamaEngineTests.swift` (or the existing error-description test)

**Interfaces:**
- Consumes: nothing.
- Produces: friendlier `errorDescription` for model-load / context-init failures.

- [ ] **Step 1: Write/extend the failing test** — assert the context-init error description mentions memory or size (contains "memory" or a smaller/larger hint).
- [ ] **Step 2: Run to verify it fails.**
- [ ] **Step 3: Implement** — update `errorDescription` for `contextInitFailed` (and `modelLoadFailed` if it fits) to e.g. `"Couldn't load this model — it may be too large for the memory available to Atrium. Try a smaller quantization (e.g. Q3 or lower)."` Keep it a hint, not a certainty.
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — message `fix: clearer error when a model fails to load (memory hint)`.

---

### Task 5: Warn when selecting an oversized model

**Files:**
- Modify: `Atrium/Views/ModelPickerSheet.swift`
- Test: manual/device (SwiftUI sheet interaction; no easy unit test) — note in report.

**Interfaces:**
- Consumes: `FitGrader.grade(fileSizeBytes:profile:)`, `DeviceProfileProvider.current()`, `InstalledModel.sizeBytes`.
- Produces: fit-aware picker rows + a confirmation when a "Not recommended" model is chosen.

- [ ] **Step 1: Implement** — for each installed model compute `FitGrader.grade(fileSizeBytes: model.sizeBytes, profile: DeviceProfileProvider.current())`. Show a warning indicator/subtitle for `.notRecommended` (optionally `.usable`). On selecting a `.notRecommended` model, present a confirmation alert ("This model may not run — it exceeds the memory available to Atrium. Select anyway?") before writing `modelID`.
- [ ] **Step 2: Build + run the full suite** — expect PASS (no test regressions; UI change).
- [ ] **Step 3: Commit** — message `feat: warn before selecting a model that doesn't fit`.