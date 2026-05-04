#!/usr/bin/env bash
# install.sh — install SuperTouchBar.app to /Applications and configure macOS:
#   1. Copy the bundle to /Applications
#   2. Disable Mission Control's "auto-rearrange Spaces by recent use"
#      (defaults write com.apple.dock mru-spaces -bool false) so the
#      desktop strip stays in the order you arranged it
#   3. Register as a Login Item (hidden) so it auto-starts on login
#   4. Launch
#
# This script does NOT request sudo — `defaults write` and Login Item
# registration both target the current user. The osascript step in (3) will
# prompt for Automation permission on System Events the first time.
#
# Re-run safe: re-running replaces the installed bundle, leaves Login Item
# in place if already present, and re-applies the defaults write.

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="SuperTouchBar"
SOURCE_APP="dist/${APP_NAME}.app"
TARGET_APP="/Applications/${APP_NAME}.app"

if [[ ! -d "$SOURCE_APP" ]]; then
    echo "[install] $SOURCE_APP missing — run ./build-app.sh first." >&2
    exit 1
fi

echo "[install] stopping any running instance…"
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.3

echo "[install] copying $SOURCE_APP → $TARGET_APP"
rm -rf "$TARGET_APP"
cp -R "$SOURCE_APP" "$TARGET_APP"

echo "[install] disabling Mission Control auto-rearrange (mru-spaces=false)…"
defaults write com.apple.dock mru-spaces -bool false
killall Dock 2>/dev/null || true

echo "[install] registering Login Item (hidden, auto-starts on login)…"
osascript <<OSA
tell application "System Events"
    if not (exists login item "$APP_NAME") then
        make login item at end with properties {path:"$TARGET_APP", hidden:true}
    end if
end tell
OSA

echo "[install] launching…"
open "$TARGET_APP"

cat <<EOF

[install] done.

First-launch permission prompts you'll see:
  • Accessibility       — grants AX queries + cross-space window raises
  • Automation (System Events) — grants AppleScript-driven keystrokes
  • Screen Recording    — grants desktop snapshot capture for thumbnails

Each is granted in System Settings → Privacy & Security. After granting
permissions you may need to relaunch SuperTouchBar.

Uninstall: ./uninstall.sh

EOF
