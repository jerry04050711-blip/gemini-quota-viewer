#!/usr/bin/env bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Gemini Quota Monitor.app"
DIST_DIR="$PWD/dist"
APP_DEST="$DIST_DIR/$APP_NAME"

# 只在全新目錄建置。即使既有目標是空目錄或懸空連結也不沿用。
if ! mkdir "$DIST_DIR" 2>/dev/null; then
    echo "無法新建 dist，請保留原件並改用新的工作目錄。" >&2
    exit 2
fi
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quota-build.XXXXXXXX")"
export TMPDIR="$WORK_DIR/"

MODULE_CACHE="$WORK_DIR/module-cache"
mkdir -p "$MODULE_CACHE"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

CONTENTS="$APP_DEST/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
mkdir -p "$MACOS" "$RESOURCES"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"

xcrun swiftc \
    -parse-as-library \
    -O \
    -sdk "$SDK" \
    -target "$TARGET" \
    -module-cache-path "$MODULE_CACHE" \
    -framework SwiftUI \
    -framework AppKit \
    -framework QuartzCore \
    "$ROOT/Sources/Models.swift" \
    "$ROOT/Sources/App.swift" \
    -Xlinker -no_adhoc_codesign \
    -o "$MACOS/GeminiQuotaMonitor"

cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/LICENSE" "$RESOURCES/LICENSE"
plutil -lint "$CONTENTS/Info.plist"
echo "Built unsigned app in dist"
