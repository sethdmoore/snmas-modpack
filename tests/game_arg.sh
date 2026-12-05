#!/usr/bin/env bash
# A wrong --game folder must stop the Linux scripts with nothing changed, and never fall back to the Steam search.
# Safety: every run gets a scratch HOME, an empty scratch --steam folder and a scratch --game folder.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
BASE=$HOME/.cache/snmas-mods
mkdir -p "$BASE"
TMP=$(mktemp -d "$BASE/game-arg.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
case "$TMP" in "$BASE"/game-arg.*) ;; *) echo "FAIL  scratch folder is outside $BASE"; exit 1 ;; esac

mkdir -p "$TMP/zip/linux" "$TMP/zip/snmas-mods/Win64" "$TMP/home" "$TMP/steam" "$TMP/badgame"
cp "$REPO/linux/install.sh" "$REPO/linux/uninstall.sh" "$TMP/zip/linux/"
cp "$REPO/linux/common.sh" "$TMP/zip/snmas-mods/"

fail=0
for script in install uninstall; do
    rc=0
    out=$(HOME="$TMP/home" bash "$TMP/zip/linux/$script.sh" --yes --no-running-check \
        --steam "$TMP/steam" --game "$TMP/badgame" </dev/null 2>&1) || rc=$?
    if [ "$rc" != 0 ] && grep -q 'The --game folder does not contain the game' <<<"$out" && ! grep -q 'Found the game' <<<"$out"; then
        echo "ok    $script.sh stops on a wrong --game"
    else
        echo "FAIL  $script.sh on a wrong --game (exit $rc)"; echo "$out" | tail -5; fail=1
    fi
done
exit $fail
