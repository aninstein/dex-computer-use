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
xcrun swiftc -target "$(uname -m)-apple-macos15.0" native/[A-Z]*.swift tests/SettingsChecks.swift -o "$DEX_CONFIG_DIR/check"
"$DEX_CONFIG_DIR/check"
./dex config | python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["model"]=="gpt-realtime-2.1-mini" and not p["captions"]'
