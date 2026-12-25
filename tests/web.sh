#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p output
work=$(mktemp -d "$PWD/output/web.XXXXXX")
./dex web examples/stock.case.json "$work/one"
./dex web "$work/one/case.json" "$work/two"
./dex check "$work/two/lesson.json"
python3 - "$work" <<'PY'
import json, sys
from pathlib import Path
work=Path(sys.argv[1])
for run in ("one", "two"):
    log=json.loads((work/run/"events.json").read_text())
    assert [e["receipt"] for e in log if "receipt" in e] == ["库存不足，还差 2 件","可以分配，剩余 0 件"]
    assert len(list((work/run).glob("web*.png"))) == 6
spec=json.loads((work/"one/case.json").read_text())
spec["steps"][-1]["text"]="可以分配"
(work/"one/fail.json").write_text(json.dumps(spec))
PY
if ./dex web "$work/one/fail.json" "$work/failed" 2>"$work/error.log"; then
  echo "partial match accepted" >&2; exit 1
fi
grep -q 'strictly equal' "$work/error.log"
test ! -f "$work/failed/lesson.json"
echo "Verified replay and rejected partial receipt"
