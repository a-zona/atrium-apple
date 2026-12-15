# Chat & Model UX Improvements — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show used/total memory in the floating badge, let users copy or re-send any message, add a core set of slash commands (`/help` `/status` `/clear` `/retry` `/copy`), and expose per-model advanced parameters (temperature, max tokens, context length) that reload the model on change.

**Architecture:** Six focused changes. (1) `DeviceInfo` re-gains `ramUsed` (process `phys_footprint`); the badge shows `used/total`. (2) `MessageBubble` gains a long-press context menu — Copy everywhere, "Send again" on user turns via a new `ChatViewModel.resend`. (3) A pure `SlashCommand` parser. (4) `ChatViewModel.send` intercepts recognized commands and dispatches handlers; results surface through view-model state presented by `ChatDetailView`. (5) `InstalledModel` gains optional `temperature`/`maxTokens`; `EngineProvider` feeds them to `LlamaEngine`, which now uses its own temperature; a context-cache reset enables reload. (6) A `ModelParametersSheet` edits the current model's params, persists them, and rebuilds the chat's view model so the new engine takes effect.

**Tech Stack:** Swift 6 / SwiftUI / SwiftData / Swift Testing / XcodeGen / vendored llama.cpp.

**Spec:** none — follow-up improvements round (same pattern as the 2026-12-15 round). Decisions approved by Dmitry in chat, 2026-12-16: core slash commands now with `/compact` as a fast follow; core params only (temp/max-tokens/context-length); params stored **per-model**; retry = **re-send as a new message** (non-destructive).

**Out of scope (explicit follow-ups):** `/compact` (history summarization — needs engine work); extended samplers (top-p/top-k/min-p/seed — not wired in the sampler chain); badge tap-through to a device-info detail view.

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency. No new package dependencies.
- `Atrium.xcodeproj/` is generated and gitignored. Run `xcodegen generate` after adding any new file. Never hand-edit `project.pbxproj`.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - The wholemodule override is a required workaround (Xcode 27.2 batch-build defect); never move it into project settings.
  - NEVER use method-level `-only-testing` filters (false-green trap). Full suite only.
- Suite baseline entering this plan: **149 tests / 37 suites**, green on `main` @ 5e207d5.
- SwiftData: adding an **optional** property migrates via lightweight migration; `InstalledModel` is Codable JSON — new **optional** fields decode to `nil` for existing `registry.json` entries (no migration code).
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Verification claims in reports must cite the command that produced them.
- The editing tooling strips contiguous special-token marker strings on write. Where a marker must appear in source, build it from single characters or Unicode scalars (see `AssistantTextFilter.swift` / `AssistantTextFilterTests.swift` for the established pattern).

## Review Focus

1. The badge's "used" figure must stay sane on the simulator and with no model loaded (small footprint) — never `used > total`, never a nonsense value. (Task 1)
2. "Send again" must append a fresh user turn without duplicating or corrupting history; Copy must work for both roles; the context menu must not break scrolling or text selection. (Task 2)
3. A message that legitimately begins with `/` but is **not** a command (e.g. a path like `/usr/bin`, or a typo) must still reach the model — only exact command matches are intercepted. An unknown command must never silently vanish, and command output must never be persisted or sent to the model as if the user said it. (Tasks 3–4)
4. Per-model params must survive app restarts; an old `registry.json` without the new fields must decode; changing **context length** must actually reload the model (stale cached context must not be reused). (Task 5)
5. Changing params (or the cache reset) while a generation is in flight must not crash or interleave output — the `GenerationGate` / `ContextCache` invariants must hold. (Task 5)

---

### Task 1: RAM badge shows used/total

