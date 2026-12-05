# shellcheck shell=bash
# Shared by install.sh and uninstall.sh. Sourced, never run on its own.

# 810040 is the game's Steam app id.
STEAM_APP_ID=810040

say() { printf '%s\n' "$*"; }
die() { printf '\n%s\n' "$*" >&2; exit 1; }

trim() {
    local s=$1
    s=${s#"${s%%[![:space:]]*}"}
    s=${s%"${s##*[![:space:]]}"}
    printf '%s' "$s"
}

is_game_dir() {
    [ -n "${1:-}" ] && [ -f "$1/SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe" ]
}

# Sets GAME. Reads Steam's files and changes nothing. STEAM_PATH overrides the usual Steam folders.
find_game() {
    local roots=() libraries=() root vdf lib acf dir
    if [ -n "${STEAM_PATH:-}" ]; then
        roots=("$STEAM_PATH")
    else
        roots=("$HOME/.local/share/Steam" "$HOME/.steam/steam" "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam")
    fi
    for root in "${roots[@]}"; do
        [ -d "$root/steamapps" ] || continue
        libraries+=("$root")
        vdf=$root/steamapps/libraryfolders.vdf
        [ -f "$vdf" ] || continue
        # Each library appears as a line like:  "path"  "/mnt/games/SteamLibrary"
        while IFS= read -r lib; do
            [ -z "$lib" ] || libraries+=("$lib")
        done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf")
    done
    for lib in ${libraries[@]+"${libraries[@]}"}; do
        acf=$lib/steamapps/appmanifest_$STEAM_APP_ID.acf
        [ -f "$acf" ] || continue
        dir=$(sed -n 's/^[[:space:]]*"installdir"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$acf" | head -n 1)
        [ -n "$dir" ] || continue
        if is_game_dir "$lib/steamapps/common/$dir"; then
            GAME=$lib/steamapps/common/$dir
            return 0
        fi
    done
    return 1
}

# Uses GAME if set (and stops if it is wrong), else Steam, then asks. Stops when nothing matches.
locate_game() {
    # A folder given with --game is never replaced by a guess.
    if [ -n "${GAME:-}" ] && ! is_game_dir "$GAME"; then
        die "The --game folder does not contain the game (SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe). Nothing was changed."
    fi
    if ! is_game_dir "${GAME:-}"; then
        GAME=""
        find_game || true
    fi
    if ! is_game_dir "$GAME"; then
        say "  The game was not found through Steam."
        if [ -t 0 ]; then
            read -r -p "  Type the game folder path (named SwordsNMagicAndStuff_PreAlpha, it contains SNM2020): " GAME
            GAME=${GAME/#\~/$HOME}
        fi
    fi
    is_game_dir "${GAME:-}" || die "That folder does not contain the game (SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe). Nothing was changed."
    GAME=${GAME%/}
    say "  Found the game in $GAME"
}

# Changing files while the game runs could break the game.
check_game_closed() {
    if [ "${SKIP_RUNNING_CHECK:-0}" = 1 ]; then return 0; fi
    if command -v pgrep >/dev/null && pgrep -f 'SNMAS-Win64-Shipping' >/dev/null; then
        die "The game is running. Close it, then run this script again. Nothing was changed."
    fi
}
