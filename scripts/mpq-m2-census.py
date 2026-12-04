#!/usr/bin/env python3
"""Census M2 versions and external .skin companions across the 3.3.5a profiles.

Read-only. Pure stdlib (zlib/bz2), so it runs without Cargo, StormLib or the game client.
It opens the archives named by a profile manifest, resolves each internal path with later
entries winning (the same rule as crates/benilla-profile), and reads only the bytes it needs:
the M2 header for the version word and the first sector of a sibling .skin.

    scripts/mpq-m2-census.py --data "D:/.../Data" \
        --base-manifest docs/profiles/base.mpqlist \
        --hd-manifest docs/profiles/wm-hd.mpqlist --json census.json

The archive format is the V1/V2 read-only envelope the Rust reader documents
(crates/benilla-mpq): encrypted hash/block tables, stored or sectored files, zlib or bzip2
sectors. Anything outside that is reported as an unsupported branch, not guessed.
"""

import argparse
import bz2
import json
import os
import struct
import sys
import zlib

SIGNATURE = 0x1A51504D  # MPQ\x1A
USERDATA_SIGNATURE = 0x1B51504D  # MPQ\x1B

FLAG_IMPLODE = 0x00000100
FLAG_COMPRESS = 0x00000200
FLAG_ENCRYPTED = 0x00010000
FLAG_SINGLE_UNIT = 0x01000000
FLAG_DELETE_MARKER = 0x02000000
FLAG_EXISTS = 0x80000000

HASH_EMPTY = 0xFFFFFFFF
HASH_DELETED = 0xFFFFFFFE


def _build_encryption_table():
    table = [0] * 0x500
    seed = 0x00100001
    for i1 in range(0x100):
        for i2 in range(5):
            idx = i1 + i2 * 0x100
            seed = (seed * 125 + 3) % 0x2AAAAB
            t1 = (seed & 0xFFFF) << 16
            seed = (seed * 125 + 3) % 0x2AAAAB
            table[idx] = (t1 | (seed & 0xFFFF)) & 0xFFFFFFFF
    return table


TABLE = _build_encryption_table()


def hash_string(name, kind):
    """Storm string hash: '/' reads as backslash, only ASCII a-z uppercase."""
    seed1 = 0x7FED7FED
    seed2 = 0xEEEEEEEE
    for ch in name.encode("latin-1", "replace"):
        if ch == 0x2F:
            ch = 0x5C
        elif 0x61 <= ch <= 0x7A:
            ch -= 0x20
        seed1 = (TABLE[(kind + ch) & 0xFFFF] ^ ((seed1 + seed2) & 0xFFFFFFFF)) & 0xFFFFFFFF
        seed2 = (ch + seed1 + seed2 + ((seed2 << 5) & 0xFFFFFFFF) + 3) & 0xFFFFFFFF
    return seed1


def decrypt_words(words, key):
    if key == 0:
        return list(words)
    out = []
    seed = 0xEEEEEEEE
    for value in words:
        seed = (seed + TABLE[0x400 + (key & 0xFF)]) & 0xFFFFFFFF
        plain = value ^ ((key + seed) & 0xFFFFFFFF)
        key = ((((((~key) & 0xFFFFFFFF) << 0x15) & 0xFFFFFFFF) + 0x11111111) & 0xFFFFFFFF) | (key >> 0x0B)
        out.append(plain)
        seed = (plain + seed + ((seed << 5) & 0xFFFFFFFF) + 3) & 0xFFFFFFFF
    return out


