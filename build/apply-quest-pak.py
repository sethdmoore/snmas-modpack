#!/usr/bin/env python3
# Builds SNMAS_QuestLimit_P.pak from the player's own game pak and this delta. Linux and by-hand installs.
# Usage: apply-quest-pak.py <game folder that holds SNM2020/> [delta folder] [output folder]
# The delta folder defaults to this script's folder. The output folder defaults to <game>/SNM2020/Content/Paks/~mods.
# Exit 0 on success, 1 if the game files are not the ones the delta was made for (QuestTracker then keeps 3 quests).
import hashlib
import os
import sys

game = sys.argv[1]
here = sys.argv[2] if len(sys.argv) > 2 else os.path.dirname(os.path.abspath(__file__))
game_pak = os.path.join(game, "SNM2020", "Content", "Paks", "SNM2020-WindowsNoEditor.pak")
out_dir = sys.argv[3] if len(sys.argv) > 3 else os.path.join(os.path.dirname(game_pak), "~mods")


def fail(text):
    print(f"Quest limit pak not installed: {text}. QuestTracker keeps working with 3 quests.", file=sys.stderr)
    sys.exit(1)


sources, edits, info = [], [], {}
for line in open(os.path.join(here, "SNMAS_QuestLimit_P.manifest")):
    w = line.split()
    if not w:
        continue
    if w[0] == "source":
        sources.append((int(w[1]), int(w[2]), w[3], int(w[4])))
    elif w[0] == "edit":
        edits.append((int(w[1]), bytes.fromhex(w[2])))
    else:
        info[w[0]] = w[1]
out = bytearray(open(os.path.join(here, "SNMAS_QuestLimit_P.template"), "rb").read())
if len(out) != int(info["outsize"]):
    fail("the delta is damaged")
try:
    with open(game_pak, "rb") as f:
        for game_at, size, sha, out_at in sources:
            f.seek(game_at)
            data = f.read(size)
            if hashlib.sha256(data).hexdigest() != sha:
                fail("the game was updated, so its files no longer match the delta")
            out[out_at:out_at + size] = data
except OSError as e:
    fail(f"cannot read the game pak ({e})")
for at, data in edits:
    out[at:at + len(data)] = data
if hashlib.sha256(out).hexdigest() != info["outsha256"]:
    fail("the result does not match the expected checksum")
os.makedirs(out_dir, exist_ok=True)
target = os.path.join(out_dir, info["output"])
open(target, "wb").write(out)
print(f"wrote {target}")
