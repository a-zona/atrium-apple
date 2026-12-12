#!/usr/bin/env python3
"""Regenerates Atrium/Resources/Catalog.json from the HuggingFace API.

Pins each model to its current commit SHA and records the LFS oid (SHA-256)
and exact file size. Run when curating catalog changes; commit the result.
Usage: python3 Scripts/refresh-catalog.py
"""
import json, sys, urllib.request
from pathlib import Path

API = "https://huggingface.co/api/models/{}?blobs=true"

# (id, name, family, repo, filename, quantization, context_length, est_kv_bytes, license, kind)
ENTRIES = [
    ("smollm2-135m-q4", "SmolLM2 135M Instruct", "SmolLM2",
     "bartowski/SmolLM2-135M-Instruct-GGUF", "SmolLM2-135M-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 50_000_000, "Apache-2.0", "languageModel"),
    ("qwen3-0.6b-q8", "Qwen3 0.6B", "Qwen3",
     "Qwen/Qwen3-0.6B-GGUF", "Qwen3-0.6B-Q8_0.gguf",
     "Q8_0", 4096, 150_000_000, "Apache-2.0", "languageModel"),
    ("llama-3.2-1b-q4", "Llama 3.2 1B Instruct", "Llama 3.2",
     "bartowski/Llama-3.2-1B-Instruct-GGUF", "Llama-3.2-1B-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 200_000_000, "Llama 3.2 Community License", "languageModel"),
    ("qwen3-1.7b-q8", "Qwen3 1.7B", "Qwen3",
     "Qwen/Qwen3-1.7B-GGUF", "Qwen3-1.7B-Q8_0.gguf",
     "Q8_0", 4096, 300_000_000, "Apache-2.0", "languageModel"),
    ("llama-3.2-3b-q4", "Llama 3.2 3B Instruct", "Llama 3.2",
     "unsloth/Llama-3.2-3B-Instruct-GGUF", "Llama-3.2-3B-Instruct-Q4_K_M.gguf",
     "Q4_K_M", 4096, 450_000_000, "Llama 3.2 Community License", "languageModel"),
    ("qwen3-4b-2507-q4", "Qwen3 4B Instruct 2507", "Qwen3",
     "lmstudio-community/Qwen3-4B-Instruct-2507-GGUF", "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
     "Q4_K_M", 4096, 600_000_000, "Apache-2.0", "languageModel"),
    # google/gemma-3-4b-it-qat-q4_0-gguf is gated ("manual"); the catalog
    # requires ungated repos, so use the ungated lmstudio-community QAT mirror.
    ("gemma-3-4b-qat", "Gemma 3 4B IT QAT", "Gemma 3",
     "lmstudio-community/gemma-3-4B-it-qat-GGUF", "gemma-3-4B-it-QAT-Q4_0.gguf",
     "Q4_0", 4096, 700_000_000, "Gemma", "languageModel"),
    ("whisper-base", "Whisper Base (multilingual)", "Whisper",
     "ggerganov/whisper.cpp", "ggml-base.bin",
     "fp16", 0, 0, "MIT", "speechToText"),
    ("whisper-small", "Whisper Small (multilingual)", "Whisper",
     "ggerganov/whisper.cpp", "ggml-small.bin",
     "fp16", 0, 0, "MIT", "speechToText"),
]

def fetch(repo: str) -> dict:
    req = urllib.request.Request(API.format(repo), headers={"User-Agent": "atrium-catalog-refresh"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)

def main() -> int:
    models = []
    for (mid, name, family, repo, filename, quant, ctx, kv, license_, kind) in ENTRIES:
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
        # API shapes vary: LFS files carry lfs.sha256; blobId is a git SHA-1,
        # which the 64-char check below deliberately rejects.
        oid = sib.get("oid") or (sib.get("lfs") or {}).get("sha256") or (sib.get("lfs") or {}).get("oid") or ""
        size = sib.get("size") or (sib.get("lfs") or {}).get("size") or 0
        if len(oid) != 64:
            print(f"ERROR {repo}: unexpected oid for {filename}: {oid!r}", file=sys.stderr)
            return 1
        models.append({
            "id": mid, "name": name, "family": family, "kind": kind,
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
