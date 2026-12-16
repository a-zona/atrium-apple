# Conversation Compaction & Extended Samplers — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `/compact` slash command that condenses a conversation's older history into a model-generated summary (keeping the most recent turns verbatim), and extend the per-model parameters with the samplers this llama.cpp build actually supports — top-k, top-p (nucleus), and a configurable seed.

**Architecture:** Two independent features. (1) `/compact`: a new `Chat.compactedSummary` field holds the summary; running the command asks the engine to summarize the messages older than the most recent few, stores the summary, and drops the summarized messages; subsequent turns inject the summary into the system context. (2) Samplers: `LlamaContext.completionInit` builds the sampler chain from a new `SamplerParams` value (temperature, topK, topP, seed); `InstalledModel` persists the new knobs per-model and the parameter sheet edits them.

**Tech Stack:** Swift 6 / SwiftUI / SwiftData / Swift Testing / XcodeGen / vendored llama.cpp.

**Spec:** none — follow-up improvements round (same pattern as prior rounds). Decisions approved by Dmitry in chat, 2026-12-16: "implement what is supported" for samplers (top-k, top-p, seed; **min-p is not available in this llama.cpp build** — `llama_sampler_init_min_p` does not exist — and "seed" is the argument to the existing `dist` sampler, not a standalone sampler); `/compact` shape approved as "summarize the past, keep the last few turns."

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency. No new package dependencies.
- `Atrium.xcodeproj/` is generated and gitignored. Run `xcodegen generate` after adding any new file. Never hand-edit `project.pbxproj`.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - The wholemodule override is a required workaround (Xcode 27.2 batch-build defect); never move it into project settings.
  - NEVER use method-level `-only-testing` filters (false-green trap). Full suite only.
- Suite baseline entering this plan: **169 tests / 39 suites**, green on `main` @ 1c380ca.
- SwiftData: adding an **optional** property migrates via lightweight migration; `InstalledModel` is Codable JSON — new **optional** fields decode to `nil` for existing `registry.json` entries (no migration code).
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Verification claims in reports must cite the command that produced them.
- The editing tooling strips contiguous special-token marker strings on write. Where a marker must appear in source, build it from single characters or Unicode scalars (see `AssistantTextFilter.swift`).

## Review Focus

1. `/compact` must never lose the recent turns or corrupt history, and a **failed** summary generation must leave the chat untouched (no messages deleted) with an error surfaced — not a half-compacted state. (Tasks 1–2)
2. The stored summary must actually reach the model on subsequent turns (injected into the context), and running `/compact` **again** must fold the existing summary into the new one rather than dropping it. (Task 1)
3. Sampler defaults must preserve today's behavior exactly: top-k `0` (disabled), top-p `1.0` (disabled), seed `1234`. A model with no sampler fields set must generate identically to before this plan. (Tasks 3–4)
4. An old `registry.json` without the new sampler fields must decode to `nil` → defaults (no crash, no silent behavior change). (Task 4)
5. The sampler chain order must be the documented llama.cpp order (temperature → top-k → top-p → dist); a wrong order silently changes output quality. (Task 3)

---

### Task 1: `/compact` — summary model, generation, storage, context injection

**Files:**
- Modify: `Atrium/Domain/Chat.swift` (add `compactedSummary`)
- Modify: `Atrium/Engine/ChatRequest.swift` (carry the summary into the request)
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (compaction logic + context injection)
- Test: `AtriumTests/CompactCommandTests.swift` (new file → `xcodegen generate`)

**Interfaces:**
- Consumes: `SlashCommand` (existing), `LanguageModelEngine.generate`.
- Produces: `Chat.compactedSummary: String?`; `ChatRequest.compactedContext: String?` (the summary, injected into the system context at template time); `ChatViewModel.compactConversation() async`.

**Design (approved shape + calls made here):**
- `keepRecent = 4` messages (the last ~2 exchanges stay verbatim). A constant in `ChatViewModel`; tunable.
- Summarizable messages = all but the last `keepRecent`. If fewer than `keepRecent` exist, there is nothing to compact → `showCommandFeedback("Nothing to compact")`, no change.
- The summary prompt asks the model to condense the supplied turns (plus any existing `compactedSummary`) into a concise context block, preserving decisions, facts, and open threads.
- **Storage:** `Chat.compactedSummary` (optional → lightweight migration). The summarized messages are deleted; the recent `keepRecent` are kept.
- **Injection:** when `compactedSummary != nil`, `ChatRequest.compactedContext` carries it; `ChatTemplate`/the request builder appends it to the system context so the model sees `[persona] + [summary of conversation so far]` before the recent turns.
- **Re-compact:** the summarization input includes the existing `compactedSummary`, so a second run folds it into the new summary (never dropped).
- **Failure safety:** delete messages and set the summary ONLY after the summary text is fully generated. An engine error leaves the chat untouched + surfaces `lastError`.

