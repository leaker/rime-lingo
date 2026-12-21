#!/usr/bin/env bash
# Downloads the pinned llama.cpp release, verifies sha256 and assembles
# Packages/RimeLingoKit/Frameworks/llama.xcframework with the macOS arm64 slice only.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
LOCK="$VENDOR/llama.lock"
# shellcheck disable=SC1090
eval "$(grep -E '^LLAMA_BUILD=' "$LOCK")"

ARCHIVE="llama-${LLAMA_BUILD}-xcframework.zip"
URL="https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_BUILD}/$ARCHIVE"
CACHE="$VENDOR/.cache"
XCF="$ROOT/Packages/RimeLingoKit/Frameworks/llama.xcframework"

if [[ -f "$XCF/.stamp" && "$(cat "$XCF/.stamp")" == "$LLAMA_BUILD" ]]; then
  echo "==> llama.cpp $LLAMA_BUILD already assembled"
  exit 0
fi

mkdir -p "$CACHE" "$(dirname "$XCF")"
if [[ ! -f "$CACHE/$ARCHIVE" ]]; then
  echo "==> downloading $ARCHIVE"
  curl -fL --retry 3 -o "$CACHE/$ARCHIVE.part" "$URL"
  mv "$CACHE/$ARCHIVE.part" "$CACHE/$ARCHIVE"
fi

echo "==> verifying sha256"
if ! (cd "$CACHE" && grep -E '^[0-9a-f]{64}  ' "$LOCK" | shasum -a 256 -c -); then
  # Kept, it would fail every build after this one as well.
  rm -f "$CACHE/$ARCHIVE"
  exit 1
fi

STAGE="$VENDOR/.stage-llama"
rm -rf "$STAGE" "$XCF"
mkdir -p "$STAGE"
unzip -q "$CACHE/$ARCHIVE" 'build-apple/llama.xcframework/macos-arm64_x86_64/llama.framework/*' -d "$STAGE"
FRAMEWORK="$STAGE/build-apple/llama.xcframework/macos-arm64_x86_64/llama.framework"
BINARY="$FRAMEWORK/Versions/A/llama"
# RimeLingo runs on Apple silicon only; the Intel half would double the size.
lipo "$BINARY" -thin arm64 -output "$BINARY.arm64"
mv "$BINARY.arm64" "$BINARY"
codesign --force --sign - "$FRAMEWORK" 2>/dev/null

echo "==> building llama.xcframework"
xcodebuild -create-xcframework -framework "$FRAMEWORK" -output "$XCF" >/dev/null
rm -rf "$STAGE"
echo "$LLAMA_BUILD" > "$XCF/.stamp"
echo "==> done: $XCF"
