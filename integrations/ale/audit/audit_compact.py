"""Compact view of audit.tsv: one block per effect, tiers merged per action.

Usage: python audit_compact.py <audit.tsv> <file filter or -> [id filter]
"""
import re
import sys

rows, cur = [], None
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.rstrip("\n").split("\t")
    if f[0] == "EFFECT":
        cur = {"id": f[1], "file": f[2], "kind": f[3], "name": f[4], "text": f[5], "tiers": {}}
        rows.append(cur)
    elif f[0].startswith("T") and cur is not None:
        cur["tiers"][f[0]] = {"first": f[1], "totals": f[2], "parts": [p for p in f[3].split(" | ") if p]}

PART = re.compile(r"^(?P<key>.*?)(?: \[(?P<detail>.*)\])?(?: x(?P<n>\d+))? @(?P<t>[\d.]+)s$")
want_file = sys.argv[2] if len(sys.argv) > 2 else "-"
want_id = sys.argv[3] if len(sys.argv) > 3 else None
for r in rows:
    if want_file != "-" and r["file"] != want_file:
        continue
    if want_id and not re.search(want_id, r["id"]):
        continue
    print(f"## {r['id']} ({'H' if r['kind'] == 'harmful' else '+'}) {r['name']}: {r['text']}")
    merged, order = {}, []
    for t in ("T1", "T3", "T5"):
        for p in r["tiers"][t]["parts"]:
            m = PART.match(p)
            if not m:
                continue
            key = m.group("key")
            if key not in merged:
                merged[key] = {}
                order.append(key)
            merged[key][t] = (m.group("detail") or "", m.group("n") or "1", m.group("t"))
    for key in order:
        d = merged[key]
        details = [d.get(t, ("-", "-", "-"))[0] for t in ("T1", "T3", "T5")]
        counts = [d.get(t, ("-", "-", "-"))[1] for t in ("T1", "T3", "T5")]
        when = next(d[t][2] for t in ("T1", "T3", "T5") if t in d)
        det = details[0] if len(set(details)) == 1 else " / ".join(details)
        cnt = "" if set(counts) == {"1"} else (" x" + (counts[0] if len(set(counts)) == 1 else "/".join(counts)))
        print(f"   {key}: {det[:150]}{cnt} @{when}s")
    tot = [r["tiers"][t]["totals"] for t in ("T1", "T3", "T5")]
    if any(tot):
        print("   totals: " + " / ".join(tot))
    if not order:
        print("   (nothing observed)")
