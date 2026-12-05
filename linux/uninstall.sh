#!/usr/bin/env bash
# uninstall.sh: undoes what install.sh did for the SNMAS mods.
#
# How to run: bash linux/uninstall.sh, from the folder you extracted the zip to.
#
# It reads the record install.sh left in the game folder and undoes each change in it: removes the files
# it added, puts back the files it replaced, and removes its lines from mods.txt. Then it deletes the
# backup folder. It never touches the game's own pak file or your saves, or Steam's files.
#
# The lines that start with "#@- " are the by-hand steps. "just install-txt" copies them into docs/INSTALL.txt.
#
# Options for testing: --game DIR, --steam DIR, --yes, --no-running-check, as in install.sh.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PAYLOAD=$(dirname "$HERE")/snmas-mods
GAME=""
STEAM_PATH=""
ASSUME_YES=0
SKIP_RUNNING_CHECK=0
while [ $# -gt 0 ]; do
    case "$1" in
        --game) GAME=${2:?--game needs a folder}; shift 2 ;;
        --steam) STEAM_PATH=${2:?--steam needs a folder}; shift 2 ;;
        --yes) ASSUME_YES=1; shift ;;
        --no-running-check) SKIP_RUNNING_CHECK=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done

[ -f "$PAYLOAD/common.sh" ] || { echo "The folder 'snmas-mods' is missing next to the 'linux' folder. Extract the whole zip, then run linux/uninstall.sh again." >&2; exit 1; }
# shellcheck source=common.sh
. "$PAYLOAD/common.sh"

say "Swords 'n Magic and Stuff mods uninstaller"
say "==========================================="
say
say "This removes the mods that install.sh added, and puts back every file it replaced."
if [ "$ASSUME_YES" != 1 ]; then
    say
    read -r -p "Press Enter to uninstall, or press Ctrl+C to cancel " _ || die "Cancelled."
fi

say
say "Step 1: checking that the game is closed."
check_game_closed
say "  The game is closed."

say
say "Step 2: finding the game."
locate_game
WIN64=$GAME/SNM2020/Binaries/Win64
BACKUP_ROOT=$WIN64/snmas-mods-backup

say
say "Step 3: reading the install record."
records=()
for record in "$BACKUP_ROOT"/*/install-record.txt; do
    if [ -f "$record" ]; then records+=("$record"); fi
done
if [ ${#records[@]} -eq 0 ]; then
    say "  No install record found. There is nothing to undo."
    exit 0
fi
[ -w "$WIN64" ] || die "You may not change files in:
  $WIN64
This script does not use root. Nothing was changed."

# Each install keeps its record in a dated folder. Undo the newest first.
for ((r = ${#records[@]} - 1; r >= 0; r--)); do
    record=${records[$r]}
    say "  Undoing the install from $(basename "$(dirname "$record")")."
    mapfile -t entries < "$record"

    # mods.txt: remove the lines the install added.
    mods_file=""
    names=()
    for entry in "${entries[@]}"; do
        IFS=$'\t' read -r kind a b _ <<< "$entry"
        if [ "$kind" = mods ]; then mods_file=$a; names+=("$b"); fi
    done
    if [ -n "$mods_file" ] && [ -f "$mods_file" ]; then
        eol=$'\n'
        grep -q $'\r' "$mods_file" && eol=$'\r\n'
        mapfile -t lines < <(tr -d '\r' < "$mods_file")
        for line in ${lines[@]+"${lines[@]}"}; do
            keep=1
            for n in "${names[@]}"; do
                if [ "$(trim "${line%%:*}")" = "$n" ]; then keep=0; fi
            done
            if [ "$keep" = 1 ]; then printf '%s%s' "$line" "$eol"; fi
        done > "$mods_file.snmas-new"
        cat "$mods_file.snmas-new" > "$mods_file"
        rm -f "$mods_file.snmas-new"
        say "  removed from mods.txt: ${names[*]}"
    fi

    # Files, newest change first.
    removed=0
    backups=()
    for ((i = ${#entries[@]} - 1; i >= 0; i--)); do
        IFS=$'\t' read -r kind action path backup <<< "${entries[$i]}"
        [ "$kind" = file ] || continue
        if [ "$action" = replaced ]; then
            cp -p "$backup" "$path"
            backups+=("$backup")
            say "  restored $path"
        else
            # The Mods page renames the quest limit pak between <name>.pak and <name>.pak.off, so both names go.
            base=${path%.off}
            for target in "$path" "$base" "$base.off"; do
                if [ "$target" != "$path" ] && [[ "$base" != *.pak ]]; then continue; fi
                if [ -e "$target" ]; then
                    rm -f "$target"
                    removed=$((removed + 1))
                fi
            done
        fi
    done
    say "  removed $removed files the install added"

    # Folders the install created, if they are empty now.
    for ((i = ${#entries[@]} - 1; i >= 0; i--)); do
        IFS=$'\t' read -r kind path _ <<< "${entries[$i]}"
        if [ "$kind" = dir ]; then rmdir "$path" 2>/dev/null || true; fi
    done

    # Everything from this install is back, so its backup folder is no longer needed.
    for f in ${backups[@]+"${backups[@]}"} "$record"; do
        rm -f "$f"
        d=$(dirname "$f")
        while [ "$d" != "$BACKUP_ROOT" ] && rmdir "$d" 2>/dev/null; do d=$(dirname "$d"); done
    done
done
rmdir "$BACKUP_ROOT" 2>/dev/null || true

say
say "Done. The mods are removed and every changed file is back the way it was."
say "Steam's launch option is yours to change. Remove WINEDLLOVERRIDES from the game's Launch Options if you no longer use UE4SS."
#@- Delete the SNMAS_* folders and shared/SNMASCommon from Win64/ue4ss/Mods, and their lines in mods.txt
#@- To remove UE4SS too, delete Win64/dwmapi.dll and Win64/ue4ss
