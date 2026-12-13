"""What Elden Ring's own files say each catalogue Ash does: every clip of its TAE, with the hits,
bullets, effects given (SpEffects) and cancel frames, and the rows behind them. Owner-run, reads the
unpacked game as `scripts/er_vfx/bake.py` does; writes game-derived numbers outside the repository.

    python scripts/ash-audit/er_facts.py <out.json>
"""
import json
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "scripts" / "er_vfx"))
import bake  # noqa: E402  (sets the donor's path too)
import param  # noqa: E402  (the donor's)
import paramdef  # noqa: E402

LUA = (ROOT / "integrations" / "ale" / "rustwrath_weapon_skills.lua").read_text(encoding="utf-8")
DODGE, ATTACK, MOVE, CANCELS = 26, 4, 11, (26, 4, 11, 115, 116)


def names(file):
    out = {}
    path = paramdef.PARAMDEX / "Names" / (file + ".txt")
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        rid, _, name = line.partition(" ")
        if rid.lstrip("-").isdigit():
            out[int(rid)] = name
    return out


def main(out_path):
    arts = sorted({int(a) for a in re.findall(r"\ber_art\s*=\s*(\d+)", LUA)}
                  | {int(a) for a in re.findall(r"^\s*\[\d+\]\s*=\s*(\d+)", re.search(
                      r"W\.SKILL_ARTS\s*=\s*\{(.*?)\n\}", LUA, re.S).group(1), re.M)})
    taes, params = bake.ash_taes(), bake.Params()
    atk = paramdef.Table("AtkParam", "AtkParam_Pc")
    sp_names, atk_names, bul_names = names("SpEffectParam"), names("AtkParam_Pc"), names("Bullet")
    rows = param.rows("SwordArtsParam")

    def attack(rid):
        row = atk.get(rid)
        if row is None:
            return None
        return dict(id=rid, name=atk_names.get(rid, ""), mv=row["atkPhysCorrection"],
                    mag=row["atkMagCorrection"], fire=row["atkFireCorrection"],
                    thun=row["atkThunCorrection"], dark=row["atkDarkCorrection"],
                    flat=[row[k] for k in ("atkPhys", "atkMag", "atkFire", "atkThun", "atkDark")],
                    poise=row["atkSuperArmorCorrection"], poise_flat=row["atkSuperArmor"],
                    stam=row["atkStamCorrection"], add=row["isAddBaseAtk"],
                    hits=[[row["hit%d_DmyPoly1" % i], row["hit%d_DmyPoly2" % i],
                           round(row["hit%d_Radius" % i], 2)] for i in range(16) if row["hit%d_Radius" % i] > 0],
                    sp=[[row["spEffectId%d" % i], sp_names.get(row["spEffectId%d" % i], "")]
                        for i in range(5) if row["spEffectId%d" % i] > 0])

    def bullet(rid, depth=0):
        row = params.bullet.get(rid)
        if row is None or depth > 4:
            return None
        out = dict(id=rid, name=bul_names.get(rid, ""), life=round(row["life"], 2), dist=round(row["dist"], 2),
                   speed=round(row["initVellocity"], 1), radius=round(row["hitRadius"], 2),
                   radius_max=round(row["hitRadiusMax"], 2), count=row["numShoot"], every=row["shootInterval"],
                   angle=row["shootAngle"], step=row["shootAngleInterval"], pierce=row["isPenetrateChr"],
                   atk=attack(row["atkId_Bullet"]),
                   sp=[sp_names.get(row["spEffectId%d" % i], row["spEffectId%d" % i]) for i in range(5)
                       if row.get("spEffectId%d" % i, -1) > 0])
        for key, child in (("child", row["intervalCreateBulletId"]), ("next", row["HitBulletID"])):
            if child > 0 and child != rid:
                out[key] = bullet(child, depth + 1)
        return out

    result = {}
    for art in arts:
        type_new, = struct.unpack_from("<H", rows[art], 0x18)
        stem = "a%d" % (600 + type_new)
        table = taes.get(stem, {})
        clips = {}
        for anim_id in sorted(table):
            anim = bake.resolved(table, anim_id)
            if anim is None:
                continue
            ev = dict(hits=[], bullets=[], sp=[], flags={}, fx=0, sounds=0)
            for e in sorted(anim.events, key=lambda e: e.start):
                n = len(e.params) // 4
                s = lambda i: e.s32(i) if i < n else 0  # noqa: E731
                t = [round(e.start, 3), round(min(e.end, 99), 3)]
                if e.type == 1:
                    j = s(2)
                    row = params.judge(j) if j >= 3000 else None
                    ev["hits"].append(t + [j, attack(row["refId"]) if row and row["refType"] == 0 else None])
                elif e.type in (bake.EV_BULLET, bake.EV_BULLET_DMY):
                    j = s(2) if e.type == bake.EV_BULLET else s(1)
                    row = params.judge(j) if j >= 3000 else None
                    if row and row["refType"] == 1:
                        ev["bullets"].append([t[0], s(0), bullet(row["refId"])])
                    else:
                        ev["bullets"].append([t[0], s(0), {"judge": j, "ref": row and row["refId"]}])
                elif e.type in (bake.EV_SPEFFECT, bake.EV_SPEFFECT2) and s(0) > 0:
                    sp = params.speffect.get(s(0)) or {}
                    ev["sp"].append(t + [s(0), sp_names.get(s(0), ""), round(sp.get("effectEndurance", 0), 1)])
                elif e.type == 0:
                    ev["flags"].setdefault(s(0), []).append(t)
                elif e.type in (bake.EV_FX, bake.EV_FX_DMY, bake.EV_BLADE_FX):
                    ev["fx"] += 1
                elif e.type in (bake.EV_SOUND, bake.EV_SOUND_DMY_A, bake.EV_SOUND_DMY_B):
                    ev["sounds"] += 1
            clips[anim_id] = ev
        result[art] = dict(tae=stem, clips=clips)
    Path(out_path).write_text(json.dumps(result))
    print(len(result), "arts")


if __name__ == "__main__":
    main(sys.argv[1])
