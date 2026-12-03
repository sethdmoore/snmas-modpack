#!/usr/bin/env bash
# Links the repo's mods and the built quest pak into the game at SNMAS_GAME_DIR, so edits hot reload in game.
# install never replaces a real folder or file, only links it made before. uninstall removes only links into
# this repo, and their mods.txt lines.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
MODE=${1:?usage: dev-install.sh install|uninstall}
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the game folder that holds SNM2020/}
MODS=$GAME/SNM2020/Binaries/Win64/ue4ss/Mods
PAKS=$GAME/SNM2020/Content/Paks/~mods
MODS_TXT=$MODS/mods.txt

[ -d "$MODS" ] || { echo "UE4SS is not installed: no $MODS" >&2; exit 1; }
# Wine shows the game under a Windows path, so match the Linux path of the exe in the process's memory maps.
EXE=$(realpath "$GAME")/SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe
for pid in $(pgrep -x SNMAS-Win64-Shi || true); do
    if grep -qF "$EXE" "/proc/$pid/maps" 2>/dev/null; then echo "the game is running from $GAME, quit it first" >&2; exit 1; fi
done

# mods.txt uses CRLF, and UE4SS's Keybinds entry has to stay last.
edit_mods_txt() {
    python3 -I - "$MODS_TXT" "$1" "$2" <<'PY'
import sys
path, action, name = sys.argv[1:4]
raw = open(path, newline="").read()
eol = "\r\n" if "\r\n" in raw else "\n"
lines = raw.split(eol)
present = [i for i, l in enumerate(lines) if l.split(" :")[0].strip() == name]
if action == "add" and not present:
    at = next((i for i, l in enumerate(lines) if l.startswith("; Built-in keybinds")), len(lines))
    lines.insert(at, f"{name} : 1")
elif action == "remove":
    lines = [l for i, l in enumerate(lines) if i not in present]
open(path, "w", newline="").write(eol.join(lines))
PY
}

link() {
    local src=$1 dst=$2
    if [ -L "$dst" ]; then
        rm "$dst"
    elif [ -e "$dst" ]; then
        echo "kept   $dst (a real folder or file, move it away to link the repo copy)"
        return 1
    fi
    mkdir -p "$(dirname "$dst")"
    ln -s "$src" "$dst"
    echo "linked $dst -> $src"
}

unlink_if_ours() {
    local dst=$1
    if [ -L "$dst" ] && [[ $(readlink "$dst") == "$REPO"/* ]]; then
        rm "$dst"
        echo "removed $dst"
        return 0
    fi
    return 1
}

PAK_NAME=SNMAS_QuestLimit_P.pak
case "$MODE" in
    install)
        link "$REPO/mods/shared/SNMASCommon" "$MODS/shared/SNMASCommon" || true
        for dir in "$REPO"/mods/SNMAS_*/; do
            name=$(basename "$dir")
            [ "$name" = SNMAS_TestDriver ] && continue
            if link "${dir%/}" "$MODS/$name"; then edit_mods_txt add "$name"; fi
        done
        if [ -f "$REPO/dist/pak/$PAK_NAME" ]; then
            link "$REPO/dist/pak/$PAK_NAME" "$PAKS/$PAK_NAME" || true
        else
            echo "no $PAK_NAME built yet, run make pak to include it"
        fi
        ;;
    uninstall)
        unlink_if_ours "$MODS/shared/SNMASCommon" || true
        for dir in "$REPO"/mods/SNMAS_*/; do
            name=$(basename "$dir")
            [ "$name" = SNMAS_TestDriver ] && continue
            if unlink_if_ours "$MODS/$name"; then edit_mods_txt remove "$name"; fi
        done
        unlink_if_ours "$PAKS/$PAK_NAME" || true
        ;;
    *) echo "usage: dev-install.sh install|uninstall" >&2; exit 2 ;;
esac