**Files:**
- Modify: `Atrium/Services/DeviceInfoService.swift` (`DeviceInfo` + getter)
- Modify: `Atrium/Views/FloatingBadgeView.swift` (`badgeText`)
- Test: `AtriumTests/DeviceInfoServiceTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `DeviceInfo.ramUsed: Int64` (bytes, process `phys_footprint`). `ramAvailable` and `ramTotal` stay. Badge text becomes `RAM <used>/<total> GB` (CPU suffix unchanged).

**Note:** headroom (`ramAvailable`) leaves the badge but is NOT lost — fit grading reads a separate `DeviceProfile.availableRAMBytes` (`DeviceProfileProvider`), and the Model Library still shows `DeviceInfo`. This task only changes what the badge renders.

- [ ] **Step 1: Write the failing test** — in `AtriumTests/DeviceInfoServiceTests.swift`:
  ```swift
  @Test func deviceInfoRamUsedIsSane() {
      let info = DeviceInfoService().getDeviceInfo()
      #expect(info.ramUsed >= 0)
      #expect(info.ramUsed <= info.ramTotal, "Footprint cannot exceed physical RAM")
  }
  ```
- [ ] **Step 2: Run the suite to verify it fails** (compile error: `ramUsed` undefined).
- [ ] **Step 3: Implement**
  - `DeviceInfoService.swift`: in `DeviceInfo`, add `let ramUsed: Int64  // bytes` next to `ramTotal`/`ramAvailable`. Wire `let ramUsed = getRamUsed()` into `getDeviceInfo()`. Add the proven `phys_footprint` getter (recovered from git history `7bded7b^`):
    ```swift
    private func getRamUsed() -> Int64 {
        var taskInfo = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &taskInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Int64(taskInfo.phys_footprint)
    }
    ```
    (`Darwin` is already imported. If `mach_task_self_` fails to resolve in this SDK, use `mach_task_self()`.)
  - `FloatingBadgeView.swift`: `badgeText` first line becomes `var text = "RAM \(formatGB(info.ramUsed))/\(formatGB(info.ramTotal)) GB"`. Keep the `· CPU …%` suffix.
  - Grep for other `DeviceInfo(` constructions / `ramAvailable` badge consumers; update any that break. (`ModelLibraryViewModel` reads `DeviceInfo` but does not construct it — verify.)
