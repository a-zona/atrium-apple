# Quantization Browser & Live Metrics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make HuggingFace search results actionable (tap → quantization browser with fit badges and per-file download), add capability badges to search rows, fix the floating RAM badge covering the detail toolbar, and add live CPU / context / tok-s metrics.

**Architecture:** A new `HFRepoFileService` fetches per-repo file trees from the HF tree endpoint (the only endpoint returning file sizes); the model library VM gains repo-browsing state and BYO-shaped downloads for arbitrary GGUF files; the engine protocol gains a default-nil `contextUsage()` that `LlamaEngine` answers from its cached context without force-loading; `ChatViewModel` measures tokens/sec with throttled publishes; a `CPUUsageMonitor` samples system-wide CPU deltas at the badge's existing 5s tick.

**Tech Stack:** Swift 6 / SwiftUI / SwiftData, llama.cpp via the existing `LlamaContext` actor, Darwin `host_statistics`, URLSession (injectable), Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-14-quantization-browser-and-metrics-design.md`

## Global Constraints

- iOS 26.0+, Swift 6.0 strict concurrency, `TARGETED_DEVICE_FAMILY: 1,2` (project.yml). No new package dependencies.
- All network code must be unit-testable **without network**: injectable `URLSession`, following the `MockHuggingFaceURLProtocol` pattern in `AtriumTests/HuggingFaceSearchClientTests.swift`.
- `Atrium.xcodeproj/` is **generated and gitignored** (`.gitignore` line: `Atrium.xcodeproj/`). After adding or removing any file under `Atrium/` or `AtriumTests/`, run `xcodegen generate` from the repo root. **Never hand-edit `project.pbxproj`.**
- Test command (exact):
  `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
  - `SWIFT_COMPILATION_MODE=wholemodule` is a **required command-line override** (Xcode 27.2 incremental batch-build defect drops a secondary file's protocol conformance — "batch-path macro ghost"). Never change this in project settings.
  - **Never** use method-level `-only-testing:AtriumTests/Suite/method` filters — they can silently run 0 tests (false green). Run the full suite, or at most class-level filters verified to execute tests.
- Local-first: no analytics/telemetry. HuggingFace metadata is fetched on demand only, never in the background.
- Every commit message ends with:
  `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- `LanguageModelEngine` is the only engine contract `ChatViewModel` sees. Stats flow through the protocol; `MockLanguageModelEngine` stays unchanged.

## Review Focus

The spec implies these failure modes; the test that pins each is named in its task.

1. A repo with **no GGUF files**, a **404**, or malformed tree JSON must show an error or hint — never a crash or an unexplained empty list (Tasks 1, 4, 5; pinned by `fetchParsesTreeEntries` skip rules, `openRepoFilesReportsNotFound`, and the empty-state branch).
2. Quantization-label parsing must not false-positive on model names containing digits ("Qwen4-7B" must **not** yield "Q4") — stem fallback (Task 2; `quantizationLabelFallsBackToFilenameStem`, `qwenModelNameIsNotMisreadAsQuantization`).
3. Zero-piece generation (empty model reply) must leave tok/s **nil** — no division, no "0.0 tok/s" artifact (Task 6; `zeroPieceGenerationLeavesSpeedNil`).
4. The first CPU sample has no baseline → nil → badge shows RAM only (Task 7; `monitorReturnsNilOnFirstSample`).
5. Stats must not leak across chats/models: the view model is recreated by `ChatDetailView`'s `.id()` identity, so a fresh chat shows no stale tok/s (Task 6; asserted by per-VM construction in `ChatViewModelStatsTests`; strip persistence is a manual check).

---

### Task 1: HFRepoFileService — fetch a repo's file tree

**Files:**
- Create: `Atrium/Services/HFRepoFileService.swift`
- Test: `AtriumTests/HFRepoFileServiceTests.swift`

**Interfaces:**
- Consumes: nothing (first task).
- Produces:
  - `struct HFRepoFile: Sendable, Equatable { let path: String; let sizeBytes: Int64 }`
  - `struct HFRepoFileService: Sendable` with `init(session: URLSession = .shared)` and
    `func files(repoID: String, revision: String = "main") async throws -> [HFRepoFile]`
  - `HFRepoFileService.RepoFileError: Error, LocalizedError` — cases `invalidURL`, `networkError(Error)`, `notFound`, `badServerResponse(Int)`, `parsingError`

- [ ] **Step 1: Write the failing tests** — `AtriumTests/HFRepoFileServiceTests.swift`

Copy the mock-transport shape from `AtriumTests/HuggingFaceSearchClientTests.swift` (read it first): a `URLProtocol` subclass with a static route table, an ephemeral `URLSessionConfiguration` with `protocolClasses` set to the mock, and a recorded-last-URL hook. Tests (Swift Testing `@Test`, `#expect`):

1. `fetchParsesTreeEntries` — fixture:
   ```json
   [{"path":"model-Q4_K_M.gguf","size":300,"lfs":{"size":300}},{"path":"model-Q8_0.gguf","size":100},{"path":"README.md","size":10}]
   ```
   Expect exactly 3 `HFRepoFile`s in response order: `("model-Q4_K_M.gguf", 300)`, `("model-Q8_0.gguf", 100)`, `("README.md", 10)`. (Filtering to GGUF happens in the VM, Task 4 — the service returns everything with a size.)
2. `fetchFallsBackToLfsSizeAndSkipsSizelessEntries` — fixture `[{"path":"a.gguf","lfs":{"size":42}},{"path":"b.gguf"}]` → one file `("a.gguf", 42)`; the entry without any size is skipped (an unsized file can't be graded or space-checked).
3. `urlPercentEncodesRepoID` — call with `"bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF"`; expect the recorded URL to be `https://huggingface.co/api/models/bartowski%2FLlama-3.1-8B-Stheno-v3.4-GGUF/tree/main` (slash encoded, dots/dashes preserved).
4. `throwsNotFoundOn404` — route 404 → `RepoFileError.notFound`.
5. `throwsBadServerResponseOn500` — route 500 → `.badServerResponse(500)`.
6. `throwsParsingErrorOnInvalidJSON` — route 200 with `Data("not json".utf8)` → `.parsingError`.
7. `networkErrorWrapsTransportFailure` — mock throws `URLError(.notConnectedToInternet)` → `.networkError`.

- [ ] **Step 2: Run tests to verify they fail** (compile error: type not defined)

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule`
Expected: build failure — `cannot find type 'HFRepoFileService'`.

- [ ] **Step 3: Implement `Atrium/Services/HFRepoFileService.swift`**

- `HFRepoFile` exactly as in Interfaces.
- URL building: `repoID.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_"))`, then `URL(string: "https://huggingface.co/api/models/\(encoded)/tree/\(revision)")!`; nil → `.invalidURL`. Percent-encode `revision` the same way (defensive; "main" is already safe).
- Request: `session.data(from: url)`. Non-200: 404 → `.notFound`, else `.badServerResponse(statusCode)`. Transport throw → `.networkError`.
- Parsing (static, internal — mirror `HuggingFaceSearchClient.parse` testability): top level must be `[[String: Any]]` else `.parsingError`. Per entry: `path` must be a non-empty `String` (skip entry otherwise — e.g. unexpected shapes); size = `(entry["size"] as? NSNumber)?.int64Value ?? ((entry["lfs"] as? [String: Any])?["size"] as? NSNumber)?.int64Value`; entry without size is skipped.
- `RepoFileError` conforms to `LocalizedError` with short user-facing `errorDescription` per case (style: match `HuggingFaceSearchClient.SearchError`).
- The service returns **all** sized files; GGUF filtering is Task 4's job.

- [ ] **Step 4: Run `xcodegen generate`, then the full test suite**

Expected: PASS (new tests green, existing 100 unchanged).

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/HFRepoFileService.swift AtriumTests/HFRepoFileServiceTests.swift
git commit -m "feat: add HF repo file-tree service with sizes

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: Quantization labels + file-size fit grading

**Files:**
- Create: `Atrium/Services/QuantizationLabel.swift`
- Modify: `Atrium/Services/FitGrader.swift`
- Test: `AtriumTests/QuantizationLabelTests.swift` (create), `AtriumTests/FitGraderTests.swift` (append)

**Interfaces:**
- Consumes: `DeviceProfile`, `DeviceFit` (existing).
- Produces:
  - `enum QuantizationLabel { static func parse(fromFilename filename: String) -> String }`
  - `FitGrader.nominalKVBytes: Int64` (value `512_000_000`)
  - `FitGrader.grade(fileSizeBytes: Int64, profile: DeviceProfile) -> DeviceFit`
  - `FitGrader.grade(requiredBytes:availableRAMBytes:) -> DeviceFit` (extracted core; used by both entry- and file-based grading)

- [ ] **Step 1: Write the failing tests**

`AtriumTests/QuantizationLabelTests.swift` (all `parse(fromFilename:)` → expected):

| input | expected |
|---|---|
| `"Llama-3.1-8B-Stheno-v3.4-Q4_K_M.gguf"` | `"Q4_K_M"` |
| `"llama-3-8b.iq2_m.gguf"` | `"iq2_m"` (case preserved as matched) |
| `"Qwen2.5-7B-Instruct-UD-Q4_K_XL.gguf"` | `"UD-Q4_K_XL"` |
| `"model-f16.gguf"` | `"f16"` |
| `"model-BF16.gguf"` | `"BF16"` |
| `"subdir/model-Q8_0.gguf"` | `"Q8_0"` (path tolerated) |
| `"weights.gguf"` | `"weights"` (stem fallback) |
| `"README"` | `"README"` (no extension, no match) |

`AtriumTests/FitGraderTests.swift` — append (reuse the file's existing `DeviceProfile` fixture style; these numbers assume `availableRAMBytes = 8_000_000_000`):

- `fileGradingGreatBelowFortyFivePercent`: `grade(fileSizeBytes: 2_000_000_000, ...)` → `.great` (required = 2.0 GB + 0.25 GB overhead + 0.512 GB nominal KV = 2.762 GB ≤ 45% of 8 GB = 3.6 GB).
- `fileGradingUsableBelowSeventyFivePercent`: `3_000_000_000` → required 3.762 GB → `.usable` (> 3.6 GB, ≤ 6.0 GB).
- `fileGradingNotRecommendedAboveSeventyFivePercent`: `6_000_000_000` → required 6.762 GB → `.notRecommended`.
- All existing entry-based tests must pass **unchanged**.

- [ ] **Step 2: Run tests to verify they fail**

Run: the full-suite command from Global Constraints. Expected: compile error (`QuantizationLabel`, `grade(fileSizeBytes:)` undefined).

- [ ] **Step 3: Implement**

`QuantizationLabel.parse(fromFilename:)`:
- Work on `(filename as NSString).lastPathComponent`.
- One case-insensitive `NSRegularExpression` (anchor to the string, search for first match), alternation **in this order**:
  1. `UD-(?:IQ|Q)\d+(?:_[A-Z0-9]+)+`
  2. `(?:IQ|Q)\d+(?:_[A-Z0-9]+)+` — requires at least one `_`-segment so "Qwen4" (no digit directly after Q, no `_` segment) can never match
  3. `(?<![A-Za-z0-9])(?:F16|F32|BF16)(?![A-Za-z0-9])`
- Return the matched range's substring **verbatim** (case preserved). No match → the last path component with its extension removed (`(name as NSString).deletingPathExtension`); if that's empty, return the original input.

`FitGrader` changes:
- Add `static let nominalKVBytes: Int64 = 512_000_000` with a comment: nominal 4K-context KV for the 7–9B class; larger models are dominated by file size, smaller ones grade slightly conservative (safe side).
- Extract the threshold comparison from `grade(entry:profile:)` into
  `static func grade(requiredBytes: Int64, availableRAMBytes: Int64) -> DeviceFit`
  preserving the **exact** existing behavior, including the `.notRecommended("Needs ~X MB; ~Y MB available")` message format (existing tests assert it).
- `grade(entry:profile:)` becomes: compute `requiredBytes` as today, delegate to the extracted core.
- Add `static func grade(fileSizeBytes: Int64, profile: DeviceProfile) -> DeviceFit` = delegate with `requiredBytes = fileSizeBytes + runtimeOverheadBytes + nominalKVBytes`.

- [ ] **Step 4: Run `xcodegen generate`, then the full test suite**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/Services/QuantizationLabel.swift Atrium/Services/FitGrader.swift AtriumTests/QuantizationLabelTests.swift AtriumTests/FitGraderTests.swift
git commit -m "feat: add quantization label parsing and file-size fit grading

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 3: pipeline tag + capability badges on search results

**Files:**
- Modify: `Atrium/Services/HuggingFaceSearchClient.swift` (add `pipelineTag` field + parse + `Hashable` conformance)
- Create: `Atrium/Services/CapabilityBadges.swift`
- Test: `AtriumTests/HuggingFaceSearchClientTests.swift` (append), `AtriumTests/CapabilityBadgesTests.swift` (create)

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `HuggingFaceSearchResult.pipelineTag: String?` — inserted **after `likes`** in the struct (memberwise-init order); struct and nested `Sibling` gain `Hashable` (needed by Task 5's `navigationDestination(item:)`)
  - `enum CapabilityBadges { static func badges(pipelineTag: String?, tags: [String]) -> [String] }`

- [ ] **Step 1: Write the failing tests**

`AtriumTests/CapabilityBadgesTests.swift`:

| pipelineTag | tags | expected |
|---|---|---|
| `"text-generation"` | `["gguf", "llama"]` | `["Text generation", "GGUF"]` |
| `"image-text-to-text"` | `["vision"]` | `["Multimodal", "Vision"]` |
| `nil` | `["audio", "tool-use"]` | `["Audio", "Tools"]` |
| `"text-to-image"` | `["gguf", "vision", "audio", "tool"]` | `["Image generation", "GGUF", "Vision"]` (cap 3) |
| `"vision"` | `["vision"]` | `["Vision"]` (dedup — humanized pipeline badge collides with the Vision chip; the original "text-generation" row was vacuous: that tag matches no chip needle, so the guard never fired) |
| `nil` | `[]` | `[]` |
| `"unknown-pipeline-xyz"` | `[]` | `["Unknown pipeline xyz"]` (humanize fallback) |

`AtriumTests/HuggingFaceSearchClientTests.swift` — append `parseReadsPipelineTag`: inline fixture array with one object carrying `"pipeline_tag": "text-generation"` → `results[0].pipelineTag == "text-generation"`; second object without the key → `nil`. Do **not** modify existing fixtures.

- [ ] **Step 2: Update every direct construction site**

Run `grep -rn "HuggingFaceSearchResult(" Atrium AtriumTests` — every site (client `parse`, any test seeding results) must pass the new `pipelineTag:` argument (tests that don't care: `pipelineTag: nil`). Adding the field breaks the memberwise init everywhere until then.

- [ ] **Step 3: Run tests to verify they fail**

Full-suite command. Expected: compile errors (new API).

- [ ] **Step 4: Implement**

`HuggingFaceSearchResult`:
- Add `let pipelineTag: String?` after `likes`; parse `object["pipeline_tag"] as? String` in `parse(models:)`.
- Conform `HuggingFaceSearchResult` and `Sibling` to `Hashable` (all stored members are Hashable; no custom implementation needed).

`CapabilityBadges.badges(pipelineTag:tags:)`:
- Pipeline badge (first, if `pipelineTag` non-nil and non-empty): dictionary lookup
  `["text-generation": "Text generation", "image-text-to-text": "Multimodal", "automatic-speech-recognition": "Speech-to-text", "text-to-image": "Image generation"]`;
  fallback humanize: replace `-` with `" "`, capitalize the first word's first character (everything else verbatim).
- Chips, scanned in fixed whitelist order **GGUF, Vision, Audio, Tools**, at most one chip per whitelist entry, derived from `tags` lowercased with `contains`:
  - GGUF: contains `"gguf"`
  - Vision: contains `"vision"`
  - Audio: contains `"audio"` or `"speech"`
  - Tools: contains `"tool"` or `"function-calling"`
- Skip a chip whose string already appears in the list (dedup). Append at most **2** chips; total list ≤ 3.

- [ ] **Step 5: Run `xcodegen generate`, then the full test suite**

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Atrium/Services/HuggingFaceSearchClient.swift Atrium/Services/CapabilityBadges.swift AtriumTests/HuggingFaceSearchClientTests.swift AtriumTests/CapabilityBadgesTests.swift
git commit -m "feat: add pipeline tag and capability badges to HF search results

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 4: repo-browsing state + search downloads in ModelLibraryViewModel

**Files:**
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift`
- Test: `AtriumTests/ModelLibraryRepoFilesTests.swift` (create)

**Interfaces:**
- Consumes (Tasks 1–2): `HFRepoFileService.files(repoID:)`, `HFRepoFile`, `QuantizationLabel.parse(fromFilename:)`, `FitGrader.grade(fileSizeBytes:profile:)`, `FitGrader.runtimeOverheadBytes`.
- Produces (Task 5's UI binds to exactly these):
  - init parameter `repoFileService: HFRepoFileService = HFRepoFileService()` — added **after** `searchClient`
  - `private(set) var repoFiles: [HFRepoFile]?`, `private(set) var isLoadingRepoFiles: Bool`, `private(set) var repoFilesError: String?`
  - `func openRepoFiles(repoID: String) async`, `func closeRepoFiles()`
  - `var ggufFiles: [HFRepoFile]`
  - `func fit(forFile file: HFRepoFile) -> DeviceFit`
  - `func searchDownloadID(file: HFRepoFile, repoID: String) -> String`
  - `func startSearchDownload(_ file: HFRepoFile, repoID: String)`

- [ ] **Step 1: Write the failing tests** — `AtriumTests/ModelLibraryRepoFilesTests.swift`

Build the VM the way `ModelLibrarySearchTests.swift` does (read it first): mock-URL-protocol session for the file service, temp-directory `ModelRegistry`, and a `DownloadManager` — for the download test, reuse whatever mock transport `DownloadManagerTests`/`ModelLibraryViewModelTests` use for BYO/catalog downloads; if none exists, cancel the task immediately after `startSearchDownload` returns (the task is registered synchronously) and assert the state transition. Tests:

1. `openRepoFilesPopulatesSortedGGUFFiles` — tree fixture with `b.gguf` (300), `a.gguf` (100), `c.gguf` (200), `README.md` (10) → after `await vm.openRepoFiles(repoID: "o/r")`: `repoFiles?.count == 4`, `ggufFiles.map(\.sizeBytes) == [100, 200, 300]`, `isLoadingRepoFiles == false`, `repoFilesError == nil`.
2. `openRepoFilesReportsNotFound` — route 404 → `repoFiles == nil`, `repoFilesError != nil`, `isLoadingRepoFiles == false`.
3. `startSearchDownloadRegistersTaskWithExpectedID` — file `model-Q4_K_M.gguf` (size 5_000_000_000) in repo `"bartowski/Llama-3.1-8B-Stheno-v3.4-GGUF"`:
   - `vm.searchDownloadID(file:repoID:) == "hf-bartowski-Llama-3.1-8B-Stheno-v3.4-GGUF-model-Q4_K_M.gguf"`
   - after `vm.startSearchDownload(file, repoID: ...)`: `vm.tasks[id] != nil` with non-terminal state; then `vm.cancelDownload(id: id)` → terminal (`.cancelled`).
4. `closeRepoFilesResetsState` — after a successful open, `closeRepoFiles()` clears `repoFiles`, error, loading flag.

- [ ] **Step 2: Run tests to verify they fail**

Full-suite command. Expected: compile errors.

- [ ] **Step 3: Implement in `ModelLibraryViewModel.swift`**

- Store `repoFileService` (init param with default, after `searchClient`; `makeDefault()` needs no change).
- State + methods exactly per Interfaces:
  - `openRepoFiles(repoID:)`: `isLoadingRepoFiles = true; repoFilesError = nil; repoFiles = nil` → `do { repoFiles = try await repoFileService.files(repoID: repoID) } catch { repoFiles = nil; repoFilesError = error.localizedDescription }` → `isLoadingRepoFiles = false`.
  - `closeRepoFiles()`: reset all three to nil/false.
  - `ggufFiles`: `(repoFiles ?? []).filter { $0.path.lowercased().hasSuffix(".gguf") }.sorted { $0.sizeBytes < $1.sizeBytes }`.
  - `fit(forFile:)`: `FitGrader.grade(fileSizeBytes: file.sizeBytes, profile: profile)`.
  - `searchDownloadID(file:repoID:)`: `"hf-" + repoID.replacingOccurrences(of: "/", with: "-") + "-" + lastPathComponent(file.path).replacingOccurrences(of: "/", with: "-")`.
  - `startSearchDownload(_ file:repoID:)`: mirror `addBYO`'s structure exactly — duplicate guard on non-terminal task; `HuggingFaceClient.downloadURL(repoID: repoID, revision: "main", filename: filename)` in `try?` with `logger.error` on nil; `DownloadDescriptor(id: sourceURL: destinationURL: registry.modelsRootURL().appendingPathComponent("\(id)/\(filename)"), expectedSHA256: nil, requiredFreeBytes: file.sizeBytes + FitGrader.runtimeOverheadBytes, model: InstalledModel(id: id, displayName: "\(QuantizationLabel.parse(fromFilename: file.path)) · \(repoID)", repoID: repoID, revision: "main", filename: filename, sizeBytes: 0, localPath: "", installedAt: .now, source: "huggingface", catalogID: nil, contextLength: 4096))`; same `Task { downloadManager.start... refresh() ... }` error-handling block as BYO (`sizeBytes: 0` matches the catalog/BYO pattern — the download manager records the real size on completion).

- [ ] **Step 4: Run `xcodegen generate`, then the full test suite**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Atrium/ViewModels/ModelLibraryViewModel.swift AtriumTests/ModelLibraryRepoFilesTests.swift
git commit -m "feat: add repo file browsing and search-result downloads to model library

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 5: quantization browser UI + tappable search rows + capability chips

**Files:**
- Create: `Atrium/Views/RepoQuantizationsView.swift`
- Modify: `Atrium/Views/ModelLibraryView.swift`

**Interfaces:**
- Consumes (Tasks 3–4): `HuggingFaceSearchResult` (now `Hashable`, with `pipelineTag`), `CapabilityBadges.badges(pipelineTag:tags:)`, VM state `isLoadingRepoFiles` / `repoFilesError` / `ggufFiles` / `fit(forFile:)` / `searchDownloadID(file:repoID:)` / `startSearchDownload(_:repoID:)` / `tasks` / `installed`, `QuantizationLabel.parse(fromFilename:)`, `DeviceFit`.
- Produces: `RepoQuantizationsView` (push destination); shared `DeviceFitBadge` view used by both library rows.

No new unit tests (view logic is thin; VM behavior is covered by Task 4). The verification cycle is: build + full suite green + the manual checklist below recorded in the implementer's report.

- [ ] **Step 1: Extract the shared fit badge**

In `ModelLibraryView.swift`, add:

```swift
struct DeviceFitBadge: View {
    let fit: DeviceFit
    var body: some View { /* same Label/icon/color/output as today's fitBadge(entry:) */ }
}
```

Move the three-case rendering (Runs great / Usable / reason) verbatim into it; `fitBadge(entry:)` delegates: `DeviceFitBadge(fit: viewModel.fit(for: entry))`. Visual output must be identical.

- [ ] **Step 2: Make search rows tappable + add capability chips**

In `ModelLibraryView`:
- `@State private var selectedRepo: HuggingFaceSearchResult?`
- Wrap `searchResultRow`'s content in `Button { selectedRepo = result } label: { ... }.buttonStyle(.plain)` (keep the existing VStack layout; add the chip row below the subtitle):
  ```swift
  HStack(spacing: 4) {
      ForEach(CapabilityBadges.badges(pipelineTag: result.pipelineTag, tags: result.tags), id: \.self) { badge in
          Text(badge)
              .font(.caption2)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Color(.systemGray5), in: Capsule())
      }
  }
  ```
  (Chips render only when the list is non-empty.) Remove the two stale TODO comments in the row.
- Add to the `List`:
  ```swift
  .navigationDestination(item: $selectedRepo) { result in
      RepoQuantizationsView(viewModel: viewModel, repo: result)
  }
  ```

- [ ] **Step 3: Create `RepoQuantizationsView.swift`**

```swift
struct RepoQuantizationsView: View {
    let viewModel: ModelLibraryViewModel
    let repo: HuggingFaceSearchResult
```

- `.task { await viewModel.openRepoFiles(repoID: repo.id) }`; `.navigationTitle(repo.id)` with `.navigationBarTitleDisplayMode(.inline)` (repo ids are long).
- `List` with four states, in order:
  1. `viewModel.isLoadingRepoFiles || (viewModel.repoFiles == nil && viewModel.repoFilesError == nil)` → `ProgressView("Loading files...")` (the second clause covers the first frame before `.task` fires, so the hint never flashes)
  2. `let error = viewModel.repoFilesError` → error text + `Button("Try again") { Task { await viewModel.openRepoFiles(repoID: repo.id) } }`
  3. `viewModel.ggufFiles.isEmpty` → `"No GGUF files in this repo."` + secondary caption `"Quantized repos usually end in -GGUF (e.g. bartowski/..., unsloth/...)."`. (Note: state 3 is reached only when not loading and no error — `ggufFiles` is empty while `repoFiles` may still hold non-GGUF files.)
  4. Else `ForEach(viewModel.ggufFiles, id: \.path)` rows.
- Row layout (mirrors `catalogRow`): `HStack` → `VStack(alignment: .leading, spacing: 2)`: `Text(QuantizationLabel.parse(fromFilename: file.path)).font(.body)`; `Text("\(sizeString(file.sizeBytes)) · \(file.path)").font(.caption2).foregroundStyle(.secondary)` (ByteCountFormatter `.file` countStyle, same as `sttSizeFormatter`); `DeviceFitBadge(fit: viewModel.fit(forFile: file))`. Trailing: search download control (below) + when a task is `.downloading(let fraction)`, a `ProgressView(value: fraction)` under the row (same pattern as catalog rows).
- Search download control:
  ```swift
  let id = viewModel.searchDownloadID(file: file, repoID: repo.id)
  let installed = viewModel.installed.contains { $0.id == id }
  let task = viewModel.tasks[id]
  ```
  installed → checkmark.circle.fill; non-terminal task → `Button("Cancel") { viewModel.cancelDownload(id: id) }` bordered; else `Button("Download") { viewModel.startSearchDownload(file, repoID: repo.id) }` borderedProminent. (Reuse the same visual grammar as `downloadControl`; a failed task shows its message in red caption like catalog rows.)

- [ ] **Step 4: Build + full suite**

Run: `xcodegen generate` then the full-suite command. Expected: PASS, no regressions.

- [ ] **Step 5: Manual checklist (record results in the report)**

Simulator (iPhone 17 Pro + an iPad destination if available): search "bartowski llama" → rows show pipeline/chip badges → tap a GGUF repo → files load sorted smallest-first with fit badges → Download starts a task (cancel works) → after completion the model appears under Installed. A non-GGUF repo (e.g. a `transformers` repo) shows the hint row. A 404-ing repo id shows the error + Try again.

- [ ] **Step 6: Commit**

```bash
git add Atrium/Views/RepoQuantizationsView.swift Atrium/Views/ModelLibraryView.swift
git commit -m "feat: quantization browser, tappable search rows, capability chips

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 6: generation stats — context usage + tokens/sec

**Files:**
- Modify: `Atrium/Engine/LanguageModelEngine.swift` (ContextUsage + protocol + default extension)
- Modify: `Atrium/Engine/LlamaContext.swift` (usage accessor; live `nCur` if needed)
- Modify: `Atrium/Engine/LlamaEngine.swift` (cached-context lookup + protocol impl)
- Modify: `Atrium/ViewModels/ChatViewModel.swift` (speed/context publishing)
- Modify: `Atrium/Views/ChatDetailView.swift` (stats strip)
- Test: `AtriumTests/ChatViewModelStatsTests.swift` (create)

**Interfaces:**
- Consumes: `ChatRequest` (existing).
- Produces:
  - `struct ContextUsage: Sendable, Equatable { let usedTokens: Int; let maxTokens: Int }` (declared in `LanguageModelEngine.swift`)
  - `LanguageModelEngine.contextUsage() async -> ContextUsage?` — protocol requirement with a **default-`nil` extension** (MockLanguageModelEngine untouched)
  - `LlamaContext.usage() -> ContextUsage` (actor method)
  - `ContextCache.cachedContext(for engine: LlamaEngine) -> LlamaContext?` — returns the cached context **only if the path matches; never creates/loads**
  - `ChatViewModel.generationSpeed: Double?` (tokens/sec, `private(set)`), `ChatViewModel.contextUsage: ContextUsage?` (`private(set)`)

- [ ] **Step 1: Write the failing tests** — `AtriumTests/ChatViewModelStatsTests.swift`

Copy the VM-construction setup (Chat + in-memory ModelContext container) from `ChatViewModelTests.swift` — read it first. Stub engine in the test file:

```swift
private struct StubStatsEngine: LanguageModelEngine {
    var displayName: String = "Stub"
    var pieces: [String] = ["alpha", "beta", "gamma", "delta", "epsilon"]
    var usage: ContextUsage? = ContextUsage(usedTokens: 123, maxTokens: 4096)
    var delayNanoseconds: UInt64 = 5_000_000
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for piece in pieces {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                    continuation.yield(piece)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func contextUsage() async -> ContextUsage? { usage }
}
```

Tests (`vm.draft = "hi"; await vm.send()` flow):
1. `speedAndContextPublishedAfterGeneration` — stub with 5 pieces → `vm.generationSpeed != nil && vm.generationSpeed! > 0` (loose bound only — timing-dependent; do **not** assert an upper bound), `vm.contextUsage == ContextUsage(usedTokens: 123, maxTokens: 4096)`.
2. `zeroPieceGenerationLeavesSpeedNil` — `pieces: []` → `vm.generationSpeed == nil`; `vm.contextUsage` still equals the stub usage (final context publish runs regardless).
3. `defaultContextUsageIsNil` — `MockLanguageModelEngine` (does not implement `contextUsage`) → after generation `vm.contextUsage == nil` and `vm.generationSpeed != nil`.

- [ ] **Step 2: Run tests to verify they fail**

Full-suite command. Expected: compile errors.

- [ ] **Step 3: Engine seam**

`LanguageModelEngine.swift`: add `ContextUsage` + the protocol requirement + default extension exactly per Interfaces. Order: struct, protocol, extension.

`LlamaContext.swift`: read the whole file first. Add
`func usage() -> ContextUsage { ContextUsage(usedTokens: Int(nCur), maxTokens: Int(nCtx)) }`
(whatever the stored property names are — confirm by reading). **Verify `nCur` is incremented for every accepted generated token during `completionLoop`**; if it is only set at `completionInit`, add the increment where the sampler accepts a token, preserving the `nCur >= nLen` guard semantics. If `nCtx` isn't stored, store it in init. Existing `LlamaEngineTests` must stay green.

`LlamaEngine.swift`: add to `ContextCache`:
```swift
func cachedContext(for engine: LlamaEngine) -> LlamaContext? {
    lock.lock(); defer { lock.unlock() }
    return path == engine.modelURL.path ? context : nil
}
```
and to `LlamaEngine`:
```swift
func contextUsage() async -> ContextUsage? {
    guard let context = Self.contextCache.cachedContext(for: self) else { return nil }
    return await context.usage()
}
```
Never load a model just to answer stats — nil when not loaded.

- [ ] **Step 4: ChatViewModel publishing**

Add `private(set) var generationSpeed: Double?` and `private(set) var contextUsage: ContextUsage?`.

In `runGeneration()`:
- Before the loop: `let start = Date()`, `var pieceCount = 0`, `var lastPublish = Date()`.
- Inside the `for try await token in engine.generate(...)` loop, **before** filtering: `pieceCount += 1`. Then throttled publish:
  ```swift
  let now = Date()
  if now.timeIntervalSince(lastPublish) >= 0.5 {
      lastPublish = now
      publishSpeed(start: start, pieceCount: pieceCount)
      contextUsage = await engine.contextUsage()
  }
  ```
- After the `do/catch` structure completes normally **and** in the `CancellationError` branch (both paths persist partial output; both should publish final stats): `publishSpeed(start: start, pieceCount: pieceCount)` then `contextUsage = await engine.contextUsage()`. (The `catch` error branch leaves stats untouched — the error banner is the user's signal.)
- Helper (synchronous, no await):
  ```swift
  private func publishSpeed(start: Date, pieceCount: Int) {
      guard pieceCount > 0 else { return }
      let seconds = Date().timeIntervalSince(start)
      guard seconds > 0.001 else { return }
      generationSpeed = Double(pieceCount) / seconds
  }
  ```
- Do **not** reset `generationSpeed`/`contextUsage` in `send()` — the last value persists into the next generation until the first publish (spec decision 9/11); a fresh chat gets a fresh VM via `.id()`, so nothing leaks across chats.
- Count **engine pieces** (pre-filter): the unit is what the engine yielded, including pieces that are pure special tokens.

- [ ] **Step 5: Stats strip in ChatDetailView**

Read the `.safeAreaInset(edge: .bottom)` block (around lines 142–176). Insert as the **first** child of its `VStack(spacing: 0)` — above everything else in the bottom inset:

```swift
if vm.isGenerating || vm.generationSpeed != nil || vm.contextUsage != nil {
    HStack(spacing: 8) {
        if let usage = vm.contextUsage {
            Text("ctx \(usage.usedTokens)/\(usage.maxTokens)")
                .font(.caption2).foregroundStyle(.secondary)
        }
        if let speed = vm.generationSpeed {
            Text(String(format: "%.1f tok/s", speed))
                .font(.caption2).foregroundStyle(.secondary)
        }
        Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 2)
}
```

- [ ] **Step 6: Run `xcodegen generate`, then the full test suite**

Expected: PASS (including all existing ChatViewModel/LlamaEngine tests).

- [ ] **Step 7: Commit**

```bash
git add Atrium/Engine/LanguageModelEngine.swift Atrium/Engine/LlamaContext.swift Atrium/Engine/LlamaEngine.swift Atrium/ViewModels/ChatViewModel.swift Atrium/Views/ChatDetailView.swift AtriumTests/ChatViewModelStatsTests.swift
git commit -m "feat: show context usage and tokens-per-second during generation

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 7: CPU utilization + floating badge upgrade & reposition

**Files:**
- Create: `Atrium/Services/CPUUsageMonitor.swift`
- Modify: `Atrium/Views/FloatingBadgeView.swift`
- Test: `AtriumTests/CPUUsageMonitorTests.swift` (create)

**Interfaces:**
- Consumes: nothing (DeviceInfo untouched — the badge composes the two sources).
- Produces:
  - `struct CPUTicks: Sendable, Equatable { var user: UInt32; var system: UInt32; var idle: UInt32; var nice: UInt32 }`
  - `enum CPUUsageMath { static func usage(previous: CPUTicks, current: CPUTicks) -> Double? }` — `1 − idleΔ/totalΔ` clamped to 0...1; nil when totalΔ ≤ 0
  - `final class CPUUsageMonitor: @unchecked Sendable` — `init(provider: @escaping @Sendable () -> CPUTicks? = hostCPUTicks)`, `func usage() -> Double?` (nil on first sample)
  - `func hostCPUTicks() -> CPUTicks?` (file-private or internal)

- [ ] **Step 1: Write the failing tests** — `AtriumTests/CPUUsageMonitorTests.swift`

1. `mathComputesBusyFraction` — previous `(user: 0, system: 0, idle: 0, nice: 0)`, current `(300, 100, 600, 0)` → `0.4` (totalΔ 1000, idleΔ 600). Use `#expect(abs(result - 0.4) < 0.0001)`.
2. `mathReturnsNilOnZeroDelta` — identical ticks → nil.
3. `mathClampsToUnitRange` — current idle **less** than previous idle (negative Δ) → result clamped, `0.0 <= result <= 1.0`.
4. `monitorReturnsNilOnFirstSample` — scripted provider returning `[t1, t2, t3]` in order (a small class with an index + lock, or an array captured by a `@Sendable` box): first `usage()` → nil.
5. `monitorUsesConsecutiveSamples` — continue the scripted provider: second `usage()` == `CPUUsageMath.usage(previous: t1, current: t2)`; third == math(t2, t3).
6. `monitorKeepsPreviousOnNilSample` — provider returns `[nil, t1, t2]`: first → nil; second → nil (no baseline yet); third == math(t1, t2). (A nil provider result must not consume the baseline.)

- [ ] **Step 2: Run tests to verify they fail**

Full-suite command. Expected: compile errors.

- [ ] **Step 3: Implement `Atrium/Services/CPUUsageMonitor.swift`**

- `CPUUsageMath.usage`: convert ticks to `Int64` before subtracting (UInt32 wraparound safety); `total = userΔ + systemΔ + idleΔ + niceΔ`; `guard total > 0 else { return nil }`; `1 − Double(idleΔ)/Double(total)`, clamped `min(1, max(0, …))`.
- `CPUUsageMonitor`: `final class … @unchecked Sendable` with an `NSLock` (mirrors the `ContextCache`/`YieldFlag` pattern in LlamaEngine.swift — sound because every access takes the lock). `usage()`: take lock → `guard let current = provider() else { return nil }` → capture `previous` → set `previous = current` → release lock → compute with `CPUUsageMath`. A nil provider result leaves `previous` untouched.
- `hostCPUTicks()`: system-wide ticks via `host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, …)` with the same rebound-pointer dance as `DeviceInfoService.getRamUsed()`'s `task_info` call; read `cpu_ticks` at the `CPU_STATE_USER` / `CPU_STATE_SYSTEM` / `CPU_STATE_IDLE` / `CPU_STATE_NICE` indices. If that binding fights the importer, `host_processor_info` with the `HOST_CPU_LOAD_INFO` flavor is an equally valid source — anything system-wide works; the math and monitor are what the tests pin. Failure → nil.
- No new imports beyond `Foundation` + `Darwin`.

- [ ] **Step 4: Upgrade + reposition `FloatingBadgeView`**

- Add `private let cpuMonitor = CPUUsageMonitor()` (a `let` on the view persists per view identity, same as the existing `deviceInfoService`) and `@State private var cpuUsage: Double?`.
- In the existing 5s `.task` loop, after refreshing `deviceInfo`: `cpuUsage = cpuMonitor.usage()`.
- Badge label: keep `RAM x/y GB`, append `" · CPU \(Int((cpuUsage * 100).rounded()))%"` when `cpuUsage != nil` (single `Text`, built via a small private helper).
- **Reposition**: change the top padding from `.padding(.top, 8)` to `.padding(.top, 52)` — 44 pt toolbar + 8 pt gap — so the badge sits just below the nav bar instead of over the `ellipsis.circle` menu (ChatDetailView) and the sidebar's toolbar buttons. Do not change the ZStack alignment in RootView.

- [ ] **Step 5: Run `xcodegen generate`, then the full test suite**

Expected: PASS.

- [ ] **Step 6: Manual check (record in report)**

Simulator: badge renders below the toolbar (iPhone 17 Pro portrait + landscape), CPU % appears after the second tick (~10s) and changes during load; RAM text unchanged. Real-device confirmation of the toolbar clearance is part of the user's device pass.

- [ ] **Step 7: Commit**

```bash
git add Atrium/Services/CPUUsageMonitor.swift Atrium/Views/FloatingBadgeView.swift AtriumTests/CPUUsageMonitorTests.swift
git commit -m "feat: add CPU usage to floating badge and reposition it below the toolbar

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```