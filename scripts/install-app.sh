#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Dictate.app"
TARGET_APP="/Applications/Dictate.app"
BUNDLE_ID="dev.rene.dictate"

"$ROOT_DIR/scripts/bundle-app.sh"

# Gracefully quit only the installed Dictate instance owned by the current user.
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
sleep 0.5
pkill -u "$(id -u)" -f "^/Applications/Dictate\.app/Contents/MacOS/Dictate$" >/dev/null 2>&1 || true

rm -rf "$TARGET_APP"
cp -R "$APP_BUNDLE" "$TARGET_APP"
echo "Installed: $TARGET_APP"
echo "Launch with: open /Applications/Dictate.app"
