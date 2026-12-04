# Alchemy essence mixing: overnight build (2026-12-04)

Owner: Claude Opus 5.5 (session started 2026-12-03). Design:
`docs/architecture/alchemy-essence-mixing.md` (owner-approved in a grilling session). Research:
`.scratch/project-b/research/` (690-effect catalog, feasibility reviews).

## State for the owner (read first)

- **The worldserver was not running** when I came to deploy (Server.log stopped at 23:44 on
  2026-12-03; no crash dump; ServerAutoShutdown is disabled). I did not start it. Every alchemy Lua
  file is copied into `run/lua_scripts` (byte-identical to the committed source), so the new
  alchemy loads, and the **one-time reset of the old alchemy runs, when you next start the
  server**. After start, look in Server.log for `[rustwrath_alchemy]` lines: `data v1: 13
  essences, 318 effects, 318 recipes`, the reset line, and shapes `554 of 554 ready`.
- **Backup of the old alchemy**: `D:\Projects\wow\backups\alchemy-v1-20261204-0028\` (tables, old
  item rows, characters' old items, old scripts, README); git tag `alchemy-v1-final` (local).
- **Client**: wave 1 adds the new window (form, 6 reagent, 5 catalyst slots, Preview, Still,
  Notebook) and real inline-texture icons in UI text. It is on main and in the dx checkout;
  **relaunch the client from dx** (layout change, not hot-patchable).
- **Nothing has run live.** Everything passed syntax checks, per-file mock harnesses, an
  independent review per file, and one combined load test of all 14 scripts together.

## Waves shipped tonight

| Wave | Content | Effects | Shapes | State |
|---|---|---|---|---|
| 1 | Engine: 13 essences, reagent profiles (authored main + seeded rest, category tilts, 1% hidden catalysts), stored seeded recipes, forming, tiers, skill caps, volatility, distillation into single-essence extracts, knowledge; window; tooltip icons; inline textures (Rust); 51 old qualities as effects; 12 common catalysts + Potent/Impotent; reset | 51 | (existing) | landed, CI 47232557609 green |
| 2 | Damage, decay, wounds (A); healing, life, death (B) | 52 + 40 | 858200-288, 858300-370 | committed, reviewed, staged |
| 3 | Movement and space (C); control and binding (D) | 50 + 48 | 858400-485, 858500-575 | committed, reviewed, staged |
| 4 | Rules and conditions (H); time and fate (G) | 45 + 32 | 858600-696, 858700-770 | committed, reviewed, staged |

318 effects in all. Skipped on purpose: the GO+C rows (need client pieces, wave 9), HARD/NO rows.
Waves 5-10 are not started.

## Serious bugs the reviews caught before anything went live

- Wave 2b's can-resurrect hook returned nil, which ALE treats as **refuse: no one on the server
  could have resurrected**.
- Wave 3a's Pulse Markers made creatures recast player-only scripted spells (**server crash
  risk**); teleports could strand players under terrain; Far Hand could open locked boss chests.
- The old engine's `slow` shape was cast positive, which the core ignores: **every slow did
  nothing** (Chill, Weight, Growth...). Fixed in `cast()`.
- Under a Ward catalyst, a harmful effect without a Ward form fell back to its harmful form, and
  Ward splashes reach allies: **warded flasks would have hurt your own party**. Fixed in E.apply.
- Cross-file: two effects restoring the same creature field left creatures invisible, never
  regenerating, or respawning friendly (until a server restart). Fixed.
- At login the engine sent ~540 addon whispers per character; with ~1500 playerbots at server
  start that was ~800k. Displays now go only on the window's HELLO.
- Recipes would have reshuffled whenever a wave added effects; they are now rolled per effect and
  stored in `rw_alch2_recipe` (a reload with added effects changes none).

## Design narrowings for you to confirm

- **Plague Carrier** (A): sickens only the struck unit's allies, carrier from its own side (was
  "everyone nearby", which could hit a town forever).
- **Courtroom** (H): crimes are murdering peaceful creatures, pickpocketing, robbing another
  group's kill (as built, any looting was a crime).
- **Moth-Wing Pattern** (D26) is helpful (sits on the bearer), the catalog said harmful.
- Players are never moved or controlled by script: the "move a player" rows are creature-only,
  with a knockback/root fallback on players.
- Caps added for fairness: stun and stasis caps, a script-side diminishing-returns count for
  player CC, Coincidence Road coins at most 10 per hour, Paradox resets only cooldowns <= 30 s,
  Slot Weapon jackpot once per 10 min.

## Known limits

- ALE can't list auras or read amounts; effects that react to auras keep their own ledger, which
  starts empty after each Lua reload.
- Several hooks run for every aura or damage event server-wide (counted in the combined test);
  they exit early, but watch the update time diff after start.
- `rustwrath_souls.lua` sits at Lua's 200-local limit.
- Lua 5.2 on the server vs 5.3 in the harness.
- **Bridge interaction**: main gained `feat(h01): send spell_dbc rows from the bridge`
  (e7ad60ea0, another agent): `rw_native_apply_range("spell_dbc", ...)` now broadcasts rows to all
  players and records them in `rw_native_live_spell`, replayed at every login. Alchemy's ~550
  shapes would have made that a whisper storm at server start (~1500 bots), with icon-less rows,
  so alchemy now makes its shapes live through `rw_native.spell_dbc.upsert_range` directly and
  sends its own iconed rows on HELLO. That new bridge is **not deployed** live (the older one is);
  its owner deploys it. If the bridge ever records alchemy ids anyway, its login replay should
  skip 858000-859999.

## Where the harnesses are

`.scratch/project-b/alchemy-harness/` (copied from the session scratchpad; a few paths inside still
point there): `test_all.lua` (all 14 scripts together) and the per-file `test_alch_h01.lua`,
`test_w2_*.lua`, `test_w3_*.lua`, `test_w4_*.lua`; run with `python -I run_lua.py <file>`
(`run_lua.py` loads a local Lua 5.3 DLL).
