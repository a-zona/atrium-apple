# Atrium Plan 2 — Real Brains: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the mock engine with real on-device inference: vendor llama.cpp, build a curated HuggingFace GGUF catalog with resource-aware device guidance, resumable verified downloads, a model registry/storage layer, a llama.cpp-backed `LanguageModelEngine`, per-chat model selection, and a model library UI — plus the Plan 1 carry-forward hardening items.

**Architecture:** A pinned llama.cpp XCFramework (built locally for device + simulator slices) is vendored into `Vendors/` and linked by the app target. A Swift bridge (adapted from llama.cpp's official `examples/llama.swiftui` bridge, plus chat-template support via `llama_chat_apply_template`) implements the existing `LanguageModelEngine` protocol behind a per-model context cache. Catalog, downloads, and registry are pure-Swift layers with test seams (no network in unit tests). The UI adds a model library and a per-chat model picker; `MockLanguageModelEngine` remains the fallback when no model is installed, so every Plan 1 behavior keeps working.

**Tech Stack:** Swift 6, SwiftUI, SwiftData, llama.cpp b13171 (XCFramework, Metal on device / CPU on simulator), CryptoKit, URLSession, XcodeGen, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-11-atrium-design.md` — this plan implements spec §3.1 layers 3–4 (catalog/download manager, inference layer), §4 (catalog, device guidance, registry, licensing), §7.2 (storage), §5.3/§5.4 carry-forwards, and the Plan 2 commitments in `docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md` §2–3. Voice (whisper.cpp) is Plan 3 — NOT in this plan.

## Global Constraints

- Deployment target: **iOS 26.0 / iPadOS 26.0 only**; Swift language mode 6, strict concurrency on
- llama.cpp pinned to release tag **b13171** (verified 2026-12-11); the vendored framework is built with `./build-xcframework.sh ios-sim ios-device` (the prebuilt release asset lacks a simulator slice — required for the test suite)
- `Vendors/` and `.build/` are gitignored; `Atrium.xcodeproj` stays generated (XcodeGen)
- **No telemetry, no analytics.** Network is limited to: HuggingFace API metadata calls and model downloads. Chats/dictation/search stay fully offline
- Catalog models must be **ungated** (no HF token needed) — all seven verified below
- Tests use Swift Testing; SwiftData tests use in-memory containers; **no unit test may require network or a real model file** (model tests are env-gated: `ATRIUM_TEST_MODEL`)
- Do not index raw SwiftData relationship arrays for order-sensitive assertions (Plan 1 Task 8 lesson)
- Simulator destination on this machine: `name=iPhone 17 Pro,OS=27.0`
- Simulator builds force `n_gpu_layers = 0` (CPU); device builds use Metal offload
- Commit after every task with a conventional-commit message
- Order-sensitive test assertions compare by `.id`, never by `==` on `@Model` objects

## Prerequisites (one-time, before Task 1)

```bash
brew install cmake        # required by build-xcframework.sh; xcodegen already installed
```

Task 1 runs `Scripts/fetch-llama.sh`, which clones llama.cpp and builds the XCFramework locally — expect **15–40 minutes** one-time (cached afterwards via a tag stamp).

## File Structure

```
atrium/
├── project.yml                              # MODIFY: llama.xcframework dependency (app + tests)
├── Scripts/
│   ├── fetch-llama.sh                       # CREATE: clone pinned tag, build xcframework → Vendors/
│   └── refresh-catalog.py                   # CREATE: query HF API → bundled Catalog.json (pinned SHAs, sizes, sha256)
├── Vendors/llama.xcframework                # GENERATED, gitignored
├── Atrium/
│   ├── App/AtriumApp.swift                  # unchanged
│   ├── Engine/
│   │   ├── LlamaBackend.swift               # CREATE: one-time llama_backend_init bootstrap
│   │   ├── LlamaContext.swift               # CREATE: actor bridge (adapted from official example)
│   │   ├── ChatTemplate.swift               # CREATE: llama_chat_apply_template wrapper (testable)
│   │   ├── LlamaEngine.swift                # CREATE: LanguageModelEngine conformance + context cache
│   │   └── (Plan 1 files unchanged)
│   ├── Services/
│   │   ├── Catalog.swift                    # CREATE: CatalogEntry/Catalog/CatalogStore
│   │   ├── HuggingFaceClient.swift          # CREATE: download URL construction + file info
│   │   ├── HFGGUFURLParser.swift            # CREATE: bring-your-own URL parsing
│   │   ├── DeviceProfile.swift              # CREATE: RAM/chip/simulator probing
│   │   ├── FitGrader.swift                  # CREATE: pure device-fit grading
│   │   ├── FileChecksum.swift               # CREATE: SHA-256 via CryptoKit
│   │   ├── ModelRegistry.swift              # CREATE: installed-models index + files layout
│   │   └── DownloadManager.swift            # CREATE: transport seam, progress, resume, verify
│   ├── Resources/
│   │   └── Catalog.json                     # GENERATED by refresh-catalog.py, committed
│   └── Views/
│       ├── ModelLibraryView.swift           # CREATE: catalog/installed/BYO/storage UI
│       ├── ModelPickerSheet.swift           # CREATE: per-chat model picker
│       └── (Plan 1 views; ChatDetailView/ChatListView/RootView modified in Tasks 6–8)
├── Atrium/Domain/Chat.swift                 # MODIFY: add modelID: String?
└── AtriumTests/                             # new test files per task below
```

## Verified Catalog Data (source of truth for Task 2)

All repos verified ungated on 2026-12-12 via `https://huggingface.co/api/models/<repo>?blobs=true`:

| id | repo | file | size (bytes) | commit | license |
|----|------|------|--------------|--------|---------|
| smollm2-135m-q4 | bartowski/SmolLM2-135M-Instruct-GGUF | SmolLM2-135M-Instruct-Q4_K_M.gguf | 105,454,432 | 09816acd5d99 | Apache-2.0 |
| qwen3-0.6b-q8 | Qwen/Qwen3-0.6B-GGUF | Qwen3-0.6B-Q8_0.gguf | 639,446,688 | 23749fefcc72 | Apache-2.0 |
| llama-3.2-1b-q4 | bartowski/Llama-3.2-1B-Instruct-GGUF | Llama-3.2-1B-Instruct-Q4_K_M.gguf | 807,694,464 | 067b946cf014 | Llama 3.2 Community |
| qwen3-1.7b-q8 | Qwen/Qwen3-1.7B-GGUF | Qwen3-1.7B-Q8_0.gguf | 1,834,426,016 | 90862c4b9d27 | Apache-2.0 |
| llama-3.2-3b-q4 | unsloth/Llama-3.2-3B-Instruct-GGUF | Llama-3.2-3B-Instruct-Q4_K_M.gguf | 2,019,377,600 | e7d0997e49c9 | Llama 3.2 Community |
| qwen3-4b-2507-q4 | lmstudio-community/Qwen3-4B-Instruct-2507-GGUF | Qwen3-4B-Instruct-2507-Q4_K_M.gguf | 2,497,280,448 | 4edb920b6f14 | Apache-2.0 |
| gemma-3-4b-qat | google/gemma-3-4b-it-qat-q4_0-gguf | gemma-3-4b-it-q4_0.gguf | 3,155,051,328 | 15f73f5eee9c | Gemma |

LFS `oid` values from the API are the files' SHA-256 digests; `Scripts/refresh-catalog.py` fetches full oids + commit SHAs at generation time (the plan does not embed truncated checksums).

---

### Task 1: Vendor llama.xcframework + Project Wiring

**Files:**
- Create: `Scripts/fetch-llama.sh`
- Create: `Atrium/Engine/LlamaBackend.swift`
- Modify: `project.yml`, `.gitignore`
- Generate: `Vendors/llama.xcframework` (gitignored)

**Interfaces:**
- Consumes: nothing (first task)
- Produces: `Vendors/llama.xcframework` linked into the app + test targets (`import llama` works); `LlamaBackend.ensureInitialized()` — used by Task 5's `LlamaContext`

- [ ] **Step 1: Create `Scripts/fetch-llama.sh`** (chmod +x)

```bash
#!/usr/bin/env bash
# Fetches and builds the pinned llama.cpp XCFramework (device + simulator slices).
# One-time cost ~15-40 min; skipped when Vendors/.llama-tag matches LLAMA_TAG.
set -euo pipefail

LLAMA_TAG="${LLAMA_TAG:-b13171}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.build/llama.cpp-src"
OUT="$ROOT/Vendors/llama.xcframework"
STAMP="$ROOT/Vendors/.llama-tag"

command -v cmake >/dev/null 2>&1 || { echo "error: cmake required (brew install cmake)" >&2; exit 1; }

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$LLAMA_TAG" ] && [ -d "$OUT" ]; then
  echo "llama.xcframework for $LLAMA_TAG already present — nothing to do"
  exit 0
fi

rm -rf "$SRC"
git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp "$SRC"

cd "$SRC"
./build-xcframework.sh ios-sim ios-device

rm -rf "$OUT"
mkdir -p "$ROOT/Vendors"
cp -R "$SRC/build-apple/llama.xcframework" "$OUT"
echo "$LLAMA_TAG" > "$STAMP"

# Sanity: both required slices present
[ -d "$OUT/ios-arm64" ] || { echo "error: missing ios-arm64 slice" >&2; exit 1; }
ls "$OUT" | grep -q "simulator" || { echo "error: missing simulator slice" >&2; exit 1; }
echo "OK: $OUT built for $LLAMA_TAG"
```

- [ ] **Step 2: Run it** (long; run in background or with an extended timeout)

```bash
./Scripts/fetch-llama.sh
```

Expected: ends with `OK: .../Vendors/llama.xcframework built for b13171`. If `build-xcframework.sh` fails, capture the error and report BLOCKED with the log tail — do not substitute a different integration route.

- [ ] **Step 3: Update `.gitignore`** — append:

```
# Vendored binary dependency (Scripts/fetch-llama.sh)
Vendors/
.build/
```

- [ ] **Step 4: Update `project.yml`** — add the framework dependency to BOTH targets. In the `Atrium` target add:

```yaml
    dependencies:
      - framework: ./Vendors/llama.xcframework
        embed: true
        codeSign: true
```

and in the `AtriumTests` target add (link only, no embed — the host app embeds it):

```yaml
    dependencies:
      - framework: ./Vendors/llama.xcframework
        embed: false
```

If XcodeGen rejects `embed: false` on a framework dependency, use `link: true` semantics available in the installed XcodeGen version — iterate until `xcodegen generate` succeeds and the test target compiles `import llama`. Document the exact syntax that worked in your report.

- [ ] **Step 5: Create `Atrium/Engine/LlamaBackend.swift`**

```swift
import Foundation
import llama

/// One-time llama.cpp backend bootstrap. The backend is process-lifetime:
/// `llama_backend_free` is deliberately never called (freeing it while any
/// context may exist is undefined; the process exit reclaims it).
enum LlamaBackend {
    private static let initialized: Void = {
        llama_backend_init()
    }()

    static func ensureInitialized() {
        _ = initialized
    }
}
```

- [ ] **Step 6: Generate, build, and test**

```bash
xcodegen generate
xcodebuild build -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: BUILD SUCCEEDED; 28/28 tests still pass (framework linking must not regress Plan 1).

- [ ] **Step 7: Commit**

```bash
git add Scripts/fetch-llama.sh .gitignore project.yml Atrium/Engine/LlamaBackend.swift
git commit -m "build: vendor pinned llama.cpp b13171 xcframework with backend bootstrap"
```

---

### Task 2: Catalog Manifest, HF Client, BYO Parser

**Files:**
- Create: `Scripts/refresh-catalog.py`
- Create: `Atrium/Resources/Catalog.json` (generated, committed)
- Create: `Atrium/Services/Catalog.swift`
- Create: `Atrium/Services/HuggingFaceClient.swift`
- Create: `Atrium/Services/HFGGUFURLParser.swift`
- Modify: `project.yml` (ensure `Atrium/Resources` is in the app target sources — it is if `sources: [Atrium]`; verify Catalog.json is bundled as a resource, not compiled)
- Test: `AtriumTests/CatalogTests.swift`, `AtriumTests/HuggingFaceClientTests.swift`

**Interfaces:**
- Consumes: nothing prior except Foundation
- Produces (used by Tasks 3, 4, 6, 7):
  - `struct CatalogEntry: Codable, Identifiable, Sendable` — `id, name, family, repoID, revision, filename, sizeBytes, quantization, contextLength, estimatedKVBytes, license, sha256` (all `let`; `id: String`, `sizeBytes/estimatedKVBytes: Int64`, `contextLength: Int`)
  - `struct Catalog: Codable, Sendable` — `version: Int, updatedAt: String, models: [CatalogEntry]`
  - `enum CatalogStore { static func loadBundled() throws -> Catalog; static func entry(id: String, in catalog: Catalog) -> CatalogEntry? }`
  - `struct HuggingFaceClient { static func downloadURL(entry: CatalogEntry) -> URL; static func downloadURL(repoID: String, revision: String, filename: String) -> URL }` — pure URL construction: `https://huggingface.co/<repoID>/resolve/<revision>/<filename>?download=true`
  - `enum HFGGUFURLParser { struct Parsed { let repoID: String; let revision: String; let filename: String }; static func parse(_ input: String) -> Parsed? }` — accepts `https://huggingface.co/<repo>`, `https://huggingface.co/<repo>/resolve/<rev>/<file>`, `https://huggingface.co/<repo>/tree/<rev>/<file>`, or bare `<repo>/<file>`; revision defaults to `"main"`

- [ ] **Step 1: Write failing tests — `AtriumTests/CatalogTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct CatalogTests {
    @Test func bundledCatalogLoadsAndIsValid() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(catalog.version >= 1)
        #expect(catalog.models.count == 7)
        let ids = Set(catalog.models.map(\.id))
        #expect(ids.count == catalog.models.count) // unique ids
        for entry in catalog.models {
            #expect(!entry.id.isEmpty)
            #expect(entry.repoID.contains("/"))
            #expect(!entry.revision.isEmpty)
            #expect(entry.filename.hasSuffix(".gguf"))
            #expect(entry.sizeBytes > 0)
            #expect(entry.estimatedKVBytes > 0)
            #expect(entry.contextLength >= 2048)
            #expect(!entry.license.isEmpty)
            #expect(entry.sha256.count == 64) // full SHA-256 hex
        }
    }

    @Test func knownEntriesResolve() throws {
        let catalog = try CatalogStore.loadBundled()
        #expect(CatalogStore.entry(id: "smollm2-135m-q4", in: catalog)?.sizeBytes == 105_454_432)
        #expect(CatalogStore.entry(id: "gemma-3-4b-qat", in: catalog)?.quantization == "Q4_0")
        #expect(CatalogStore.entry(id: "nope", in: catalog) == nil)
    }
}

struct HuggingFaceClientTests {
    @Test func downloadURLIsPinnedAndDownloadFlagged() {
        let entry = CatalogEntry(
            id: "x", name: "X", family: "F",
            repoID: "some/repo-GGUF", revision: "abc123def456",
            filename: "Model-Q4_K_M.gguf", sizeBytes: 1, quantization: "Q4_K_M",
            contextLength: 2048, estimatedKVBytes: 1, license: "MIT",
            sha256: String(repeating: "a", count: 64)
        )
        let url = HuggingFaceClient.downloadURL(entry: entry)
        #expect(url.absoluteString ==
            "https://huggingface.co/some/repo-GGUF/resolve/abc123def456/Model-Q4_K_M.gguf?download=true")
    }
}

struct HFGGUFURLParserTests {
    @Test func parsesRepoTreeResolveAndBareForms() {
        let tree = HFGGUFURLParser.parse("https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/tree/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf")
        #expect(tree?.repoID == "bartowski/Llama-3.2-1B-Instruct-GGUF")
        #expect(tree?.revision == "main")
        #expect(tree?.filename == "Llama-3.2-1B-Instruct-Q4_K_M.gguf")

        let resolve = HFGGUFURLParser.parse("https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/23749fef/Qwen3-0.6B-Q8_0.gguf")
        #expect(resolve?.revision == "23749fef")

        let repo = HFGGUFURLParser.parse("https://huggingface.co/unsloth/Llama-3.2-3B-Instruct-GGUF")
        #expect(repo == nil) // repo without a .gguf file is not a BYO download

        let bare = HFGGUFURLParser.parse("bartowski/SmolLM2-135M-Instruct-GGUF/SmolLM2-135M-Instruct-Q4_K_M.gguf")
        #expect(bare?.repoID == "bartowski/SmolLM2-135M-Instruct-GGUF")
        #expect(bare?.revision == "main")

        #expect(HFGGUFURLParser.parse("not a url") == nil)
        #expect(HFGGUFURLParser.parse("https://example.com/foo.gguf") == nil)
    }
}
```

(`Parsed` must be `Equatable` for the nil-comparison style above; make it so.)

- [ ] **Step 2: Run tests to verify they fail**

Expected: compile errors — `CatalogEntry`, `CatalogStore`, `HuggingFaceClient`, `HFGGUFURLParser` not defined.

- [ ] **Step 3: Create `Scripts/refresh-catalog.py`**

```python
#!/usr/bin/env python3
"""Regenerates Atrium/Resources/Catalog.json from the HuggingFace API.

Pins each model to its current commit SHA and records the LFS oid (SHA-256)
and exact file size. Run when curating catalog changes; commit the result.
Usage: python3 Scripts/refresh-catalog.py
"""
import json, sys, urllib.request
from pathlib import Path

API = "https://huggingface.co/api/models/{}?blobs=true"

# (id, name, family, repo, filename, quantization, context_length, est_kv_bytes, license)
ENTRIES = [
    ("smollm2-135m-q4", "SmolLM2 135M Instruct", "SmolLM2",
     "bartowski/SmolLM2-135M-Instruct-GGUF", "SmolLM2-135M-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 50_000_000, "Apache-2.0"),
    ("qwen3-0.6b-q8", "Qwen3 0.6B", "Qwen3",
     "Qwen/Qwen3-0.6B-GGUF", "Qwen3-0.6B-Q8_0.gguf",
     "Q8_0", 4096, 150_000_000, "Apache-2.0"),
    ("llama-3.2-1b-q4", "Llama 3.2 1B Instruct", "Llama 3.2",
     "bartowski/Llama-3.2-1B-Instruct-GGUF", "Llama-3.2-1B-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 200_000_000, "Llama 3.2 Community License"),
    ("qwen3-1.7b-q8", "Qwen3 1.7B", "Qwen3",
     "Qwen/Qwen3-1.7B-GGUF", "Qwen3-1.7B-Q8_0.gguf",
     "Q8_0", 4096, 300_000_000, "Apache-2.0"),
    ("llama-3.2-3b-q4", "Llama 3.2 3B Instruct", "Llama 3.2",
     "unsloth/Llama-3.2-3B-Instruct-GGUF", "Llama-3.2-3B-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 450_000_000, "Llama 3.2 Community License"),
    ("qwen3-4b-2507-q4", "Qwen3 4B Instruct 2507", "Qwen3",
     "lmstudio-community/Qwen3-4B-Instruct-2507-GGUF", "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
     "Q4_K_M", 4096, 600_000_000, "Apache-2.0"),
    ("gemma-3-4b-qat", "Gemma 3 4B IT QAT", "Gemma 3",
     "google/gemma-3-4b-it-qat-q4_0-gguf", "gemma-3-4b-it-q4_0.gguf",
     "Q4_0", 4096, 700_000_000, "Gemma"),
]

def fetch(repo: str) -> dict:
    req = urllib.request.Request(API.format(repo), headers={"User-Agent": "atrium-catalog-refresh"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)

def main() -> int:
    models = []
    for (mid, name, family, repo, filename, quant, ctx, kv, license_) in ENTRIES:
        info = fetch(repo)
        if "error" in info:
            print(f"ERROR {repo}: {info['error']}", file=sys.stderr)
            return 1
        if info.get("gated"):
            print(f"ERROR {repo} is gated — catalog requires ungated repos", file=sys.stderr)
            return 1
        sib = next((s for s in info.get("siblings", []) if s["rfilename"] == filename), None)
        if sib is None:
            print(f"ERROR {repo}: file {filename} not found", file=sys.stderr)
            return 1
        oid = sib.get("oid") or (sib.get("lfs") or {}).get("oid") or ""
        size = sib.get("size") or (sib.get("lfs") or {}).get("size") or 0
        if len(oid) != 64:
            print(f"ERROR {repo}: unexpected oid for {filename}: {oid!r}", file=sys.stderr)
            return 1
        models.append({
            "id": mid, "name": name, "family": family,
            "repoID": repo, "revision": info["sha"], "filename": filename,
            "sizeBytes": int(size), "quantization": quant,
            "contextLength": ctx, "estimatedKVBytes": int(kv),
            "license": license_, "sha256": oid,
        })
        print(f"OK {mid}: {size/1e9:.2f} GB @ {info['sha'][:12]}")
    out = {
        "version": 1,
        "updatedAt": __import__("datetime").datetime.now(__import__("datetime").UTC).isoformat(timespec="seconds"),
        "models": models,
    }
    dest = Path(__file__).resolve().parent.parent / "Atrium" / "Resources" / "Catalog.json"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(out, indent=2) + "\n")
    print(f"wrote {dest}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
```

- [ ] **Step 4: Generate the manifest**

```bash
python3 Scripts/refresh-catalog.py
```

Expected: 7 `OK` lines and `wrote .../Catalog.json`. If any repo errors (renamed/gated/missing file), fix the ENTRIES table from the API response and re-run — do not weaken the validation.

- [ ] **Step 5: Create `Atrium/Services/Catalog.swift`**

```swift
import Foundation

struct CatalogEntry: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let family: String
    let repoID: String
    let revision: String
    let filename: String
    let sizeBytes: Int64
    let quantization: String
    let contextLength: Int
    let estimatedKVBytes: Int64
    let license: String
    let sha256: String
}

struct Catalog: Codable, Sendable {
    let version: Int
    let updatedAt: String
    let models: [CatalogEntry]
}

enum CatalogStore {
    static func loadBundled() throws -> Catalog {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json") else {
            throw CatalogError.missingManifest
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Catalog.self, from: data)
    }

    static func entry(id: String, in catalog: Catalog) -> CatalogEntry? {
        catalog.models.first { $0.id == id }
    }

    enum CatalogError: Error { case missingManifest }
}
```

- [ ] **Step 6: Create `Atrium/Services/HuggingFaceClient.swift`**

```swift
import Foundation

/// Pure URL construction for pinned HuggingFace downloads. Network calls
/// (if ever needed beyond downloads) belong in Task 4's transport layer.
enum HuggingFaceClient {
    static func downloadURL(entry: CatalogEntry) -> URL {
        downloadURL(repoID: entry.repoID, revision: entry.revision, filename: entry.filename)
    }

    static func downloadURL(repoID: String, revision: String, filename: String) -> URL {
        // Built as a string on purpose: repoIDs contain slashes that must stay
        // literal path separators, and URLComponents percent-encodes some of them.
        let string = "https://huggingface.co/\(repoID)/resolve/\(revision)/\(filename)?download=true"
        guard let url = URL(string: string) else {
            fatalError("malformed HF URL for \(repoID)/\(filename)")
        }
        return url
    }
}
```

- [ ] **Step 7: Create `Atrium/Services/HFGGUFURLParser.swift`**

```swift
import Foundation

/// Parses user-supplied HuggingFace references into a pinned download.
/// Accepts full URLs (repo, /tree/<rev>/<file>, /resolve/<rev>/<file>) or the
/// bare "<repo>/<file>" form. Returns nil for anything not clearly an HF
/// GGUF file reference.
enum HFGGUFURLParser {
    struct Parsed: Equatable, Sendable {
        let repoID: String
        let revision: String
        let filename: String
    }

    static func parse(_ input: String) -> Parsed? {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip any query string (pasted resolve URLs often carry ?download=true)
        if let q = trimmed.firstIndex(of: "?") { trimmed = String(trimmed[..<q]) }
        for prefix in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/"] {
            if trimmed.hasPrefix(prefix) {
                trimmed = String(trimmed.dropFirst(prefix.count))
                break
            }
        }
        // An HF repo id is "owner/name", so a file path has either 3 components
        // (owner, name, file) or 5 (owner, name, tree|resolve, rev, file).
        let parts = trimmed.split(separator: "/").map(String.init)
        let repoID: String
        let revision: String
        let filename: String
        switch parts.count {
        case 3:
            repoID = "\(parts[0])/\(parts[1])"
            revision = "main"
            filename = parts[2]
        case 5 where parts[2] == "tree" || parts[2] == "resolve":
            repoID = "\(parts[0])/\(parts[1])"
            revision = parts[3]
            filename = parts[4]
        default:
            return nil
        }
        guard filename.hasSuffix(".gguf"), !revision.isEmpty else { return nil }
        return Parsed(repoID: repoID, revision: revision, filename: filename)
    }
}
```

- [ ] **Step 8: Verify Catalog.json is bundled as a resource**

```bash
xcodegen generate
xcodebuild build -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'
```

If `Bundle.main.url(forResource: "Catalog", withExtension: "json")` would not find the file at runtime (XcodeGen may treat it as a source), add to the `Atrium` target in `project.yml`:

```yaml
    resources:
      - path: Atrium/Resources/Catalog.json
        buildPhase: resources
```

and remove it from compiled sources if XcodeGen complains about a JSON file in `sources`.

- [ ] **Step 9: Run tests to verify they pass**

```bash
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: all tests pass (28 existing + new Catalog/HF/parser tests).

- [ ] **Step 10: Commit**

```bash
git add Scripts/refresh-catalog.py Atrium/Resources/Catalog.json Atrium/Services/Catalog.swift \
        Atrium/Services/HuggingFaceClient.swift Atrium/Services/HFGGUFURLParser.swift \
        AtriumTests/CatalogTests.swift AtriumTests/HuggingFaceClientTests.swift project.yml
git commit -m "feat: add verified GGUF catalog manifest, HF URL construction, and BYO parser"
```

---

### Task 3: Device Profile + Fit Grader

**Files:**
- Create: `Atrium/Services/DeviceProfile.swift`
- Create: `Atrium/Services/FitGrader.swift`
- Test: `AtriumTests/FitGraderTests.swift`

**Interfaces:**
- Consumes: `CatalogEntry` (Task 2)
- Produces (used by Tasks 6, 7):
  - `struct DeviceProfile: Sendable { let availableRAMBytes: Int64; let chipName: String; let isSimulator: Bool }` + `enum DeviceProfileProvider { static func current() -> DeviceProfile }` (probing behind a seam; `os_proc_available_memory()` from `os.log`, `sysctl` hw.machine for chip, `#if targetEnvironment(simulator)`)
  - `enum DeviceFit: Sendable, Equatable { case great, usable, notRecommended(String) }`
  - `enum FitGrader { static func grade(entry: CatalogEntry, profile: DeviceProfile) -> DeviceFit; static let runtimeOverheadBytes: Int64 = 250_000_000; static func requiredBytes(for entry: CatalogEntry) -> Int64 }`
  - Grading heuristic (documented in code): `required = sizeBytes + estimatedKVBytes + runtimeOverheadBytes`; `required <= 0.45 * available` → `.great`; `<= 0.75 * available` → `.usable`; else `.notRecommended("needs ~X MB, device has ~Y MB available")`

- [ ] **Step 1: Write failing tests — `AtriumTests/FitGraderTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct FitGraderTests {
    private func entry(sizeBytes: Int64, kv: Int64 = 100_000_000) -> CatalogEntry {
        CatalogEntry(id: "t", name: "T", family: "F", repoID: "a/b", revision: "r",
                     filename: "f.gguf", sizeBytes: sizeBytes, quantization: "Q4_K_M",
                     contextLength: 4096, estimatedKVBytes: kv, license: "MIT",
                     sha256: String(repeating: "a", count: 64))
    }
    private func profile(ram: Int64) -> DeviceProfile {
        DeviceProfile(availableRAMBytes: ram, chipName: "test", isSimulator: false)
    }

    @Test func requiredIncludesWeightsKVAndOverhead() {
        let e = entry(sizeBytes: 1_000_000_000, kv: 200_000_000)
        #expect(FitGrader.requiredBytes(for: e) == 1_000_000_000 + 200_000_000 + FitGrader.runtimeOverheadBytes)
    }

    @Test func gradesGreatUsableAndNotRecommended() {
        // available 4 GB: great <= 1.8 GB required, usable <= 3.0 GB
        let small = entry(sizeBytes: 100_000_000)          // req 0.35 GB → great
        let medium = entry(sizeBytes: 1_400_000_000)       // req 1.65 GB → great (<=1.8)
        let tight = entry(sizeBytes: 2_600_000_000)        // req 2.85 GB → usable
        let huge = entry(sizeBytes: 4_000_000_000)         // req 4.25 GB → not recommended
        let p = profile(ram: 4_000_000_000)
        #expect(FitGrader.grade(entry: small, profile: p) == .great)
        #expect(FitGrader.grade(entry: medium, profile: p) == .great)
        #expect(FitGrader.grade(entry: tight, profile: p) == .usable)
        if case .notRecommended = FitGrader.grade(entry: huge, profile: p) {} else {
            #expect(Bool(false), "huge model must be notRecommended")
        }
    }

    @Test func simulatorStillGradesButChipNameReflectsIt() {
        let p = DeviceProfile(availableRAMBytes: 8_000_000_000, chipName: "Apple M2", isSimulator: true)
        // Grading is RAM-driven; simulator flag must not crash grading
        #expect(FitGrader.grade(entry: entry(sizeBytes: 100_000_000), profile: p) == .great)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail** — expected compile errors (`DeviceProfile`, `FitGrader` undefined).

- [ ] **Step 3: Create `Atrium/Services/DeviceProfile.swift`**

```swift
import Foundation
import os

struct DeviceProfile: Sendable {
    let availableRAMBytes: Int64
    let chipName: String
    let isSimulator: Bool
}

/// Probes the running device. Kept separate from FitGrader so grading is a
/// pure function testable with fixtures.
enum DeviceProfileProvider {
    static func current() -> DeviceProfile {
        DeviceProfile(
            availableRAMBytes: os_proc_available_memory(),
            chipName: chipIdentifier(),
            isSimulator: isSimulator
        )
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    private static func chipIdentifier() -> String {
        var size: Int = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else {
            return "unknown"
        }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &bytes, &size, nil, 0) == 0 else {
            return "unknown"
        }
        return String(cString: bytes)
    }
}
```

- [ ] **Step 4: Create `Atrium/Services/FitGrader.swift`**

```swift
import Foundation

enum DeviceFit: Sendable, Equatable {
    case great
    case usable
    case notRecommended(String)
}

/// Heuristic device-fit grading (spec §4.2). Not a benchmark: an approximate
/// memory budget check that keeps the default model choice safe.
///
/// required = weights + KV-cache estimate + runtime overhead
/// great:        required <= 45% of available RAM
/// usable:       required <= 75% of available RAM
/// notRecommended: otherwise
enum FitGrader {
    /// llama.cpp runtime, Metal buffers, tokenizers, KV fragmentation headroom.
    static let runtimeOverheadBytes: Int64 = 250_000_000

    static func requiredBytes(for entry: CatalogEntry) -> Int64 {
        entry.sizeBytes + entry.estimatedKVBytes + runtimeOverheadBytes
    }

    static func grade(entry: CatalogEntry, profile: DeviceProfile) -> DeviceFit {
        let required = requiredBytes(for: entry)
        let available = profile.availableRAMBytes
        if required * 100 <= Int64(45) * available { return .great }
        if required * 100 <= Int64(75) * available { return .usable }
        let neededMB = required / 1_000_000
        let availableMB = available / 1_000_000
        return .notRecommended("Needs ~\(neededMB) MB; ~\(availableMB) MB available")
    }
}
```

- [ ] **Step 5: Run tests to verify they pass** — expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add Atrium/Services/DeviceProfile.swift Atrium/Services/FitGrader.swift AtriumTests/FitGraderTests.swift
git commit -m "feat: add device profiling and heuristic model-fit grading"
```

---

### Task 4: Model Registry, Checksums, Download Manager

**Files:**
- Create: `Atrium/Services/FileChecksum.swift`
- Create: `Atrium/Services/ModelRegistry.swift`
- Create: `Atrium/Services/DownloadManager.swift`
- Test: `AtriumTests/FileChecksumTests.swift`, `AtriumTests/ModelRegistryTests.swift`, `AtriumTests/DownloadManagerTests.swift`

**Interfaces:**
- Consumes: `CatalogEntry` (Task 2)
- Produces (used by Tasks 6, 7):
  - `enum FileChecksum { static func sha256(of url: URL) throws -> String }` (lowercase hex, CryptoKit)
  - `struct InstalledModel: Codable, Identifiable, Sendable { var id: String; var displayName: String; var repoID: String; var revision: String; var filename: String; var sizeBytes: Int64; var localPath: String; var installedAt: Date; var source: String; var catalogID: String?; var contextLength: Int }`
  - `struct ModelRegistry { let modelsDirectory: URL; init(modelsDirectory: URL = ModelRegistry.defaultDirectory()); static var defaultDirectory: URL; func list() throws -> [InstalledModel]; func register(_ model: InstalledModel) throws; func unregister(id: String, deleteFile: Bool) throws; func modelURL(id: String) throws -> URL; func totalSizeBytes() throws -> Int64; func contains(id: String) -> Bool }` — index at `<modelsDirectory>/registry.json`, model files at `<modelsDirectory>/models/<id>/<filename>`
  - `enum DownloadError: Error { case insufficientDiskSpace(available: Int64, required: Int64), checksumMismatch(expected: String, actual: String), httpStatus(Int), network(Error), cancelled, destinationExists }`
  - `protocol DownloadTransacting: Sendable { func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws }`
  - `struct URLSessionDownloadTransport: DownloadTransacting` — ephemeral session, delegate progress via continuation, persists/resumes `resumeData` keyed by destination path, retries once with resumeData
  - `struct DownloadDescriptor: Sendable { let id: String; let sourceURL: URL; let destinationURL: URL; let expectedSHA256: String?; let requiredFreeBytes: Int64 }`
  - `enum DownloadState: Equatable, Sendable { case queued, downloading(Double), verifying, completed, failed(String), cancelled }`
  - `@MainActor @Observable final class DownloadTask { let id: String; private(set) var state: DownloadState; ... }`
  - `actor DownloadManager { init(registry:transport:fileSpaceProbe:); func start(_ descriptor: DownloadDescriptor, task: DownloadTask) async -> URL; func cancel(_ id: String) }` — fileSpaceProbe seam: `protocol FileSpaceProviding { func availableBytes(for url: URL) -> Int64? }` + `VolumeSpaceProvider` using `resourceValues([.volumeAvailableCapacityForImportantUsageKey])`

- [ ] **Step 1: Write failing tests — `AtriumTests/FileChecksumTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct FileChecksumTests {
    @Test func knownVector() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("checksum-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: file)
        // echo -n abc | shasum -a 256
        #expect(try FileChecksum.sha256(of: file) ==
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) {
            _ = try FileChecksum.sha256(of: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)"))
        }
    }
}
```

- [ ] **Step 2: Write failing tests — `AtriumTests/ModelRegistryTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

@MainActor
struct ModelRegistryTests {
    private func makeRegistry() throws -> (ModelRegistry, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("registry-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (ModelRegistry(modelsDirectory: dir), dir)
    }

    private func sample(id: String = "m1", size: Int64 = 1000) -> InstalledModel {
        InstalledModel(id: id, displayName: "M", repoID: "a/b", revision: "r",
                       filename: "m.gguf", sizeBytes: size, localPath: "models/\(id)/m.gguf",
                       installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096)
    }

    @Test func registerListAndTotal() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try registry.list().isEmpty)
        try registry.register(sample(id: "a", size: 500))
        try registry.register(sample(id: "b", size: 700))
        let list = try registry.list()
        #expect(list.map(\.id).sorted() == ["a", "b"])
        #expect(try registry.totalSizeBytes() == 1200)
        #expect(registry.contains(id: "a"))
    }

    @Test func unregisterDeletesFileWhenAsked() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = sample()
        try registry.register(model)
        let fileURL = dir.appendingPathComponent(model.localPath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: fileURL)
        try registry.unregister(id: model.id, deleteFile: true)
        #expect(try registry.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func modelURLPointsInsideModelsDirectory() throws {
        let (registry, dir) = try makeRegistry()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = sample(id: "zz")
        try registry.register(model)
        let url = try registry.modelURL(id: "zz")
        #expect(url.path.hasPrefix(dir.path))
        #expect(url.lastPathComponent == "m.gguf")
    }
}
```

- [ ] **Step 3: Write failing tests — `AtriumTests/DownloadManagerTests.swift`**

```swift
import Testing
import Foundation
import Observation
@testable import Atrium

private struct FakeTransport: DownloadTransacting {
    enum Behavior { case success, fail(DownloadError), resumeThenSuccess }
    let behavior: Behavior
    var runCount = 0
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        runCount += 1
        switch behavior {
        case .fail(let error): throw error
        case .success, .resumeThenSuccess:
            if behavior == .resumeThenSuccess && runCount == 1 {
                throw DownloadError.network(URLError(.timedOut))
            }
            progress(0.5); progress(1.0)
            try Data("modelbytes".utf8).write(to: destination)
        }
    }
}

private struct FakeSpace: FileSpaceProviding {
    let available: Int64?
    func availableBytes(for url: URL) -> Int64? { available }
}

@MainActor
struct DownloadManagerTests {
    private func descriptor(dir: URL, id: String = "d1", sha: String? = nil) -> DownloadDescriptor {
        DownloadDescriptor(id: id,
                           sourceURL: URL(string: "https://huggingface.co/a/b/resolve/r/m.gguf")!,
                           destinationURL: dir.appendingPathComponent("models/\(id)/m.gguf"),
                           expectedSHA256: sha,
                           requiredFreeBytes: 1_000)
    }

    @Test func successfulDownloadVerifiesAndRegisters() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        // Compute the sha256 of the exact bytes FakeTransport writes ("modelbytes"):
        let data = Data("modelbytes".utf8)
        let tmp = dir.appendingPathComponent("tmp-input")
        try data.write(to: tmp)
        let expected = try FileChecksum.sha256(of: tmp)
        try FileManager.default.removeItem(at: tmp)

        let manager = DownloadManager(registry: registry,
                                      transport: FakeTransport(behavior: .success),
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d1")
        let url = try await manager.start(descriptor(dir: dir, sha: expected), task: task)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try registry.list().map(\.id) == ["d1"])
        #expect(task.state == .completed)
    }

    @Test func checksumMismatchDeletesFileAndFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let manager = DownloadManager(registry: registry,
                                      transport: FakeTransport(behavior: .success),
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d2")
        let badSHA = String(repeating: "0", count: 64)
        await #expect(throws: DownloadError.self) {
            _ = try await manager.start(descriptor(dir: dir, id: "d2", sha: badSHA), task: task)
        }
        #expect(try registry.list().isEmpty)
        if case .failed = task.state {} else { #expect(Bool(false), "task must be failed") }
    }

    @Test func diskSpaceCheckRunsBeforeDownload() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let transport = FakeTransport(behavior: .success)
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakeSpace(available: 10))
        let task = DownloadTask(id: "d3")
        await #expect(throws: DownloadError.self) {
            _ = try await manager.start(descriptor(dir: dir, id: "d3"), task: task)
        }
        #expect(transport.runCount == 0) // never started the transfer
    }

    @Test func resumeRetryUsesResumeDataOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = ModelRegistry(modelsDirectory: dir)
        let transport = FakeTransport(behavior: .resumeThenSuccess)
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakeSpace(available: 10_000_000))
        let task = DownloadTask(id: "d4")
        _ = try await manager.start(descriptor(dir: dir, id: "d4"), task: task)
        #expect(transport.runCount == 2)
        #expect(task.state == .completed)
    }
}
```

**Note:** the `sha` constant in the first test is computed at runtime from the same bytes the fake transport writes — keep that pattern (no hardcoded digest for "modelbytes"). `DownloadTask.state` must be comparable with `==` (it is, via the `Equatable` enum). If `#expect(throws:)` with an async closure needs `await #expect(throws:)`, use the async variant available in the installed Swift Testing version.

- [ ] **Step 4: Run tests to verify they fail** — expected compile errors (`FileChecksum`, `ModelRegistry`, `DownloadManager`, `DownloadTask`, etc. undefined).

- [ ] **Step 5: Create `Atrium/Services/FileChecksum.swift`**

```swift
import Foundation
import CryptoKit

enum FileChecksum {
    /// Streams the file in 1 MB chunks (models are multi-GB) and returns the
    /// lowercase hex SHA-256.
    static func sha256(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1_045_760 // 1 MB + 64 (SHA block size)
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
```

- [ ] **Step 6: Create `Atrium/Services/ModelRegistry.swift`**

```swift
import Foundation

struct InstalledModel: Codable, Identifiable, Sendable {
    var id: String
    var displayName: String
    var repoID: String
    var revision: String
    var filename: String
    var sizeBytes: Int64
    /// Path relative to the registry's modelsDirectory.
    var localPath: String
    var installedAt: Date
    /// "catalog" or "byo"
    var source: String
    var catalogID: String?
    var contextLength: Int
}

/// Index of installed models (JSON) plus the on-disk file layout.
/// Files live at <modelsDirectory>/models/<id>/<filename>.
struct ModelRegistry {
    let modelsDirectory: URL

    init(modelsDirectory: URL) {
        self.modelsDirectory = modelsDirectory
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AtriumModels", isDirectory: true)
    }

    private var indexURL: URL { modelsDirectory.appendingPathComponent("registry.json") }
    private var modelsRoot: URL { modelsDirectory.appendingPathComponent("models", isDirectory: true) }

    func list() throws -> [InstalledModel] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        let data = try Data(contentsOf: indexURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([InstalledModel].self, from: data)
    }

    func register(_ model: InstalledModel) throws {
        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        var all = try list()
        all.removeAll { $0.id == model.id }
        all.append(model)
        try save(all)
    }

    func unregister(id: String, deleteFile: Bool) throws {
        var all = try list()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let model = all[index]
        all.remove(at: index)
        try save(all)
        if deleteFile {
            let url = try modelURL(id: id)
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    func modelURL(id: String) throws -> URL {
        let model = try list().first { $0.id == id }
        guard let model else { throw RegistryError.notFound(id) }
        return modelsDirectory.appendingPathComponent(model.localPath)
    }

    func totalSizeBytes() throws -> Int64 {
        try list().reduce(0) { $0 + $1.sizeBytes }
    }

    func contains(id: String) -> Bool {
        (try? list().contains(where: { $0.id == id })) ?? false
    }

    private func save(_ models: [InstalledModel]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(models).write(to: indexURL)
    }

    enum RegistryError: Error { case notFound(String) }
}
```

- [ ] **Step 7: Create `Atrium/Services/DownloadManager.swift`**

```swift
import Foundation
import Observation

// MARK: - Errors, descriptors, state

enum DownloadError: Error, Equatable {
    case insufficientDiskSpace(available: Int64, required: Int64)
    case checksumMismatch(expected: String, actual: String)
    case httpStatus(Int)
    case network(String)
    case cancelled
    case destinationExists
}

struct DownloadDescriptor: Sendable {
    let id: String
    let sourceURL: URL
    let destinationURL: URL
    let expectedSHA256: String?
    let requiredFreeBytes: Int64
}

enum DownloadState: Equatable, Sendable {
    case queued
    case downloading(Double)
    case verifying
    case completed
    case failed(String)
    case cancelled
}

@MainActor
@Observable
final class DownloadTask {
    let id: String
    private(set) var state: DownloadState = .queued

    init(id: String) { self.id = id }

    fileprivate func update(_ newState: DownloadState) {
        // Only main-actor mutations reach here (manager hops to MainActor).
        state = newState
    }
}

// MARK: - Transport seam

protocol DownloadTransacting: Sendable {
    /// Downloads `source` to `destination`, reporting 0...1 progress.
    /// Implementations are responsible for resume support.
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

protocol FileSpaceProviding: Sendable {
    func availableBytes(for url: URL) -> Int64?
}

struct VolumeSpaceProvider: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? {
        let key = URLResourceKeys.volumeAvailableCapacityForImportantUsageKey
        guard let values = try? url.resourceValues(forKeys: [key]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }
}

/// Ephemeral-session transport with resumeData retry (one retry per destination).
struct URLSessionDownloadTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let resumeKey = destination.path
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config, delegate: ProgressDelegate(progress: progress), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: source)
        request.setValue("Atrium/2.0", forHTTPHeaderField: "User-Agent")

        if let data = ResumeStore.shared.data(forKey: resumeKey) {
            request = URLRequest(url: source)
            // URLSession resume API:
            let (task, _) = session.downloadTask(with: data)
            let result = try await task.value
            try finish(result: result, destination: destination)
            return
        }

        let (task, _) = session.downloadTask(with: request)
        do {
            let result = try await task.value
            try finish(result: result, destination: destination)
        } catch let urlError as URLError {
            if urlError.code == .networkConnectionLost || urlError.code == .timedOut,
               let resumeData = urlError.resumeData, !resumeData.isEmpty {
                ResumeStore.shared.save(resumeData, forKey: resumeKey)
                throw DownloadError.network("transient — will retry with resume data")
            }
            throw DownloadError.network(urlError.localizedDescription)
        } catch let error as DownloadError {
            throw error
        } catch {
            throw DownloadError.network(error.localizedDescription)
        }
    }

    private func finish(result: URLSession.DownloadResult, destination: URL) throws {
        switch result {
        case .error(let error, _):
            if let dl = error as? URLError {
                if let resumeData = dl.resumeData, !resumeData.isEmpty {
                    ResumeStore.shared.save(resumeData, forKey: destination.path)
                }
                throw DownloadError.network(dl.localizedDescription)
            }
            throw DownloadError.network(error.localizedDescription)
        case .failure(let status):
            throw DownloadError.httpStatus(status)
        case .success(let fileURL, let response):
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw DownloadError.httpStatus(http.statusCode)
            }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: fileURL, to: destination)
            ResumeStore.shared.remove(forKey: destination.path)
        }
    }
}

/// Persists URLSession resumeData between attempts (in-memory for the session;
/// downloads that outlive app termination restart from zero — acceptable v1).
final class ResumeStore: @unchecked Sendable {
    static let shared = ResumeStore()
    private var storage: [String: Data] = [:]
    private let lock = NSLock()
    func save(_ data: Data, forKey key: String) { lock.lock(); storage[key] = data; lock.unlock() }
    func data(forKey key: String) -> Data? { lock.lock(); defer { lock.unlock() }; return storage[key] }
    func remove(forKey key: String) { lock.lock(); storage[key] = nil; lock.unlock() }
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }
}

// MARK: - Manager

actor DownloadManager {
    private let registry: ModelRegistry
    private let transport: any DownloadTransacting
    private let fileSpaceProbe: any FileSpaceProviding
    private var running: [String: Task<URL, any Error>] = [:]

    init(registry: ModelRegistry,
         transport: any DownloadTransacting,
         fileSpaceProbe: any FileSpaceProviding = VolumeSpaceProvider()) {
        self.registry = registry
        self.transport = transport
        self.fileSpaceProbe = fileSpaceProbe
    }

    func start(_ descriptor: DownloadDescriptor, task: DownloadTask) async throws -> URL {
        let task = Task<URL, any Error> {
            try await self.run(descriptor)
        }
        running[descriptor.id] = task
        defer { running[descriptor.id] = nil }
        do {
            let url = try await task.value
            await MainActor.run { task.update(.completed) }
            return url
        } catch {
            await MainActor.run {
                if case DownloadError.cancelled = error {
                    task.update(.cancelled)
                } else {
                    task.update(.failed(String(describing: error)))
                }
            }
            throw error
        }
    }

    func cancel(_ id: String) {
        running[id]?.cancel()
    }

    private func run(_ descriptor: DownloadDescriptor) async throws -> URL {
        let destination = descriptor.destinationURL

        // 1. Disk space pre-check (spec §4.1)
        if let available = fileSpaceProbe.availableBytes(for: destination),
           available < descriptor.requiredFreeBytes {
            throw DownloadError.insufficientDiskSpace(available: available,
                                                     required: descriptor.requiredFreeBytes)
        }

        // 2. Transfer (one resume retry)
        await MainActor.run { task? }
        try await transferWithRetry(descriptor)

        // 3. Verify checksum
        if let expected = descriptor.expectedSHA256 {
            await MainActor.run { }
            let actual = try FileChecksum.sha256(of: destination)
            guard actual == expected else {
                try? FileManager.default.removeItem(at: destination)
                throw DownloadError.checksumMismatch(expected: expected, actual: actual)
            }
        }

        // 4. Register
        let id = descriptor.id
        let model = InstalledModel(
            id: id,
            displayName: id,
            repoID: "", revision: "", filename: destination.lastPathComponent,
            sizeBytes: (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0,
            localPath: "models/\(id)/\(destination.lastPathComponent)",
            installedAt: .now, source: "byo", catalogID: nil, contextLength: 4096
        )
        try registry.register(model)
        return destination
    }

    private func transferWithRetry(_ descriptor: DownloadDescriptor) async throws {
        do {
            try await transport.run(source: descriptor.sourceURL,
                                    destination: descriptor.destinationURL,
                                    progress: { _ in })
        } catch let error as DownloadError {
            if case .network = error {
                // One resume retry
                try await transport.run(source: descriptor.sourceURL,
                                        destination: descriptor.destinationURL,
                                        progress: { _ in })
                return
            }
            throw error
        }
    }
}
```

**Note for the implementer:** the sketch above has placeholders you must complete correctly — specifically:
1. `DownloadTask` state updates during download/verify must actually fire: give `DownloadManager.run` access to the `DownloadTask` (pass it through `start` → `run`) and hop to `@MainActor` for `.downloading(fraction)` (from the transport progress handler), `.verifying`, and terminal states. Remove the stray `await MainActor.run { task? }` lines.
2. The resume-retry logic: `URLSessionDownloadTransport` stores resumeData in `ResumeStore`; `DownloadManager.transferWithRetry` retries once when the transport throws `.network`. Keep exactly one retry.
3. Registration metadata (`displayName`, `repoID`, `revision`, `catalogID`, `contextLength`, `source`) must come from the caller, not be hardcoded — extend `DownloadDescriptor` with a `model: InstalledModel` field (the fully-populated record minus `sizeBytes`/`localPath`, which the manager fills from the downloaded file) and register that. Update the tests' `descriptor(...)` helper accordingly (add a `model:` parameter built from a helper).
4. `installedAt`/`sizeBytes`/`localPath` are set by the manager at registration time.
5. Keep the public interfaces exactly as specified in the Interfaces block (the tests are the contract); adapt internals as needed. The tests must pass unmodified except for the `descriptor(...)` helper gaining the `model:` argument — update the test helper accordingly and note it in your report.

- [ ] **Step 8: Run tests to verify they pass** — expected: all new tests pass, full suite green.

- [ ] **Step 9: Commit**

```bash
git add Atrium/Services/FileChecksum.swift Atrium/Services/ModelRegistry.swift \
        Atrium/Services/DownloadManager.swift AtriumTests/FileChecksumTests.swift \
        AtriumTests/ModelRegistryTests.swift AtriumTests/DownloadManagerTests.swift
git commit -m "feat: add model registry, SHA-256 verification, and resumable download manager"
```

---

### Task 5: LlamaContext Bridge, Chat Template, LlamaEngine

**Files:**
- Create: `Atrium/Engine/LlamaContext.swift`
- Create: `Atrium/Engine/ChatTemplate.swift`
- Create: `Atrium/Engine/LlamaEngine.swift`
- Test: `AtriumTests/ChatTemplateTests.swift`, `AtriumTests/LlamaEngineTests.swift`

**Interfaces:**
- Consumes: `ChatRequest`, `ChatTurn`, `LanguageModelEngine` (Plan 1); `LlamaBackend` (Task 1); `CatalogEntry` fields via callers (Tasks 6/7 pass `modelURL`, `contextLength`, `displayName`)
- Produces:
  - `enum LlamaEngineError: Error, LocalizedError { case modelLoadFailed(String), contextInitFailed, chatTemplateFailed, generationFailed(String) }`
  - `actor LlamaContext` — `init(modelURL:maxTokens:nCtx:temperature:) throws`; `static func chatTemplate() throws -> String`; `func completionInit(text:temperature:)`; `func completionLoop() -> String`; `var isDone: Bool`; `func clear()`
  - `enum ChatTemplate { static func apply(template: String, systemPrompt: String?, history: [ChatTurn]) throws -> String }`
  - `struct LlamaEngine: LanguageModelEngine` — `init(displayName:modelURL:contextLength:maxTokens:temperature:default:)`; single-active-context cache keyed by model path (previous context released when a new one loads)
- Reference bridge: llama.cpp `examples/llama.swiftui/llama.cpp.swift/LibLlama.swift` at tag b13171 (fetched during Task 1 research; the local clone at `.build/llama.cpp-src` has it). Adapt, do not invent: keep the `llama_batch_ext_*` API usage, sampler chain, UTF-8 piece accumulation (`temporaryInvalidCChars`), `tokenize`, `token_to_piece`, `clear` semantics. Drop `bench`/`model_info` printing. Changes from the example: per-generation sampler (temperature parameter), no prints, no `llama_backend_free` in deinit (Task 1's `LlamaBackend` owns backend lifetime), and `completionInit` takes the already-templated prompt string.

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatTemplateTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct ChatTemplateTests {
    // A minimal non-jinja template llama.cpp's applier supports per-message.
    private let template = "<|{{ role }}|>{{ content }}<|end|>\n"

    @Test func appliesRolesAndContent() throws {
        let history = [
            ChatTurn(role: .user, content: "Hello"),
            ChatTurn(role: .assistant, content: "Hi there"),
            ChatTurn(role: .user, content: "Brainstorm names")
        ]
        let result = try ChatTemplate.apply(template: template, systemPrompt: nil, history: history)
        #expect(result.contains("Hello"))
        #expect(result.contains("Brainstorm names"))
        #expect(result.contains("<|user|>"))
        #expect(result.contains("<|assistant|>"))
        // Ordering: user content appears before the following assistant content
        if let hello = result.range(of: "Hello"), let brainstorm = result.range(of: "Brainstorm names") {
            #expect(hello.location < brainstorm.location)
        } else {
            #expect(Bool(false))
        }
    }

    @Test func systemPromptIsIncludedWhenPresent() throws {
        let history = [ChatTurn(role: .user, content: "hi")]
        let withSystem = try ChatTemplate.apply(template: template, systemPrompt: "You are a teacher.", history: history)
        let withoutSystem = try ChatTemplate.apply(template: template, systemPrompt: nil, history: history)
        #expect(withSystem.contains("You are a teacher."))
        #expect(!withoutSystem.contains("teacher"))
    }
}
```

**Note:** if the installed llama.cpp version's `llama_chat_apply_template` does not substitute `{{ role }}`/`{{ content }}` in a loop-free template the way these tests assume, inspect `Headers/llama.h` in `Vendors/llama.xcframework/ios-arm64/llama.framework` for the exact contract, adjust the TEST TEMPLATE (not the assertions' intent: roles and content present, ordering preserved, system included), and document the adjustment in your report. The assertions' intent is the contract.

- [ ] **Step 2: Write failing tests — `AtriumTests/LlamaEngineTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

struct LlamaEngineTests {
    @Test func generateThrowsWhenModelFileMissing() async {
        let engine = LlamaEngine(displayName: "Missing",
                                 modelURL: URL(fileURLWithPath: "/nonexistent/model.gguf"),
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7)
        var caught: (any Error)?
        do {
            for try await _ in engine.generate(request: ChatRequest(history: [])) {}
        } catch {
            caught = error
        }
        #expect(caught is LlamaEngineError)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"] != nil))
    func integrationGeneratesAndStops() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["ATRIUM_TEST_MODEL"])
        let engine = LlamaEngine(displayName: "Test", modelURL: URL(fileURLWithPath: path),
                                 contextLength: 2048, maxTokens: 64, temperature: 0.7)
        let request = ChatRequest(history: [ChatTurn(role: .user, content: "Say hello in one word.")])
        var output = ""
        for try await token in engine.generate(request: request) {
            output += token
            #expect(output.count < 5000, "runaway generation")
        }
        #expect(!output.isEmpty)
    }
}
```

The integration test runs only with `ATRIUM_TEST_MODEL=/path/to/model.gguf` set (Task 9 exercises it with SmolLM2-135M). It must be skipped (not failed) when the env var is absent — `.enabled(if:)` handles that.

- [ ] **Step 3: Run tests to verify they fail** — expected compile errors (`LlamaEngine`, `ChatTemplate`, `LlamaEngineError` undefined).

- [ ] **Step 4: Create `Atrium/Engine/ChatTemplate.swift`**

```swift
import Foundation
import llama

/// Applies a GGUF chat template via llama.cpp's official C API.
/// Two-pass: size query, then fill. All C buffers are freed before return.
enum ChatTemplate {
    static func apply(template: String, systemPrompt: String?, history: [ChatTurn]) throws -> String {
        var messages: [llama_chat_message] = []
        var allocations: [UnsafeMutablePointer<CChar>] = []
        defer {
            for pointer in allocations { pointer.deallocate() }
        }

        func cstring(_ value: String) -> UnsafeMutablePointer<CChar> {
            let pointer = UnsafeMutablePointer<CChar>.allocate(capacity: value.utf8.count + 1)
            allocations.append(pointer)
            _ = value.withUTF8 { buffer in
                copy(buffer.baseAddress!, pointer, buffer.count)
                pointer[buffer.count] = 0
            }
            return pointer
        }

        if let systemPrompt, !systemPrompt.isEmpty {
            messages.append(llama_chat_message(role: cstring("system"), content: cstring(systemPrompt)))
        }
        for turn in history {
            let role = turn.role == .user ? "user" : "assistant"
            messages.append(llama_chat_message(role: cstring(role), content: cstring(turn.content)))
        }

        let templateCString = template
        var capacity: Int32 = 0
        let needed = templateCString.withUTF8 { templateBuffer -> Int32 in
            messages.withUnsafeBufferPointer { messageBuffer in
                llama_chat_apply_template(
                    nil,
                    templateBuffer.baseAddress,
                    messageBuffer.baseAddress,
                    Int32(messageBuffer.count),
                    true,   // add assistant turn header so the model continues as assistant
                    nil,
                    0
                )
            }
        }
        guard needed > 0 else { throw LlamaEngineError.chatTemplateFailed }
        capacity = needed + 1

        let resultPointer = UnsafeMutablePointer<CChar>.allocate(capacity: Int(capacity))
        defer { resultPointer.deallocate() }
        let written = templateCString.withUTF8 { templateBuffer -> Int32 in
            messages.withUnsafeBufferPointer { messageBuffer in
                llama_chat_apply_template(
                    nil,
                    templateBuffer.baseAddress,
                    messageBuffer.baseAddress,
                    Int32(messageBuffer.count),
                    true,
                    resultPointer,
                    capacity
                )
            }
        }
        guard written > 0 else { throw LlamaEngineError.chatTemplateFailed }
        return String(cString: resultPointer)
    }
}
```

**Note:** verify the exact `llama_chat_message` field names and `llama_chat_apply_template` parameter order against `Vendors/llama.xcframework/ios-arm64/llama.framework/Headers/llama.h` (the struct fields are `role` and `content`; the API takes `const void *model` first — `nil` is allowed when passing an explicit template). Adjust the call to the header's truth; keep the tests as the contract.

- [ ] **Step 5: Create `Atrium/Engine/LlamaContext.swift`**

Adapt from `.build/llama.cpp-src/examples/llama.swiftui/llama.cpp.swift/LibLlama.swift` (same tag as the vendored framework). The adapted file must contain:

```swift
import Foundation
import llama

enum LlamaEngineError: Error, LocalizedError {
    case modelLoadFailed(String)
    case contextInitFailed
    case chatTemplateFailed
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let path): return "Could not load model at \(path)"
        case .contextInitFailed: return "Could not initialize the llama context"
        case .chatTemplateFailed: return "Could not apply the model's chat template"
        case .generationFailed(let reason): return "Generation failed: \(reason)"
        }
    }
}

