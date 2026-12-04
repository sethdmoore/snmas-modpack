#!/usr/bin/env bash
# Runs the zig tests of the native module on Linux. Files that call Win32 are covered by the build, not by tests.
# Optional: SNMAS_EXE (game exe path) and SNMAS_THUNK_RVA (hex RVA of the GetFrameCount exec thunk) add the exe scan.
set -euo pipefail
cd "$(dirname "$0")/SNMAS_Native/zig"
for f in mem scan cfg log; do
    echo "== $f"
    zig test "$f.zig" --cache-dir "$HOME/.cache/snmas-mods/zig-test-cache"
done