- [ ] **Step 4: Run the full suite** — expect PASS. Existing `getDeviceInfoReturnsValues` / `deviceInfoRamAvailableIsSane` stay green (they don't assert the absence of `ramUsed`).
- [ ] **Step 5: Commit** — `git add` the three files (+ any updated construction sites); message `feat: show used/total memory in the RAM badge`.

---

### Task 2: Copy and re-send messages

**Files:**
- Modify: `Atrium/Views/MessageBubble.swift` (context menu)
- Modify: `Atrium/Views/ChatDetailView.swift` (`ChatTranscriptView` — wire menu actions)
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (`resend`)
- Test: `AtriumTests/ChatViewModelRetryTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `ChatViewModel.resend(_ text: String) async` — appends `text` as a new user message and generates (same guards as `send()`: non-empty, not already generating). `MessageBubble` exposes Copy + (user role only) Send-again through closures supplied by the transcript.

- [ ] **Step 1: Write the failing test** — in `AtriumTests/ChatViewModelRetryTests.swift` (mirror the container/vm setup used there):
  ```swift
  @Test func resendAppendsUserMessageAndGenerates() async throws {
      // seed a chat with one user + one assistant message via MockLanguageModelEngine
      // then: await vm.resend("first prompt")
      // expect: a NEW user message equal to "first prompt" appended (history grew by 2:
      //         user + assistant), and the original messages untouched.
  }
  ```
  Assert exact message count + roles + content order via `vm.messages` (sorted by `createdAt`).
- [ ] **Step 2: Run the suite to verify it fails** (`resend` undefined).
- [ ] **Step 3: Implement**
  - `ChatViewModel`: extract the append-and-generate body of `send()` (after the draft guard) into `private func submit(_ text: String) async`; make `send()` call `submit(trimmedDraft)`. Add `func resend(_ text: String) async { guard !isGenerating else { return }; let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }; await submit(t) }`. `resend` does NOT run slash-command parsing (it re-sends a message the user already sent).
  - `MessageBubble`: add an optional `contextMenu` via two closures — `onCopy: (() -> Void)?` and `onResend: (() -> Void)?`. Render `.contextMenu { if let onCopy { Button("Copy", action: onCopy) }; if let onResend { Button("Send again", action: onResend) } }` on the bubble's `Text`. Keep the layout identical otherwise.
  - `ChatTranscriptView`: in the `ForEach(vm.messages)`, pass `onCopy: { UIPasteboard.general.string = message.content }` and, for `message.role == .user` only, `onResend: { Task { await vm.resend(message.content) } }`. (`UIKit` is already imported in ChatDetailView.swift.)
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — message `feat: copy and re-send messages from the transcript`.

---

### Task 3: SlashCommand parsing (pure)

**Files:**
- Create: `Atrium/Engine/SlashCommand.swift`
- Test: `AtriumTests/SlashCommandTests.swift` (new file → run `xcodegen generate`)

**Interfaces:**
- Consumes: nothing.
- Produces: `enum SlashCommand: String, CaseIterable, Sendable { case help, status, clear, retry, copy }` with `var invocation: String` (`"/" + rawValue`), `var summary: String` (one line for `/help`), and `static func parse(_ text: String) -> SlashCommand?`.

**Parsing rule (pins Review Focus 3):** split `text` on whitespace; take the first token; it must start with `/`; strip the `/`, lowercase, and match a case exactly. Anything else — ordinary text, unknown `/foo`, a path like `/usr/bin` — returns `nil` so the message is sent to the model. Trailing arguments are accepted and ignored (e.g. `/status now` → `.status`).

- [ ] **Step 1: Write the failing tests** — `AtriumTests/SlashCommandTests.swift`:
  ```swift
  @Test func parsesExactCommands() {
      #expect(SlashCommand.parse("/help") == .help)
      #expect(SlashCommand.parse("/status") == .status)
      #expect(SlashCommand.parse("/clear") == .clear)
      #expect(SlashCommand.parse("/retry") == .retry)
      #expect(SlashCommand.parse("/copy") == .copy)
  }
  @Test func parsesCaseInsensitivelyAndIgnoresArgs() {
      #expect(SlashCommand.parse("/STATUS") == .status)
      #expect(SlashCommand.parse("/status now") == .status)
  }
  @Test func nonCommandsReturnNil() {
      #expect(SlashCommand.parse("hello") == nil)
      #expect(SlashCommand.parse("/usr/bin") == nil)   // a path, not a command
      #expect(SlashCommand.parse("/stats") == nil)      // typo → reaches the model
      #expect(SlashCommand.parse("") == nil)
      #expect(SlashCommand.parse("status") == nil)      // no slash
  }
  @Test func everyCommandHasAnInvocationAndSummary() {
      for command in SlashCommand.allCases {
          #expect(command.invocation == "/" + command.rawValue)
          #expect(!command.summary.isEmpty)
      }
  }
  ```
- [ ] **Step 2: Run the suite to verify it fails** (compile error: `SlashCommand` undefined).
- [ ] **Step 3: Implement** `SlashCommand.swift` per the rule above. `summary` copy (one line each), e.g. help: "List available commands"; status: "Show model, context usage, and memory"; clear: "Delete all messages in this chat"; retry: "Re-run the last prompt"; copy: "Copy the last assistant reply".
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — new file (+ `xcodegen generate`); message `feat: add SlashCommand parsing`.

---

### Task 4: Slash-command dispatch + handlers

**Files:**
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (interception + handlers + result state)
- Modify: `Atrium/Services/ChatRepository.swift` (`clearMessages`)
- Modify: `Atrium/Views/ChatDetailView.swift` (present `/status` + `/help` + clear confirmation + copied toast)
- Test: `AtriumTests/ChatViewModelStatsTests.swift` or a new `AtriumTests/SlashCommandDispatchTests.swift`

**Interfaces:**
- Consumes: `SlashCommand` (Task 3), `LanguageModelEngine.contextUsage()`, `DeviceInfoService`, `ChatRepository`.
- Produces: `ChatRepository.clearMessages(_ chat: Chat, in context: ModelContext)`. `ChatViewModel` state for presentation: `var commandInfo: CommandInfo?` (an enum/struct carrying `/status` or `/help` output) and `var confirmingClear: Bool`; plus a `copiedFeedback` trigger. `send()` intercepts recognized commands before the normal path.

- [ ] **Step 1: Write the failing tests**
  - Dispatch: a VM whose draft is `/status` (mock engine) → after `send()`, no user/assistant message is persisted and `commandInfo` is set to a status payload. Same for `/help`.
  - Non-command passthrough: draft `/usr/bin` → persisted as a normal user message (regression guard for Review Focus 3).
  - `/clear`: seed messages, set `confirmingClear` path → after confirming, `chat.messages` is empty.
  - `/copy`: seed an assistant reply → `/copy` puts its text on `UIPasteboard.general` (guard simulator-safe; assert the pasteboard string).
- [ ] **Step 2: Run the suite to verify it fails.**
- [ ] **Step 3: Implement**
  - `ChatRepository.clearMessages`: delete every message (`chat.messages.forEach { context.delete($0) }`), set `chat.updatedAt = .now`, save. (Do not delete the chat.)
  - `ChatViewModel.send()`: after the empty/generating guard, `if let command = SlashCommand.parse(text) { draft = ""; handle(command); return }`.
  - `handle(_:)`:
    - `.help` → `commandInfo = .help(SlashCommand.allCases.map { "\($0.invocation) — \($0.summary)" })`.
    - `.status` → async: `let usage = await engine.contextUsage()`; compose model name (`engine is MockLanguageModelEngine ? "Mock (no model)" : engine.displayName`), context `used/max` (or "n/a"), RAM `used/total` (via `DeviceInfoService`), and `generationSpeed` if present; set `commandInfo = .status(text)`.
    - `.clear` → `confirmingClear = true`.
    - `.retry` → re-run the last generation: `Task { await retryLast() }` (existing behavior).
    - `.copy` → copy the last assistant message's content to `UIPasteboard.general.string`; set a transient `copiedFeedback` (e.g. auto-clearing after ~1.5s) so the user sees confirmation.
  - `ChatTranscriptView`: present `commandInfo` via a `.sheet` (a small read-only text card with a Done button); present `confirmingClear` via `.alert` ("Delete all messages in this chat?" → destructive confirm calls `ChatRepository.clearMessages`); show `copiedFeedback` as a brief caption/toast. **Command output is never appended to `chat.messages`** (Review Focus 3).
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — message `feat: dispatch core slash commands (/help /status /clear /retry /copy)`.

---

### Task 5: Per-model parameters — data model, engine wiring, reload

**Files:**
- Modify: `Atrium/Services/ModelRegistry.swift` (`InstalledModel`)
- Modify: `Atrium/Services/EngineProvider.swift` (`engine(for:)`)
- Modify: `Atrium/Engine/LlamaEngine.swift` (`ContextCache.invalidate` + static reset; `generate` uses the engine's own temperature)
- Test: `AtriumTests/EngineProviderTests.swift`, `AtriumTests/ModelRegistryTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `InstalledModel.temperature: Double?`, `InstalledModel.maxTokens: Int?` (optional → old JSON decodes to `nil`). `EngineProvider` maps them with defaults `temperature ?? 0.7`, `maxTokens ?? 1024` (`contextLength` already per-model). `LlamaEngine.resetContextCache()` (static) drops the cached context so the next generation reloads with new params.

