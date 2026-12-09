# S02-04: judge the dodge verdict at the strike's deadline

Status: ready to merge
Owner: OpenCode / SubQ Savant 1.4 Free
Branch: fix/s02-04-iframe-strike-deadline
Issue: none (queue 4, Run A item 3; S02-04 handoff risk 1)
Next: coordinator appplies the core and mod-ale patches, builds, and the owner rolls into a blow.

## What changed

Fixed (not just written up): the i-frame check now runs at the strike's deadline instead of at
the VERDICT message's arrival.

- Core, `src/server/game/RustWrath/RWSouls.h` / `.cpp`: new
  `Souls::InIFramesAt(Player const*, uint32 when)`; `InIFrames(player)` now calls it with
  `getMSTime()`, so its meaning is unchanged for other callers. The check stays wrap-safe
  (`Before`, RWSouls.cpp:23) and uses the same `iframeStart`/`iframeEnd` fields.
- mod-ale, `src/LuaEngine/methods/PlayerMethods.h`: `InRWSoulsIFrames` takes an optional
  timestamp (GetCurrTime ms); without it, now, as before.
- `integrations/ale/rustwrath_souls.lua`: `RWSouls.in_iframes(player, when)` passes the
  timestamp through, and `on_verdict` passes `strike.resolve_at` - the strike's own deadline,
  set in `start_strike` as `now + windup`.
- The patch files `integrations/server/patches/{core,mod-ale}/S02-04-souls-server-checks.patch`
  are re-exported from the amended S02-04 commits on private branches `s02-04-iframe` in the
  azerothcore and mod-ale clones (`git format-patch s02-03`, one patch each, as before).

## Why the timestamp is sound

ALE's `GetCurrTime()` returns `getMSTime()` (`server/rw-dev/mod-ale/src/LuaEngine/ALEUtility.cpp:14`),
and `rustwrath_souls.lua`'s `now_ms()` is `GetCurrTime()`; the core's `getMSTime()` is
`src/common/Utilities/Timer.h:103`. `strike.resolve_at` is therefore on the exact clock
`InIFramesAt` compares against.

## Behaviour

- A roll whose window covers the strike's landing time is honoured, even if the VERDICT message
  arrives after the window ended.
- A roll pressed after the strike's landing time is refused, even if the VERDICT arrives while
  the window is still open.
- An aura, a creature or a line break in the window: the deadline is what counts.

## Checks run

- lupa lua52 `load` of `rustwrath_souls.lua`: OK.
- `git apply --check` of both re-exported patches against the `s02-03` core and mod-ale worktrees:
  clean; each patch file holds one patch.
- Not run: C++ compile (no CMake/MSBuild), cargo, worldserver, client, DB. No lupa behaviour test
  covers the verdict path: the `souls_*_test.lua` mocks predate S02-04's `RWSouls` global and
  fail at load (`attempt to index global 'RWSouls' (a function value)`, their uppercase-global
  fallback), on main too; they were not repaired here.

## What is not proven

- The C++ was not compiled; the ALE method and the core change are source-reviewed only.
- No live strike was played: the in-game check needs a roll timed at the edge of a blow.
- The client's own dodge prediction is untouched; the server's verdict is what changed.

## Server build

Yes: the core and mod-ale patches must be in the next worldserver build (apply after S02-02 and
S02-03). The Lua can be copied to `lua_scripts` and reloaded. In game: roll just before a creature
blow lands and confirm the dodge counts; roll after it lands and confirm `REFUSED iframes`.
