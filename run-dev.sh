#!/usr/bin/env bash
# run-dev.sh — build SuperTouchBar in debug mode and run it with live logs.
#
# Usage:
#   ./run-dev.sh                # build (if needed) + run, foreground, Ctrl+C to stop
#   ./run-dev.sh --rebuild      # force clean rebuild before run
#   ./run-dev.sh --build-only   # build but don't run
#
# Logs stream to stderr, line-buffered, with timestamps. Each Mission Control
# event prints a [Spaces] line summarizing the new state.
#
# Touch Bar simulator (no hardware): Xcode > Window > Touch Bar > Show Touch Bar.

set -euo pipefail

cd "$(dirname "$0")"

RUN=1
case "${1:-}" in
    --rebuild)
        echo "[run-dev] cleaning .build/"
        rm -rf .build
        ;;
    --build-only)
        RUN=0
        ;;
    "" )
        ;;
    -h|--help)
        sed -n '2,12p' "$0"
        exit 0
        ;;
    *)
        echo "[run-dev] unknown option: $1" >&2
        exit 2
        ;;
esac

if ! command -v swift >/dev/null 2>&1; then
    echo "[run-dev] swift not found. Install Xcode Command Line Tools: xcode-select --install" >&2
    exit 1
fi

echo "[run-dev] building (debug)…"
swift build -c debug

BIN=".build/debug/SuperTouchBar"
if [[ ! -x "$BIN" ]]; then
    echo "[run-dev] build artifact missing at $BIN" >&2
    exit 1
fi

# Ad-hoc sign the binary. macOS Sonoma+ silently drops some private API calls
# and synthetic CGEvent posts from unsigned binaries even when Accessibility
# is granted. Ad-hoc signing keeps the same identity (so Accessibility doesn't
# reset on every build) and unblocks event posting paths.
echo "[run-dev] ad-hoc signing $BIN"
codesign --force --sign - "$BIN" 2>&1 | sed 's/^/[run-dev] /'

if [[ "$RUN" -eq 0 ]]; then
    echo "[run-dev] build complete; --build-only requested, skipping run"
    exit 0
fi

echo "[run-dev] starting SuperTouchBar — Ctrl+C to stop"
echo "[run-dev] hardware Touch Bar: should appear automatically"
echo "[run-dev] no Touch Bar?  Open Xcode → Window → Touch Bar → Show Touch Bar"
echo

# stderr is unbuffered by default in our Swift code (FileHandle writes flush
# immediately), so plain exec is enough for live logs.
exec "$BIN"