- [ ] **Step 1: Write the failing tests**
  - `ModelRegistryTests`: round-trip a model with `temperature`/`maxTokens` set; decode a JSON fixture **without** those keys → both `nil` (migration guard).
  - `EngineProviderTests`: a registered model with `temperature = 0.3, maxTokens = 512` → `engine(for:)` yields a `LlamaEngine` whose `temperature == 0.3`, `maxTokens == 512`; a model without them → `0.7` / `1024`.
- [ ] **Step 2: Run the suite to verify it fails.**
- [ ] **Step 3: Implement**
  - `InstalledModel`: add `var temperature: Double?` and `var maxTokens: Int?` (synthesized Codable treats missing keys as `nil`).
  - `EngineProvider.engine(for:)`: pass `maxTokens: model.maxTokens ?? 1024`, `temperature: model.temperature ?? 0.7` (keep `contextLength: model.contextLength`).
  - `LlamaEngine`: in `generate`, change `completionInit(text:temperature:)` to use `Float(self.temperature)` instead of `Float(request.temperature)` — the engine's per-model temperature is the source of truth (today `request.temperature` is always the 0.7 default, so the engine's value is dead). Leave `ChatRequest` unchanged.
  - `ContextCache`: add `func invalidate() { lock.lock(); defer { lock.unlock() }; context = nil; path = nil }` (do NOT touch `generationGate`). Add `static func resetContextCache() { contextCache.invalidate() }` on `LlamaEngine`. Sound mid-generation: an in-flight `generate` holds a strong reference to its context, so dropping the cache reference only forces the NEXT generation to rebuild (mirrors the existing "temporary double memory, accepted behavior" note).
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — message `feat: per-model temperature/max-tokens with context-cache reset`.

