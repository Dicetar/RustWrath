# A live-change subject for tickets 10 and 30: an `item_template` replace

Status: **proposed, for owner decision.** No code, no server change, no run.
Date: 2026-12-07. Author: OpenCode / DeepSeek.
Base: `origin/main` `93aceedce`; contract read at `integrations/native/rw_native/CONTRACT.md`.

## Why this note

Tickets 10 (A→B→rollback on a running server) and 30 (WM selects A or B and rolls back) lost
their subject when the owner scrapped Spellwright on 2026-12-05
(`docs/baseline/owner-decisions.md:101`). They need a live-changeable behaviour whose apply and
rollback are already proven on BridgeLab. The H01 live-template loader is that subject: it is
running (v5, accepted 2026-12-03) and its item path has visible evidence — item 810900 was
renamed in the DB and re-applied, and the owner's RustWrath client showed the new name on hover
without a relog (`.scratch/project-b/handoffs/2026-12-03-h01-finish.md`, "Remaining checks").

## The proposed subject

**A `item_template` row replace, A→B→A, on a spare-band test item.**

| Piece | Proposal |
|---|---|
| Table | `item_template` — the only H01 table whose row may be **replaced** in place (`CONTRACT.md`, "Table: item_template": overwrite in place, the map node does not move, live `Item` objects read the new values) |
| Entry | `861000` (spare band 860000-899999; 860000/860001 are the test crate and dummy, 810900 is Firna's existing blade — leave all three alone) |
| A (baseline) | `name = "Ledger Sample A"`, one known stat word (e.g. `stat_type1 = 36` haste, `stat_value1 = 5`), quality and icon unchanged |
| B (change) | `name = "Ledger Sample B"`, `stat_value1 = 8` — a visible name and stat change, same item class and slot so nothing else re-rolls |
| Rollback | write A's row back and upsert it; the same replace path restores A |
| Notice | the bridge's `rw_native_apply("item_template", 861000)` sends `RWNATIVE item_template 861000`; H01-07 drops the client's cached record (`CONTRACT.md`, "Telling clients") |
| Selector (ticket 30) | WM's H01-08 lane: `wm_content_upsert_request` + `wm.items.live_publish --mode apply` already published item 910016 live on 2026-12-03; publishing draft A or draft B is the A/B selection, re-publishing A is the rollback |

### Why `item_template` and not the enchant row

`spellitemenchantment_dbc` is **insert-only** and a replace is refused
(`CONTRACT.md`: "enchant <n> is already loaded; enchant replays are not supported") because
applied items cache the enchant. An enchant can be inserted live (H01-06, enchant 100600), but it
cannot be changed and changed back, so it cannot carry ticket 10's A→B→A rollback. It stays a
useful adjacent check (tooltip text via the `RWROW` channel), not the subject.

## Run sheet the owner would execute

1. Record `worldserver` PID, exe path and SHA-256, `rw_native.version()` and
   `rw_native.abi()` (exe/PDB identity) before anything changes.
2. Insert A's `item_template` row in the world DB, then `rw_native_apply("item_template", 861000)`.
   Give it to the character; hover it in the client: name and `+5` show (A).
3. Write B's row in the DB, upsert and notice. Hover again: the name and `+8` show (B), and the
   held item reads B on its next query because the template node was replaced in place.
4. Rollback: write A's row back, upsert and notice. Hover: A again.
5. Invalid B: delete the row, then upsert. The call returns `nil, "no item_template row for 861000"`,
   logs the refusal, and **A stays live and usable** (no store mutation on refusal).
6. Record PID and exe SHA-256 again — identical. File the proof packet in the
   `LIVE_PROOF_BACKLOG` house style with the four points (A seen, B seen, rollback seen, no
   restart) and the two hashes.

## What this proves, and what it does not

Proves for ticket 10: apply B while the server runs, a visible B, a visible rollback to A, an
unchanged PID and binary identity, a refused invalid B with A still usable, and no restart.
Proves for ticket 30: WM's own typed lane performs the apply and the rollback without a rebuild,
so the selection is WM-owned, not a hand-run ALE call.

Does **not** prove ticket 10's Spellwright-shaped half: "the running A instance completes on A
while newly purchased B executes". An `item_template` row is read-through — a replace is seen by
every reader on its next query, and there is no per-instance revision pin. If the owner needs that
in-flight-pin semantic, only the client content revision path (ticket 32) or a server-side
revision system can express it; the item subject should then be accepted as the no-restart and
rollback proof only, with the pin recorded as a different gate.

Known limits, all already recorded: an item upsert re-reads the whole table (~hundreds of ms on
the world thread, `CONTRACT.md`); the character pane's stats refresh only when reopened (H01
finish note); a stock client needs its `Cache\\WDB` cleared, while RustWrath drops the record from
the `RWNATIVE` notice.

## Decision asked of the owner

1. Accept an `item_template` replace (`861000`, A/B above) as tickets 10 and 30's subject, with
   the read-through limit stated in the proof packet.
2. Or name a different subject; the loader's other replaceable rows are `gameobject_template`
   (name/size, not `type`) and `creature_template_model` (models), both less visible than an item
   tooltip.
3. Say which WM invocation is the sanctioned selector (`wm.items.live_publish --mode apply` as
   used on 2026-12-03, or a narrower test-only command).
