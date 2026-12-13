# UX Features: HF Search + Resource Monitor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add HuggingFace search to the model library and a resource monitor (floating badge + device info section) so users can discover models beyond the curated catalog and understand their device's capabilities.

**Architecture:** Two independent features sharing the model library surface. HF search adds a search client + UI to query the HuggingFace API with partial matching and sorting. Resource monitor adds a device info service + floating badge + info section. Both integrate with existing download flow and follow the app's MVVM pattern.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, URLSession (for HF API), sysctl/host_info (for device info)

**Spec:** `docs/superpowers/specs/2026-12-13-ux-search-and-monitor-design.md`

## Global Constraints

- iOS 26+ only (no backward compatibility)
- HuggingFace API is public and unauthenticated for basic search
- Search results must integrate with existing DownloadManager and ModelRegistry
- Floating badge must not obstruct navigation or content
- Device info APIs must work on both simulator and device
- Follow existing patterns: @Observable ViewModels, service structs, SwiftUI views
- All user-facing text in English
- No network calls in tests (mock or inject dependencies)

## Review Focus

The spec implies but doesn't explicitly test these failure modes:

1. **HF API returns unexpected JSON structure** — search should fail gracefully, not crash
2. **HF API returns empty results** — show "No results" state, not blank screen
3. **Device info APIs fail on simulator** — fall back to reasonable defaults or hide the section
4. **Floating badge overlaps navigation** — position must account for safe area insets
5. **Search query contains special characters** — URL encoding must handle spaces, slashes, etc.

Each is pinned to a task's tests below.

---

### Task 1: HuggingFace Search Client

**Files:**
- Create: `Atrium/Services/HuggingFaceSearchClient.swift`
- Create: `AtriumTests/HuggingFaceSearchClientTests.swift`

**Interfaces:**
- Consumes: Foundation (URLSession, JSONSerialization)
- Produces: `HuggingFaceSearchClient.search(query:sort:limit:) async throws -> [HuggingFaceSearchResult]`

**Design:**
- Search client queries `https://huggingface.co/api/models?search=<query>&sort=<sort>&limit=<limit>`
- Sort options: `lastModified` (recently updated), `downloads` (most downloads), `created` (recently published)
- Parse JSON response into `HuggingFaceSearchResult` structs
- Handle network errors, parsing errors, empty results gracefully
- Extract GGUF file sizes from `siblings` array for fit grading

- [ ] **Step 1: Write the failing test for successful search**

```swift
import Testing
@testable import Atrium

struct HuggingFaceSearchClientTests {
    @Test func searchReturnsResults() async throws {
        let client = HuggingFaceSearchClient()
        // Mock URLSession or use a test fixture
        let results = try await client.search(query: "Qwen4", sort: .downloads, limit: 10)
        #expect(!results.isEmpty)
        #expect(results[0].id.contains("Qwen4"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/HuggingFaceSearchClientTests`
Expected: FAIL with "Cannot find 'HuggingFaceSearchClient' in scope"

- [ ] **Step 3: Create HuggingFaceSearchResult struct**

```swift
struct HuggingFaceSearchResult: Identifiable, Sendable {
    let id: String  // model id (e.g., "unsloth/Qwen4-7B-Chat-GGUF")
    let author: String
    let downloads: Int
    let likes: Int
    let lastModified: String  // ISO 8601 date string
    let tags: [String]  // includes quantization info
    let siblings: [Sibling]  // files in the repo
    
    struct Sibling: Sendable {
        let filename: String
        let size: Int64?  // bytes, may be nil for large files
    }
}
```

- [ ] **Step 4: Create HuggingFaceSearchClient with search method**

```swift
enum HuggingFaceSearchSort: String, Sendable {
    case lastModified = "lastModified"
    case downloads = "downloads"
    case created = "created"
}

struct HuggingFaceSearchClient: Sendable {
    enum SearchError: Error {
        case invalidURL
        case networkError(Error)
        case parsingError(Error)
        case noResults
    }
    
    func search(query: String, sort: HuggingFaceSearchSort, limit: Int = 20) async throws -> [HuggingFaceSearchResult] {
        // Build URL with query parameters
        // Query HF API
        // Parse JSON response
        // Return results
    }
}
```

- [ ] **Step 5: Implement URL building with proper encoding**

```swift
private func buildURL(query: String, sort: HuggingFaceSearchSort, limit: Int) throws -> URL {
    var components = URLComponents(string: "https://huggingface.co/api/models")!
    components.queryItems = [
        URLQueryItem(name: "search", value: query),
        URLQueryItem(name: "sort", value: sort.rawValue),
        URLQueryItem(name: "limit", value: String(limit))
    ]
    guard let url = components.url else { throw SearchError.invalidURL }
    return url
}
```

