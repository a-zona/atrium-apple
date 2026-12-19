# Top-level Settings with About App — design (phase-12, #49)

## Intent

App info (version, llama.cpp version, GitHub link) currently lives in an
About sheet opened from Manage Models' toolbar — still buried inside model
management. The user wants a top-level **Settings** screen with an
**About App** section for now, structured so future sections (model defaults,
appearance, …) drop in trivially.

## User ruling

Settings entry = **a gear pinned at the lower-left of the sidebar/drawer**
(chosen over a top-toolbar item and over both). The app uses
NavigationSplitView: on iPad the drawer is a real sidebar; on iPhone it
collapses and the chat list fills the screen — the pinned bar reads correctly
in both forms.

## Current state (verified in source)

- `AboutView` (Atrium/Views/AboutView.swift, phase-10): centered VStack —
  "Atrium" title, `AppInfo.versionLine`, `llama.cpp \(AppInfo.llamaVersion)`,
  GitHub link; presented from `ModelLibraryView`'s `info.circle` toolbar
  button (~:277-285) via `@State showAbout` + sheet (~:298-300).
- `ChatListView`: the drawer — `List` with `.listStyle(.sidebar)`,
  `navigationTitle("Atrium")`, two toolbar buttons (Manage Models cube,
  New Chat compose), three sheets. No bottom bar.
- `AppInfo` service unchanged by this phase; its header comment references
  the About sheet and must be updated.
- `PrivacyView` is presented from `ChatDetailView` (~:395) — unrelated,
  untouched.

## Approach

**Chosen: repurpose the About content into a new `SettingsView`; gear bar
pinned via `safeAreaInset`.**

- New `Atrium/Views/SettingsView.swift`: `NavigationStack` + `List` with
  `Section("About App")` — `LabeledContent` rows for Version
  (`AppInfo.versionLine`), llama.cpp (`AppInfo.llamaVersion`), and a GitHub
  link row (`AppInfo.githubURL`); `navigationTitle("Settings")`; Done button
  (`.confirmationAction`) dismisses. Form-style rows (not AboutView's
  centered VStack) — Settings is a list surface that grows by adding sections;
  the About screen's vertical-centering idiom doesn't extend.
- `ChatListView`: `.safeAreaInset(edge: .bottom)` bar — gear button
  (`gearshape`, leading-aligned = lower-left corner per ruling),
  `accessibilityLabel("Settings")`, presents `SettingsView` as a sheet.
  Sheet (not push): consistent with Manage Models/Tag Editor presentation,
  and the drawer is a root surface on iPhone where a push stack would feel
  heavier than the content warrants.
- `ModelLibraryView`: remove the `info.circle` toolbar item, `@State
  showAbout`, and the AboutView sheet. Manage Models returns to hardware-only
  focus (phase-10's intent, completed).
- Delete `AboutView.swift` — its content is superseded by SettingsView's
  About section; keeping both means two surfaces to maintain. (Git history is
  the record.)
- `AppInfo.swift` header comment: "Surfaced in Manage Models' About sheet" →
  "Surfaced in Settings' About App section".

**Rejected alternatives:**
- *Keep AboutView, embed it inside Settings as a sub-page* — nested sheets
  for three rows; the content is trivially re-expressed as Form rows.
- *Toolbar gear instead of pinned bar* — user ruled it out (crowded top row;
  not where they envisioned it).
- *Settings as a sidebar List row* — competes with chat rows and tag pills;
  the corner gear is the conventional home for app-level settings.

## Rules and rulings

- Gear bar shows on the drawer in both split and collapsed forms (it is part
  of ChatListView, which IS the drawer/screen).
- Icon-only gear (no text label) in the bar — "gearbox at the left lower
  corner" per ruling; the accessibility label carries the name.
- Bar styling: thin, unobtrusive — icon button with standard padding,
  `.buttonStyle(.plain)`-class treatment consistent with the drawer's
  search-field button; no divider chrome unless the inset bar renders without
  one (judge on the device pass; spec stays silent).
- About section rows reuse the exact `AppInfo` values — nothing hardcoded
  (phase-7 invariant).
- No new unit tests (view wiring; repo convention). `AppInfoTests` untouched
  and must stay green. Suite baseline: 268 tests / 47 suites (259 + 9 skips),
  unchanged by this phase.

## Device pass (PR body)

- Gear bar visible at the drawer's lower-left on iPad (sidebar) and iPhone
  (collapsed); Settings opens; About section shows version, llama.cpp
  version, working GitHub link.
- Manage Models toolbar no longer has the info button; no About sheet
  remains anywhere else.

## Non-goals

- No new Settings sections beyond About App (structure allows them).
- No PrivacyView relocation (stays in its chat-menu home).
- No changes to AppInfo itself or its tests.