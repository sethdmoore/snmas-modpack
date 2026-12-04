#!/usr/bin/env bash
# Sends commands to the SNMAS_TestDriver mod, prints the results, then screenshots the game window.
# Usage: tools/drive.sh "console stat fps; wait 500; mousecenter"
# Commands: console, key, mouse, mousecenter, click, call, sig, get, set, findall, dump, cvar, prof, wait.
# Run "sig <Class#N> <Function>" before the first call of any game function. It lists the parameters without
# calling it. "get <Class#N> <Property>" reads a property. An out parameter needs {} in the call, a struct needs {X=1,Y=2,Z=3}. A wrong call can crash the game.
# "prof on|off|dump|status" switches Lua callback profiling in SNMAS_Native and ranks the callbacks by ms/s per mod, file and line.
# Env, or tools/local.env (gitignored): SNMAS_GAME_DIR, DRIVE_OUT (screenshot folder), DRIVE_TIMEOUT (seconds, default 30).
set -euo pipefail
[ -f "$(dirname "$0")/local.env" ] && . "$(dirname "$0")/local.env"
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the game folder that holds SNM2020/, or put it in tools/local.env}
DIR=$GAME/SNM2020/Binaries/Win64/ue4ss/Mods/SNMAS_TestDriver
OUT=${DRIVE_OUT:-${TMPDIR:-/tmp}/snmas-drive}
TIMEOUT=${DRIVE_TIMEOUT:-30}
[ $# -eq 1 ] || { echo "usage: $0 \"cmd; cmd; ...\"" >&2; exit 2; }
[ -d "$DIR" ] || { echo "no $DIR, copy mods/SNMAS_TestDriver into the game's Mods folder" >&2; exit 2; }
mkdir -p "$OUT"

ID=$(date +%s%N)
{ echo "id $ID"; tr ';' '\n' <<<"$1" | sed 's/^ *//; s/ *$//; /^$/d'; } > "$DIR/cmd.txt.tmp"
mv "$DIR/cmd.txt.tmp" "$DIR/cmd.txt"

status=0
for _ in $(seq $((TIMEOUT * 10))); do
    # Lua under Wine writes CRLF, so strip CR before matching.
    tr -d "\r" < "$DIR/result.txt" 2>/dev/null | grep -q "^done $ID\$" && break
    sleep 0.1
done
if tr -d "\r" < "$DIR/result.txt" 2>/dev/null | grep -q "^done $ID\$"; then
    tr -d "\r" < "$DIR/result.txt" | grep "^result $ID " | sed "s/^result $ID //"
else
    echo "timeout after ${TIMEOUT}s waiting for done $ID, game state:" >&2
    "$(dirname "$0")/game.sh" status >&2 || true
    status=1
fi

SID=$(hyprctl clients -j | python3 -I -c 'import json,sys
for c in json.load(sys.stdin):
    if c["class"] == "steam_app_810040": print(c["stableId"]); break')
if [ -n "$SID" ]; then
    FULL=$OUT/$ID.jpg
    SMALL=$OUT/$ID-small.jpg
    grim -T "$SID" -t jpeg "$FULL"
    magick "$FULL" -resize 1280x720 "$SMALL"
    echo "screenshot: $SMALL"
else
    echo "game window not found" >&2
fi
exit $status
