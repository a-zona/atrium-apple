# Catalog Expansion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add 8 verified model entries to the bundled catalog (issue #39): four regular 4B–12B models and four abliterated/uncensored models from reputable providers.

**Architecture:** Pure data change to `Atrium/Resources/Catalog.json` (8 new `CatalogEntry` values, `version` 1→2, `updatedAt` bumped) plus integrity tests in the existing `AtriumTests/CatalogTests.swift`. No product code changes. All candidate data was verified against the HuggingFace API (metadata only); the verified entries live in the SDD workspace at `catalog-candidates.json` with full provenance in `catalog-candidates-report.md`.

**Tech Stack:** Swift 6.0 strict concurrency, Swift Testing, JSON (Codable via `CatalogStore`).

**Spec:** Requirements are GitHub issue #39 (phase-8 batch). This plan is its own argument.

## Global Constraints

- Swift 6.0 strict concurrency, iOS 26.0+. No new package dependencies. No new source files (extend `AtriumTests/CatalogTests.swift` — no xcodegen needed).
- Test command (exact): `xcodebuild test -project Atrium.xcodeproj -scheme Atrium -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0' SWIFT_COMPILATION_MODE=wholemodule` — NEVER use method-level `-only-testing` filters. Full suite only, must stay green. Baseline: 256 tests / 46 suites (247 passed + 9 env-gated skips).
- Every entry's `sha256` must be the 64-char lowercase-hex LFS oid from the verified candidate data — never invented, never truncated.
- `Catalog.json` must remain valid against the existing `CatalogEntry` Codable schema; no schema changes.
- Every commit message ends with: `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- Every file you touch ends with a trailing newline.

## Selection Record (controller rulings — the PR documents these)

Included (8), from `/…/catalog-candidates.json` (SDD workspace):
- Group A (regular 4B–12B): `qwen3-8b-q4` (Qwen official), `gemma-3-12b-qat` (lmstudio-community QAT re-host — the official google repo is gated; precedent: the existing `gemma-3-4b-qat` entry is the same org), `llama-3.1-8b-q4` (bartowski mirror — meta-llama repos are gated), `ministral-3-8b-q4` (Mistral official Ministral-3-8B-2512-GGUF, Apache-2.0, 96k downloads — supersedes the 2410 mirror).
- Group B (abliterated/uncensored): `qwen3-4b-abliterated-q4` + `qwen3-8b-abliterated-q4` (mlabonne weights via bartowski mirrors, 40k/68k downloads), `dolphin3-8b-q4` (dphn/cognitivecomputations official GGUF), `gemma-3-12b-abliterated-q4` (mlabonne official).

Excluded: `phi-4-mini-q4` (3.8B — below the requested 4B–12B band; the catalog already covers the small end).

Data conventions (verified by research, cross-check in review): `contextLength` 4096 (catalog cap); `revision` = default-branch commit sha (existing convention); `sha256` = HF tree `lfs.oid`; `estimatedKVBytes` = 2 × layers × kv_heads × head_dim × 4096 × 2 bytes (f16), rounded to nearest 50MB — validated against the existing `qwen3-4b-2507-q4` entry (603,979,776).

## Review Focus

The five failure modes most likely to bite, with the test that pins each:
1. **A truncated or invented sha256 would ship broken downloads** — pinned: new test asserts every entry's sha256 is exactly 64 lowercase-hex chars.
2. **An id collision would shadow an existing catalog entry** — pinned: new test asserts all ids unique, and asserts the 8 new ids are present.
3. **A stale version/updatedAt would confuse manifest-cache semantics** — pinned: new test asserts `version == 2`.
4. **A malformed entry would break `CatalogStore.loadBundled()` for everyone** — pinned: existing decode tests + new count assertions (17 models: 15 languageModel + 2 speechToText).
5. **Data drift between the candidate JSON and Catalog.json** (typo'd filename/repoID silently breaks downloads) — not unit-testable; the review cross-checks each entry field-by-field against `catalog-candidates.json` and the provenance report.

---

### Task 1: Add the 8 verified entries + integrity tests

**Files:**
- Modify: `Atrium/Resources/Catalog.json` (8 new entries; `version` → 2; `updatedAt` → current UTC ISO8601)
- Test: `AtriumTests/CatalogTests.swift` (extend)

**Interfaces:**
- Consumes: `CatalogEntry`/`Catalog` Codable schema (unchanged); `CatalogStore.loadBundled()`; the verified candidate data in the SDD workspace (`catalog-candidates.json`, `catalog-candidates-report.md`).
- Produces: nothing downstream — data only.

- [ ] **Step 1: Write the failing tests** — extend `CatalogTests`:
  - `catalogVersionIsBumped` — `loadBundled().version == 2`.
  - `catalogIdsAreUnique` — all `models` ids unique; the 8 new ids present (list them).
  - `allSha256AreFullLfsOids` — every entry's sha256 matches `^[0-9a-f]{64}$`.
  - `catalogCountsAfterExpansion` — 17 models total; 15 `languageModel`, 2 `speechToText`.
  (Existing `version >= 1` and decode tests must keep passing untouched.)

- [ ] **Step 2: Run tests to verify they fail** — full suite; expected: the new assertions fail against the 9-entry catalog (version 1, counts 9/7/2).

- [ ] **Step 3: Update `Catalog.json`** — append the 8 entries EXACTLY as they appear in the workspace's `catalog-candidates.json` (field-for-field; do not retype values), then set `version` to 2 and `updatedAt` to the current UTC timestamp in the same ISO8601 shape as today's value. Keep the file's existing formatting/key-order conventions.

- [ ] **Step 4: Run tests to verify they pass** — full suite green; record final counts vs the 256/46 baseline (expect +4 tests).

- [ ] **Step 5: Commit** — `feat: catalog expansion — Qwen3-8B, Gemma-3-12B QAT, Llama-3.1-8B, Ministral-3-8B + 4 abliterated models (#39)`

---