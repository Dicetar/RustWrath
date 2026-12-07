# Polish: early T6/T7 enchants, melee tunables, and the gaps that break the loops

Status: ready to merge
Owner: Claude Code / Opus 5.5
Branch: feat/enchant-early-tiers
Issue: none
Next: Owner deploys the six enchant scripts and checks them in game, using the list below.

Owner request, 2026-12-07: polish the shipped systems, starting with enchants. Then ER melee and
ranged, the alchemy loop, and the roadmap's player-visible gaps.

## Enchants: what changed

Rules: `rustwrath_enchant_rows.lua`, "Early access". Summary in
`docs/architecture/rustwrath-enchant-catalog.md`.

- **First eligible levels.** T6 at level 10 (the first talent point) and T7 at level 20 (the
  first mount).
- **Percent families, full strength from 10 / 20.** Every number in these is a share of
  something that already grows with level: #4-#8, #10, #13-#17 and Predator's Shift (#14,
  whose flat heal cap is never reached early).
- **Flat families, early rows.** #1-#3, #9, #11, #12, #18, #19 and #21-#24 keep their full rows
  for level 60 / 70. They also get early rows, enchants 100658-100681, handed out from 10 / 20
  until 59 / 69.
  - A scripted early row deals the full number times the wearer's early strength. That is
    3 % at 10, 7 % at 20, 18 % at 40, 33 % at 60 and 100 % at 80, following creature health,
    so an early Seam Breaker T6 hits for about 14 at level 10 and grows into the full row.
  - The stat early rows carry a third of the full stats: +16 / +24 Strength, and so on.
  - An early row shares its full row's name before the colon (the scripted ones) or its stats
    (the stat ones), so the bottle treats both as one family.
- **Loot.** Each enchant slot of a white, green or blue item first rolls a spark: T7 at
  0.1 / 0.25 / 0.5 % from level 20, T6 at 0.5 / 1 / 2 % from level 10. When no enchant fits, it
  falls back to the item's window. Epic and legendary windows are unchanged and now reach T6 /
  T7 at these levels too. A spark says "A spark: <item> rolled a T<n> enchant." in chat.
- **Enchant Bottle.** Reroll, Gamble, Empower and Awaken respect the same windows (`fits`).
  - Early path: Gamble a T5 (16 charges, 25 % up) to T6, then a T6 (32 charges) to T7.
  - Empower climbs early T6 to early T7 (128 charges).
  - After level 60 / 70, a Reroll reaches the full rows.
  - Costs are unchanged.
- **Proc looks.** The instant effect spells now carry a stock SpellVisual on the RustWrath
  client: Shadow Bolt, Fireball, Flash of Light, Rejuvenation and Hammer of Justice by school.
  They are sent as `RWROW spell_dbc` rows 3 s after login, and to everyone in world when the
  scripts load. This was the handoff's "Enchant procs have no looks".
- **Family coverage.** 23 of the catalog's 24 families are live. #20 Last Horizon stays parked:
  no pre-health-change hook catches every lethal hit.

Not changed, and why:

- Tooltips still show the row's name. An early row's name says "grows to 450", not the number at
  the wearer's level, because a per-player value needs a client tooltip line computed from the
  level. That is client work, recorded below.

## Melee: what changed

New `[live]` settings in `combat/souls.toml`, hot-patchable:

- `guard_counter_seconds` (1, clamped 0.2..3): the window after a guarded hit in which heavy is
  the guard counter.
- `hit_stop_scale` (1, 0..3) and `hit_stop_min_ms` (0, 0..200): each landed hit freezes for the
  kit's own stop times the scale, at least the floor. A hit the kit gives no stop can now be
  felt. `hit_shake` stays off, the owner's call.

Input timing was read, not changed. A press is held 0.5 s (`BUFFER_TTL_TICKS`, 50 ticks at
100 Hz), and the late dodge cancel waits 0.4 s for its window. Both are reasonable and need an
in-game feel test before any change.

## Ranged and alchemy: not edited here

Both belong to the session that wrote `2026-12-07-souls-ranged-combat.md` and
`2026-12-05-alchemy-polish.md`. Nothing here touches their files. The gaps that break the loop
the owner named, from those notes and a read of `souls/ranged.rs`:

1. **First impact vs what the player sees.** The reticle's sight (`ranged::flight_strike`, from
   `CHEST_YARDS` at line 906) and the lock/hip arrival time (line 1480,
   `chest.distance(centre) / speed`) start at the chest. The arrow the mover flies leaves the bow
   hand (`bolts` `arrow.launched`). Up close, the reticle can mark a body the arrow misses, or the
   reverse, and the server lands a guided hit slightly before or after the arrow is seen to
   arrive. Fix: start both from the bow hand's attachment, falling back to the chest.
2. A wand's dodge-cancel window and recovery deadline use a one-second fallback
   (`bolts::WAND_CAST_ANIM` is known a frame late).
3. Manual aim is off while a lock is held (`ranged::may_aim`).
4. Server-spawned objects (doors, transports) are not in the arrow's scenery, so arrows pass
   through them.
5. Alchemy: the 2026-12-05 note's "Not done or not proven" list. Nothing of the
   ingredient → volatility → discovery → notebook → brew loop has been confirmed in game.

## Other gaps that interrupt these loops, in order

1. **Training dummies refuse the Souls strike spell.** This blocks the cheapest way to test melee
   and enchant procs: a dummy takes no damage and no proc fires. Find an ALE route first; the C++
   side is in `server-rebuild-batch.md`.
2. **Early-row tooltip value.** Show "now: 14 Shadow" for an early enchant at the wearer's level.
   This is a client tooltip line using `RW_ENCHANT_ROWS.scale`'s curve.
3. The ranged first-impact origin (item 1 above).
4. Roadmap "Still open": retarget checks, imported jump and left-hand tuning.
5. `rw_native` does not compute a live-loaded spell's crit mark, so the scripts roll crits until a
   server start.

## Checks run

- `python -I .scratch/project-b/alchemy-harness/lua_syntax.py`: all changed scripts parse.
- `python -I integrations/ale/audit/enchant_early_test.py`: 15 PASS. It covers the strength curve,
  the hand-out windows and the live level clearing.
- CI 47855904474: compiles; tests pass (`benilla-souls` among the changed crates). Not run in game.
- Nothing deployed, no client or server run.

## Deploy (owner)

Copy into the server's `lua_scripts`: `rustwrath_enchant_rows.lua`, `rustwrath_enchant_procs.lua`,
`rustwrath_enchant_armor.lua`, `rustwrath_enchant_tiers.lua`, `rustwrath_random_enchants.lua`,
`rustwrath_enchant_bottle.lua`. ALE reloads them. On load each script inserts its early rows
(100658-100681), loads them live and adds them to the pool. Look in `Server.log` for "early rows
... created".

## In-game checks (owner)

1. Level 10-19 character, green drops: the "A spark" line now and then. The enchant is an early
   T6, for example "Seam Breaker: 8% Shadow, grows to 450".
2. That weapon on a level-12 mob: a small shadow hit (about 15) with the Shadow Bolt impact on the
   target.
3. Level 20+: a spark can give T7. The bottle's Empower on an early T6 offers T7.
4. A level-60 character Rerolls a T6: full rows (450) can come up, early rows no longer do.
5. Melee: set `guard_counter_seconds = 1.5` and `hit_stop_min_ms = 40` under `[live]`, and feel the
   difference without restarting.
