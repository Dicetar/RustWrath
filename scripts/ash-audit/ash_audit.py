"""Build docs/souls/ash-audit.md from data: the server dump (audit_rows.tsv, from the real
rustwrath_weapon_skills.lua), every kit file the client loads, and the server's DBC files.
Usage, from integrations/ale/audit:
  python run_lua_test.py ../../../scripts/ash-audit/audit_dump.lua ../rustwrath_weapon_skills.lua > rows.tsv
  python ../../../scripts/ash-audit/ash_audit.py rows.tsv <client>/benilla-config/combat/kits \
      ../../../docs/souls/ash-audit.md
notes.md next to this script is copied in above the generated gaps."""
import collections, glob, os, re, struct, sys

ROWS, KITS, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
D = r"D:/WOW/Azerothcore_WoTLK_Rebuild/run/data/dbc/"


def load(name):
    b = open(D + name, "rb").read()
    n, f, size, ssize = struct.unpack_from("<4I", b, 4)
    recs = b[20:20 + n * size]
    strings = b[20 + n * size:]
    rows = [struct.unpack_from("<%dI" % f, recs, i * size) for i in range(n)]

    def s(off):
        e = strings.index(b"\0", off)
        return strings[off:e].decode("utf-8", "replace")
    return {r[0]: r for r in rows}, s


spells, ss = load("Spell.dbc")
vis, _ = load("SpellVisual.dbc")
kitsdbc, _ = load("SpellVisualKit.dbc")
names, ns = load("SpellVisualEffectName.dbc")
sounds, snd = load("SoundEntries.dbc")


def spell_info(sid):
    """name, visual id, missile model, sounds, kit body animations of a stock spell."""
    r = spells.get(sid)
    if not r:
        return None
    v = vis.get(r[131])
    model = names.get(v[8]) if v else None
    snds, anims = [], []
    for k in (v[1:5] if v else []):
        kit = kitsdbc.get(k)
        if not kit:
            continue
        if kit[2] not in (0xFFFFFFFF,):
            anims.append(kit[2])
        if kit[15] and kit[15] in sounds:
            snds.append("%d %s" % (kit[15], snd(sounds[kit[15]][2])))
    return {"name": ss(r[136]), "visual": r[131], "missile": ns(model[1]) if model else None,
            "sounds": snds, "anims": anims}


# Kits: every action row, per kit file.
kit_rows = collections.defaultdict(dict)   # action name -> {kit: row}
for path in sorted(glob.glob(os.path.join(KITS, "*.kit"))):
    kit = os.path.basename(path)[:-4]
    cur = None
    for line in open(path, encoding="utf-8", errors="replace"):
        if line.startswith("action "):
            cur = {"kind": line.split()[2] if len(line.split()) > 2 else "?", "hits": 0,
                   "iframes": False}
        elif cur is None:
            continue
        elif line.startswith("  name "):
            cur["name"] = line.split(None, 1)[1].strip()
            kit_rows[cur["name"]][kit] = cur
        elif line.startswith("  source "):
            cur["source"] = line.split(None, 1)[1].strip()
        elif line.startswith("  stamina "):
            cur["stamina"] = float(line.split()[1])
        elif line.startswith("  hit "):
            cur["hits"] += 1
        elif line.startswith("  iframes "):
            cur["iframes"] = True
nkits = len(glob.glob(os.path.join(KITS, "*.kit")))


def kit_summary(name):
    """How the kits carry `name`: sources (with the kits of each when not all), hits, kind."""
    per = kit_rows.get(name, {})
    if not per:
        return None
    by_src = collections.defaultdict(list)
    for kit, row in per.items():
        by_src[row.get("source", "?")].append(kit)
    hits = sorted({row["hits"] for row in per.values()})
    kinds = sorted({row["kind"] for row in per.values()})
    stam = sorted({row.get("stamina", 0) for row in per.values()})
    main = max(by_src, key=lambda s: len(by_src[s]))
    parts = ["%s (%d kits)" % (main, len(by_src[main]))]
    for src, kits in sorted(by_src.items()):
        if src != main:
            parts.append("%s: %s" % (src, " ".join(sorted(kits))))
    return {"src": "; ".join(parts), "kits": len(per), "hits": hits, "kinds": kinds, "stamina": stam}


def lua_tab(s):
    """{a=1,b={c=2}} -> dict of top-level strings."""
    if s in ("nil", ""):
        return None
    out, depth, key, buf = {}, 0, None, ""
    for ch in s[1:-1] + ",":
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        if ch == "," and depth == 0:
            k, _, v = buf.partition("=")
            out[k] = v
            buf = ""
        else:
            buf += ch
    return out


BULLET_ARTS = {204, 216, 218, 219, 226, 302, 501, 502, 503, 504, 505, 506, 507, 509, 4010, 4160,
               4180, 4190, 5050}