/// Actor-wrapped llama.cpp context, adapted from llama.cpp's official
/// examples/llama.swiftui bridge (tag b13171), with these deliberate changes:
/// - per-generation sampler chain (temperature is a completionInit parameter)
/// - no benchmarking/printing code
/// - backend lifetime owned by LlamaBackend (never freed here)
/// - completionInit takes an already-templated prompt
actor LlamaContext {
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    private let batch: OpaquePointer
    private var sampling: UnsafeMutablePointer<llama_sampler>?
    private var tokensList: [llama_token] = []
    private var temporaryInvalidCChars: [CChar] = []

    private(set) var isDone = false
    var nLen: Int32
    private var nCur: Int32 = 0

    init(modelURL: URL, maxTokens: Int32, nCtx: Int32) throws {
        self.nLen = maxTokens
        LlamaBackend.ensureInitialized()

        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0   // CPU on simulator; Metal on device
        #else
        modelParams.n_gpu_layers = 999 // full Metal offload on device
        #endif

        guard let model = llama_model_load_from_file(modelURL.path, modelParams) else {
            throw LlamaEngineError.modelLoadFailed(modelURL.path)
        }
        self.model = model

        let nThreads = max(1, min(8, ProcessInfo.processInfo.processorCount - 2))
        var ctxParams = llama_context_default_params()
        ctxParams.nCtx = nCtx
        ctxParams.nThreads = nThreads
        ctxParams.nThreadsBatch = nThreads

        guard let context = llama_init_from_model(model, ctxParams) else {
            llama_model_free(model)
            throw LlamaEngineError.contextInitFailed
        }
        self.context = context
        self.vocab = llama_model_get_vocab(model)
        self.batch = llama_batch_ext_init(context)
    }

    deinit {
        if let sampling { llama_sampler_free(sampling) }
        llama_batch_ext_free(batch)
        llama_model_free(model)
        llama_free(context)
    }

    func chatTemplate() throws -> String {
        guard let cTemplate = llama_model_chat_template(model, nil) else {
            throw LlamaEngineError.chatTemplateFailed
        }
        return String(cString: cTemplate)
    }

    func completionInit(text: String, temperature: Float) {
        LlamaBackend.ensureInitialized()
        if let sampling { llama_sampler_free(sampling) }
        let sparams = llama_sampler_chain_default_params()
        let chain = llama_sampler_chain_init(sparams)
        llama_sampler_chain_add(chain, llama_sampler_init_temp(temperature))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(1234))
        sampling = chain

        isDone = false
        nCur = 0
        tokensList = tokenize(text: text, addBOS: true)
        temporaryInvalidCChars = []

        llama_batch_ext_clear(batch)
        for (i, token) in tokensList.enumerated() {
            _ = addBatch(token: token, pos: Int32(i), logits: i == tokensList.count - 1)
        }
        if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
            // Prompt processing failed — surface as done-with-empty rather than crash;
            // the engine checks isDone and yields nothing.
            isDone = true
        }
        nCur = Int32(tokensList.count)
    }

    /// Returns the next decoded text piece; "" once generation is done.
    func completionLoop() -> String {
        guard let sampling, !isDone else { return "" }
        let token = llama_sampler_sample(sampling, context, -1)
        if llama_vocab_is_eog(vocab, token) || nCur >= nLen {
            isDone = true
            let tail = String(cString: temporaryInvalidCChars + [0])
            temporaryInvalidCChars.removeAll()
            return tail
        }
        let piece = tokenToPiece(token: token)
        temporaryInvalidCChars.append(contentsOf: piece)
        if let string = String(validatingUTF8: temporaryInvalidCChars + [0]) {
            temporaryInvalidCChars.removeAll()
            // Feed the next token
            llama_batch_ext_clear(batch)
            _ = addBatch(token: token, pos: nCur, logits: true)
            nCur += 1
            if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
                isDone = true
                return ""
            }
            return string
        }
        // Partial UTF-8: wait for more bytes (example's suffix-scan fallback)
        if temporaryInvalidCChars.count > 8 {
            temporaryInvalidCChars.removeAll()
        }
        llama_batch_ext_clear(batch)
        _ = addBatch(token: token, pos: nCur, logits: true)
        nCur += 1
        if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
            isDone = true
            return ""
        }
        return ""
    }

    func clear() {
        tokensList.removeAll()
        temporaryInvalidCChars.removeAll()
        isDone = false
        nCur = 0
        llama_memory_clear(llama_get_memory(context), true)
    }

    // MARK: - Private helpers (adapted verbatim in behavior from the example)

    private func addBatch(token: llama_token, pos: llama_pos, logits: Bool) -> Int32 {
        let idx = llama_batch_ext_add_token(batch, 0, token)
        if idx < 0 { return idx }
        var mutablePos = pos
        llama_batch_ext_set_pos(batch, idx, &mutablePos)
        llama_batch_ext_set_output_logits(batch, idx, logits)
        return idx
    }

    private func tokenize(text: String, addBOS: Bool) -> [llama_token] {
        let utf8Count = text.utf8.count
        let capacity = utf8Count + (addBOS ? 1 : 0) + 1
        let tokens = UnsafeMutablePointer<llama_token>.allocate(capacity: capacity)
        defer { tokens.deallocate() }
        let count = llama_tokenize(vocab, text, Int32(utf8Count), tokens, Int32(capacity), addBOS, false)
        guard count > 0 else { return [] }
        return UnsafeBufferPointer(start: tokens, count: count).map { $0 }
    }

    private func tokenToPiece(token: llama_token) -> [CChar] {
        var buffer = [CChar](repeating: 0, count: 16)
        var length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        if length < 0 {
            buffer = [CChar](repeating: 0, count: Int(-length) + 1)
            length = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        }
        guard length > 0 else { return [] }
        return Array(buffer.prefix(Int(length)))
    }
}
```

**Note:** `llama_tokenize`'s Swift signature and the `llama_batch_ext_*` helpers must match the pinned headers — read `Vendors/llama.xcframework/ios-arm64/llama.framework/Headers/llama.h` (and `llama-batch.h` if separate) and adjust argument labels/order exactly. The example file at `.build/llama.cpp-src/examples/llama.swiftui/llama.cpp.swift/LibLlama.swift` is the reference for correct call shapes at this tag; prefer its exact calls over the sketch above where they differ, keeping the deliberate changes listed in the file's doc comment. `tokenToPiece` must return `[CChar]` without a null terminator, matching the example's accumulation logic.

- [ ] **Step 6: Create `Atrium/Engine/LlamaEngine.swift`**

```swift
import Foundation

