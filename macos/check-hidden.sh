#!/bin/bash
# Build the actual client and the separate fixture client. Never launch a GUI session here.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .tmp target/macos
work=$(mktemp -d "$PWD/.tmp/hidden.XXXXXXXX")
# Keep swift-driver scratch paths short even when the checkout has a long Unicode name.
export TMPDIR=".tmp/${work##*/}/"
trap 'case "$work" in "$PWD"/.tmp/hidden.*) rm -r -- "$work";; esac' EXIT
ulimit -c 0
stamp() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"; }
check() {
    local app=$1
    local exe="$app/Contents/MacOS/Myosotis-Preview"
    test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = io.github.nekoium.Myosotis.Synthetic
    codesign --verify --strict "$app"
    plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
    lipo -archs "$exe"
    stamp 'private pasteboard, hidden windows and isolated save'
    "$exe" --hidden-write "$work"
    stamp 'cold restart'
    "$exe" --hidden-restart "$work"
    stamp 'hidden checks passed'
}
if [[ $# == 0 ]]; then
    stamp 'building and launching production offscreen path'
    bash macos/build.sh --test
    stamp 'production bundle hidden AppKit startup'
    "$PWD/target/macos/Myosotis.app/Contents/MacOS/Myosotis" --hidden-window-test
    stamp 'building isolated preview'
    bash macos/build.sh --acceptance
    check "$PWD/target/macos/Myosotis-Preview.app"
elif [[ $# == 2 && $1 == --verify-installed ]]; then
    check "$2"
else
    echo 'usage: bash macos/check-hidden.sh [--verify-installed path/to/Myosotis-Preview.app]' >&2
    exit 2
fi