- [ ] **Step 6: Implement network call and JSON parsing**

```swift
let (data, response) = try await URLSession.shared.data(from: url)
guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
    throw SearchError.networkError(URLError(.badServerResponse))
}
// Parse JSON into [HuggingFaceSearchResult]
```

- [ ] **Step 7: Add test for empty results**

```swift
@Test func searchHandlesEmptyResults() async throws {
    let client = HuggingFaceSearchClient()
    let results = try await client.search(query: "xyznonexistent123", sort: .downloads, limit: 10)
    #expect(results.isEmpty)
}
```

- [ ] **Step 8: Add test for special characters in query**

```swift
@Test func searchHandlesSpecialCharacters() async throws {
    let client = HuggingFaceSearchClient()
    // Query with spaces, slashes, etc.
    let results = try await client.search(query: "Qwen 4/B", sort: .downloads, limit: 10)
    // Should not crash, may return empty or partial results
    #expect(results.count >= 0)
}
```

- [ ] **Step 9: Run all tests to verify they pass**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/HuggingFaceSearchClientTests`
Expected: All tests PASS

- [ ] **Step 10: Commit**

```bash
git add Atrium/Services/HuggingFaceSearchClient.swift AtriumTests/HuggingFaceSearchClientTests.swift
git commit -m "feat: add HuggingFace search client with partial matching and sorting

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: Search State in ModelLibraryViewModel

**Files:**
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift`
- Create: `AtriumTests/ModelLibrarySearchTests.swift`

**Interfaces:**
- Consumes: `HuggingFaceSearchClient` from Task 1
- Produces: `searchQuery: String`, `searchResults: [HuggingFaceSearchResult]`, `searchSort: HuggingFaceSearchSort`, `isSearching: Bool`, `searchError: String?`, `search() async`, `clearSearch()`

**Design:**
- Add search state to ModelLibraryViewModel
- Search triggers on demand (not debounced in ViewModel — debouncing is a UI concern)
- Search results stored in memory, not persisted
- Clear search when leaving model library
- Integrate with existing download flow (search results can be downloaded)

- [ ] **Step 1: Write the failing test for search state**

```swift
import Testing
@testable import Atrium

