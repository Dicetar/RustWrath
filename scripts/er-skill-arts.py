"""Elden Ring Ash of War, cast and horseback clips for RustWrath. Owner-run only.

Design: docs/superpowers/specs/2026-12-10-ash-of-war-animations-design.md.

Wraps the donor's own tools (D:/Projects/elden-ring-combat-rewrite-reference/tools) without editing
them. Run it after the donor's `extract.py`, with the same environment (ER_GAME_DIR, ER_FILES):

    python scripts/er-skill-arts.py extract   # appends `fn skill`, `fn cast`, `fn ride` to src/sim/extracted.rs
    python scripts/er-skill-arts.py bake      # bakes assets/player_anims.bin with the skill clips

`extract` writes one `ActionDef` per weapon, grip, art and step into a generated `fn skill` table
at the end of the donor's `extracted.rs` (replacing any table an earlier run appended). The kit
importer (`crates/benilla-combat-core/src/kit_import.rs`) turns them into kit actions named
`Skill<art>` (the press). `fn cast` holds the catalyst's cast motions, the same for every weapon,
which become `Cast<file>Quick1` and the like. `fn ride` holds each weapon type's horseback swings
(`RideLight1` and the like, `kit_import::ride_name`). `bake` runs the donor's `bake_anims.py` with
all of these clips added. Both read the skill pack `c0000_a9x`, which
the donor's tools leave out. Everything written is game-derived and stays on the owner's machine.
"""
import os
import re
import struct
import sys
from pathlib import Path

DONOR = Path(os.environ.get("ER_DONOR", r"D:/Projects/elden-ring-combat-rewrite-reference"))
sys.path.insert(0, str(DONOR / "tools"))

import extract  # noqa: E402  (the donor's, from DONOR/tools)
import param  # noqa: E402  (the donor's)

# The packs that hold the skill TAE files' clips: a6xx..a8xx in c0000_a9x, and the Ashes of
# c0000_dlc01 (Dryleaf Whirlwind's a858, Wings of the Crucible's a856), which the donor does not
# read. They are read after the donor's packs, so a clip that is in both keeps the donor's copy.
SKILL_PACKS = ("c0000_a9x", "c0000_dlc01")
SKILL_PACK = SKILL_PACKS[0]

# The catalyst's cast motions: each spell's own TAE file (a4xx, its clips in SKILL_PACK), which
# `crates/benilla-souls/src/cast_motion.rs` plays: Glintstone Pebble 401, Glintstone Cometshard 402,
# Comet Azur 407, Flame Sling 417, Wrath of Gold 429, Flame Grant Me Strength 431, Heal 434 and
# Lightning Spear 436. 045000 is the start (from the idle to the raised catalyst), 045010 the
# charged cast, 045011 the quick one (a file without it has one cast for both), 04502x and 04503x
# the repeats of a chain, 045012 Heal's and Comet Azur's own hold loop. (The `a00` 05xxxx clips are
# item use - eating and drinking - not casts.)
#
# A cast's rows in the generated `fn cast` table: (file, step) -> clip. Steps 1, 2 and 3 are the
# quick casts of a chain, 10 the charged one (`kit_import::cast_name`).
CAST_STEPS = {
    (401, 1): 45010, (401, 2): 45020, (401, 3): 45030,
    (402, 1): 45011, (402, 2): 45021, (402, 3): 45031, (402, 10): 45010,
    (417, 1): 45011, (417, 10): 45010,
    (429, 1): 45011, (429, 10): 45010,
    (431, 1): 45010,
    (434, 1): 45011,
    (436, 1): 45011, (436, 10): 45010,
}
CAST_HOLDS = ((401, 45000), (402, 45000), (417, 45000), (429, 45000), (431, 45000), (434, 45000),
              (436, 45000), (434, 45012), (407, 45010), (407, 45011), (407, 45012))
