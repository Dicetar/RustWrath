"""The scripted part of the twelve checks in docs/souls/ash-recheck.md. Owner-run, read-only.

    python scripts/ash-audit/recheck.py <er.json from er_facts.py> <rows.tsv from audit_dump.lua> <combat folder>
"""
import collections
import json
import re
import sys
from pathlib import Path

er = json.loads(Path(sys.argv[1]).read_text())
combat = Path(sys.argv[3])
LUA = Path(__file__).resolve().parents[2] / "integrations/ale/rustwrath_weapon_skills.lua"
lua = LUA.read_text(encoding="utf-8")
missiles = dict(re.findall(r"^    \[(\d+)\] = \{([^\n]*)", re.search(r"W\.MISSILES = \{(.*?)\n\}", lua, re.S).group(1), re.M))

rows = {}
for line in Path(sys.argv[2]).read_text(encoding="utf-8").splitlines():
    f = line.split("\t")
    if f[0] == "ROW":
        rows[int(f[1])] = dict(name=f[2], own=f[4], art=f[4] if f[5] == "nil" else f[5], clip=f[6], mv=float(f[7]), area=f[9], desc=f[-1], groups=f[-2].split())

kits = {}
for path in sorted((combat / "kits").glob("*.kit")):
    acts, name = {}, None
    for line in path.read_text(encoding="utf-8").splitlines():
        w = line.split()
        if not w:
            continue
        if w[0] == "name":
            name = w[1]
            if name.startswith("Skill"):
                acts[name] = dict(hits=[])
        elif name in acts:
            if w[0] in ("source", "total", "cancel", "charge"):
                acts[name][w[0]] = w[1:] if w[0] in ("cancel", "charge") else w[1]
            elif w[0] == "hit":
                acts[name]["hits"].append([float(x) for x in w[1:4]])
        if w[0] == "end":
            name = None
    kits[path.stem] = acts

cues, clip = collections.defaultdict(list), None
for line in (combat / "er_fx/cues.txt").read_text().splitlines():
    if line.startswith("clip "):
        clip = line.split()[1]
    elif clip:
        cues[clip].append(line.split())
baked = {p.stem[1:] for p in (combat / "er_fx/fxr").glob("f*.fxr")}
sounds = {l.split()[1] for l in (combat / "er_fx/sounds.txt").read_text().splitlines() if len(l.split()) > 1}


def say(check, i, text):
    print("%2d | %3d %-28s | %s" % (check, i, rows[i]["name"], text))


for i, r in sorted(rows.items()):
    facts = er.get(r["art"])
    press = {k: a.get("Skill" + r["art"]) for k, a in kits.items()}
    srcs = collections.Counter(p["source"] for p in press.values() if p)
    if not srcs:
        say(1, i, "no clip of its own in any kit, plays " + r["clip"])
        continue
    if r["own"] != r["art"]:
        say(1, i, "plays art %s's clip, its own is %s" % (r["art"], r["own"]))
    if len([p for p in press.values() if p]) < len(kits):
        say(1, i, "missing in %d kits" % (len(kits) - sum(srcs.values())))
    if len(srcs) > 1:
        say(1, i, "weapon versions %s" % dict(srcs))
    main = srcs.most_common(1)[0][0]
    if facts is None or not facts["clips"]:
        continue
    clips = {int(k): v for k, v in facts["clips"].items()}
    base = {n for n in clips if 40000 <= n < 40100 and n % 10 < 5}
    used = {int(a["source"].split("_")[1]) for k in ("mace-two",) for n, a in kits[k].items()
            if re.match(r"Skill%s(?!\d)" % r["art"], n)}
    if base - used:
        say(2, i, "has %s, unused %s" % (sorted(base), sorted(base - used)))
    n = int(main.split("_")[1])
    ev = clips.get(n)
    kit = next(p for p in press.values() if p and p["source"] == main)
    if ev is None:
        continue
    blows = [h[0] for h in ev["hits"] if h[3] and (h[3]["mv"] > 5 or sum(h[3]["flat"]) > 0)]
    shots = [b[0] for b in ev["bullets"]]
    if str(i) in missiles:
        m = re.search(r"delay_ms = (\d+)", missiles[str(i)])
        delay = int(m.group(1)) / 1000 if m else 0.7
        say(3, i, "lands at %.2f s; game: hits %s bullets %s" % (delay, sorted(set(blows)), sorted(set(shots))))
        cancels = [float(c) / 30 for c in kit.get("cancel", []) if c != "never"]
        if cancels and min(cancels) < delay:
            say(11, i, "may be cancelled at %.2f s, before its blow at %.2f" % (min(cancels), delay))
    else:
        mine = [h[0] / 30 for h in kit["hits"]]
        if r["mv"] > 0 and len(mine) != len(set(blows)):
            say(3, i, "kit windows %s; game hits %s" % ([round(x, 2) for x in mine], sorted(set(blows))))
        if shots:
            say(9, i, "melee here, but the game also fires bullets at %s" % sorted(set(shots)))
        if r["mv"] == 0 and (blows or kit["hits"]):
            say(6, i, "no damage here, the game hits at %s" % sorted(set(blows)))
    total = sum(h[3]["mv"] / 100 + sum(h[3]["flat"]) / 100 for h in ev["hits"] if h[3])
    for b in ev["bullets"]:
        x, best = b[2], 0
        while x and "id" in x:
            a = x.get("atk")
            if a:
                best = max(best, a["mv"] / 100 + sum(a["flat"]) / 100)
            x = x.get("next") or x.get("child")
        total += best
    share = re.search(r"share=([\d.]+)", open(sys.argv[2], encoding="utf-8").read().split("ROW\t%d\t" % i)[1].split("\n")[0])
    ours = r["mv"] * (1 + float(share.group(1)) if share else 1)
    if total and not 0.8 <= ours / total <= 1.25:
        say(6, i, "total %.2f, the game's %.2f" % (ours, total))
    fx = {c[3] for c in cues[main] if c[0] == "fx"}
    if not fx:
        say(8, i, "no effect cued on " + main)
    gone = fx - baked
    if gone:
        say(8, i, "effects not baked: %s" % sorted(gone))
    heard = {c[2] for c in cues[main] if c[0] == "sound"}
    if not heard:
        say(10, i, "no sound cued on " + main)
    elif heard - sounds:
        say(10, i, "sounds not baked: %s" % sorted(heard - sounds))
