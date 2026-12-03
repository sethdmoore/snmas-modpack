#!/usr/bin/env bash
# Fakes a co-op host on one machine: a second LOCAL player on the running game, with no second game or human.
# Usage: tools/coop.sh spawn | park [X Y Z] | remove | stats
#   spawn   turns off splitscreen, creates local player 2 (controller index 1) and waits for its pawn
#   park    teleports player 2's pawn to X Y Z (world units, 100 per metre). With no coordinates it prints both
#           positions and the distance, and leaves the pawn where the game spawned it
#   remove  removes player 2 and destroys its pawn
#   stats   the last SNMAS_Perf lines (frames per 10 s, object count, co-op state)
# Caveat: no replication or network cost, only the second simulated area. Needs the game in the world (tools/continue.sh).
# Env, or tools/local.env: SNMAS_GAME_DIR.
set -euo pipefail
[ -f "$(dirname "$0")/local.env" ] && . "$(dirname "$0")/local.env"
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR}
LOG=$GAME/SNM2020/Binaries/Win64/ue4ss/UE4SS.log
here=$(dirname "$0")
GS=/Script/Engine.Default__GameplayStatics
CTX=@BP_GameState_C#1
d() { DRIVE_TIMEOUT=${DRIVE_TIMEOUT:-20} "$here/drive.sh" "$1" | grep -v '^screenshot:'; }

# A removed player's controller lingers as a non-local controller, so find the local one after player 1.
pc2() {
    local n max
    max=$(d "findall BP_PlayerController_C" | grep -o '#[0-9]* ' | tail -1 | tr -d '# ')
    for n in $(seq "${max:-1}" -1 2); do
        case $(d "call BP_PlayerController_C#$n IsLocalController") in *"ok true"*) echo "BP_PlayerController_C#$n"; return;; esac
    done
}

case ${1:-} in
spawn)
    if [ -z "$(pc2)" ]; then
        d "call $GS SetForceDisableSplitscreen $CTX true; call $GS CreatePlayer $CTX 1 true" >/dev/null
    fi
    for _ in $(seq 30); do
        P2=$(pc2).Pawn
        out=$(d "call $P2 K2_GetActorLocation")
        case $out in *"-> ok"*) echo "player 2 pawn: $out"; exit 0;; esac
        sleep 1
    done
    echo "player 2 has no pawn after 30 s" >&2
    exit 1
    ;;
park)
    P2=$(pc2).Pawn
    if [ $# -eq 4 ]; then
        d "call $P2 K2_SetActorLocation {X=$2,Y=$3,Z=$4} false {} true" | cut -c1-90
    fi
    d "call BP_PlayerCharacter_C#1 K2_GetActorLocation; call $P2 K2_GetActorLocation"
    ;;
remove)
    d "call $GS RemovePlayer @$(pc2) true"
    ;;
stats)
    grep -a 'SNMAS_Perf' "$LOG" | grep -aE 'cost per frame|co-op:|mode is|throttle:' | tail -${2:-6} | cut -c1-230
    ;;
*)
    sed -n 2,10p "$0" >&2
    exit 2
    ;;
esac
