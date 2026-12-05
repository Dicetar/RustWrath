# 09 — B-007: one ordinary WotLK gameplay loop

**Status (2026-12-04 audit):** Superseded — the broad B-007 loop is diced into 25 (combat), 26 (quest/loot/reward) and 27 (death/recovery), which carry its acceptance. Do not start this ticket as duplicate work.

**What to build:** accept quest → fight (normal attacks + one selected spell) → loot → progress → turn in → reconnect; plus death/recovery and one rejected action. Server AI and persistence exercised — no client-simulated damage/credit. UI surface only as the loop requires, remaining stock FrameXML gaps listed. Protocol success, UI completeness, and gameplay correctness tracked separately.

**Blocked by:** 08.

**Status:** ready-for-agent

- [ ] Full loop + death/recovery + one rejected action evidenced
- [ ] Reconnect-after-reward and reconnect-after-death checks pass
- [ ] Remaining FrameXML gap list recorded for 12
