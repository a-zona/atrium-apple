# Consistent model naming — design (phase-11, #48)

## Intent

Model display names are inconsistent today: three install paths produce three
different formats, and they render side by side in the model list, picker,
status chip, chat, feedback pre-fill, and export. The user asked for one
canonical format everywhere, aligned with community/quantization conventions:

```
unsloth/Qwen3.5-9B-GGUF-Q3_K_M
```

i.e. `<repoID>-<quantization>`.

## Current state (verified in source)

Registration sites (all build an `InstalledModel` with a stored `displayName`):

| Path | Today's displayName | Example |
|------|--------------------|---------|
| Catalog (`startDownload`) | `entry.name` — human family name, no repo/quant | `SmolLM2 135M Instruct` |
| BYO (`addBYO`) | filename minus `.gguf`, `_`→space, no repo | `Qwen3-8B Q4_K_M` |
| HF search (`startSearchDownload`) | `"<quant> · <repoID>"` — reversed, different separator | `Q4_K_M · bartowski/...` |

Display surfaces all read `InstalledModel.displayName` (library "Installed"
rows, picker, chip, engine → chat header, feedback modelLine, export) or
`CatalogEntry.name` directly (catalog browse rows in `ModelLibraryView`).
`Chat` persists only `modelID` — no stale name snapshots in chat history.

**Audit finding (drove the design):** filename-parsed quantization does NOT
always equal the catalog's `quantization` field — 3 of 17 entries mismatch:
`gemma-3-12b-abliterated-q4` (filename carries lowercase `.q4_k_m`), and both
whisper entries (`ggml-*.bin` GGML files, field `fp16`, no quantization in the
name at all). Also, both whisper models share `repoID + quantization`
(`ggerganov/whisper.cpp` + `fp16`) — strict canonical naming would make them
**indistinguishable**.

## User rulings

- **Whisper/STT keeps friendly names** ("Whisper Base (multilingual)",
  "Whisper Small (multilingual)") — the quantization format identifies WHICH
  quant of a model; GGML `.bin` files have none, and the friendly name is
  strictly more informative (base vs small). Chosen over canonical-with-stem
  (`ggerganov/whisper.cpp-ggml-base`) and strict (`...-FP16` × 2 collision).
- Canonical `<repoID>-<quantization>` applies to **all language models** —
  list, picker, chip, chat, feedback, export — and to BYO/search installs.

## Approach

**Chosen: canonical names at registration + in-memory normalization of
legacy entries. No schema change.**

- New `ModelNaming` service (pure, unit-tested):
  - `canonical(repoID:quantization:)` → `"<repoID>-<quantization>"` verbatim
    (catalog fields are authoritative and conventionally uppercase).
  - `canonical(repoID:filename:)` → quantization via
    `QuantizationLabel.parse(fromFilename:)`; when the parse matched a real
    label (result ≠ file stem) it is uppercased (`q4_k_m` → `Q4_K_M`, so a
    search-installed gemma matches its catalog-displayed name); stem fallback
    keeps the stem verbatim (readable BYO names survive).
- `CatalogEntry.canonicalName` (computed) = `canonical(repoID:quantization:)`
  from the entry's authoritative fields.
- Registration sites set the final name:
  - catalog **language models** → `entry.canonicalName`
  - catalog **STT** → `entry.name` (unchanged — friendly names)
  - **BYO** and **HF search** → `ModelNaming.canonical(repoID:filename:)`
- `ModelRegistry.list()` (and `register()`, so re-registration self-heals the
  file) normalizes **legacy entries in memory**, no write-back on read:
  - `catalogID` resolves in the bundled catalog → LM: `canonicalName`;
    STT: `entry.name`.
  - else `source != "catalog"` (byo/search) → `canonical(repoID:filename:)`.
  - else (catalog entry no longer in the bundled catalog) → keep stored name.
- Catalog browse rows: LM rows' title becomes `entry.canonicalName`; subtitle
  keeps `family · size · license` and drops the now-redundant quantization
  token. **STT rows unchanged** (friendly names).

Why not the alternatives:
- *Computed `displayName` over stored fields* — can't produce friendly STT
  names (the name isn't derivable from repoID+filename), forcing a second
  stored field or kind inference. Stored-name + normalization keeps one field.
- *Rewrite-at-registration only* — already-installed models (the user's
  device) would keep old names; the complaint is precisely about what's shown
  now.

## Rules and rulings

- **Uppercasing**: catalog-field names verbatim (authoritative); filename-
  parsed labels uppercased only when a real quant label matched; stems verbatim.
- **Consistency pin** (`CatalogTests`): for every **languageModel** entry with
  a `.gguf` filename, `QuantizationLabel.parse(fromFilename:).uppercased() ==
  entry.quantization` — guarantees the catalog-browsed name equals the name a
  search/BYO-installed copy of the same file carries. (Excludes whisper: not
  `.gguf`, and STT names are exempt by ruling.)
- **`Mock Model` / `Apple Dictation` untouched** — dev placeholder and system
  engine.
- **RepoQuantizationsView row labels stay bare quant labels** — file browser
  inside one repo; the repo is the page context. The download it registers
  becomes canonical via the BYO/search rule above.
- **No view tests** (repo convention); naming and normalization are pure and
  unit-tested.

## Test plan

- `ModelNamingTests` (new): verbatim concat; label-uppercased (`q4_k_m` →
  `Q4_K_M`); stem fallback verbatim; mmproj stem; user's exact example shape
  (`unsloth/Qwen3.5-9B-GGUF-Q3_K_M`); UD-prefixed label.
- `ModelRegistryTests` (extend): legacy normalization — catalog LM entry →
  `canonicalName` via catalogID; catalog STT entry → `entry.name`; byo/search
  entry → `canonical(repoID:filename:)`; unknown catalogID → stored name kept;
  `register()` persists normalized name. Fixtures that flow through `list()`
  with non-canonical names get updated expectations (normalization is the
  point) — adjust fixtures to realistic values rather than weakening rules.
- `CatalogTests` (extend): the LM `.gguf` consistency pin above.
- Existing `InstalledModel(...)` constructor call sites are **unchanged**
  (stored field stays).

## Non-goals

- No `Catalog.json` data changes.
- No change to HF search *result* rows (external data, pre-install).
- No renaming of model `id`s or on-disk layout.
- No persisted migration/write-back — normalization is in-memory, deterministic.