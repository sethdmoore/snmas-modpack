#!/usr/bin/env bash
# Collects profile windows from the SNMAS_Native profiler and appends them to a results file.
# Usage: tools/prof-collect.sh <label> [settle seconds] [windows]
# Env: PROF_OUT, the results file (default ~/.cache/snmas-mods/results/prof-<start time>.log, kept per shell by PROF_OUT)
# Waits the settle time, then records the next N complete 10 s windows (default 3) with a "== label window i" line before each.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LABEL=${1:?usage: tools/prof-collect.sh <label> [settle] [windows]}
SETTLE=${2:-0}
WINDOWS=${3:-3}
OUT=${PROF_OUT:-$HOME/.cache/snmas-mods/results/prof-$(date +%Y%m%d-%H%M%S).log}
mkdir -p "$(dirname "$OUT")"
sleep "$SETTLE"
OFF=$("$HERE/prof-window.sh" mark)
for _ in $(seq $((WINDOWS * 14 + 20))); do
    n=$("$HERE/prof-window.sh" since "$OFF" | grep -c 'prof window' || true)
    [ "$n" -ge $((WINDOWS + 1)) ] && break
    sleep 1
done
# The first window after the mark is partial, so it is dropped.
"$HERE/prof-window.sh" since "$OFF" | awk -v label="$LABEL" '/prof window/ { w++ } w >= 2 { if (/prof window/) print "== " label " window " (w - 1); print }' | tee -a "$OUT" | grep -c 'prof window' | xargs echo "windows collected for $LABEL:"
echo "$OUT"
