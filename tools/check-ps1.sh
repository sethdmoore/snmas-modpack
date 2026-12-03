#!/usr/bin/env bash
# Static checks for the Windows scripts, since PowerShell cannot run here. Flags what would make them look like
# malware or fail on Windows PowerShell 5.1: aliases, Invoke-Expression, encoded commands, web access,
# elevation, and syntax newer than 5.1.
set -uo pipefail
fail=0
flag() { echo "FAIL  $1: $2"; fail=1; }
for f in "$@"; do
    # Comment lines and the text inside quotes are skipped, so messages to the player cannot trip a check.
    code=$(grep -nv '^\s*#' "$f" | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")
    while IFS= read -r pattern; do
        label=${pattern%%|*}; regex=${pattern#*|}
        hits=$(grep -Pi -- "$regex" <<<"$code" | head -3)
        [ -n "$hits" ] && flag "$f" "$label: $hits"
    done <<'PATTERNS'
Invoke-Expression|\b(Invoke-Expression|iex)\b
encoded command|-enc(odedcommand)?\b|FromBase64String
web access|Invoke-WebRequest|Invoke-RestMethod|Net\.WebClient|DownloadString|DownloadFile|Start-BitsTransfer|https?://[^ "]*\.(exe|zip|ps1|dll)
elevation|-Verb\s+RunAs|RunAsAdministrator
alias|(^|[\s|;(:])(gci|ls|dir|cat|gc|sc|cp|copy|mv|rm|del|ri|ni|md|cd|sl|echo|select|where|foreach|%|\?|iwr|irm|sls|ft|fl|gp|gi|ii)\s+[-$"'\w./\\]
5.1 syntax|\?\?|\?\.|\s&&\s|\s\|\|\s|-AsHashtable|-AdditionalChildPath
PATTERNS
done
[ $fail -eq 0 ] && echo "ps1 checks: $# files ok"
exit $fail
