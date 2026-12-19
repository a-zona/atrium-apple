# Top-level Settings with About App — plan (phase-12, #49)

Spec: `docs/superpowers/specs/2026-12-19-top-level-settings-design.md`
(read it first — it carries the user ruling: gear pinned at the drawer's
lower-left, Settings sheet with an "About App" section.)

Verification command (always the FULL suite, never `-only-testing`):

```
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  SWIFT_COMPILATION_MODE=wholemodule
```

Baseline: 268 tests / 47 suites (259 passed + 9 env-gated skips). This phase
adds no tests (view wiring; repo convention) — counts must not change.
After adding or deleting files: `xcodegen generate`; never commit
`Atrium.xcodeproj`. Every file ends with a trailing newline.

---

## Task 1 — `SettingsView` + gear bar in the drawer

**Files:**
- Create `Atrium/Views/SettingsView.swift`
- Modify `Atrium/Views/ChatListView.swift`
- Run `xcodegen generate` (new file).

**SettingsView** (per spec): `NavigationStack` + `List`,
`navigationTitle("Settings")`, toolbar Done (`.confirmationAction`, dismiss
via `@Environment(\.dismiss)`), one `Section("About App")` with:
- `LabeledContent("Version") { Text(AppInfo.versionLine) }`
- `LabeledContent("llama.cpp") { Text(AppInfo.llamaVersion) }`
- GitHub link row: `Link("github.com/a-zona/atrium-apple", destination: AppInfo.githubURL)`
  styled consistently with the row (caption/secondary treatment optional —
  judge for visual consistency; values come from `AppInfo`, nothing
  hardcoded).
Doc comment: Settings (#49) — app-level settings; About App section first,
future sections append.

**ChatListView gear bar:** `.safeAreaInset(edge: .bottom)` on the drawer's
`List` — an HStack with a gear button (`Image(systemName: "gearshape")`)
leading-aligned (lower-left corner), `Spacer()`, modest horizontal/vertical
padding; `.accessibilityLabel("Settings")`; tap presents `SettingsView` via
`@State private var showSettings = false` + `.sheet(isPresented:)` (chain
after the existing sheets). Keep the bar visually unobtrusive per spec rules.

**Acceptance:** full suite green at 268/47; gear bar renders in the drawer;
Settings opens with the three About rows; no other behavior changes.

## Task 2 — Remove the About sheet from Manage Models; delete `AboutView`

**Files:**
- `Atrium/Views/ModelLibraryView.swift` — remove: the `info.circle`
  `ToolbarItem` (~:277-285, `accessibilityLabel("About")`), the
  `@State private var showAbout` declaration, and the
  `.sheet(isPresented: $showAbout) { AboutView() }` (~:298-300). Keep the
  Done button toolbar item and everything else untouched.
- Delete `Atrium/Views/AboutView.swift`.
- `Atrium/Services/AppInfo.swift` — header comment: "Surfaced in Manage
  Models' About sheet (#45); the production consumer is AboutView…" →
  "Surfaced in Settings' About App section (#49); the production consumer is
  SettingsView, plus the AppInfoTests unit tests."
- Run `xcodegen generate` (deleted file).

**Audit:** `grep -rn "AboutView\|showAbout" Atrium AtriumTests --include="*.swift"`
→ zero hits. `grep -rn "PrivacyView"` → untouched (chat-menu home).

**Acceptance:** full suite green at 268/47 (AppInfoTests unaffected);
Manage Models toolbar shows only Done; no About references remain anywhere.

---

## Sequencing

T1 → T2 (T2 deletes what T1 supersedes; order matters). Final whole-branch
review after T2, then PR + merge-if-green.