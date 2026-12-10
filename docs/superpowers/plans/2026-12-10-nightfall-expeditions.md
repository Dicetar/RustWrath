# Nightfall Expeditions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Timed, tiered dungeon runs opened at a town obelisk, with rolled curses and blessings, a
kill meter, a Nightlord at the end and a tier-scaled cache.

**Architecture:**
- One new live ALE script, `rustwrath_nightfall.lua`, owns the obelisk, the runs and the rewards.
- It drives the promoted-creature system through small, chain-safe hooks:
  - `rustwrath_souls_bosses.lua`: per-instance promotion rules, a `health_mult` and a `no_roam`
    promote option, a `give_gear` export, and the Sigil drop;
  - `rustwrath_souls.lua`: a per-instance strike-damage multiplier;
  - `rustwrath_souls_bounties.lua`: the Sigil in the bounty payout.
- Every hook is a no-op when Nightfall isn't loaded.

**Tech Stack:** AzerothCore ALE (Eluna) Lua 5.2; lupa mock-world tests run through
`integrations/ale/audit/run_lua_test.py`.

**Spec:** `docs/superpowers/specs/2026-12-10-nightfall-expeditions-design.md`

## Global Constraints

- Live Lua only: no core rebuild, no client build, no restart. Survive a reload: restore
  everything changed on `ALE_EVENT_ON_LUA_STATE_CLOSE` (16).
- Item and spell ids 861300-861319 only. Check they're free in `item_template` and `spell_dbc`
  before use.
- Lua tests run only through lupa (`python run_lua_test.py <test> <script>`), never through a game
  tool's Lua DLL.
- No Cargo, no client launch. Never touch Black Desert processes.
- Land on main only. ALE-only and docs-only pushes run no CI.

## Review Focus

1. **A reload mid-run** must mail the opener's Sigil or gold back and restore creature health.
   Covered in the Task 4 test `reload_refunds`.
2. **A player still inside the old instance** when a new run unbinds the map. Opening is refused
   while any member stands on a map in the dungeon pool. Covered in Task 3 `refuses_inside_dungeon`.
3. **Full bags at the cache** mean it's mailed (the existing `give` pattern). Covered in Task 5
   `cache_mails_when_full`.
4. **A bot or a member who left the group mid-run** gets no cache, and the run still ends cleanly.
   Covered in Task 5 `bots_get_nothing`.
5. **Two runs at once** (two players opening solo) keep separate meters by instance id. Covered in
   Task 4 `two_runs_apart`.

---

### Task 1: Hooks in the bosses, souls and bounties scripts

**Files:**
- Modify: `integrations/ale/rustwrath_souls_bosses.lua`:
  - `K.CHANCE` read through `chance_for(creature)`;
  - `promote()` gets the `health_mult` and `no_roam` opts;
  - export `give_gear`;
  - the Sigil drop in `on_kill`.
- Modify: `integrations/ale/rustwrath_souls.lua`: the creature strike weight (about line 2860).
- Modify: `integrations/ale/rustwrath_souls_bounties.lua`: the payout adds a Sigil.
- Test: `integrations/ale/audit/souls_bosses_test.lua` (extend it).

**Built differently (2026-12-10):** the hooks read one global table, `RUSTWRATH_NIGHTFALL`, so
they hold whichever script reloads first:
- `.rules[map:instance]` and `.damage[map:instance]`;
- `.base_health[ck]`, the creature's pool before the run scaled it, used as the promotion's `max0`;
- `.on_promoted_kill(killer, tier)` and `.on_bounty_paid(player)`.

Ironhide and Quickened are replaced by Cruel Night. The plan text below is the first draft.

**Interfaces:**
- Produces:
  - `RUSTWRATH_SOULS_BOSSES.rules`: a table keyed `map .. ":" .. instance`, each value
    `{ chance = { rare = n, elite = n, boss = n }, min_affixes = n, extra_affixes = n,
    health_mult = n }`. While a key is set, the scan uses `chance`, every promotion gets at least
    `min_affixes` plus `extra_affixes` affixes, and health is multiplied by `health_mult`.
  - `H.promote(creature, tier, { affixes, no_escort, health_mult = n, no_roam = true })`.
  - `H.give_gear(player, killed, tier_rank, extra_affixes)`.
  - `RUSTWRATH_SOULS.instance_damage`: a table keyed `map .. ":" .. instance`, holding a
    multiplier on a creature strike's weight.
  - `RUSTWRATH_SOULS_BOSSES.on_sigil`: a hook, `function(player, tier_name)` or nil, called on
    every Dread or Tyrant kill by a player. Nightfall sets it and rolls the drop itself.
  - `RUSTWRATH_SOULS_BOUNTIES.on_paid`: a hook, `function(player)` or nil, called once per paid
    bounty.