- [ ] **Step 1: Write the failing tests** — `AtriumTests/CompactCommandTests.swift`:
  - `compactSummarizesOlderMessagesAndKeepsRecent`: seed 6 messages (mock engine), run compaction → `compactedSummary` non-empty, `chat.messages.count == keepRecent` (4), the kept messages are the LAST 4 (originals), summary contains the mock's summary text.
  - `compactOnShortChatIsNoOp`: seed ≤ 4 messages → compaction no-ops, feedback set, messages unchanged.
  - `compactFailureLeavesChatUntouched`: engine that throws → `lastError != nil`, messages unchanged, `compactedSummary` still nil.
  - `recompactFoldsExistingSummary`: compact, add messages, compact again → the second summary generation saw the first summary (assert via a recording engine), `compactedSummary` replaced.
  - `compactedSummaryIsInjectedIntoContext`: with a summary set, the `ChatRequest` built for the next generation carries `compactedContext`.
- [ ] **Step 2: Run the suite to verify it fails** (compile errors: `compactedSummary` / `compactedContext` / `compactConversation` undefined).
- [ ] **Step 3: Implement** per the design above. Add a recording test engine (captures the prompt it was asked to summarize) to assert the re-compact fold + injection.
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — `feat: compact conversation history into a model summary`.

---

### Task 2: `/compact` — command dispatch + transcript indicator

**Files:**
- Modify: `Atrium/Engine/SlashCommand.swift` (add `.compact` case + summary)
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (wire `.compact` → `compactConversation`)
- Modify: `Atrium/Views/ChatDetailView.swift` (a subtle "compacted" indicator; tap to read the summary)
- Test: `AtriumTests/SlashCommandDispatchTests.swift` (extend)

**Interfaces:**
- Consumes: `ChatViewModel.compactConversation()` (Task 1), `SlashCommand`.
- Produces: `SlashCommand.compact`; the dispatch case; a transcript indicator view.

- [ ] **Step 1: Write the failing tests** — in `SlashCommandDispatchTests.swift`:
  - `compactCommandTriggersCompaction`: seed > 4 messages, draft `/compact` → after send, `compactedSummary != nil` + messages condensed (no message persisted by the command itself).
  - `compactCommandOnShortChatShowsFeedback`: ≤ 4 messages → `commandFeedback != nil`, messages unchanged.
  - Extend `SlashCommandTests` if it asserts the full command set (the new `.compact` case must appear in `/help`).
- [ ] **Step 2: Run the suite to verify it fails.**
- [ ] **Step 3: Implement** — add `.compact` to `SlashCommand` (summary: "Summarize older messages into a compact context"); `handle(.compact)` → `await compactConversation()`; add the indicator to the transcript (a small caption/button when `chat.compactedSummary != nil`, presenting the summary in a sheet or alert). Indicator placement/feel is visual — confirm in the device pass.
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — `feat: wire /compact command + transcript indicator`.

---

### Task 3: Samplers — engine wiring (top-k, top-p, seed)

**Files:**
- Modify: `Atrium/Engine/LlamaContext.swift` (`completionInit` builds the chain from `SamplerParams`)
- Modify: `Atrium/Engine/LlamaEngine.swift` (carry the new params; `generate` passes them)
- Create: `Atrium/Engine/SamplerParams.swift` (new file → `xcodegen generate`)
- Test: `AtriumTests/LlamaEngineTests.swift` (extend)

**Interfaces:**
- Consumes: nothing.
- Produces: `struct SamplerParams: Sendable { var temperature: Double; var topK: Int; var topP: Double; var seed: UInt32 }` with `static let default = SamplerParams(temperature: 0.7, topK: 0, topP: 1.0, seed: 1234)`. `LlamaContext.completionInit(text:params:)`.