def decompress_sector(method, data, expected, label):
    if method == 0x12:  # zlib|bzip2 is LZMA in MPQ, not two stacked codecs
        raise ValueError("%s: LZMA compression is outside the reader envelope" % label)
    if method & 0x01:
        raise ValueError("%s: huffman compression is outside the reader envelope" % label)
    if method & 0x08:
        raise ValueError("%s: PKWARE implode is outside the reader envelope" % label)
    if method & 0x20:
        raise ValueError("%s: sparse compression is outside the reader envelope" % label)
    if method & 0xC0:
        raise ValueError("%s: ADPCM audio is outside the reader envelope" % label)
    if method & 0x02:  # zlib
        try:
            out = zlib.decompress(data)
        except zlib.error as exc:
            raise ValueError("%s: zlib: %s" % (label, exc))
        return out[:expected]
    if method & 0x10:  # bzip2
        try:
            out = bz2.decompress(data)
        except OSError as exc:
            raise ValueError("%s: bzip2: %s" % (label, exc))
        return out[:expected]
    raise ValueError("%s: unknown compression mask 0x%02X" % (label, method))


class MPQ:
    """A read-only MPQ V1/V2 archive: resolves and reads files, never writes."""

    def __init__(self, path):
        self.path = path
        self.file = open(path, "rb")
        self.file_len = os.path.getsize(path)
        self.archive_offset = self._find_header()
        header = self._read_at(self.archive_offset, 32)
        if len(header) != 32:
            raise ValueError("%s: truncated MPQ header" % path)
        self.header_size = struct.unpack_from("<I", header, 4)[0]
        self.format_version = struct.unpack_from("<H", header, 12)[0]
        shift = struct.unpack_from("<H", header, 14)[0]
        if shift > 23:
            raise ValueError("%s: block size shift %d exceeds the sanity cap" % (path, shift))
        self.sector_size = 512 << shift
        hash_pos = struct.unpack_from("<I", header, 16)[0]
        block_pos = struct.unpack_from("<I", header, 20)[0]
        hash_count = struct.unpack_from("<I", header, 24)[0]
        block_count = struct.unpack_from("<I", header, 28)[0]
        if self.header_size >= 44:
            v2 = self._read_at(self.archive_offset, 44)
            hash_hi, block_hi = struct.unpack_from("<HH", v2, 40)
            hash_pos |= hash_hi << 32
            block_pos |= block_hi << 32
        self.hash_table = self._read_hash_table(hash_pos, hash_count)
        self.block_table = self._read_block_table(block_pos, block_count)

    def _find_header(self):
        off = 0
        while off + 4 <= self.file_len:
            self.file.seek(off)
            sig = self.file.read(4)
            if len(sig) < 4:
                break
            value = struct.unpack("<I", sig)[0]
            if value == SIGNATURE:
                return off
            if value == USERDATA_SIGNATURE:
                rest = self.file.read(8)
                if len(rest) < 8:
                    break
                return off + struct.unpack_from("<I", rest, 4)[0]
            off += 512
        raise ValueError("%s: not an MPQ archive (no header signature found)" % self.path)

    def _read_at(self, pos, size):
        self.file.seek(pos)
        return self.file.read(size)

    def _read_hash_table(self, pos, count):
        if count == 0:
            return []
        raw = self._read_at(self.archive_offset + pos, count * 16)
        if len(raw) < count * 16:
            raise ValueError("%s: hash table truncated" % self.path)
        words = list(struct.unpack("<%dI" % (count * 4), raw))
        words = decrypt_words(words, hash_string("(hash table)", 0x300))
        return [tuple(words[i * 4 : i * 4 + 4]) for i in range(count)]

    def _read_block_table(self, pos, count):
        if count == 0:
            return []
        raw = self._read_at(self.archive_offset + pos, count * 16)
        if len(raw) < count * 16:
            raise ValueError("%s: block table truncated" % self.path)
        words = list(struct.unpack("<%dI" % (count * 4), raw))
        words = decrypt_words(words, hash_string("(block table)", 0x300))
        return [tuple(words[i * 4 : i * 4 + 4]) for i in range(count)]

    def find_block_hashed(self, table_offset, want_a, want_b):
        if not self.hash_table:
            return None
        mask = len(self.hash_table) - 1
        start = table_offset & mask
        for step in range(len(self.hash_table)):
            entry = self.hash_table[(start + step) & mask]
            block_index = entry[3]
            if block_index == HASH_EMPTY:
                return None
            if block_index == HASH_DELETED:
                continue
            if entry[0] == want_a and entry[1] == want_b:
                if block_index >= len(self.block_table):
                    return None
                return self.block_table[block_index]
        return None

    def find_block(self, name):
        return self.find_block_hashed(
            hash_string(name, 0x000), hash_string(name, 0x100), hash_string(name, 0x200)
        )

    def contains(self, name):
        return self.find_block(name) is not None

    def is_delete_marker(self, name):
        block = self.find_block(name)
        return block is not None and bool(block[3] & FLAG_DELETE_MARKER)

    def file_size(self, name):
        block = self.find_block(name)
        return None if block is None else block[2]

    def read(self, name, max_bytes=None):
        block = self.find_block(name)
        if block is None:
            raise KeyError(name)
        file_pos, compressed_size, file_size, flags = block
        if not (flags & FLAG_EXISTS):
            raise KeyError(name)
        if flags & FLAG_DELETE_MARKER:
            raise KeyError("%s (delete marker)" % name)
        if flags & FLAG_ENCRYPTED:
            raise ValueError("%s: encrypted file is outside the census reader envelope" % name)
        base = self.archive_offset + file_pos

        if flags & FLAG_SINGLE_UNIT:
            raw = self._read_at(base, compressed_size)
            if len(raw) < compressed_size:
                raise ValueError("%s: single-unit data truncated" % name)
            if compressed_size >= file_size:
                data = raw[:file_size]
            else:
                data = decompress_sector(raw[0], raw[1:], file_size, name)
            return data[:max_bytes] if max_bytes is not None else data

        compressed = bool(flags & (FLAG_COMPRESS | FLAG_IMPLODE))
        if not compressed:
            read_len = file_size if max_bytes is None else min(file_size, max_bytes)
            data = self._read_at(base, read_len)
            if len(data) < read_len:
                raise ValueError("%s: stored data truncated" % name)
            return data

        sector_count = (file_size + self.sector_size - 1) // self.sector_size
        otab_len = (sector_count + 1) * 4
        otab_raw = self._read_at(base, otab_len)
        if len(otab_raw) < otab_len:
            raise ValueError("%s: sector offset table truncated" % name)
        offsets = struct.unpack("<%dI" % (sector_count + 1), otab_raw)
        implode_only = bool(flags & FLAG_IMPLODE) and not bool(flags & FLAG_COMPRESS)
        out = bytearray()
        for i in range(sector_count):
            start, end = offsets[i], offsets[i + 1]
            if end < start:
                raise ValueError("%s: sector %d offsets reversed" % (name, i))
            want = min(self.sector_size, file_size - i * self.sector_size)
            raw = self._read_at(base + start, end - start)
            if len(raw) < end - start:
                raise ValueError("%s: sector %d truncated" % (name, i))
            if end - start >= want:
                out += raw[:want]
            elif implode_only:
                out += decompress_sector(0x08, raw, want, name)
            else:
                out += decompress_sector(raw[0], raw[1:], want, name)
            if max_bytes is not None and len(out) >= max_bytes:
                break
        return bytes(out[:max_bytes]) if max_bytes is not None else bytes(out)

    def close(self):
        self.file.close()


