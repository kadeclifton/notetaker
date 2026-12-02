#!/usr/bin/env bash
# Refreshes the screenshots in docs/images from the app's own screenshot tests: Murmur --snapshots
# opens every window and state with made-up data, the same run CI does on every change, and this
# copies the ones the docs show. They use your Mac's current appearance (Light or Dark).
#
#   scripts/update-screenshots.sh           # uses build/Murmur.app, building it first if missing
#   scripts/update-screenshots.sh --build   # rebuilds the app first
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Murmur.app"
OUT="$ROOT/docs/images"
# The names Sources/Murmur/Snapshots.swift gives them.
SHOTS=(
    menu-ready
    pill-hands-free-words
    compose
    live-transcript
    library-meetings
    settings-general
    widget-medium
    call-offer
)

if [[ "$(uname)" != "Darwin" ]]; then
    echo "The screenshots are of the app's own windows, so this runs on macOS." >&2
    exit 1
fi
if [[ "${1:-}" == "--build" || ! -x "$APP/Contents/MacOS/Murmur" ]]; then
    scripts/build-app.sh
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
if ! "$APP/Contents/MacOS/Murmur" --snapshots "$WORK"; then
    mkdir -p "$ROOT/build"
    cp "$WORK/report.md" "$ROOT/build/screenshot-report.md" 2>/dev/null || true
    echo "Some windows drew nothing; see build/screenshot-report.md. docs/images is unchanged." >&2
    exit 1
fi

missing=()
for name in "${SHOTS[@]}"; do
    [[ -s "$WORK/$name.png" ]] || missing+=("$name")
done
if [[ ${#missing[@]} -gt 0 ]]; then
    echo "No screenshot named: ${missing[*]}. Update SHOTS to match Snapshots.swift." >&2
    exit 1
fi

mkdir -p "$OUT"
for name in "${SHOTS[@]}"; do
    cp "$WORK/$name.png" "$OUT/$name.png"
done
APPEARANCE="$(defaults read -g AppleInterfaceStyle 2>/dev/null || echo Light)"
echo "Updated ${#SHOTS[@]} images in docs/images ($APPEARANCE appearance)."
