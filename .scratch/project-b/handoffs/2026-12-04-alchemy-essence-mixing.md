# Alchemy essence mixing: overnight build (2026-12-04)

Owner: Claude Opus 5.5 (session started 2026-12-03). Design:
`docs/architecture/alchemy-essence-mixing.md` (owner-approved in a grilling session). Research:
`.scratch/project-b/research/` (690-effect catalog, feasibility reviews).

## State for the owner (read first)

- **The worldserver was not running** when wave 1 was deployed (Server.log stopped at 23:44 on
  2026-12-03; no crash dump; ServerAutoShutdown is disabled). I did not start it. Every Lua file
  below is already copied into `run/lua_scripts`, so the new alchemy loads, and the **one-time
  reset of the old alchemy runs, when you next start the server**. Check Server.log for
  `[rustwrath_alchemy]` lines after start.
- **Backup of the old alchemy**: `D:\Projects\wow\backups\alchemy-v1-20261204-0028\` (tables, old
  item rows, characters' old items, old scripts, README); git tag `alchemy-v1-final` (local).
- **Client**: wave 1 adds the new window and inline-texture icons; relaunch the client from dx.

## Waves

| Wave | Content | State |
|---|---|---|
| 1 | Engine (13 essences, reagent profiles, stored seeded recipes, forming, tiers, caps, volatility, distillation into extracts, knowledge), window, tooltip icons, inline textures (Rust), 51 old qualities as effects, 12 common catalysts + Potent/Impotent, reset | landed (CI 47232557609 green); deployed to lua_scripts, not run |
| 2 | Damage, decay, wounds (52) and healing, life (40) | committed; review of the life file running |
| 3 | Movement and space; control and binding | building |

## Fixes found on the way (all landed or committed)

- Recipes were rolled in one pass in list order: adding a wave would have reshuffled discovered
  recipes. Now rolled per effect from its own id and stored in `rw_alch2_recipe`; recipes may
  share an essence set with different ratios, the pot's proportions pick the closest.
- The heal hooks (65/6) fire after health changes; the effects engine's heal hub moves health
  itself.
- The `slow` shape (aura 33) was cast with positive amounts, which the core ignores: every slow
  in the old effects did nothing. `cast()` now negates it.
- Brews carry their user (`brew.by`); effect ids may be 32 characters.

## Not verified

Nothing here has run on the live server yet: engine and wave files passed mock harnesses (ALE
stubbed) and code reviews only.