# The route M2s named by crates/benilla-world/src/route_assets.rs ROUTE_INPUTS, plus the
# CreatureModelData 49 human male from the 2026-10-26 checkpoint. Exact internal paths.
ROUTE_M2S = [
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\TREES\ELWYNNTREE01\ELWYNNPINE01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\TREES\ELWYNNTREEMID01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\TREES\ELWYNNTREECANOPY01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\CLIFFROCKS\ELWYNNCLIFFROCK01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\ELWYNNFENCES\ELWYNNSTONEFENCE.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\ELWYNNFENCES\ELWYNNWOODFENCE01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\LAMPPOST\LAMPPOST.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\DETAIL\ELWYNNVINEYARD\ELWYNNVINEYARD01.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\WATERBASIN\WATERBASIN.M2",
    r"WORLD\AZEROTH\ELWYNN\PASSIVEDOODADS\WATERFALL\ELWYNNTALLWATERFALL01.M2",
    r"WORLD\GENERIC\BUILDINGS\HUMANTENTLARGE\HUMANTENTLARGE.M2",
    r"Character\Human\Male\HumanMale.m2",
]

ROUTE_WMOS = [
    r"WORLD\WMO\AZEROTH\BUILDINGS\NSABBEY\NSABBEY.WMO",
    r"WORLD\WMO\AZEROTH\COLLIDABLE DOODADS\ELWYNN\ABBEYGATE02\ABBEYGATE02.WMO",
    r"WORLD\WMO\AZEROTH\COLLIDABLE DOODADS\ELWYNN\ABBEYGATE\ABBEYGATE01.WMO",
    r"WORLD\WMO\AZEROTH\COLLIDABLE DOODADS\ELWYNN\WIDEBRIDGE\ELWYNNWIDEBRIDGE.WMO",
]


