#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p output
export DEX_CONFIG_DIR="$(mktemp -d "$PWD/output/settings.XXXXXX")"
echo "$DEX_CONFIG_DIR"
unset DEX_OPENAI_API_KEY
if ./dex recognize examples/cache.json --online 2>"$DEX_CONFIG_DIR/disabled.log"; then exit 1; fi
grep -q '请先在设置中启用' "$DEX_CONFIG_DIR/disabled.log"
if ./dex recognize examples/cache.json 2>"$DEX_CONFIG_DIR/consent.log"; then exit 1; fi
grep -q -- '--online' "$DEX_CONFIG_DIR/consent.log"
app="$DEX_CONFIG_DIR/Test.app"
cp -R .build/Dex.app "$app"
plutil -replace CFBundleIdentifier -string "io.github.aninstein.dex-test.$(uuidgen)" "$app/Contents/Info.plist"
exe="$app/Contents/MacOS/dex-stage"
rm "$exe"
xcrun swiftc -target "$(uname -m)-apple-macos15.0" native/[A-Z]*.swift tests/SettingsChecks.swift -o "$exe"
codesign --force -s - "$app"
"$exe"
id="$(./dex inbox | python3 -c 'import json,sys; q=json.load(sys.stdin); assert len(q)==1 and q[0]["text"]=="测试讲解"; print(q[0]["id"])')"
./dex complete "$id" "测试结果"
test "$(./dex inbox)" = "[]"
./dex config | python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["model"]=="gpt-realtime-2.1-mini" and not p["captions"]'
