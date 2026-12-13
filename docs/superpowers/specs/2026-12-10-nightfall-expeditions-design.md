# Nightfall expeditions: design

Status: approved by the owner 2026-12-10 ("Approve and build"). The owner handed the design calls to the
planning session ("do as you see fit"), so every choice below is the planner's call unless it is
marked as the owner's.

## Intent

A repeatable endgame run that mixes Diablo rifts with Elden Ring Nightreign. You pay gold or spend
a key, get dropped into a fresh, private dungeon with rolled curses and blessings and a timer, and
hunt until the night falls and a Nightlord appears. Kill it and you get loot that scales with the
tier. A fast clear unlocks the next tier.

It gives the systems already built a place to pay off: Souls combat, promoted creatures and their
affixes, catalysts, charms and forged gear all come together in one loop. The owner plays solo
with playerbots and is often away, so a run must start in two clicks, need no babysitting, and
never lose the player's key or loot to a script reload.

## Goals

- An expedition can be opened from towns, solo or with a party (players and playerbots).
- Each run has its own dungeon, rolled modifiers, a progress meter, a timer and a final boss.
- Tiers climb without end; difficulty and loot grow with the tier.
- Rewards feed the existing systems: catalysts, charms, forged gear with affixes, gold.
- Live ALE Lua only: no core rebuild, no client build, no restart.

## Non-goals

- New dungeon geometry or generated layouts. "Random" means a random dungeon, random promotions
  and rolled modifiers.
- A client HUD (a timer bar or meter). The first version uses server messages; a HUD is a later
  client task for the backlog.
- Raids, heroic difficulty, leaderboards and PvP.
- New wanderer mechanics. Tyrants, movesets and affixes belong to the wandering-bosses thread.
  Expeditions only call `RUSTWRATH_SOULS_BOSSES.promote`.

## Anti-goals (a failure even if it works)

- A spent key or loot lost to a reload, a disconnect or full bags.
- A run that needs the owner to step in mid-run (no stuck states, no exit that needs a GM).
- A run that only works because the player knows a trick.

## Approaches considered

- **A. Instanced 5-man dungeons (picked).** Lua teleports the party into a fresh copy of a random
  normal dungeon; AutoBalance (live, dynamic level scaling, 1-player minimum) scales it to the
  party. The run is private, so the timer and tier mean something. Costs: dungeons are long and
  their own bosses are scripted, so a run is a meter-driven hunt through part of a dungeon, not a
  full clear.
- **B. Open-world zones at nightfall.** A ring closes in on a zone, its creatures promote heavily
  and a Tyrant waits at the centre. Pure Lua and endless variety, but other players and bots
  wander in, and the timer can't be fair. Parked as a later variant ("Nightfall in the open
  world") for the backlog.
- **C. A purpose-built arena or phased area.** Full control, but it needs new spawns per area and
  gives one place instead of the dungeon pool. Dropped.

Recon that shaped the pick:

- AutoBalance is on with `LevelScaling.Method = "dynamic"` and `MinPlayers = 1`.
- No "mythic" command module is installed on the live server. It isn't in `src/modules` or the
  configs. `challenge_modes` covers hardcore and XP modes, so nothing there handles keys or tiers.
- `rustwrath_souls_bosses.lua` already promotes creatures to Hardened, Dread or Tyrant, rolls
  affixes, and pays catalysts and gear. `H.promote(creature, tier, { affixes = ... })` forces a
  promotion (the bounties use it). `H.killed(ck)` tells other scripts, charms among them, what a
  kill was.
- `RUSTWRATH_SOULS.modify(unit, name, value, ms)` gives timed per-unit modifiers that Souls already
  reads: `regen`, `guard`, `poise`, `sight`, `glow`, `steady`.

## The design

### 1. Opening an expedition

- **Where:** a Nightfall Obelisk stands beside each Souls wanted board, at the same 12 innkeepers.
  It is a stock gameobject spawned once with save, the way the bounty board is. The builder picks
  a fitting model.