# The bows (a044 longbow, a051 shortbow): release and recovery, draw, draw in a chain, hold loop.
# The crossbow (a046): fire, aim and reload. Their two-handed stances' idle and locomotion
# (EquipParamWeapon 0xF1): 14 for the bows, 16 for the crossbow, which have no guard.
RANGED_CLIPS = tuple((file, anim) for file in (44, 51) for anim in (36000, 36010, 36011, 36020)) + tuple(
    (46, anim) for anim in (37000, 37010, 37020, 37030, 37040))
RANGED_STANCES = tuple((file, anim) for file in (14, 16) for anim in (
    0, 20000, 20001, 20002, 20003, 20100, 20101, 20102, 20103, 20200, 22100, 22101, 22102, 22103))
# Every clip above, as `bake` takes it; baked with the skill clips, as `a<file>_<id>`.
CAST_CLIPS = tuple(dict.fromkeys(
    ("a%02d" % file, anim) for file, anim in (
        CAST_HOLDS + tuple((file, anim) for (file, _step), anim in CAST_STEPS.items())
        + RANGED_CLIPS + RANGED_STANCES)))

# The horseback swings, in every melee weapon type's own TAE file
# (docs/superpowers/specs/2026-12-14-mounted-combat-design.md): 038000 to 038020 the light chain down
# the right side, 038100 the heavy dragged alongside and 038110 its quick version; 0390xx and 0391xx
# the same down the left, with the same right-hand weapon. A rider holds every weapon in one hand, so
# both grips' kits carry the same rows.
RIDE_CLIPS = (38000, 38010, 38020, 38100, 38110, 39000, 39010, 39020, 39100, 39110)

# The arts every kit carries, by SwordArtsParam id: every art the server's skill catalogue names
# (`er_art = <id>` and `W.SKILL_ARTS` in integrations/ale/rustwrath_weapon_skills.lua), so any
# weapon can play any skill its moveset group allows. An art with no TAE file, no clip or no hit
# in the unpacked packs is left out, and its skill plays its fallback clip.
CATALOGUE = Path(__file__).resolve().parent.parent / "integrations" / "ale" / "rustwrath_weapon_skills.lua"


def catalogue_arts(path=CATALOGUE):
    text = path.read_text(encoding="utf-8")
    arts = {int(art) for art in re.findall(r"\ber_art\s*=\s*(\d+)", text)}
    picks = re.search(r"W\.SKILL_ARTS\s*=\s*\{(.*?)\n\}", text, re.S)
    if picks:
        arts |= {int(art) for art in re.findall(r"\[\d+\]\s*=\s*(\d+)", picks.group(1))}
    return sorted(arts)


def skill_arts(text):
    """skill id -> the art it plays: its `W.SKILL_ARTS` pick, else its `er_art`."""
    own = {
        int(skill): int(art)
        for skill, art in re.findall(
            r"^\s*\[(\d+)\]\s*=\s*\{\s*key\s*=.*?\ber_art\s*=\s*(\d+)", text, re.M
        )
    }
    picks = re.search(r"W\.SKILL_ARTS\s*=\s*\{(.*?)\n\}", text, re.S)
    if picks:
        own.update(
            (int(skill), int(art))
            for skill, art in re.findall(r"\[(\d+)\]\s*=\s*(\d+)", picks.group(1))
            if int(skill) in own
        )
    return own


def missile_arts(path=CATALOGUE):
    """The arts only projectile skills play (`W.MISSILES`). The server lands their projectile, so
    their press is the cast that fires it (40000), hit or not: Glintblade Phalanx's blades and
    Glintstone Pebble's bolt are cued there, and 40010 is the follow-up strike. An art a melee
    skill also plays keeps the press that hits."""
    text = path.read_text(encoding="utf-8")
    own = skill_arts(text)
    block = re.search(r"W\.MISSILES\s*=\s*\{(.*?)\n\}", text, re.S)
    missiles = set()
    if block:
        missiles = {int(skill) for skill in re.findall(r"\[(\d+)\]\s*=\s*\{", block.group(1))}
    melee = {art for skill, art in own.items() if skill not in missiles}
    return {art for skill, art in own.items() if skill in missiles} - melee