HIT_VFX = {"1": 57771, "2": 33002, "3": 34396, "4": 32995, "6": 70509, "blood": 36599,
           "poison": 51929}   # mirrors W.HIT_VFX
SCHOOLS = {"1": "holy", "2": "fire", "3": "nature", "4": "frost", "5": "shadow", "6": "arcane"}

rows = []
for line in open(ROWS, encoding="utf-8"):
    if not line.startswith("ROW\t"):
        continue
    f = line.rstrip("\n").split("\t")[1:]
    (sid, name, kind, er_art, borrow, clips, mv, stance, area, element, blood, poison, counter, buff,
     missile, vfx, pose, stance_art, parry, follows, follow_mv, heavy_mv, cost_scale, follow_cost,
     groups, desc) = f
    rows.append(dict(id=int(sid), name=name, kind=kind, er_art=er_art, borrow=borrow, clips=clips,
                     mv=mv, stance=stance, area=lua_tab(area), element=lua_tab(element),
                     blood=blood, poison=poison, counter=counter, buff=lua_tab(buff),
                     missile=lua_tab(missile), vfx=lua_tab(vfx), pose=pose, stance_art=stance_art,
                     parry=parry, heavy_mv=heavy_mv, cost_scale=cost_scale, follow_cost=follow_cost,
                     groups=groups, desc=desc))

