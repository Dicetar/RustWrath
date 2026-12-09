# S01-02 — `Unit:SoulsMeleeHit` and spell-id `DealDamage`

Status: done, landed on main (CI 48220886085). Agent: DeepSeek (OpenCode). Rules: S01-00.
The server C++ is not compiled until the batch build.
Changes: mod-ale only (`src/LuaEngine/methods/UnitMethods.h`, `src/LuaEngine/LuaFunctions.cpp`),
plus the Lua that uses it (`integrations/ale/rustwrath_souls.lua`) in a RustWrath worktree.

## Goal

Souls hits (the client-decided melee hits of `integrations/ale/rustwrath_souls.lua`) become real
main-hand auto-attack swings for the core: weapon and talent procs (Crusader, Fiery, Windfury,
seals, Flurry, Deep Wounds, Unbridled Wrath), weapon skill-ups, melee rage, a queued Heroic
Strike/Cleave/Maul/Raptor Strike replacing the swing, and training dummies taking the hit.

## Part A: `Unit:SoulsMeleeHit(target, damage[, critical])`

The full design is in `.scratch/project-b/server-rebuild-batch.md` item 8, "C++ route". Follow it:
queued melee spell first (`AttackerStateUpdate`), then a `CalcDamageInfo` filled like
`CalculateMeleeDamage` but with the caller's damage and outcome (no hit table, no armour, no crit
doubling), absorb/resist through `CalcAbsorbResist`, then `AttackerStateUpdate`'s tail in order.
Line numbers in that note are from the core at `5e741c3`; re-find them in the dev tree
(`D:/Projects/wow/server/rw-dev/azerothcore`, branch `rw/base`), which has local edits in
`Unit.cpp`. Return true when a swing or a queued strike happened, false when nothing could be done
(dead target, no target, etc.). Register it next to `DealDamage` in `LuaFunctions.cpp`.

## Part B: `Unit:DealDamage` with a spell id

Today the spell-id branch of ALE's `DealDamage` deals 0, so wand hits use the school-only form and
nothing that procs on Shoot fires. Find why (read the method and `Unit::DealDamage`/
`SpellNonMeleeDamage` paths it uses) and make the spell-id form deal the given damage with the
spell's school and procs. Keep the existing signature and behaviour for the other forms.
Sources: `.scratch/project-b/handoffs/2026-12-07-souls-ranged-combat.md`,
`docs/architecture/souls-strike-delivery-and-damage-hub.md`.

## Part C: the Lua

In `rustwrath_souls.lua`: when `Unit.SoulsMeleeHit` exists, land melee hits with it and skip
`reward_rage` and `queued_strike_replaces_swing` (otherwise rage and the strike happen twice);
when it does not exist (the server before deploy), keep today's path unchanged. Same for the wand
path and the spell-id `DealDamage`, if the ranged script can detect the fixed build (for example a
version global the patch sets: add `ALE_RUSTWRATH_S01 = 1` from the loader, and test that). Extend
or add a lupa test for both paths.

## Acceptance (after deploy, owner present)

A Warrior with Crusader on the weapon hits a dummy with Souls melee: rage rises once per swing,
Crusader procs, weapon skill rises, a queued Heroic Strike replaces a swing. A wand Souls shot
procs what a normal Shoot procs.