def follow_arts(path=CATALOGUE):
    """The arts whose follow-up the server knows (`W.PLAYS` rows with a `follow`): theirs is
    written even when its clip has no hit of its own (Thunderbolt's second bolt)."""
    text = path.read_text(encoding="utf-8")
    own = skill_arts(text)
    plays = re.search(r"\nW\.PLAYS\s*=\s*\{(.*?)\n\}", text, re.S)
    rows = re.findall(r"(?ms)^    \[(\d+)\] = \{(.*?)(?=^    \[|\Z)", plays.group(1)) if plays else ()
    return {own[int(skill)] for skill, row in rows if "follow =" in row and int(skill) in own}


# SwordArtsParam's swordArtsTypeNew (u16): an art's TAE file is a(600 + it), with 40xxx ids
# (docs/superpowers/specs/2026-12-10-ash-of-war-tae-list.md). a(100 + it) is not an Ash: it holds a
# weapon moveset's light and heavy attacks.
TYPE_NEW_OFFSET = 0x18

# The table's step ids, and the kit names the importer gives them (`kit_import::skill_name`).
PRESS, HOLD, ENTER, FOLLOW, BACK, LEFT, RIGHT = 30500, 30501, 30502, 30510, 30581, 30582, 30583
RELEASE, RELEASE2, FOLLOW2, FOLLOW3, RELEASE_FOLLOW = 30505, 30506, 30520, 30530, 30516
STEPS = [
    (PRESS, ""),
    (HOLD, "Hold"),
    (ENTER, "Enter"),
    (RELEASE, "Release"),
    (RELEASE2, "Release2"),
    (FOLLOW, "Follow"),
    (FOLLOW2, "Follow2"),
    (FOLLOW3, "Follow3"),
    (RELEASE_FOLLOW, "ReleaseFollow"),
    (BACK, "Back"),
    (LEFT, "Left"),
    (RIGHT, "Right"),
]

# An Ash's layouts in a(600 + t), as (table step, candidate base ids, whether it must hit): the
# first candidate that exists (and hits, where it must) is taken. A press that must hit and finds
# none on any weapon is written without one (a pose or buff Ash: War Cry, Golden Vow, Endure).
# - A stance (it has 40050): 40050 enters, 40051 is the hold loop, 40060 the light attack and
#   40070 the heavy one (Square Off, Unsheathe, Wild Strikes, Overhead and Wing Stance).
# - A step (40080..40083 with no 40000; Quickstep, Bloodhound's Step): forward, back, left, right,
#   from their root motion.
# - Else the press is 40000 (Stamp's 40000 has no hit; its strike is 40010), and `continuations`
#   finds what it runs into.
STANCE = [
    (ENTER, (40050,), False),
    (HOLD, (40051,), False),
    (PRESS, (40060,), True),
    (FOLLOW, (40070,), True),
]
STEP = [
    (PRESS, (40080,), False),
    (BACK, (40081,), False),
    (LEFT, (40082,), False),
    (RIGHT, (40083,), False),
    (FOLLOW, (40010,), True),
]
STRIKE = [(PRESS, (40000, 40010), True)]
# A projectile Ash's (`missile_arts`): the press is the cast, 40000, with or without a hit.
MISSILE = [(PRESS, (40000, 40010), False)]

# TimeAct events 66 and 67 apply a SpEffect for a stretch of the clip. These say when a clip may go on
# into another:
# - 100285: the key let go here swaps the press for 40001, the quick version (Carian Grandeur);
#   100286, the stretch after it, for 40002 (its second stage).
# - 100050 to 100053: the next press of the skill goes on to the follow-up.
# - 100660: the fall of a leap (Ground Slam), looped until the body lands, which plays 40004.
EVENTS_SPEFFECT = (66, 67)
SP_RELEASE, SP_RELEASE2, SP_FALL = (100285,), (100286,), (100660,)
SP_COMBO = (100050, 100051, 100052, 100053)
# The shortest release window written (frames): Carian Sovereignty's is two, which a slow frame
# could step over.
RELEASE_FRAMES = 8.0

