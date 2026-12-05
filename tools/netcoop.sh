#!/usr/bin/env bash
# Runs two network co-op copies of the game on one machine. A hosts, B joins over Goldberg's Steam emulation.
# Usage:
#   netcoop.sh setup SNAPSHOT_DIR GOLDBERG_DLL   copies the install into A and B, installs Goldberg, seeds the saves
#   netcoop.sh prefix A|B                        creates the Proton prefix of one copy (starts Wine, not the game)
#   netcoop.sh launch A|B [args]                 starts one copy under Proton
#   netcoop.sh host A                            title to a hosted Tirawyn, needs the title map
#   netcoop.sh join B                            joins the host from the title map
#   netcoop.sh drive A|B "cmd; cmd"              sends TestDriver commands to one copy
#   netcoop.sh watch A|B                         blocks while the copy runs, prints the crash, exits 1 at the end
#   netcoop.sh pid A|B                           prints the copy's process id
#   netcoop.sh quit A|B                          console quit, then SIGTERM after 30 s
# Env, or tools/local.env: SNMAS_GAME_DIR (the real game, never written), SNMAS_PREFIX (the real Proton prefix),
#   NETCOOP_DIR (default ~/.cache/snmas-mods/shadow), NETCOOP_STEAM, NETCOOP_PROTON, DRIVE_TIMEOUT (seconds).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
[ -f "$HERE/local.env" ] && . "$HERE/local.env"
GAME=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR to the real game folder that holds SNM2020/, or put it in tools/local.env}
REAL_PREFIX=${SNMAS_PREFIX:-$GAME/../../compatdata/810040/pfx}
SHADOW=${NETCOOP_DIR:-$HOME/.cache/snmas-mods/shadow}
STEAM=${NETCOOP_STEAM:-$HOME/.local/share/Steam}
PROTON=${NETCOOP_PROTON:-$STEAM/compatibilitytools.d/Proton-Wineland Latest/proton}
APP=810040
GBE_DIR=Engine/Binaries/ThirdParty/Steamworks/Steamv147/Win64
EXE_REL=SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe
SAVES_REL=pfx/drive_c/users/steamuser/AppData/Local/SNM2020/Saved/SaveGames
CRASHES_REL=pfx/drive_c/users/steamuser/AppData/Local/SNM2020/Saved/Crashes

die() { echo "netcoop: $*" >&2; exit 1; }
usage() { sed -n '2,13p' "$0" >&2; exit 2; }
pick() { case ${1:-} in A|B) ;; *) echo "netcoop: expected A or B, got '${1:-}'" >&2; exit 2 ;; esac; }

# Refuses a path that resolves to the real game, the Steam compatdata folder, or anything inside them.
guard() {
    local p real
    p=$(realpath -m "$1")
    for real in "$(realpath -m "$GAME")" "$(realpath -m "$REAL_PREFIX/../..")"; do
        case $p/ in
        "$real"/*) die "refusing $p, it is under the real game or compatdata folder $real" ;;
        esac
    done
}

# The resolved copy folder, checked so a symlink inside $SHADOW cannot lead into the real install.
inst_dir() {
    local d
    d=$(realpath -m "$SHADOW/inst$1")
    guard "$d"
    echo "$d"
}

proton_env() {
    local pfx=$SHADOW/pfx$1 logs=$SHADOW/logs$1
    guard "$pfx"
    guard "$logs"
    mkdir -p "$pfx" "$logs"
    export STEAM_COMPAT_DATA_PATH=$pfx
    export STEAM_COMPAT_CLIENT_INSTALL_PATH=$STEAM
    export STEAM_COMPAT_APP_ID=$APP SteamAppId=$APP SteamGameId=$APP
    export WINEDLLOVERRIDES="dwmapi=n,b"
    export PROTON_LOG=1 PROTON_LOG_DIR=$logs
}

# Each copy gets its own account and listen port, and broadcasts to the other copy.
write_goldberg() {
    local x=$1 dest=$2 name id port peer
    case $x in
    A) name=ShadowHost id=76561198000000001 port=47584 peer=47585 ;;
    B) name=ShadowGuest id=76561198000000002 port=47585 peer=47584 ;;
    esac
    mkdir -p "$dest/steam_settings"
    printf '[user::general]\naccount_name=%s\naccount_steamid=%s\nlanguage=english\n' "$name" "$id" \
        > "$dest/steam_settings/configs.user.ini"
    printf '[main::connectivity]\nlisten_port=%s\ndisable_networking=0\noffline=0\n' "$port" \
        > "$dest/steam_settings/configs.main.ini"
    printf '127.0.0.1:%s\n' "$peer" > "$dest/steam_settings/custom_broadcasts.txt"
    echo "$APP" > "$dest/steam_settings/steam_appid.txt"
}

setup() {
    local snap=${1:-} dll=${2:-} x inst gbe saves
    [ -n "$snap" ] && [ -n "$dll" ] || die "usage: setup SNAPSHOT_DIR GOLDBERG_DLL. Get the DLL from https://github.com/Detanup01/gbe_fork/releases (emu-win-release-*.7z, regular/x64/steam_api64.dll)"
    [ -f "$dll" ] || die "no file $dll. Get the DLL from https://github.com/Detanup01/gbe_fork/releases (regular/x64/steam_api64.dll)"
    [ -d "$snap" ] || die "no snapshot folder $snap"
    [ -f "$GAME/$EXE_REL" ] || die "no game at $GAME"
    mkdir -p "$SHADOW"
    for x in A B; do
        inst=$(inst_dir "$x")
        [ -e "$inst" ] && die "$inst exists, remove it by hand to rebuild"
        cp -rL "$GAME/." "$inst"
        gbe=$inst/$GBE_DIR
        mv "$gbe/steam_api64.dll" "$gbe/steam_api64.dll.orig"
        cp "$dll" "$gbe/steam_api64.dll"
        write_goldberg "$x" "$gbe"
        echo "$APP" > "$inst/SNM2020/Binaries/Win64/steam_appid.txt"
        saves=$(realpath -m "$SHADOW/pfx$x/$SAVES_REL")
        guard "$saves"
        mkdir -p "$saves"
        cp -r "$snap/." "$saves/"
        echo "copy $x: $inst, saves from $snap"
    done
    echo "goldberg: $(sha256sum "$dll" | cut -d' ' -f1) $dll"
}

pid() { pgrep -f "$(inst_dir "$1")/$EXE_REL" | head -1 || true; }

drive() {
    local x=$1 cmds=$2 dir timeout id
    dir=$(inst_dir "$x")/SNM2020/Binaries/Win64/ue4ss/Mods/SNMAS_TestDriver
    [ -d "$dir" ] || die "no $dir, run setup first"
    timeout=${DRIVE_TIMEOUT:-30}
    id=$(date +%s%N)
    { echo "id $id"; tr ';' '\n' <<<"$cmds" | sed 's/^ *//; s/ *$//; /^$/d'; } > "$dir/cmd.txt.tmp"
    mv "$dir/cmd.txt.tmp" "$dir/cmd.txt"
    for _ in $(seq $((timeout * 10))); do
        tr -d "\r" < "$dir/result.txt" 2>/dev/null | grep -q "^done $id\$" && break
        sleep 0.1
    done
    if tr -d "\r" < "$dir/result.txt" 2>/dev/null | grep -q "^done $id\$"; then
        tr -d "\r" < "$dir/result.txt" | grep "^result $id " | sed "s/^result $id //"
    else
        echo "timeout waiting for done $id" >&2
        return 1
    fi
}

