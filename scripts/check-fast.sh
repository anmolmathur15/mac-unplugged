#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]] || { echo "Set DEVELOPER_DIR to full Xcode 16+." >&2; exit 2; }
export CLANG_MODULE_CACHE_PATH="$PWD/.build/tool-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/mac-unplugged-fast.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
export MAC_UNPLUGGED_DB="$scratch/temporary.sqlite" BATTERY_SESSION_DB="$scratch/legacy.sqlite"
# The app test target depends on the executable. SwiftPM builds both in one pass.
if (( $# > 1 )); then echo 'Usage: check-fast.sh [test-filter]' >&2; exit 2; fi
if (( $# )); then
    swift test --manifest-cache none --filter "$1"
else
    swift test --manifest-cache none
fi
