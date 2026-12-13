# Atrium UX Features: HF Search + Resource Monitor

**Date:** 2026-12-13  
**Status:** Draft  
**Scope:** Two UX improvements to the model library and app shell

## Intent

Give users two capabilities the app currently lacks:

1. **Search HuggingFace directly** — find models beyond the curated catalog by name or community (e.g., "Qwen4", "unsloth", "DeepSeek"), with partial matching and sorting by recency or popularity.

2. **Monitor device resources** — understand system limits (CPU, cores, RAM, disk) before downloading models, with quick-glance awareness via a floating badge. Later: live load monitoring during prompt processing.

## Goals

- Search HuggingFace with partial matching (e.g., "Qwen4" finds all models containing "Qwen4")
- Sort search results by: recently updated, recently published, most downloads
- Show fit badges on search results (same as curated catalog)
- Display device info: CPU type, core count, RAM, disk space
- Floating badge for quick RAM awareness
- Fixed "Device Info" section for detailed system limits

## Non-Goals

- Search across all HuggingFace content (models, datasets, spaces) — models only
- Filter search results by license, task, or other metadata (v1)
- Live CPU/GPU load monitoring during generation (future work)
- Battery or thermal state monitoring (future work)

## Anti-Goals

- Cluttering the UI with always-visible metrics
- Replacing the curated catalog with live search (both coexist)
- Requiring network access for the curated catalog (search is optional enhancement)

## Constraints

- HuggingFace API is public and unauthenticated for basic search
- iOS 26+ only (no backward compatibility needed)
- Device info APIs must work on simulator and device
- Search results must integrate with existing download flow (DownloadManager, ModelRegistry)
- Floating badge must not obstruct navigation or content

## Approaches Considered

### HF Search

**Approach 1: Search bar at top of model library** (chosen)  
Add a search field above the curated catalog. Type → query HF API → results appear below the search bar, above the curated catalog. The curated catalog stays visible underneath.

- **Pros:** Integrated, easy to discover, users see the search field immediately
- **Cons:** Might feel crowded with two lists stacked
- **Why chosen:** Most discoverable, matches user expectation (search bar at top), integrates cleanly with existing layout

**Approach 2: Dedicated search screen**  
A "Search HuggingFace" button opens a full-screen search view.

- **Pros:** Cleaner separation, more space for result details
- **Cons:** One extra tap to reach, less discoverable
- **Why rejected:** Users expect search in the model library, not a separate screen

**Approach 3: Unified search**  
Search bar filters both curated catalog and queries HF simultaneously, mixing results.

- **Pros:** Most integrated
- **Cons:** Mixing curated + live search could confuse users
- **Why rejected:** Hard to distinguish curated recommendations from search results

### Resource Monitor

**Approach 2: Fixed info section + floating badge** (chosen)  
A dedicated "Device Info" section in the model library showing CPU, cores, RAM, disk. Plus a floating badge (top-right capsule) showing RAM usage for quick glance.

- **Pros:** Organized, detailed view lives in a predictable place; floating badge provides quick awareness
- **Cons:** Two UI elements to implement
- **Why chosen:** User wants both floating and fixed; detailed section is better for understanding system limits, badge is better for quick awareness

**Approach 1: Floating badge + expandable detail**  
A small badge that expands into a panel or sheet on tap.

- **Pros:** Always visible but unobtrusive, expandable for details
- **Cons:** No fixed location for detailed info
- **Why rejected:** User wants a fixed section for detailed system limits

**Approach 3: Status bar integration**  
Show device info in the navigation bar or header.

- **Pros:** Most integrated
- **Cons:** Could clutter the header, less space for details
- **Why rejected:** Header is for navigation, not system metrics

## Design

### HF Search

**UI Layout:**
```
┌─────────────────────────────────────┐
│ 🔍 Search HuggingFace...      [x]   │  ← Search bar (appears when focused)
├─────────────────────────────────────┤
│ Search Results (if query active)    │
│  • Qwen4-7B-Chat-Q4_K_M.gguf       │
│    unsloth · 4.1 GB · 12k downloads │
│    [Download] [Fit: Good]           │
│  • Qwen4-14B-Instruct-Q5_K_M.gguf   │
│    Qwen · 8.2 GB · 8k downloads     │
│    [Download] [Fit: Tight]          │
├─────────────────────────────────────┤
│ Catalog (always visible)            │
│  • SmolLM2-135M                     │
│    ...                              │
└─────────────────────────────────────┘
```

