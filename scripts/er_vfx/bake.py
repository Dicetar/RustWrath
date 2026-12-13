"""Bakes the Elden Ring effects, bullets and sounds of every Ash of War, and of the spells the
catalyst and the wand cast as, for the client. Owner-run.

Design: docs/superpowers/specs/2026-12-10-ash-of-war-effects-design.md.

    python scripts/er_vfx/bake.py [--out <dir>] [--no-sound] [--fxr-only]

`--fxr-only` writes only the FXR engine's input (`fxr/`, its textures): the effects' own files.

Reads (nothing is written to the game folder or the repository):
- the Ash TAEs, a600..a899 in `<ER_FILES>/chr/c0000.anibnd.dcx` (the donor's unpacked copy);
- the spells' cast TAEs (`a4xx_0450xx`, `SPELLS` and `SPELL_CAST_ANIMS`) in the same file;
- BehaviorParam_PC, Bullet, SpEffect, SpEffectVfx, Magic in `<ER_FILES>/regulation-bin`;
- `chr/c0000.chrbnd.dcx` (the player model's dummy polys), `sfx/sfxbnd_commoneffects*.ffxbnd.dcx`
  and the sound banks `enus/cs_main.bnk`, `cs_smain.bnk` (+ loose `.wem`), unpacked from the game
  archives into `<ER_FILES>` by `unpack.py` when missing.

Writes `<out>` (default `D:/Projects/wow/client/benilla-config/combat/er_fx`):
`cues.txt`, `effects.txt`, `bullets.txt`, `sounds.txt`, `dummies.txt`, `spells.txt`, `tex/*.dds`,
`sound/*.wav` (ffmpeg: `ER_FFMPEG`, default `ffmpeg` on PATH). The formats are described at the
top of each file and in the client reader, `crates/benilla-souls/src/er_fx/data.rs`.

Environment: ER_FILES, ER_GAME_DIR (Oodle), ER_DONOR, ER_UXM, ER_PARAMDEX (see unpack.py and
paramdef.py for the defaults).
"""
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path, PureWindowsPath

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
os.environ.setdefault("ER_GAME_DIR", r"D:/SteamLibrary/steamapps/common/ELDEN RING/Game")
os.environ.setdefault("ER_FILES", r"D:/Projects/wow/reference/elden-ring-combat-rewrite-reference/er-files")
DONOR = Path(os.environ.get("ER_DONOR", r"D:/Projects/wow/reference/elden-ring-combat-rewrite-reference"))
sys.path.insert(0, str(DONOR / "tools"))

import erfmt  # noqa: E402  (the donor's)
import hkanim  # noqa: E402  (the donor's)
import tae  # noqa: E402  (the donor's)

import fxr  # noqa: E402
import paramdef  # noqa: E402
import unpack  # noqa: E402

ER_FILES = Path(os.environ["ER_FILES"])
DEFAULT_OUT = Path(r"D:/Projects/wow/client/benilla-config/combat/er_fx")
FFMPEG = os.environ.get("ER_FFMPEG", "ffmpeg")

# The Ash TAE files: a(600 + swordArtsTypeNew), 600..899 (the TAE list spec).
ASH_TAES = range(600, 900)
FPS = 30.0

# The spells the catalyst casts as (`crates/benilla-souls/src/catalyst.rs`, `ER_*`) and a wand
# shoots as, by their bake name: MagicParam row, cast TAE file (`a4xx`, in c0000.anibnd) and the
# frame the spell leaves the hand. The client names them so (`er_fx::SPELLS`).
SPELLS = [
    ("glintstone_pebble", 4000, 401, 12),
    ("flame_sling", 6010, 417, 46),
    ("lightning_spear", 6900, 436, 44),
    ("glintstone_cometshard", 4020, 402, 37),
    ("wrath_of_gold", 6410, 429, 31),
    ("comet_azur", 4200, 407, 20),
    ("heal", 6421, 434, 20),
    ("flame_grant_me_strength", 6050, 431, 15),
]
# The cast clips baked for them: the start, the charged cast, the quick one and a chain's repeats
# (`er-skill-arts.py`'s CAST_HOLDS and CAST_STEPS). A clip a file lacks is skipped.
SPELL_CAST_ANIMS = (45000, 45010, 45011, 45020, 45021, 45030, 45031)
# The frame each clip's spell leaves the hand, for how long its cast effect glows: a start glows
# for its whole length. A clip not here has its file's, above (`cast_motion.rs` has the same).
SPELL_RELEASES = {
    (401, 45000): 25, (401, 45020): 17, (401, 45030): 17,
    (402, 45000): 35, (402, 45011): 15, (402, 45021): 12, (402, 45031): 12,
    (417, 45000): 33, (417, 45011): 18,
    (429, 45000): 25, (429, 45011): 3,
    (431, 45000): 55,
    (434, 45000): 35,
    (436, 45000): 25, (436, 45011): 15,
}
# MagicParam refCategory of a bullet.
REF_BULLET = 1
# The weapon's dummy poly: the catalyst's tip while it swings, the right hand otherwise.
WEAPON_DMY = 10000

# TAE events (survey in the design spec, 1.1).
EV_ATTACK, EV_BULLET, EV_SPEFFECT, EV_SPEFFECT2 = 1, 2, 66, 67
EV_FX, EV_BLADE_FX, EV_FX_DMY = 96, 118, 138
EV_SOUND, EV_SOUND_DMY_A, EV_SOUND_DMY_B = 129, 133, 134
EV_BULLET_DMY = 304
# TAE sound type -> Wwise event letter. 5 effects, 1 character/weapon. 8 (floor) and 15
# (armour) take the floor's and the armour's material, which the client has not got.
SOUND_LETTERS = {5: "s", 1: "c"}

EFFECT_BANKS = [
    "/sfx/sfxbnd_commoneffects.ffxbnd.dcx",
    "/sfx/sfxbnd_commoneffects_dlc01.ffxbnd.dcx",
    "/sfx/sfxbnd_commoneffects_dlc02.ffxbnd.dcx",
]
SOUND_BANKS = ["/enus/cs_main.bnk", "/cs_smain.bnk"]
# The character's shouts: the bank, the switch that picks the voice, and the voice of each sex,
# its row of WwiseValueToStrParam_Switch_PlayerVoiceType. Baked as `<event>.m` and `<event>.f`.
VOICE_BANK = "/enus/vcmain.bnk"
VOICE_SWITCH = "PlayerVoice"
VOICES = {"m": "_02_PC_Male_Mature_Neutral", "f": "_12_PC_Female_Mature_Neutral"}
PLAYER_MODEL = "/chr/c0000.chrbnd.dcx"

# FXR action types (design spec 1.5).
BILLBOARD, MULTI_BILLBOARD, POINT_SPRITE, QUAD_LINE, TRACER, POINT_LIGHT = 603, 604, 600, 602, 10012, 609
SKIPPED_APPEARANCES = {601: "line", 605: "model", 606: "legacy tracer", 607: "distortion",
                       608: "radial blur", 10000: "gpu particles", 10001: "gpu particles",
                       10008: "gpu sparks", 10013: "dynamic tracer", 10014: "lens flare",
                       10015: "model", 10200: "water", 10300: "fog", 11000: "spot light"}
