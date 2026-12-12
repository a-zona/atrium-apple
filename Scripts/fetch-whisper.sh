#!/usr/bin/env bash
# Fetches and builds the pinned whisper.cpp XCFramework (all Apple slices).
# The upstream script has no slice-selection flag — it builds every platform
# (ios-sim, ios-device, macos, visionos, visionos-sim, tvos-sim, tvos-device).
# One-time cost ~30-90 min; skipped when Vendors/.whisper-tag matches WHISPER_TAG.
# Ensure ~5 GB free disk before running.
set -euo pipefail

WHISPER_TAG="${WHISPER_TAG:-v1.9.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.build/whisper.cpp-src"
OUT="$ROOT/Vendors/whisper.xcframework"
STAMP="$ROOT/Vendors/.whisper-tag"

command -v cmake >/dev/null 2>&1 || { echo "error: cmake required (brew install cmake)" >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "error: xcodebuild required" >&2; exit 1; }

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WHISPER_TAG" ] && [ -d "$OUT" ]; then
  echo "whisper.xcframework for $WHISPER_TAG already present — nothing to do"
  exit 0
fi

rm -rf "$SRC"
git clone --depth 1 --branch "$WHISPER_TAG" https://github.com/ggml-org/whisper.cpp "$SRC"

cd "$SRC"
./build-xcframework.sh

BUILD_OUT="$SRC/build-apple/whisper.xcframework"
[ -d "$BUILD_OUT/ios-arm64" ] || { echo "error: missing ios-arm64 slice" >&2; exit 1; }
ls "$BUILD_OUT" | grep -q "simulator" || { echo "error: missing simulator slice" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$ROOT/Vendors"
cp -R "$BUILD_OUT" "$OUT"
# Stamp LAST (Plan 2 Task 1 lesson: a failed check must not leave a poisoned stamp)
echo "$WHISPER_TAG" > "$STAMP"
echo "OK: $OUT built for $WHISPER_TAG"