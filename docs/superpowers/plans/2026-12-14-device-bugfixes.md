# Device Bug Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix four bugs discovered during real device testing of the UX Features plan.

**Architecture:** Four independent bug fixes in separate subsystems: tag persistence (SwiftData observation), HuggingFace search (API field extraction), model output (token filtering), and device info (hardware ID mapping). Each fix is self-contained with its own test coverage.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, llama.cpp, sysctl

**Spec:** No formal spec — these are bug fixes for issues found during device testing of the UX Features plan (docs/superpowers/plans/2026-12-13-ux-search-and-monitor.md)

## Global Constraints

- iOS 26+ only (no backward compatibility needed)
- All fixes must pass existing test suite (96 tests)
- No new dependencies
- Follow existing code patterns and conventions

## Review Focus

These bugs were found on real devices, so the fixes must work correctly on physical hardware, not just simulators:

1. **Tag creation must persist and display immediately** — user creates a tag, it appears in the tag list without app restart
2. **HuggingFace search must show readable model names** — "meta-llama/Meta-Llama-3-8B-Instruct" not "661f97d0b00f5f1f620c4f25"
3. **Model output must be clean text** — no `<|im_end|>`, `</s>`, or other control tokens visible to user
4. **Device info must show marketing names** — "Apple M3" or "A18 Bionic" not "iPad15,4" or "iPhone17,2"

---

### Task 1: Fix Tag Creation UI Refresh

**Files:**
- Modify: `Atrium/ViewModels/DrawerViewModel.swift:19-23` (allTags function)
- Modify: `Atrium/Views/ChatListView.swift:64-75` (tag display)
- Test: `AtriumTests/DrawerViewModelTests.swift` (add new test)

**Interfaces:**
- Consumes: SwiftData `@Observable` pattern, existing `DrawerViewModel`
- Produces: `DrawerViewModel.allTags` as observable property instead of function

**Root Cause:** `allTags()` is a function that fetches from SwiftData, but there's no observation mechanism to trigger UI updates when new tags are created. The view calls `vm.allTags()` but doesn't know when to re-fetch.

**Solution:** Convert `allTags()` from a function to a computed property that's automatically observed, or add a `tags` property that gets updated when tags change.

- [ ] **Step 1: Write failing test for tag creation refresh**

```swift
@Test func createdTagAppearsInAllTags() async throws {
    let container = try makeTestContainer()
    let context = container.mainContext
    let viewModel = DrawerViewModel(modelContext: context)
    
    // Initially no tags
    #expect(viewModel.allTags.isEmpty)
    
    // Create a tag
    let tag = viewModel.createTag(name: "Test", colorHex: "#FF0000")
    
    // Tag should appear immediately
    #expect(viewModel.allTags.count == 1)
    #expect(viewModel.allTags.first?.name == "Test")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DrawerViewModelTests/createdTagAppearsInAllTags`
Expected: FAIL (allTags is a function, not a property)

- [ ] **Step 3: Convert allTags to observable property in DrawerViewModel**

Change `allTags()` function to a stored property that's updated when tags change:

```swift
// In DrawerViewModel.swift
private(set) var allTags: [Tag] = []

private func refreshTags() {
    allTags = (try? modelContext.fetch(
        FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name)])
    )) ?? []
}

init(modelContext: ModelContext) {
    self.modelContext = modelContext
    refreshTags()
}
```

- [ ] **Step 4: Call refreshTags after createTag**

```swift
@discardableResult
func createTag(name: String, colorHex: String) -> Tag {
    let tag = Tag(name: name, colorHex: colorHex)
    modelContext.insert(tag)
    do { try modelContext.save() } catch {
        logger.error("save failed: \(error, privacy: .public)")
    }
    refreshTags()  // Add this line
    return tag
}
```

- [ ] **Step 5: Update ChatListView to use property instead of function**

```swift
// In ChatListView.swift, line 64
ForEach(vm.allTags) { tag in  // Remove parentheses
    TagPill(...)
}
```

Also update line 105:
```swift
ForEach(vm.allTags) { tag in  // Remove parentheses
    Button(tag.name) { ... }
}
```

- [ ] **Step 6: Run test to verify it passes**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DrawerViewModelTests/createdTagAppearsInAllTags`
Expected: PASS

- [ ] **Step 7: Run full test suite**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'`
Expected: All 96+ tests pass

- [ ] **Step 8: Commit**

