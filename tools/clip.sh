#!/usr/bin/env bash
# Records the game window for a README demo clip, then encodes an mp4 and an animated WebP.
# Usage: tools/clip.sh <name> <seconds>              record seconds+1, drop the first second, encode
#        tools/clip.sh --encode <name> <raw> [secs]  encode an existing raw file, first secs seconds if given
# Env: WIDTH (mp4, default 1280), WEBP_WIDTH (default 960), FPS (default 30), CRF (default 30), WEBP_Q (default 55).
# The window is captured through the desktop portal with the saved restore token, so no picker shows.
set -euo pipefail
BASE=$HOME/.cache/snmas-mods/clips
RAW=$BASE/raw
TOKEN=$BASE/portal-token
OUT=$(dirname "$0")/../docs/clips
WIDTH=${WIDTH:-1280}
WEBP_WIDTH=${WEBP_WIDTH:-960}
FPS=${FPS:-30}
CRF=${CRF:-30}
WEBP_Q=${WEBP_Q:-55}
mkdir -p "$RAW" "$OUT"

# encode <name> <src> <skip seconds> <length seconds or empty>
encode() {
    local name=$1 src=$2 skip=$3 len=$4
    local cut=(-ss "$skip")
    [ -n "$len" ] && cut+=(-t "$len")
    ffmpeg -v error -y "${cut[@]}" -i "$src" -an -vf "fps=$FPS,scale=$WIDTH:-2:flags=lanczos" \
        -c:v libx264 -preset slow -crf "$CRF" -pix_fmt yuv420p -movflags +faststart "$OUT/$name.mp4"
    ffmpeg -v error -y "${cut[@]}" -i "$src" -an -vf "fps=$FPS,scale=$WEBP_WIDTH:-2:flags=lanczos" \
        -c:v libwebp_anim -quality "$WEBP_Q" -loop 0 "$OUT/$name.webp"
    ls -l "$OUT/$name.mp4" "$OUT/$name.webp" | awk '{printf "%8.0f KB  %s\n", $5/1024, $9}'
}

if [ "${1:-}" = "--encode" ]; then
    [ $# -ge 3 ] || { echo "usage: $0 --encode <name> <raw.mp4> [seconds]" >&2; exit 2; }
    encode "$2" "$3" 0 "${4:-}"
    exit 0
fi

[ $# -eq 2 ] || { echo "usage: $0 <name> <seconds>" >&2; exit 2; }
NAME=$1
SECS=$2
[ -f "$TOKEN" ] || { echo "no portal token at $TOKEN" >&2; exit 2; }
RAWFILE=$RAW/$NAME-$(date +%H%M%S).mp4

gpu-screen-recorder -w portal -restore-portal-session yes -portal-session-token-filepath "$TOKEN" \
    -f 60 -k h264 -c mp4 -cursor no -o "$RAWFILE" &
PID=$!
sleep $((SECS + 1))
kill -INT "$PID"
wait "$PID" || true
[ -s "$RAWFILE" ] || { echo "recording failed, no $RAWFILE" >&2; exit 1; }
echo "raw: $RAWFILE"
encode "$NAME" "$RAWFILE" 1 "$SECS"