NODE_ATTRIBUTES, PARTICLE_ATTRIBUTES, PARTICLE_MODIFIER = 128, 129, 131
# StaticNodeTransform and RandomNodeTransform: fields1 offset x,y,z then rotation x,y,z (degrees),
# the rotations applied Z, then X, then Y, the offset after them (EvenTorset/fxr, actions 35/36).
# The random one's variances are left out: its base frame is used.
STATIC_TRANSFORM, RANDOM_TRANSFORM = 35, 36
PERIODIC, EQUAL_DISTANCE, ONE_TIME = 300, 301, 399
SHAPES = {400: "point", 401: "disk", 402: "rect", 403: "sphere", 404: "box", 405: "cylinder"}
SPREAD_CIRCULAR, SPREAD_ELLIPTICAL, SPREAD_RECT = 501, 502, 503
# ParticleAcceleration: gravity (world down), acceleration along the particle's direction and
# its multiplier; ParticleSpeed: gravity, speed and its multiplier.
PARTICLE_ACCELERATION, PARTICLE_SPEED = 55, 60
BLEND_ADD, BLEND_SUBTRACT = 4, 5
# The keys a size or color curve is sampled at, at most.
MAX_KEYS = 8
# Effects reached through bullets' child bullets, at most this deep.
MAX_BULLET_DEPTH = 4


def say(*args):
    print(*args, flush=True)


# --- game files ------------------------------------------------------------------------------

def game_file(path):
    """`path` unpacked under ER_FILES (sd files under sd/), unpacking it first when missing."""
    rel = path.lstrip("/")
    target = ER_FILES / rel
    sd_target = ER_FILES / "sd" / rel
    for t in (target, sd_target):
        if t.exists():
            return t
    try:
        return unpack.unpack(path, ER_FILES)
    except KeyError:
        return None


def ash_taes():
    """The Ash TAEs and the spells' cast TAEs, by stem (`a401`)."""
    bnd = erfmt.open_bnd(ER_FILES / "chr" / "c0000.anibnd.dcx")
    spell_files = {file for _, _, file, _ in SPELLS}
    out = {}
    for _, name, data in bnd:
        if not name.endswith(".tae"):
            continue
        stem = PureWindowsPath(name).stem
        if stem[1:].isdigit() and (int(stem[1:]) in ASH_TAES or int(stem[1:]) in spell_files):
            out[stem] = tae.parse(data)
    return out


def resolved(table, anim_id):
    anim = table.get(anim_id)
    for _ in range(4):
        if anim is None or anim.import_from is None or anim.import_from not in table:
            break
        anim = table[anim.import_from]
    return anim


class Params:
    def __init__(self):
        self.behavior = paramdef.Table("BehaviorParam", "BehaviorParam_PC")
        self.bullet = paramdef.Table("BulletParam", "Bullet")
        self.speffect = paramdef.Table("SpEffect", "SpEffectParam")
        self.vfx = paramdef.Table("SpEffectVfx", "SpEffectVfxParam")
        self.magic = paramdef.Table("MagicParam", "Magic")

    def judge(self, judge_id):
        """The BehaviorParam_PC row of an Ash judge: shared (variation 0) first, then the
        lowest class variation that has one (`er-skill-arts.py`'s `skill_row` order without a
        weapon)."""
        base = judge_id // 1000 * 100000000 + judge_id % 1000
        row = self.behavior.get(base)
        if row is not None:
            return row
        for rid in sorted(self.behavior.rows):
            if rid // 100000000 == judge_id // 1000 and rid % 1000 == judge_id % 1000:
                return self.behavior.get(rid)
        return None


# --- dummy polys -----------------------------------------------------------------------------

def dummies():
    """dmy id -> (bone name or "", model-space position, forward, upward) of the player model
    c0000. A FLVER dummy: position (0x00), colour, forward (0x10), reference id (0x1C), parent
    bone, upward (0x20), attach bone (0x2C), flag, use-upward (0x2F)."""
    path = game_file(PLAYER_MODEL)
    if path is None:
        return {}
    flver = next(d for _, n, d in erfmt.open_bnd(path) if n.endswith(".flver"))
    count, materials, bones = struct.unpack_from("<iii", flver, 0x14)
    names = []
    off = 0x80 + count * 0x40 + materials * 0x20
    for b in range(bones):
        name_off, = struct.unpack_from("<i", flver, off + b * 0x80 + 12)
        end = name_off
        while flver[end:end + 2] != b"\0\0":
            end += 2
        names.append(flver[name_off:end].decode("utf-16le"))
    out = {}
    for k in range(count):
        o = 0x80 + k * 0x40
        pos = struct.unpack_from("<3f", flver, o)
        fwd = struct.unpack_from("<3f", flver, o + 0x10)
        ref, = struct.unpack_from("<h", flver, o + 0x1C)
        up = struct.unpack_from("<3f", flver, o + 0x20)
        attach, = struct.unpack_from("<h", flver, o + 0x2C)
        use_up = flver[o + 0x2F] != 0
        out.setdefault(ref, (names[attach] if 0 <= attach < len(names) else "", pos, fwd,
                             up if use_up else (0.0, 1.0, 0.0)))
    return out


# --- cues ------------------------------------------------------------------------------------

def cues_of(anim, params, wanted_fx, wanted_bullets, wanted_sounds, misses):
    out = []
    for e in sorted(anim.events, key=lambda e: (e.start, e.type)):
        n = len(e.params) // 4
        s = lambda i: e.s32(i) if i < n else 0  # noqa: E731
        start, end = round(e.start, 4), round(e.end, 4)
        if e.type in (EV_FX, EV_FX_DMY) and s(0) > 0:
            out.append("fx %g %g %d %d" % (start, end, s(0), s(1)))
            wanted_fx.add(s(0))
        elif e.type == EV_BLADE_FX and s(0) > 0:
            out.append("blade %g %g %d" % (start, end, s(0)))
            wanted_fx.add(s(0))
        elif e.type in (EV_SOUND, EV_SOUND_DMY_A, EV_SOUND_DMY_B):
            letter = SOUND_LETTERS.get(s(0))
            if letter and s(1) > 0:
                name = "%s%09d" % (letter, s(1))
                out.append("sound %g %s" % (start, name))
                wanted_sounds.add(name)
        elif e.type in (EV_BULLET, EV_BULLET_DMY):
            dmy, judge = (s(0), s(2)) if e.type == EV_BULLET else (s(0), s(1))
            row = params.judge(judge) if judge >= 3000 else None
            if row is None or row["refType"] != 1 or row["refId"] not in params.bullet:
                misses["bullet events that are not bullets (bow arrows, melee rows)"] = misses.get("bullet events that are not bullets (bow arrows, melee rows)", 0) + 1
                continue
            out.append("bullet %g %d %d" % (start, dmy, row["refId"]))
            wanted_bullets.add(row["refId"])
        elif e.type in (EV_SPEFFECT, EV_SPEFFECT2) and s(0) > 0:
            sp = params.speffect.get(s(0))
            if sp is None:
                continue
            for key in ("vfxId", "vfxId1", "vfxId2", "vfxId3", "vfxId4", "vfxId5", "vfxId6", "vfxId7"):
                vfx = params.vfx.get(sp.get(key, -1)) if sp.get(key, -1) > 0 else None
                if vfx is None:
                    continue
                # The effect lasts its SpEffect's time, else the event's span.
                last = sp.get("effectEndurance", 0.0)
                stop = start + last if last and last > 0 else end
                for fx_key, dmy_key in (("initSfxId", "initDmyId"), ("midstSfxId", "midstDmyId")):
                    fx_id = vfx.get(fx_key, -1)
                    if fx_id and fx_id > 0:
                        dmy = vfx.get(dmy_key, -1)
                        out.append("fx %g %g %d %d" % (start, round(stop, 4), fx_id, dmy if dmy is not None else -1))
                        wanted_fx.add(fx_id)
    return out


# --- effects ---------------------------------------------------------------------------------

