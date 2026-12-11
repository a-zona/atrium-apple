# Atrium Plan 1 — Follow-ups & Verification Gate

Produced by the final whole-branch review (2026-12-11/12, branch `atrium-foundation`, 7e59312..46b8e8c).
Verdict: ready to merge, with the manual walkthrough below as a mandatory gate.

## 1. Mandatory human walkthrough (cannot be verified headlessly)

Run the app in Xcode (iPhone + iPad simulators or device) and check:

1. Streaming render + auto-scroll with a long mock reply
2. Stop mid-stream → partial reply persists, no error banner appears
3. Search → tap a result → the correct chat opens
4. Export Markdown/JSON → share sheet presents correctly — **especially iPad** (embedded `UIActivityViewController` popover anchoring inside a SwiftUI sheet)
5. iPad split view:
   - Switch chats mid-generation (transcript must reset to the new chat — `.id(chat.id)` fix)
   - **Delete a non-selected chat** → row disappears promptly (final-review Important #1: drawer re-render after delete is observation-driven, not guaranteed; if stale, switch `ChatListView` to `@Query` or add explicit invalidation in `DrawerViewModel`)
   - **Re-tag a chat while that tag's filter is active** → list updates (same reactivity risk)
6. iPhone: drawer collapse/expand, back navigation
7. Streaming auto-scroll with a long transcript (SwiftUI `scrollTo` can no-op on not-yet-laid-out lazy rows; if observed, switch to `.task(id:)` or async scroll)

## 2. Known Plan 1 gaps (ruled, deferred)

- **Search ignores the active tag filter** (spec §5.3 "Respects active tag filter"). `SearchService.search(query:tag:)` supports and tests it; `SearchView` hardcodes `tag: nil` (plan-mandated). Wire in Plan 2 by lifting `selectedTagID` from `DrawerViewModel` to `RootView`.
- **No retry affordance on the error banner** (spec §5.4 "show retry"). Unreachable in Plan 1 (mock never fails); Plan 2 owns retry + "try a smaller model" guidance (spec §3.3).
- **Generation continues after chat switch** (iPhone): reply persists to the right chat, but no way to stop it. Plan 2 design decision: cancel-on-disappear vs complete-in-background — matters when real engines stream for minutes.

## 3. Plan 2 hardening commitments

- **Save-error hardening**: `try?` swallows saves/fetches across `ChatRepository`, view models, and the view layer. Ruled acceptable for single-user Plan 1; Plan 2's storage screen is the natural home for a centralized save helper that logs/surfaces errors (disk-full becomes realistic with multi-GB model downloads).
- **Markdown export escaping**: `#`, `**`, `-` in message content can corrupt export structure.
- **Per-chat model reference + tokenizer-aware `ChatRequest`** (spec §4.3) — SwiftData schema supports the addition cleanly.
- **`#index`/predicate search** if Swift-side filtering ever gets slow (documented in `SearchService`; fine at personal scale).
- Optional polish: `textSelection(.enabled)` on message bubbles; non-empty guard on rename Save; `ChatRepository.createTag` (DrawerViewModel.createTag bypasses the repository contract); post-dismissal cleanup of temp export files; fix the export-failure comment (failure is silent, not "surfaced via error channel"); trailing-newline sweep in 9 early files.

## 4. Process notes for Plan 2

- Keep the pre-flight plan scan + ledger ruling discipline (it caught 4 real plan defects before coding in Plan 1).
- Simulator destination on this machine: `name=iPhone 17 Pro,OS=27.0` (bare name is ambiguous across runtimes).
- `xcodegen generate` is a post-clone step (generated `Atrium.xcodeproj` is gitignored; `Atrium/Info.plist` is committed and regenerable from `project.yml`).
- Do not index raw SwiftData relationship arrays for order-sensitive assertions — they are unordered (Plan 1 Task 8 lesson).