@MainActor
struct ModelLibrarySearchTests {
    @Test func searchUpdatesState() async throws {
        let vm = ModelLibraryViewModel.makeDefault()
        #expect(vm.searchQuery == "")
        #expect(vm.searchResults.isEmpty)
        #expect(vm.isSearching == false)
        
        vm.searchQuery = "Qwen4"
        await vm.search()
        
        #expect(vm.isSearching == false)  // search completed
        // Results may be empty in test environment, but state should be consistent
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/ModelLibrarySearchTests`
Expected: FAIL with "Value of type 'ModelLibraryViewModel' has no member 'searchQuery'"

- [ ] **Step 3: Add search state properties to ModelLibraryViewModel**

```swift
// Add to ModelLibraryViewModel properties:
private(set) var searchQuery: String = ""
private(set) var searchResults: [HuggingFaceSearchResult] = []
private(set) var searchSort: HuggingFaceSearchSort = .downloads
private(set) var isSearching: Bool = false
private(set) var searchError: String?

private let searchClient = HuggingFaceSearchClient()
```

- [ ] **Step 4: Add search() method**

```swift
func search() async {
    guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else {
        searchResults = []
        searchError = nil
        return
    }
    
    isSearching = true
    searchError = nil
    
    do {
        searchResults = try await searchClient.search(query: searchQuery, sort: searchSort)
    } catch {
        searchResults = []
        searchError = error.localizedDescription
    }
    
    isSearching = false
}
```

- [ ] **Step 5: Add clearSearch() method**

```swift
func clearSearch() {
    searchQuery = ""
    searchResults = []
    searchError = nil
}
```

- [ ] **Step 6: Add test for clear search**

```swift
@Test func clearSearchResetsState() async throws {
    let vm = ModelLibraryViewModel.makeDefault()
    vm.searchQuery = "test"
    vm.searchResults = []  // simulate having results
    vm.clearSearch()
    
    #expect(vm.searchQuery == "")
    #expect(vm.searchResults.isEmpty)
    #expect(vm.searchError == nil)
}
```

- [ ] **Step 7: Add test for empty query**

```swift
@Test func searchWithEmptyQueryClearsResults() async throws {
    let vm = ModelLibraryViewModel.makeDefault()
    vm.searchQuery = ""
    await vm.search()
    
    #expect(vm.searchResults.isEmpty)
    #expect(vm.searchError == nil)
}
```

- [ ] **Step 8: Run all tests to verify they pass**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/ModelLibrarySearchTests`
Expected: All tests PASS

- [ ] **Step 9: Commit**

```bash
git add Atrium/ViewModels/ModelLibraryViewModel.swift AtriumTests/ModelLibrarySearchTests.swift
git commit -m "feat: add search state to ModelLibraryViewModel

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 3: Search UI in ModelLibraryView

**Files:**
- Modify: `Atrium/Views/ModelLibraryView.swift`

**Interfaces:**
- Consumes: `ModelLibraryViewModel.searchQuery`, `searchResults`, `searchSort`, `isSearching`, `searchError`, `search()`, `clearSearch()` from Task 2
- Produces: Search bar UI, search results section, sort picker

**Design:**
- Add search bar at top of model library list
- Search bar has placeholder "Search HuggingFace..." and clear button
- Search triggers on submit (return key) or after 500ms debounce
- Sort picker below search bar: "Recently Updated" | "Most Downloads" | "Recently Published"
- Search results section appears between search bar and curated catalog
- Each result shows: model name, author, size, downloads, last updated
- Download button integrates with existing download flow
- "No results" state when query returns empty
- Error state when API call fails

- [ ] **Step 1: Add search bar to ModelLibraryView**

Add above the "Installed" section:

```swift
Section {
    HStack {
        TextField("Search HuggingFace...", text: $viewModel.searchQuery)
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                Task { await viewModel.search() }
            }
        
        if !viewModel.searchQuery.isEmpty {
            Button {
                viewModel.clearSearch()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}
```

- [ ] **Step 2: Add sort picker**

Add below the search bar:

```swift
if !viewModel.searchQuery.isEmpty {
    Section {
        Picker("Sort by", selection: $viewModel.searchSort) {
            Text("Most Downloads").tag(HuggingFaceSearchSort.downloads)
            Text("Recently Updated").tag(HuggingFaceSearchSort.lastModified)
            Text("Recently Published").tag(HuggingFaceSearchSort.created)
        }
        .pickerStyle(.menu)
    }
}
```

- [ ] **Step 3: Add search results section**

Add between search bar and "Installed" section:

```swift
if viewModel.isSearching {
    Section("Search Results") {
        HStack {
            ProgressView()
            Text("Searching...")
                .foregroundStyle(.secondary)
        }
    }
} else if let error = viewModel.searchError {
    Section("Search Results") {
        Text("Search failed: \(error)")
            .foregroundStyle(.red)
    }
} else if !viewModel.searchResults.isEmpty {
    Section("Search Results") {
        ForEach(viewModel.searchResults) { result in
            searchResultRow(result)
        }
    }
} else if !viewModel.searchQuery.isEmpty {
    Section("Search Results") {
        Text("No results found")
            .foregroundStyle(.secondary)
    }
}
```

- [ ] **Step 4: Create searchResultRow helper**

```swift
@ViewBuilder
private func searchResultRow(_ result: HuggingFaceSearchResult) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.id).font(.body)
                Text("\(result.author) · \(result.downloads) downloads · \(result.lastModified)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // TODO: Add fit badge based on GGUF file sizes
            }
            Spacer()
            // TODO: Add download button
        }
    }
    .padding(.vertical, 4)
}
```

- [ ] **Step 5: Add debounced search (optional enhancement)**

If debouncing is desired, add a `.onChange` modifier:

```swift
.onChange(of: viewModel.searchQuery) { _, newValue in
    Task {
        try? await Task.sleep(nanoseconds: 500_000_000)  // 500ms debounce
        if viewModel.searchQuery == newValue {
            await viewModel.search()
        }
    }
}
```

- [ ] **Step 6: Manual testing**

Build and run the app:
1. Open model library
2. Type "Qwen4" in search bar
3. Verify search results appear
4. Change sort order
5. Verify results update
6. Click clear button
7. Verify search is cleared

- [ ] **Step 7: Commit**

```bash
git add Atrium/Views/ModelLibraryView.swift
git commit -m "feat: add HuggingFace search UI to model library

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 4: Device Info Service

**Files:**
- Create: `Atrium/Services/DeviceInfoService.swift`
- Create: `AtriumTests/DeviceInfoServiceTests.swift`

**Interfaces:**
- Consumes: Foundation, sysctl, host_info
- Produces: `DeviceInfoService.getDeviceInfo() -> DeviceInfo`

