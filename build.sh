#!/bin/bash
# Builds Fresco.app (MacBook) and Fresco Node.app (iMacs) into ./build.
# Needs only the Command Line Tools (xcode-select --install). Universal: Apple silicon and Intel.
#   ./build.sh          build both apps
#   ./build.sh test     also build and run the self-tests
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/Shared/Protocol.swift)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
OUT=build
OBJ="$OUT/obj"
SDK="$(xcrun --show-sdk-path)"
MIN=14.0
FLAGS=(-O -swift-version 5 -sdk "$SDK" -module-cache-path "$OBJ/cache")

rm -rf "$OUT"
mkdir -p "$OBJ"

# compile <exe> <output> <extra flags and sources...>: both architectures in parallel, then lipo.
compile() {
  local exe=$1 out=$2; shift 2
  swiftc "${FLAGS[@]}" -target arm64-apple-macos$MIN "$@" -o "$OBJ/$exe-arm64" &
  local a=$!
  swiftc "${FLAGS[@]}" -target x86_64-apple-macos$MIN "$@" -o "$OBJ/$exe-x86_64" &
  local b=$!
  wait $a
  wait $b
  lipo -create "$OBJ/$exe-arm64" "$OBJ/$exe-x86_64" -output "$out"
}

bundle() {
  local app="$OUT/$1.app" exe=$2 plist=$3; shift 3
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  echo "▸ $1"
  compile "$exe" "$app/Contents/MacOS/$exe" "$@"
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" "Resources/$plist" > "$app/Contents/Info.plist"
}

bundle "Fresco" Fresco Conductor-Info.plist -parse-as-library Sources/Shared/*.swift Sources/Conductor/*.swift
bundle "Fresco Node" FrescoNode Node-Info.plist Sources/Shared/*.swift Sources/Node/*.swift
cp Resources/Shaders.metal "$OUT/Fresco Node.app/Contents/Resources/"

codesign --force --deep --sign - "$OUT/Fresco.app"
codesign --force --deep --sign - "$OUT/Fresco Node.app"

if [ "${1:-}" = "test" ]; then
  echo "▸ Self-tests"
  swiftc "${FLAGS[@]}" -target "$(uname -m)-apple-macos$MIN" Sources/Shared/*.swift Tests/main.swift -o "$OBJ/FrescoTests"
  "$OBJ/FrescoTests"
fi

echo "✓ Fresco $VERSION ($BUILD) built in $(pwd)/$OUT"
