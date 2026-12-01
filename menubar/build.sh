#!/usr/bin/env bash
# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0
# Builds Satmux.app (menu bar toggle for the local satmux client).
#   ./build.sh            -> build/Satmux.app (universal: arm64 + x86_64)
#   ./build.sh install    -> also copies it to ~/Applications and launches it
#   ./build.sh release    -> also writes dist/Satmux-<version>.zip and its .sha256
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN=$(swift build -c release "${ARCHS[@]}" --show-bin-path)/SatmuxBar
# Stage outside the repo: ~/Documents is iCloud-synced, and its File Provider
# keeps adding Finder xattrs to bundles there, which makes codesign fail.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP=$STAGE/Satmux.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SatmuxBar"
cp Info.plist "$APP/Contents/Info.plist"

# App icon, drawn by the same code as the menu bar glyph.
ICONSET=$STAGE/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  "$BIN" --render-icon "$ICONSET/icon_${s}x${s}.png" "$s"
  "$BIN" --render-icon "$ICONSET/icon_${s}x${s}@2x.png" "$((s * 2))"
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Ad-hoc signature: enough to run locally and to register as a login item.
xattr -cr "$APP"
codesign --force --sign - --options runtime "$APP"
codesign --verify --strict "$APP"
rm -rf build/Satmux.app && mkdir -p build && ditto "$APP" build/Satmux.app
echo "built build/Satmux.app $VERSION ($(lipo -archs "$APP/Contents/MacOS/SatmuxBar"))"

if [[ ${1:-} == release ]]; then
  mkdir -p dist
  ZIP=dist/Satmux-$VERSION.zip
  rm -f "$ZIP" "$ZIP.sha256"
  # ditto keeps the bundle structure and signature intact (plain zip can break them).
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
  (cd dist && shasum -a 256 "Satmux-$VERSION.zip" > "Satmux-$VERSION.zip.sha256")
  echo "released $ZIP"
  cat "$ZIP.sha256"
fi

if [[ ${1:-} == install ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x SatmuxBar 2>/dev/null && sleep 1 || true
  rm -rf "$HOME/Applications/Satmux.app"
  ditto "$APP" "$HOME/Applications/Satmux.app"
  codesign --verify --strict "$HOME/Applications/Satmux.app"
  open "$HOME/Applications/Satmux.app"
  echo "installed ~/Applications/Satmux.app"
fi
