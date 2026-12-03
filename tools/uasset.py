"""Reads the name map, imports and exports of a cooked UE 4.26 .uasset header.

Only what verify_names.py needs. Layouts follow FPackageFileSummary, FObjectImport and FObjectExport
serialization for file version 522 (UE 4.26).
"""
import struct

PKG_FILTER_EDITOR_ONLY = 0x80000000
EXPORT_SIZE = 104  # FObjectExport in 4.26: 4 indices, FName, flags, 2 int64, 3 bools, guid, flags, 2 bools, 5 int32
IMPORT_SIZE = 28   # FObjectImport in 4.26: 2 FNames, outer index, FName


class Reader:
    def __init__(self, data, pos=0):
        self.data, self.pos = data, pos

    def i32(self):
        v = struct.unpack_from("<i", self.data, self.pos)[0]
        self.pos += 4
        return v

    def u32(self):
        v = struct.unpack_from("<I", self.data, self.pos)[0]
        self.pos += 4
        return v

    def fstring(self):
        n = self.i32()
        if n == 0:
            return ""
        if n < 0:
            raw = self.data[self.pos:self.pos - n * 2]
            self.pos += -n * 2
            return raw.decode("utf-16-le").rstrip("\0")
        raw = self.data[self.pos:self.pos + n]
        self.pos += n
        return raw.decode("latin-1").rstrip("\0")


def fname(names, index, number):
    base = names[index] if 0 <= index < len(names) else f"<bad name {index}>"
    # FName numbers are stored plus one, so "VerticalBox_79" is base "VerticalBox" with number 80.
    return base if number == 0 else f"{base}_{number - 1}"


class Package:
    def __init__(self, data):
        r = Reader(data)
        if r.u32() != 0x9E2A83C1:
            raise ValueError("not a .uasset (bad tag)")
        legacy = r.i32()
        if legacy != -4:
            r.i32()  # LegacyUE3Version
        self.version = r.i32()
        r.i32()  # licensee version
        custom = r.i32()
        r.pos += custom * 20
        r.i32()  # TotalHeaderSize
        r.fstring()  # FolderName
        flags = r.u32()
        name_count, name_offset = r.i32(), r.i32()
        if not flags & PKG_FILTER_EDITOR_ONLY:
            r.fstring()  # LocalizationId
        r.i32(), r.i32()  # gatherable text data
        export_count, export_offset = r.i32(), r.i32()
        import_count, import_offset = r.i32(), r.i32()

        r.pos = name_offset
        self.names = []
        for _ in range(name_count):
            self.names.append(r.fstring())
            r.pos += 4  # case-preserving and non-case-preserving hashes

        self.imports = []
        for i in range(import_count):
            p = import_offset + i * IMPORT_SIZE
            cls = fname(self.names, *struct.unpack_from("<ii", data, p + 8))
            obj = fname(self.names, *struct.unpack_from("<ii", data, p + 20))
            self.imports.append((cls, obj))

        self.exports = []
        for i in range(export_count):
            p = export_offset + i * EXPORT_SIZE
            class_index = struct.unpack_from("<i", data, p)[0]
            obj = fname(self.names, *struct.unpack_from("<ii", data, p + 16))
            self.exports.append((obj, self.class_name(class_index)))

    def class_name(self, index):
        if index < 0 and -index - 1 < len(self.imports):
            return self.imports[-index - 1][1]
        if 0 < index <= len(self.exports):
            return self.exports[index - 1][0]
        return ""

    def export_names(self):
        return {name for name, _ in self.exports}
