#!/usr/bin/env python3
# Writes INSTALL.txt from build/INSTALL.template.txt and the "#@" step comments in linux/install.sh and linux/uninstall.sh.
# Usage: gen_install_txt.py <template> <install.sh> <uninstall.sh>   (text goes to stdout)
import re
import sys

template, install, uninstall = (open(p).read() for p in sys.argv[1:4])

steps = []
for line in install.splitlines():
    if line.startswith("#@+ "):
        steps[-1].append(line[4:])
    elif line.startswith("#@ "):
        steps.append([line[3:]])
sha = re.search(r"^UE4SS_SHA256=([0-9a-f]{64})$", install, re.M).group(1)
manual = ""
for n, parts in enumerate(steps, 1):
    manual += f"{n}. {parts[0]}\n" + "".join(f"   {p}\n" for p in parts[1:])
manual = manual.replace("@UE4SS_SHA256@", sha)

undo = "".join(f"- {line[4:]}\n" for line in uninstall.splitlines() if line.startswith("#@- "))
if not steps or not undo:
    sys.exit("no #@ steps found")
sys.stdout.write(template.replace("@MANUAL_STEPS@\n", manual).replace("@UNDO_STEPS@\n", undo))
