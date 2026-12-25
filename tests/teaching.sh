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
python3 - "$DEX_CONFIG_DIR/lessons/$id" <<'PYTEST'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
timeline = json.loads((root / "evidence/timeline.json").read_text())
session = timeline["session"]
assert session["stopReason"] == "idleTimeout" and session["idleTimeoutMs"] == 10000
cue = timeline["speech"][0]
assert cue["source"] == "synthetic" and 0 <= cue["startMs"] < cue["endMs"]
assert session["durationMs"] - cue["endMs"] >= 10000
assert "【合成测试语音转写】" in (root / "evidence/speech.srt").read_text()
print("Verified timed speech and idle stop")
PYTEST