# A weapon type's own version of an Ash's clip is the base id + 100 × wepmotionCategory
# (EquipParamWeapon byte 0xE7) when the TAE has it: 42400 twinblade (24), 44200 fists (42), 45800
# backhand blade (58), 4470x/4480x shields (47/48). Blocks 2, 3 and 59 (40200, 40300, 45900) fit
# no category RustWrath uses and are never picked.
UNEXPLAINED_CATEGORIES = (2, 3, 59)

BEGIN = "// BEGIN skill arts: GENERATED by RustWrath scripts/er-skill-arts.py. Do not edit."
END = "// END skill arts"
CAST_BEGIN = "// BEGIN casts: GENERATED by RustWrath scripts/er-skill-arts.py. Do not edit."
CAST_END = "// END casts"
RIDE_BEGIN = "// BEGIN rides: GENERATED by RustWrath scripts/er-skill-arts.py. Do not edit."
RIDE_END = "// END rides"


def kit_name(art, suffix):
    return "Skill%d%s" % (art, suffix)


def weapons(src):
    out = []
    for name, row_id in extract.WEAPONS:
        info = src.weapon(row_id)
        info["name"] = name
        info["blade"] = extract.BLADES[name]
        out.append(info)
    return out


def playable(src, file, anim_id):
    return src.anim(file, anim_id) is not None and src.hkx_name(file, anim_id) is not None


def typed_anim(src, file, base, category):
    """The clip a weapon of this motion category plays for `base`: its type's version, else the
    base itself. An Ash's 40xxx ids have no two-handed offset; both grips play the same clip."""
    if category not in UNEXPLAINED_CATEGORIES:
        own = base + 100 * category
        if playable(src, file, own):
            return own
    return base if playable(src, file, base) else None


def art_files(src, rows):
    """art -> (TAE file, layout) for every catalogue art whose a(600 + t) has any clip of its
    layout. The others are left out."""
    out = {}
    missiles = missile_arts()
    for art in catalogue_arts():
        row = rows.get(art)
        if row is None:
            continue
        (type_new,) = struct.unpack_from("<H", row, TYPE_NEW_OFFSET)
        file = "a%d" % (600 + type_new)
        if playable(src, file, 40050):
            layout = STANCE
        elif playable(src, file, 40080) and not playable(src, file, 40000):
            layout = STEP
        elif art in missiles:
            layout = MISSILE
        else:
            layout = STRIKE
        if any(playable(src, file, base) for _step, bases, _hit in layout for base in bases):
            out[art] = (file, layout)
    return out


# BehaviorParam_PC ids of a hit: the weapon's own are 100000000 + variation × 1000 + judge (the
# donor's `Source.judge`). An Ash's judges are 3000 and up: judge J calls (J // 1000) × 100000000 +
# variation × 1000 + J % 1000, for the weapon's variation, its class's, or shared (variation 0).
# Judge 3700 of Square Off is 300000700, "Shared [AOW] Square Off"; 3000 of Lion's Claw is
# 300000000; 4011 of Spinning Strikes is 400000011; the DLC's 6060 is 600000060; Loretta's Slash's
# 3441 has only class rows (301000441, 301600441, ...). The weapon's own rows are not tried for
# them: 100000000 + variation × 1000 + 3xxx is another variation's row.
SKILL_JUDGE_BASE = 3000


