#!/usr/bin/env bash
set -euo pipefail
umask 077
set -C
export PATH=/usr/bin:/bin

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/quota-test.XXXXXXXX")"
export TMPDIR="$WORK_DIR/"

MODULE_CACHE="$WORK_DIR/module-cache"
mkdir -p "$MODULE_CACHE"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFT_MODULECACHE_PATH="$MODULE_CACHE"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"

echo "Typechecking all Swift sources..."
xcrun swiftc \
    -typecheck \
    -parse-as-library \
    -sdk "$SDK" \
    -target "$TARGET" \
    -module-cache-path "$MODULE_CACHE" \
    -framework SwiftUI \
    -framework AppKit \
    -framework QuartzCore \
    "$ROOT/Sources/Models.swift" \
    "$ROOT/Sources/App.swift"

echo "Running offline tests..."
cd "$WORK_DIR"
export HOME="$WORK_DIR/valid" CFFIXED_USER_HOME="$WORK_DIR/valid"
D=.config/gemini-quota-monitor
for name in valid old newer bad huge binary link pipe folder; do
    mkdir -p "$name/$D"
done
cat "$ROOT/examples/sample-usage.txt" > "valid/$D/latest.txt"
sed '1s/2000-01-01/1999-12-31/' "valid/$D/latest.txt" > "old/$D/latest.txt"
sed '1s/00:00:00/00:01:00/' "valid/$D/latest.txt" > "newer/$D/latest.txt"
printf 'synthetic-id%s%s /fixture/hidden\n' '@' 'invalid.test' > "bad/$D/latest.txt"
printf '\377' > "binary/$D/latest.txt"
printf '%65537s' x > "huge/$D/latest.txt"
ln -s "$HOME/$D/latest.txt" "link/$D/latest.txt"
mkfifo "pipe/$D/latest.txt"
mkdir "folder/$D/latest.txt"
# 舊版參數與旁檔只當測試輸入，指定不存在的程式。
export GEMINI_QUOTA_FILE="$WORK_DIR/bad/$D/latest.txt"
export GEMINI_QUOTA_CONFIG="$HOME/$D/config.json"
export GEMINI_QUOTA_QUERY_CMD="$WORK_DIR/nonexistent"
export GEMINI_QUOTA_ACCOUNT_LIST_CMD="$GEMINI_QUOTA_QUERY_CMD"
export GEMINI_QUOTA_ACCOUNT_SELECT_CMD="$GEMINI_QUOTA_QUERY_CMD"
printf '{"quotaFile":"%s","queryCommand":["%s"],"writeQueryResultToQuotaFile":true}\n' \
    "$GEMINI_QUOTA_FILE" "$GEMINI_QUOTA_QUERY_CMD" > "$GEMINI_QUOTA_CONFIG"
for file in account.txt error.log; do
    cat "$GEMINI_QUOTA_FILE" > "valid/$D/$file"
done
shasum -a 256 valid/"$D"/* bad/"$D"/latest.txt > before.sha256
cat "$ROOT/Sources/Models.swift" "$ROOT/Tests/LogicTests.swift" > Offline.swift
for zone in UTC America/New_York; do
    echo "TZ=$zone"
    TZ="$zone" xcrun swift-frontend -interpret Offline.swift -sdk "$SDK" -module-cache-path "$MODULE_CACHE"
done
shasum -a 256 -c before.sha256
echo "Read-only fixtures unchanged"
