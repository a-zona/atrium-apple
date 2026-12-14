# Device Followups: Tree-URL Fix + GPU Info Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the HTTP 400 when opening the quantization browser (percent-encoded slash in the HF tree URL) and surface the GPU name in the Device Info section.

**Architecture:** Two independent surgical fixes. Task 1 changes URL construction in `HFRepoFileService` to the raw repo-ID slash form (HF's canonical path form) and flips the unit test that pinned the wrong behavior. Task 2 adds an optional `gpuName` to `DeviceInfo` sourced from Metal (`MTLCopyAllDevices().first?.name`) and renders a conditional "GPU" row; NPU/ANE has no public iOS API and is intentionally absent.

**Tech Stack:** Swift 6 / URLSession (mock-tested) / Metal / Swift Testing / XcodeGen.

**Spec:** none — bugfix + mini-feature round (same pattern as the 2026-12-14 device-bugfixes plan). Root-cause evidence and the product decision are recorded below; approved by Dmitry in chat, 2026-12-14.

## Root causes & decisions (verified evidence)

- **400 root cause — reproduced live against the HF API on 2026-12-14:** the tree endpoint rejects percent-encoded repo ids:
  - `GET https://huggingface.co/api/models/bartowski%2FLlama-3.1-8B-Stheno-v3.4-GGUF/tree/main` → **400**
  - `GET https://huggingface.co/api/models/bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF/tree/main` → **200**
  - Reproduced on a second repo (`unsloth%2F…` → 400): systematic, not repo-specific.
  - Fix: build the path with the raw slash. HF repo ids are constrained to `[A-Za-z0-9._-]` per owner/name segment, so the raw form is canonical; characters outside alphanumerics + `.-_/` are still percent-encoded defensively.
- **GPU info decision:** GPU **name** via the Metal device (`MTLCopyAllDevices().first?.name`). GPU core count is not public, and a chip→cores table would be wrong (the same chip id ships with different core counts per product — M3 alone has 8/9/10-core variants). **NPU/ANE: no public iOS API exists — intentionally absent** (user informed and approved; do not add a placeholder row).
- iOS may report a generic "Apple GPU" name depending on OS version — display whatever Metal returns; a registry-ID refinement is a possible future follow-up only if the device pass shows it's needed.

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency. No new package dependencies.
- `Atrium.xcodeproj/` is generated and gitignored. **No new files are expected in this plan** — if none are added and `project.yml` is untouched, no `xcodegen generate` run is needed. If Task 2 requires a `project.yml` change (Metal framework), run `xcodegen generate` afterwards. Never hand-edit `project.pbxproj`.
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - The wholemodule override is a required command-line workaround (Xcode 27.2 batch-build defect); never move it into project settings.
  - NEVER use method-level `-only-testing` filters (false-green trap). Full suite only.
- All network code stays unit-testable WITHOUT network (injectable URLSession / mock URL protocols). The GPU getter is a pure local call — no test network.
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Verification claims in reports must cite the command that produced them (a past round shipped a false "verified" claim); if you touch end-of-file content, verify mechanically (`tail -c 1 <file> | xxd` → `0a`).
- Suite baseline entering this plan: 134 tests / 36 suites, green on `main` @ 451510b.

## Review Focus

The inputs/conditions below are the ones most likely to bite after this round; the pinning test is named in its task.

1. A regression to `%2F` encoding must fail the suite — the flipped URL test pins the raw-slash canonical form for a realistic id (dots + dashes + slash). (Task 1: `urlKeepsRepoIDSlashesRaw`.)
2. The full URL shape must stay exact (`…/api/models/<id>/tree/main`) — no stray encoding of the revision or path structure. (Task 1: same test asserts the exact full URL string.)
3. The `DeviceInfo` memberwise-init ripple: every construction site updated; existing DeviceInfo tests pass with only the added argument. (Task 2: suite compiles + existing tests green.)
4. The GPU row hides itself when `gpuName` is nil — no crash, no placeholder row; the tolerant test passes on simulator and device alike. (Task 2: `deviceInfoGPUNameIsNilOrNonEmpty` + manual device pass.)
5. Tests remain network-free: both tasks' runs are offline (mock URL protocol; pure local Metal call). (Both: the mandated suite command runs without connectivity.)

---

### Task 1: Fix the HF tree URL — raw repo-ID slashes

**Files:**
- Modify: `Atrium/Services/HFRepoFileService.swift` (URL building + doc comments)
- Modify: `AtriumTests/HFRepoFileServiceTests.swift` (flip the URL test)

**Interfaces:**
- Consumes: nothing.
- Produces: no API change — `files(repoID:revision:)` keeps its exact signature and behavior; only the request URL's slash form changes (internally). Nothing else in the app consumes this URL format (`HuggingFaceClient.downloadURL` is a separate path, unaffected).

- [ ] **Step 1: Write the failing test** — in `AtriumTests/HFRepoFileServiceTests.swift`, replace `urlPercentEncodesRepoID` with `urlKeepsRepoIDSlashesRaw`, keeping the existing mock-rig shape: call `files(repoID: "bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF")` (mock responds 200 with `[]`), then expect the recorded request URL to equal exactly:
  `https://huggingface.co/api/models/bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF/tree/main`

- [ ] **Step 2: Run the suite to verify it fails**

Run: the full-suite command from Global Constraints.
Expected: FAIL — the current implementation records the `%2F`-encoded URL, so the equality check fails.

- [ ] **Step 3: Implement**

In `HFRepoFileService`'s URL building, include `/` in the allowed charset so the repo-ID slash stays raw while anything else unusual is still encoded:

```swift
CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_/")
```

Apply the same charset to `revision` (callers pass "main"; slash-safe for future branch-style revisions). Update the surrounding doc comments to state: raw slash is HF's canonical path form; `%2F` in that segment is rejected with HTTP 400 (evidence recorded in the plan header).

- [ ] **Step 4: Run the full suite**

Expected: PASS (134 tests; the flipped test green, everything else unchanged). No files added → no `xcodegen generate` needed.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/HFRepoFileService.swift AtriumTests/HFRepoFileServiceTests.swift
git commit -m "fix: use raw repo-ID slashes in HF tree URL (%2F returns HTTP 400)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: GPU name in Device Info

**Files:**
- Modify: `Atrium/Services/DeviceInfoService.swift` (`DeviceInfo` struct + getter)
- Modify: `Atrium/Views/ModelLibraryView.swift` (Device Info section row)
- Modify: `AtriumTests/DeviceInfoServiceTests.swift` (construction sites + tolerant test)
- Possibly: `project.yml` — ONLY if `import Metal` fails to autolink (then run `xcodegen generate` after the change)

**Interfaces:**
- Consumes: nothing (Metal is a system framework).
- Produces: `DeviceInfo.gpuName: String?` — inserted **after `cpuType`** in the struct (memberwise-init order); a conditional "GPU" row in the Device Info section. NPU: intentionally absent (no public iOS API — see plan header).

- [ ] **Step 1: Write the failing test** — in `AtriumTests/DeviceInfoServiceTests.swift`:
  1. First `grep -rn "DeviceInfo(" Atrium AtriumTests` — update EVERY direct construction site (existing tests in this file) with the new `gpuName:` argument (`nil`, or a fixture value where the test's intent suggests one).
  2. Append the tolerant test:
  ```swift
  @Test func deviceInfoGPUNameIsNilOrNonEmpty() {
      let info = DeviceInfoService().getDeviceInfo()
      if let gpu = info.gpuName {
          #expect(!gpu.isEmpty)
      }
  }
  ```
  (Metal cannot be mocked without a protocol seam; this pins existence + non-emptiness without simulator/device flakiness. The actual name is verified in the user's device pass.)

- [ ] **Step 2: Run the suite to verify it fails**

Run: the full-suite command. Expected: FAIL — compile error, `gpuName` not defined.

- [ ] **Step 3: Implement**

`DeviceInfoService.swift`:
- `import Metal` at the top.
- Add `let gpuName: String?` to `DeviceInfo` directly after `cpuType`, with a doc comment: Metal device name (e.g. "Apple A18 Pro GPU"); nil when no Metal device is enumerable; NPU/ANE intentionally absent — no public iOS API.
- Add the getter and wire it into `getDeviceInfo()`:
  ```swift
  private func getGPUName() -> String? {
      MTLCopyAllDevices().first?.name
  }
  ```

`ModelLibraryView.swift` — in the Device Info section, directly after the CPU row:
```swift
if let gpuName = info.gpuName {
    LabeledContent("GPU") { Text(gpuName) }
}
```

If the build fails to autolink Metal: add it to the `Atrium` target in `project.yml` using XcodeGen's supported mechanism for system frameworks (check the XcodeGen schema/docs rather than guessing), then run `xcodegen generate`. Report this as a deviation note if you had to do it.

- [ ] **Step 4: Run the full suite**

Expected: PASS (135 tests). If `project.yml` changed: `xcodegen generate` first, then the suite.

- [ ] **Step 5: Record the simulator observation**

In your report, cite what `MTLCopyAllDevices().first?.name` returned on the iPhone 17 Pro simulator (run a tiny snippet via a temporary test log or `swift` REPL against the simulator if convenient — otherwise state that the tolerant test passed and the name will be confirmed in the device pass). Do NOT claim a device-side name you haven't observed.

- [ ] **Step 6: Commit**

```bash
git add Atrium/Services/DeviceInfoService.swift Atrium/Views/ModelLibraryView.swift AtriumTests/DeviceInfoServiceTests.swift
# plus project.yml ONLY if it changed
git commit -m "feat: show GPU name in device info (Metal device name)

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```