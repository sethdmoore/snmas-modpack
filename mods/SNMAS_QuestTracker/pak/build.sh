#!/usr/bin/env bash
# Builds SNMAS_QuestLimit_P.pak, which raises the quest tracking limit from 3 to $LIMIT (default: no practical limit).
# The assets come from the player's own game pak at build time, so no game files are stored here.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LIMIT=${LIMIT:-100000}
: "${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the game folder that holds SNM2020/}"
REPAK=${REPAK:-repak}
GAME_PAK=$SNMAS_GAME_DIR/SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak
DIST=${DIST:-$HERE/dist}

STAGE=$HERE/build/SNMAS_QuestLimit_P
rm -rf "$STAGE" "$DIST/SNMAS_QuestLimit_P.pak"
mkdir -p "$DIST"
for asset in SNM2020/Content/Moz/Journal/QuestLog/QuestLogSlot SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent; do
    mkdir -p "$STAGE/$(dirname "$asset")"
    for ext in uasset uexp; do
        "$REPAK" get "$GAME_PAK" "$asset.$ext" > "$STAGE/$asset.$ext"
    done
done
python3 -I "$HERE/patch.py" "$STAGE" "$LIMIT"
"$REPAK" pack --quiet --version V11 --mount-point ../../../ "$STAGE" "$DIST/SNMAS_QuestLimit_P.pak"
"$REPAK" list "$DIST/SNMAS_QuestLimit_P.pak"
echo "built $DIST/SNMAS_QuestLimit_P.pak"
