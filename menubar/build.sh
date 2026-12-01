#!/usr/bin/env bash
# Copyright 2026 Nicole Roy
# SPDX-License-Identifier: Apache-2.0
# Builds Satmux.app (menu bar toggle for the local satmux client).
#   ./build.sh            -> build/Satmux.app
#   ./build.sh install    -> also copies it to ~/Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN=.build/release/SatmuxBar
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
echo "built build/Satmux.app"

if [[ ${1:-} == install ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x SatmuxBar 2>/dev/null && sleep 1 || true
  rm -rf "$HOME/Applications/Satmux.app"
  ditto "$APP" "$HOME/Applications/Satmux.app"
  codesign --verify --strict "$HOME/Applications/Satmux.app"
  open "$HOME/Applications/Satmux.app"
  echo "installed ~/Applications/Satmux.app"
fi
