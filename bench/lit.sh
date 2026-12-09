#!/bin/sh
# Run the pinned jq compatibility suite (from ~/jeqy) against ./jeqy and summarise.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$HOME/bench-out/lit.json}
cd "$HOME/jeqy"
UV_CACHE_DIR=/tmp/jeqy-uv-cache uv run --script tools/run_lit.py -j 8 -q -Djeqy="$here/jeqy" -o "$out" tests >/dev/null 2>&1 || true
python3 - "$out" <<'PY'
import json, sys, collections
d = json.load(open(sys.argv[1]))
c = collections.Counter(t["code"] for t in d["tests"])
print(dict(c))
for t in d["tests"]:
    if t["code"] != "PASS":
        print("  ", t["code"], t["name"])
PY
