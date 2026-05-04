#!/usr/bin/env bash
# build-app.sh — produce a release .app bundle at dist/SuperTouchBar.app.
#
# Output: dist/SuperTouchBar.app, ready to be moved to /Applications (or
# installed via ./install.sh which also sets up post-install configuration).
#
# Code signing is ad-hoc by default — fine for personal use. Set the env var
# SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" to use a real
# identity (and then optionally `xcrun notarytool` to notarize).

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="SuperTouchBar"
APP_DIR="dist/${APP_NAME}.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"   # default to ad-hoc

if ! command -v swift >/dev/null 2>&1; then
    echo "[build-app] swift not found. Install Xcode Command Line Tools." >&2
    exit 1
fi

echo "[build-app] building release binary…"
swift build -c release

BIN=".build/release/${APP_NAME}"
if [[ ! -x "$BIN" ]]; then
    echo "[build-app] release binary missing at $BIN" >&2
    exit 1
fi

echo "[build-app] constructing .app bundle at ${APP_DIR}…"
rm -rf "$APP_DIR"
mkdir -p "${APP_DIR}/Contents/MacOS"
mkdir -p "${APP_DIR}/Contents/Resources"
cp "$BIN" "${APP_DIR}/Contents/MacOS/${APP_NAME}"
cp "dist/Info.plist" "${APP_DIR}/Contents/Info.plist"

echo "[build-app] signing (${SIGN_IDENTITY})…"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"

echo "[build-app] done."
echo "  bundle: $APP_DIR"
echo "  next:   ./install.sh   (copies to /Applications + post-install setup)"
