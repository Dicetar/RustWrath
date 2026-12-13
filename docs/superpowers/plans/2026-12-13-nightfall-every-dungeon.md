# Nightfall step 1: every dungeon at any level

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** an expedition can lead to any pool dungeon at any level from 11, scaled, with loot for the player's level.

**Architecture:** the draw moves into the crystal's offer. AutoBalance scales the creatures; the run only
handles the entries AutoBalance skips. Corpse loot is refitted in the kill event, before anyone can open it.

**Tech Stack:** ALE Lua 5.2 (live scripts), lupa mock tests. No C++, no restart.

**Spec:** [Nightfall worlds](../specs/2026-12-13-nightfall-worlds-design.md), Part 1. Not in this step: Usurped
enemies, raid halls, own maps.

## Global Constraints

- Level 11+ stays the minimum. Event and escort dungeons stay out of the pool.
- Half the draws from the player's band (2 below to 3 above), half from everything else; never the same place twice in a row.
- Swapped gear: same quality, required level within 5 below the party's highest real player, no extra enchants.
- `rustwrath_souls_bosses.lua` belongs to the wandering-bosses session: small hooks only.

## Measured first

Checked against the server's level ranges (first Normal row of `LFGDungeons.dbc` per map, 85-115 %). Of
all hostile spawns in the 44 dungeons, scaling skips three kinds:

| Entry | What | Where | Done |
|---|---|---|---|
| 4625 | Death's Head Ward Keeper, level 15, two | Razorfen Kraul | raised to the player's level, health by the base-health table |
| 40446 | Skar'this the Summoner, level 80 elite | Slave Pens | sent away below level 78 (a quest-only guest, far too strong) |
| 29630 | Fanged Pit Viper, level 1, 86 | Gundrak | left: meant to be vermin |

A fixed list, not a level test: before scaling has run, every creature of a far dungeon looks out of range.

## Task 1: the draw and the offer (`rustwrath_nightfall.lua`)

- `N.in_band(dungeon, level) -> bool`
- `N.pick_dungeon(level, rnd, heroic, last_map) -> dungeon`: half band, half rest; on Heroic only maps below 540; never nil.
- `N.offer(player, tier) -> { tier, curses, blessings, dungeon }`: kept per player, difficulty and tier until a
  run opens or the player logs out.
- The crystal's confirm page says `The rift leads to: <name>`.
- `heroic_bar` goes away. `.nightfall open <tier> [map]` (GM) picks the dungeon.
- Tests: the half split, no repeat, Heroic at 80 gets a Classic dungeon, reopening and Back keep the offer,
  a failed payment keeps it, a run or a logout clears it, switching difficulty shows the new place before paying.

## Task 2: the creatures scaling skips

- `K.UNSCALED = { [4625] = "raise", [40446] = "away" }`, handled in `tend_creatures` before `scale`.
- Tests: raised once with its health, sent away at 62, kept at 80.

## Task 3: loot for your level

- `N.loot_level(run) -> level or nil` (nil inside the band); `N.fit_corpse(creature) -> level or nil`, once per corpse.
- `rustwrath_souls_bosses.lua`: exports `H.random_gear(level, quality)`; `give_gear(..., for_level)`; `enrich`
  calls `fit_corpse` and, with a level, adds gear of that level instead of the creature's own.
- The server keeps group-only and free-for-all loot by its position, so everything from the first swapped
  item on is taken out and put back in order. Items with a loot condition can't be put back by a script:
  gear standing before one stays as it is.
- Tests: swap keeps positions, counts, quest items, materials and the number of things left to loot; coins
  scale; nothing changes in the band; a Tyrant's extras, its gear and the cache come for the player's level.

## Review Focus

- A corpse with badges for everyone beside gear: each still gets their badge.
- A corpse with two of the same item: both survive, or both are swapped.
- The killing blow from a bot or a pet: the loot is still fitted.
- The party changes to Heroic with the page open: nothing is paid for a place that cannot open.
- No fitting item in the database: the old item stays.

## Task 4: land

Both specs updated, tests, rebase, check for an open run, copy the two scripts once, push once with `[skip ci]`.
