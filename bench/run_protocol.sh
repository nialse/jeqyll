#!/bin/bash
# sjq's published benchmark protocol (sjq bench/run_bench.sh), with jeqy added.
# Usage: bench/run_protocol.sh DATA_DIR RESULTS_DIR JQ SJQ JEQY HYPERFINE
#
# DATA_DIR holds tweets.ndjson and timeline.json from sjq's bench/make_data.py.
# Like sjq's script: hyperfine with one warm-up run, then 3 runs of jq and 10
# of "sjq -P" and of "sjq" (one thread), output to /dev/null; jeqy gets 10
# runs as well. Before timing, each workload runs once per tool and the
# outputs must be identical. Summarise with bench/protocol_table.py.
#
# Environment:
#   PIN_DOCUMENT  a command prefix for the runs on one thread (jq, sjq without
#                 -P, and sjq -P on the single document), as in sjq's script.
#   ONLY          workload numbers to run, for example "07 08 09".
#   SKIP_JQ       1: do not time jq (its results from an earlier run stay).
set -e
DATA=$1; OUT=$2; JQ=$3; SJQ=$4; JEQY=$5; HF=$6
mkdir -p "$OUT"
n=0
probe() {
  local id=$1 file=$2; shift 2
  local sums="" tool
  for tool in "$JQ" "$SJQ" "$JEQY"; do
    sums="$sums $("$tool" "$@" "$DATA/$file" | sha256sum | cut -c1-16)"
  done
  set -- $sums
  if [ "$1" != "$2" ] || [ "$1" != "$3" ]; then
    echo "workload $id: outputs differ (jq sjq jeqy:$sums)" >&2
    exit 1
  fi
}
bench() {
  local label=$1 file=$2; shift 2
  n=$((n + 1))
  local id=$(printf %02d $n)
  printf '%s\t%s\t%s\n' "$id" "$label" "$file" >> "$OUT/index.tsv.new"
  if [ -n "${ONLY:-}" ] && ! echo " $ONLY " | grep -q " $id "; then return; fi
  probe "$id" "$file" "$@"
  local args=""
  for a in "$@"; do args="$args '$a'"; done
  local pin="${PIN_DOCUMENT:-}" pin_sjq=""
  if [ "$file" = timeline.json ]; then pin_sjq="$pin"; fi
  if [ "${SKIP_JQ:-}" != 1 ]; then
    "$HF" --shell=default --style basic --warmup 1 --runs 3 --export-json "$OUT/$id-jq.json" -n "jq" "$pin $JQ $args $DATA/$file > /dev/null"
  fi
  "$HF" --shell=default --style basic --warmup 1 --runs 10 --export-json "$OUT/$id-sjq.json" -n "sjq -P" "$pin_sjq $SJQ -P $args $DATA/$file > /dev/null"
  "$HF" --shell=default --style basic --warmup 1 --runs 10 --export-json "$OUT/$id-sjq1.json" -n "sjq" "$pin $SJQ $args $DATA/$file > /dev/null"
  "$HF" --shell=default --style basic --warmup 1 --runs 10 --export-json "$OUT/$id-jeqy.json" -n "jeqy" "$JEQY $args $DATA/$file > /dev/null"
}
rm -f "$OUT/index.tsv.new"
bench "minify (-c .)" tweets.ndjson -c .
bench "pretty-print (.)" tweets.ndjson .
bench "extract a field" tweets.ndjson -r .user.screen_name
bench "select and build objects" tweets.ndjson -c 'select(.retweet_count > 100) | {id, user: .user.screen_name}'
bench "string interpolation" tweets.ndjson -r '"\(.id)\t\(.user.screen_name)"'
bench "regular expression" tweets.ndjson -r '.text | ascii_downcase | select(test("rt"))'
bench "count elements" timeline.json '.statuses | length'
bench "minify (-c .)" timeline.json -c .
bench "group_by" timeline.json -c '.statuses | group_by(.user.lang) | map({lang: .[0].user.lang, n: length})'
mv "$OUT/index.tsv.new" "$OUT/index.tsv"