def skill_row(src, variation, judge_id):
    for var in (variation, variation // 100 * 100, 0):
        row = src.behavior.get(judge_id // 1000 * 100000000 + var * 1000 + judge_id % 1000)
        if row is not None:
            return row
    return None


def skill_judge(src, donor_judge):
    """`Source.judge` with an Ash's judges read from the skill rows, as the donor reads its own.

    A weapon with no row of its own for a judge borrows the row of the first weapon (in
    `extract.WEAPONS` order) that has one: a weapon type the Ash is native to. Loretta's Slash has
    rows only for the polearms (3441: 301600441 for the Short Spear's class, ...). Prayerful Strike's
    judge 2 exists only for the greatswords, hammers, greataxes and colossal weapons, and is a
    marker with no motion value."""
    natives = [src.weapon(row_id)["variation"] for _name, row_id in extract.WEAPONS]

    def judge(variation, judge_id):
        got = own_judge(variation, judge_id)
        for native in natives:
            if got is not None:
                break
            got = own_judge(native, judge_id)
        return got

    def own_judge(variation, judge_id):
        if judge_id < SKILL_JUDGE_BASE:
            return donor_judge(variation, judge_id)
        row = skill_row(src, variation, judge_id)
        if row is None:
            return None
        (ref_id,) = struct.unpack_from("<i", row, 0x0C)
        (stamina,) = struct.unpack_from("<i", row, 0x14)
        atk = src.atk.get(ref_id)
        if atk is None:
            return None
        (mv,) = struct.unpack_from("<H", atk, 0x3E)
        (stam_dmg,) = struct.unpack_from("<H", atk, 0x46)
        (hit_stop,) = struct.unpack_from("<f", atk, 0x14)
        (anchor,) = struct.unpack_from("<h", atk, 0x2C)
        return (stamina, mv / 100.0, stam_dmg / 100.0, hit_stop, extract.BLADE_RADIUS,
                10000 <= anchor < 11000)

    return judge


def gather_skills(src):
    """(weapon index, two_hand, art, step, literal, file, anim id) for every usable step."""
    donor_judge = src.judge
    src.judge = skill_judge(src, donor_judge)
    try:
        return gather_steps(src)
    finally:
        src.judge = donor_judge


def pick(src, art, file, step, bases, must_hit, weapon):
    """(base id, anim id, literal) of the first candidate that plays for the weapon (and hits, if
    it must)."""
    suffixes = dict(STEPS)
    for base in bases:
        anim_id = typed_anim(src, file, base, weapon["category"])
        if anim_id is None:
            continue
        literal = extract.action_def(
            src, kit_name(art, suffixes[step]), file, anim_id, weapon["variation"], span=weapon["blade"]
        )
        if literal and (not must_hit or "hits: &[]" not in literal):
            return base, anim_id, literal
    return None


def sp_window(src, file, anim_id, ids):
    """(from, to) in frames over every stretch the clip applies one of `ids`, or None."""
    anim = src.anim(file, anim_id)
    spans = [(extract.frames(e.start), extract.frames(e.end)) for e in (anim.events if anim else ())
             if e.type in EVENTS_SPEFFECT and e.s32(0) in ids]
    return (min(a for a, _ in spans), max(b for _, b in spans)) if spans else None


def opens_in(literal, window):
    """`literal` with `window` as its `charge`: the stretch of the clip before it in which it takes
    over (an Ash's own clips charge nothing)."""
    charge = "Some((%.1f, %.1f))" % window if window else "None"
    return re.sub(r"charge: (?:None|Some\(\([^)]*\)\))", lambda _m: "charge: " + charge, literal, count=1)


def cut_at(literal, frame):
    """`literal` ended at `frame`: its length and root motion."""
    frame = int(round(frame))
    literal = re.sub(r"total: [\d.]+", "total: %.1f" % frame, literal, count=1)
    head, motion = literal.rsplit("motion: &[", 1)
    rows = re.findall(r"\[[^\[\]]*\]", motion)
    return head + "motion: &[" + ", ".join(rows[: frame + 1]) + "] }"


def never_cancels(literal):
    return all("cancel_%s: NEVER" % kind in literal for kind in ("light", "heavy", "dodge"))


def continuations(src, art, file, weapon, press, served):
    """[(step, anim id, literal)] after `press` (base, anim id, literal): the clips it runs into.
    `served`: the server knows the follow-up, so a hitless one counts."""
    out = []

    def add(step, base, must_hit, window):
        got = pick(src, art, file, step, (base,), must_hit, weapon)
        if got is not None:
            out.append((step, got[1], opens_in(got[2], window)))
        return got

    for step, base, ids in ((RELEASE, 40001, SP_RELEASE), (RELEASE2, 40002, SP_RELEASE2)):
        window = sp_window(src, file, press[1], ids)
        if window:
            add(step, base, False, (window[0], max(window[1], window[0] + RELEASE_FRAMES)))
    # A press nothing can cut short runs into its ending by itself: Charging Rush's blow (its hold
    # loop 40003 strikes while the key is down), a leap's landing.
    if never_cancels(press[2]) and playable(src, file, 40004):
        add(HOLD, 40003, True, None)
        add(FOLLOW, 40004, False, None)
        return out
    for base in (40010, 40020):
        if base == press[0]:
            continue
        follow = add(FOLLOW, base, not served, sp_window(src, file, press[1], SP_COMBO))
        if follow is None:
            continue
        # The third cut, and on from it back to the second (Storm Blade goes on and on). Where the
        # second goes nowhere, 40020 is the quick version's own follow-up (Carian Sovereignty).
        on = sp_window(src, file, follow[1], SP_COMBO)
        released = next((anim for step, anim, _ in out if step == RELEASE), None)
        if base == 40010 and released is not None:
            add(RELEASE_FOLLOW, 40020, not served, sp_window(src, file, released, SP_COMBO))
        elif base == 40010 and on:
            third = add(FOLLOW2, 40020, not served, on)
            again = third and sp_window(src, file, third[1], SP_COMBO)
            if again:
                add(FOLLOW3, 40010, not served, again)
        break
    return out


def gather_steps(src):
    rows = []
    files = art_files(src, param.rows("SwordArtsParam"))
    served = follow_arts()
    armed = weapons(src)
    for art, (file, layout) in files.items():
        _step, press_bases, must_hit = next(row for row in layout if row[0] == PRESS)
        presses = [pick(src, art, file, PRESS, press_bases, must_hit, weapon) for weapon in armed]
        if not any(presses):
            # No weapon has a press with a hit: a pose or buff Ash. Its press plays with no hit.
            presses = [pick(src, art, file, PRESS, press_bases, False, weapon) for weapon in armed]
        for index, (weapon, press) in enumerate(zip(armed, presses)):
            steps = []
            if press is not None:
                fall = sp_window(src, file, press[1], SP_FALL)
                if fall:
                    press = (press[0], press[1], cut_at(press[2], fall[0]))
                steps.append((PRESS, press[1], press[2]))
            if layout is STANCE or layout is STEP:
                for step, bases, hit in layout:
                    if step == PRESS or (step == FOLLOW and layout is STEP and art not in served):
                        continue
                    got = pick(src, art, file, step, bases, hit, weapon)
                    if got is None:
                        continue
                    literal = got[2]
                    if step == FOLLOW and layout is STEP and press is not None:
                        literal = opens_in(literal, sp_window(src, file, press[1], SP_COMBO))
                    steps.append((step, got[1], literal))
            elif press is not None:
                steps += continuations(src, art, file, weapon, press, art in served)
            for step, anim_id, literal in steps:
                for two_hand in (False, True):
                    rows.append((index, two_hand, art, step, literal, file, anim_id))
    return rows


def gather_casts(src):
    """(file, step, literal) for every row of CAST_STEPS. A cast has no hit of its own (the spell
    does the hitting), so any weapon's variation reads the same row."""
    variation = src.weapon(extract.WEAPONS[0][1])["variation"]
    rows = []
    for (file, step), anim_id in CAST_STEPS.items():
        literal = extract.action_def(src, "Cast%d" % file, "a%d" % file, anim_id, variation)
        if literal is None or "hits: &[]" not in literal:
            print("  (cast a%d_%06d left out: %s)" % (file, anim_id, "no clip" if literal is None else "it hits"))
            continue
        rows.append((file, step, literal))
    return rows


def gather_rides(src):
    """(weapon index, clip, literal, file) for every horseback swing a weapon type has."""
    rows = []
    for index, weapon in enumerate(weapons(src)):
        file = "a%d" % weapon["category"]
        for anim_id in RIDE_CLIPS:
            if not playable(src, file, anim_id):
                continue
            literal = extract.action_def(
                src, "Ride%d" % anim_id, file, anim_id, weapon["variation"], span=weapon["blade"]
            )
            if literal is None or "hits: &[]" in literal:
                print("  (ride %s_%06d of %s left out: no hit)" % (file, anim_id, weapon["name"]))
                continue
            rows.append((index, anim_id, literal, file))
    return rows


def add_packs(module):
    module.PACKS = module.PACKS + tuple(pack for pack in SKILL_PACKS if pack not in module.PACKS)


def source():
    add_packs(extract)
    return extract.Source()


def run_extract():
    src = source()
    rows = gather_skills(src)
    casts = gather_casts(src)
    rides = gather_rides(src)
    out_path = extract.OUT
    text = out_path.read_text(encoding="utf-8")
    # The tables stand at the end of the file, the skills first.
    if BEGIN in text:
        text = text[: text.index(BEGIN)].rstrip("\n") + "\n"
    table = [
        "",
        BEGIN,
        "/// Ash of War steps: (weapon, two_hand, art, one-handed step id). Read by RustWrath's kit importer.",
        "#[rustfmt::skip]",
        "#[allow(dead_code)]",
        "pub fn skill(weapon: usize, two_hand: bool, art: u32, step: u32) -> Option<ActionDef> {",
        "    Some(match (weapon, two_hand, art, step) {",
    ]
    for index, two_hand, art, step, literal, _file, _anim_id in rows:
        table.append("        (%d, %s, %d, %d) => %s," % (index, str(two_hand).lower(), art, step, literal))
    table += ["        _ => return None,", "    })", "}", END, ""]
    table += [
        CAST_BEGIN,
        "/// Cast motions: (spell file, step: 1 to 3 the quick casts, 10 the charged one).",
        "#[rustfmt::skip]",
        "#[allow(dead_code)]",
        "pub fn cast(file: u32, step: u32) -> Option<ActionDef> {",
        "    Some(match (file, step) {",
    ]
    table += ["        (%d, %d) => %s," % row for row in casts]
    table += ["        _ => return None,", "    })", "}", CAST_END, ""]
    table += [
        RIDE_BEGIN,
        "/// Horseback swings: (weapon, clip id). Both grips ride with one hand.",
        "#[rustfmt::skip]",
        "#[allow(dead_code)]",
        "pub fn ride(weapon: usize, clip: u32) -> Option<ActionDef> {",
        "    Some(match (weapon, clip) {",
    ]
    table += ["        (%d, %d) => %s," % row[:3] for row in rides]
    table += ["        _ => return None,", "    })", "}", RIDE_END, ""]
    out_path.write_text(text + "\n".join(table), encoding="utf-8", newline="\n")
    arts = sorted({row[2] for row in rows})
    missing = [art for art in catalogue_arts() if art not in arts]
    print("appended", len(rows), "skill steps for arts", arts, "with", len(casts), "casts and",
          len(rides), "horseback swings to", out_path)
    if missing:
        print("  (no a(600+t) clip found, so they play their fallback clip:", missing, ")")


def run_bake():
    src_holder = {}
    import bake_anims  # the donor's

    add_packs(bake_anims)
    add_packs(extract)
    donor_wanted = bake_anims.wanted_clips

    def wanted_clips(src, gathered=None):
        wanted = donor_wanted(src, gathered)
        src_holder["src"] = src
        extra = [(file, anim_id) for *_rest, file, anim_id in gather_skills(src)]
        extra += [(file, anim_id) for file, anim_id in CAST_CLIPS if src.hkx_name(file, anim_id)]
        extra += [(file, anim_id) for _index, anim_id, _literal, file in gather_rides(src)]
        return list(dict.fromkeys(wanted + extra))

    bake_anims.wanted_clips = wanted_clips
    bake_anims.main()


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "extract":
        run_extract()
    elif command == "bake":
        run_bake()
    else:
        sys.exit("usage: python scripts/er-skill-arts.py extract|bake")
