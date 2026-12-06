"""Reads audit.tsv and prints groups of effects worth a look.

Usage: python audit_report.py <audit.tsv> [group]
"""
import collections
import sys

rows = []
cur = None
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.rstrip("\n").split("\t")
    if f[0] == "EFFECT":
        cur = {"id": f[1], "file": f[2], "kind": f[3], "name": f[4], "text": f[5], "flag": f[6], "tiers": {}}
        rows.append(cur)
    elif f[0].startswith("T") and cur is not None:
        first = None if f[1] == "never" else float(f[1])
        parts = [p for p in f[3].split(" | ") if p]
        cur["tiers"][f[0]] = {"first": first, "totals": f[2], "parts": parts}


def actions(r, tier="T3"):
    return r["tiers"][tier]["parts"]


def mechanical(parts):
    """Parts that change the game, not just tell the player something."""
    return [p for p in parts if ": says" not in p and ": speaks" not in p and ": look " not in p and "ERROR" not in p]


groups = collections.OrderedDict()
groups["not_live"] = [r for r in rows if r["flag"]]
live = [r for r in rows if not r["flag"]]
groups["never"] = [r for r in live if all(t["first"] is None for t in r["tiers"].values())]
groups["error"] = [r for r in live if any("ERROR" in p for t in r["tiers"].values() for p in t["parts"])]
groups["talk_only"] = [r for r in live if r not in groups["never"]
                       and all(not mechanical(t["parts"]) for t in r["tiers"].values())]
groups["late"] = [r for r in live if r["tiers"]["T3"]["first"] is not None and r["tiers"]["T3"]["first"] >= 1.5]

want = sys.argv[2] if len(sys.argv) > 2 else None
if not want:
    print("effects", len(rows))
    for name, items in groups.items():
        print(f"{name}: {len(items)}")
    by_file = collections.Counter(r["file"] for r in rows)
    for name, items in groups.items():
        c = collections.Counter(r["file"] for r in items)
        print(name, dict(c))
    print("files", dict(by_file))
elif want == "all":
    for r in rows:
        print(f"## {r['id']} [{r['file']}] {r['kind']} - {r['name']}: {r['text']}")
        for t in ("T1", "T3", "T5"):
            d = r["tiers"][t]
            print(f"  {t} first={d['first']} {d['totals']}")
            for p in d["parts"]:
                print("     ", p[:200])
else:
    for r in groups[want]:
        print(f"## {r['id']} [{r['file']}] {r['kind']} - {r['name']}: {r['text']}")
        d = r["tiers"]["T3"]
        print(f"  T3 first={d['first']} {d['totals']}")
        for p in d["parts"][:8]:
            print("     ", p[:220])
