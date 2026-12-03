#!/usr/bin/env python3
"""Compare jeqy with sjq (one thread) on sjq's published benchmark workloads.

Usage: bench/sjq_bench.py DATA_DIR [--jeqy PATH] [--sjq PATH] [--runs N] [--only 1,3]
                          [--sjq-threads N]

--sjq-threads sets SJQ_THREADS for sjq (default 1; 0 takes every CPU).

DATA_DIR holds tweets.ndjson and timeline.json from sjq's bench/make_data.py.
Each workload runs with stdout to a file; outputs are compared byte for byte.
Runs of the two tools alternate, and reported times are the minimum wall
time over N runs of each.
"""
import argparse
import hashlib
import math
import os
import subprocess
import sys
import time

WORKLOADS = [
    ("minify ndjson", "tweets.ndjson", ["-c", "."]),
    ("pretty ndjson", "tweets.ndjson", ["."]),
    ("extract field", "tweets.ndjson", ["-r", ".user.screen_name"]),
    ("select+build", "tweets.ndjson", ["-c", "select(.retweet_count > 100) | {id, user: .user.screen_name}"]),
    ("interpolation", "tweets.ndjson", ["-r", '"\\(.id)\\t\\(.user.screen_name)"']),
    ("regex", "tweets.ndjson", ["-r", '.text | ascii_downcase | select(test("rt"))']),
    ("count elements", "timeline.json", [".statuses | length"]),
    ("minify doc", "timeline.json", ["-c", "."]),
    ("group_by", "timeline.json", ["-c", ".statuses | group_by(.user.lang) | map({lang: .[0].user.lang, n: length})"]),
]


def run(cmd, out_path):
    with open(out_path, "wb") as out:
        start = time.perf_counter()
        proc = subprocess.run(cmd, stdout=out, stderr=subprocess.PIPE)
        elapsed = time.perf_counter() - start
    if proc.returncode != 0:
        raise RuntimeError(f"{cmd[0]} exited {proc.returncode}: {proc.stderr[:400]!r}")
    return elapsed


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument("data")
    ap.add_argument("--jeqy", default=os.path.join(here, "..", "jeqy"))
    ap.add_argument("--sjq", default=os.path.expanduser("~/src/sjq/build/sjq"))
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--tmp", default=os.environ.get("TMPDIR", "/tmp"))
    ap.add_argument("--sjq-threads", default="1")
    args = ap.parse_args()
    only = {int(x) for x in args.only.split(",") if x}
    env_note = f"SJQ_THREADS={args.sjq_threads}"
    os.environ["SJQ_THREADS"] = args.sjq_threads
    ratios = []
    print(f"{'#':>2} {'workload':16} {'sjq s':>8} {'jeqy s':>8} {'jeqy/sjq':>9}  match   ({env_note})")
    for i, (label, file, filt) in enumerate(WORKLOADS, 1):
        if only and i not in only:
            continue
        path = os.path.join(args.data, file)
        outs = {}
        times = {"sjq": math.inf, "jeqy": math.inf}
        tools = (("sjq", args.sjq), ("jeqy", args.jeqy))
        # Alternate the tools so drifting machine state affects both alike.
        for _ in range(args.runs):
            for name, exe in tools:
                out_path = os.path.join(args.tmp, f"bench-{name}-{i}.out")
                times[name] = min(times[name], run([exe, *filt, path], out_path))
        for name, _ in tools:
            outs[name] = digest(os.path.join(args.tmp, f"bench-{name}-{i}.out"))
        match = "same" if outs["sjq"] == outs["jeqy"] else "DIFF"
        ratio = times["jeqy"] / times["sjq"]
        ratios.append(ratio)
        print(f"{i:>2} {label:16} {times['sjq']:8.3f} {times['jeqy']:8.3f} {ratio:9.3f}  {match}", flush=True)
    if ratios:
        geo = math.exp(sum(math.log(r) for r in ratios) / len(ratios))
        print(f"geomean jeqy/sjq {geo:.3f}  worst {max(ratios):.3f}")


if __name__ == "__main__":
    sys.exit(main())