launch() {
    local x=$1 exe
    shift
    exe=$(inst_dir "$x")/$EXE_REL
    [ -f "$exe" ] || die "no copy at $exe, run setup first"
    [ -z "$(pid "$x")" ] || die "copy $x is already running"
    proton_env "$x"
    nohup setsid "$PROTON" run "$exe" "$@" >"$SHADOW/proton$x.out" 2>&1 &
}

host() {
    drive A "wait 15000; call CSelect_CharacterSlot_C#3 BndEvt__NavButton_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature; pressbtn MultiPlayer 1; call ServerNamePicker_C#1.CreaturesCombo AddOption Crab; call ServerNamePicker_C#1.CreaturesCombo SetSelectedIndex 1; call ServerNamePicker_C#1.PlacesCombo AddOption Haven; call ServerNamePicker_C#1.PlacesCombo SetSelectedIndex 1; pressbtn Save 1; pressbtn Host 1" \
        || echo "netcoop: no done line, the host map is probably still loading (expected after Host)" >&2
}

join() {
    local hid
    hid=$(sed -n 's/^account_steamid=//p' "$(inst_dir A)/$GBE_DIR/steam_settings/configs.user.ini")
    [ -n "$hid" ] || die "no host id, run setup first"
    drive B "console open steam.$hid"
    echo "join sent. The guest gets a pawn after about 16 s."
}

watch() {
    local x=$1 cr t c
    cr=$SHADOW/pfx$x/$CRASHES_REL
    t=$(mktemp "$SHADOW/.watch$x.XXXX")
    alive() { pid "$x" | grep -q .; }
    for _ in $(seq 30); do alive && break; sleep 1; done
    while alive && [ -z "$(find "$cr" -mindepth 1 -maxdepth 1 -newer "$t" 2>/dev/null)" ] && ! pgrep -f 'CrashReportClient\.exe' >/dev/null; do sleep 2; done
    sleep 2
    echo "copy $x ended"
    c=$(find "$cr" -mindepth 1 -maxdepth 1 -newer "$t" 2>/dev/null)
    [ -n "$c" ] && { echo "crash: $c"; grep -a -o -E '<ErrorMessage>[^<]*' "$c/CrashContext.runtime-xml"; }
    unlink "$t"
    exit 1
}

quit() {
    local x=$1
    [ -n "$(pid "$x")" ] || { echo closed; return 0; }
    DRIVE_TIMEOUT=5 drive "$x" "console quit" >/dev/null 2>&1 || true
    for _ in $(seq 60); do
        [ -z "$(pid "$x")" ] && { echo closed; return 0; }
        sleep 0.5
    done
    echo "still running after 30 s, sending SIGTERM" >&2
    kill "$(pid "$x")" 2>/dev/null || true
}

cmd=${1:-}
[ $# -gt 0 ] && shift
guard "$SHADOW"
case $cmd in
setup) setup "$@" ;;
prefix) pick "${1:-}"; proton_env "$1"; "$PROTON" run cmd /c exit ;;
launch) pick "${1:-}"; launch "$@" ;;
host) pick "${1:-}"; [ "$1" = A ] || die "host runs on copy A"; host ;;
join) pick "${1:-}"; [ "$1" = B ] || die "join runs on copy B"; join ;;
drive) pick "${1:-}"; drive "$1" "${2:?commands}" ;;
watch) pick "${1:-}"; watch "$1" ;;
pid) pick "${1:-}"; pid "$1" ;;
quit) pick "${1:-}"; quit "$1" ;;
*) usage ;;
esac