def load_effects():
    """fx id -> (FXR bytes, [texture names]) and texture name -> DDS bytes, over the banks."""
    fxrs, reslists, textures = {}, {}, {}
    for bank in EFFECT_BANKS:
        path = game_file(bank)
        if path is None:
            continue
        for _, name, data in erfmt.open_bnd(path):
            low = name.lower()
            m = re.search(r"\\f(\d+)\.(fxr|ffxreslist)$", low)
            if m:
                fid = int(m.group(1))
                if m.group(2) == "fxr":
                    fxrs.setdefault(fid, data)
                else:
                    reslists.setdefault(fid, [l.strip() for l in data.decode("ascii", "ignore").splitlines() if l.strip()])
            elif low.endswith(".tpf"):
                for tex_name, dds in tpf_textures(data):
                    textures.setdefault(tex_name.lower(), dds)
    return fxrs, reslists, textures


def load_models(wanted):
    """Model id -> FLVER bytes, for the ids `wanted`."""
    out = {}
    for bank in EFFECT_BANKS:
        path = game_file(bank)
        if path is None:
            continue
        for _, name, data in erfmt.open_bnd(path):
            m = re.search(r"\\s(\d+)\.flver$", name.lower())
            if m and int(m.group(1)) in wanted:
                out.setdefault(int(m.group(1)), data)
    return out


# The game's material files (`.matbin`), where most of its models' textures are named.
MATERIALS = (
    "/material/allmaterial.matbinbnd.dcx",
    "/material/allmaterial_dlc01.matbinbnd.dcx",
    "/material/allmaterial_dlc02.matbinbnd.dcx",
)


def material_textures():
    """Material name -> the stem of its first colour texture (`_a`)."""
    out = {}
    for bank in MATERIALS:
        path = game_file(bank)
        if path is None:
            continue
        for _, name, data in erfmt.open_bnd(path):
            if "\\sfx\\" not in name.lower():
                continue
            # Its strings are UTF-16, at even or odd offsets.
            for start in (0, 1):
                text = data[start:].decode("utf-16le", "ignore")
                found = re.search(r"([\w\[\]-]+_a)\.(?:tif|tga|dds)", text, re.I)
                if found:
                    out.setdefault(PureWindowsPath(name).stem.lower(), found.group(1).lower())
                    break
    return out


def flver_parts(d, materials=None):
    """The meshes of an effect model (FLVER2): (diffuse texture stem, adds, vertices as
    (x, y, z, u, v, r, g, b, a), triangle list). Skeletons are ignored: the bind pose."""
    def ints(off, n):
        return struct.unpack_from("<%di" % n, d, off)

    def text(off):
        end = off
        while d[end:end + 2] != b"\0\0":
            end += 2
        return d[off:end].decode("utf-16le")

    data_off, = ints(0x0C, 1)
    dummy_n, mat_n, bone_n, mesh_n, vb_n = ints(0x14, 5)
    face_n, layout_n, _ = ints(0x50, 3)
    mats = 0x80 + dummy_n * 0x40
    meshes = mats + mat_n * 0x20 + bone_n * 0x80
    facesets = meshes + mesh_n * 0x30
    vbs = facesets + face_n * 0x20
    layouts = vbs + vb_n * 0x20
    texs = layouts + layout_n * 0x10
    out = []
    for i in range(mesh_n):
        base = meshes + i * 0x30
        _, mtd, tex_count, tex_first = ints(mats + ints(base + 4, 1)[0] * 0x20, 4)
        texture = ""
        for k in range(tex_first, tex_first + tex_count):
            stem = PureWindowsPath(text(ints(texs + k * 0x20, 1)[0])).name.lower().rsplit(".", 1)[0]
            if not texture and stem.endswith("_a"):
                texture = stem
        adds = "_add" in text(mtd).lower()
        if not texture and materials:
            texture = materials.get(PureWindowsPath(text(mtd)).stem.lower(), "")
        face_count, face_off, buf_count, buf_off = ints(base + 0x20, 4)
        _, layout, stride, count, _, _, _, start = ints(vbs + ints(buf_off, buf_count)[0] * 0x20, 8)
        members, _, _, member_off = ints(layouts + layout * 0x10, 4)
        at = {}
        for k in range(members):
            _, off, kind, semantic, _ = ints(member_off + k * 20, 5)
            at.setdefault(semantic, (off, kind))
        verts = []
        for v in range(count):
            o = data_off + start + v * stride
            pos = struct.unpack_from("<3f", d, o + at[0][0])
            uv, color = (0.0, 0.0), (1.0, 1.0, 1.0, 1.0)
            if 5 in at:
                uv = tuple(x / 2048.0 for x in struct.unpack_from("<2h", d, o + at[5][0]))
            if 10 in at:
                color = tuple(x / 255.0 for x in struct.unpack_from("<4B", d, o + at[10][0]))
            verts.append(pos + uv + color)
        tris = []
        for f in ints(face_off, face_count):
            fs = facesets + f * 0x20
            flags, = struct.unpack_from("<I", d, fs)
            if flags & 0xFF000000:  # a lower level of detail, or motion blur
                continue
            n, first = ints(fs + 8, 2)
            wide = ints(fs + 0x18, 1)[0] == 32
            idx = struct.unpack_from("<%d%s" % (n, "I" if wide else "H"), d, data_off + first)
            if d[fs + 4]:  # a strip
                for k in range(n - 2):
                    tri = idx[k:k + 3]
                    if max(tri) < count and len(set(tri)) == 3:
                        tris += tri
            else:
                tris += idx
            break
        out.append((texture, adds, verts, tris))
    return out


def write_model(path, parts):
    """`fxr/m<id>.mesh`, as `engine.rs` `read_model` reads it."""
    out = bytearray(b"ERM1" + struct.pack("<I", len(parts)))
    for texture, adds, verts, tris in parts:
        name = texture.encode("ascii")
        out += struct.pack("<I", len(name)) + name + b"\0" * (-len(name) % 4)
        out += struct.pack("<3I", int(adds), len(verts), len(tris))
        for v in verts:
            out += struct.pack("<9f", *v)
        out += struct.pack("<%dI" % len(tris), *tris)
    path.write_bytes(out)


def load_model_animations(wanted):
    """Model id -> {file name: bytes} of its animation binder (`s<id>.anibnd`), for the ids `wanted`
    (an appearance's `anibnd` field; 0 is none)."""
    out = {}
    for bank in EFFECT_BANKS:
        path = game_file(bank)
        if path is None:
            continue
        for _, name, data in erfmt.open_bnd(path):
            m = re.search(r"\\s(\d+)\.anibnd$", name.lower())
            if m and int(m.group(1)) in wanted:
                files = {PureWindowsPath(n).name.lower(): d for _, n, d in erfmt.bnd4(data)}
                out.setdefault(int(m.group(1)), files)
    return out


def _turn(q, v):
    """The vector `v` turned by the quaternion `q` (xyzw)."""
    x, y, z, w = q
    tx, ty, tz = 2 * (y * v[2] - z * v[1]), 2 * (z * v[0] - x * v[2]), 2 * (x * v[1] - y * v[0])
    return (
        v[0] + w * tx + y * tz - z * ty,
        v[1] + w * ty + z * tx - x * tz,
        v[2] + w * tz + x * ty - y * tx,
    )


