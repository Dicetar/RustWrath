# Repair the souls_* audit mocks for S02-04's RWSouls

Status: ready to merge
Owner: DeepSeek (OpenCode)
Branch: fix/souls-tests-rwsouls-mock
Issue: none (follow-up to S02-04; flagged as "not repaired" in
`.scratch/project-b/handoffs/2026-12-09-s02-04-iframe-strike-deadline.md`)
Next: integrator merges. No server build is involved.

## What changed

Tests only: `integrations/ale/audit/souls_dummy_test.lua` and
`integrations/ale/audit/souls_shot_test.lua`. `rustwrath_souls.lua` is untouched.

- Both mocks' permissive `_G` fallback used to answer any undefined uppercase global with a
  function, so `RWSouls = RWSouls or {}` got a function and the script died at
  `RWSouls.TUNING` (`attempt to index a function value (global 'RWSouls')`). The fallback now
  leaves `RWSouls` undefined, as on a server without S02-04; the script makes its own table.
- The player objects' unknown methods are stubs, which would make the script see every
  `RWSouls` player method on every server. Both mocks now mark the six methods the script uses
  (`SetRWSoulsTuning`, `GetRWSoulsStamina`, `StartRWSoulsRoll`, `InRWSoulsIFrames`,
  `ValidateRWSoulsHit`, `TakeRWSoulsHit`) absent with `false`, the same way they already
  handle `SoulsMeleeHit`. The whole existing run is therefore the old-server case, unchanged.
- Each mock ends with the S02-04 case, with the methods present:
  - shot: MODE 1 pushes `RWSouls.TUNING`; an accepted HIT asks `ValidateRWSoulsHit(target,
    hit_cost)` and lands; a refused HIT lands nothing and sends `REFUSED stamina`; a refused
    ROLL is dropped and an accepted one goes on; `InRWSoulsIFrames` is asked with the strike
    deadline; the poise buffer and the stamina read answer.
  - dummy: an accepted swing lands as before; a refused one is not cast and sends
    `REFUSED stamina`.

## Behaviour

No game behaviour changed: the ALE script and every other source file are as on `origin/main`.
Without the server methods the mocks exercise exactly the pre-S02-04 path; with them, the new
gates are exercised.

## Checks run (lupa only, from `integrations/ale/audit`)

- `python run_lua_test.py souls_bosses_test.lua ../rustwrath_souls_bosses.lua` -> `souls_bosses_test: ok`
  (unchanged; the bosses script does not use RWSouls).
- `python run_lua_test.py souls_dummy_test.lua ../rustwrath_souls.lua` -> `souls dummy: all ok`
- `python run_lua_test.py souls_shot_test.lua ../rustwrath_souls.lua` -> `souls off hand: all ok 100 40`
  then `souls shot: all ok`
- Before the fix both of the latter died at `rustwrath_souls.lua:230` in `RWSouls.TUNING`.

## Not run / not proven

- No Cargo, CMake/MSBuild, worldserver, client or database; this is a test-only change and lupa
  is the only Lua used (never a Cheat Engine Lua).
- The mocks drive the script's own paths; they do not prove the C++ RWSouls implementation, which
  is covered by the S02-04 handoff.

## Server build

None needed. In game: nothing new; the S02-04 checks are already described in its own handoff.
