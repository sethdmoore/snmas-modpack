#!/usr/bin/env bash
# Builds dist/snmas-mods-<version>.zip: install.cmd and uninstall.cmd at the top, install.sh and uninstall.sh in linux/, everything else (with the scripts they run) in snmas-mods/
#   --ue4ss <UE4SS_v4.0.0.zip>   bundles the official UE4SS zip unmodified. Its sha256 must match UE4SS_SHA256.
#   --quest-pak <pak>            bundles a delta that rebuilds the quest limit pak from the player's own game pak.
#                                No game bytes ship. Needs SNMAS_GAME_DIR, and REPAK if repak is not on PATH.
#                                Required unless --no-quest-pak is given. The installers ask the player and default to no.
#   --no-quest-pak               builds a zip without the delta, so the installers do not ask.
#   --mods <name,name>           ships only the listed mods, plus shared/SNMASCommon. Default is every mod but TestDriver.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
UE4SS_ZIP=""
QUEST_PAK=""
NO_QUEST_PAK=0
ONLY=""
while [ $# -gt 0 ]; do
    case "$1" in
        --ue4ss) UE4SS_ZIP=$(realpath "$2"); shift 2 ;;
        --mods) ONLY=",$2,"; shift 2 ;;
        --quest-pak) QUEST_PAK=$(realpath "$2"); shift 2 ;;
        --no-quest-pak) NO_QUEST_PAK=1; shift ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done

[ -n "$QUEST_PAK" ] || [ "$NO_QUEST_PAK" = 1 ] || { echo "pass --quest-pak <pak> (just pak builds it), or --no-quest-pak" >&2; exit 2; }

# sha256 of UE4SS_v4.0.0.zip, from the GitHub release. installer.ps1 pins the same value.
UE4SS_SHA256=251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45
UE4SS_NAME=UE4SS_v4.0.0.zip
if [ -n "$UE4SS_ZIP" ]; then
    actual=$(sha256sum "$UE4SS_ZIP" | cut -d' ' -f1)
    [ "$actual" = "$UE4SS_SHA256" ] || { echo "UE4SS zip sha256 is $actual, expected $UE4SS_SHA256" >&2; exit 1; }
fi

VERSION=$(cat "$REPO/VERSION")
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
PAYLOAD=$STAGE/snmas-mods
WIN64=$PAYLOAD/Win64
mkdir -p "$WIN64/ue4ss/Mods"

cp "$REPO/windows/install.cmd" "$REPO/windows/uninstall.cmd" "$STAGE/"
cp "$REPO/windows/installer.ps1" "$REPO/windows/uninstaller.ps1" "$PAYLOAD/"
mkdir -p "$STAGE/linux"
cp "$REPO/linux/install.sh" "$REPO/linux/uninstall.sh" "$STAGE/linux/"
cp "$REPO/linux/common.sh" "$PAYLOAD/"
cp -r "$REPO/mods/shared" "$WIN64/ue4ss/Mods/"
LINES=""
for dir in "$REPO"/mods/SNMAS_*/; do
    name=$(basename "$dir")
    # Dev-only, never shipped.
    [ "$name" = SNMAS_TestDriver ] && continue
    [ "$name" = SNMAS_ProfilerOverlay ] && continue
    [ -z "$ONLY" ] || [[ "$ONLY" == *",$name,"* ]] || continue
    mkdir -p "$WIN64/ue4ss/Mods/$name"
    # Only what UE4SS loads. Probes, saves, backups and the pak sources stay out.
    cp -r "$dir/Scripts" "$WIN64/ue4ss/Mods/$name/"
    # Diagnostics is for finding problems, so players turn it on themselves.
    if [ "$name" = SNMAS_Diagnostics ]; then LINES+="$name : 0"$'\r\n'; else LINES+="$name : 1"$'\r\n'; fi