**Design:**
- Chain order (Review Focus 5): `llama_sampler_init_temp` → `llama_sampler_init_top_k` → `llama_sampler_init_top_p` → `llama_sampler_init_dist(seed)`. Verify the exact `top_p` initializer signature against the vendored header during implementation (it may take a `min_keep` argument).
- Disabled semantics: top-k `0` and top-p `1.0` are llama.cpp's "off" values — add them unconditionally so the chain shape is constant and the defaults reproduce today's output exactly.
- `LlamaEngine` gains `topK`/`topP`/`seed` (alongside `temperature`); `generate` builds a `SamplerParams` and passes it to `completionInit`. `ChatRequest.temperature` stays vestigial (the engine's params are the source of truth, as since PR #7).

- [ ] **Step 1: Write the failing tests** — in `LlamaEngineTests.swift`:
  - `samplerParamsDefaultsMatchToday`: `SamplerParams.default` == (0.7, 0, 1.0, 1234).
  - `samplerParamsCarryAllKnobs`: a custom `SamplerParams` round-trips through the values `LlamaEngine` would pass (assert the struct fields; the live chain is device-verified).
  - Note in the test file that the actual Metal/CPU sampling behavior is device-verified (the integration test `integrationGeneratesAndStops` already covers a live run when `ATRIUM_TEST_MODEL` is set).
- [ ] **Step 2: Run the suite to verify it fails** (compile error: `SamplerParams` undefined).
- [ ] **Step 3: Implement** — `SamplerParams`, the `completionInit(text:params:)` chain, and the `LlamaEngine` plumbing.
- [ ] **Step 4: Run the full suite** — expect PASS.
- [ ] **Step 5: Commit** — `feat: wire top-k, top-p, and seed into the sampler chain`.

---

### Task 4: Samplers — per-model params + parameter sheet UI

**Files:**
- Modify: `Atrium/Services/ModelRegistry.swift` (`InstalledModel`: `topK`, `topP`, `seed`)
- Modify: `Atrium/Services/EngineProvider.swift` (map them into `LlamaEngine`)
- Modify: `Atrium/Views/ModelParametersSheet.swift` (controls)
- Test: `AtriumTests/ModelRegistryTests.swift`, `AtriumTests/EngineProviderTests.swift` (extend)

**Interfaces:**
- Consumes: `SamplerParams` (Task 3).
- Produces: `InstalledModel.topK: Int?`, `topP: Double?`, `seed: UInt?` (optional → nil decodes for old entries). `EngineProvider` maps `topK ?? 0`, `topP ?? 1.0`, `seed ?? 1234`.

**Design:**
- Persistence mirrors temperature/maxTokens (optional, nil → default). Changing top-k/top-p/seed takes effect per generation (they're sampler-chain params, not context-creation params) — so, unlike context length, they do NOT require `resetContextCache()`. The sheet's reload logic (F5, from PR #9) already keys off context-length/max-tokens only; samplers fall on the "no reload" side automatically.
- Sheet controls: **Top-k** stepper (0…200, step 1, "0 = off"); **Top-p** slider (0…1, step 0.05, "1.0 = off"); **Seed** stepper/field (any non-negative Int, "1234 = default"). Seeded from the model's current values (nil → defaults).
- A short footer note: samplers shape token selection; 0 / 1.0 disable them.

- [ ] **Step 1: Write the failing tests**
  - `ModelRegistryTests`: extend the round-trip/migration test — topK/topP/seed round-trip; a legacy JSON fixture without them decodes to `nil`.
  - `EngineProviderTests`: a model with `topK=50, topP=0.9, seed=42` → the resolved `LlamaEngine` carries them; a model without them → defaults (0, 1.0, 1234).
- [ ] **Step 2: Run the suite to verify it fails.**
- [ ] **Step 3: Implement** — `InstalledModel` fields, `EngineProvider` mapping, sheet controls.
- [ ] **Step 4: Run the full suite** — expect PASS. Sheet UI is visual — confirm in the device pass.
- [ ] **Step 5: Commit** — `feat: per-model top-k, top-p, and seed in the parameter sheet`.

---

## Finishing

After all tasks: whole-branch review (fresh reviewer, most capable model), fix Critical/Important in one TDD-verified pass, ledger minors. Then offer the integration menu (push + PR is the established default). The `/compact` indicator and sampler sheet are UI — confirmed in the device pass.