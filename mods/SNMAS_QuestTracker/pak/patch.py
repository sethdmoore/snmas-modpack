# Raises the quest tracking limit in cooked Blueprint bytecode. Each entry is an EX_IntConst (0x1D) whose
# int32 operand is 3, found in game build 1.10.2.1. The original bytes are checked first, so a game update
# that moves the bytecode stops the build instead of corrupting the asset.
import struct
import sys

PATCHES = [
    # QuestLogSlot track checkbox: Less_IntInt(GetTrackedCount, 3)
    ("SNM2020/Content/Moz/Journal/QuestLog/QuestLogSlot.uexp", 6026),
    # C_PlayerComponent.SetTrackedQuest: Length(TrackedQuests) < 3
    ("SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent.uexp", 332710),
    # C_PlayerComponent.Start Quest: Length(TrackedQuests) >= 3, skips auto-tracking a new quest
    ("SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent.uexp", 174772),
    # C_PlayerComponent.Advance Quest: the same auto-tracking check
    ("SNM2020/Content/Blueprints/PlayerComponents/C_PlayerComponent.uexp", 182908),
]

stage, limit = sys.argv[1], int(sys.argv[2])
if not 3 < limit < 2**31:
    sys.exit(f"limit {limit} out of range")
files = {}
for rel, off in PATCHES:
    data = files.setdefault(rel, bytearray(open(f"{stage}/{rel}", "rb").read()))
    if data[off] != 0x1D or struct.unpack_from("<i", data, off + 1)[0] != 3:
        sys.exit(f"{rel} @{off}: expected EX_IntConst 3, found {data[off:off + 5].hex()}. Game build changed?")
    struct.pack_into("<i", data, off + 1, limit)
    print(f"patched {rel} @{off}: 3 -> {limit}")
for rel, data in files.items():
    open(f"{stage}/{rel}", "wb").write(data)
