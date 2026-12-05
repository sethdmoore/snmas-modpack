#!/usr/bin/env bash
# Reproducible build of SNMAS_Native/dlls/main.dll with zig as a mingw cross compiler. No sudo, no MSVC,
# no SDK license. The same source and the same zig version give the same bytes at any checkout path.
# Writes SNMAS_Native/dlls/SHA256SUMS.
set -euo pipefail
ZIG_PINNED=0.17.1
cd "$(dirname "$0")"
ROOT=$PWD

have=$(zig version)
if [ "$have" != "$ZIG_PINNED" ] && [ "${ZIG_ALLOW_ANY:-}" != 1 ]; then
    echo "zig $have found, this build is pinned to $ZIG_PINNED (ZIG_ALLOW_ANY=1 overrides, hashes will differ)" >&2
    exit 1
fi

OUT=SNMAS_Native/dlls
rm -rf "$OUT"
mkdir -p "$OUT" "$HOME/.cache/snmas-mods/trash"

# C stays the default until the Zig DLL passes in game.
LANG_SEL=${NATIVE_LANG:-c}
case "$LANG_SEL" in
c)
    # -g0 keeps debug info out. The prefix map covers anything that still names the checkout. The source list is fixed, not a glob.
    SOURCES=(SNMAS_Native/src/main.c SNMAS_Native/src/profiler.c SNMAS_Native/src/bridge.c SNMAS_Native/src/loops.c SNMAS_Native/src/keys.c SNMAS_Native/src/perfstep.c SNMAS_Native/src/pulse.c SNMAS_Native/src/update.c)
    zig cc -target x86_64-windows-gnu -O2 -g0 -shared -Wall -Wextra -Werror=date-time -fms-extensions \
        -ffile-prefix-map="$ROOT"=. -fno-ident \
        -o "$OUT/main.dll" "${SOURCES[@]}" -lwinhttp
    ;;
zig)
    # ReleaseSafe keeps bounds, overflow and null checks. The cache lives under the output folder and goes after the build.
    zig build-lib -dynamic -target x86_64-windows-gnu -OReleaseSafe -fstrip --name main \
        -femit-bin="$OUT/main.dll" -fno-emit-implib --cache-dir "$OUT/.zig-cache" \
        -lwinhttp SNMAS_Native/zig/main.zig
    mv "$OUT/.zig-cache" "$HOME/.cache/snmas-mods/trash/zig-cache-$$" 2>/dev/null || true
    ;;
*)
    echo "NATIVE_LANG must be zig or c" >&2
    exit 1
    ;;
esac
rm -f "$OUT"/main.lib "$OUT"/main.pdb
# lld fills timestamps and a build id from a hash that varies with the checkout path.
python3 -I normalize_pe.py "$OUT/main.dll"

(cd "$OUT" && sha256sum main.dll > SHA256SUMS && cat SHA256SUMS)
