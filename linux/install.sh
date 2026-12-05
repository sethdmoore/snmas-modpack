#!/usr/bin/env bash
# install.sh: installs the SNMAS mods for Swords 'n Magic and Stuff on Linux (Steam with Proton).
#
# How to run: bash linux/install.sh, from the folder you extracted the zip to. How to undo: bash linux/uninstall.sh.
#
# The lines that start with "#@" are the manual steps. "just install-txt" copies them into docs/INSTALL.txt.
# "#@ " starts a numbered step and "#@+ " continues it. Edit a step here and its code together.
#
# It downloads nothing, never asks for root, and changes nothing outside the game folder.
# It never edits Steam's own files. It prints the launch option for you to set.
#
# Options for testing. Players do not need any of them.
#   --game DIR     the game folder, to skip the search through Steam
#   --steam DIR    Steam's folder, instead of the usual places
#   --yes          skip the "press Enter" question
#   --no-running-check   skip the check that the game is closed
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PAYLOAD=$(dirname "$HERE")/snmas-mods
GAME=""
STEAM_PATH=""
ASSUME_YES=0
SKIP_RUNNING_CHECK=0

# sha256 of the UE4SS_v4.0.0.zip that ships in the payload, from the official GitHub release.
UE4SS_SHA256=251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45

while [ $# -gt 0 ]; do
    case "$1" in
        --game) GAME=${2:?--game needs a folder}; shift 2 ;;
        --steam) STEAM_PATH=${2:?--steam needs a folder}; shift 2 ;;
        --yes) ASSUME_YES=1; shift ;;
        --no-running-check) SKIP_RUNNING_CHECK=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done

[ -f "$PAYLOAD/common.sh" ] || { echo "The folder 'snmas-mods' is missing next to the 'linux' folder. Extract the whole zip, then run linux/install.sh again." >&2; exit 1; }
# shellcheck source=common.sh
. "$PAYLOAD/common.sh"
[ -d "$PAYLOAD/Win64" ] || die "The folder 'snmas-mods/Win64' is missing. Extract the whole zip, then run linux/install.sh again."

say "Swords 'n Magic and Stuff mods installer"
say "========================================="
say
say "This adds the SNMAS mods to Swords 'n Magic and Stuff, with UE4SS, the mod loader they need."
say "It changes nothing outside the game folder and it never edits Steam's files."
say "It backs up every file it replaces. uninstall.sh undoes it."
if [ "$ASSUME_YES" != 1 ]; then
    say
    read -r -p "Press Enter to install, or press Ctrl+C to cancel " _ || die "Cancelled."
fi

QUEST=$PAYLOAD/QuestPak

say
say "Step 1: checking that the game is closed."
check_game_closed
say "  The game is closed."

say
say "Step 2: finding the game."
locate_game

WIN64=$GAME/SNM2020/Binaries/Win64
MODS_LIST=$WIN64/ue4ss/Mods/mods.txt
PAK_FOLDER=$GAME/SNM2020/Content/Paks
BACKUP_ROOT=$WIN64/snmas-mods-backup