def norm(name):
    return name.replace("/", "\\")


def manifest_entries(path):
    entries = []
    with open(path, "r", encoding="utf-8") as handle:
        for raw in handle:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            origin, name = line.split(None, 1)
            if origin not in ("stock", "wm"):
                raise ValueError("%s: unknown origin %r" % (path, origin))
            entries.append((origin, norm(name.strip())))
    if not entries:
        raise ValueError("%s: no archives listed" % path)
    return entries


def read_listfile(archive):
    try:
        raw = archive.read("(listfile)")
    except (KeyError, ValueError) as exc:
        return [], str(exc)
    names = []
    for chunk in raw.split(b"\x00"):
        for piece in chunk.replace(b";", b"\n").replace(b"\r", b"\n").split(b"\n"):
            text = piece.decode("latin-1").strip()
            if text:
                names.append(norm(text))
    return names, None


class Profile:
    def __init__(self, name, data_dir, manifest_path):
        self.name = name
        self.data_dir = data_dir
        self.entries = manifest_entries(manifest_path)
        self.archives = []
        self.winners = {}
        self.listfiles = {}
        self.coverage = {}
        self.problems = []
        all_names = {}
        for index, (origin, rel) in enumerate(self.entries):
            path = os.path.join(data_dir, rel.replace("/", os.sep))
            archive = MPQ(path)
            self.archives.append((origin, rel, archive))
            names, problem = read_listfile(archive)
            self.listfiles[rel] = len(names)
            if problem:
                self.problems.append("%s: %s" % (rel, problem))
            for internal in names:
                all_names[norm(internal).upper()] = norm(internal)
            named = {(norm(n).upper()) for n in names}
            occupied = sum(
                1
                for entry in archive.hash_table
                if entry[3] not in (HASH_EMPTY, HASH_DELETED)
            )
            self.coverage[rel] = {
                "block_entries": len(archive.block_table),
                "occupied_hash_slots": occupied,
                "listfile_names": len(names),
                "listfile_names_present": sum(
                    1 for key in named if archive.contains(key)
                ),
            }
        # Resolve the union of names across all listfiles, later archives winning, as
        # benilla-profile does. An archive that lacks a listfile can still win a name another
        # archive lists; a name only it holds without a listfile remains unknown and is
        # called out by the coverage table.
        for key, internal in all_names.items():
            table_offset = hash_string(internal, 0x000)
            name_a = hash_string(internal, 0x100)
            name_b = hash_string(internal, 0x200)
            for index, (origin, rel, archive) in enumerate(self.archives):
                if archive.find_block_hashed(table_offset, name_a, name_b) is not None:
                    self.winners[key] = (origin, rel, index, internal)

    def resolve(self, name):
        return self.winners.get(norm(name).upper())

    def read(self, name, max_bytes=None):
        winner = self.resolve(name)
        if winner is None:
            raise KeyError(name)
        return self.archives[winner[2]][2].read(name, max_bytes)

    def status(self, name):
        winner = self.resolve(name)
        if winner is None:
            return None
        archive = self.archives[winner[2]][2]
        block = archive.find_block(name)
        if block is None or not (block[3] & FLAG_EXISTS):
            return None
        if block[3] & FLAG_DELETE_MARKER:
            return {"tombstoned": True, "origin": winner[0], "archive": winner[1], "index": winner[2]}
        return {"origin": winner[0], "archive": winner[1], "index": winner[2]}

    def close(self):
        for _, _, archive in self.archives:
            archive.close()


