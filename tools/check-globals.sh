#!/usr/bin/env bash
# Fails when a mod file reads or writes a global that is neither Lua standard nor a UE4SS global. A local left
# behind when code moves to another file shows up here as a nil global, which luac -p does not catch.
set -euo pipefail
LUAC=${LUAC:-luac5.4}
cd "$(dirname "$0")/.."
allowed='^(_G|_ENV|_VERSION|arg|assert|collectgarbage|debug|dofile|error|getmetatable|io|ipairs|load|loadfile|math|next|os|pairs|pcall|print|rawequal|rawget|rawlen|rawset|require|select|setmetatable|string|table|tonumber|tostring|type|utf8|xpcall|package|coroutine'
allowed+='|StaticFindObject|StaticConstructObject|FindAllOf|FindFirstOf|FindObject|LoadAsset|FText|FName|ModRef|Key|ModifierKey|PropertyTypes'
allowed+='|ExecuteInGameThread|ExecuteInGameThreadWithDelay|ExecuteInGameThreadAfterFrames|ExecuteWithDelay|CancelDelayedAction'
allowed+='|LoopInGameThreadWithDelay|LoopInGameThreadAfterFrames|NotifyOnNewObject|RegisterHook|RegisterKeyBind'
allowed+='|RegisterLoadMapPreHook|RegisterLoadMapPostHook|IterateGameDirectories'
allowed+='|SNMAS_Now|SNMAS_IsProfiling|SNMAS_SetProfiling|SNMAS_ProfilerStats|SNMAS_ReportLoop|SNMAS_KeyWatch|SNMAS_KeyUnwatch|SNMAS_KeyForce|SNMAS_PulseAdd|SNMAS_PulseClear|SNMAS_ModName|SNMAS_OnKey'
allowed+='|SNMAS_PerfReady|SNMAS_PerfProbeTick|SNMAS_PerfProbeState|SNMAS_PerfCalibrate|SNMAS_PerfConfig|SNMAS_PerfRule|SNMAS_PerfReset|SNMAS_PerfAdd'
allowed+='|SNMAS_PerfForget|SNMAS_PerfFree|SNMAS_PerfSet|SNMAS_PerfPause|SNMAS_PerfPawn|SNMAS_PerfPlayers|SNMAS_PerfDrain'
allowed+='|SNMAS_PerfRendered|SNMAS_PerfStats)$'
fail=0
while IFS= read -r f; do
    case $(head -n 1 "$f") in *Generated*) continue ;; esac
    bad=$("$LUAC" -o /dev/null -l -l "$f" | grep -E '(GET|SET)TABUP.*; _ENV "' | sed -E 's/.*; _ENV "([^"]*)".*/\1/' | sort -u | grep -vE "$allowed" || true)
    if [ -n "$bad" ]; then echo "$f: unexpected globals: $(echo $bad)"; fail=1; fi
done < <(find mods tools -name "*.lua" -not -path "*/pak/build/*")
[ "$fail" = 0 ] && echo "lint: no stray globals"
exit $fail