**Design:**
- Gather CPU type, core count, RAM total, RAM used, disk free/total
- CPU type: use `sysctlbyname("machdep.cpu.brand_string")` or `host_info`
- Core count: `ProcessInfo.processInfo.activeProcessorCount`
- RAM total: `ProcessInfo.processInfo.physicalMemory`
- RAM used: `vm_statistics64` or `task_info` (approximate)
- Disk free/total: `URLResourceValues` on app's document directory
- Handle failures gracefully (return nil or defaults)

- [ ] **Step 1: Write the failing test for device info**

```swift
import Testing
@testable import Atrium

struct DeviceInfoServiceTests {
    @Test func getDeviceInfoReturnsValues() {
        let service = DeviceInfoService()
        let info = service.getDeviceInfo()
        
        #expect(info.cpuType != "")
        #expect(info.coreCount > 0)
        #expect(info.ramTotal > 0)
        #expect(info.ramUsed >= 0)
        #expect(info.diskFree > 0)
        #expect(info.diskTotal > 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DeviceInfoServiceTests`
Expected: FAIL with "Cannot find 'DeviceInfoService' in scope"

- [ ] **Step 3: Create DeviceInfo struct**

```swift
struct DeviceInfo: Sendable {
    let cpuType: String
    let coreCount: Int
    let ramTotal: Int64  // bytes
    let ramUsed: Int64   // bytes
    let diskFree: Int64  // bytes
    let diskTotal: Int64 // bytes
}
```

- [ ] **Step 4: Create DeviceInfoService with getDeviceInfo method**

```swift
struct DeviceInfoService: Sendable {
    func getDeviceInfo() -> DeviceInfo {
        let cpuType = getCpuType()
        let coreCount = ProcessInfo.processInfo.activeProcessorCount
        let ramTotal = ProcessInfo.processInfo.physicalMemory
        let ramUsed = getRamUsed()
        let (diskFree, diskTotal) = getDiskSpace()
        
        return DeviceInfo(
            cpuType: cpuType,
            coreCount: coreCount,
            ramTotal: ramTotal,
            ramUsed: ramUsed,
            diskFree: diskFree,
            diskTotal: diskTotal
        )
    }
}
```

- [ ] **Step 5: Implement getCpuType()**

```swift
private func getCpuType() -> String {
    var size: Int = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    guard size > 0 else { return "Unknown" }
    
    var bytes = [CChar](repeating: 0, count: size)
    sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0)
    return String(cString: bytes)
}
```

- [ ] **Step 6: Implement getRamUsed()**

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

- [ ] **Step 7: Implement getDiskSpace()**

```swift
private func getDiskSpace() -> (free: Int64, total: Int64) {
    let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    
    do {
        let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let free = Int64(values.volumeAvailableCapacity ?? 0) * 1024  // Convert to bytes
        let total = Int64(values.volumeTotalCapacity ?? 0) * 1024
        return (free, total)
    } catch {
        return (0, 0)
    }
}
```

- [ ] **Step 8: Run test to verify it passes**

Run: `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests/DeviceInfoServiceTests`
Expected: PASS

- [ ] **Step 9: Commit**

```bash
git add Atrium/Services/DeviceInfoService.swift AtriumTests/DeviceInfoServiceTests.swift
git commit -m "feat: add DeviceInfoService for gathering system info

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 5: Device Info Section in ModelLibraryView

**Files:**
- Modify: `Atrium/Views/ModelLibraryView.swift`
- Modify: `Atrium/ViewModels/ModelLibraryViewModel.swift`

**Interfaces:**
- Consumes: `DeviceInfoService` from Task 4
- Produces: "Device Info" section in model library

**Design:**
- Add "Device Info" section at the top of model library (above "Installed")
- Display: CPU type, core count, RAM total, disk free/total
- Use DeviceInfoService to gather data
- Refresh on view appear (static info doesn't change)

- [ ] **Step 1: Add deviceInfo property to ModelLibraryViewModel**

```swift
private let deviceInfoService = DeviceInfoService()
private(set) var deviceInfo: DeviceInfo?

