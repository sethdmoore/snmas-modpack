# Turns the quest limit pak that `make pak` built into a delta that holds no game bytes. The pak stores each
# asset uncompressed, so its data is the player's own game asset with a few bytes changed. The delta is the pak
# with those data regions zeroed (the template), plus a manifest saying where in the game's pak each region
# comes from, its sha256, and the few changed bytes. The installer puts the regions back from the player's own
# game pak, applies the edits, and checks the sha256 of the result.
# Usage: quest_delta.py <game pak> <mod pak> <out dir> <repak>
import hashlib
import mmap
import subprocess
import sys

game_pak, mod_pak, out_dir, repak = sys.argv[1:5]
ASSETS = [
    "SNM2020/Content/Moz/Journal/QuestLog/QuestLogSlot.uasset",
    "SNM2020/Content/Moz/Journal/QuestLog/QuestLogSlot.uexp",
    "SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent.uasset",
    "SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent.uexp",
]


def get(pak, asset):
    return subprocess.run([repak, "get", pak, asset], check=True, capture_output=True).stdout


mod = open(mod_pak, "rb").read()
template = bytearray(mod)
lines = ["version 1", "output SNMAS_QuestLimit_P.pak", f"outsize {len(mod)}",
         f"outsha256 {hashlib.sha256(mod).hexdigest()}"]
edits = []
with open(game_pak, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as game:
    for asset in ASSETS:
        original, patched = get(game_pak, asset), get(mod_pak, asset)
        if len(original) != len(patched):
            sys.exit(f"{asset}: the patch changed the size")
        game_at = game.find(original)
        mod_at = mod.find(patched)
        if game_at < 0 or mod_at < 0 or mod.find(patched, mod_at + 1) >= 0:
            sys.exit(f"{asset}: cannot place the data once in both paks")
        lines.append(f"source {game_at} {len(original)} {hashlib.sha256(original).hexdigest()} {mod_at}")
        template[mod_at:mod_at + len(patched)] = bytes(len(patched))
        i = 0
        while i < len(patched):
            if patched[i] == original[i]:
                i += 1
                continue
            j = i
            while j < len(patched) and patched[j] != original[j]:
                j += 1
            edits.append(f"edit {mod_at + i} {patched[i:j].hex()}")
            i = j
lines += edits
open(f"{out_dir}/SNMAS_QuestLimit_P.manifest", "w", newline="\n").write("\n".join(lines) + "\n")
open(f"{out_dir}/SNMAS_QuestLimit_P.template", "wb").write(template)
print(f"delta: {len(ASSETS)} sources, {len(edits)} edits, template {len(template)} bytes")
