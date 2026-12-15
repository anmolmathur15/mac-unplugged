#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/tool-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

configuration="${CONFIGURATION:-release}"
build_args=(--manifest-cache none --configuration "$configuration")
if [[ "${SWIFT_BUILD_DISABLE_SANDBOX:-0}" == 1 ]]; then
    build_args+=(--disable-sandbox)
fi
swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"
bundle="$PWD/dist/mac-unplugged.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp scripts/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
cp "$binary_dir/mac-unplugged" "$bundle/Contents/MacOS/mac-unplugged"
cp scripts/Info.plist "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify "$bundle"
printf '%s\n' "$bundle"
