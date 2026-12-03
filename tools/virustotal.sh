#!/usr/bin/env bash
# Prints a file's sha256 and the VirusTotal link for it. Upload the file by hand on virustotal.com first,
# then open the link to read the report. Nothing is sent from here.
set -euo pipefail
FILE=${1:?usage: tools/virustotal.sh <file>}
[ -f "$FILE" ] || { echo "no such file: $FILE" >&2; exit 2; }
SUM=$(sha256sum < "$FILE" | cut -d' ' -f1)
echo "sha256: $SUM"
echo "report: https://www.virustotal.com/gui/file/$SUM"
