# Model-State UX — Design

Date: 2026-12-18 · Status: approved (Dmitry, 2026-12-18)
Issue: https://github.com/a-zona/atrium-apple/issues/35
Plan: `docs/superpowers/plans/2026-12-18-model-state-ux.md`

## Intent & why

Users repeatedly complain (issue #35) that:

1. It's unclear **which model is loaded** — the chat nav bar shows the
   configured model name, identical whether it's resident in RAM, evicted, or
   about to fail. "Loaded" exists only as a badge inside Manage Models.
2. There's **no explicit unload** reachable from the chat; eject is buried
   two levels deep (picker → Manage Models → row menu).
3. **Selecting an already-loaded model feels like a fresh load** — the picker
   draws loaded and not-loaded rows identically, re-selecting rebuilds the
   detail view and silently drops the composer draft, and the real (slow)
   model load happens invisibly inside the first `generate()` call with zero
   feedback.

Research into LM Studio, Ollama, Enclave, Private LLM, and Apple HIG
guidance converged on four conventions this design follows:

- The active model belongs in the chat header, never buried.
- "Selected" and "loaded in memory" are two distinct states, marked
  differently.
- Unloading is reversible housekeeping: no confirmation dialog, toast at most.
- Warm paths show no loading UI; knowable-duration work gets determinate
  progress.

## Goals

1. **Engine load-state machine.** `LlamaEngine` exposes an observable state —
   `idle / loading(progress) / loaded / error` — instead of today's implicit
   "path set or not", with explicit `load` and `unload` APIs.
2. **Prefetch on selection.** Selecting a model starts the load in the
   background immediately; the first message after load completes is instant.
   Selecting the already-loaded model is a no-op close.
3. **State-aware picker.** Sectioned sheet: "In memory" section (resident
   model + size + Eject), then "Installed" list (fit badges, checkmark +
   "Used by this chat" on the current model, resident marker on other loaded
   rows).
4. **Memory chip in the nav bar.** Tappable chip replacing today's name
   caption: model name + resident size when loaded, spinner + determinate
   progress while loading, error state on failure.
5. **Bug fixes folded in:** composer drafts survive model switches; the
   "may not run" warning no longer fires for models that are already resident.
6. **Low-friction eject** from the picker with a "Model unloaded" toast and
   no confirmation dialog.
7. **Send while not loaded queues the message** — the reply starts as soon
   as the model is ready; a failed load leaves the message in place with a
   retry path.

## Non-goals

- **Automatic memory management** — auto-evict on switch, idle TTL,
  memory-pressure eviction. Deliberately deferred to a follow-up issue;
  single-slot cache semantics are unchanged by this design.
- Manage Models **visual redesign** — its per-row eject and "Loaded" badge
  stay as they are. However (my call, from builder check): the screen
  observes the shared load state so its badge and Unload menu stay live
  during background prefetch loads — a stale badge would recreate the exact
  confusion this design exists to fix.
- Model info in chat-list rows.
- Multi-model residency (still at most one model in memory).
- Load/unload during in-flight download of a model file (out of scope; the
  picker only lists installed models, as today).

## Constraints

- iOS/iPadOS 26+ only (Liquid Glass era APIs allowed).
- The single-slot `ContextCache` stays: at most one resident model; loading a
  different model evicts the previous one (unchanged behavior, now explicit).
- All engine mutations serialize through the existing `GenerationGate` actor
  so a background load can't interleave with an in-flight generation.
- Mock engine (`"Mock (no model)"`) keeps working; the state machine must
  have a sane mock implementation (mock = always "loaded", zero-size).

## Approaches

Decisions made with Dmitry in chat (2026-12-18), with browser mockups:

- **Load timing — prefetch on selection (chosen) vs lazy on first send with
  feedback (rejected).** Prefetch makes "already loaded = instant" true in
  both directions and gives load feedback a natural home (the chip). Lazy
  keeps the first message waiting and re-select only instant after a send.
- **Picker layout — sectioned "In memory" section (chosen) vs banner + flat
  list vs status line (rejected).** Sectioning makes the selected-vs-loaded
  distinction impossible to miss; the two rejected variants kept the states
  too entangled.
- **Nav indicator — memory chip with GB readout (chosen) vs state-word
  caption vs bare dot (rejected).** The size readout turns "is it loaded?"
  into something visible; determinate progress fits HIG guidance.
- **Auto-evict/memory-pressure — separate follow-up (chosen) vs same PR vs
  memory-pressure only (rejected).** Keeps engine lifecycle semantics change
  out of this PR's review surface.

## The parts that are decided

### Engine

- New observable state object (e.g. `@Observable ModelLoadState`) owned by
  the engine layer: `idle`, `loading(Double progress)`, `loaded(modelID,
  residentBytes)`, `error(ModelLoadError)`. UI observes; engine mutates.
- One idempotent entry point — `ensureLoaded(model) -> Result` — used by all
  three callers: picker selection, chat-open auto-load, and the send path.
  No-op if already loaded or already loading the same model; replaces an
  in-flight load of a *different* model.
- **`generate()` stops owning the load.** It awaits the loaded state instead
  of relying on `ContextCache.context(for:)`'s implicit inline load. This
  removes both the double-load race (a prefetch in flight plus a send-path
  load of the same model) and the invisible-load complaint at its root.
- Deadlock guard: load orchestration happens outside `GenerationGate`
  acquisition — `generate()` must never await `ensureLoaded` while holding
  the gate.
- Progress is real: the vendored llama.cpp exposes
  `llama_model_params.progress_callback` (confirmed in
  `Vendors/llama.xcframework/.../Headers/llama.h`). Two properties to design
  around: the callback returns `Bool` — returning false immediately aborts
  the load, which is also the only way to cancel an in-flight
  `llama_model_load_from_file` (use it for replace/cancel semantics); and it
  fires on a C thread, so progress needs a hop onto the state object's
  isolation.
- `unload()` re-expresses today's eject path (`resetContextCache`).
- Load errors surface in state (`.error`) with a human-readable message; the
  chat error banner keeps working for generation errors.
- **Eject while generating is call-site only (my call, from builder check):**
  the picker's Eject stops the active chat's in-flight generation first
  (same pattern as delete-while-loaded, commit 9834fe8 I-4), then unloads.
  Manage Models' eject keeps today's fire-and-forget semantics — the engine
  layer gets no generation-cancellation handle, and that stays out of scope.

### Chip (nav bar, replaces the name caption)

- **Loaded:** green dot + `Qwen3-8B Q4_K_M · 4.2 GB` — size is the GGUF file
  size shown as the resident footprint (stable and honest; exact RSS delta is
  noisy and already available via `/status`).
- **Loading:** spinner + name + determinate `45%` when progress is available,
  indeterminate spinner otherwise.
- **Error:** red `Load failed` + name; tap opens the picker (retry/switch).
- **Not loaded:** brief transient only (see auto-load below); rendered as
  hollow dot + name, not alarming.
- Tapping the chip opens the picker sheet (unchanged tap target behavior).

### Picker sheet

- **"In memory" section** (hidden when nothing is resident): resident model,
  size, trailing **Eject** button (red, bordered — not a destructive-role
  confirmation alert).
- **"Installed" section:** today's rows + fit badges; checkmark + "Used by
  this chat" subline on the chat's model; green resident dot on the loaded
  row (same model as In-memory section when applicable).
- **Checkmark follows the effective resolved model (my call, from builder
  check):** with `chat.modelID == nil` the chat resolves to the default
  model, so the checkmark marks that resolved model — matching what the chip
  displays — not the raw field. The "Mock (no model)" row stays (it's how a
  model gets un-set) and is checkmarked only when it is the actual
  resolution.
- Selecting the loaded model: dismiss instantly, nothing else.
- Selecting a different installed model: set `chat.modelID`, dismiss, start
  background load; chip transitions to Loading.
- "May not run" alert: only for models that are **not** currently resident
  and grade `.notRecommended` (today it fires regardless of load state).
- "Manage Models…" row unchanged.

### Chat lifecycle

- **Opening a chat auto-starts the load** if its model isn't resident (the
  user opened the chat to use it; Private LLM pattern). The not-loaded chip
  state exists only as a brief transient before loading begins or as a
  fallback if a load fails.