def m2_header(raw):
    """(outer magic, version). A modern MD21 wrapper is unwrapped to its inner MD20 version."""
    magic = raw[0:4].decode("latin-1") if len(raw) >= 4 else ""
    if magic == "MD20":
        version = struct.unpack_from("<I", raw, 4)[0] if len(raw) >= 8 else None
    elif magic == "MD21" and len(raw) >= 16 and raw[8:12] == b"MD20":
        version = struct.unpack_from("<I", raw, 12)[0]
    else:
        version = None
    return magic, version


def skin_name_for(model):
    model = norm(model)
    directory, _, filename = model.rpartition("\\")
    stem = filename.rsplit(".", 1)[0]
    sibling = "%s00.skin" % stem
    return (directory + "\\" + sibling) if directory else sibling


def census_profile(profile):
    m2_names = sorted(
        internal
        for key, (_, _, _, internal) in profile.winners.items()
        if internal.lower().endswith(".m2")
    )
    skin_names = sorted(
        internal
        for key, (_, _, _, internal) in profile.winners.items()
        if internal.lower().endswith(".skin")
    )
    skin_by_stem = {}
    for name in skin_names:
        directory, _, filename = norm(name).rpartition("\\")
        stem = filename.rsplit(".", 1)[0].lower()
        skin_by_stem.setdefault((directory.lower(), stem), []).append(name)

    versions = {}
    models = []
    failures = []
    for name in m2_names:
        status = profile.status(name)
        if status is not None and status.get("tombstoned"):
            continue
        try:
            raw = profile.read(name, 16)
        except (KeyError, ValueError) as exc:
            failures.append({"path": name, "error": str(exc), "archive": status})
            continue
        magic, version = m2_header(raw)
        if version is not None:
            versions[str(version)] = versions.get(str(version), 0) + 1
        directory, _, filename = norm(name).rpartition("\\")
        stem = filename.rsplit(".", 1)[0].lower()
        siblings = skin_by_stem.get((directory.lower(), stem), [])
        skin00 = skin_name_for(name)
        skin_status = profile.status(skin00)
        skin_magic = None
        if skin_status is not None and not skin_status.get("tombstoned"):
            try:
                skin_magic = profile.read(skin00, 4).decode("latin-1")
            except (KeyError, ValueError) as exc:
                skin_magic = "error: %s" % exc
        models.append(
            {
                "path": name,
                "archive": status,
                "magic": magic,
                "version": version,
                "skin00": skin00,
                "skin00_status": skin_status,
                "skin00_magic": skin_magic,
                "skin_siblings": siblings,
            }
        )

    route = []
    for name in ROUTE_M2S:
        status = profile.status(name)
        entry = {"path": name, "archive": status}
        if status is not None and not status.get("tombstoned"):
            try:
                magic, version = m2_header(profile.read(name, 16))
                entry["magic"] = magic
                entry["version"] = version
            except (KeyError, ValueError) as exc:
                entry["error"] = str(exc)
            skin = skin_name_for(name)
            skin_status = profile.status(skin)
            entry["skin00"] = skin
            entry["skin00_status"] = skin_status
            if skin_status is not None and not skin_status.get("tombstoned"):
                try:
                    entry["skin00_magic"] = profile.read(skin, 4).decode("latin-1")
                except (KeyError, ValueError) as exc:
                    entry["skin00_magic"] = "error: %s" % exc
        route.append(entry)

    wmos = []
    for name in ROUTE_WMOS:
        status = profile.status(name)
        entry = {"path": name, "archive": status}
        if status is not None and not status.get("tombstoned"):
            try:
                entry["magic"] = profile.read(name, 4).decode("latin-1")
            except (KeyError, ValueError) as exc:
                entry["error"] = str(exc)
        wmos.append(entry)

    v264 = [m for m in models if m["version"] == 264]
    v264_with_skin = [m for m in v264 if m["skin00_status"] is not None and not m["skin00_status"].get("tombstoned")]
    return {
        "manifest_entries": len(profile.entries),
        "archives": [rel for _, rel, _ in profile.archives],
        "listfile_counts": profile.listfiles,
        "coverage": profile.coverage,
        "listfile_problems": profile.problems,
        "m2_count": len(models),
        "skin_count": len(skin_names),
        "version_histogram": versions,
        "max_version": max((m["version"] for m in models if m["version"] is not None), default=None),
        "v264_with_skin00": len(v264_with_skin),
        "v264_without_skin00": len(v264) - len(v264_with_skin),
        "v264_without_skin00_sample": [
            m["path"] for m in v264 if m["skin00_status"] is None
        ][:20],
        "read_failures": failures,
        "route_m2s": route,
        "route_wmos": wmos,
        "models": models,
    }


