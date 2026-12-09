# Promoted creatures batch 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make promoted creatures readable and worth hunting: marks and telegraphs, escort packs,
elemental affixes, and a wanted board that posts bounties.

**Architecture:** Everything lives in the ALE scripts. `rustwrath_souls.lua` gains two hook calls.
`rustwrath_souls_bosses.lua` gains looks, packs and affixes behind its `H` table. A new
`rustwrath_souls_bounties.lua` holds the board and the bounties, and promotes through
`RUSTWRATH_SOULS_BOSSES.promote`.

**Tech Stack:** AzerothCore ALE (Eluna, Lua 5.2), `RUSTWRATH_SFX` looks, lupa mock tests
(`python run_lua_test.py <test> <script> </dev/null` from `integrations/ale/audit`).

**Spec:** [docs/architecture/promoted-creatures-batch-2.md](../../architecture/promoted-creatures-batch-2.md)

## Global Constraints

- Server-only, live-reloaded ALE. No Cargo, no client build, no C++, no server restart without asking.
- Every number lives in `K` (tunable live). Looks go through `RUSTWRATH_SFX`, ids `pc:<ck>:<name>`.
- Hooks are called in `pcall` by `boss_call`; without the boss script the souls script fights as before.
- Tougher means more moves, not more health. Nothing hits without a visible tell.
- Owner rule: features first. Each new test step is one focused case in `souls_bosses_test.lua` or
  the new `souls_bounties_test.lua`; no test churn.
- Land by pushing `HEAD:main` once at the end; ALE and docs pushes run no CI.

## Review Focus

1. A promoted creature that dies, is forgotten or reloads must clear every look (`S.off`), its
   minions' records and its fire patches: no ring left on the ground. Test: step 17 checks `off`
   for every id drawn.
2. A minion whose leader was promoted by a bounty, then replaced by a random promotion, must not
   be adopted twice. Test: step 18 promotes the same leader twice and counts minions.
3. A player who leaves Souls mode while holding a bounty: arrival must not promote for them.
   Test: bounties step 4.
4. A bounty target killed by a non-holder: holders are told and cleared, nobody is paid. Test:
   bounties step 6.
5. Reload with live fire patches and storm marks: their timers must find nothing and do nothing.
   Test: step 19 fires the queued events after `on_close`.

---

### Task 1: Souls hooks (`started`, `landed` on every hit)

**Files:**
- Modify: `integrations/ale/rustwrath_souls.lua` (`start_strike` around line 2390, `resolve_strike` around line 2430)

**Interfaces:**
- Produces: `boss_call("started", creature, m, victim, strike, windup)`, called after the STRIKE
  lines are sent; `boss_call("landed", creature, m, victim, strike, dealt)` for every `hit`, where
  `dealt` is the integer passed to `DealDamage`. `H.landed` must return at once for creatures that
  are not promoted.

- [ ] **Step 1:** Add the two calls. Remove the `if strike.special then` guard around `landed`.
- [ ] **Step 2:** Run `python lua_syntax.py ../rustwrath_souls.lua` (lupa, not CE) and the three souls tests; expected: syntax OK, tests unchanged from main.
- [ ] **Step 3:** Commit `Souls: started hook and landed on every hit`.

### Task 2: Looks (tier marks, affix rings, telegraphs, clearing)

**Files:**
- Modify: `integrations/ale/rustwrath_souls_bosses.lua`
- Test: `integrations/ale/audit/souls_bosses_test.lua` (mock `RUSTWRATH_SFX` records calls as `{ fn, id, ... }`)

**Interfaces:**
- Produces: `local function look_id(ck, name) -> string` (`"pc:" .. ck .. ":" .. name`);
  `local function clear_looks(ck, p)` calls `S.off` for every id in `p.looks` (a set filled by
  every draw); `H.started(creature, m, victim, strike, windup)`.
- K: `TIER_COLOUR = { rare = "C8C8C8", elite = "A335EE", boss = "FF8000", minion = "808080" }`,
  `DANGER_COLOUR = "FF2020"`, `MARK_EVERY_MS = 4000`, `MARK_LIFE_S = 5`, `AFFIX_RING_YARDS = 1.6`
  (second affix ring +0.6), `LEAP_RING_YARDS = 3`.

- [ ] **Step 1: Test (step 17).** Promote a boss with a forced affix; run a scan: a `mark` with
  colour `FF8000` and a `ring_on` exist. Advance `NOW` by 1000 and scan: no new mark (the 4 s
  cadence). Call `H.started` with `strike.special = "shockwave"`, `strike.reach = 6`, windup 900:
  a `ring` of radius 6, colour `FF2020`, life 0.9 s. `H.close` with a leap: a `ring` radius 3 at
  the landing point. Kill it (`on_kill`): every id drawn got an `off`.
