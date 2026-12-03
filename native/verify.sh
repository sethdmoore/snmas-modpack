#!/usr/bin/env bash
# Builds a copy of native/ at two different absolute paths and fails unless both DLLs have the same sha256.
# The copies live under ~/.cache/snmas-mods/repro-test/ and are replaced on every run.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BASE=$HOME/.cache/snmas-mods/repro-test
rm -rf "$BASE"
mkdir -p "$BASE/a/one" "$BASE/bb/two/deeper"
cp -a "$HERE" "$BASE/a/one/native"
cp -a "$HERE" "$BASE/bb/two/deeper/native"
for d in a/one bb/two/deeper; do
    "$BASE/$d/native/build.sh" > /dev/null
done
A=$(sha256sum < "$BASE/a/one/native/SNMAS_Native/dlls/main.dll" | cut -d' ' -f1)
B=$(sha256sum < "$BASE/bb/two/deeper/native/SNMAS_Native/dlls/main.dll" | cut -d' ' -f1)
echo "a/one:           $A"
echo "bb/two/deeper:   $B"
[ "$A" = "$B" ] || { echo "builds differ" >&2; exit 1; }
echo "reproducible"
