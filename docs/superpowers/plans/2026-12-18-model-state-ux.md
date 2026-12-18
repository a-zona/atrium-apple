# Model-State UX Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make which model is loaded visible everywhere (chat nav chip, picker, Manage Models), load models on selection with real progress, add low-friction eject, and fix the draft-drop and false-warning bugs — issue #35.

**Architecture:** A new `@MainActor @Observable` `ModelLoadCoordinator` (singleton) becomes the single source of truth for load state (`idle / loading / loaded / error`), with one idempotent `ensureLoaded(for:)` entry point used by picker selection, chat-open auto-load, and the send path. `LlamaEngine.generate()` stops owning the load — it awaits the coordinator instead of the implicit inline load in `ContextCache.context(for:)`. Real progress comes from llama.cpp's `llama_model_params.progress_callback`; returning `false` from it is also the cancel mechanism for a replaced load. UI: a memory chip in the chat nav bar, a sectioned picker ("In memory" + "Installed"), and Manage Models observing the same state so its badge stays live.

**Tech Stack:** Swift 6 / SwiftUI / SwiftData / Observation / Swift Testing / XcodeGen / vendored llama.cpp.

**Spec:** `docs/superpowers/specs/2026-12-18-model-state-ux-design.md` (approved 2026-12-18; issue https://github.com/a-zona/atrium-apple/issues/35). The spec travels with this plan — executors read both.

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency. No new package dependencies.
- `Atrium.xcodeproj/` is generated and gitignored. Run `xcodegen generate` after adding any new file. Never hand-edit `project.pbxproj`.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - The wholemodule override is a required workaround (Xcode 27.2 batch-build defect); never move it into project settings.
  - NEVER use method-level `-only-testing` filters (false-green trap). Full suite only.
- No SwiftData schema changes in this plan (no new persisted properties).
- Single-slot cache semantics are unchanged: at most one resident model; loading a different model evicts the previous one.
- Tests that touch the process-wide engine cache must live in a `@Suite(.serialized)` suite (see `LlamaEngineTests`).
- Real-model load behavior is verified on device via the existing `ATRIUM_TEST_MODEL` env gate — unit tests must not require a model file.
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Verification claims in reports must cite the command that produced them.
- The editing tooling strips contiguous special-token marker strings on write (not expected to matter in this plan's files, but the rule stands — see `AssistantTextFilter.swift`).
- Work on branch `model-state-ux` cut from `main` (Task 0). Do not commit to `main` directly.

## Review Focus

The five input classes most likely to bite a user, and the task that pins each:

1. **Rapid model switching while a load is in flight** (pick A, then B before A finishes): exactly one load at a time, no double `llama_model_load_from_file`, no crash, final state consistent with what's actually cached. (Tasks 1, 3)
2. **Send while the model is loading**: the message queues and streams exactly once when the load completes; a failed load leaves the message in place with a visible error — never a silent empty reply, never a second concurrent load. (Tasks 3, 4)
3. **Model switch must not drop the composer draft** (the core complaint), and a Manage Models parameter edit must still not tear down a chat whose model it doesn't touch. (Task 5)
4. **After any unload (picker eject, Manage Models eject, param change, delete), every surface agrees nothing is resident** — chip, picker "In memory" section, Manage Models badge all read one source of truth. (Tasks 3, 7, 8)
5. **Oversized (`.notRecommended`) models are never auto-loaded**, and the "may not run" alert is suppressed exactly when the model is actually resident. (Tasks 6, 7)

---

### Task 0: Branch + baseline

**Files:** none (workspace setup only)

- [ ] **Step 1: Create the branch**

```bash
git checkout main && git pull --ff-only && git checkout -b model-state-ux
```

- [ ] **Step 2: Commit the spec + plan on the branch**

```bash
git add docs/superpowers/specs/2026-12-18-model-state-ux-design.md docs/superpowers/plans/2026-12-18-model-state-ux.md
git commit -m "docs: model-state UX design + implementation plan (#35)"
```

- [ ] **Step 3: Regenerate the project and record the suite baseline**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule
```

Expected: suite green. Record the test/suite count in your task report (last recorded baseline: 169 tests / 39 suites at 1c380ca — verify; the count has likely grown since).

---

### Task 1: Load-state model, transition rules, chip presentation (pure)

**Files:**
- Create: `Atrium/Engine/ModelLoadCoordinator.swift` (pure types only in this task — the coordinator class lands in Task 3)
- Test: `AtriumTests/ModelLoadStateTests.swift`

**Interfaces:**
- Produces (Tasks 3, 6, 7 consume these exact names):
  - `enum ModelLoadState: Equatable, Sendable` — cases:
    - `case idle`
    - `case loading(modelID: String, displayName: String, modelPath: String, progress: Double?)`
    - `case loaded(modelID: String, displayName: String, modelPath: String, residentBytes: Int64)`
    - `case error(modelID: String, displayName: String, message: String)`
    - Computed: `var loadedModelID: String?` and `var loadedModelPath: String?` (non-nil only for `.loaded`).
  - `enum ModelLoadRules` with `static func action(current: ModelLoadState, requestedPath: String) -> LoadAction` and `enum LoadAction { case alreadyLoaded, awaitExisting, cancelAndReplace, startFresh }`. Rules key on **path** (cache identity): `.loaded`/`.loading` with matching `modelPath` → `alreadyLoaded`/`awaitExisting`; `.loading` with a different path → `cancelAndReplace`; `idle`, `error`, or `.loaded` with a different path → `startFresh`.
  - `enum ModelChipKind: Equatable` — `case loaded(residentBytes: Int64)`, `case loading(progress: Double?)`, `case failed`, `case notLoaded`, `case plain`; plus `func chipKind(for requestedModelID: String?) -> ModelChipKind` on `ModelLoadState`. Rules: `requestedModelID == nil` → `.plain` (mock chat); matching `.loaded` → `.loaded`; matching `.loading` → `.loading`; matching `.error` → `.failed`; anything else (idle, error on another model, another model loaded) → `.notLoaded`.
  - `func formatResidentGB(_ bytes: Int64) -> String` — `String(format: "%.1f GB", Double(bytes) / 1_000_000_000)`.

- [ ] **Step 1: Write the failing tests** — `AtriumTests/ModelLoadStateTests.swift`:

```swift
import Testing
@testable import Atrium

struct ModelLoadStateTests {
    // Rules: path-keyed transitions
    @Test func rulesAlreadyLoadedOnPathMatch() { ... }        // .loaded(path: "/a") + request "/a" → .alreadyLoaded
    @Test func rulesAwaitExistingWhileLoadingSamePath() { ... } // .loading(path: "/a") + "/a" → .awaitExisting
    @Test func rulesCancelAndReplaceOnDifferentPath() { ... }   // .loading(path: "/a") + "/b" → .cancelAndReplace
    @Test func rulesStartFreshFromIdleErrorAndOtherLoaded() { ... } // idle/error/.loaded("/a") + "/b" → .startFresh
    // Chip kind matrix
    @Test func chipKindMatchesLoadedLoadingError() { ... }     // each matching state → its kind
    @Test func chipKindPlainForNilModelID() { ... }            // nil → .plain even when .loaded exists
    @Test func chipKindNotLoadedForOtherModelResident() { ... } // .loaded("/a") + request "/b" → .notLoaded
    // Formatting
    @Test func formatResidentGB() { ... }                       // 4_200_000_000 → "4.2 GB"; 0 → "0.0 GB"
}
```

(Assertions are the one-line rule summaries above; write them concretely with `#expect`.)

- [ ] **Step 2: Run tests to verify they fail** — full suite command; expected: compile error "cannot find 'ModelLoadState' in scope".

- [ ] **Step 3: Implement** the four pure declarations in `Atrium/Engine/ModelLoadCoordinator.swift` exactly per the Interfaces block. Doc comments: state is the single source of truth for "what is resident"; rules are the coordinator's bookkeeping extracted for testability; chip kind drives `ModelStatusChip` (Task 6).

- [ ] **Step 4: Run tests to verify they pass** — full suite; expected: all green, count = baseline + new.

- [ ] **Step 5: Commit** — `feat: model load state machine, transition rules, and chip presentation model`

---

### Task 2: llama.cpp load-progress callback in LlamaContext

**Files:**
- Modify: `Atrium/Engine/LlamaContext.swift` (init at lines 48-84)
- Test: `AtriumTests/LlamaEngineTests.swift` (append to the existing `.serialized` suite)

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces (Task 3 consumes): `LlamaContext.init(modelURL: URL, maxTokens: Int32, nCtx: Int32, progress: (@Sendable (Double) -> Bool)? = nil) throws` — the `progress` closure is invoked from the **C load thread** with values in 0...1; **returning `false` immediately aborts the load** (llama.cpp then returns null from `llama_model_load_from_file`, so init throws `LlamaEngineError.modelLoadFailed`). The vendored header confirms this: `llama_model_params.progress_callback` (`Vendors/llama.xcframework/ios-arm64/llama.framework/Headers/llama.h`, ~line 353).

- [ ] **Step 1: Write the failing (env-gated) tests** — append to `LlamaEngineTests`:

```swift
@Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
func loadProgressReportsValues() async throws {
    // Real model path from ATRIUM_TEST_MODEL; a progress closure that records
    // values must see at least one callback and finish near 1.0.
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
func loadProgressAbortThrowsModelLoadFailed() async throws {
    // progress closure returns false on first call → init throws
    // LlamaEngineError.modelLoadFailed (llama aborts the load).
}
```

- [ ] **Step 2: Run tests to verify they fail/skip correctly** — full suite; expected: suite green with both tests skipped (no `ATRIUM_TEST_MODEL` in CI-like runs).

- [ ] **Step 3: Implement** — add the `progress` parameter to `LlamaContext.init`; set `modelParams.progress_callback` to a C trampoline that forwards `(progress, user_data)` to the Swift closure via an `Unmanaged`-passed box (a tiny `@unchecked Sendable` class holding the closure — mirrors the `YieldCounter` boxing pattern in `MockLanguageModelEngine.swift`). The trampoline returns the closure's `Bool` verbatim; it must NOT hop to the MainActor itself (the caller's closure owns thread-hopping — Task 3 relies on that). `progress: nil` leaves `progress_callback` at its default (no behavior change for existing callers).

- [ ] **Step 4: Run tests to verify they pass** — full suite green (gated tests skipped). If a real model is available locally, run once with `ATRIUM_TEST_MODEL=<path>` and confirm both gated tests pass; note the result in your report.

- [ ] **Step 5: Commit** — `feat: llama.cpp model-load progress callback in LlamaContext`

---

### Task 3: ModelLoadCoordinator — observable state, ensureLoaded, unload

**Files:**
- Modify: `Atrium/Engine/LlamaEngine.swift` (add `ContextCache.install`; keep `context(for:)` — removed in Task 4)
- Modify: `Atrium/Engine/ModelLoadCoordinator.swift` (add the coordinator class)
- Test: `AtriumTests/ModelLoadCoordinatorTests.swift`

**Interfaces:**
- Consumes: `ModelLoadState`, `ModelLoadRules.action` (Task 1); `LlamaContext.init(progress:)` (Task 2); `ContextCache` (existing).
- Produces (Tasks 4, 6, 7, 8 consume):

```swift
@MainActor @Observable
final class ModelLoadCoordinator {
    static let shared = ModelLoadCoordinator()
    private(set) var state: ModelLoadState = .idle
    /// Idempotent load entry point. Returns the live context for `engine.modelURL`.
    /// - alreadyLoaded: returns the cached context (throws `LlamaEngineError.modelLoadFailed`
    ///   only if the cache was externally invalidated underneath — rare race, retryable).
    /// - awaitExisting: awaits the in-flight load, then re-evaluates (loops until loaded).
    /// - cancelAndReplace: aborts the in-flight load (abort flag → progress callback false),
    ///   starts a fresh load for the requested path.
    /// - startFresh: loads off the MainActor, publishing .loading(progress) → .loaded/.error.
    func ensureLoaded(for engine: LlamaEngine) async throws -> LlamaContext
    /// Frees the resident model and cancels any in-flight load. State → .idle.
    func unload()
}
```

Also add to `ContextCache` (in `LlamaEngine.swift`):

```swift
/// Installs a freshly loaded context, replacing (and freeing) any resident one.
func install(_ context: LlamaContext, path: String)
```

- [ ] **Step 1: Write the failing tests** — `AtriumTests/ModelLoadCoordinatorTests.swift`, `@Suite(.serialized)` (process-wide cache):

```swift
@Test func unloadFromIdleIsSafe()            // shared.unload() with no model → state stays .idle
@Test func unloadClearsLoadedState()         // after any .loaded state, unload() → .idle and ContextCache.loadedPath == nil
// Env-gated (ATRIUM_TEST_MODEL), like LlamaEngineTests:
@Test(.enabled(if: ...)) func ensureLoadedPublishesLoadedState()   // ensureLoaded → state .loaded(modelPath matches, residentBytes > 0)
@Test(.enabled(if: ...)) func ensureLoadedSameModelDoesNotReload() // second ensureLoaded returns the SAME context instance
@Test(.enabled(if: ...)) func ensureLoadedDifferentModelReplaces() // load A, start B for a second path → final .loaded is B, cache path is B
@Test(.enabled(if: ...)) func unloadFreesCache()                   // after a real load, unload() → ContextCache.loadedPath == nil
```

The "different model" test needs a second path: use the same `ATRIUM_TEST_MODEL` file via two different `LlamaEngine` instances with different `modelID`s — path is identical, so instead verify `cancelAndReplace` via `ModelLoadRules` (Task 1) and keep the coordinator test to same-file instances with distinct modelIDs for the await/replace bookkeeping. (If a second model file exists on the dev machine via env `ATRIUM_TEST_MODEL_2`, gate a true two-path test on it.)

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error until the class exists.

- [ ] **Step 3: Implement** — `ModelLoadCoordinator` per the Interfaces block. Approach notes: keep a `loadTask: Task<Void, Never>?` and an abort flag box (`@unchecked Sendable`, NSLock or `Mutex` — the codebase uses both; prefer `Mutex` from Synchronization as in `YieldCounter`); `ensureLoaded` loops on `ModelLoadRules.action` with `try Task.checkCancellation()` between awaits; the fresh-load path runs `LlamaContext.init` inside a detached task (off MainActor) with a progress closure that (a) checks the abort flag and (b) hops via `Task { @MainActor ... }` to publish `.loading(progress)`; on success calls `ContextCache.shared-ish install` (access via a static on `LlamaEngine` or make `contextCache` reachable — add `static func installContext(_:_:)` on `LlamaEngine` if the private static needs a door) and publishes `.loaded(modelID: engine.modelID ?? "unknown", displayName: engine.displayName, modelPath: engine.modelURL.path, residentBytes: engine.fileSizeBytes)`; on error, publishes `.error` unless the load was replaced/cancelled; `unload()` sets the abort flag, cancels `loadTask`, calls `LlamaEngine.resetContextCache()`, sets `.idle`. NOTE: `LlamaEngine` gains `modelID`/`fileSizeBytes` in Task 4 — in THIS task use placeholder accessors that Task 4 fills (define the two `let`s on `LlamaEngine` NOW with default-init params `modelID: String? = nil, fileSizeBytes: Int64 = 0` so this task compiles standalone; Task 4 only wires EngineProvider to pass real values).

- [ ] **Step 4: Run tests to verify they pass** — full suite green; gated tests pass if `ATRIUM_TEST_MODEL` is set.

- [ ] **Step 5: Commit** — `feat: ModelLoadCoordinator — observable load state with ensureLoaded/unload`

---

### Task 4: Route generation through the coordinator; provider resolves by model id

**Files:**
- Modify: `Atrium/Engine/LlamaEngine.swift` (generate at lines 169-231; remove `ContextCache.context(for:)` at lines 79-93; `resetContextCache` at 140-142)
- Modify: `Atrium/Services/EngineProvider.swift` (lines 28-48)
- Test: `AtriumTests/EngineProviderTests.swift` (extend); existing `AtriumTests/LlamaEngineTests.swift` must stay green

**Interfaces:**
- Consumes: `ModelLoadCoordinator.shared.ensureLoaded(for:)` (Task 3); `LlamaEngine.modelID`/`fileSizeBytes` (Task 3).
- Produces (Tasks 5, 6, 7 consume): `EngineProvider.engine(forModelID modelID: String?) -> any LanguageModelEngine` — the current resolution rule (chat modelID → default → mock fallback) lifted out of `engine(for:)`, which becomes `engine(for: chat) = engine(forModelID: chat.modelID ?? defaultModelID)`. The unregistered-model debug log moves into `engine(forModelID:)` (log the candidate id, not `chat.modelID`).

- [ ] **Step 1: Write the failing tests** — extend `EngineProviderTests`:

```swift
@Test func engineForModelIDResolvesInstalledModel()   // registry with a fixture model → LlamaEngine with modelID == id, fileSizeBytes == model.sizeBytes
@Test func engineForModelIDFallsBackToMock()          // unknown id → MockLanguageModelEngine
@Test func engineForNilModelIDUsesDefault()           // nil → defaultModelID's engine, or mock when no default
```

(Follow the existing fixture pattern in that file for building a registry with an installed model.)

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error "value of type 'EngineProvider' has no member 'engine(forModelID'".

- [ ] **Step 3: Implement:**
  1. `EngineProvider`: lift resolution into `engine(forModelID:)`; `engine(for:)` delegates; pass `modelID: model.id, fileSizeBytes: model.sizeBytes` into the `LlamaEngine` init.
  2. `LlamaEngine.generate`: replace `let context = try Self.contextCache.context(for: self)` with `let context = try await ModelLoadCoordinator.shared.ensureLoaded(for: self)` — everything inside the `generationGate.run { ... }` cycle is unchanged. `ensureLoaded` runs BEFORE the gate is acquired (spec deadlock guard: never await the coordinator while holding the gate).
  3. Delete `ContextCache.context(for:)` (its only caller was generate).
  4. `resetContextCache()`: keep `contextCache.invalidate()`, then schedule `Task { @MainActor in ModelLoadCoordinator.shared.unload() }` so param-change/delete/eject call sites keep coordinator state consistent (unload re-invalidating is a harmless no-op).

- [ ] **Step 4: Run tests to verify they pass** — full suite green (includes existing `generateThrowsWhenModelFileMissing` — the missing-file path now throws via ensureLoaded → `.error`/`modelLoadFailed`; adjust the test's expectation only if the thrown type changed, it should not have). Review Focus #2's VM-side chain (message already appended stays in the transcript; the thrown load error surfaces as `lastError` + Retry banner) is covered by the existing `ChatViewModelRetryTests` + the throw-path test above — no new VM test needed; cite both in the task report.

- [ ] **Step 5: Commit** — `feat: route generation through the load coordinator; provider resolves by model id`

---

### Task 5: Draft preservation + in-place engine rebind

**Files:**
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (line 22 `private let engine`; add `updateEngine`)
- Modify: `Atrium/App/RootView.swift` (line 20 `.id(...)`)
- Modify: `Atrium/Views/ChatDetailView.swift` (modelIDBinding at 144-154; onModelConfigChanged at 51-59; `rebuildChatViewModel` at 101-116 — delete it)
- Test: `AtriumTests/ChatViewModelTests.swift` (extend)

**Interfaces:**
- Consumes: `EngineProvider.engine(forModelID:)` (Task 4); `ModelLoadCoordinator` (Task 3).
- Produces (Tasks 6, 7 consume): `ChatViewModel.updateEngine(_ newEngine: any LanguageModelEngine)` (unconditional — an in-flight generation keeps its already-created stream); `ChatViewModel.engine` becomes `private(set) var` (was `private let`); `ChatTranscriptView.selectModel(_ newValue: String?)` (private) — the single choke point that writes `chat.modelID`, saves, rebinds the engine, and starts a background `ensureLoaded` for non-mock selections.

- [ ] **Step 1: Write the failing tests** — extend `ChatViewModelTests`:

```swift
@Test func updateEngineKeepsDraft()        // vm with draft "hello" → updateEngine(other) → draft still "hello"
@Test func updateEngineSwapsEngine()       // after updateEngine, engine === the new instance (private(set) is readable via @testable)
```

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error on `updateEngine`.

- [ ] **Step 3: Implement:**
  1. `ChatViewModel`: `private(set) var engine`; add `func updateEngine(_ newEngine: any LanguageModelEngine) { engine = newEngine }`.
  2. `RootView`: `.id(chat.id)` (drop the modelID component); rewrite the comment — model switches now rebind the engine in place (Task 5) instead of rebuilding the view, so the composer draft survives.
  3. `ChatDetailView`/`ChatTranscriptView`: delete `rebuildChatViewModel()`; `onModelConfigChanged` becomes `guard editedModelID == chatModelID else { return }; vm.updateEngine(AppServices.shared.engineProvider.engine(for: chat))` (preserves review I-3: edits to other models' params don't touch this chat). Replace the `modelIDBinding` setter body with a call to the new `selectModel(newValue)`: write `chat.modelID`, `try modelContext.save()` (keep the existing error logging), `vm.updateEngine(provider.engine(forModelID: newValue))`, and when `newValue != nil` and the resolved engine is not mock: `Task { try? await ModelLoadCoordinator.shared.ensureLoaded(for: resolvedEngine) }` (idempotent — dedupes with auto-load and selection of an already-loaded model). Mock selection (`nil`) starts no load.

- [ ] **Step 4: Run tests to verify they pass** — full suite green.

- [ ] **Step 5: Commit** — `fix: composer drafts survive model switches; engine rebinds in place`

---

### Task 6: Model status chip in the nav bar + auto-load on chat open

**Files:**
- Create: `Atrium/Views/ModelStatusChip.swift`
- Modify: `Atrium/Engine/ModelLoadCoordinator.swift` (add `ModelAutoLoadRule`)
- Modify: `Atrium/Views/ChatDetailView.swift` (toolbar principal at 264-271; auto-load in the VM-creating `onAppear` at 62-82)
- Test: `AtriumTests/ModelLoadStateTests.swift` (extend — auto-load rule matrix)

**Interfaces:**
- Consumes: `chipKind(for:)`, `formatResidentGB` (Task 1); `ModelLoadCoordinator.shared` (Task 3); `FitGrader.grade(fileSizeBytes:profile:)` + `DeviceFit.notRecommended` + `DeviceProfileProvider.current()` (existing).
- Produces (Task 7 consumes nothing new; UI-only task):
  - `ModelStatusChip: View` — `init(displayName: String, onTap: @escaping () -> Void)` (display name supplied by the caller from the resolved engine, keeping the view pure); holds `private let coordinator = ModelLoadCoordinator.shared`; reads `coordinator.state` in body (Observation tracks it); renders per `chipKind`: `.loaded` → green dot + display name + " · " + formatResidentGB; `.loading(progress:)` → spinner (determinate `ProgressView(value:)` + "NN%" when progress != nil, indeterminate otherwise) + name; `.failed` → red `exclamationmark.triangle` + name + "Load failed"; `.notLoaded` → hollow circle + name; `.plain` → name only. Caption styling (`.font(.caption2)`, secondary) matching today's caption; `.buttonStyle(.plain)`; the whole chip is the tap target.
  - `enum ModelAutoLoadRule { static func shouldLoad(isMock: Bool, resolvedModelID: String?, state: ModelLoadState, fit: DeviceFit) -> Bool }` — true only when: not mock, `resolvedModelID != nil`, state does not already cover it (not `.loaded`/`.loading` with that modelID), and `fit` is not `.notRecommended`.

- [ ] **Step 1: Write the failing tests** — extend `ModelLoadStateTests` with the `ModelAutoLoadRule` matrix: skip for mock / nil id / already loaded / already loading / notRecommended; true for a recommended model with state idle or another model loaded.

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error on `ModelAutoLoadRule`.

- [ ] **Step 3: Implement** the rule + chip view per the Interfaces block. Auto-load wiring in `ChatDetailView`'s existing `.onAppear` (the one that creates the VM): resolve engine; skip mock; find the installed model by resolved id → `FitGrader.grade(fileSizeBytes: model.sizeBytes, profile: DeviceProfileProvider.current())`; `ModelAutoLoadRule.shouldLoad(...)` → `Task { try? await ModelLoadCoordinator.shared.ensureLoaded(for: engine) }`. `onAppear` may refire (navigation pushes) — ensureLoaded is idempotent, so this is safe. Replace the caption `Button` in the `.principal` toolbar item with `ModelStatusChip(displayName: AppServices.shared.engineProvider.engine(for: chat).displayName) { showModelPicker = true }`.

- [ ] **Step 4: Run tests to verify they pass** — full suite green. Run the app once in the simulator if convenient and eyeball the chip in loaded/not-loaded states; note it in the report (device pass covers the rest).

- [ ] **Step 5: Commit** — `feat: model status chip in chat nav bar; auto-load on chat open`

---

### Task 7: State-aware picker — "In memory" section, eject, alert suppression

**Files:**
- Modify: `Atrium/Views/ModelPickerSheet.swift` (whole file — restructure)
- Modify: `Atrium/Views/ChatDetailView.swift` (picker presentation at 331-335; add unload toast)
- Test: `AtriumTests/ModelPickerRulesTests.swift` (new)

**Interfaces:**
- Consumes: `ModelLoadCoordinator.shared` (Task 3); `selectModel` choke point (Task 5); `formatResidentGB` (Task 1).
- Produces (pure rules, internal for `@testable`):
  - `static func shouldConfirmOversized(fit: DeviceFit, isResident: Bool) -> Bool` — `true` only for `.notRecommended` AND not resident.
  - `static func checkmarkMatches(rowModelID: String?, resolvedModelID: String?) -> Bool` — `rowModelID == resolvedModelID` (nil == nil is the Mock row matching a mock-resolved chat).
- `ModelPickerSheet` gains: `let resolvedModelID: String?` (nil = mock resolution) and `let onEject: (() -> Void)?`. The existing `@Binding var modelID` stays; selection still goes through the binding (the Task 5 `selectModel` choke point handles save + rebind + background load — selecting the already-loaded model is automatically instant because `ensureLoaded` is a no-op on a resident model).

- [ ] **Step 1: Write the failing tests** — `AtriumTests/ModelPickerRulesTests.swift`: `shouldConfirmOversized` true only for notRecommended+non-resident (all four combinations); `checkmarkMatches` for matching ids, mismatched ids, nil-row-with-nil-resolved (true), nil-resolved-with-id-row (false).

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: compile error.

- [ ] **Step 3: Implement:**
  1. **Rules** as internal statics on `ModelPickerSheet`.
  2. **"In memory" section** (first section, hidden when state is not `.loaded`): row with the loaded model's displayName, subtitle `formatResidentGB(residentBytes) + " resident"`, trailing **Eject** button (`.foregroundStyle(.red)`, bordered style, SF Symbol `eject` optional) calling `onEject?()`.
  3. **"Installed" section**: existing rows; checkmark via `checkmarkMatches(rowModelID: model.id, resolvedModelID:)` (replaces `selected: modelID == model.id`); Mock row checkmark via `checkmarkMatches(rowModelID: nil, resolvedModelID:)`; subline "Used by this chat" on the checkmarked row; keep fit badges and the existing size/source subtitle.
  4. **Alert suppression**: `select(_:)` routes through `shouldConfirmOversized(fit:fit(for:), isResident: coordinator.state.loadedModelPath == modelPath(model))` where `modelPath(model) = AppServices.shared.engineProvider.registry.modelsDirectory.appendingPathComponent(model.localPath).path`. Non-resident notRecommended → alert as today; resident → direct select.
  5. **ChatDetailView wiring**: pass `resolvedModelID:` = nil when `engine(for: chat)` is `MockLanguageModelEngine`, else `chat.modelID ?? provider.defaultModelID`; pass `onEject: { vm.stop(); ModelLoadCoordinator.shared.unload(); showUnloadToast() }` (`vm` is the ChatTranscriptView's `@Bindable`). Add `@State private var unloadToast: String?` + a bottom overlay showing "Model unloaded" with a 1.5s auto-clear `Task` (mirror the `showCommandFeedback` pattern in ChatViewModel).
  6. Update the file's header doc comment (draft-loss note is obsolete — Task 5 fixed it).

- [ ] **Step 4: Run tests to verify they pass** — full suite green.

- [ ] **Step 5: Commit** — `feat: state-aware model picker with In-memory section and eject`

---

### Task 8: Live loaded-state in Manage Models + final verification

**Files:**
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift` (near `updateLoadedModelID` at 217-222)
- Modify: `Atrium/Views/ModelLibraryView.swift` (Installed section at 133-185)
- Test: `AtriumTests/ModelLibraryViewModelTests.swift` (extend)

**Interfaces:**
- Consumes: `ModelLoadCoordinator.shared.state` (Task 3).
- Produces: `ModelLibraryViewModel.refreshLoadedState()` — recomputes `loadedModelID` from `LlamaEngine.loadedModelPath` WITHOUT re-reading the registry (calls the existing private `updateLoadedModelID()`).

- [ ] **Step 1: Write the failing test** — extend `ModelLibraryViewModelTests`: after `LlamaEngine.resetContextCache()`, `refreshLoadedState()` yields `loadedModelID == nil` (and after any env-gated real load, yields the loaded model's id — gate on `ATRIUM_TEST_MODEL` like LlamaEngineTests).

- [ ] **Step 2: Run test to verify it fails** — full suite; expected: compile error on `refreshLoadedState`.

- [ ] **Step 3: Implement** — add `refreshLoadedState()`; in `ModelLibraryView`, attach `.onChange(of: ModelLoadCoordinator.shared.state) { _, _ in viewModel.refreshLoadedState() }` to the root List so the "Loaded" capsule and the row-menu Unload item react to background prefetch loads, picker ejects, and param-change invalidations while the sheet is open. No visual changes to the screen (spec non-goal).

- [ ] **Step 4: Run tests to verify they pass** — full suite green; record final test/suite count.

- [ ] **Step 5: Commit** — `feat: live loaded-state in Manage Models`

- [ ] **Step 6: Final verification + wrap-up**
  - Full suite one last time (exact command from Global Constraints); report the count vs the Task 0 baseline.
  - Device-pass checklist for Dmitry (cannot be unit-tested): real model load with visible progress %, chip states, eject toast, send-while-loading queueing, draft survival across a model switch, cancel-replace on rapid switching.
  - File the deferred follow-up issue (auto-evict / idle TTL / memory-pressure eviction) via `gh issue create` in `a-zona/atrium-apple`, labeled `research` + `enhancement`, referencing #35 and this PR — per the spec's non-goals section.
  - PR body references issue #35 and notes memory management remains open.