- **The menu** is a gossip menu, like the board's:
  - your best tier, the tiers you can open, and the cost of each;
  - **Open tier N**: tier 1 costs gold (scaled with level); tier 2 and up cost one Nightfall
    Sigil. You can open any tier from 1 up to your best unlocked tier.
  - before you confirm, the menu shows the run's rolled curses and blessings, so they're a choice
    and not a surprise;
  - **Abandon the current run** (no refund).
- **Party:** the opener's tier is used. Every member of the opener's group within 40 yards of the
  obelisk goes too, playerbots included: bots are Player objects in the group, so they share the
  instance. Without a group the opener goes alone. Members don't need their own best tier to
  reach the opener's tier. The opener is teleported first and the rest follow into the same map.
  AutoBalance scales the dungeon to the party.
- **The Nightfall Sigil** is one stackable item entry, created in the world DB on load the way the
  charms' items are. **Ids:** this feature reserves item and spell ids 861300-861319 (planner's
  call). Charm uniques reserve 861100-861299, so the builder confirms the block is free
  in `item_template` and `spell_dbc` before using it.

### 2. The dungeon

- A random normal 5-man dungeon is picked: half the time one of the opener's level, half the time any
  other of the pool, never the last one again ([since 2026-12-13](2026-12-13-nightfall-worlds-design.md)). Each
  dungeon's entry point comes from the world DB's `areatrigger_teleport`.
- Before teleporting, each member's save for that map is cleared (`Player:UnbindInstance`), so
  every run is a fresh copy.
- The builder checks how far AutoBalance's dynamic scaling raises a low dungeon (Ceiling 1,
  Floor 5, SkipLowerLevels 5 in the live config). If it doesn't bring low dungeons up to the
  player's level, the pool is limited to dungeons in the player's band.
- The dungeon-finder session (local_313b44a8, "harder solo, lock resets") is also changing how
  instances are reset and scaled. Expeditions clear their own saves and must not depend on that
  work; the builder checks its spec or branch for conflicts first.

### 3. The run

- **Nightfall meter (rift progress):** kills inside the run's instance fill it:

  | Kill | Points |
  |------|--------|
  | normal creature | 1 |
  | Hardened | 4 |
  | Dread | 10 |
  | a dungeon boss | 15 |

  The run needs 100 points; tune it so a run takes 10-15 minutes. The party hears the meter at
  25, 50 and 75 %.
- **Promotions run hot:** in a run instance a per-instance override replaces the world promotion
  chances (which already roll in dungeons): about 25 % Hardened and 8 % Dread, no Tyrants before
  the end. Every promoted creature rolls at least one affix. The override lives in
  `rustwrath_souls_bosses.lua`, a small hook that the expedition sets and clears.
- **The dungeon's own bosses** are optional. Each one counts 15 on the meter, and its own loot
  drops as normal. Its lockout doesn't matter, because the next run clears the save.
- **Tier scaling** applies to every creature in the run: health ×(1 + 0.12·(tier − 1)) and Souls
  strike damage ×(1 + 0.08·(tier − 1)). Both numbers are tunable.
  - **Damage:** a small per-instance damage multiplier hook in `rustwrath_souls.lua`'s strike
    damage, so unpromoted creatures are covered too.
  - **Health:** a promoted creature takes the multiplier through a new `H.promote` option
    (`health_mult`), so the bosses file's own record-and-restore stays the one owner of its
    health. Unpromoted creatures get `SetMaxHealth`, recorded and restored by the expedition.
