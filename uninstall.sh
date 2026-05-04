#!/usr/bin/env bash
# uninstall.sh — remove SuperTouchBar from the system.
#
# What this does:
#   1. Stop the running app
#   2. Remove its Login Item entry
#   3. Delete /Applications/SuperTouchBar.app
#
# What this does NOT do:
#   - Revert mru-spaces (Mission Control auto-rearrange) — you may want to
#     keep that off independently. Re-enable manually if desired:
#         defaults write com.apple.dock mru-spaces -bool true && killall Dock
#   - Revoke granted permissions (Accessibility / Automation / Screen Recording).
#     Toggle off in System Settings → Privacy & Security if you want to
#     fully clean up.

set -euo pipefail

APP_NAME="SuperTouchBar"
TARGET_APP="/Applications/${APP_NAME}.app"

echo "[uninstall] stopping running instance…"
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.3

echo "[uninstall] removing Login Item…"
osascript <<OSA 2>/dev/null || true
tell application "System Events"
    if exists login item "$APP_NAME" then
        delete login item "$APP_NAME"
    end if
end tell
OSA

if [[ -d "$TARGET_APP" ]]; then
    echo "[uninstall] removing $TARGET_APP…"
    rm -rf "$TARGET_APP"
fi

echo "[uninstall] done."