say
say "Step 3: checking for an earlier install."
# Installing twice would mix two records, so the first install has to be undone first.
for record in "$BACKUP_ROOT"/*/install-record.txt; do
    if [ -f "$record" ]; then die "The mods are already installed. Run linux/uninstall.sh first, then run linux/install.sh again. Nothing was changed."; fi
done
say "  No earlier install."

say
say "Step 4: deciding what to install."
UE4SS_ZIP=$PAYLOAD/UE4SS_v4.0.0.zip
ue4ss_installed=0
[ -f "$WIN64/dwmapi.dll" ] && [ -f "$WIN64/ue4ss/UE4SS.dll" ] && ue4ss_installed=1
# UE4SS 3.x kept UE4SS.dll directly in Win64. Two copies of UE4SS would both load and conflict.
[ ! -f "$WIN64/UE4SS.dll" ] || die "An older UE4SS (version 3) is installed in $WIN64. Remove it first, then run linux/install.sh again. Nothing was changed."
if [ "$ue4ss_installed" = 1 ]; then
    say "  UE4SS is already installed. Keeping your copy and its settings."
elif [ -f "$UE4SS_ZIP" ]; then
    actual=$(sha256sum "$UE4SS_ZIP" | cut -d' ' -f1)
    [ "$actual" = "$UE4SS_SHA256" ] || die "UE4SS_v4.0.0.zip does not match the official release (sha256 $actual, expected $UE4SS_SHA256). The download may be damaged or changed. Nothing was changed."
    command -v unzip >/dev/null || die "unzip is not installed, and it unpacks UE4SS. Install it with your package manager, then run linux/install.sh again. Nothing was changed."
    say "  UE4SS is not installed yet. Installing the official UE4SS v4.0.0 that came in this zip (sha256 checked)."
else
    die "UE4SS is not installed, and this zip does not include it. Get UE4SS v4.0.0 from https://github.com/UE4SS-RE/RE-UE4SS/releases first. Nothing was changed."
fi

say
say "Step 5: checking that the game folders can be written."
for folder in "$WIN64" "$PAK_FOLDER"; do
    [ -w "$folder" ] || die "You may not change files in:
  $folder
This script does not use root. Check the folder's owner, then run linux/install.sh again. Nothing was changed."
done
say "  Allowed."

say
say "Step 6: backing up and copying files."
STAMP=$(date +%Y-%m-%d_%H-%M-%S)
BACKUP=$BACKUP_ROOT/$STAMP
RECORD=$BACKUP/install-record.txt
mkdir -p "$BACKUP"
: > "$RECORD"
say "  Backups go to $BACKUP"

# The record lists every change for uninstall.sh. Tab separated:
#   dir<TAB>path   file<TAB>created|replaced<TAB>path<TAB>backup   mods<TAB>path<TAB>name
finished=0
trap '[ "$finished" = 1 ] || echo "The install stopped. Run linux/uninstall.sh to undo the changes made so far." >&2' EXIT

make_dir() {
    if [ -d "$1" ]; then return 0; fi
    make_dir "$(dirname "$1")"
    printf 'dir\t%s\n' "$1" >> "$RECORD"
    mkdir "$1"
}

# Copies one file into the game. An existing file is backed up first.
install_file() {
    local src=$1 target=$2 backup rel
    if [ -e "$target" ]; then
        rel=${target#"$GAME"/}
        backup=$BACKUP/files/$rel
        mkdir -p "$(dirname "$backup")"
        cp -p "$target" "$backup"
        printf 'file\treplaced\t%s\t%s\n' "$target" "$backup" >> "$RECORD"
    else
        make_dir "$(dirname "$target")"
        printf 'file\tcreated\t%s\t\n' "$target" >> "$RECORD"
    fi
    cp "$src" "$target"
}

# Deletes a scratch folder file by file.
drop_tree() {
    local f
    while IFS= read -r f; do rm -f "$f"; done < <(find "$1" -type f)
    while IFS= read -r f; do rmdir "$f"; done < <(find "$1" -depth -type d)
}

#@ A zip named "with-ue4ss" holds UE4SS_v4.0.0.zip, the official release unmodified (sha256 @UE4SS_SHA256@).
#@+ Check it with sha256sum. Otherwise get it from
#@+ https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0. Extract it into <game>/SNM2020/Binaries/Win64
if [ "$ue4ss_installed" = 0 ]; then
    extract=$(mktemp -d)
    unzip -q "$UE4SS_ZIP" -d "$extract"
    while IFS= read -r f; do
        install_file "$f" "$WIN64/${f#"$extract"/}"
    done < <(find "$extract" -type f)
    drop_tree "$extract"
    say "  copied UE4SS v4.0.0"
fi

#@ Copy everything inside snmas-mods/Win64 into <game>/SNM2020/Binaries/Win64
copied=0
while IFS= read -r f; do
    install_file "$f" "$WIN64/${f#"$PAYLOAD/Win64"/}"
    copied=$((copied + 1))
done < <(find "$PAYLOAD/Win64" -type f)
say "  copied $copied mod files into $WIN64/ue4ss/Mods"

#@ Open Win64/ue4ss/Mods/mods.txt and paste the lines from snmas-mods/mods.txt.add above the line "; Built-in keybinds"
# Lines the player already set stay as they are. Only missing mods are added.
if [ ! -f "$MODS_LIST" ]; then
    : > "$MODS_LIST"
    printf 'file\tcreated\t%s\t\n' "$MODS_LIST" >> "$RECORD"
fi
eol=$'\n'
grep -q $'\r' "$MODS_LIST" && eol=$'\r\n'
mapfile -t lines < <(tr -d '\r' < "$MODS_LIST")
new=()
added=()
while IFS= read -r line; do
    line=$(trim "${line%$'\r'}")
    [ -n "$line" ] || continue
    name=$(trim "${line%%:*}")
    known=0
    for existing in ${lines[@]+"${lines[@]}"}; do
        if [ "$(trim "${existing%%:*}")" = "$name" ]; then known=1; fi
    done
    if [ "$known" = 1 ]; then continue; fi
    new+=("$line")
    added+=("$name")
    printf 'mods\t%s\t%s\n' "$MODS_LIST" "$name" >> "$RECORD"
done < "$PAYLOAD/mods.txt.add"
{
    placed=0
    for existing in ${lines[@]+"${lines[@]}"}; do
        if [ "$placed" = 0 ] && [[ "$existing" == "; Built-in keybinds"* ]]; then
            for line in ${new[@]+"${new[@]}"}; do printf '%s%s' "$line" "$eol"; done
            placed=1
        fi
        printf '%s%s' "$existing" "$eol"
    done
    if [ "$placed" = 0 ]; then
        for line in ${new[@]+"${new[@]}"}; do printf '%s%s' "$line" "$eol"; done
    fi
} > "$MODS_LIST.snmas-new"
cat "$MODS_LIST.snmas-new" > "$MODS_LIST"
rm -f "$MODS_LIST.snmas-new"
if [ ${#added[@]} -gt 0 ]; then say "  added to mods.txt: ${added[*]}"; fi

#@ Optional, for more than 3 tracked quests. It replaces one game file and may cause quest marker bugs in co-op. Run python3 snmas-mods/QuestPak/apply-quest-pak.py <game folder that holds SNM2020>
#@+ It builds SNM2020/Content/Paks/~mods/SNMAS_QuestLimit_P.pak from your own game files and stops if the game was updated.
# The script checks the sha256 of every region it reads from the game pak, so a game update stops it.
# The installer builds the same pak but names it .pak.off, so the game ignores it until the Mods page switches it on.
if [ -f "$QUEST/SNMAS_QuestLimit_P.manifest" ]; then
    if command -v python3 >/dev/null; then
        quest_out=$(mktemp -d)
        if python3 -I "$QUEST/apply-quest-pak.py" "$GAME" "$QUEST" "$quest_out" > /dev/null; then
            for pak in "$quest_out"/*.pak; do
                install_file "$pak" "$PAK_FOLDER/~mods/$(basename "$pak").off"
            done
            say "  added the quest limit pak in SNM2020/Content/Paks/~mods, switched off"
        fi
        drop_tree "$quest_out"
    else
        say "  quest limit pak not installed: python3 is missing. QuestTracker keeps working with 3 quests."
    fi
fi

finished=1
say
say "Done. The mods are installed."
say "  Last step, once: in Steam, open the game's Properties and set Launch Options to:"
#@ Linux only: in Steam, open the game's Properties and set Launch Options to:
#@+ WINEDLLOVERRIDES="dwmapi=n,b" %command%
say '    WINEDLLOVERRIDES="dwmapi=n,b" %command%'
say "  Then start the game. \"Performance mod ON\" shows at the main menu. F9 turns it on and off."
say "  Backups and the record of changes: $BACKUP"
say "  To undo everything: close the game and run: bash linux/uninstall.sh"