def _times(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def _placed(local, parents):
    """Model-space (position, rotation) of every bone from its parent-space one."""
    out = []
    for j, (pos, rot) in enumerate(local):
        parent = parents[j]
        if parent >= 0:
            at, turn = out[parent]
            pos = tuple(a + b for a, b in zip(at, _turn(turn, pos)))
            rot = _times(turn, rot)
        out.append((tuple(pos), tuple(rot)))
    return out


def _skeleton(data):
    """`hkanim.skeleton` for an effect model's: its own name is not among the strings."""
    try:
        return hkanim.skeleton(data)
    except AssertionError:
        tag = hkanim.Tagfile(data)
        strings = []
        for _, off, count in tag.items:
            raw = data[tag.data0 + off:tag.data0 + off + count]
            if raw.endswith(b"\0") and re.fullmatch(rb"[\x20-\x7e]+\0", raw):
                strings.append(raw[:-1].decode())
        for (_, off_a, n), (_, off_b, nb), (_, off_c, nc) in zip(tag.items, tag.items[1:], tag.items[2:]):
            if n > 8 and n == nb == nc and off_c - off_b == n * 16 and off_b - off_a >= n * 2:
                break
        parents = list(struct.unpack_from("<%dh" % n, data, tag.data0 + off_a))
        pose = []
        for j in range(n):
            f = struct.unpack_from("<8f", data, tag.data0 + off_c + j * 48)
            pose.append((f[:3], f[4:8]))
        if len(strings) < n:
            raise ValueError("%d names for %d bones" % (len(strings), n))
        return strings[-n:], parents, pose


def flver_skin(d):
    """An effect model's vertices in the order `flver_parts` gives them, as (position, ((bone name,
    weight), ...)), and its bones' bind (position, rotation) in model space by name."""
    def ints(off, n):
        return struct.unpack_from("<%di" % n, d, off)

    data_off, = ints(0x0C, 1)
    dummy_n, mat_n, bone_n, mesh_n, vb_n = ints(0x14, 5)
    face_n, layout_n, _ = ints(0x50, 3)
    bones_at = 0x80 + dummy_n * 0x40 + mat_n * 0x20
    meshes = bones_at + bone_n * 0x80
    vbs = meshes + mesh_n * 0x30 + face_n * 0x20
    layouts = vbs + vb_n * 0x20
    names, parents, local = [], [], []
    for b in range(bone_n):
        o = bones_at + b * 0x80
        end = name_off = ints(o + 12, 1)[0]
        while d[end:end + 2] != b"\0\0":
            end += 2
        names.append(d[name_off:end].decode("utf-16le"))
        parents.append(struct.unpack_from("<h", d, o + 28)[0])
        rx, ry, rz = (a * 0.5 for a in struct.unpack_from("<3f", d, o + 16))
        # Turned about x, then z, then y.
        turn = _times((0, math.sin(ry), 0, math.cos(ry)),
                      _times((0, 0, math.sin(rz), math.cos(rz)), (math.sin(rx), 0, 0, math.cos(rx))))
        local.append((struct.unpack_from("<3f", d, o), turn))
    bind = {}
    for name, place in zip(names, _placed(local, parents)):
        bind.setdefault(name, place)
    verts = []
    for i in range(mesh_n):
        buf_count, buf_off = ints(meshes + i * 0x30 + 0x28, 2)
        _, layout, stride, count, _, _, _, start = ints(vbs + ints(buf_off, buf_count)[0] * 0x20, 8)
        members, _, _, member_off = ints(layouts + layout * 0x10, 4)
        at = {}
        for k in range(members):
            _, off, kind, semantic, _ = ints(member_off + k * 20, 5)
            at.setdefault(semantic, (off, kind))
        for v in range(count):
            o = data_off + start + v * stride
            joints = struct.unpack_from("<4B", d, o + at[2][0])
            weights = [w / 255.0 for w in struct.unpack_from("<4B", d, o + at[1][0])]
            held = tuple((names[j], w) for j, w in zip(joints, weights) if w > 0)
            verts.append((struct.unpack_from("<3f", d, o + at[0][0]), held))
    return verts, bind


# A model's poses a second: the client goes smoothly from one to the next.
POSE_RATE = 15.0


def model_poses(flver, skeleton, animation):
    """The model's vertices at every 1/`POSE_RATE` s of `animation` (the last at its end), each a
    flat list of positions, and the animation's length in seconds."""
    verts, bind = flver_skin(flver)
    names, parents, rest = _skeleton(skeleton)
    index = {name: j for j, name in enumerate(names)}
    back = {}
    for name in {n for _, held in verts for n, _ in held}:
        pos, rot = bind[name]
        undo = (-rot[0], -rot[1], -rot[2], rot[3])
        back[name] = (undo, _turn(undo, tuple(-c for c in pos)))
    missing = sorted(n for n in back if n not in index)
    if missing:
        raise ValueError("bones not in the skeleton: %s" % " ".join(missing[:5]))
    # Each vertex in its bones' own frames, once.
    local = []
    for pos, held in verts:
        total = sum(w for _, w in held) or 1.0
        local.append([
            (index[n], w / total, tuple(a + b for a, b in zip(_turn(back[n][0], pos), back[n][1])))
            for n, w in held
        ])

    def posed(pose):
        placed = _placed(pose, parents)
        out = []
        for held in local:
            x = y = z = 0.0
            for j, w, v in held:
                at, turn = placed[j]
                r = _turn(turn, v)
                x += w * (at[0] + r[0])
                y += w * (at[1] + r[1])
                z += w * (at[2] + r[2])
            out += (x, y, z)
        return out

    clip = hkanim.Animation(animation)
    steps = max(1, math.ceil(clip.duration * POSE_RATE))
    frames = []
    for k in range(steps + 1):
        pose = list(rest)
        for bone, place in zip(clip.bones, clip.sample_seconds(clip.duration * k / steps)):
            pose[bone] = place
        frames.append(posed(pose))
    return frames, clip.duration


def write_poses(path, frames, seconds):
    """`fxr/m<id>_<animation>.poses`, as `engine.rs` `read_poses` reads it."""
    out = bytearray(b"ERP1" + struct.pack("<IIf", len(frames), len(frames[0]) // 3, seconds))
    for frame in frames:
        out += struct.pack("<%df" % len(frame), *frame)
    path.write_bytes(out)


def animated_models(data):
    """(model, animation binder, animation) of every model appearance of an effect that has one."""
    out = set()
    for node, _, _ in fxr.read(data).root.walk():
        for config in node.configs:
            for action in config.actions:
                # RichModel and Model: where the binder, the animation and the model are.
                if action.type == 10015:
                    binder, animation = action.i1(10), action.i1(11)
                    model = action.p1(0).at(0.0)[0] if action.p1(0) else 0
                    if binder > 0:
                        out.add((int(round(model)), binder, animation))
    return out


def tpf_textures(data):
    if data[:4] != b"TPF\0":
        return []
    count, = struct.unpack_from("<i", data, 8)
    out = []
    for k in range(count):
        off, size, _fmt, _typ, _mips, _flags = struct.unpack_from("<IiBBBB", data, 0x10 + k * 20)
        name_off, = struct.unpack_from("<I", data, 0x10 + k * 20 + 12)
        end = name_off
        while data[end:end + 2] != b"\0\0":
            end += 2
        out.append((data[name_off:end].decode("utf-16le"), data[off:off + size]))
    return out


def texture_name(tex_id, reslist, textures):
    """The texture a property's id names: `s<id:05>` with its suffix, from the effect's resource
    list, else any bank texture with that stem."""
    if tex_id is None or tex_id <= 0:
        return None
    stem = "s%05d" % int(tex_id)
    for entry in reslist:
        base = entry.lower().rsplit(".", 1)[0]
        if base == stem or base.startswith(stem + "_"):
            if base in textures:
                return base
    for suffix in ("_a", ""):
        if stem + suffix in textures:
            return stem + suffix
    return None


def const(prop, default=0.0, component=0):
    if prop is None:
        return default
    v = prop.first()
    return v[component] if component < len(v) else default


def keys(props, mults, life):
    """Samples the product of `props` (each a list of components) times `mults` at the union
    of their key times (seconds of particle age), at most MAX_KEYS keys; `life` bounds a curve
    with no keys. Returns [(t, [values])]."""
    times = sorted({round(t, 4) for p in props if p is not None for t in p.times})
    if not times:
        times = [0.0]
    if len(times) > MAX_KEYS:
        step = (len(times) - 1) / (MAX_KEYS - 1)
        times = [times[round(i * step)] for i in range(MAX_KEYS)]
    out = []
    for t in times:
        value = list(mults)
        for p in props:
            if p is None:
                continue
            v = p.at(t)
            for i in range(len(value)):
                value[i] *= v[i] if i < len(v) else (v[-1] if len(v) == 1 else 1.0)
        out.append((t, value))
    return out


def fmt_keys(ks):
    return ";".join("%g:%s" % (round(t, 3), ",".join("%g" % round(x, 4) for x in v)) for t, v in ks)


# --- frames ----------------------------------------------------------------------------------
# A node's frame is an offset and a 3x3 rotation (rows), in the effect's own space: metres, the
# game's axes (+y up; +z the frame's "north", the direction LocalNorth emitters fire along).

IDENTITY = ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))


def mat_mul(a, b):
    return tuple(tuple(sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)) for i in range(3))