- [ ] **Step 2:** Run the test; expected FAIL (no looks).
- [ ] **Step 3:** Implement. Marks and affix rings are drawn from `scan` per promoted creature
  every `MARK_EVERY_MS`; leap ring and charge strand in `H.close`; grab `mark` on the victim in
  `H.landed` for `GRAB_HOLD_MS`; phase change adds a `burst` in the tier colour; `forget` and
  `on_close` call `clear_looks`. Skip all of it when `RUSTWRATH_SFX` is absent.
- [ ] **Step 4:** Run the test; expected `souls_bosses_test: ok`.
- [ ] **Step 5:** Commit `Souls bosses: tier marks and telegraphs`.

### Task 3: Escort packs

**Files:**
- Modify: `integrations/ale/rustwrath_souls_bosses.lua`
- Test: `integrations/ale/audit/souls_bosses_test.lua`

**Interfaces:**
- K: `TIERS.minion = { rank = 0, label = "Escort", scale = 1.1, health = 1.5, stance = 1.25,
  damage = 1.1, windup = 1.0, moves = 0, combos = 0 }`, `ESCORTS = { elite = 2, boss = 3 }`,
  `ESCORT_YARDS = 15`, `FOLLOW_YARDS = 3.5`, `SCATTER_MS = 4000`, `SCATTER_DAMAGE = 0.8`,
  `PACK_ENRAGE = { windup = 0.85, damage = 1.15 }`.
- Record fields: leader `p.minions = { ck = true }`; minion `p.leader = ck`, `p.scattered`.
- `promote(creature, tier, now, opts)` recruits after promoting a leader; `opts.no_escort` skips it.
- `H.pack_victim(creature, victim)`: when any pack member enters combat (seen in `H.adopt`), every
  other living member gets `AttackStart(victim)`.

- [ ] **Step 1: Test (step 18).** The mock world gives `GetCreaturesInRange` three neighbours:
  two of the same type and faction, one of another faction. Promote an elite: exactly 2 minions
  with tier `minion`, both `MoveFollow` called; promoting the same leader again (`H.promote`)
  leaves 2 minions, not 4. Kill the leader: minions get `MoveFleeing`, then after `SCATTER_MS`
  their `p.damage` is `1.1 * 0.8` and no follow. New elite with 2 minions; kill both: the leader's
  `p.windup` is scaled by 0.85 and a broadcast contains "enraged by the loss of its pack".
  Minion kills give no catalyst.
- [ ] **Step 2:** Run; expected FAIL.
- [ ] **Step 3:** Implement. Recruits come from `creature:GetCreaturesInRange(ESCORT_YARDS)`:
  alive, same `GetCreatureType()`, same `GetFaction()`, not promoted, passes `eligible`. Follow
  angles spread evenly (`2π * i / n`). `forget` of a leader releases its minions (they keep
  their record until they die or reload). The faint strand leader→minion is drawn with the marks.
- [ ] **Step 4:** Run; expected ok.
- [ ] **Step 5:** Commit `Souls bosses: escort packs`.

### Task 4: Elemental affixes

**Files:**
- Modify: `integrations/ale/rustwrath_souls_bosses.lua`
- Test: `integrations/ale/audit/souls_bosses_test.lua`

**Interfaces:**
- K: `AFFIXES = { burning = {...}, frozen = {...}, storm = {...}, vampiric = {...}, warded = {...} }`,
  each with `colour` and its numbers as in the spec table: burning every 4000-6000 ms, radius 3,
  8000 ms, max 3 patches, 3 % max health per 1 s tick (school fire = 2); frozen slow 3000 ms to
  50 % speed, death ring radius 8, fuse 1200 ms, root 2000 ms; storm every 9000-12000 ms, up to 2
  players within 20 yd, radius 2.5, fuse 1500 ms, 8 % max health (nature = 3); vampiric heals
  25 % of `dealt`; warded at 50 % health, up to 12000 ms. `AFFIX_COUNT = { elite = {1, 1},
  boss = {1, 2} }`, `AFFIX_CATALYST = 0.5`.