---

### Task 6: Model parameters sheet

**Files:**
- Create: `Atrium/Views/ModelParametersSheet.swift` (new file → run `xcodegen generate`)
- Modify: `Atrium/Views/ChatDetailView.swift` (entry point + rebuild trigger)
- Test: manual/device (SwiftUI sheet + model reload; no easy unit test) — note in report. Add a registry-level test only if a save helper is extracted.

**Interfaces:**
- Consumes: `InstalledModel.temperature/maxTokens/contextLength` (Task 5), `ModelRegistry.register`, `LlamaEngine.resetContextCache()`.
- Produces: `ModelParametersSheet` editing the current chat's model; on Save it persists + resets the cache + rebuilds the chat's view model.

- [ ] **Step 1: Implement the sheet**
  - `Form` with: **Temperature** `Slider` 0…2 (step 0.1) + value label; **Max tokens** `Stepper`/field (sane range, e.g. 128…8192); **Context length** `Stepper`/field (e.g. 2048…32768) with a caption noting larger contexts use more memory (fit grading assumes ~4K KV). Initialize from the model's current values (falling back to 0.7 / 1024 / `model.contextLength`).
  - Save: write the values back into the `InstalledModel` via `ModelRegistry.register`, call `LlamaEngine.resetContextCache()`, then invoke an `onSaved` closure.
  - Guard: if the chat has no real model (mock), the entry point is hidden/disabled.
- [ ] **Step 2: Wire the entry point + rebuild**
  - Add "Model Parameters…" to the chat toolbar's overflow `Menu` (next to Persona/Privacy/Export), presented as a sheet for the chat's resolved model.
  - On `onSaved`: rebuild the chat's `ChatViewModel` so it resolves an engine carrying the new params — set `viewModel = nil` (and `dictation = nil`) in `ChatDetailView` so the existing `.onAppear` re-creates them. This mirrors the documented model-switch rebuild; **the composer draft is lost** (same accepted behavior as switching models). Note: history lives in SwiftData and is preserved.
- [ ] **Step 3: Build + run the full suite** — expect PASS (no test regressions; UI change). Verify on device/simulator: change context length → next message reloads the model (watch the ctx badge / a reload); change temperature → output character changes.
- [ ] **Step 4: Commit** — new file (+ `xcodegen generate`); message `feat: per-model parameter sheet with reload`.

---

## Finishing

After all tasks: whole-branch review (fresh reviewer, most capable model), fix Critical/Important in one TDD-verified pass, ledger minors. Then offer the integration menu (push + PR is the established default for this repo). `/compact` and extended samplers are explicitly deferred to a follow-up plan.