- [ ] **Step 1: Add failing tests to `souls_bosses_test.lua`.**
  - `rules_override`: with `rules["0:7"] = { chance = { rare = 1, elite = 0, boss = 0 },
    min_affixes = 1 }` set, a creature on map 0, instance 7 promotes to rare with at least one
    affix, and a creature on instance 8 keeps the world chance.
  - `health_mult`: `H.promote(c, "boss", { health_mult = 2 })` sets max health to
    `max0 * 4.0 * 2`, and forgetting the creature restores `max0`.
  - `no_roam`: no route is set.
  - `sigil_hook`: killing an elite calls `on_sigil` once with `"elite"`.
- [ ] **Step 2: Run them and see them fail.**
  `python run_lua_test.py souls_bosses_test.lua ../rustwrath_souls_bosses.lua` fails on
  `rules_override`.
- [ ] **Step 3: Implement the bosses hooks.** Then add one line in souls.lua after the
  `K.SOULS_STRIKE_DAMAGE` line:
  `weight = weight * (RUSTWRATH_SOULS.instance_damage[creature:GetMapId() .. ":" .. creature:GetInstanceId()] or 1)`.
  Initialize `instance_damage = {}` in the `RUSTWRATH_SOULS` table. In bounties, call `on_paid`
  in pcall after the gold is paid.
- [ ] **Step 4: Run the bosses, bounties, charms and souls tests.** Every existing test in
  `audit/` that loads these files still passes, and so do the new ones.
- [ ] **Step 5: Commit.** `Souls: per-instance promotion rules, damage multiplier and Sigil hooks`.

### Task 2: Nightfall rolls (pure functions)

**Files:**
- Create: `integrations/ale/rustwrath_nightfall.lua` (the K table and pure helpers, exported on
  `RUSTWRATH_NIGHTFALL`).
- Test: `integrations/ale/audit/nightfall_test.lua`.

**Interfaces:**
- Produces:
  - `N.roll_modifiers(tier, rnd) -> { curses = {key...}, blessings = {key...} }`
  - `N.counts(tier) -> curses, blessings`
  - `N.meter_points(kind) -> n`, where kind is `"normal"`, `"rare"`, `"elite"` or `"dungeon_boss"`
  - `N.multiplier(tier, curses, beaten) -> n`
  - `N.climb(best, tier, elapsed_ms, limit_ms) -> new_best, beaten`
  - `N.health_mult(tier)` and `N.damage_mult(tier)`
  - `N.nightlord_affixes(tier)`
  - `N.gear_affixes(tier)`

**Values from the spec:**
- curses `1 + floor(tier/3)`, at most 4; blessings `1 + floor(tier/5)`, at most 3;
- meter: 1 / 4 / 10 / 15, with 100 needed;
- multiplier `(1 + 0.1*tier + 0.15*curses) * (beaten and 1 or 0.6)`;
- climb `+1`, or `+2` when `elapsed <= limit/2`, and never below `best`;
- health `1 + 0.12*(tier-1)`, damage `1 + 0.08*(tier-1)`;
- Nightlord affixes `1 + floor(tier/4)`, at most 5; gear affixes `2 + floor(tier/4)`, at most 5;
- timer 15 min, death penalty 30 s, Long Night +3 min;
- run chances rare 0.25, elite 0.08, boss 0, doubled under Swarming Dark;
- Sigil drop Dread 0.03, Tyrant 0.15.

