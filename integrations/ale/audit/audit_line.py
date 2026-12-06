"""One line per effect: its numbers at tier 1 / 3 / 5, markers left out.
Usage: python audit_line.py <audit.tsv> <file>..."""
import re, sys
rows, cur = [], None
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.rstrip("\n").split("\t")
    if f[0] == "EFFECT":
        cur = {"id": f[1], "file": f[2], "kind": f[3], "text": f[5], "tiers": {}}
        rows.append(cur)
    elif f[0].startswith("T") and cur is not None:
        cur["tiers"][f[0]] = [p for p in f[3].split(" | ") if p]
PART = re.compile(r"^(?P<key>.*?)(?: \[(?P<detail>.*)\])?(?: x(?P<n>\d+))? @(?P<t>[\d.]+)s$")
SKIP = ("aura_duration", "SetFaction", "DespawnOrUnsummon", ": says", ": speaks", "aura_stacks", "sfx:", "SetReactState", "AttackStop", "ClearThreat")
for r in rows:
    if r["file"] not in sys.argv[2:]:
        continue
    merged, order = {}, []
    for t in ("T1", "T3", "T5"):
        for p in r["tiers"][t]:
            m = PART.match(p)
            if not m or any(k in m.group("key") for k in SKIP):
                continue
            key = m.group("key").replace("shape ", "").replace("spell ", "")
            d = (m.group("detail") or "")
            if "_mk_" in key and d in ("0", ""):
                continue
            if key not in merged:
                merged[key] = {}
                order.append(key)
            merged[key][t] = (d[:22], m.group("n") or "1", m.group("t"))
    bits = []
    for key in order[:4]:
        d = merged[key]
        det = [d.get(t, ("-",))[0] for t in ("T1", "T3", "T5")]
        cnt = [d.get(t, ("", "-"))[1] for t in ("T1", "T3", "T5")]
        when = next(d[t][2] for t in ("T1", "T3", "T5") if t in d)
        dd = det[0] if len(set(det)) == 1 else "/".join(det)
        cc = "" if set(cnt) == {"1"} else " x" + (cnt[0] if len(set(cnt)) == 1 else "/".join(cnt))
        bits.append(f"{key}[{dd}]{cc}@{when}")
    more = f" +{len(order) - 4}" if len(order) > 4 else ""
    print(f"{r['id']} ({'H' if r['kind'] == 'harmful' else '+'}) {r['text'][:70]} => {' | '.join(bits) or 'MARKER ONLY'}{more}")
