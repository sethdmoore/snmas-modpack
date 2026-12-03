"""Zeroes the fields lld derives from a hash of its input: the PE timestamp, the debug directory
timestamps, the repro hash and the CodeView GUID. Those change with the checkout path, nothing else does."""
import struct
import sys

path = sys.argv[1]
b = bytearray(open(path, "rb").read())
pe = struct.unpack_from("<I", b, 0x3C)[0]
assert b[pe:pe + 4] == b"PE\0\0"
struct.pack_into("<I", b, pe + 8, 0)
nsec = struct.unpack_from("<H", b, pe + 6)[0]
optsz = struct.unpack_from("<H", b, pe + 20)[0]
opt = pe + 24
assert struct.unpack_from("<H", b, opt)[0] == 0x20B
struct.pack_into("<I", b, opt + 64, 0)  # checksum
dbg_rva, dbg_size = struct.unpack_from("<II", b, opt + 112 + 6 * 8)
secs = []
for i in range(nsec):
    s = opt + optsz + i * 40
    vsize, va, rawsize, rawptr = struct.unpack_from("<IIII", b, s + 8)
    secs.append((va, max(vsize, rawsize), rawptr))


def to_off(rva):
    for va, size, ptr in secs:
        if va <= rva < va + size:
            return rva - va + ptr
    raise SystemExit("rva not in a section")


if dbg_rva:
    base = to_off(dbg_rva)
    for i in range(dbg_size // 28):
        e = base + i * 28
        struct.pack_into("<I", b, e + 4, 0)
        typ, size, _, ptr = struct.unpack_from("<IIII", b, e + 12)
        if typ == 0x10:
            b[ptr:ptr + size] = bytes(size)
        elif typ == 2:
            b[ptr + 4:ptr + 20] = bytes(16)
open(path, "wb").write(b)