**Modifiers (builder's set, all on existing levers):**
- Curses: `bloodmoon` (+1 affix), `swarming` (chances ×2), `heavy_night` (stamina regen −30 %),
  `brittle_guard` (guard −30 %), `watchful` (creature sight ×1.5), `cruel_night` (strike damage
  ×1.15). Ironhide and Quickened from the spec are dropped: there is no per-creature stance or
  wind-up lever for unpromoted creatures.
- Blessings: `second_wind`, `ember_heart`, `steady_feet`, `hunters_moon`, `long_night`, `gilded`.

- [ ] **Step 1: Write the failing tests.**
  - `counts(1)` is 1, 1; `counts(3)` is 2, 1; `counts(12)` is 4, 3; `counts(20)` is 4, 3.
  - `roll_modifiers` never repeats a key and returns those counts.
  - `multiplier(10, 4, true)` is 2.6, and `multiplier(10, 4, false)` is 1.56.
  - `climb(3, 3, 400000, 900000)` is 5, true; `climb(3, 3, 600000, 900000)` is 4, true;
    `climb(5, 2, 1000000, 900000)` is 5, false.
- [ ] **Step 2: Run them and see them fail.** `python run_lua_test.py nightfall_test.lua ../rustwrath_nightfall.lua`
- [ ] **Step 3: Implement the helpers** with the values above.
- [ ] **Step 4: Run the tests and see them pass.**
- [ ] **Step 5: Commit.**

### Task 3: Obelisk, Sigil item and opening a run

**Files:**
- Modify: `rustwrath_nightfall.lua`.
- Test: extend `nightfall_test.lua`.

**Interfaces:**
- Consumes: the bounties board placement (`BOARD_INNKEEPERS`, the board step), `rw_native_apply`,
  and the `PerformIngameSpawn` pattern.
- Produces:
  - `N.open(opener, tier, rnd) -> run | nil, why`;
  - `N.runs`: keyed `map .. ":" .. instance`, each value `{ tier, opener_low, members = {low...},
    curses, blessings, meter, started, limit_ms, back = {low -> {map,x,y,z,o}}, paid = "sigil"|gold,
    state }`.

**Design:**
- **The obelisk:** a gameobject entry chosen by the builder from stock models (a non-interactive
  model given gossip through `RegisterGameObjectGossipEvent`), spawned with save 4 yards beside
  each wanted board. Menu id 858952.
- **The Sigil:** item 861300, stackable to 20, cloned like the charms' items and made live with
  `rw_native_apply`.
- **Gold cost:** `level * level * 2` copper, rounded up to silver.
- **Dungeon pool:** `K.DUNGEONS`, a list of normal 5-man map ids. Each one's level band comes from
  `dungeon_access_template` (difficulty 0) and its entry point from `areatrigger_teleport`
  (`target_map`), both read at load. Pick one whose band holds the opener's level, widened ±5
  for AutoBalance.
- **Opening:**
  1. Take the cost first.
  2. Unbind the map (difficulty 0) for every member.
  3. Record each member's position.
  4. Teleport the opener first, then the members in range.
  5. Once the opener is in the map, key the run by the opener's instance (a 1 s poll until
     `GetMapId()` matches), then set `rules`, `instance_damage` and the `rw_nightfall_run` row.

- [ ] **Step 1: Write the failing tests.**
  - `opens_solo`: the Sigil is taken, Teleport is called with the pool entry, and the run is
    keyed after the poll.
  - `tier1_gold`: tier 1 takes gold.
  - `needs_unlock`: asking above the best tier is refused.
  - `party_in_range`: only members within 40 yards are taken.
  - `refuses_inside_dungeon`: opening is refused while a member stands in a pool map.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement** the spawn, the menu (status, the open-tier options with the rolled
  modifiers on a confirm page, abandon), the item, the pool load and `N.open`.
- [ ] **Step 4: Run the tests and see them pass.**
- [ ] **Step 5: Commit.**

### Task 4: The run (meter, timer, modifiers, death, Nightlord, end)

**Files:**
- Modify: `rustwrath_nightfall.lua`.
- Test: extend `nightfall_test.lua`.

**Interfaces:**
- Consumes: `N.runs`, the Task 1 hooks and the Task 2 helpers.
- Produces:
  - `N.finish(run, killed_nightlord) -> nil`, which pays (Task 5) and schedules the exit;
  - `N.abandon(run, why)`.