- **Auto-load skips `.notRecommended`-graded models (my call, from builder
  check)** — no minutes-long doomed load; such models load only through the
  picker, where the "may not run" alert can fire.
- **Send while not loaded queues the message (Dmitry, 2026-12-18):** send
  stays enabled; the message appears in the transcript; `generate()` awaits
  `ensureLoaded` and streams once the model is ready, with the chip showing
  progress meanwhile. If the load fails, the message stays in place with the
  red error chip and a retry path (re-send or picker).
- **Draft preservation:** `RootView` currently keys the detail view on
  `"\(chat.id)-\(chat.modelID)"`, so any model change rebuilds
  `ChatViewModel` and drops the composer draft. Fix: stop keying on
  `modelID`; on model change, keep the view/VM alive, cancel any in-flight
  generation, and rebind the engine. Drafts must survive model switches in
  both directions. (The existing "rebuild only for the chat's own model"
  guarantee from 9834fe8 I-3 must be preserved — a model change in one chat
  must not rebuild another chat's view.)
- Model unload toast: brief "Model unloaded" confirmation (toast/banner,
  system-native styling), no alert.

## Left to the builder

- Exact API shape and isolation for the state machine (actor vs class+lock;
  how `@Observable` state flows from the engine layer into SwiftUI views,
  given engines are currently cheap value structs resolved per render).
- How `ModelPickerSheet` and the chip observe load state (single source of
  truth location — likely a shared observable owned by `AppServices` or
  `EngineProvider`).
- How the picker's Eject reaches the chat's view model to stop an in-flight
  generation (closure callback vs environment).
- Mock engine state implementation (constraints above: mock = always
  "loaded", zero size).
- Test strategy: state-machine transitions (incl. replace/cancel), draft
  preservation across model switch, picker selection behaviors, alert
  suppression for resident models.
- Any Liquid Glass styling details for the chip/picker to match iOS 26 chrome.

## Out of scope, tracked separately

- Auto-evict / idle TTL / memory-pressure eviction → new follow-up issue
  after this PR lands.