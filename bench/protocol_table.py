#!/usr/bin/env python3
"""Table of a bench/run_protocol.sh run: mean wall time (± standard deviation)
of jq, sjq (one thread), sjq -P and jeqy per workload, and jeqy's speed
relative to each.

Usage: bench/protocol_table.py RESULTS_DIR
"""
import json
import math
import os
import sys

TOOLS = [("jq", "jq"), ("sjq1", "sjq"), ("sjq", "sjq -P"), ("jeqy", "jeqy")]


def load(out, id_, key):
    path = os.path.join(out, f"{id_}-{key}.json")
    if not os.path.exists(path):
        return None
    r = json.load(open(path))["results"][0]
    if "summary" in r:  # hyperfine 2
        wall = r["summary"]["time_wall_clock"]
        return wall["mean"], wall["stddev"] or 0.0
    return r["mean"], r["stddev"] or 0.0


def main():
    out = sys.argv[1]
    rows = [line.rstrip("\n").split("\t") for line in open(os.path.join(out, "index.tsv"))]
    head = "| # | workload | input | " + " | ".join(name for _, name in TOOLS)
    head += " | jq / jeqy | sjq / jeqy | sjq -P / jeqy |"
    print(head)
    print("|" + "---|" * (3 + len(TOOLS) + 3))
    ratios = {"jq": [], "sjq1": [], "sjq": []}
    for id_, label, file in rows:
        t = {key: load(out, id_, key) for key, _ in TOOLS}
        cells = []
        for key, _ in TOOLS:
            cells.append("—" if t[key] is None else f"{t[key][0]:.3f} ± {t[key][1]:.3f}")
        speed = []
        for key in ("jq", "sjq1", "sjq"):
            if t[key] is None or t["jeqy"] is None:
                speed.append("—")
            else:
                r = t[key][0] / t["jeqy"][0]
                ratios[key].append(r)
                speed.append(f"{r:.2f}×")
        print(f"| {id_} | {label} | {file} | " + " | ".join(cells) + " | " + " | ".join(speed) + " |")
    geo = []
    for key in ("jq", "sjq1", "sjq"):
        rs = ratios[key]
        geo.append(f"{math.exp(sum(map(math.log, rs)) / len(rs)):.2f}×" if rs else "—")
    print("| | geometric mean | | " + " | ".join("" for _ in TOOLS) + " | " + " | ".join(geo) + " |")


if __name__ == "__main__":
    main()