gaps = collections.defaultdict(list)
lines = []
for r in rows:
    names_ = [c for c in r["clips"].split(",") if c]
    played, anim = None, None
    for c in names_:
        k = kit_summary(c)
        if k and (r["pose"] == "1" or max(k["hits"]) > 0):
            played, anim = c, k
            break
    first = names_[0] if names_ else ""
    own = "Skill%s" % r["er_art"]
    own_k = kit_summary(own) if r["er_art"] != "nil" else None
    if r["parry"] == "true":
        k = kit_summary("Parry")
        anim_cell = "real ER Parry clip on the kit's Parry row: %s" % (k["src"] if k else "unverified")
    elif played and played.startswith("Skill") and played == own:
        anim_cell = "real ER clip `%s`: %s" % (played, anim["src"])
        if anim["kits"] < nkits:
            anim_cell += "; missing in %d kits" % (nkits - anim["kits"])
    elif played and played.startswith("Skill") and own_k and max(own_k["hits"]) > 0:
        # W.SKILL_ARTS picked another Ash for its look though the skill's own also hits.
        anim_cell = "real ER clip `%s`, a design pick (`%s` hits too): %s" % (
            played, own, anim["src"])
    elif played and played.startswith("Skill"):
        anim_cell = "borrowed `%s` (own Ash %s: %s): %s" % (
            played, r["er_art"], "hitless in the kits" if own_k else "not in the kits",
            anim["src"])
        gaps["borrowed animation"].append("%d %s" % (r["id"], r["name"]))
    elif played:
        anim_cell = "kit/WoW fallback `%s` (no `%s` row with %s)" % (
            played, first, "a clip" if r["pose"] == "1" else "a hit")
        gaps["fallback animation"].append("%d %s" % (r["id"], r["name"]))
    else:
        anim_cell = "unverified: none of `%s` in the kits; the client plays Heavy1" % r["clips"]
        gaps["fallback animation"].append("%d %s" % (r["id"], r["name"]))
    if r["er_art"] in ("nil", ""):
        anim_cell += " (no ER art)"
    m = r["missile"]
    # Hits.
    if m:
        hit_cell = "server lands it (%s)" % ("burst at %s ms" % m.get("delay_ms", "700")
                                            if m.get("burst") else "on missile arrival")
    elif r["parry"] == "true":
        hit_cell = "no damage: the parry; riposte x%s stance" % r["stance"]
    elif float(r["mv"] or 0) == 0:
        hit_cell = "no damage (buff)"
    elif anim:
        hit_cell = "client hit windows: %s per kit row" % "/".join(map(str, anim["hits"]))
    else:
        hit_cell = "unverified"
    # Projectile.
    er_bullet = r["er_art"].isdigit() and int(r["er_art"]) in BULLET_ARTS
    if m and m.get("spell"):
        info = spell_info(int(m["spell"]))
        proj = "stock missile %s %s (model %s, speed %s%s)" % (
            m["spell"], info["name"], info["missile"], m.get("speed"),
            ", pierces" if m.get("pierce") else "")
    elif m and m.get("burst"):
        proj = "none (area burst)"
    else:
        proj = "none"
    if er_bullet and not m and r["parry"] != "true":
        proj += "; ER Ash fires bullets: MISSING"
        gaps["ER bullet with no server stand-in"].append("%d %s" % (r["id"], r["name"]))
    if not m and r["desc"] and re.search(r"\b(hurl|loose|fling|send|fly|flies|projectile|bolt)\b",
                                         r["desc"], re.I):
        gaps["text promises a projectile, none flies"].append("%d %s" % (r["id"], r["name"]))
    # VFX and sound.
    v = r["vfx"]
    vfx_parts, snd_parts = [], []
    for key in ("cast", "aura"):
        if v and v.get(key):
            info = spell_info(int(v[key]))
            vfx_parts.append("%s %s %s (visual %d)" % (key, v[key], info["name"], info["visual"]))
            snd_parts += info["sounds"]
            if info["anims"]:
                gaps["stand-in visual with a body animation"].append("%d %s" % (r["id"], r["name"]))
    if m and m.get("spell"):
        info = spell_info(int(m["spell"]))
        vfx_parts.append("missile visual %d" % info["visual"])
        snd_parts += info["sounds"]
        if info["anims"]:
            gaps["stand-in visual with a body animation"].append(
                "%d %s (missile %s kit anims %s)" % (r["id"], r["name"], m["spell"], info["anims"]))
    flash = (r["element"] and HIT_VFX.get(r["element"].get("school"))) \
        or (r["blood"] != "nil" and HIT_VFX["blood"]) or (r["poison"] != "nil" and HIT_VFX["poison"])
    if flash and (float(r["mv"] or 0) > 0 or m):
        info = spell_info(flash)
        vfx_parts.append("hit flash %d %s on each unit struck" % (flash, info["name"]))
        snd_parts += info["sounds"]
    if not vfx_parts:
        vfx_parts.append("none")
        if r["parry"] != "true":
            gaps["no visual effect at all"].append("%d %s" % (r["id"], r["name"]))
    vfx_cell = "; ".join(vfx_parts) + "; no ER effect (effects session)"
    snd_cell = ("stock: " + "; ".join(snd_parts)) if snd_parts else "none"
    snd_cell += "; no ER sound (effects session)"
    # Cost.
    if r["cost_scale"] == "0":
        cost = "FP 0"
    else:
        cost = "FP 8% max mana +1 +level/5 (charm-cut)"
    if anim:
        cost += "; kit stamina %s" % "/".join("%g" % s for s in anim["stamina"])
    cost += "; no cooldown"
    # Buffs, debuffs.
    bd = []
    if r["buff"]:
        bd.append("buff " + ", ".join("%s=%s" % kv for kv in r["buff"].items()))
    e = r["element"]
    if e:
        bd.append("%s %s%%" % (SCHOOLS.get(e.get("school", ""), e.get("school")),
                               int(float(e.get("share", 0)) * 100)))
        if e.get("dot_ms"):
            bd.append("burn %ss" % (int(e["dot_ms"]) // 1000))
        if e.get("slow_ms"):
            bd.append("slow %s%% %ss" % (e.get("slow_pct"), int(e["slow_ms"]) // 1000))
    if r["blood"] != "nil":
        bd.append("blood +%s" % r["blood"])
    if r["poison"] != "nil":
        bd.append("poison +%s" % r["poison"])
    bd_cell = "; ".join(bd) or "none"
    # Server effect.
    se = ["mv %s" % r["mv"], "stance x%s" % r["stance"]]
    if r["area"]:
        se.append("area %s yd %s deg" % (r["area"].get("1"), r["area"].get("2")))
    if r["counter"] == "true":
        se.append("counter hit")
    if r["stance_art"] == "true":
        se.append("stance Ash, heavy mv %s" % r["heavy_mv"])
    lines.append("| %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
        r["id"], r["name"], r["er_art"], anim_cell, hit_cell, proj, vfx_cell, snd_cell, cost,
        bd_cell, ", ".join(se)))

with open(OUT, "w", encoding="utf-8", newline="\n") as out:
    out.write("# Ash of War audit\n\n")
    out.write("Generated %s from data, not memory: the server rows of "
              "`integrations/ale/rustwrath_weapon_skills.lua` (loaded in the test harness), the %d "
              "kit files in `benilla-config/combat/kits` and the server's `Spell.dbc`, "
              "`SpellVisual*.dbc` and `SoundEntries.dbc`. Regenerate with "
              "`scripts/ash-audit/ash_audit.py` (see its header). Nothing here was seen in game.\n\n"
              % ("2026-12-10", nkits))
    notes = os.path.join(os.path.dirname(os.path.abspath(__file__)), "notes.md")
    if os.path.exists(notes):
        out.write(open(notes, encoding="utf-8").read().rstrip() + "\n\n")
    out.write("## Gaps (generated)\n\n")
    for k in sorted(gaps):
        out.write("- **%s** (%d): %s\n" % (k, len(gaps[k]), ", ".join(gaps[k])))
    out.write("\n## Per skill\n\n")
    out.write("| id | skill | ER art | animation (kits) | hits | projectile | cast/impact VFX | sound "
              "| cost | buff/debuff | server effect |\n")
    out.write("|---|---|---|---|---|---|---|---|---|---|---|\n")
    out.write("\n".join(lines) + "\n")
print(len(lines), "rows;", {k: len(v) for k, v in gaps.items()})
