# Mana for every class: design

Status: approved by the owner, 2026-12-09.

## Intent

Every class gets a mana pool, filled by Intellect the way +mana gear fills it, so warriors, rogues
and death knights have mana next to their rage, energy or runic power. Weapon skills (Ashes of War,
the weapon-skills thread) cost mana. Martial classes then want a little Intellect, and casters get
more to do in melee.

Non-goals: changing caster mana, changing rage/energy/runic power, the skills themselves.
Anti-goal: a pool that only looks right (a Lua `SetMaxPower` that the next stat update overwrites).

## What the server does today (AzerothCore, rw-dev tree)

- `Player::UpdateMaxPower` (`StatSystem.cpp:364`) adds `GetManaBonusFromIntellect()` only when
  `GetCreatePowers(POWER_MANA) > 0`. Warriors, rogues and DKs have `BaseMana` 0
  (`player_class_stats`), so Intellect gives them nothing.
- +mana items and enchants (`ITEM_MOD_MANA`) add to `UNIT_MOD_MANA`'s flat modifier, which
  `UpdateMaxPower` applies for every class: they already give a martial class mana.
- `Player::Regenerate(POWER_MANA)` runs for every class and returns early only when max mana is 0.
  Spirit regen (`OCTRegenMPPerSpirit`) reads `gtRegenMPPerSpt.dbc`, whose warrior, rogue and DK
  rows are all 0; mp5 gear regenerates for anyone.
- Potions, drinking, mana drain/burn targets and the level-up refill check
  `HasActivePowerType(POWER_MANA)`, false for martial classes. `OnPlayerHasActivePowerType` lets a
  module say yes (any script's yes wins); mod-multiclass already uses it.
- ALE has no hook on max power or active power types. No live Lua route.

## Approaches

1. **Module hooks in mod-rustwrath (picked).** `OnPlayerAfterUpdateMaxPower` adds the pool,
   `OnPlayerHasActivePowerType` answers yes for mana, `OnPlayerUpdate` adds the regen. No core
   patch, no struct layout change, so rw_native's layout gates are unaffected. Needs a worldserver
   rebuild.
2. Core patch in `UpdateMaxPower` and `OCTRegenMPPerSpirit`: same result, but a core diff to carry
   and rebase. No advantage over 1.
3. ALE only: `SetMaxPower` from Lua on equip and level events. Every stat, aura or gear change
   recomputes max power and wipes it. Rejected (fake).

## The pool (characters whose class base mana is 0)

Multiclass characters who own a caster class already have base mana and are left alone.

- Base pool: `BasePct`% (20) of a mage's base mana at the character's level
  (`player_class_stats`, class 8).
- Intellect: the caster rate, `GetManaBonusFromIntellect()` (the first 20 points 1 each, then 15).
- +mana gear: unchanged (already applies).
- Max mana = stock value (gear, auras) + base pool + Intellect bonus.

Class-base numbers (no gear, no race modifiers):

| Level | Mage | Martial base | Martial Int bonus | Martial total |
|---|---|---|---|---|
| 1 | 165 | 20 | 20 | 40 |
| 20 | 811 | 74 | 50 | 124 |
| 40 | 1788 | 171 | 110 | 281 |
| 60 | 2808 | 243 | 170 | 413 |
| 80 | 5703 | 654 | 260 | 914 |

## Regeneration

- In combat: Spirit at the mage row of `gtRegenMPPerSpt` times `CombatSpiritPct`% (100), plus mp5
  gear (stock).
- Out of combat: `OutOfCombatPctPerSec`% (3) of max mana per second (a full pool in about half a
  minute), on top of the above.
- Drinks and mana potions work (`HasActivePowerType`).

## Skill costs and power (owner, 2026-12-09; built by the weapon-skills thread)

- Cost: `floor(0.08 * max mana) + 1 + floor(level / 5)`.
- Power: +1% skill damage per 100 mana spent: negligible for martial pools, real for casters.
- Lua reads and spends power type 0 explicitly: `GetPower(0)`, `GetMaxPower(0)`,
  `ModifyPower(-cost, 0)` (ALE's default type is the display power).

## Tuning

`mod_rustwrath.conf`: `RustWrath.Mana.Enable`, `.BasePct`, `.CombatSpiritPct`,
`.OutOfCombatPctPerSec`. `.reload config` applies them and recomputes every online player.

## Client

- A thin blue mana bar under the player frame's power bar when the player's display power is not
  mana and max mana is above 0; the same on the target frame for such a target. A Lua file in
  benilla's UI layer (`assets/ui`), no Rust system.
- The Souls HUD: a thin mana line under the stamina bar whenever the player has mana, casters
  included: in Souls combat the HUD is where the eyes are, and every class spends mana on weapon
  skills there. Built: `crates/benilla-souls/src/hud.rs` (`HudPart::Mana`), reading power 0
  through `WrathWorldView` (exposed in `souls_seam::wrath`). Needs a client restart (new HUD
  quads spawn at startup); the frame bars load with the UI at world entry.

## Left to the builder

Exact bar sizes, the conf file's comments, the regen tick length (one second).
