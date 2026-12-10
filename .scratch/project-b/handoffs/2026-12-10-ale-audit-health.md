# ALE audit health (2026-12-10)

Status: ready to merge
Owner: OpenCode / DeepSeek (SubQ Savant 1.4 Free)
Branch: `fix/ale-audit-health`
Worktree: `D:/Projects/wow/worktrees/ale-audit-health`
Issue: none (third list of `docs/deepseek-backlog.md`)
Base: `origin/main` `5faa29739`, merged into the branch (`16a429196`); final test run on the merged tree.

Ran every test under `integrations/ale/audit` through lupa (never Cheat Engine's Lua DLL):
15 Python runners plus the 10 `.lua` tests driven by `run_lua_test.py` (25 entries).
Python 3.14.4, lupa 2.8. No Cargo or rustc was run; nothing was pushed.

## Results (before -> after)

| Test | Before | After |
|---|---|---|
| `alchemy_loop_test.py` | pass | pass |
| `craft_core_test.py` | pass | pass |
| `enchant_early_test.py` | pass | pass |
| `forge_hud_test.py` | pass | pass |
| `forge_test.py` | pass | pass |
| `hooks_test.py` | pass | pass |
| `junk_bag_test.py` | pass | pass |
| `junk_bag_ui_test.py` | pass | pass |
| `progression_test.py` | pass | pass |
| `rw_reload_test.py` | pass | pass |
| `server_panel_test.py` | pass | pass |
| `server_panel_ui_test.py` | pass | pass |
| `souls_catalysts_test.py` | pass | pass |
| `aura_stats_test.py` | pass | pass |
| `fishing_test.py` | pass | pass |
| `run_lua_test.py souls_shot_test.lua ../rustwrath_souls.lua` | **fail** | pass |
| `run_lua_test.py souls_dummy_test.lua ../rustwrath_souls.lua` | pass | pass |
| `run_lua_test.py souls_bosses_test.lua ../rustwrath_souls_bosses.lua` | pass | pass |
| `run_lua_test.py souls_attune_test.lua ../rustwrath_souls.lua` | pass | pass |
| `run_lua_test.py souls_bounties_test.lua ../rustwrath_souls_bounties.lua` | pass | pass |
| `run_lua_test.py charms_test.lua ../rustwrath_charms.lua` | pass | pass |
| `run_lua_test.py nightfall_test.lua ../rustwrath_nightfall.lua` | pass | pass |
| `run_lua_test.py weapon_skills_test.lua ../rustwrath_weapon_skills.lua` | pass | pass |
| `run_lua_test.py weapon_skills_play_test.lua ../rustwrath_souls.lua` | pass | pass |
| `run_lua_test.py weapon_movesets_test.lua ../rustwrath_weapon_movesets.lua` | pass | pass |

## The one failure

`souls_shot_test.lua:546`:
`assert(TUNING == RWSouls.TUNING, "the tuning is pushed when Souls is turned on")`.

Why: stale test. It was written when `RWSouls.set_tuning` pushed `RWSouls.TUNING` itself.
The script now pushes `RWSouls.tuning_for(player)`: a copy of `RWSouls.TUNING` with the
Stamina-curve `max_stamina` and the equip-load tier's `regen_per_second`, `iframe_ms` and
`roll_cost` overridden (`rustwrath_souls.lua` `RWSouls.tuning_for` / `RWSouls.set_tuning`).
The identity compare can therefore never hold; the script is not buggy.

Fix (test only): assert the pushed table is a table, keeps `RWSouls.TUNING`'s shared values
(`hit_cost`), carries `max_stamina == RWSouls.max_stamina_for(player)` and the tier-derived
fields. Note: `run_lua_test.py` runs lupa's default Lua (5.5 here); the server scripts target
Lua 5.2 and the `.py` runners load `lupa.lua52`. The edit uses only 5.2-valid Lua.

## Left

Nothing source-side: every audit test passes. No ledger row names this item (the agents board's
ticket table is the integrator's, so it is untouched).