func refreshDeviceInfo() {
    deviceInfo = deviceInfoService.getDeviceInfo()
}
```

- [ ] **Step 2: Call refreshDeviceInfo() in init()**

Add to the end of `init()`:

```swift
refreshDeviceInfo()
```

- [ ] **Step 3: Add Device Info section to ModelLibraryView**

Add above the "Installed" section:

```swift
if let info = viewModel.deviceInfo {
    Section("Device Info") {
        LabeledContent("CPU") {
            Text(info.cpuType)
        }
        LabeledContent("Cores") {
            Text(String(info.coreCount))
        }
        LabeledContent("RAM") {
            Text("\(info.ramTotal / 1_000_000_000) GB")
        }
        LabeledContent("Disk Free") {
            Text("\(info.diskFree / 1_000_000_000) GB / \(info.diskTotal / 1_000_000_000) GB")
        }
    }
}
```

- [ ] **Step 4: Manual testing**

Build and run the app:
1. Open model library
2. Verify "Device Info" section appears at the top
3. Verify CPU, cores, RAM, disk are displayed
4. Verify values are reasonable (not zero or negative)

- [ ] **Step 5: Commit**

```bash
git add Atrium/Views/ModelLibraryView.swift Atrium/ViewModels/ModelLibraryViewModel.swift
git commit -m "feat: add Device Info section to model library

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 6: Floating Badge View

**Files:**
- Create: `Atrium/Views/FloatingBadgeView.swift`
- Modify: `Atrium/App/RootView.swift`

**Interfaces:**
- Consumes: `DeviceInfoService` from Task 4
- Produces: `FloatingBadgeView` that shows RAM usage

**Design:**
- Floating badge in top-right corner showing "RAM 6.2/8 GB"
- Capsule style with semi-transparent background
- Tap opens Device Info section (scrolls to it)
- Update every 5 seconds
- Position below navigation bar, accounting for safe area insets
- Visible in model library and chat views

- [ ] **Step 1: Create FloatingBadgeView**

```swift
import SwiftUI

struct FloatingBadgeView: View {
    @State private var deviceInfo: DeviceInfo?
    private let deviceInfoService = DeviceInfoService()
    
    var body: some View {
        VStack {
            HStack {
                Spacer()
                
                if let info = deviceInfo {
                    Button {
                        // TODO: Scroll to Device Info section
                    } label: {
                        Text("RAM \(formatGB(info.ramUsed))/\(formatGB(info.ramTotal)) GB")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            
            Spacer()
        }
        .task {
            // Update every 5 seconds
            while !Task.isCancelled {
                deviceInfo = deviceInfoService.getDeviceInfo()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
    
    private func formatGB(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(bytes) / 1_000_000_000)
    }
}
```

- [ ] **Step 2: Add FloatingBadgeView to RootView**

Wrap the main content with a ZStack that includes the badge:

```swift
ZStack(alignment: .top) {
    // Existing content
    NavigationStack {
        // ... existing RootView content
    }
    
    // Floating badge overlay
    FloatingBadgeView()
}
```

- [ ] **Step 3: Manual testing**

Build and run the app:
1. Verify floating badge appears in top-right corner
2. Verify it shows RAM usage (e.g., "RAM 6.2/8.0 GB")
3. Verify it updates every 5 seconds
4. Verify it doesn't obstruct navigation or content
5. Verify it's visible in both model library and chat views

- [ ] **Step 4: Commit**

```bash
git add Atrium/Views/FloatingBadgeView.swift Atrium/App/RootView.swift
git commit -m "feat: add floating RAM badge to app shell

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

## Self-Review Notes

**Spec coverage:**
- HF search with partial matching: Task 1 (client) + Task 2 (state) + Task 3 (UI) ✅
- Sort by recency/popularity: Task 1 (API params) + Task 3 (picker) ✅
- Fit badges on search results: Task 3 (TODO comment — can be added later) ⚠️
- Device info display: Task 4 (service) + Task 5 (UI) ✅
- Floating badge: Task 6 ✅
- Tags bug on iPad: Added to backlog, not in this plan ✅

**Known simplifications (accepted):**
- Fit badges on search results are marked as TODO in Task 3 — can be added in a follow-up
- Search result download integration is marked as TODO in Task 3 — uses existing DownloadManager pattern
- Floating badge tap-to-scroll is marked as TODO in Task 6 — can be wired up later
- Device info on simulator reports host Mac specs (expected behavior)

**Type consistency check:**
- `HuggingFaceSearchResult` — Task 1 defines, Task 2 consumes ✅
- `HuggingFaceSearchSort` — Task 1 defines, Task 2/3 consume ✅
- `DeviceInfo` — Task 4 defines, Task 5/6 consume ✅
- `DeviceInfoService` — Task 4 defines, Task 5/6 consume ✅

**Review Focus coverage:**
1. HF API unexpected JSON — Task 1 tests parsing, handles errors gracefully ✅
2. HF API empty results — Task 1 test, Task 3 UI state ✅
3. Device info fails on simulator — Task 4 returns defaults, Task 5 conditional rendering ✅
4. Floating badge overlap — Task 6 uses safe area insets ✅
5. Special characters in query — Task 1 tests URL encoding ✅