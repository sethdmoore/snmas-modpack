#!/usr/bin/env bash
# Fails when a tracked hand-written source file is over 600 lines. Files in size-allow.txt may stay over the limit
# up to their listed count, until they are split. Files whose first line says "Generated" are exempt.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
LIMIT=600
ALLOW="$REPO/tests/size-allow.txt"
cd "$REPO"

fail=0
while IFS= read -r f; do
    case $f in
        *.lua|*.c|*.h|*.sh|*.py|*.zig) ;;
        *) continue ;;
    esac
    [ -f "$f" ] || continue
    case $(head -n 1 "$f") in *Generated*) continue ;; esac
    n=$(wc -l < "$f")
    [ "$n" -le "$LIMIT" ] && continue
    max=$(awk -v p="$f" '$1 == p { print $2 }' "$ALLOW")
    if [ -z "$max" ]; then
        echo "FAIL  $f has $n lines, limit $LIMIT"; fail=1
    elif [ "$n" -gt "$max" ]; then
        echo "FAIL  $f has $n lines, allowed $max until split"; fail=1
    fi
done < <(git ls-files)

[ "$fail" -eq 0 ] && echo "ok    every hand-written source file is within its line limit"
exit $fail