- **Night falls at 100 %:** a Nightlord spawns near the party. It is a creature entry drawn from
  what this run killed (the highest-level non-boss entry), spawned as a temporary creature and
  promoted to Tyrant with `1 + floor(tier / 4)` affixes (at most the affix list's length) and
  the tier's health multiplier. It stays put instead of roaming its loop, and keeps the usual
  Tyrant escort (the builder may thin it if tuning needs). It is announced as "Nightlord <name>".
  Killing it ends the run.
- **Death:** a player who dies in a run is brought back at the run's entry point after 10 seconds
  with half health, as at a site of grace. It costs the 30-second timer penalty below. Nobody has
  to run back as a ghost from a graveyard outside the dungeon.
- **Ending:** 60 seconds after the Nightlord dies, or right away on abandon, every member is
  teleported back to where they stood at the obelisk. `.nightfall leave` exits early, which
  counts as leaving the run.

### 4. The timer: a bonus, not a hard fail

- Base 20 minutes from entry (owner, 2026-12-13; was 15); tunable.
- **Beaten:** your best tier rises to tier + 1 (+2 if you finish within half the time), you get
  the full cache and a Sigil.
- **Missed:** the run still ends at the Nightlord and pays the cache at 60 %, with a Sigil but no
  climb.
- A death costs 30 seconds of timer (rift-style).
- Tiers never fall: a missed timer just doesn't climb.
- **Climb and Sigil for the whole party:** every real player in the run climbs, to their own best
  tier or tier + 1 (+2 for a fast clear), whichever is higher. Each of them gets a cache with its
  Sigil. Playerbots get nothing.
- If no member is in the instance for 2 minutes (hearthstones, disconnects), the run is
  abandoned. The Sigil is spent, and the loot from kills so far stays with the players.
- The party gets a raid-warning message at 10, 5, 2 and 1 minute left, and when time runs out.

### 5. Curses and blessings

Rolled at opening and shown before you confirm:

- curses: 1 + floor(tier / 3), at most 4;
- blessings: 1 + floor(tier / 5), at most 3;
- each curse adds +15 % to the cache's loot multiplier.

They are built on levers that already exist. Player modifiers go through `RUSTWRATH_SOULS.modify`,
refreshed every few seconds while you're in the run. Creature modifiers are applied when the run
promotes or adopts a creature.

| Curses | Effect |
|--------|--------|
| Bloodmoon | promoted creatures roll one extra affix |
| Swarming Dark | promotion chances doubled |
| Heavy Night | your stamina regen −30 % (`regen`) |
| Brittle Guard | your guard weaker (`guard`) |
| Watchful Dark | creatures see farther, stealth is harder (`sight`) |
| Ironhide | creatures' stance ×1.5 |
| Quickened | creatures' wind-ups 10 % shorter |

| Blessings | Effect |
|-----------|--------|
| Second Wind | killing a promoted creature heals 20 % |
| Ember Heart | your stamina regen +25 % |
| Steady Feet | your poise +30 % (`poise`) |
| Hunter's Moon | catalyst chance doubled in this run |
| Long Night | +3 minutes on the timer |
| Gilded | double gold in the cache |

The builder may drop a modifier whose lever doesn't exist cleanly, or add one that does. Keep at
least 6 curses and 5 blessings, and list the changes in the build notes.

### 6. Rewards

- The Nightlord pays as a Tyrant through the existing path: catalysts, gear with extra affixes, and
  charm drops (charms read `H.killed`).
- **The Nightfall Cache** goes to each real player in the party (playerbots get nothing) when the
  Nightlord dies, and is mailed if bags are full. Multiplier = (1 + 0.1·tier + 0.15·curses) ×
  (0.6 if the timer was missed). It holds:
  - gold scaled by level and multiplier;
  - catalysts: count and rare or legendary odds grow with the multiplier;
  - a charm roll: tier 1-4 small or large, tier 5+ adds a grand-charm chance, tier 8+ a unique
    chance;
  - one gear piece of the player's level band with `2 + floor(tier / 4)` affixes (at most 5),
    through the same affix path the Tyrant loot uses;
  - Sigils as in section 4.
- **Sigils also drop outside expeditions:** Dread 3 %, Tyrant 15 %, and a paid bounty gives one.
  This is a small hook in the existing kill paths, owned here.

### 7. Persistence and safety

- `rw_nightfall` (characters DB): guid, best tier, runs, clears, fastest time.
- An active run is kept in Lua memory and mirrored to a `rw_nightfall_run` row (members, tier,
  modifiers, instance, start time, Sigil spent). If the Lua reloads mid-run, the run is abandoned
  and the opener's Sigil (or gold) is mailed back, so a reload never eats a key.
- Every creature the run changes (health, scale) is restored or despawned when the run ends,
  like `rustwrath_souls_bosses.lua` does.
- Commands:
  - `.nightfall` shows your status and the active run;
  - `.nightfall open <tier>` (GM) opens a run for testing;
  - `.nightfall end` (GM) ends the run.

### 8. Files

- `integrations/ale/rustwrath_nightfall.lua`: the obelisk, menu, run state, meter, timer,
  modifiers and cache.
- Small hooks, which the builder may add:
  - in `rustwrath_souls_bosses.lua`: the per-instance promotion override, the `health_mult`
    promote option, a `no_roam` promote option, an export of `give_gear` for the cache, and the
    Sigil drop on Dread and Tyrant kills;
  - in `rustwrath_souls.lua`: the per-instance damage multiplier;
  - in `rustwrath_souls_bounties.lua`: the Sigil in the bounty payout.

  The wandering-bosses session (local_7ad2dbfd-f756-484c-9852-4d8396f40d0a) owns the bosses file;
  it is told what changed when the build lands.
- This spec.

## Constraints

- AGENTS.md rules: own worktree, land on main only, one CI run at the end. Lua-only pushes under
  `integrations/ale` run no CI.
- Live Lua only, written to survive a reload (restore everything it changed on
  `ALE_EVENT_ON_LUA_STATE_CLOSE`).
- No Cargo, no client launch, never touch Black Desert processes.

## Left to the builder

The obelisk model, the exact dungeon pool, the meter and timer tuning, the gold formula, the hook
shape in the bosses file, the modifier set within section 5's limits, and the message wording.

## Later (for the backlog)

- A client HUD for the timer and meter.
- Nightfall in the open world (approach B) as a second mode.
- Weekly seeded runs with a fixed dungeon and fixed modifiers.

## As built (2026-12-10, after the polish pass)

- The crystal is the stock "Unstable Rift Crystal" (gameobject 180601), so that is its in-game name.
- Curses: Ironhide and Quickened had no lever on unpromoted creatures, so Cruel Night (creatures
  strike 15 % harder) replaces them.
- The Nightlord's health is ×0.6 on top of the Tyrant's 4× and the tier. Dungeon trash is DB elite,
  and AutoBalance now counts at least 2 players (`MinPlayers = 2`, the Dungeon Finder change).
- Tier scaling follows AutoBalance: when AutoBalance gives a creature a new pool (the party size
  changed), the tier multiplier is applied to that pool, out of combat.
- Deaths:
  - Only a death inside the run counts. It is seen by the tick, or reported by the kill event if
    the ghost was released at once.
  - A member who left and died elsewhere is not pulled back in.
  - A bot's death costs no time.
  - Someone lying dead in the dungeon when the Nightlord falls still gets the cache.
- A Sigil from a bot's kill goes to its group's leader when that's a real player on the same map.
- The crystal stands outside each inn, within 10 yards of the wanted board, at a spot measured on the
  server's collision files (`K.OBELISK_SPOTS`), at scale 0.6. `.nightfall` marks the nearest on the map.
- Expeditions open from level 11 (the first pool dungeon's band), and never in combat.
- A Dungeon Finder group cannot open one.
- No dungeon requirement stops an expedition (key, quest, achievement, level, item level, progression).
  The server asks only inside the teleport call and never a game master, so `enter` sets that flag for
  the call alone. Walking in normally keeps every requirement.
- Dungeon difficulty is the exception: the copy takes the party's setting and ALE cannot change it.
  On Heroic only the dungeons without a Heroic mode are drawn; scaled, they fit every level.
- The crystal names the place before you confirm. The offer stays the same until a run opens or you log
  out, whatever you reopen; switching the party's difficulty shows a second place, also fixed.
- A refused teleport refunds at once and is logged. A slow loading screen no longer counts as leaving.
- When a run ends, a ghost of the run released outside is raised and taken back too.
