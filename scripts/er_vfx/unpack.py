"""Unpacks single files from Elden Ring's encrypted BHD5/BDT archives. Owner-run only.

Design: docs/superpowers/specs/2026-12-10-ash-of-war-effects-design.md.

UXM Selective Unpack does this for whole folders, from a GUI. This reads only the files the
Ash-of-War effect pipeline needs (the sfx banks and the Wwise sound banks), straight from the
archives, and writes them under ER_FILES (never into the game folder). The archive keys are not
in this repository: they are read at run time from the UXM executable the owner already has
(ER_UXM, default D:/Projects/wow/reference/er-unpack-tools/uxm/...), and the file names from its
dictionary.

    python scripts/er_vfx/unpack.py /sfx/sfxbnd_commoneffects.ffxbnd.dcx /enus/cs_main.bnk ...
    python scripts/er_vfx/unpack.py --list sfx      # names in the dictionary under /sfx

Requires pycryptodome (pip install pycryptodome) for AES.
"""
import os
import re
import struct
import sys
from pathlib import Path

UXM = Path(os.environ.get(
    "ER_UXM",
    r"D:/Projects/wow/reference/er-unpack-tools/uxm/UXM Selective Unpack 2.4.2.0",
))
GAME = Path(os.environ.get("ER_GAME_DIR", r"D:/SteamLibrary/steamapps/common/ELDEN RING/Game"))
OUT = Path(os.environ.get("ER_FILES", r"D:/Projects/wow/reference/elden-ring-combat-rewrite-reference/er-files"))

# Archive -> dictionary section. sd archives store paths without their "/sd" prefix; the
# dictionary lists them the same way (/enus/cs_main.bnk), and they unpack under sd/.
ARCHIVES = [
    ("Data0", ""), ("Data1", ""), ("Data2", ""), ("Data3", ""), ("DLC", ""),
    ("sd/sd", "sd"), ("sd/sd_dlc02", "sd"),
]


def _der_len(b, i):
    n = b[i]; i += 1
    if n < 0x80:
        return n, i
    k = n & 0x7F
    return int.from_bytes(b[i:i + k], "big"), i + k


def _der_int(b, i):
    assert b[i] == 2
    n, i = _der_len(b, i + 1)
    return int.from_bytes(b[i:i + n], "big"), i + n


def rsa_keys():
    """Every PKCS#1 RSA public key embedded in the UXM executable, as (n, e)."""
    import base64
    raw = (UXM / "UXM Selective Unpack.exe").read_bytes()
    # .NET string literals sit at both even and odd offsets: read both alignments.
    exe = raw.decode("utf-16-le", "ignore") + "\n" + raw[1:].decode("utf-16-le", "ignore")
    keys = []
    for m in re.finditer(r"-----BEGIN RSA PUBLIC KEY-----([A-Za-z0-9+/=\s]*?)-----END RSA PUBLIC KEY-----", exe):
        der = base64.b64decode(re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1)))
        assert der[0] == 0x30
        _, i = _der_len(der, 1)
        n, i = _der_int(der, i)
        e, i = _der_int(der, i)
        keys.append((n, e))
    return keys


def rsa_decrypt(data, key):
    n, e = key
    size = (n.bit_length() + 7) // 8
    out = bytearray()
    for i in range(0, len(data) - size + 1, size):
        c = int.from_bytes(data[i:i + size], "big")
        m = pow(c, e, n)
        if m >> (8 * (size - 1)):
            return b""  # not this archive's key
        out += m.to_bytes(size - 1, "big")
    return bytes(out)


def er_hash(path):
    h = 0
    for ch in path.lower().replace("\\", "/"):
        h = (h * 0x85 + ord(ch)) & 0xFFFFFFFFFFFFFFFF
    return h


class Archive:
    def __init__(self, stem, keys):
        self.bdt = GAME / f"{stem}.bdt"
        raw = (GAME / f"{stem}.bhd").read_bytes()
        bhd = None
        if raw[:4] == b"BHD5":
            bhd = raw
        else:
            for key in keys:
                head = rsa_decrypt(raw[:(key[0].bit_length() + 7) // 8], key)
                if head[:4] == b"BHD5":
                    bhd = rsa_decrypt(raw, key)
                    break
        if bhd is None:
            raise ValueError(f"no UXM key opens {stem}.bhd")
        self.files = {}
        buckets, bucket_off = struct.unpack_from("<ii", bhd, 0x10)
        for b in range(buckets):
            count, off = struct.unpack_from("<ii", bhd, bucket_off + b * 8)
            for f in range(count):
                h, padded, unpadded, offset, _sha, aes = struct.unpack_from("<QiiqqQ", bhd, off + f * 40)
                ranges = []
                key = None
                if aes:
                    key = bhd[aes:aes + 16]
                    rc, = struct.unpack_from("<i", bhd, aes + 16)
                    for r in range(rc):
                        s, e = struct.unpack_from("<qq", bhd, aes + 20 + r * 16)
                        if s != -1:
                            ranges.append((s, e))
                self.files[h] = (offset, padded, unpadded, key, ranges)

    def read(self, h):
        offset, padded, unpadded, key, ranges = self.files[h]
        with open(self.bdt, "rb") as f:
            f.seek(offset)
            data = bytearray(f.read(padded))
        if key:
            from Crypto.Cipher import AES
            aes = AES.new(key, AES.MODE_ECB)
            for s, e in ranges:
                data[s:e] = aes.decrypt(bytes(data[s:e]))
        return bytes(data[:unpadded or padded])


def dictionary():
    return [l.strip() for l in (UXM / "res" / "EldenRingDictionary.txt").read_text(encoding="utf-8").splitlines()
            if l.startswith("/")]


_archives = None


def archives():
    global _archives
    if _archives is None:
        keys = rsa_keys()
        _archives = [(Archive(stem, keys), prefix) for stem, prefix in ARCHIVES]
    return _archives


def read(path):
    """The bytes of one game file by its dictionary path (/sfx/..., /enus/... for sd)."""
    h = er_hash(path)
    for archive, _prefix in archives():
        if h in archive.files:
            return archive.read(h)
    raise KeyError(path)


def unpack(path, out=OUT):
    """Writes one file under `out` (sd files under out/sd) unless it is there already."""
    h = er_hash(path)
    for archive, prefix in archives():
        if h in archive.files:
            target = out / prefix / path.lstrip("/") if prefix else out / path.lstrip("/")
            if not target.exists():
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.read(h))
            return target
    raise KeyError(path)


def main(argv):
    if argv[:1] == ["--list"]:
        want = "/" + argv[1].strip("/") if len(argv) > 1 else "/"
        for name in dictionary():
            if name.startswith(want):
                print(name)
        return
    for path in argv:
        print(unpack(path))


if __name__ == "__main__":
    main(sys.argv[1:])