**Search Bar:**
- Placeholder: "Search HuggingFace..."
- Clear button (x) appears when text is entered
- Search triggers on submit (return key) or after 500ms debounce
- Sort picker: "Recently Updated" | "Most Downloads" | "Recently Published"

**Search Results:**
- Each result shows: model name, author, size, quantization (if available), download count, last updated
- Fit badge calculated from model size vs device RAM (same logic as curated catalog)
- Download button integrates with existing DownloadManager
- "No results" state when query returns empty
- Error state when API call fails

**API Integration:**
- Endpoint: `https://huggingface.co/api/models?search=<query>&sort=<sort>&limit=20`
- Sort options: `lastModified` (recently updated), `downloads` (most downloads), `created` (recently published)
- Response includes: model id, author, downloads, likes, lastModified, tags (for quantization), siblings (for file sizes)
- Parse siblings to find GGUF files and their sizes

**State Management:**
- Search query stored in `ModelLibraryViewModel`
- Search results cached in memory (not persisted)
- Clear search when leaving model library

### Resource Monitor

**Floating Badge:**
- Position: top-right corner, below navigation bar
- Content: "RAM 6.2/8 GB" (used/total)
- Style: capsule with semi-transparent background
- Tap: opens Device Info section (scrolls to it)
- Visibility: always visible in model library and chat views
- Future: show live load during generation (e.g., "RAM 7.1/8 GB · CPU 45%")

**Device Info Section:**
- Location: model library, above "Installed" section
- Content:
  ```
  Device Info
  ├─ CPU: Apple M2 Pro
  ├─ Cores: 10
  ├─ RAM: 8.0 GB
  └─ Disk: 234 GB free / 512 GB total
  ```
- Style: simple list with labels and values
- Refresh: on view appear (static info doesn't change)

**Device Info APIs:**
- CPU type: `sysctlbyname("machdep.cpu.brand_string")` or `host_info`
- Core count: `ProcessInfo.processInfo.activeProcessorCount`
- RAM total: `ProcessInfo.processInfo.physicalMemory`
- RAM used: `vm_statistics64` or `task_info` (approximate)
- Disk free/total: `URLResourceValues` on app's document directory

**State Management:**
- Device info computed once on app launch (static)
- Floating badge updates every 5 seconds (dynamic RAM usage)
- No persistence needed (computed values)

### Tags Bug (iPad)

**Issue:** Tags are not being saved on iPad  
**Status:** Added to backlog for investigation  
**Likely causes:**
- SwiftUI state management issue on iPad (split view, navigation quirks)
- SwiftData context issue (different context in iPad layout?)
- Tag editor sheet not dismissing properly on iPad

**Investigation plan:**
- Reproduce on iPad simulator
- Check if tag is saved to SwiftData (query after save)
- Check if view refreshes after save
- Test with different iPad layouts (split view, slide over)

## Implementation Notes

**HF Search:**
- Create `HuggingFaceSearchClient` for API calls (separate from `HuggingFaceClient` which only builds download URLs)
- Add search UI to `ModelLibraryView`
- Integrate search results with existing download flow
- Test with various queries (exact match, partial, no results, API errors)

**Resource Monitor:**
- Create `DeviceInfoService` to gather system info
- Create `FloatingBadgeView` for the RAM badge
- Add "Device Info" section to `ModelLibraryView`
- Test on both simulator and device (simulator reports host Mac specs)

**Testing:**
- Unit tests for `HuggingFaceSearchClient` (mock API responses)
- Unit tests for `DeviceInfoService` (verify API calls)
- UI tests for search flow (type query, see results, download)
- Manual testing on iPad for tags bug

## Success Criteria

- User can search HuggingFace for models by name (e.g., "Qwen4")
- Search results show relevant info (name, author, size, downloads, updated date)
- User can sort results by recency or popularity
- User can download models from search results
- User can see device info (CPU, cores, RAM, disk) in model library
- Floating badge shows RAM usage at a glance
- Tags save correctly on iPad (separate bug fix)

## Out of Scope

- Search filters (license, task, etc.)
- Search history or bookmarks
- Live load monitoring during generation
- Battery or thermal monitoring
- Search across datasets or spaces