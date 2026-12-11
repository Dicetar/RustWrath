"""Named field access for Elden Ring params, from WitchyBND's Paramdex definitions.

    rows = paramdef.Table("BulletParam")
    rows.get(10700000)["sfxId_Bullet"]

Reads `<ER_FILES>/regulation-bin/<name>.param` (the donor's unpacked regulation) and the field
layout from `<ER_PARAMDEX>/Defs/<name>.xml`. Only the scalar and bitfield types are decoded;
strings and dummy padding are skipped.
"""
import os
import re
import struct
import xml.etree.ElementTree as ET
from pathlib import Path

ER_FILES = Path(os.environ.get("ER_FILES", r"D:/Projects/wow/reference/elden-ring-combat-rewrite-reference/er-files"))
PARAMDEX = Path(os.environ.get("ER_PARAMDEX", r"D:/Projects/wow/reference/er-unpack-tools/witchy/Assets/Paramdex/ER"))

SIZES = {"s8": 1, "u8": 1, "s16": 2, "u16": 2, "s32": 4, "u32": 4, "f32": 4, "f64": 8, "angle32": 4,
         "b32": 4, "dummy8": 1, "fixstr": 1, "fixstrW": 2}
FORMATS = {"s8": "b", "u8": "B", "s16": "h", "u16": "H", "s32": "i", "u32": "I", "f32": "f",
           "f64": "d", "angle32": "f", "b32": "i"}
DEF = re.compile(r"^(\w+)\s+(\w+)(?:\s*:\s*(\d+))?(?:\s*\[(\d+)\])?")


def layout(name):
    """[(field name, type, byte offset, bit offset or None, bits)] in row order."""
    root = ET.parse(PARAMDEX / "Defs" / f"{name}.xml").getroot()
    out = []
    off = 0
    bit_type, bit_used = None, 0
    for field in root.iter("Field"):
        # The regulation is the current patch: a field removed in any version is gone.
        if field.get("RemovedVersion"):
            continue
        m = DEF.match(field.get("Def").strip())
        if not m:
            continue
        typ, fname, bits, count = m.group(1), m.group(2), m.group(3), m.group(4)
        size = SIZES[typ]
        if bits is not None:
            bits = int(bits)
            if typ == "dummy8":
                typ = "u8"  # padding bits share the byte of the flags before them
            if bit_type == typ and bit_used + bits <= size * 8:
                out.append((fname, typ, off - size, bit_used, bits))
                bit_used += bits
                continue
            out.append((fname, typ, off, 0, bits))
            off += size
            bit_type, bit_used = typ, bits
            continue
        bit_type, bit_used = None, 0
        n = int(count) if count else 1
        out.append((fname, typ, off, None, n))
        off += size * n
    return out, off


class Table:
    def __init__(self, name, file=None):
        """`name` is the definition (`BulletParam`), `file` the param file's stem when it differs
        (`Bullet`, `BehaviorParam_PC`)."""
        self.fields, self.size = layout(name)
        d = (ER_FILES / "regulation-bin" / f"{file or name}.param").read_bytes()
        count, = struct.unpack_from("<H", d, 0x0A)
        self.rows = {}
        for i in range(count):
            rid, _pad, off, _name = struct.unpack_from("<iiqq", d, 0x40 + i * 24)
            self.rows[rid] = d[off:off + self.size]

    def get(self, rid):
        raw = self.rows.get(rid)
        if raw is None:
            return None
        out = {}
        for fname, typ, off, bit, n in self.fields:
            if typ in ("dummy8", "fixstr", "fixstrW"):
                continue
            if bit is not None:
                (word,) = struct.unpack_from("<" + FORMATS.get(typ, "B").upper().replace("F", "I"), raw, off) \
                    if typ != "u8" else (raw[off],)
                out[fname] = (word >> bit) & ((1 << n) - 1)
            elif n == 1:
                (out[fname],) = struct.unpack_from("<" + FORMATS[typ], raw, off)
            else:
                out[fname] = list(struct.unpack_from("<%d%s" % (n, FORMATS[typ]), raw, off))
        return out

    def __contains__(self, rid):
        return rid in self.rows
