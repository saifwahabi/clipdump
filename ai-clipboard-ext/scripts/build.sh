#!/usr/bin/env sh
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SRC_DIR="$ROOT_DIR/src"
DIST_DIR="$ROOT_DIR/dist"

python3 "$ROOT_DIR/scripts/gen_icons.py"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/chromium" "$DIST_DIR/firefox"

# Chromium build (Helium, Chrome, Edge, Brave, Arc, Vivaldi)
cp -R "$SRC_DIR/core" "$DIST_DIR/chromium/core"
cp -R "$SRC_DIR/content" "$DIST_DIR/chromium/content"
cp -R "$SRC_DIR/background" "$DIST_DIR/chromium/background"
cp -R "$SRC_DIR/offscreen" "$DIST_DIR/chromium/offscreen"
cp -R "$SRC_DIR/popup" "$DIST_DIR/chromium/popup"
cp -R "$SRC_DIR/icons" "$DIST_DIR/chromium/icons"
cp "$SRC_DIR/manifest.chromium.json" "$DIST_DIR/chromium/manifest.json"

# Firefox build (+ Safari converter source)
cp -R "$SRC_DIR/core" "$DIST_DIR/firefox/core"
cp -R "$SRC_DIR/content" "$DIST_DIR/firefox/content"
cp -R "$SRC_DIR/background" "$DIST_DIR/firefox/background"
cp -R "$SRC_DIR/popup" "$DIST_DIR/firefox/popup"
cp -R "$SRC_DIR/icons" "$DIST_DIR/firefox/icons"
cp "$SRC_DIR/manifest.firefox.json" "$DIST_DIR/firefox/manifest.json"

echo "Built:"
echo "  Chromium -> $DIST_DIR/chromium"
echo "  Firefox  -> $DIST_DIR/firefox"