def mat_vec(m, v):
    return tuple(sum(m[i][k] * v[k] for k in range(3)) for i in range(3))


def euler_zxy(rx, ry, rz):
    """The rotation of a node's (rx, ry, rz) degrees: Z first, then X, then Y (R = Ry·Rx·Rz);
    +X lifts +z and +Y swings it to -x, as the engine's `euler_zxy` says."""
    import math
    x, y, z = (math.radians(a) for a in (-rx, -ry, rz))
    cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
    mx = ((1, 0, 0), (0, cx, -sx), (0, sx, cx))
    my = ((cy, 0, sy), (0, 1, 0), (-sy, 0, cy))
    mz = ((cz, -sz, 0), (sz, cz, 0), (0, 0, 1))
    return mat_mul(my, mat_mul(mx, mz))


def quat_of(m):
    """`m` as a quaternion (x, y, z, w)."""
    import math
    trace = m[0][0] + m[1][1] + m[2][2]
    if trace > 0:
        s = math.sqrt(trace + 1.0) * 2
        return ((m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s, 0.25 * s)
    if m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(max(1.0 + m[0][0] - m[1][1] - m[2][2], 1e-12)) * 2
        return (0.25 * s, (m[0][1] + m[1][0]) / s, (m[0][2] + m[2][0]) / s, (m[2][1] - m[1][2]) / s)
    if m[1][1] > m[2][2]:
        s = math.sqrt(max(1.0 + m[1][1] - m[0][0] - m[2][2], 1e-12)) * 2
        return ((m[0][1] + m[1][0]) / s, 0.25 * s, (m[1][2] + m[2][1]) / s, (m[0][2] - m[2][0]) / s)
    s = math.sqrt(max(1.0 + m[2][2] - m[0][0] - m[1][1], 1e-12)) * 2
    return ((m[0][2] + m[2][0]) / s, (m[1][2] + m[2][1]) / s, 0.25 * s, (m[1][0] - m[0][1]) / s)


def node_frame(node, offset, rot):
    """The frame of `node` under its parent's (`offset`, `rot`): its transform's offset is in the
    parent's frame (it happens after the node's own rotations), its rotation turns what is under
    it."""
    for config in node.configs:
        t = config.action(STATIC_TRANSFORM) or config.action(RANDOM_TRANSFORM)
        if t is None or len(t.fields1) < 3:
            continue
        local = (t.f1(0), t.f1(1), t.f1(2))
        moved = mat_vec(rot, local)
        offset = tuple(offset[i] + moved[i] for i in range(3))
        if len(t.fields1) >= 6:
            rot = mat_mul(rot, euler_zxy(t.f1(3), t.f1(4), t.f1(5)))
    return offset, rot


def emitter_records(fx_id, data, reslist, textures, used_textures, skipped):
    try:
        tree = fxr.read(data)
    except Exception as error:  # noqa: BLE001 - an unreadable file is reported, not fatal
        skipped["unreadable fxr"] = skipped.get("unreadable fxr", 0) + 1
        say("  f%09d unreadable: %s" % (fx_id, error))
        return []
    out = []

    def walk(node, offset, rot):
        here, turn = node_frame(node, offset, rot)
        for config in node.configs:
            rec = config_record(config, here, turn)
            if rec:
                out.append(rec)
        for child in node.children:
            walk(child, here, turn)

    def config_record(config, offset, rot):
        app = None
        for a in config.actions:
            if a.type in (BILLBOARD, MULTI_BILLBOARD, POINT_SPRITE, QUAD_LINE, TRACER, POINT_LIGHT):
                app = a
            elif a.type in SKIPPED_APPEARANCES:
                why = SKIPPED_APPEARANCES[a.type]
                skipped[why] = skipped.get(why, 0) + 1
        if app is None:
            return None
        node_attr = config.action(NODE_ATTRIBUTES)
        part_attr = config.action(PARTICLE_ATTRIBUTES)
        modifier = config.action(PARTICLE_MODIFIER)
        delay = node_attr.f1(0) if node_attr else 0.0
        duration = const(node_attr.p1(0), -1.0) if node_attr else -1.0
        life = const(part_attr.p1(0), -1.0) if part_attr else -1.0
        follow = 1 if (part_attr and part_attr.i1(0) == 1) else 0
        speed = const(modifier.p1(0), 0.0) if modifier else 0.0
        scale_x = const(modifier.p1(1), 1.0) if modifier else 1.0
        scale_y = const(modifier.p1(2), 1.0) if modifier else 1.0
        # ParticleModifier's uniformScale (fields1[0]): scaleX for every axis.
        if modifier is not None and modifier.i1(0) == 1:
            scale_y = scale_x
        emit = "one"
        interval, per, total = 0.0, 1, 1
        periodic = config.action(PERIODIC)
        if periodic is not None:
            emit = "periodic"
            interval = max(const(periodic.p1(0), 1.0), 1.0 / FPS)
            per = max(int(round(const(periodic.p1(1), 1.0))), 1)
            total = int(round(const(periodic.p1(2), -1.0)))
        elif config.action(EQUAL_DISTANCE) is not None:
            emit, interval, per, total = "periodic", 1.0 / FPS, 1, -1
        # The emitter shape: its size (a box's or rectangle's full extents, a disk's, sphere's or
        # cylinder's radius and a cylinder's height and axis) and the direction it fires
        # (InitialDirection: 0 the shape's own, 1 up, 2 down, 3 north, 4 local up, 5 local down,
        # 6 local north). A disk and a rectangle lie across the frame's z.
        shape, radius, extent, height, y_axis, direction = "point", 0.0, (0.0, 0.0, 0.0), 0.0, 1, 0
        for a in config.actions:
            if a.type not in SHAPES:
                continue
            shape = SHAPES[a.type]
            if a.type == 400:
                direction = a.i1(0)
            elif a.type == 401:
                direction, radius = a.i1(0), const(a.p1(0), 0.0)
            elif a.type == 402:
                direction = a.i1(0)
                extent = (const(a.p1(0), 0.0), const(a.p1(1), 0.0), 0.0)
            elif a.type == 403:
                radius = const(a.p1(0), 0.0)
            elif a.type == 404:
                direction = a.i1(0)
                extent = (const(a.p1(0), 0.0), const(a.p1(1), 0.0), const(a.p1(2), 0.0))
            elif a.type == 405:
                direction, y_axis = a.i1(0), 1 if a.i1(2) else 0
                radius, height = const(a.p1(0), 0.0), const(a.p1(1), 0.0)
        spread = 0.0
        for a in config.actions:
            if a.type in (SPREAD_CIRCULAR, SPREAD_ELLIPTICAL, SPREAD_RECT):
                spread = max(abs(const(a.p1(0), 0.0)), abs(const(a.p1(1), 0.0)))
        gravity, accel_along = 0.0, 0.0
        accel = config.action(PARTICLE_ACCELERATION)
        if accel is not None:
            gravity = const(accel.p1(0), 0.0)
            accel_along = const(accel.p1(1), 0.0) * const(accel.p1(2), 1.0)
        moving = config.action(PARTICLE_SPEED)
        if moving is not None:
            gravity = const(moving.p1(0), 0.0)
            speed = const(moving.p1(1), 0.0) * const(moving.p1(2), 1.0)
        # The appearance's own offset, in the node's frame.
        app_off = (0.0, 0.0, 0.0)
        if app.type == BILLBOARD:
            app_off = (const(app.p1(2)), const(app.p1(3)), const(app.p1(4)))
        elif app.type == MULTI_BILLBOARD:
            app_off = (const(app.p1(1)), const(app.p1(2)), const(app.p1(3)))
        moved = mat_vec(rot, app_off)
        place = tuple(offset[i] + moved[i] for i in range(3))
        q = quat_of(rot)
        frame = ""
        if abs(q[3]) < 0.99999:
            frame = " q=%s" % ",".join("%g" % round(x, 5) for x in q)
        base = ("delay=%g dur=%g life=%g emit=%s rate=%g per=%d total=%d shape=%s r=%g speed=%g "
                "spread=%g gravity=%g follow=%d off=%g,%g,%g dir=%d box=%g,%g,%g h=%g yaxis=%d "
                "accel=%g%s") % (
            round(delay, 4), round(duration, 4), round(life, 4), emit, round(interval, 4), per, total,
            shape, round(radius, 4), round(speed, 4), round(spread, 3), round(gravity, 4), follow,
            *(round(x, 4) for x in place), direction, *(round(x, 4) for x in extent),
            round(height, 4), y_axis, round(accel_along, 4), frame)
        life_for_keys = life if life > 0 else 1.0

        def tex(tex_id):
            name = texture_name(tex_id, reslist, textures)
            if name is None:
                skipped["missing texture"] = skipped.get("missing texture", 0) + 1
                return None
            used_textures.add(name)
            return name

        def tex_used(name):
            used_textures.add(name)
            return name

        def blend(code):
            return "add" if int(round(code)) == BLEND_ADD else "alpha"

        a = app
        rgb = const(a.p2(0), 1.0)
        alpha = const(a.p2(1), 1.0)
        # A billboard's facing (OrientationMode, fields1[0]): 0 south, 1 the camera's plane (the
        # default), 2 the frame's -z, 3 south, 4 the camera turned about world up, 5 east, 6 the
        # camera, 7 the camera turned about the frame's y. Its uniformScale (fields1[4]) makes
        # the height the width.
        if a.type == BILLBOARD:
            name = tex(const(a.p1(0), 0))
            if name is None:
                return None
            uniform = a.i1(4) == 1
            size = size_keys(a.p1(5), a.p1(5) if uniform else a.p1(6), scale_x, scale_y)
            color = keys([a.p1(7), a.p1(8), a.p1(9)], [rgb, rgb, rgb, alpha], life_for_keys)
            return ("emit billboard tex=%s blend=%s %s cols=%d frames=%d rot=%g spin=%g face=%d "
                    "tilt=%g,%g size=%s color=%s" % (
                        name, blend(const(a.p1(1), 2)), base, max(a.i1(6, 1), 1), max(a.i1(7, 1), 1),
                        round(const(a.p1(13), 0.0), 3),
                        round(const(a.p1(18), 0.0) * const(a.p1(19), 1.0), 3), a.i1(0, 1),
                        round(const(a.p1(11), 0.0), 3), round(const(a.p1(12), 0.0), 3),
                        fmt_keys(size), fmt_keys(color)))
        if a.type == MULTI_BILLBOARD:
            # Three layers (fields1[1..3]): the first is the shape (its mask), the others the
            # scrolling detail multiplied into it. The client draws one: the shape when there is
            # one, so a crescent stays a crescent rather than a cloud of detail noise.
            layers = [a.i1(1), a.i1(2), a.i1(3)]
            name = None
            for layer in layers:
                if layer > 1:
                    name = texture_name(layer, reslist, textures)
                    if name is not None:
                        break
            name = tex(layers[0]) if name is None else tex_used(name)
            if name is None:
                return None
            uniform = a.i1(4) == 1
            size = size_keys(a.p1(4), a.p1(4) if uniform else a.p1(5), scale_x, scale_y)
            color = keys([a.p1(15), a.p1(16), a.p1(17)], [rgb, rgb, rgb, alpha], life_for_keys)
            return ("emit billboard tex=%s blend=%s %s cols=%d frames=%d rot=%g spin=%g face=%d "
                    "tilt=0,0 size=%s color=%s" % (
                        name, blend(const(a.p1(0), 2)), base, max(a.i1(6, 1), 1), max(a.i1(7, 1), 1),
                        round(const(a.p1(8), 0.0), 3),
                        round(const(a.p1(13), 0.0) * const(a.p1(14), 1.0), 3), a.i1(0, 1),
                        fmt_keys(size), fmt_keys(color)))
        if a.type == POINT_SPRITE:
            name = tex(const(a.p1(0), 0))
            if name is None:
                return None
            size = size_keys(a.p1(2), a.p1(2), scale_x, scale_x)
            color = keys([a.p1(3), a.p1(4), a.p1(5)], [rgb, rgb, rgb, alpha], life_for_keys)
            return ("emit billboard tex=%s blend=%s %s cols=1 frames=1 rot=0 spin=0 size=%s color=%s" % (
                name, blend(const(a.p1(1), 2)), base, fmt_keys(size), fmt_keys(color)))
        if a.type == QUAD_LINE:
            size = size_keys(a.p1(1), a.p1(2), scale_x, scale_y)
            color = keys([a.p1(3), a.p1(4), a.p1(9)], [rgb, rgb, rgb, alpha], life_for_keys)
            return ("emit streak tex=- blend=%s %s size=%s color=%s" % (
                blend(const(a.p1(0), 2)), base, fmt_keys(size), fmt_keys(color)))
        if a.type == TRACER:
            name = tex(const(a.p1(0), 0))
            if name is None:
                return None
            width = const(a.p1(2), 1.0) * const(a.p1(3), 1.0)
            segment = a.f1(3, 1.0)
            color = keys([a.p1(6), a.p1(7), a.p1(8)], [rgb, rgb, rgb, alpha], life_for_keys)
            # Its width's axis (TracerOrientationMode, fields1[0]): 0 across its travel, 1 the
            # frame's z, 2 world up, 3 world x, 4 a cross, 5 a diagonal.
            return ("emit trail tex=%s blend=%s %s width=%g seg=%g axis=%d color=%s" % (
                name, blend(const(a.p1(1), 2)), base, round(width, 4), round(max(segment, 0.05), 4),
                a.i1(0, 1), fmt_keys(color)))
        if a.type == POINT_LIGHT:
            diffuse = keys([a.p1(0)], [1.0, 1.0, 1.0, 1.0], life_for_keys)
            mult = const(a.p2(3), 1.0)
            return ("emit light %s radius=%g power=%g color=%s" % (
                base, round(const(a.p1(2), 3.0), 3), round(mult, 3), fmt_keys(diffuse)))
        return None

    walk(tree.root, (0.0, 0.0, 0.0), IDENTITY)
    return out


def size_keys(width, height, sx, sy):
    w = keys([width], [sx], 1.0)
    h = keys([height], [sy], 1.0)
    times = sorted({t for t, _ in w} | {t for t, _ in h})[:MAX_KEYS]
    out = []
    for t in times:
        wv = width.at(t)[0] * sx if width is not None else sx
        hv = height.at(t)[0] * sy if height is not None else sy
        out.append((t, [wv, hv]))
    return out


# --- bullets ---------------------------------------------------------------------------------

def bullet_record(rid, row):
    g = lambda k, d=0: row.get(k, d)  # noqa: E731
    return ("bullet %d fx=%d hit=%d speed=%g max=%g accel=%g life=%g dist=%g count=%d angle=%g step=%g "
            "stepx=%g homing=%g radius=%g pierce=%d child=%d every=%g next=%d gravity=%g") % (
        rid, g("sfxId_Bullet", -1), g("sfxId_Hit", -1), round(g("initVellocity", 0.0), 3),
        round(g("maxVellocity", 0.0), 3), round(g("accelInRange", 0.0), 3), round(g("life", -1.0), 3),
        round(g("dist", 0.0), 3), max(g("numShoot", 1), 1), g("shootAngle", 0), g("shootAngleInterval", 0),
        g("shootAngleXInterval", 0), g("homingAngle", 0), round(g("hitRadius", 0.0), 3),
        1 if g("isPenetrateChr", 0) else 0, g("intervalCreateBulletId", -1),
        round(max(g("intervalCreateTimeMin", 0.0), 0.0), 3), g("HitBulletID", -1),
        round(g("gravityInRange", 0.0), 3))


# --- sounds ----------------------------------------------------------------------------------

def bake_sounds(names, out_dir):
    try:
        import wem  # noqa: E402  (the donor's)
        import wwise  # noqa: E402  (the donor's)
    except ImportError as error:
        say("sounds skipped: %s" % error)
        return [], set(names)
    banks = []
    for path in SOUND_BANKS:
        p = game_file(path)
        if p is not None:
            banks.append(wwise.Bank(p.read_bytes()))
    p = game_file(VOICE_BANK)
    voice = wwise.Bank(p.read_bytes()) if p is not None else None
    lines, missing = [], set()
    media_needed = {}
    for name in sorted(names):
        spoken = []
        for sex, who in VOICES.items() if voice is not None else ():
            switches = {wwise.fnv1(VOICE_SWITCH): wwise.fnv1(who)}
            tree = voice.event_tree("Play_" + name, switches)
            if tree is not None:
                spoken.append(("%s.%s" % (name, sex), tree))
        if spoken:
            lines += spoken
            for _, tree in spoken:
                for mid in wwise.media_ids(tree):
                    media_needed[mid] = None
            continue
        tree = next((t for t in (b.event_tree("Play_" + name) for b in banks) if t), None)
        if tree is None:
            missing.add(name)
            continue
        lines.append((name, tree))
        for mid in wwise.media_ids(tree):
            media_needed[mid] = None
    sound_dir = out_dir / "sound"
    sound_dir.mkdir(parents=True, exist_ok=True)
    have = set()
    for mid in sorted(media_needed):
        target = sound_dir / ("%d.wav" % mid)
        if target.exists():
            have.add(mid)
            continue
        data = next((b.media[mid] for b in banks + [voice] if b is not None and mid in b.media), None)
        if data is None:
            for prefix in ("/wem", "/enus/wem"):
                try:
                    data = unpack.read("%s/%s/%d.wem" % (prefix, str(mid)[:2], mid))
                    break
                except KeyError:
                    continue
        if data is None:
            continue
        try:
            ogg = wem.to_ogg(data)
        except ValueError:
            continue
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "in.ogg"
            src.write_bytes(ogg)
            done = subprocess.run([FFMPEG, "-v", "error", "-y", "-i", str(src), "-acodec", "pcm_s16le",
                                   str(target)], capture_output=True)
        if done.returncode == 0 and target.exists():
            have.add(mid)

    def ser(tree):
        if tree[0] == "media":
            if tree[1] not in have:
                return None
            mix = tree[2]
            return "(media %d %g %g %g)" % (tree[1], mix.volume, mix.pitch_range[0], mix.pitch_range[1])
        kids = [s for s in (ser(t) for t in tree[1]) if s]
        if not kids:
            return None
        return "(%s %s)" % (tree[0], " ".join(kids))

    out = []
    for name, tree in lines:
        s = ser(tree)
        if s is None:
            missing.add(name)
        else:
            out.append("sound %s %s" % (name, s))
    return out, missing


# --- main ------------------------------------------------------------------------------------

def with_proxied(wanted, fxrs):
    """`wanted` and every effect its proxies (node 2001, SFXReference 132) name, and those of
    them no bank has."""
    seen, missing, todo = set(wanted), set(), list(wanted)
    while todo:
        data = fxrs.get(todo.pop())
        if data is None:
            continue
        for node, _, _ in fxr.read(data).root.walk():
            for action in node.actions if node.type == 2001 else ():
                fid = action.i1(0) if action.type == 132 else 0
                if fid <= 0 or fid in seen:
                    continue
                seen.add(fid)
                if fid in fxrs:
                    todo.append(fid)
                else:
                    missing.add(fid)
    return seen - missing, missing


def dump_fxrs(wanted, fxrs, reslists, textures, out_dir):
    """The FXR engine's input (`crates/benilla-souls/src/er_fx/engine.rs`): each wanted effect's
    file as the game has it (`fxr/f<id>.fxr`), its resource list (`fxr/f<id>.res`) and every
    texture the list names (`tex/<name>.dds`), then `fxr/index.txt`, which the client watches.
    The effects a wanted one's proxies name are written too."""
    fxr_dir = out_dir / "fxr"
    fxr_dir.mkdir(parents=True, exist_ok=True)
    tex_dir = out_dir / "tex"
    tex_dir.mkdir(parents=True, exist_ok=True)
    written, names, model_ids = [], set(), set()
    wanted, missing = with_proxied(wanted, fxrs)
    if missing:
        say("  fxr: %d proxied effects not in the banks: %s" % (len(missing), " ".join(map(str, sorted(missing)))))
    for fid in sorted(wanted):
        data = fxrs.get(fid)
        if data is None:
            continue
        (fxr_dir / ("f%d.fxr" % fid)).write_bytes(data)
        res = reslists.get(fid, [])
        (fxr_dir / ("f%d.res" % fid)).write_text("\n".join(res) + "\n", encoding="utf-8")
        for entry in res:
            base = PureWindowsPath(entry).name.lower().rsplit(".", 1)[0]
            if base in textures:
                names.add(base)
            m = re.match(r"s(\d+)$", base)
            if m and entry.lower().endswith((".sib", ".flver")):
                model_ids.add(int(m.group(1)))
        written.append(fid)
    models = load_models(model_ids)
    materials = material_textures()
    for mid, data in sorted(models.items()):
        parts = flver_parts(data, materials)
        write_model(fxr_dir / ("m%d.mesh" % mid), parts)
        names.update(p[0] for p in parts if p[0] in textures)
    say("  fxr: %d of %d models" % (len(models), len(model_ids)))
    moving = set().union(*(animated_models(fxrs[f]) for f in written)) if written else set()
    binders = load_model_animations({b for _, b, _ in moving})
    for mid, binder, animation in sorted(moving):
        files = binders.get(binder, {})
        skeleton = files.get("s%d_skeleton.hkx" % binder)
        clip = files.get("s%d_a000_%06d.hkx" % (binder, animation))
        if mid not in models or skeleton is None or clip is None:
            say("  fxr: model %d has no animation %d" % (mid, animation))
            continue
        write_poses(fxr_dir / ("m%d_%d.poses" % (mid, animation)), *model_poses(models[mid], skeleton, clip))
    say("  fxr: %d animations" % len(moving))
    for name in sorted(names):
        (tex_dir / (name + ".dds")).write_bytes(textures[name])
    header = "# GENERATED by scripts/er_vfx/bake.py from the owner's Elden Ring files. Do not commit.\n"
    (fxr_dir / "index.txt").write_text(header + "\n".join("f%d" % f for f in written) + "\n", encoding="utf-8")
    say("  fxr: %d effect files, %d textures" % (len(written), len(names)))
    return written



def main(argv):
    out_dir = DEFAULT_OUT
    with_sound = True
    fxr_only = False
    i = 0
    while i < len(argv):
        if argv[i] == "--out":
            out_dir = Path(argv[i + 1])
            i += 1
        elif argv[i] == "--no-sound":
            with_sound = False
        elif argv[i] == "--fxr-only":
            fxr_only = True
        i += 1
    out_dir.mkdir(parents=True, exist_ok=True)
    say("reading params, TAEs and the player model")
    params = Params()
    taes = ash_taes()
    dmys = dummies()

    wanted_fx, wanted_bullets, wanted_sounds, misses = set(), set(), set(), {}
    cue_lines = []
    clips = 0
    spell_casts = {file: (magic_id, release) for _, magic_id, file, release in SPELLS}
    for file in sorted(taes, key=lambda f: int(f[1:])):
        table = taes[file]
        cast = spell_casts.get(int(file[1:]))
        for anim_id in sorted(table):
            if cast is not None and anim_id not in SPELL_CAST_ANIMS:
                continue
            anim = resolved(table, anim_id)
            if anim is None:
                continue
            lines = cues_of(anim, params, wanted_fx, wanted_bullets, wanted_sounds, misses)
            if cast is not None:
                # A spell's bullet is flown by the bolt that carries it (`spell` lines), not by
                # its cast clip; its cast effect glows on the catalyst until it leaves the hand.
                lines = [line for line in lines if not line.startswith("bullet ")]
                row = params.magic.get(cast[0]) or {}
                if row.get("castSfxId", -1) > 0:
                    release = SPELL_RELEASES.get((int(file[1:]), anim_id), cast[1])
                    lines.insert(0, "fx 0 %g %d %d" % (round(release / FPS, 4), row["castSfxId"], WEAPON_DMY))
                    wanted_fx.add(row["castSfxId"])
            if lines:
                cue_lines.append("clip a%03d_%06d" % (int(file[1:]), anim_id))
                cue_lines.extend(lines)
                clips += 1

    # The spells: each one's bullets (MagicParam refId<n> of refCategory bullet), the first its
    # bolt, the second its charged bolt; its fire effect; the sounds its bullets ring.
    spell_lines = []
    for name, magic_id, _file, _release in SPELLS:
        row = params.magic.get(magic_id)
        if row is None:
            misses["spells not in MagicParam"] = misses.get("spells not in MagicParam", 0) + 1
            continue
        refs = [row.get("refId%d" % i, -1) for i in range(1, 11)
                if row.get("refCategory%d" % i) == REF_BULLET and row.get("refId%d" % i, -1) > 0]
        refs = [rid for rid in dict.fromkeys(refs) if rid in params.bullet]
        if not refs:
            misses["spells with no bullet"] = misses.get("spells with no bullet", 0) + 1
            continue
        wanted_bullets.update(refs)
        launch_se, hit_se = [], []
        for rid in refs:
            b = params.bullet.get(rid)
            launch_se += ["s%09d" % b[k] for k in ("seId_Bullet1", "seId_Bullet2") if b.get(k, -1) > 0]
            if b.get("seId_Hit", -1) > 0:
                hit_se.append("s%09d" % b["seId_Hit"])
        wanted_sounds.update(launch_se + hit_se)
        fire = row.get("fireSfxId", -1)
        if fire > 0:
            wanted_fx.add(fire)
        spell_lines.append("spell %s %d magic=%d charged=%d fire=%d se=%s hit_se=%s" % (
            name, refs[0], magic_id, refs[1] if len(refs) > 1 else -1, fire if fire > 0 else -1,
            ",".join(dict.fromkeys(launch_se)) or "-", ",".join(dict.fromkeys(hit_se)) or "-"))

    # Bullets: their child and impact bullets too.
    bullet_lines = []
    seen = set()
    frontier = sorted(wanted_bullets)
    for _depth in range(MAX_BULLET_DEPTH):
        nxt = []
        for rid in frontier:
            if rid in seen or rid not in params.bullet:
                continue
            seen.add(rid)
            row = params.bullet.get(rid)
            bullet_lines.append(bullet_record(rid, row))
            for key in ("sfxId_Bullet", "sfxId_Hit"):
                if row.get(key, -1) > 0:
                    wanted_fx.add(row[key])
            for key in ("intervalCreateBulletId", "HitBulletID"):
                if row.get(key, -1) > 0:
                    nxt.append(row[key])
            for key in ("seId_Bullet1", "seId_Bullet2"):
                if row.get(key, -1) > 0:
                    wanted_sounds.add("s%09d" % row[key])
        frontier = nxt

    say("reading the effect banks")
    fxrs, reslists, textures = load_effects()
    dump_fxrs(wanted_fx, fxrs, reslists, textures, out_dir)
    if fxr_only:
        return 0
    effect_lines, used_textures, skipped = [], set(), {}
    missing_fx = []
    drawn_fx = set()
    for fid in sorted(wanted_fx):
        data = fxrs.get(fid)
        if data is None:
            missing_fx.append(fid)
            continue
        recs = emitter_records(fid, data, reslists.get(fid, []), textures, used_textures, skipped)
        if recs:
            drawn_fx.add(fid)
            effect_lines.append("fx %d" % fid)
            effect_lines.extend(recs)

    tex_dir = out_dir / "tex"
    tex_dir.mkdir(parents=True, exist_ok=True)
    for name in sorted(used_textures):
        (tex_dir / (name + ".dds")).write_bytes(textures[name])

    sound_lines, missing_sounds = ([], set(wanted_sounds))
    if with_sound:
        say("baking %d sounds" % len(wanted_sounds))
        sound_lines, missing_sounds = bake_sounds(wanted_sounds, out_dir)

    dummy_lines = ["dmy %d %s %g %g %g %g %g %g %g %g %g" % (
        ref, bone or "-", *(round(x, 4) for x in (*pos, *fwd, *up)))
        for ref, (bone, pos, fwd, up) in sorted(dmys.items())]

    header = "# GENERATED by scripts/er_vfx/bake.py from the owner's Elden Ring files. Do not commit.\n"
    (out_dir / "effects.txt").write_text(header + "\n".join(effect_lines) + "\n", encoding="utf-8")
    (out_dir / "bullets.txt").write_text(header + "\n".join(bullet_lines) + "\n", encoding="utf-8")
    (out_dir / "sounds.txt").write_text(header + "\n".join(sound_lines) + "\n", encoding="utf-8")
    (out_dir / "dummies.txt").write_text(header + "\n".join(dummy_lines) + "\n", encoding="utf-8")
    (out_dir / "spells.txt").write_text(header + "\n".join(spell_lines) + "\n", encoding="utf-8")
    # cues.txt last: the client reloads when it is newer.
    (out_dir / "cues.txt").write_text(header + "\n".join(cue_lines) + "\n", encoding="utf-8")

    say("wrote %s" % out_dir)
    say("  %d clips with cues, %d effects (%d drawn), %d bullets, %d textures, %d sounds" % (
        clips, len(wanted_fx), len(drawn_fx), len(bullet_lines), len(used_textures), len(sound_lines)))
    say("  %d spells: %s" % (len(spell_lines), " ".join(line.split()[1] for line in spell_lines)))
    if missing_fx:
        say("  %d effects not in the banks: %s" % (len(missing_fx), " ".join(map(str, missing_fx[:20]))))
    if wanted_fx - drawn_fx - set(missing_fx):
        say("  %d effects with nothing the client draws" % len(wanted_fx - drawn_fx - set(missing_fx)))
    for why, count in sorted(skipped.items(), key=lambda x: -x[1]):
        say("  left out: %d %s" % (count, why))
    for why, count in misses.items():
        say("  left out: %d %s" % (count, why))
    if missing_sounds:
        say("  %d sounds play nothing or did not convert" % len(missing_sounds))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