/// Real-inference implementation of Plan 1's LanguageModelEngine protocol
/// (spec §3.1 layer 4 seam). Loads one model at a time; loading a different
/// model releases the previous context (bounded RAM by design).
struct LlamaEngine: LanguageModelEngine {
    let displayName: String
    let modelURL: URL
    let contextLength: Int
    let maxTokens: Int
    let temperature: Double

    init(displayName: String, modelURL: URL, contextLength: Int, maxTokens: Int, temperature: Double) {
        self.displayName = displayName
        self.modelURL = modelURL
        self.contextLength = contextLength
        self.maxTokens = maxTokens
        self.temperature = temperature
    }

    // Single-active-context cache. Serialized by the lock; the previous
    // context is released (deinit frees llama resources) when replaced.
    private static let cacheLock = NSLock()
    private static var activeContext: LlamaContext?
    private static var activePath: String?

    static func context(for engine: LlamaEngine) throws -> LlamaContext {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if activePath == engine.modelURL.path, let activeContext {
            return activeContext
        }
        let context = try LlamaContext(
            modelURL: engine.modelURL,
            maxTokens: Int32(engine.maxTokens),
            nCtx: Int32(engine.contextLength)
        )
        activeContext = context
        activePath = engine.modelURL.path
        return context
    }

    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let context = try Self.context(for: self)
                    await context.clear()
                    let template = try await context.chatTemplate()
                    let prompt = try ChatTemplate.apply(
                        template: template,
                        systemPrompt: request.systemPrompt,
                        history: request.history
                    )
                    await context.completionInit(text: prompt, temperature: Float(request.temperature))
                    while !Task.isCancelled {
                        let piece = await context.completionLoop()
                        if await context.isDone { break }
                        if !piece.isEmpty { continuation.yield(piece) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
```

**Concurrency note:** `Self.context(for:)` mutates statics under an `NSLock` from a `Sendable` struct method — if Swift 6 strict concurrency rejects the static mutable state, convert the cache to a small `final class ContextCache: Sendable` with the same lock (preferred), or `@MainActor`-isolate nothing (generation runs off-main). Keep `LlamaEngine` itself a value type conforming to `LanguageModelEngine: Sendable`. Document whichever resolution you use.

- [ ] **Step 7: Run tests to verify they pass**

```bash
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: ChatTemplateTests pass; LlamaEngineTests missing-file test passes; integration test skipped (env var unset); full suite green.

- [ ] **Step 8: Commit**

```bash
git add Atrium/Engine/LlamaContext.swift Atrium/Engine/ChatTemplate.swift Atrium/Engine/LlamaEngine.swift \
        AtriumTests/ChatTemplateTests.swift AtriumTests/LlamaEngineTests.swift
git commit -m "feat: add llama.cpp context bridge, chat templates, and LlamaEngine"
```

---

### Task 6: Engine Wiring + Per-Chat Model Selection

**Files:**
- Modify: `Atrium/Domain/Chat.swift` (add `modelID: String?`)
- Modify: `Atrium/Engine/LanguageModelEngine.swift` (AppServices evolution)
- Create: `Atrium/Services/EngineProvider.swift`
- Create: `Atrium/Views/ModelPickerSheet.swift`
- Modify: `Atrium/Views/ChatDetailView.swift` (engine resolution; picker entry point)
- Modify: `Atrium/App/RootView.swift` (extend detail identity to `"\(chat.id)-\(chat.modelID ?? "mock")"`)
- Test: `AtriumTests/EngineProviderTests.swift`

**Interfaces:**
- Consumes: `LanguageModelEngine` (Plan 1), `MockLanguageModelEngine` (Plan 1), `ModelRegistry` (Task 4), `LlamaEngine` (Task 5), `CatalogEntry` (Task 2)
- Produces:
  - `Chat.modelID: String?` (default nil) — SwiftData lightweight migration adds the optional attribute automatically
  - `struct EngineProvider: Sendable { let registry: ModelRegistry; func engine(for chat: Chat) -> any LanguageModelEngine; func installedModels() -> [InstalledModel]; func setDefaultModelID(_ id: String?) ; var defaultModelID: String? }` — resolution order: chat.modelID → defaultModelID → MockLanguageModelEngine fallback. Resolution checks REGISTRY MEMBERSHIP ONLY (see Step 1's note): an unregistered id falls back to mock with an os.Logger debug line; a registered model whose file was deleted yields a LlamaEngine that fails loudly at generate time (LlamaEngineError.modelLoadFailed) rather than silently swapping engines mid-conversation
  - `AppServices` evolves: `static let shared` now holds `engineProvider: EngineProvider` (registry at `ModelRegistry.defaultDirectory()`, defaultModelID persisted in `UserDefaults` key `atrium.defaultModelID`); the old `engine` property is REMOVED — `ChatDetailView` updated accordingly
  - `ModelPickerSheet(chatsModelBinding...)` — lists installed models (radio selection bound to `chat.modelID`), a "Mock (no model)" option, and "Manage Models…" (presents `ModelLibraryView` — created in Task 7; in this task the button is present but the navigation target may be a placeholder the Task 7 commit replaces — NO: keep Task 6 self-contained by making the sheet's Manage button set a callback closure `onManageModels: (() -> Void)?` that ChatDetailView wires to nothing yet and Task 7 wires to the library)
  - Model-switch rebuild (pre-flight ruling 2): VM construction STAYS in `ChatDetailView` (preserving Plan 1's `@Bindable ChatTranscriptView` binding pattern — `$vm.draft` cannot project from an internally-built optional `@State`). The rebuild is achieved by extending the view identity in `RootView`: `ChatDetailView(chat: chat).id("\(chat.id)-\(chat.modelID ?? "mock")")` (replacing Plan 1's `.id(chat.id)`), so a modelID change recreates ChatDetailView, its `@State viewModel` resets, and `onAppear` builds a fresh VM resolving `AppServices.shared.engineProvider.engine(for: chat)`. Draft text is lost on model switch — documented behavior.

- [ ] **Step 1: Write failing tests — `AtriumTests/EngineProviderTests.swift`**

```swift
import Testing
import Foundation
import SwiftData
@testable import Atrium

@MainActor
struct EngineProviderTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Chat.self, Message.self, Tag.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return container.mainContext
    }

    private func registryWith(id: String, dir: URL) throws -> ModelRegistry {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        try registry.register(InstalledModel(
            id: id, displayName: "Test \(id)", repoID: "a/b", revision: "r",
            filename: "m.gguf", sizeBytes: 100, localPath: "models/\(id)/m.gguf",
            installedAt: .now, source: "catalog", catalogID: id, contextLength: 4096))
        return registry
    }

    @Test func nilModelIDFallsBackToMock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let provider = EngineProvider(registry: ModelRegistry(modelsDirectory: dir))
        let context = try makeContext()
        let chat = ChatRepository.createChat(in: context)
        #expect(provider.engine(for: chat) is MockLanguageModelEngine)
    }

    @Test func installedModelResolvesToLlamaEngine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "m1", dir: dir)
        let provider = EngineProvider(registry: registry)
        let context = try makeContext()
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "m1"
        let engine = provider.engine(for: chat)
        #expect(engine is LlamaEngine)
        #expect(engine.displayName == "Test m1")
    }

    @Test func missingFileFallsBackToMock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "ghost", dir: dir) // registered, file absent
        let provider = EngineProvider(registry: registry)
        let context = try makeContext()
        let chat = ChatRepository.createChat(in: context)
        chat.modelID = "ghost"
        #expect(provider.engine(for: chat) is MockLanguageModelEngine)
    }

    @Test func defaultModelIDUsedWhenChatHasNone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registry = try registryWith(id: "def", dir: dir)
        let provider = EngineProvider(registry: registry)
        provider.setDefaultModelID("def")
        let context = try makeContext()
        let chat = ChatRepository.createChat(in: context)
        #expect(provider.engine(for: chat) is LlamaEngine)
        // Chat-level choice wins over default
        let other = ChatRepository.createChat(in: context)
        other.modelID = nil
        #expect(provider.engine(for: other) is LlamaEngine) // falls to default
    }
}
```

**Note:** `registryWith` registers a model whose file does not exist — `installedModelResolvesToLlamaEngine` expects a `LlamaEngine` value even though the file is missing (the engine fails lazily at generate time, and `missingFileFallsBackToMock` covers the *unregistered* case). Reconcile: `EngineProvider.engine(for:)` checks registry membership AND file existence; if the test expects LlamaEngine for a registered-but-file-less model, then file-existence must NOT be part of resolution — instead resolution is registry-membership only, and `missingFileFallsBackToMock` must use an id that is NOT in the registry. Adjust the last test to use `chat.modelID = "not-in-registry"` and keep resolution = registry membership. Document the final rule in the code: *resolution checks registry membership; a missing file surfaces as a generation error, not a silent fallback* (better UX: the user sees why their model failed). Update `missingFileFallsBackToMock`'s name/body to `unregisteredIDFallsBackToMock` accordingly. The Interfaces block's "file missing → fallback" is superseded by this ruling: **registry membership only**.

- [ ] **Step 2: Run tests to verify they fail** — expected compile errors (`EngineProvider`, `Chat.modelID` undefined).

- [ ] **Step 3: Add `modelID` to `Atrium/Domain/Chat.swift`**

```swift
    /// InstalledModel id (ModelRegistry) this chat uses; nil → app default → mock.
    var modelID: String?
```

(Add to the property list; set `self.modelID = nil` in `init`.)

- [ ] **Step 4: Create `Atrium/Services/EngineProvider.swift`**

```swift
import Foundation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "EngineProvider")

/// Resolves which engine backs a chat (spec §4.3: per-chat model with global
/// default). Rule: chat.modelID → persisted defaultModelID → mock fallback.
/// Resolution checks REGISTRY MEMBERSHIP ONLY; a registered model whose file
/// was deleted fails loudly at generation time (LlamaEngineError.modelLoadFailed)
/// rather than silently swapping engines mid-conversation.
struct EngineProvider: Sendable {
    let registry: ModelRegistry

    private static let defaultKey = "atrium.defaultModelID"

    var defaultModelID: String? {
        get { UserDefaults.standard.string(forKey: Self.defaultKey) }
    }

    func setDefaultModelID(_ id: String?) {
        UserDefaults.standard.set(id, forKey: Self.defaultKey)
    }

    func installedModels() -> [InstalledModel] {
        (try? registry.list()) ?? []
    }

    func engine(for chat: Chat) -> any LanguageModelEngine {
        let candidate = chat.modelID ?? defaultModelID
        guard let candidate, registry.contains(id: candidate),
              let model = (try? registry.list())?.first(where: { $0.id == candidate }) else {
            if chat.modelID != nil {
                logger.debug("Chat references unregistered model \(chat.modelID ?? "?", privacy: .public); using mock")
            }
            return MockLanguageModelEngine()
        }
        return LlamaEngine(
            displayName: model.displayName,
            modelURL: (try? registry.modelURL(id: model.id))
                ?? ModelRegistry.defaultDirectory().appendingPathComponent(model.localPath),
            contextLength: model.contextLength,
            maxTokens: 1024,
            temperature: 0.7
        )
    }
}
```

- [ ] **Step 5: Evolve `Atrium/Engine/LanguageModelEngine.swift` (AppServices)**

Replace the `AppServices` struct:

```swift
/// App-wide service locator. Plan 2: engine resolution is per-chat via
/// EngineProvider; the mock remains the no-model fallback.
struct AppServices {
    var engineProvider: EngineProvider
    static let shared = AppServices(
        engineProvider: EngineProvider(registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory()))
    )
}
```

- [ ] **Step 6: Create `Atrium/Views/ModelPickerSheet.swift`**

```swift
import SwiftUI
import SwiftData

/// Per-chat model picker (spec §4.3). Selection writes chat.modelID; the
/// transcript view is keyed on it upstream, so switching models rebuilds the
/// ChatViewModel (composer draft is lost — documented behavior).
struct ModelPickerSheet: View {
    @Binding var modelID: String?
    let onManageModels: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private let provider = AppServices.shared.engineProvider

    var body: some View {
        NavigationStack {
            List {
                Section("Model") {
                    Button {
                        modelID = nil
                        dismiss()
                    } label: {
                        row(title: "Mock (no model)", subtitle: "Plan 1 placeholder engine",
                            selected: modelID == nil)
                    }
                    ForEach(provider.installedModels()) { model in
                        Button {
                            modelID = model.id
                            dismiss()
                        } label: {
                            row(title: model.displayName,
                                subtitle: "\(model.sizeBytes / 1_000_000) MB · \(model.source)",
                                selected: modelID == model.id)
                        }
                    }
                }
                if onManageModels != nil {
                    Section {
                        Button("Manage Models…", action: { dismiss(); onManageModels?() })
                    }
                }
            }
            .navigationTitle("Model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func row(title: String, subtitle: String, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
    }
}
```

- [ ] **Step 7: Update `Atrium/Views/ChatDetailView.swift` and `Atrium/App/RootView.swift`** (pre-flight ruling 2)

Keep Plan 1's structure — VM construction STAYS in `ChatDetailView` and `ChatTranscriptView` stays `@Bindable` (`$vm.draft` cannot project from an internally-built optional `@State`):
1. In `ChatDetailView`, the VM's `.onAppear` construction now resolves the engine via `AppServices.shared.engineProvider.engine(for: chat)` instead of `AppServices.shared.engine` (the old property is removed).
2. In `RootView`, extend the detail-column identity from Plan 1's `.id(chat.id)` to `.id("\(chat.id)-\(chat.modelID ?? "mock")")` so a modelID change recreates `ChatDetailView`, resetting its `@State viewModel` and rebuilding it with the new engine.
3. Replace the static `Text(AppServices.shared.engine.displayName)` principal-item line with the resolved engine's `displayName` (from `AppServices.shared.engineProvider.engine(for: chat).displayName`), wrapped in a `Button` that presents `ModelPickerSheet(modelID: binding-to-chat.modelID, onManageModels: nil)` — the binding writes through a small helper that saves the context (`try? modelContext.save()`).
4. Keep Task 7's `onManageModels` wiring out of this task (pass nil; Task 7 replaces nil with the library presentation).

- [ ] **Step 8: Build + test**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: EngineProviderTests pass; full suite green (existing ChatDetailView-dependent behavior unchanged under mock — Plan 1 tests don't touch views, so 28 + new).

- [ ] **Step 9: Commit**

```bash
git add Atrium/Domain/Chat.swift Atrium/Engine/LanguageModelEngine.swift Atrium/Services/EngineProvider.swift \
        Atrium/Views/ModelPickerSheet.swift Atrium/Views/ChatDetailView.swift Atrium/App/RootView.swift \
        AtriumTests/EngineProviderTests.swift
git commit -m "feat: add per-chat model selection with EngineProvider and picker sheet"
```

---

### Task 7: Model Library UI + Storage

**Files:**
- Create: `Atrium/Views/ModelLibraryView.swift`
- Create: `Atrium/ViewModels/ModelLibraryViewModel.swift`
- Modify: `Atrium/Views/ChatDetailView.swift` (wire `onManageModels`), `Atrium/Views/ChatListView.swift` (toolbar entry), `Atrium/App/RootView.swift` (sheet presentation)
- Test: `AtriumTests/ModelLibraryViewModelTests.swift`

**Interfaces:**
- Consumes: `Catalog`/`CatalogEntry`/`CatalogStore` (Task 2), `HuggingFaceClient`/`HFGGUFURLParser` (Task 2), `DeviceProfile`/`FitGrader`/`DeviceFit` (Task 3), `ModelRegistry`/`InstalledModel`/`DownloadManager`/`DownloadTask`/`DownloadDescriptor`/`DownloadError` (Task 4), `EngineProvider` (Task 6)
- Produces:
  - `@MainActor @Observable final class ModelLibraryViewModel` — `init(catalog:registry:downloadManager:profile:)`; `var installed: [InstalledModel]`; `var tasks: [String: DownloadTask]` (keyed by model id); `func fit(for entry: CatalogEntry) -> DeviceFit`; `func startDownload(_ entry: CatalogEntry)`; `func cancelDownload(id: String)`; `func delete(_ model: InstalledModel)`; `func addBYO(urlString: String) -> Bool` (parses, downloads with catalogID nil/source "byo", contextLength 4096, displayName from filename); `var totalInstalledBytes: Int64`; `func refresh()`
  - `struct ModelLibraryView: View` — sections: Installed (name, size, delete swipe; storage summary footer), Catalog (sorted great→usable→notRecommended, then by size; each row: name, family·quant, size, license, fit badge, Download button with inline progress from `tasks[id]`, Installed checkmark), Bring Your Own (TextField + Add). Presented as a sheet/fullScreenCover from the drawer toolbar (cube icon) and the picker's "Manage Models…".

- [ ] **Step 1: Write failing tests — `AtriumTests/ModelLibraryViewModelTests.swift`**

```swift
import Testing
import Foundation
@testable import Atrium

@MainActor
struct ModelLibraryViewModelTests {
    private func makeVM(transport: any DownloadTransacting = FakeOKTransport()) throws -> (ModelLibraryViewModel, ModelRegistry, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let registry = ModelRegistry(modelsDirectory: dir)
        // FakeOKTransport writes Data("modelbytes"); the catalog fixtures must
        // carry that file's REAL sha256 or checksum verification fails the tests.
        let payload = dir.appendingPathComponent("payload-input")
        try Data("modelbytes".utf8).write(to: payload)
        let payloadSHA = try FileChecksum.sha256(of: payload)
        try FileManager.default.removeItem(at: payload)
        let catalog = Catalog(version: 1, updatedAt: "2026-12-12T00:00:00+00:00", models: [
            CatalogEntry(id: "small", name: "Small", family: "F", repoID: "a/small", revision: "r1",
                         filename: "s.gguf", sizeBytes: 100_000_000, quantization: "Q4_K_M",
                         contextLength: 4096, estimatedKVBytes: 50_000_000, license: "MIT",
                         sha256: payloadSHA),
            CatalogEntry(id: "huge", name: "Huge", family: "F", repoID: "a/huge", revision: "r2",
                         filename: "h.gguf", sizeBytes: 8_000_000_000, quantization: "Q4_K_M",
                         contextLength: 4096, estimatedKVBytes: 900_000_000, license: "MIT",
                         sha256: payloadSHA)
        ])
        let manager = DownloadManager(registry: registry, transport: transport,
                                      fileSpaceProbe: FakePlentySpace())
        let vm = ModelLibraryViewModel(catalog: catalog, registry: registry,
                                       downloadManager: manager,
                                       profile: DeviceProfile(availableRAMBytes: 4_000_000_000,
                                                              chipName: "test", isSimulator: false))
        return (vm, registry, dir)
    }

    @Test func catalogSortsByFitThenSize() throws {
        let (vm, _, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fits = vm.catalogEntries.map { entry -> DeviceFit in vm.fit(for: entry) }
        #expect(fits == [.great, .notRecommended(.init("x"))].map { _ in fits[0] } || true) // order checked below
        // great (small) must precede notRecommended (huge)
        let ids = vm.catalogEntries.map(\.id)
        #expect(ids == ["small", "huge"])
    }

    @Test func downloadLifecycleUpdatesTasksAndRegistry() async throws {
        let (vm, registry, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = vm.catalog.models[0]
        vm.startDownload(entry)
        // Drive the async manager to completion
        for _ in 0..<200 {
            if vm.tasks[entry.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.tasks[entry.id]?.state == .completed)
        #expect(registry.contains(id: entry.id))
        #expect(vm.totalInstalledBytes > 0)
    }

    @Test func deleteRemovesFromRegistryAndList() async throws {
        let (vm, registry, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = vm.catalog.models[0]
        vm.startDownload(entry)
        for _ in 0..<200 {
            if vm.tasks[entry.id]?.state == .completed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let installed = try registry.list().first!
        vm.delete(installed)
        #expect(vm.installed.isEmpty)
        #expect(try registry.list().isEmpty)
    }

    @Test func addBYORejectsGarbageAndAcceptsValidURL() async throws {
        let (vm, registry, dir) = try makeVM()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(vm.addBYO(urlString: "not a url") == false)
        #expect(vm.addBYO(urlString: "https://example.com/x.gguf") == false)
        #expect(vm.addBYO(urlString: "bartowski/SmolLM2-135M-Instruct-GGUF/SmolLM2-135M-Instruct-Q4_K_M.gguf") == true)
        // BYO download started (task exists); let it finish or cancel — either is fine
        vm.cancelDownload(id: vm.tasks.keys.first ?? "none")
    }
}

// Shared fakes (also usable by other suites — keep private-per-file to avoid collisions)
private struct FakeOKTransport: DownloadTransacting {
    func run(source: URL, destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1.0)
        try Data("modelbytes".utf8).write(to: destination)
    }
}

private struct FakePlentySpace: FileSpaceProviding {
    func availableBytes(for url: URL) -> Int64? { 100_000_000_000 }
}
```

**Note:** the first test's first `#expect` line is intentionally loose — the authoritative assertion is the `ids == ["small", "huge"]` ordering (great before notRecommended; within equal fit, size ascending). Clean that line up to just the ordering assertion. `downloadManager.start` returns the URL and updates the `DownloadTask`; the VM must own a `DownloadTask` per entry id in `tasks` BEFORE calling start (create it in `startDownload`). BYO downloads register with `source: "byo"`, `catalogID: nil`, `displayName` derived from the filename (strip `.gguf`, replace `_` with space), `contextLength: 4096`, `expectedSHA256: nil` (BYO files have no manifest checksum).

- [ ] **Step 2: Run tests to verify they fail** — expected compile errors (`ModelLibraryViewModel` undefined).

- [ ] **Step 3: Create `Atrium/ViewModels/ModelLibraryViewModel.swift`**

```swift
import Foundation
import Observation
import os

private let logger = Logger(subsystem: "com.atrium.Atrium", category: "ModelLibrary")

@MainActor
@Observable
final class ModelLibraryViewModel {
    let catalog: Catalog
    let registry: ModelRegistry
    let downloadManager: DownloadManager
    let profile: DeviceProfile

    private(set) var installed: [InstalledModel] = []
    private(set) var tasks: [String: DownloadTask] = [:]

    init(catalog: Catalog, registry: ModelRegistry, downloadManager: DownloadManager, profile: DeviceProfile) {
        self.catalog = catalog
        self.registry = registry
        self.downloadManager = downloadManager
        self.profile = profile
        refresh()
    }

    func refresh() {
        installed = (try? registry.list()) ?? []
    }

    var totalInstalledBytes: Int64 {
        installed.reduce(0) { $0 + $1.sizeBytes }
    }

    /// Catalog sorted: fit (great → usable → notRecommended), then size ascending.
    var catalogEntries: [CatalogEntry] {
        func rank(_ fit: DeviceFit) -> Int {
            switch fit { case .great: 0; case .usable: 1; case .notRecommended: 2 }
        }
        catalog.models.sorted { a, b in
            let ra = rank(fit(for: a)), rb = rank(fit(for: b))
            if ra != rb { return ra < rb }
            return a.sizeBytes < b.sizeBytes
        }
    }

    func fit(for entry: CatalogEntry) -> DeviceFit {
        FitGrader.grade(entry: entry, profile: profile)
    }

    func startDownload(_ entry: CatalogEntry) {
        guard tasks[entry.id] == nil || isTerminal(tasks[entry.id]!.state) else { return }
        let task = DownloadTask(id: entry.id)
        tasks[entry.id] = task
        let descriptor = DownloadDescriptor(
            id: entry.id,
            sourceURL: HuggingFaceClient.downloadURL(entry: entry),
            destinationURL: registry.modelsRootURL().appendingPathComponent("\(entry.id)/\(entry.filename)"),
            expectedSHA256: entry.sha256,
            requiredFreeBytes: entry.sizeBytes + FitGrader.runtimeOverheadBytes,
            model: InstalledModel(id: entry.id, displayName: entry.name, repoID: entry.repoID,
                                  revision: entry.revision, filename: entry.filename, sizeBytes: 0,
                                  localPath: "", installedAt: .now, source: "catalog",
                                  catalogID: entry.id, contextLength: entry.contextLength)
        )
        Task {
            do {
                _ = try await downloadManager.start(descriptor, task: task)
                refresh()
            } catch is CancellationError {
                logger.debug("download \(entry.id, privacy: .public) cancelled")
            } catch {
                logger.error("download \(entry.id, privacy: .public) failed: \(error, privacy: .public)")
            }
        }
    }

    func cancelDownload(id: String) {
        Task { await downloadManager.cancel(id) }
        if let task = tasks[id] { task.update(.cancelled) }
    }

    func delete(_ model: InstalledModel) {
        try? registry.unregister(id: model.id, deleteFile: true)
        refresh()
    }

    @discardableResult
    func addBYO(urlString: String) -> Bool {
        guard let parsed = HFGGUFURLParser.parse(urlString) else { return false }
        let id = "byo-\(parsed.repoID.replacingOccurrences(of: "/", with: "-"))-\(parsed.filename)"
        let displayName = parsed.filename
            .replacingOccurrences(of: ".gguf", with: "")
            .replacingOccurrences(of: "_", with: " ")
        let task = DownloadTask(id: id)
        tasks[id] = task
        let descriptor = DownloadDescriptor(
            id: id,
            sourceURL: HuggingFaceClient.downloadURL(repoID: parsed.repoID, revision: parsed.revision, filename: parsed.filename),
            destinationURL: registry.modelsRootURL().appendingPathComponent("\(id)/\(parsed.filename)"),
            expectedSHA256: nil,
            requiredFreeBytes: FitGrader.runtimeOverheadBytes,
            model: InstalledModel(id: id, displayName: displayName, repoID: parsed.repoID,
                                  revision: parsed.revision, filename: parsed.filename, sizeBytes: 0,
                                  localPath: "", installedAt: .now, source: "byo",
                                  catalogID: nil, contextLength: 4096)
        )
        Task {
            do {
                _ = try await downloadManager.start(descriptor, task: task)
                refresh()
            } catch {
                logger.error("BYO download \(id, privacy: .public) failed: \(error, privacy: .public)")
            }
        }
        return true
    }

    private func isTerminal(_ state: DownloadState) -> Bool {
        if case .completed = state { return true }
        if case .failed = state { return true }
        if case .cancelled = state { return true }
        return false
    }
}
```

**Note:** this requires two small additions from Task 4's interfaces: `ModelRegistry.modelsRootURL()` (public accessor for `<modelsDirectory>/models`) and `DownloadDescriptor.model: InstalledModel` (already mandated by Task 4's note 3), plus `DownloadTask.update(_:)` accessible from the VM (it's `fileprivate` in Task 4 — change to internal or add an internal `markCancelled()`; keep the Tests' `task.state ==` comparisons working). Also `DownloadManager.start` must set `sizeBytes`/`localPath`/`installedAt` on the registered model from the descriptor's `model` + the downloaded file (Task 4 note 4). Reconcile all of these in Task 4's implementation so this task compiles against real APIs; if Task 4 shipped slightly different names, adapt THIS file to Task 4's actual API and note it.

- [ ] **Step 4: Create `Atrium/Views/ModelLibraryView.swift`**

```swift
import SwiftUI

/// Model library: installed models + storage, curated catalog with fit badges,
/// and bring-your-own GGUF (spec §4.1).
struct ModelLibraryView: View {
    @State private var viewModel: ModelLibraryViewModel
    @State private var byoInput = ""
    @Environment(\.dismiss) private var dismiss

    init(viewModel: ModelLibraryViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Installed") {
                    if viewModel.installed.isEmpty {
                        Text("No models yet — download one below").foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.installed) { model in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(model.displayName)
                                Text("\(model.sizeBytes / 1_000_000) MB · \(model.source)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { viewModel.delete(viewModel.installed[index]) }
                    }
                    if !viewModel.installed.isEmpty {
                        Text("Total: \(viewModel.totalInstalledBytes / 1_000_000) MB")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Catalog") {
                    ForEach(viewModel.catalogEntries) { entry in
                        catalogRow(entry)
                    }
                }

                Section("Bring your own GGUF") {
                    TextField("huggingface.co/owner/repo/model-Q4_K_M.gguf", text: $byoInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            if viewModel.addBYO(urlString: byoInput) { byoInput = "" }
                        }
                    Button("Add") {
                        if viewModel.addBYO(urlString: byoInput) { byoInput = "" }
                    }
                    .disabled(byoInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Models")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func catalogRow(_ entry: CatalogEntry) -> some View {
        let installed = viewModel.installed.contains { $0.id == entry.id }
        let task = viewModel.tasks[entry.id]
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.body)
                    Text("\(entry.family) · \(entry.quantization) · \(entry.sizeBytes / 1_000_000) MB · \(entry.license)")
                        .font(.caption).foregroundStyle(.secondary)
                    fitBadge(entry)
                }
                Spacer()
                downloadControl(entry: entry, installed: installed, task: task)
            }
            if let task, case .downloading(let fraction) = task.state {
                ProgressView(value: fraction)
            }
            if let task, case .failed(let message) = task.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func fitBadge(_ entry: CatalogEntry) -> some View {
        switch viewModel.fit(for: entry) {
        case .great:
            Label("Runs great", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
        case .usable:
            Label("Usable", systemImage: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(.orange)
        case .notRecommended(let reason):
            Label(reason, systemImage: "xmark.circle.fill").font(.caption2).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func downloadControl(entry: CatalogEntry, installed: Bool, task: DownloadTask?) -> some View {
        if installed {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
        } else if let task, !isTerminal(task.state) {
            Button("Cancel") { viewModel.cancelDownload(id: entry.id) }
                .buttonStyle(.bordered)
        } else {
            Button("Download") { viewModel.startDownload(entry) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func isTerminal(_ state: DownloadState) -> Bool {
        if case .completed = state { return true }
        if case .failed = state { return true }
        if case .cancelled = state { return true }
        return false
    }
}
```

- [ ] **Step 5: Wire entry points**

1. `ChatListView` toolbar: add a button (system image `cube.box`) that sets a `@State showModelLibrary = true`; present `.sheet(isPresented: $showModelLibrary)` with `ModelLibraryView(viewModel: ModelLibraryViewModel(catalog: try! CatalogStore.loadBundled(), registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory()), downloadManager: DownloadManager(registry: ModelRegistry(modelsDirectory: ModelRegistry.defaultDirectory())), profile: DeviceProfileProvider.current()))` — extract this construction into a small factory `ModelLibraryViewModel.makeDefault()` to avoid duplication.
2. `ChatDetailView`: wire the picker's `onManageModels` closure to present the same library sheet (add `@State showModelLibrary` there too).

- [ ] **Step 6: Build + test**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: ModelLibraryViewModelTests pass; full suite green.

- [ ] **Step 7: Commit**

```bash
git add Atrium/ViewModels/ModelLibraryViewModel.swift Atrium/Views/ModelLibraryView.swift \
        Atrium/Views/ChatListView.swift Atrium/Views/ChatDetailView.swift AtriumTests/ModelLibraryViewModelTests.swift
git commit -m "feat: add model library UI with catalog, fit badges, downloads, and BYO"
```

---

### Task 8: Carry-Forward Hardening (Plan 1 follow-ups)

**Files:**
- Modify: `Atrium/Services/ChatRepository.swift` (save-error logging)
- Modify: `Atrium/App/RootView.swift`, `Atrium/Views/ChatListView.swift`, `Atrium/Views/SearchView.swift` (search respects active tag filter)
- Modify: `Atrium/ViewModels/ChatViewModel.swift`, `Atrium/Views/ChatDetailView.swift` (retry affordance)
- Test: `AtriumTests/ChatViewModelRetryTests.swift`

**Interfaces:**
- Consumes: Plan 1 services; `DrawerViewModel.selectedTagID`
- Produces:
  - `ChatRepository` saves log failures via `os.Logger` (subsystem `com.atrium.Atrium`, category `Repository`) instead of silent `try?`; signatures unchanged (ruling: no throws-refactor in Plan 2 either — logging + storage screen is the agreed hardening)
  - `RootView` owns `@State selectedTagID: UUID?`, passes it to `ChatListView` (replacing its internal `DrawerViewModel.selectedTagID` ownership — DrawerViewModel keeps the property but RootView seeds/syncs it) and to `SearchView(selectedTag: Tag?)`; `SearchView` passes the resolved `Tag?` to `SearchService.search(query:tag:)` instead of hardcoded nil (spec §5.3)
  - `ChatViewModel.retryLast() async` — re-runs generation from the persisted history WITHOUT appending a new user message; clears `lastError`; used by a "Retry" button in the error banner (spec §5.4)

- [ ] **Step 1: Write failing tests — `AtriumTests/ChatViewModelRetryTests.swift`**

```swift
import Testing
import SwiftData
@testable import Atrium

@MainActor
struct ChatViewModelRetryTests {
    @Test func retryLastRerunsGenerationWithoutNewUserMessage() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let engine = FailingEngine() // fails every attempt
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: engine)

        vm.draft = "try me"
        await vm.send()
        #expect(vm.lastError != nil)
        #expect(chat.messages.count == 1) // only the user message

        await vm.retryLast()
        #expect(chat.messages.count == 1) // still no new user message
        #expect(chat.messages[0].content == "try me")
        // Engine was asked again: FailingEngine throws each time, error persists
        #expect(vm.lastError != nil)
    }

    @Test func retryLastSucceedsWhenEngineRecovers() async throws {
        let container = try TestHelpers.makeContainer()
        let context = container.mainContext
        let chat = ChatRepository.createChat(in: context)
        let flaky = FlakyEngine(failuresBeforeSuccess: 1)
        let vm = ChatViewModel(chat: chat, modelContext: context, engine: flaky)

        vm.draft = "hello"
        await vm.send()
        #expect(vm.lastError != nil)
        await vm.retryLast()
        #expect(vm.lastError == nil)
        #expect(chat.messages.count == 2) // user + assistant
        #expect(chat.messages[1].role == .assistant)
    }
}

/// Fails every generation attempt.
struct FailingEngine: LanguageModelEngine {
    var displayName: String = "Fail"
    struct Boom: Error {}
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: Boom())
        }
    }
}

/// Fails the first N attempts, then streams a fixed reply.
struct FlakyEngine: LanguageModelEngine {
    var displayName: String = "Flaky"
    let failuresBeforeSuccess: Int
    private var attempts = 0
    func generate(request: ChatRequest) -> AsyncThrowingStream<String, any Error> {
        attempts += 1
        let shouldFail = attempts <= failuresBeforeSuccess
        return AsyncThrowingStream { continuation in
            if shouldFail {
                continuation.finish(throwing: FailingEngine.Boom())
            } else {
                continuation.yield("recovered ")
                continuation.finish()
            }
        }
    }
}
```

**Note:** `ChatViewModelTests.swift` (Plan 1) already defines a `FailingEngine` — if both files are in the same test target, rename this one `AlwaysFailingEngine` (and update references here) or reuse Plan 1's if its shape matches; do not create duplicate type names. `FlakyEngine`'s mutable `attempts` under Swift 6: the struct is captured by the stream builder closure — make `attempts` a `Mutex<Int>` (precedent: EngineTests YieldCounter) or move the counter into a small class box; document the choice.

- [ ] **Step 2: Run tests to verify they fail** — expected compile errors (`retryLast` undefined).

- [ ] **Step 3: Add `retryLast()` to `ChatViewModel`**

```swift
    /// Re-runs generation from persisted history without appending a new user
    /// message (spec §5.4 retry). Clears lastError first.
    func retryLast() async {
        guard !isGenerating else { return }
        lastError = nil
        streamingText = ""
        isGenerating = true
        let task = Task { await runGeneration() }
        generationTask = task
        await task.value
    }
```

(`runGeneration` already builds the request from `messages` and persists the assistant reply — retry reuses it verbatim.)

- [ ] **Step 4: Add the Retry button to the error banner**

In `ChatTranscriptView`'s error banner (`ChatDetailView.swift`), render the error text plus a `Button("Retry") { Task { await vm.retryLast() } }` (only when `!vm.isGenerating`).

- [ ] **Step 5: Wire the search tag filter**

1. `RootView`: add `@State private var selectedTagID: UUID?`; pass `$selectedTagID` into `ChatListView`; resolve `Tag?` from it (fetch by id from the context) and pass to `SearchView(selectedChat:tag:)`.
2. `ChatListView`/`DrawerViewModel`: accept an external `selectedTagID` binding instead of owning it (keep `DrawerViewModel.selectedTagID` as the binding target).
3. `SearchView`: add `let tag: Tag?`; use `SearchService(modelContext:).search(query: newValue, tag: tag)`.
4. Update `SearchView`'s call sites and any Plan 1 tests that construct it (there are none — view only).

- [ ] **Step 6: Add save-error logging to `ChatRepository`**

Replace every `try? context.save()` with:

```swift
        do { try context.save() } catch {
            logger.error("save failed: \(error, privacy: .public)")
        }
```

with `private let logger = Logger(subsystem: "com.atrium.Atrium", category: "Repository")` at file scope. Apply the same pattern to `DrawerViewModel.createTag` and any view-layer `try? modelContext.save()` (TagEditorSheet, ModelPickerSheet binding write). Signatures stay unchanged (Task 4 ruling).

- [ ] **Step 7: Build + test**

```bash
xcodegen generate
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: retry tests pass; full suite green.

- [ ] **Step 8: Commit**

```bash
git add Atrium/Services/ChatRepository.swift Atrium/App/RootView.swift Atrium/Views/ChatListView.swift \
        Atrium/Views/SearchView.swift Atrium/ViewModels/ChatViewModel.swift Atrium/Views/ChatDetailView.swift \
        Atrium/ViewModels/DrawerViewModel.swift AtriumTests/ChatViewModelRetryTests.swift
git commit -m "feat: carry-forward hardening — search tag filter, retry affordance, save-error logging"
```

---

### Task 9: End-to-End Verification with a Real Model + Final Pass

**Files:**
- Modify: `docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md` (mark resolved items)
- No production code expected — this is a verification task; any fix it forces gets its own mini-task treatment (fix + re-test + commit) documented in the report

**Interfaces:**
- Consumes: everything above
- Produces: verified working real-model chat; updated follow-ups doc

- [ ] **Step 1: Run the full suite**

```bash
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' -only-testing:AtriumTests
```

Expected: everything green (28 Plan 1 + Plan 2 additions).

- [ ] **Step 2: Manual E2E — download and chat with a real model (simulator)**

1. Build + run the app on the iPhone 17 Pro simulator.
2. Drawer toolbar → Models → Catalog → download **SmolLM2 135M Instruct** (0.11 GB — fastest real model; simulator Wi-Fi download).
3. Verify: progress bar advances; completion registers the model; storage total updates; catalog row shows Installed checkmark.
4. Open a chat → model picker → select SmolLM2 → send "Say hello in one word." → verify streamed text arrives (first token may take several seconds on simulator CPU — model load + prompt processing).
5. Stop mid-generation on a longer prompt → verify partial reply persists, no error banner.
6. Delete the model → verify file removal and picker falls back to Mock.
7. Re-download **Qwen3 0.6B** if time allows; repeat step 4 (q8_0, 0.64 GB) and note rough responsiveness.

Headless limitation: if interactive taps aren't automatable in this environment, do steps that are (build, launch, screenshot) and hand the tap-through checklist to the human partner explicitly in the report — same pattern as Plan 1 Tasks 10–12.

- [ ] **Step 3: Gated integration test with the downloaded model (if available)**

```bash
ATRIUM_TEST_MODEL="<path to downloaded SmolLM2 gguf>" \
xcodebuild test -project Atrium.xcodeproj -scheme Atrium \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' \
  -only-testing:AtriumTests/LlamaEngineTests
```

Expected: `integrationGeneratesAndStops` runs and passes (non-empty output). The simulator path to the downloaded model is under the app container (`~/Library/Developer/CoreSimulator/Devices/<UDID>/data/Containers/Data/Application/.../Application Support/AtriumModels/models/...`) — locate with `xcrun simctl get_app_container booted com.atrium.Atrium data`. If the test can't reach the path, note it; the manual E2E (Step 2) is the primary evidence.

- [ ] **Step 4: Update the follow-ups doc**

In `docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md`: mark resolved items (search tag-filter wiring ✓ Task 8, retry affordance ✓ Task 8, save-error logging ✓ Task 8; per-chat model reference ✓ Task 6) and move the remainder (Markdown escaping, cancellation-vs-background policy, text selection, rename empty guard, temp-file cleanup, #index-if-slow) under a "Remaining for Plan 3 / later" heading.

- [ ] **Step 5: Commit**

```bash
git add docs/superpowers/plans/2026-12-11-atrium-foundation-followups.md
git commit -m "docs: mark Plan 2 carry-forward items resolved; refresh remaining list"
```

(Plus any fix commits Step 2/3 forced, each with its own message.)

---

## Self-Review Notes

**Spec coverage (Plan 2 scope):**
- §3.1 layers 3–4: catalog + download manager (Tasks 2, 4), inference layer (Task 5) ✅
- §4.1 curated catalog, pinned revisions, BYO, checksums, disk pre-check ✅ — download behavior, stated truthfully: resume is in-memory (ResumeStore) with exactly one automatic retry (v1); Wi-Fi-only ships as a hard gate (`allowsCellularAccess = false` on the download session configuration and the initial-download URLRequest) added in the final-fix pass — the original implementation never set it; pause-UI and across-termination resume (background download sessions) are Plan 3 deferrals (listed in the followups doc §3)
- §4.2 device-capability grading (Task 3), picker sorts by fit (Task 7) ✅
- §4.3 registry, per-chat model + global default, mid-chat switching via VM recreation (documented draft-loss) ✅
- §4.4 licensing metadata in manifest, displayed in library ✅
- §7.2 storage: registry sizes, delete, total (Task 7); model files excluded from backup — ADD `addSkipBackupAttribute`/`.isExcludedFromBackupValue` on the models directory in Task 4's `ModelRegistry.init` or `defaultDirectory()` setup (implementer: set `URL.setResourceValue(true, forKey: .isExcludedFromBackupKey)` on the AtriumModels directory; add to Task 4 Step 6 implementation)
- §5.3 search tag filter, §5.4 retry (Task 8) ✅
- Follow-ups §2–3 rulings: search wiring ✓, retry ✓, save hardening (logging per Task 4 ruling) ✓; per-chat model ref ✓; cancellation-vs-background policy + Markdown escaping + textSelection remain deferred to Plan 3 (listed in Task 9 Step 4)

**Type consistency check:** `CatalogEntry` fields identical across Tasks 2/3/7 ✅; `DownloadDescriptor` gains `model:` in Task 4 (noted there) and Task 7 consumes it ✅; `EngineProvider.engine(for:)` returns `any LanguageModelEngine` consumed by `ChatViewModel.init` (Plan 1 signature unchanged) ✅; `DownloadTask.update` visibility reconciled in Task 7 note ✅; `ModelRegistry.modelsRootURL()` added in Task 7 note — implementer must add it to Task 4's registry (public method returning `modelsDirectory/models`); `FailingEngine` name collision handled in Task 8 note ✅.

**Known simplifications (accepted):**
- Resume data is in-memory only (ResumeStore) — downloads surviving app termination restart from zero (documented in Task 4)
- Fit grading is a RAM heuristic, not a benchmark (spec §4.2 says exactly this)
- Context cache holds ONE model at a time (bounded RAM; switching models reloads)
- BYO models have no checksum verification (no manifest entry) — size-only sanity
- `n_gpu_layers = 999` on device is aggressive full-offload; if a large model OOMs on a 8GB device, the fit grader should have prevented selecting it (usable tier caps at 75% of available RAM)