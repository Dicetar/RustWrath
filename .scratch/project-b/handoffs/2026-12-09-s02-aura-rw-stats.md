# S02 gap: aura-sourced RW stats

Status: ready to merge
Owner: OpenCode / SubQ Savant 1.4 Free
Branch: feat/s02-aura-rw-stats
Issue: none (queue 4, Run A item 2)
Next: content decides which auras grant stats and calls RustWrathAuraStats.add at load.

## What changed

- `integrations/ale/rustwrath_aura_stats.lua` (new): a data-driven route from auras to the
  S02-03 custom stats. `RustWrathAuraStats.entries[aura id]` lists `{ stat, amount, per_stack,
  key }`; `RustWrathAuraStats.add(auraId, stat, amount, opts)` registers or replaces one by key.
  PLAYER_EVENT_ON_AURA_APPLY (64) / ALL_CREATURE_EVENT_ON_AURA_APPLY (5) call
  `unit:AddRWStatMod(stat, "aura:<id>:<key>", amount)`; the remove events (67 / 8) call
  `unit:RemoveRWStatMod`. The source key makes a re-apply replace instead of stack, and a
  remove clear exactly what the apply added. `per_stack` multiplies by the aura's stack count
  at apply time. The handlers check `type(unit.AddRWStatMod) == "function"`, so an older server
  build without the S02-03 methods does nothing instead of erroring.
- `integrations/ale/audit/aura_stats_test.lua` + `aura_stats_test.py` (new): a mock ALE world
  (aura objects, a unit with the rw stat methods, an event registry) in lupa's Lua 5.2.

## Checks run

- `python integrations/ale/audit/aura_stats_test.py`: 17 cases, all PASS (lupa 2.8, Lua 5.2):
  registration of all four events, unlisted aura, apply/replace/remove, remove modes, creature
  path, stack scaling up and down, two stats on one aura, two keys on one stat, key replacement,
  a bare unit without the stat methods, nil arguments, bad `add` arguments.

## What is not proven

- Nothing was run on a server: no worldserver, no ALE load, no DB.
- The real Aura userdata's `GetStackAmount` and the Unit stat methods are assumed from the ALE
  API docs and the S02-03 patch, not exercised against a live server.
- `RustWrathAuraStats.entries` is empty by default: no aura is mapped to a stat yet. The mapping
  is content (which aura grants which stat and how much), not a gap this script can invent.
- An aura already on a unit when the script loads is not swept; see the file's limits.

## Server build

None. This is a Lua script: copying it into `run\lua_scripts` and an ALE script reload is
enough. It needs the S02-03 `AddRWStatMod`/`RemoveRWStatMod` methods in the deployed mod-ale
build; without them it no-ops.
