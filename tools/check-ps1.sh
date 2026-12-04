#!/usr/bin/env bash
# Static checks for the Windows scripts, since PowerShell cannot run here. Flags what would make them look like
# malware or fail on Windows PowerShell 5.1: aliases, Invoke-Expression, encoded commands, web access,
# elevation, syntax newer than 5.1, and unbalanced brackets.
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
    bal=$(python3 -I - "$f" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8-sig").read()
tok = re.compile(r"<#.*?#>|@\"\n.*?\n\"@|@'\n.*?\n'@|\"(?:`.|[^\"`])*\"|'[^']*'|#[^\n]*", re.S)
t = tok.sub(lambda m: "\n" * m.group().count("\n"), t)
pairs = {")": "(", "}": "{", "]": "["}
stack = []
line = 1
for ch in t:
    if ch == "\n": line += 1
    elif ch in "({[": stack.append((ch, line))
    elif ch in pairs:
        if not stack or stack[-1][0] != pairs[ch]:
            print(f"unbalanced {ch} on line {line}"); sys.exit()
        stack.pop()
if stack: print(f"unclosed {stack[-1][0]} from line {stack[-1][1]}")
PY
)
    [ -n "$bal" ] && flag "$f" "brackets: $bal"
done
[ $fail -eq 0 ] && echo "ps1 checks: $# files ok"
exit $fail