- `p.affixes` is a list of names; `opts.affixes` in `promote` fixes them (bounties).
- `H.landed(creature, m, victim, strike, dealt)`: grab branch kept; frozen and vampiric for every hit.
- Effects in the order the spec gives: a stock spell only if it works from a creature on a
  player, else `DealDamage(victim, amount, true, school)` plus the look; slow by `SetSpeed`
  (restored after, through `later`), root by `SetRooted` (lifted after). Warded: stance doubled
  and `SetImmuneTo`-style immunity is not in ALE, so use the souls `stance` route: on reaching 50 %
  set `m.stance = m.stance_max * 2` and heal back each blow's damage taken until the stance
  breaks or 12 s pass (builder's call per spec); a `burst` when it ends.

- [ ] **Step 1: Test (step 19).** For each affix, one assertion: burning drops a patch (`ring`
  colour `FF6020`) after `TICKS`, and a player inside at the tick took 3 % of max health;
  frozen's landed blow slowed the player and death roots after the fuse; storm marks a player and
  hits after the fuse only if still inside; vampiric heals 25 % of `dealt`; warded raises at 50 %
  and ends with a `burst`. Then `on_close` and run the queued events: nothing is dealt.
- [ ] **Step 2:** Run; expected FAIL.
- [ ] **Step 3:** Implement; the affix tick runs from `scan` for creatures in combat. The
  announcement reads "A hulking burning X prowls nearby." Each affix adds a 50 % rare catalyst
  roll in `on_kill`.
- [ ] **Step 4:** Run; expected ok.
- [ ] **Step 5:** Commit `Souls bosses: elemental affixes`.

### Task 5: Wanted board and bounties

**Files:**
- Create: `integrations/ale/rustwrath_souls_bounties.lua`
- Test: `integrations/ale/audit/souls_bounties_test.lua`

**Interfaces:**
- Consumes: `RUSTWRATH_SOULS_BOSSES.promote(creature, tier, { affixes = {...} })`,
  `RUSTWRATH_SOULS.is_on(player)`, `RUSTWRATH_SOULS.players()`.
- Board: stock gameobject **254** ("Wanted: Chok'Sul", wanted-board model 17, no quests, no
  spawns; checked in acore_world 2026-12-09), so no restart is needed. Spawned on load with
  `PerformIngameSpawn(2, 254, map, 0, x, y, z, o, false)` at each `K.BOARDS` point, despawned
  on Lua state close; `RegisterGameObjectGossipEvent(254, 1, hello)` and `(254, 2, select)`.
- `K.BOARDS`: the capitals and starter towns of both factions (builder picks coordinates on the
  road near the inn).
- Table (character DB, `CharDBQuery`): `rw_souls_bounty(player INT UNSIGNED, spawn INT UNSIGNED,
  entry INT UNSIGNED, map SMALLINT, x FLOAT, y FLOAT, z FLOAT, tier VARCHAR(8), affixes
  VARCHAR(64), level TINYINT, taken_at INT UNSIGNED, PRIMARY KEY(player, spawn))`.
- K: `POSTINGS = 3`, `BAND = 5`, `REFRESH_MS = 2 h`, `HOLD_MAX = 2`, `HOLD_S = 24 h`,
  `ARRIVE_YARDS = 60`, `PAY_RANGE = 40`, `POI_EVERY_MS = 5 min`, `MIN_BOARD_YARDS = 150`,
  `TIER_ODDS = { elite = 0.7, boss = 0.3 }`, `GOLD = { elite = 4, boss = 10 }` (× level² copper).
- Postings query: `creature` join `creature_template` on the board's map, level in
  player −1..+2, `rank = 0`, `npcflag = 0`, type not 8/11/12, not flagged unattackable, ordered
  by camp size (≥ 2 same-entry rows within 15 yd preferred), limited, filtered ≥ 150 yd from every board.

- [ ] **Step 1: Test.** In order: (1) a non-Souls player sees only the "mean nothing" line;
  (2) a Souls player sees 3 postings with zone text and reward; (3) taking one writes a row and
  sends a POI; a third take is refused at 2 held; (4) arrival within 60 yd calls `promote` with
  the posting's tier and affixes and tells "Your quarry is here"; not in Souls mode: nothing;
  (5) a kill with the holder 30 yd away pays `level² × 4` copper and a catalyst and deletes the
  row; (6) a kill with no holder near tells "slain by another", deletes, pays nothing;
  (7) a held bounty older than 24 h is dropped at login.
- [ ] **Step 2:** Run; expected FAIL (no file).
- [ ] **Step 3:** Implement the file.
- [ ] **Step 4:** Run; expected `souls_bounties_test: ok`.
- [ ] **Step 5:** Commit `Souls bounties: wanted board`.

### Task 6: Docs, deploy, land

- [ ] **Step 1:** Update `docs/architecture/promoted-creatures.md` (what landed, live checks) and
  mark built items in the batch-2 doc.
- [ ] **Step 2:** Run all four souls tests; expected ok (dummy and shot as on main).
- [ ] **Step 3:** `git fetch`, merge `origin/main` once, push `HEAD:main`.
- [ ] **Step 4:** Copy `rustwrath_souls_bosses.lua` and `rustwrath_souls_bounties.lua` to
  `D:\Projects\wow\server\WM_BridgeLab\run\lua_scripts`. Deploy `rustwrath_souls.lua` only if the
  live copy matches main except for this batch (S02-04 may still be waiting on a server build);
  otherwise say the `started` / every-hit `landed` hooks are not live yet. Check `Server.log` for
  `[souls bosses] loaded` and `[souls bounties] loaded` with no errors.
