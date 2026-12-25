#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p output
export DEX_CONFIG_DIR="$(mktemp -d "$PWD/output/teach.XXXXXX")"
echo "$DEX_CONFIG_DIR"
say -v Tingting -o "$DEX_CONFIG_DIR/fixture.aiff" '申请十件超过库存，库存不足，还差两件。改成八件再检查，可以分配，剩余零件。'
xcrun swiftc -target "$(uname -m)-apple-macos15.0" native/[A-Z]*.swift tests/TeachingChecks.swift -o "$DEX_CONFIG_DIR/check"
id="$("$DEX_CONFIG_DIR/check")"
./dex learn "$id"
cat "$DEX_CONFIG_DIR/lessons/$id/transcript.json"
