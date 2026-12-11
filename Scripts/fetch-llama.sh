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
