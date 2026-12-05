#!/usr/bin/env bash
# Runs the mock harness against a temporary copy of mods/, so the result files it writes stay out of the repo.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
LUA=${LUA:-lua5.4}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp -r "$REPO/mods" "$REPO/tests" "$TMP/"
# A local config.user.lua would override the settings that the mock scenarios set.
find "$TMP/mods" -name config.user.lua -delete
export CALLBACKS_LUA="$REPO/native/SNMAS_Native/src/callbacks.lua"

fail=0
check() {
    local out=$1 pattern=$2
    if grep -qE "$pattern" <<<"$out"; then echo "ok    $pattern"; else echo "FAIL  $pattern"; fail=1; fi
}

plain=$(cd "$TMP" && "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$plain" $'auto-on msg:\tPerformance mod ON\tcvars:\t1\t1\tnil'
check "$plain" $'100m drawn:\tnil\t0\\.1'
check "$plain" $'100\\.1m hidden:\tfalse'
check "$plain" $'skel 10m:\t0\\.01886[0-9]*\t40m:\t0\\.033\t300m:\t0\\.5\ttrue\t2'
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
check "$plain" 'growth: BP_AI_NPC_C=3000 .*Widget_AI_Healthbar_C=3000 healthTimerActive=3000 clock=14.25'
check "$plain" 'growth: tracked by SNMAS_Perf changed: WidgetComponent 5->9'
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
check "$mp" $'coop rpg at player 2:\t0\\.0333[0-9]*\trpg far from both:\t0\\.066\tskel 300m:\t0\\.15'
check "$mp" $'near the host:\t0\\.01886[0-9]*'
check "$mp" $'hysteresis 95 m, 105 m after near, 115 m, back at 105 m:\t0\\.01886[0-9]*\t0\\.01886[0-9]*\t0\\.066\t0\\.066'
check "$mp" $'actor rules npc at 30 m, 80 m of player 2, 200 m from both:\t0\\.01886[0-9]*\t0\\.0333[0-9]*\t0\\.15\tplayer pawn actor:\t0'
check "$mp" $'remote zone hysteresis 85 m, 105 m after in, 115 m of player 2:\t0\\.0333[0-9]*\t0\\.0333[0-9]*\t0\\.066'
ex=$(cd "$TMP" && MOCK_EXEMPT=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$ex" $'exempt class near player 2:\t0\\.01886[0-9]*\tother class:\t0\\.0333[0-9]*'
check "$plain" $'widget 10 m, 300 m:\t0\\.01886[0-9]*\t0\\.5\ttimers:\t0\\.0166\t0\\.0166'
hb=$(cd "$TMP" && MOCK_HB=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$hb" $'timers:\t0\\.0166\t0\\.1\n'
check "$hb" $'widget timers after off:\t0\\.0166\t0\\.0166'
if grep -qE '^    HealthBarTimer = true' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  HealthBarTimer must default to false until the live test"; fail=1; else echo "ok    HealthBarTimer defaults to false"; fi
hbh=$(cd "$TMP" && MOCK_HBHOOK=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$hbh" $'hook leaves the timer until the loop runs:\t0\\.0166\t0\\.0166'
check "$hbh" $'hook near, far timers:\t0\\.05\t0\\.2\n'
check "$hbh" $'after idle near, far timers:\tnil\tnil\n'
check "$hbh" $'hook while off leaves the game\'s timer:\t0\\.0166'
hbs=$(cd "$TMP" && MOCK_HBSNAP=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$hbs" $'snap queues one write, timer untouched:\t1\t0\.0166'
check "$hbs" $'snap bar, trail, text, timer:\t0\.25\t0\.25\ttext:25\tnil'
check "$hbs" $'snap while off queues nothing:\t0\t0\.0166'
check "$hbs" 'health bar timers: rearmed=0 cleared=0 waiting=0 snapped=1'
mpc=$(cd "$TMP" && MOCK_MPCOSMETIC=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$mpc" $'coop rpg at player 2:\tnil\trpg far from both:\tnil\tskel 300m:\tnil'
net=$(cd "$TMP" && MOCK_NETRATE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$net" $'net rates 50 m, 150 m, 300 m:\t53\t10\t2\tmin at 300 m:\t2'
check "$net" $'net rates after leaving co-op:\t60\t60\t60'
if grep -qE '^    NetUpdateByDistance = true' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  NetUpdateByDistance must default to false"; fail=1; else echo "ok    NetUpdateByDistance defaults to false"; fi
mpl=$(cd "$TMP" && MOCK_MPLATE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$mpl" $'late join before:\t0\\.066'
check "$mpl" $'late join after near player 2:\t0\\.0333[0-9]*\tfar:\t0\\.066\tparticle at 100.1 m en:\tfalse'
check "$mp" $'ghost light shadows:'
check "$mp" $'player parts touched:\t0\turo on:\t0\tasync tick:\tnil\tfx batch:\t1'
cl=$(cd "$TMP" && MOCK_CLIENT=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$cl" $'coop rpg at player 2:\tnil\trpg far from both:\tnil\tskel 300m:\tnil'
check "$cl" 'playing as a client'
check "$cl" $'player parts touched:\t0\turo on:\t0\tasync tick:\tnil\tfx batch:\t1'
check "$plain" $'skel 10m:'

for m in host client; do
    cs=$(cd "$TMP" && MOCK_COOPSAFE=$m "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
    check "$cs" "coopsafe $m: replicated throttled, widget interval, snap queued, timer:"$'\t0\t0\t0\t0\\.0166'
    check "$cs" "coopsafe $m: particle at 300 m disabled:"$'\ttrue'
done
cs=$(cd "$TMP" && MOCK_COOPSAFE=switch "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$cs" $'coopsafe solo widget 300 m interval, snap queued:\t0\\.5\t1'
check "$cs" $'coopsafe joined: widget interval, replicated throttled, snap queued:\t0\t0\t0'
check "$cs" $'coopsafe left: widget interval, snap queued:\t0\\.5\t1'
if grep -qE '^    CoopThrottleReplicated = true' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  CoopThrottleReplicated must default to false"; fail=1; else echo "ok    CoopThrottleReplicated defaults to false"; fi
timed=$(cd "$TMP" && MOCK_TIMED=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$timed" $'timed callbacks:\ttrue\tperf key:\ttrue\tdiagnostics key:\ttrue\tcalls counted:\ttrue'
# The 10 second report prints when the mock's CPU clock passes 10 s, and the timed run burns more CPU, so the
# report lines (and the blank lines the log adds after each) show up in one run and not the other.
same() { sed 's/perfprobe-ab-[0-9]*/perfprobe-ab-N/' | grep -v -e '^timed callbacks:' -e '^$' -e '^\[SNMAS_Perf\] throttle: ' -e '^\[SNMAS_Perf\] cost per frame' -e '^\[SNMAS_Perf\] co-op: ' | sort; }
if [ "$(same <<<"$timed")" == "$(same <<<"$plain")" ]; then echo "ok    timed run prints the same as the plain run"; else echo "FAIL  timed run differs from the plain run"; diff <(same <<<"$plain") <(same <<<"$timed") | head -10; fail=1; fi

# The native throttle pass, through the fake bridge in tests/perfnative_fake.lua, throttles what the Lua pass throttles.
# The particle lines of the co-op scenarios depend on whether the first scan came before the switch to co-op, which
# follows the CPU clock, so they differ between two runs of the Lua pass too.
nsame() { same | grep -v -e '^location calls:' -e '^\[SNMAS_Perf\] native pass' -e '^particle 40m' -e '^100m drawn' -e '^100.1m hidden'; }
nat=$(cd "$TMP" && MOCK_NATIVE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$nat" 'throttle: native pass'
check "$nat" $'location calls:\t[0-9]\n'
check "$plain" 'throttle: Lua path \(native module missing or older\)'
if [ "$(nsame <<<"$nat")" == "$(nsame <<<"$plain")" ]; then echo "ok    native pass prints the same as the Lua pass"; else echo "FAIL  native pass differs from the Lua pass"; diff <(nsame <<<"$plain") <(nsame <<<"$nat") | head -10; fail=1; fi
nrdy=$(cd "$TMP" && MOCK_NATIVE=notready "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$nrdy" 'throttle: Lua path \(native layout not ready\)'
if [ "$(nsame <<<"$nrdy")" == "$(nsame <<<"$plain")" ]; then echo "ok    declined native module prints the same as the Lua pass"; else echo "FAIL  declined native module differs from the Lua pass"; fail=1; fi
odd=$(cd "$TMP" && MOCK_NATIVEODD=1 MOCK_NATIVE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$odd" $'odd interval kept while on, put back on off:\t0\\.07\t0\\.07'
check "$odd" 'interval Lua read 0, memory 0\.07, using memory'
check "$odd" 'throttle: native pass'
for scenario in MOCK_MP=1 MOCK_CLIENT=1 MOCK_HB=1 MOCK_EXEMPT=1 MOCK_MPLATE=1 MOCK_COOPSAFE=host MOCK_COOPSAFE=client MOCK_COOPSAFE=switch MOCK_PRUNE=1 MOCK_NETRATE=1; do
    a=$(cd "$TMP" && env "$scenario" "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
    b=$(cd "$TMP" && env "$scenario" MOCK_NATIVE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
    if [ "$(nsame <<<"$a")" == "$(nsame <<<"$b")" ]; then echo "ok    native pass matches the Lua pass in $scenario"; else echo "FAIL  native pass differs from the Lua pass in $scenario"; diff <(nsame <<<"$a") <(nsame <<<"$b") | head -10; fail=1; fi
done

# The native throttle pass on fake engine memory. Skipped when there is no C compiler.
if command -v cc >/dev/null; then
    if cc -O1 -Wall -Wextra -o "$TMP/perfstep_test" "$REPO/tools/perfstep_test.c" -lm && perf=$("$TMP/perfstep_test"); then echo "ok    perfstep.c on fake engine memory"; else echo "FAIL  perfstep.c on fake engine memory"; echo "$perf" | grep FAIL; fail=1; fi
else
    echo "skip  perfstep.c test, no cc"
fi

nohk=$(cd "$TMP" && MOCK_NOHOTKEYS=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$nohk" $'default hotkeys bound:\t0'
if grep -qE '^    Hotkeys = true' mods/SNMAS_Diagnostics/Scripts/config.lua; then echo "FAIL  Diagnostics Hotkeys must default to false"; fail=1; else echo "ok    Diagnostics Hotkeys defaults to false"; fi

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


nsim=$(cd "$TMP" && MOCK_NPCSIM=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
if grep -q 'error:\|npc sim not loaded\|npc navwalk not loaded\|stack traceback' <<<"$nsim"; then echo "FAIL  errors with NpcSim on"; fail=1; else echo "ok    no errors with NpcSim on"; fi
if grep -qE '^    NpcSim = true' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  NpcSim must default to false"; fail=1; else echo "ok    NpcSim defaults to false"; fi
if grep -qE '^    NpcNavWalk = true' mods/SNMAS_Perf/Scripts/config.lua; then echo "FAIL  NpcNavWalk must default to false"; fail=1; else echo "ok    NpcNavWalk defaults to false"; fi

slow=$(cd "$TMP" && MOCK_SLOWCHECK=1 MOCK_MENUCAP=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$slow" $'menu noticed within a second:\tnil\t60'
check "$slow" $'pawn swap noticed after a second, not before:\t0\t1'
prune=$(cd "$TMP" && MOCK_PRUNE=1 "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" 2>&1)
check "$prune" $'prune uro:\t100\toff:\t100\tleft:\ttrue\ttrue'
reload=$(cd "$TMP" && "$LUA" "$REPO/tests/mock.lua" "$TMP/mods" reload 2>&1)
check "$reload" $'after full restore throttled:\t0\turo left on:\t0'
check "$reload" $'before reload throttled:\t[1-9]'
check "$reload" $'behavior tree by pawn, near matches its pawn:\ttrue\tfar:\t0\.15'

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
other "Idle poll mock (IdleGate, load timer loop)" tests/mock_idlepolls.lua
other "SNMASCommon key binding mock" tests/mock_keybinds.lua
other "SNMAS_QuestTracker mock" tests/mock_questtracker.lua mods/SNMAS_QuestTracker/Scripts/main.lua
other "SNMAS_LoadoutScroll mock" tests/mock_loadoutscroll.lua mods/SNMAS_LoadoutScroll/Scripts/main.lua
other "SNMAS_SkipStartup mock" tests/mock_skipstartup.lua
other "SNMAS_PetFix mock" tests/mock_petfix.lua
other "SNMAS_QuestTracker markers mock" tests/mock_questmarkers.lua
other "SNMAS_PlayerMarkers mock" tests/mock_playermarkers.lua
other "SNMASCommon widget mock" tests/mock_widgets.lua
other "SNMAS_ProfilerOverlay mock" tests/mock_profileroverlay.lua
other "SNMAS_Perf NPC route simulation mock" tests/mock_npcsim.lua
other "SNMAS_Native callback timing mock" tests/mock_callbacks.lua
other "SNMASCommon key watch mock" tests/mock_keywatch.lua

bash "$REPO/tests/game_arg.sh" || fail=1
bash "$REPO/tests/size.sh" || fail=1

exit $fail