done
# The native module runs the mod pack update check and the profiler (its hooks are off in native.cfg).
# Its DLL is built by just native and stays out of git.
if [ -z "$ONLY" ] || [[ "$ONLY" == *",SNMAS_Native,"* ]]; then
    NATIVE=$REPO/native/SNMAS_Native
    [ -f "$NATIVE/dlls/main.dll" ] || { echo "native/SNMAS_Native/dlls/main.dll is missing, run: just native" >&2; exit 1; }
    mkdir -p "$WIN64/ue4ss/Mods/SNMAS_Native/dlls"
    cp "$NATIVE/dlls/main.dll" "$REPO"/native/licenses/*.txt "$WIN64/ue4ss/Mods/SNMAS_Native/dlls/"
    cp "$NATIVE/native.cfg" "$WIN64/ue4ss/Mods/SNMAS_Native/"
    LINES+="SNMAS_Native : 1"$'\r\n'
fi
if [ -n "$ONLY" ]; then
    for want in ${ONLY//,/ }; do
        [ -d "$WIN64/ue4ss/Mods/$want" ] || { echo "--mods: no shippable mod $want" >&2; exit 2; }
    done
fi
find "$WIN64" \( -name '*.tsv' -o -name '*.bak' -o -name '*.pre-*' \) -delete
printf '%s' "$LINES" > "$PAYLOAD/mods.txt.add"

if [ -n "$UE4SS_ZIP" ]; then
    cp "$UE4SS_ZIP" "$PAYLOAD/$UE4SS_NAME"
    echo "$UE4SS_SHA256  $UE4SS_NAME" > "$PAYLOAD/$UE4SS_NAME.sha256"
    # MIT requires the notice to travel with copies. Read from the zip, so the zip itself stays untouched.
    unzip -p "$UE4SS_ZIP" ue4ss/LICENSE > "$PAYLOAD/UE4SS-LICENSE"
    SUFFIX="-with-ue4ss"
else
    SUFFIX=""
fi

if [ -n "$QUEST_PAK" ]; then
    : "${SNMAS_GAME_DIR:?--quest-pak needs SNMAS_GAME_DIR, the game folder that holds SNM2020/}"
    mkdir -p "$PAYLOAD/QuestPak"
    python3 -I "$REPO/build/quest_delta.py" "$SNMAS_GAME_DIR/SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak" \
        "$QUEST_PAK" "$PAYLOAD/QuestPak" "${REPAK:-repak}"
    cp "$REPO/build/apply-quest-pak.py" "$PAYLOAD/QuestPak/"
    # Every region taken from the game must be all zeros in the template.
    python3 -I - "$PAYLOAD/QuestPak" <<'PY'
import sys
d = sys.argv[1]
t = open(d + "/SNMAS_QuestLimit_P.template", "rb").read()
for line in open(d + "/SNMAS_QuestLimit_P.manifest"):
    w = line.split()
    if w and w[0] == "source" and any(t[int(w[4]):int(w[4]) + int(w[2])]):
        sys.exit("quest delta still holds game bytes")
PY
fi

cp "$REPO/config/Engine.ini.override" "$REPO/LICENSE" "$PAYLOAD/"
# One line per shipped mod, so INSTALL.txt never describes a mod the zip leaves out.
MODLIST=""
while IFS= read -r line; do
    mod=${line%% :*}
    [ -n "$mod" ] || continue
    case "$mod" in
        SNMAS_Perf) d="F9 turns it on or off. A message shows at the main menu." ;;
        SNMAS_LoadoutScroll) d="No keys. While a menu is open (the mouse cursor shows), the mouse wheel scrolls it and your own wheel bindings pause." ;;
        SNMAS_LoadoutWheel) d="A radial loadout wheel and loadout icons in the inventory." ;;
        SNMAS_UIScale) d="No keys. Scales the interface for large monitors." ;;
        SNMAS_QuestTracker) d="[ and ] scroll the quest tracker when it holds many quests. Rebind them in Options > Input." ;;
        SNMAS_SkipStartup) d="No keys. Presses Continue on the news popup at startup. Set NewsPopup = false in its config.user.lua to see it." ;;
        SNMAS_PetFix) d="No keys. In co-op, unequipping a Whistle dismisses only the pet of the player who unequipped it." ;;
        SNMAS_PlayerMarkers) d="No keys. On the map, each player gets a color of their own and your own marker is drawn larger over a white halo." ;;
        SNMAS_Benchmark) d="End starts a camera flyover that measures frame rate." ;;
        SNMAS_ModManager) d="A Mods button in the title screen's main menu switches mods on or off." ;;
        SNMAS_Native) d="Runs the mod pack update check at game start. Its profiler hooks are off." ;;
        SNMAS_Diagnostics) d="Off by default. Measures what slows the game down. Set its line in mods.txt to 1 to use it." ;;
        *) d="" ;;
    esac
    MODLIST+="- $mod: $d"$'\n'
done < <(tr -d '\r' < "$PAYLOAD/mods.txt.add")
python3 -I - "$REPO/docs/INSTALL.txt" "$PAYLOAD/INSTALL.txt" "$MODLIST" <<'PY'
import sys
src, dst, mods = sys.argv[1:4]
open(dst, "w").write(open(src).read().replace("@MODLIST@\n", mods))
PY

mkdir -p "$REPO/dist"
OUT=$REPO/dist/snmas-mods-$VERSION$SUFFIX.zip
rm -f "$OUT"
# Same inputs, same zip bytes: fixed file times, sorted entries, no extra file attributes.
# The times come from the last commit. Without git history they fall back to 2020-01-01.
EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$REPO" log -1 --format=%ct 2>/dev/null || echo 1577836800)}
STAMP=$(date -u -d "@$EPOCH" +%Y%m%d%H%M.%S)
find "$STAGE" -exec touch -h -t "$STAMP" {} +
find "$STAGE" -type d -exec chmod 755 {} +
find "$STAGE" -type f ! -name '*.sh' ! -name '*.py' -exec chmod 644 {} +
find "$STAGE" -type f \( -name '*.sh' -o -name '*.py' \) -exec chmod 755 {} +
(cd "$STAGE" && find . -mindepth 1 | LC_ALL=C sort | sed 's|^\./||' | zip -qX -@ "$OUT")
DLL_SHA=""
[ ! -f "$WIN64/ue4ss/Mods/SNMAS_Native/dlls/main.dll" ] || DLL_SHA=$(cd "$WIN64/ue4ss/Mods/SNMAS_Native/dlls" && sha256sum main.dll)
{ (cd "$REPO/dist" && sha256sum "$(basename "$OUT")"); [ -z "$DLL_SHA" ] || echo "$DLL_SHA"; } > "$REPO/dist/SHA256SUMS"
echo "$OUT"
