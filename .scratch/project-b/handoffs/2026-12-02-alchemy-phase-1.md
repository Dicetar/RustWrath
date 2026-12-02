# Experimental alchemy, phase 1: engine and window

Status: in progress
Owner: Claude Code / Opus 5.5
Branch: feat/alchemy-phase-1
Issue: 3
Next: write the catalog data file and the ALE engine

## Scope

Phase 1 of [experimental alchemy](../../../docs/architecture/alchemy-experimental-brewing.md), with
its [catalog](../../../docs/architecture/alchemy-catalog.md): the catalog data and seed,
distillation knowledge, the compiler, chat feedback, the notebook, the primer and skill-ups,
plus the RustWrath alchemy window. A dry-run pot test shows what a pot would make, for tuning.
No brew or extract items yet: those need H01 (live item types) and arrive in phase 2.

## Plan

- `integrations/ale/rustwrath_alchemy_data.lua`: the catalog and reagent themes as data.
- `integrations/ale/rustwrath_alchemy.lua`: seed, reagent profiles, distillation, compiler,
  notebook, primer, `RWALCH` protocol.
- `crates/benilla-app/assets/ui/Alchemy.xml`: the window (Still, Pot, Notebook and Primer tabs),
  in the Wrath layer next to the Enchant Bottle.

## Checks

None run yet.
