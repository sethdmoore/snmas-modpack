#!/usr/bin/env bash
# Prints the SNMAS_Native profile windows that UE4SS.log gained since a byte offset.
# Usage: tools/prof-window.sh mark            prints the current log size
#        tools/prof-window.sh since <offset>  prints the prof lines written after it
set -euo pipefail
[ -f "$(dirname "$0")/local.env" ] && . "$(dirname "$0")/local.env"
LOG=${SNMAS_GAME_DIR:?set SNMAS_GAME_DIR}/SNM2020/Binaries/Win64/ue4ss/UE4SS.log
case ${1:-} in
mark) wc -c < "$LOG" ;;
since) tail -c +"$2" "$LOG" | grep -a 'SNMAS_Native\] prof' | tr -d '\r' ;;
*) sed -n 2,4p "$0" >&2; exit 2 ;;
esac