def self_test():
    """Hash vectors from crates/benilla-mpq/src/crypto.rs and the two M2 header shapes."""
    assert hash_string("(hash table)", 0x300) == 0xC3AF3770
    assert hash_string("(block table)", 0x300) == 0xEC83B3A3
    assert hash_string("file.txt", 0x000) == 0x3EA98D7A
    assert m2_header(b"MD20" + struct.pack("<I", 264)) == ("MD20", 264)
    assert m2_header(b"MD21" + struct.pack("<I", 8) + b"MD20" + struct.pack("<I", 274)) == ("MD21", 274)
    print("self-test: hash vectors and MD20/MD21 header parsing match the Rust reader")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", help="the install's Data directory")
    parser.add_argument("--self-test", action="store_true", help="check hash vectors and header parsing, no data needed")
    parser.add_argument("--base-manifest", default="docs/profiles/base.mpqlist", help="base profile manifest")
    parser.add_argument("--hd-manifest", default="docs/profiles/wm-hd.mpqlist", help="wm-hd profile manifest")
    parser.add_argument("--json", help="write the full census JSON here")
    parser.add_argument("--profile", choices=["base", "wm-hd", "both"], default="both")
    args = parser.parse_args()

    if args.self_test:
        self_test()
        return
    if not args.data:
        parser.error("--data is required unless --self-test is used")

    profiles = []
    if args.profile in ("base", "both"):
        profiles.append(("base", args.base_manifest))
    if args.profile in ("wm-hd", "both"):
        profiles.append(("wm-hd", args.hd_manifest))

    result = {"data": os.path.abspath(args.data), "profiles": {}}
    for name, manifest in profiles:
        print("reading %s (%s)" % (name, manifest), file=sys.stderr)
        profile = Profile(name, args.data, manifest)
        try:
            result["profiles"][name] = census_profile(profile)
        finally:
            profile.close()

    if args.json:
        with open(args.json, "w", encoding="utf-8") as handle:
            json.dump(result, handle, indent=2, sort_keys=True)
        print("wrote %s" % args.json, file=sys.stderr)

    for name, census in result["profiles"].items():
        print("\n== %s ==" % name)
        print("archives: %d; M2s: %d; .skin files: %d" % (
            census["manifest_entries"], census["m2_count"], census["skin_count"]))
        print("M2 versions: %s" % ", ".join(
            "%s x%d" % (v, n) for v, n in sorted(
                census["version_histogram"].items(), key=lambda kv: int(kv[0]))))
        print("v264 with 00.skin: %d / %d" % (
            census["v264_with_skin00"],
            census["v264_with_skin00"] + census["v264_without_skin00"]))
        for entry in census["route_m2s"]:
            status = entry.get("archive")
            where = "%s/%s" % (status["origin"], status["archive"]) if status else "MISSING"
            skin = entry.get("skin00_status")
            skin_where = "%s/%s" % (skin["origin"], skin["archive"]) if skin else "missing"
            print("  %s: v%s [%s] skin=%s" % (
                entry["path"], entry.get("version"), where, skin_where))


if __name__ == "__main__":
    main()