```bash
git add Atrium/ViewModels/DrawerViewModel.swift Atrium/Views/ChatListView.swift AtriumTests/DrawerViewModelTests.swift
git commit -m "fix: refresh tag list after creation so new tags appear immediately

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: Fix HuggingFace Search Model Name Display

**Files:**
- Modify: `Atrium/Services/HuggingFaceSearchClient.swift:117-119` (parse function)
- Test: `AtriumTests/HuggingFaceSearchClientTests.swift` (add new test)

**Interfaces:**
- Consumes: HuggingFace API response JSON
- Produces: `HuggingFaceSearchResult.id` with readable model name

**Root Cause:** The parse function extracts `_id` first (which is a hash like "661f97d0b00f5f1f620c4f25"), then falls back to `id` (which is readable like "meta-llama/Meta-Llama-3-8B-Instruct"). The priority is backwards.

**Solution:** Change field priority to try `id` first, then `modelId`, then fall back to `_id`.

- [ ] **Step 1: Write failing test for readable model names**

```swift
@Test func parseUsesReadableModelId() throws {
    let json = """
    [{
      "_id": "661f97d0b00f5f1f620c4f25",
      "id": "meta-llama/Meta-Llama-3-8B-Instruct",
      "modelId": "meta-llama/Meta-Llama-3-8B-Instruct",
      "author": "meta-llama",
      "downloads": 558685,
      "likes": 7268,
      "lastModified": "2024-04-17T09:35:12.000Z",
      "tags": ["llama"],
      "siblings": []
    }]
    """
    let data = json.data(using: .utf8)!
    let results = try HuggingFaceSearchClient.parse(models: data)
    
    #expect(results.count == 1)
    #expect(results[0].id == "meta-llama/Meta-Llama-3-8B-Instruct")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/HuggingFaceSearchClientTests/parseUsesReadableModelId`
Expected: FAIL (extracts _id hash instead of id)

- [ ] **Step 3: Fix field priority in parse function**

```swift
// In HuggingFaceSearchClient.swift, line 117
// Change from:
guard let id = (object["_id"] as? String) ?? (object["id"] as? String) else {

// To:
guard let id = (object["id"] as? String) ?? (object["modelId"] as? String) ?? (object["_id"] as? String) else {
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/HuggingFaceSearchClientTests/parseUsesReadableModelId`
Expected: PASS

- [ ] **Step 5: Run full test suite**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'`
Expected: All 96+ tests pass

- [ ] **Step 6: Commit**

```bash
git add Atrium/Services/HuggingFaceSearchClient.swift AtriumTests/HuggingFaceSearchClientTests.swift
git commit -m "fix: extract readable model name from HuggingFace API instead of hash ID

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 3: Filter Special Tokens from Model Output

**Files:**
- Modify: `Atrium/ViewModels/ChatViewModel.swift:70-73` (runGeneration token accumulation)
- Test: `AtriumTests/ChatViewModelTests.swift` (add new test)

**Interfaces:**
- Consumes: Token stream from `engine.generate(request:)`
- Produces: Clean text without control tokens

**Root Cause:** Models output special control tokens like `<|im_end|>`, `</s>`, `<|eot_id|>` as part of their generated text. These are training artifacts that should be filtered before display.

**Solution:** Filter out common special tokens before accumulating into `streamingText`.

- [ ] **Step 1: Write failing test for token filtering**

```swift
@Test func specialTokensAreFilteredFromOutput() async throws {
    let (chat, context, engine) = try makeTestSetup()
    let viewModel = ChatViewModel(chat: chat, modelContext: context, engine: engine)
    
    // Mock engine that yields tokens including special ones
    let mockEngine = MockLanguageModelEngine()
    mockEngine.responseTokens = ["Hello", " world", "<|im_end|>", "!", "</s>"]
    
    viewModel.draft = "Test"
    await viewModel.send()
    
    // Output should not contain special tokens
    let messages = viewModel.chat.messages
    #expect(messages.count == 2)
    let assistantMessage = messages[1]
    #expect(assistantMessage.content == "Hello world!")
    #expect(!assistantMessage.content.contains("<|im_end|>"))
    #expect(!assistantMessage.content.contains("</s>"))
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/ChatViewModelTests/specialTokensAreFilteredFromOutput`
Expected: FAIL (special tokens appear in output)

- [ ] **Step 3: Add token filtering to ChatViewModel**

```swift
// In ChatViewModel.swift, add helper function
private func filterSpecialTokens(from text: String) -> String {
    let specialTokens = [
        "<|im_end|>", "<|im_start|>", "<|eot_id|>", "<|eot_code|>",
        "</s>", "<s>", "<|endoftext|>", "<|end_of_text|>",
        "[INST]", "[/INST]", "<<SYS>>", "<</SYS>>"
    ]
    
    var filtered = text
    for token in specialTokens {
        filtered = filtered.replacingOccurrences(of: token, with: "")
    }
    return filtered
}
```

- [ ] **Step 4: Apply filtering in runGeneration**

```swift
// In ChatViewModel.swift, line 70-73
// Change from:
for try await token in engine.generate(request: request) {
    if Task.isCancelled { break }
    streamingText += token
}

// To:
for try await token in engine.generate(request: request) {
    if Task.isCancelled { break }
    let cleaned = filterSpecialTokens(from: token)
    if !cleaned.isEmpty {
        streamingText += cleaned
    }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/ChatViewModelTests/specialTokensAreFilteredFromOutput`
Expected: PASS

- [ ] **Step 6: Run full test suite**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'`
Expected: All 96+ tests pass

- [ ] **Step 7: Commit**

```bash
git add Atrium/ViewModels/ChatViewModel.swift AtriumTests/ChatViewModelTests.swift
git commit -m "fix: filter special control tokens from model output

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 4: Map Hardware Identifiers to Chip Names

**Files:**
- Modify: `Atrium/Services/DeviceInfoService.swift:37-49` (getCpuType function)
- Test: `AtriumTests/DeviceInfoServiceTests.swift` (add new test)

**Interfaces:**
- Consumes: `hw.machine` sysctl value
- Produces: Marketing chip name (e.g., "Apple M3", "A18 Bionic")

**Root Cause:** On iOS devices, `machdep.cpu.brand_string` is unavailable, so the code falls back to `hw.machine` which returns hardware identifiers like "iPhone17,2" instead of marketing names like "A18 Bionic".

**Solution:** Add a mapping table from hardware identifiers to marketing chip names.

- [ ] **Step 1: Write failing test for chip name mapping**

```swift
@Test func hardwareIdentifierMapsToChipName() {
    let service = DeviceInfoService()
    
    // Test known mappings
    #expect(service.chipName(for: "iPhone17,2") == "A18 Bionic")
    #expect(service.chipName(for: "iPad15,4") == "Apple M3")
    #expect(service.chipName(for: "iPhone15,3") == "A16 Bionic")
    
    // Unknown identifiers should fall back to the identifier itself
    #expect(service.chipName(for: "iPhone99,99") == "iPhone99,99")
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DeviceInfoServiceTests/hardwareIdentifierMapsToChipName`
Expected: FAIL (chipName function doesn't exist)

- [ ] **Step 3: Add chipName mapping function to DeviceInfoService**

```swift
// In DeviceInfoService.swift, add after getCpuType()
func chipName(for identifier: String) -> String {
    let mapping: [String: String] = [
        // iPhone
        "iPhone17,2": "A18 Bionic",
        "iPhone17,1": "A18 Bionic",
        "iPhone16,1": "A17 Pro",
        "iPhone16,2": "A17 Pro",
        "iPhone15,3": "A16 Bionic",
        "iPhone15,4": "A16 Bionic",
        "iPhone14,3": "A15 Bionic",
        "iPhone14,4": "A15 Bionic",
        // iPad
        "iPad15,4": "Apple M3",
        "iPad15,3": "Apple M3",
        "iPad14,3": "Apple M2",
        "iPad14,4": "Apple M2",
        // Mac (unlikely on iOS but include for completeness)
        "Mac15,1": "Apple M3",
        "Mac14,2": "Apple M2 Pro",
    ]
    
    return mapping[identifier] ?? identifier
}
```

- [ ] **Step 4: Update getCpuType to use chipName mapping**

```swift
// In DeviceInfoService.swift, line 37-49
private func getCpuType() -> String {
    // Try macOS brand string first
    if let brand = sysctlString("machdep.cpu.brand_string") {
        return brand
    }
    // On iOS, get hardware identifier and map to chip name
    if let machine = sysctlString("hw.machine") {
        return chipName(for: machine)
    }
    return "Unknown"
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DeviceInfoServiceTests/hardwareIdentifierMapsToChipName`
Expected: PASS

- [ ] **Step 6: Run full test suite**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'`
Expected: All 96+ tests pass

- [ ] **Step 7: Commit**

```bash
git add Atrium/Services/DeviceInfoService.swift AtriumTests/DeviceInfoServiceTests.swift
git commit -m "fix: map hardware identifiers to marketing chip names on iOS devices

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Verification

After all four tasks are complete:

1. **Tag creation test:** Create a tag on device, verify it appears immediately in the tag list
2. **HF search test:** Search for "llama" on device, verify results show "meta-llama/Meta-Llama-3-8B-Instruct" not hash
3. **Model output test:** Send a message to a model on device, verify output is clean text without `<|im_end|>` or `</s>`
4. **Device info test:** Check device info section on device, verify it shows "A18 Bionic" or "Apple M3" not "iPhone17,2" or "iPad15,4"

All four fixes must be verified on physical iOS devices, not just simulators.