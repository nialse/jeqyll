#!/bin/sh
# Differential test: compare ./jeqy with a baseline build over filters x inputs.
# Usage: bench/diff.sh BASELINE_JEQY INPUT_DIR
base=$1; dir=$2; cur=$(cd "$(dirname "$0")/.." && pwd)/jeqy
n=0; bad=0
while IFS= read -r filter; do
  [ -z "$filter" ] && continue
  for f in "$dir"/*.json; do
    for opt in -c -r ""; do
      a=$("$cur" $opt "$filter" "$f" 2>&1; echo "rc=$?")
      b=$("$base" $opt "$filter" "$f" 2>&1; echo "rc=$?")
      n=$((n+1))
      if [ "$a" != "$b" ]; then bad=$((bad+1)); echo "DIFF [$opt $filter] $f"; fi
    done
  done
done <<'FILTERS'
.
.user.screen_name
select(.retweet_count > 100) | {id, user: .user.screen_name}
"\(.id)\t\(.user.screen_name)"
.text | ascii_downcase | select(test("rt"))
.statuses | length
.statuses | group_by(.user.lang) | map({lang: .[0].user.lang, n: length})
.user
.entities.hashtags[]?.text
keys
.a.b
empty
input_line_number
.user | {name, id}
.retweeted_status.user.screen_name // "none"
[.id, .user.id] | add
if .truncated then .id else .user.lang end
try .user.screen_name catch "err"
.skip
.n
length
tojson | length
.user.screen_name as $n | {n: $n, i: .id}
(.user.followers_count, .user.friends_count) | . + 1
.statuses[0].id
.statuses | map(.id) | add
FILTERS
echo "$n runs, $bad differences"
