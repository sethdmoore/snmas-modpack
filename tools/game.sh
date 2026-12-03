#!/usr/bin/env bash
# Starts, stops and checks the game for agents, and reports crashes.
# Usage: tools/game.sh status | launch | quit | watch
#   status  prints "running", "closed" or "crashed", and the crash summary when crashed
#   launch  archives and closes a leftover crash, starts the game, waits for the title map; exit 1 on crash or timeout
#   quit    sends "console quit" through the driver and waits for the process to exit
#   watch   blocks while the game runs, then prints the status and exits 1 on a crash or close.
#           Agents run it as a background command, so the harness wakes them the moment the game dies.
# Exit codes: 0 ok, 1 crashed or timed out, 2 usage.
# Env, or tools/local.env (gitignored): SNMAS_GAME_DIR, SNMAS_PREFIX (default: the Steam library's compatdata), LAUNCH_TIMEOUT (seconds, default 120).
set -euo pipefail
[ -f "$(dirname "$0")/local.env" ] && . "$(dirname "$0")/local.env"
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the game folder that holds SNM2020/, or put it in tools/local.env}
PREFIX=${SNMAS_PREFIX:-$GAME/../../compatdata/810040/pfx}
UE4SS=$GAME/SNM2020/Binaries/Win64/ue4ss
LOG=$UE4SS/UE4SS.log
CRASHES=$PREFIX/drive_c/users/steamuser/AppData/Local/SNM2020/Saved/Crashes
ARCHIVE=$HOME/.cache/snmas-mods/crashes
STATE=$HOME/.cache/snmas-mods/game-launched-at
HERE=$(cd "$(dirname "$0")" && pwd)
TIMEOUT=${LAUNCH_TIMEOUT:-120}

game_pid() { pgrep -f 'SNMAS-Win64-Shipping\.exe' | head -1 || true; }
reporter_pid() { pgrep -f 'CrashReportClient\.exe' | head -1 || true; }

# Crash folders newer than the last launch this script made (all of them if it never launched).
new_crashes() {
    [ -d "$CRASHES" ] || return 0
    if [ -f "$STATE" ]; then find "$CRASHES" -mindepth 1 -maxdepth 1 -type d -newer "$STATE"
    else find "$CRASHES" -mindepth 1 -maxdepth 1 -type d; fi
}

# Names game addresses with the functions UE4SS located at startup, so a stack shows "ProcessEvent+0x2e5".
summary() {
    local dir=$1 xml=$1/CrashContext.runtime-xml
    echo "crash: $(basename "$dir")"
    grep -a -o -E '<ErrorMessage>[^<]*' "$xml" | sed 's/<ErrorMessage>/  error: /'
    grep -a -o -E '<SecondsSinceStart>[^<]*' "$xml" | sed 's/<SecondsSinceStart>/  seconds after start: /'
    local stack
    stack=$(grep -a -o -E '<PCallStack>[^<]*' "$xml" | sed 's/<PCallStack>//')
    python3 -I - "$LOG" "$stack" <<'EOF'
import re, sys
log, stack = sys.argv[1], sys.argv[2]
known = {}
try:
    for line in open(log, encoding="utf-8", errors="replace"):
        m = re.search(r"(?:Found |\] )?([A-Za-z_:()]+?)(?: address)?:? (?:address: )?0x(14[0-9a-fA-F]{7})\b", line)
        if m: known[int(m.group(2), 16)] = m.group(1).rstrip(":")
except OSError:
    pass
starts = sorted(known)
frames = re.findall(r"(\S+) 0x([0-9a-fA-F]+) \+ ([0-9a-fA-F]+)", stack)
print("  stack (innermost first):")
for mod, base, off in frames[:12]:
    addr = int(base, 16) + int(off, 16)
    name = ""
    if mod.startswith("SNMAS-Win64-Shipping"):
        below = [s for s in starts if s <= addr and addr - s < 0x2000]
        if below: name = f"  {known[below[-1]]}+0x{addr - below[-1]:x}"
    print(f"    {mod} +{off}{name}")
EOF
    echo "  last mod lines before the crash:"
    grep -a '\[Lua\]' "$dir/UE4SS.log" 2>/dev/null | tail -8 | cut -c1-200 | sed 's/^/    /' || true
}

# Copies the crash and the UE4SS.log of that run, since the game overwrites the log on the next launch.
archive() {
    local dir=$1 out=$ARCHIVE/$(basename "$1")
    [ -d "$out" ] && return 0
    mkdir -p "$out"
    cp "$dir"/CrashContext.runtime-xml "$out"/ 2>/dev/null || true
    cp "$LOG" "$out/UE4SS.log" 2>/dev/null || true
}

status() {
    local c last=""
    for c in $(new_crashes); do archive "$c"; last=$c; done
    if [ -n "$(reporter_pid)" ] || { [ -n "$last" ] && [ -z "$(game_pid)" ]; }; then
        [ -z "$last" ] && last=$(ls -dt "$CRASHES"/*/ 2>/dev/null | head -1 | sed 's:/$::')
        echo crashed
        if [ -n "$last" ]; then archive "$last"; summary "$ARCHIVE/$(basename "$last")"; fi
        return 1
    fi
    if [ -n "$(game_pid)" ]; then echo running; else echo closed; fi
}

case ${1:-} in
status)
    status
    ;;
launch)
    if [ -n "$(game_pid)" ]; then echo "already running" >&2; exit 1; fi
    status >/dev/null || true
    if [ -n "$(reporter_pid)" ]; then
        kill "$(reporter_pid)" 2>/dev/null || true
        sleep 1
    fi
    touch "$STATE"
    steam steam://rungameid/810040 >/dev/null 2>&1 &
    for _ in $(seq $((TIMEOUT * 2))); do
        sleep 0.5
        if [ -n "$(reporter_pid)" ] || [ -n "$(new_crashes)" ]; then status; exit 1; fi
        # A fresh log with a LoadMap post line means the title map is up.
        if [ "$LOG" -nt "$STATE" ] && grep -a -q 'LoadMap post\|Starting Lua mod .SNMAS_TestDriver.' "$LOG" \
            && grep -a -q 'player pawn is now\|LOADTIMER LoadMap post' "$LOG"; then
            sleep 3
            if [ -n "$(reporter_pid)" ] || [ -n "$(new_crashes)" ]; then status; exit 1; fi
            echo "title map up"
            exit 0
        fi
    done
    echo "timeout after ${TIMEOUT}s: $(status || true)"
    exit 1
    ;;
quit)
    [ -n "$(reporter_pid)" ] && kill "$(reporter_pid)" 2>/dev/null
    [ -z "$(game_pid)" ] && { echo closed; exit 0; }
    DRIVE_TIMEOUT=5 "$HERE/drive.sh" "console quit" >/dev/null 2>&1 || true
    for _ in $(seq 60); do [ -z "$(game_pid)" ] && { echo closed; exit 0; }; sleep 0.5; done
    echo "still running after 30s" >&2
    exit 1
    ;;
watch)
    [ -z "$(game_pid)" ] && { status; exit 1; }
    while [ -n "$(game_pid)" ] && [ -z "$(reporter_pid)" ] && [ -z "$(new_crashes)" ]; do sleep 2; done
    sleep 2
    status || true
    exit 1
    ;;
*)
    sed -n 2,10p "$0" >&2
    exit 2
    ;;
esac
