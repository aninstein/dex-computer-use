#!/bin/bash
# Opt-in integration check. Captures the main screen and clicks our own fixture.
set -euo pipefail
cd "$(dirname "$0")/.."
./dex build
mkdir -p output
work=$(mktemp -d "$PWD/output/desktop.XXXXXX")
echo "$work"
app="$work/Fixture.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.dex.fixture</string>
<key>CFBundleExecutable</key><string>fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc tests/Fixture.swift -o "$app/MacOS/fixture"
"$app/MacOS/fixture" > "$work/events" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep 1
./dex explore "$work/before"
grep -q '"local.dex.fixture"' "$work/before/frame.json"
./dex draft "$work/draft.json" "$work/before"
cp -R "$work/Fixture.app" "$work/Summary.app"
sed -i '' 's/local.dex.fixture/local.dex.summary/' "$work/Summary.app/Contents/Info.plist"
"$work/Summary.app/Contents/MacOS/fixture" > "$work/summary-events" &
other=$!
trap 'kill "$pid" "$other" 2>/dev/null || true' EXIT
sleep 1
./dex explore "$work/summary"
grep -q '"local.dex.summary"' "$work/summary/frame.json"
cat > "$work/live.json" <<'JSON'
{"version":1,"title":"页面状态变化","pages":{"live":{"kind":"desktop"}},"steps":[
{"page":"live","app":"local.dex.fixture","point":[0.5,0.5],"click":"before","label":"展开","say":"点击蓝色按钮，观察状态变化。","seconds":2.2},
{"page":"live","point":[0.56,0.53],"marks":[{"kind":"ring","points":[[0.4,0.44],[0.6,0.56]]}],"say":"详情展开后，按钮变成绿色。","seconds":1.8},
{"page":"live","app":"local.dex.summary","point":[0.55,0.52],"label":"第二个应用","say":"切换到另一个应用，指针继续引导。","seconds":2.2}]}
JSON
./dex produce "$work/live.json" "$work/take" --desktop --control --switch
grep -q 'received' "$work/events"
./dex explore "$work/after"
grep -q '"local.dex.summary"' "$work/after/frame.json"
test ! -s "$work/summary-events"
if ./dex record "$work/live.json" "$work/stale" --desktop --control --switch > "$work/guard.log" 2>&1; then
  echo 'stale click accepted' >&2; exit 1
fi
grep '点击前校验失败' "$work/guard.log"
test "$(grep -c received "$work/events")" -eq 1
echo "Verified fixture receipt and rejected stale click"