**Behavior:**
- **Kills** (`PLAYER_EVENT_ON_KILL_CREATURE`, read one tick later for `H.killed`) add meter
  points. A creature with `IsDungeonBoss()` adds 15. The party hears the meter at 25, 50 and
  75 %.
- **At 100 %:** spawn the Nightlord near the opener. Its entry is the highest-level killed entry
  that wasn't a dungeon boss and wasn't rank 3. It is a temp summon, despawned after 30 minutes,
  promoted with `"boss"`, the Nightlord affix count, `health_mult`, and `no_roam`.
- **Every 3 s tick:**
  - refresh the player modifiers with `RUSTWRATH_SOULS.modify(player, name, value, 5000)`:
    `regen`, `guard` and `poise`, as percents where 100 is normal;
  - refresh `sight` on promoted creatures in the instance;
  - send the timer warnings at 10, 5, 2 and 1 minute left and when time runs out;
  - check for abandon: no member on the run's map and instance for 2 minutes.
- **Death** (`PLAYER_EVENT_ON_KILLED_BY_CREATURE`, 8): after 10 s, `ResurrectPlayer(50)` and
  teleport to the run's entry, with −30 s on the timer.
- **The exit:** 60 s after the Nightlord dies, teleport each member back to their saved spot, then
  clear `rules`, `instance_damage` and the run row.
- **A reload** (state close, or load with a `rw_nightfall_run` row left behind): mail the opener's
  Sigil, or the gold, back. Teleporting members out is left to the next tick on load.

- [ ] **Step 1: Write the failing tests.**
  - `meter_and_nightlord`: 100 points spawn one Nightlord, and only once.
  - `timer_beaten_climbs`.
  - `death_penalty`.
  - `abandon_after_2min`.
  - `reload_refunds`.
  - `two_runs_apart`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests and see them pass.**
- [ ] **Step 5: Commit.**

### Task 5: Rewards and Sigil drops

**Files:**
- Modify: `rustwrath_nightfall.lua`.
- Test: extend `nightfall_test.lua`.

**Interfaces:**
- Consumes: `H.give_gear`, `H.give_catalyst`, `RustWrathCharms.roll(kind, level)` and its item
  making, and the `on_sigil` and `on_paid` hooks.

**The cache**, given to each real player (not a bot) among the run members on the run's map:
- gold: `level * 50 * mult` silver, doubled by Gilded;
- catalysts: `floor(mult * 2)` rolls through `give_catalyst` at the boss tier, doubled by Hunter's
  Moon;
- a charm: small or large for tier 1-4; from tier 5 a 20 % grand chance; from tier 8 a 3 % unique
  chance;
- one gear piece through `give_gear` with `N.gear_affixes(tier)`;
- a Sigil.

`rw_nightfall` gets updated: best tier, runs, clears and fastest time. Bots are told apart with
`IsPlayerBot` if ALE has it, otherwise by the `playerbots` account check the builder finds in the
DB.

- [ ] **Step 1: Write the failing tests.**
  - `cache_contents_tier5`.
  - `cache_mails_when_full`.
  - `bots_get_nothing`.
  - `sigil_drop_rates`: with a stubbed rnd, Dread at 0.02 drops and at 0.04 doesn't.
  - `bounty_sigil`.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run every `audit/` Lua test and see them pass.**
- [ ] **Step 5: Commit.**

### Task 6: Deploy and land

- [ ] **Step 1: Check the live DB** (read-only): the ids 861300-861319 are free, and the pool
  maps have `areatrigger_teleport` and `dungeon_access_template` rows.
- [ ] **Step 2: Back up and copy.** Back up the live bosses, souls and bounties Lua to
  `D:\WOW\WM_BridgeLab\backups\2026-12-10-nightfall`, then copy the four files to
  `run\lua_scripts`. ALE auto-reloads them.
- [ ] **Step 3: Read Server.log** for `[nightfall] loaded` and no Lua errors.
- [ ] **Step 4: Merge and push once.** Merge `origin/main` once and push `HEAD:main` (ALE and
  docs only, so no CI).
- [ ] **Step 5: Hand over.**
  - Write `nightfall-landed.md` in the shared notes.
  - Tell the wandering-bosses session what changed in its file.
  - Park the backlog items (the HUD, the open-world mode, the weekly seed) with the later-backlog
    session.
