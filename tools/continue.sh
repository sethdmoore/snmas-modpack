#!/usr/bin/env bash
# From the title screen into the world with character slot SLOT (default 3), then waits for the player pawn.
# SNMAS_SkipStartup closes the news popup by itself. Then pressbtn finds no Continue button, the result line says so and the rest still runs.
# The Play handler takes the clicked button as its one parameter, so the call passes a resolved object.
set -euo pipefail
[ -f "$(dirname "$0")/local.env" ] && . "$(dirname "$0")/local.env"
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the game folder that holds SNM2020/, or put it in tools/local.env}
LOG=$GAME/SNM2020/Binaries/Win64/ue4ss/UE4SS.log
SLOT=${SLOT:-3}
here=$(dirname "$0")

DRIVE_TIMEOUT=60 "$here/drive.sh" "pressbtn Continue 1; wait 1500; call CSelect_CharacterSlot_C#$SLOT BndEvt__NavButton_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature; wait 2000; call PlayMenu_C BndEvt__BTN_SP_K2Node_ComponentBoundEvent_4_OnClicked__DelegateSignature @UI_Button_C~BTN_SP"

start=$(wc -c < "$LOG")
for _ in $(seq 60); do
    tail -c +"$start" "$LOG" | grep -a -q "pawn is now BP_PlayerCharacter_C" && { echo "in world"; exit 0; }
    sleep 2
done
echo "no player pawn after 120 s" >&2
"$here/game.sh" status >&2 || true
exit 1
