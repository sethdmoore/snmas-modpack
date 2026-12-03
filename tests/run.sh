#!/usr/bin/env bash
# Runs the mock harness against a temporary copy of mods/, so the result files it writes stay out of the repo.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
LUA=${LUA:-lua5.4}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp -r "$REPO/mods" "$REPO/tests" "$TMP/"

fail=0
check() {
    local out=$1 pattern=$2
    if grep -qE "$pattern" <<<"$out"; then echo "ok    $pattern"; else echo "FAIL  $pattern"; fail=1; fi
}

plain=$(cd "$TMP" && "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$plain" $'auto-on msg:\tPerformance mod ON\tcvars:\t1\t1\tnil'
check "$plain" $'100m drawn:\tnil\t0\\.1'
check "$plain" $'100\\.1m hidden:\tfalse'
check "$plain" $'skel 10m:\tnil\t40m:\t0\\.033\t300m:\t0\\.5\ttrue\t2'
check "$plain" $'menu cap:\tnil\nmenu left cap:\tnil'
menucap=$(cd "$TMP" && MOCK_MENUCAP=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$menucap" $'menu cap:\t60\nmenu left cap:\t0\\.5'
check "$plain" $'ghost light shadows:\tfalse'
check "$plain" $'ghost pp enabled after 2nd F4:\ttrue\tGhost effect ON'
check "$plain" $'fake F9 first press:\tPerformance mod ON'
check "$plain" $'fake F9 second press:\tPerformance mod OFF'
check "$plain" $'off msg:\tPerformance mod OFF\tcvars:\t0\t0'
check "$plain" $'after full restore throttled:\t0\turo left on:\t0'
check "$plain" $'widgets still hidden:\t0'
check "$plain" $'ab msg:\tA/B test done\tslate after:\tnil'
check "$plain" 'A/B mod:paused 0 -> 1'
if grep -q 'error:\|message failed\|stack traceback' <<<"$plain"; then echo "FAIL  errors in log"; fail=1; else echo "ok    no errors in log"; fi

gpu=$(cd "$TMP" && MOCK_GPU=performance "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$gpu" $'gpu on:\t0\\.01\t0\t0\\.6\t80'
check "$gpu" $'gpu off:\t0\\.5\t0\\.5\t0\\.5\t0\\.5'
if grep -q 'ScreenPercentage' mods/SNMAS_Perf/Scripts/config.lua && grep -qE '^    (GpuPreset|ScreenPercentage) = [^n]' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  GPU options must default to nil"; fail=1; else echo "ok    GPU options default to nil"; fi
gpub=$(cd "$TMP" && MOCK_GPU=balanced "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$gpub" $'gpu on:\t0\\.01\tnil\tnil\t80'

load=$(cd "$TMP" && MOCK_LOAD=1 MOCK_MENUCAP=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$load" $'loadin cap:\t0\\.5'
check "$load" $'steady budgets:\t3\t15\t1\\.5'

shf=$(cd "$TMP" && MOCK_SHADOW=fast "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$shf" $'shadow on:\t1024\t0\\.6\t0\\.05\t0'
check "$shf" $'shadow off:\t0\\.5\t0\\.5\t0\\.5\t0\\.5'
shb=$(cd "$TMP" && MOCK_SHADOW=balanced "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$shb" $'shadow on:\tnil\t0\\.8\t0\\.03\tnil'
shg=$(cd "$TMP" && MOCK_SHADOW=fast MOCK_SHADOW_GPU=balanced "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$shg" $'shadow on:\t1024\t0\\.6\t0\\.05\t0'
check "$shg" $'shadow off:\t0\\.5\t0\\.5\t0\\.5\t0\\.5'
if grep -qE '^    ShadowPreset = "(balanced|fast)"' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  ShadowPreset must default to game"; fail=1; else echo "ok    ShadowPreset defaults to game"; fi

mp=$(cd "$TMP" && MOCK_MP=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$mp" $'coop rpg at player 2:\tnil\trpg far from both:\t0\\.066\tskel 300m:\t0\\.066'
cl=$(cd "$TMP" && MOCK_CLIENT=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$cl" $'coop rpg at player 2:\tnil\trpg far from both:\tnil\tskel 300m:\tnil'
check "$cl" 'playing as a client'
check "$plain" $'skel 10m:'

wx=$(cd "$TMP" && MOCK_WX=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$wx" $'wx ab:\t3,1$'
check "$wx" $'wx sweep:\t3,1,0,1,2,3,4,1\tfinal:\t1'
check "$wx" 'A/B weather: Snowy .set by the test.'
check "$wx" $'abort pre:\t3'
check "$wx" $'abort mid:\t0'
check "$wx" $'abort after:\t0\\.5\t1'
check "$wx" $'abort quiet:\ttrue\t0\\.5'
check "$wx" $'sweep abort final:\t1'
check "$wx" 'aborted by map load'
check "$wx" $'time sweep:\t6,9,12,15,18.5,22,14.25\tfinal:\t14.25\tweather:\t1'
check "$wx" $'fake key F5:\ttrue\theld again no repeat:\ttrue'
check "$wx" $'real key right after the fake one adds none:\ttrue'


reload=$(cd "$TMP" && "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" reload 2>&1)
check "$reload" $'after full restore throttled:\t0\turo left on:\t0'
check "$reload" $'before reload throttled:\t[1-9]'

# The other mods' mocks print their own checks and fail with a Lua error.
other() {
    local label=$1; shift
    local out
    if out=$(cd "$TMP" && "$LUA" "$@" 2>&1) && grep -q 'checks passed' <<<"$out"; then
        echo "ok    $label"
    else
        echo "FAIL  $label"; echo "$out" | tail -5; fail=1
    fi
}
other "SNMAS_UIScale mock" tests/mock_uiscale.lua
other "SNMAS_LoadoutWheel mock" tests/mock_loadoutwheel.lua
other "SNMAS_ModManager mock" tests/mock_modmanager.lua
other "SNMAS_TestDriver mock" tests/mock_testdriver.lua
other "SNMAS_TestDriver levelwatch mock" tests/mock_levelwatch.lua
other "SNMAS_Benchmark mock" tests/mock_benchmark.lua
other "SNMAS_QuestTracker mock" tests/mock_questtracker.lua mods/SNMAS_QuestTracker/Scripts/main.lua

exit $fail
