# S02-05 — More live table reloads

Status: written, Lua test green, core patch exported; not compiled, not run on a server.
Rules: S01-00. Ticket: `.scratch/project-b/issues/S02-02-to-07-server-roadmap.md` (S02-05).
Queue: `docs/2026-12-09-queue-3.md` (ClaudeJr section, first ticket).

- Core worktree `D:/Projects/wow/server/rw-dev/wt/S02-05-core`, branch `s02-05` from `rw/base`
  (`92ed490`), commit `bedc7ad`. Patch: `integrations/server/patches/core/S02-05-live-table-reloads.patch`.
- RustWrath worktree `D:/Projects/wow/worktrees/s02-05-live-table-reloads`, branch
  `feat/s02-05-live-table-reloads`: `integrations/ale/rustwrath_reload.lua`, the lupa test
  (`integrations/ale/audit/rw_reload_test.lua`, `rw_reload_test.py`), the core patch and this note.

## Design note (the ticket's `design:` line)

The ticket asks which tables already have a core `.reload` command and whether reloading spell
data with live auras is safe. Read `cs_reload.cpp` in the core worktree:

| Table | Core command today | Where |
|---|---|---|
| `spell_area` | yes, `.reload spell_area` | `cs_reload.cpp` command table |
| `spell_group` | yes, `.reload spell_group` | same |
| `spell_group_stack_rules` | yes, `.reload spell_group_stack_rules` | handler at `cs_reload.cpp:934` |
| `creature_template` | yes, `.reload creature_template [entry]` | same |
| every loot template | yes, one command per source (`creature_loot_template`, `item_loot_template`, ...) | same |
| `spell_ranks` | **no** | added by this patch |

So the only new command is `spell_ranks`; the rest is a Lua face over what the core already
has, instead of the rw_native DLL patching those tables' in-memory layouts.

Safety with live auras: `SpellMgr::LoadSpellRanks()` (`SpellMgr.cpp:1247`) starts with
`LoadSpellTalentRanks()`, which calls `UnloadSpellInfoChains()` (`SpellMgr.cpp:1177-1184`):
every `SpellInfo::ChainEntry` is nulled and `mSpellChains` cleared before the DBC talents and
the DB chain are rebuilt. Auras hold `SpellInfo*`, not `ChainEntry` pointers, and the whole
reload runs as one world-thread command, so no aura sees a half-built chain. The same holds for
`spell_group_stack_rules` (`LoadSpellGroupStackRules` clears `mSpellGroupStack` and
`mSpellSameEffectStack` first, `SpellMgr.cpp:1662-1666`) and for `spell_area`'s loader. A rank
chain change can still alter what an existing aura's next-rank checks see; that is the point of
a reload, and ranks are not cached on the aura.

## Core patch

`integrations/server/patches/core/S02-05-live-table-reloads.patch` (commit `bedc7ad`), in the
core worktree:

- `src/server/scripts/Commands/cs_reload.cpp:161`: `{ "spell_ranks", HandleReloadSpellRanksCommand, SEC_ADMINISTRATOR, Console::Yes }`.
- `src/server/scripts/Commands/cs_reload.cpp:911-917`:
  `HandleReloadSpellRanksCommand` logs, calls `sSpellMgr->LoadSpellRanks()` and reports
  "DB table `spell_ranks` (spell rank chains) reloaded."

Nothing else in the core changed.

## Lua face

`integrations/ale/rustwrath_reload.lua` (new):

- `RWReload(table_name, entry)` -> `true, command` | `nil, reason`. It looks the table up in
  `RELOADS` and hands the command to ALE's global `RunCommand`, which queues it on the
  worldserver's command queue (it does not run inside the calling hook). `entry` is only used by
  `creature_template`, and a non-positive entry is refused.
- `RWReloadTables()` -> the sorted table names, so a script or a window can list what is
  reloadable instead of hard-coding it.
- 18 tables: `spell_ranks`, `spell_area`, `spell_group`, `spell_group_stack_rules`,
  `creature_template` and the 12 loot templates the core has commands for, plus
  `player_loot_template`.
- It does not reload DBC-backed tables (`spell_dbc`, `spellitemenchantment_dbc`): those come
  from the client's DBC files plus rw_native rows, not from a world DB reload.

## Checks

Run (lupa, Lua 5.2, the ALE dialect):

    python integrations/ale/audit/rw_reload_test.py

11 PASS: each mapping, the whole registry (every name reloads, the list is sorted), the
creature_template entry and its refusal, an unknown table, and a missing global `RunCommand`.
The core patch was not compiled: no CMake/MSBuild in this task, per the rules.

## Not compiled or run

- The core patch: not compiled. `LoadSpellRanks` is public (`SpellMgr.h:774`) and already
  called from `World.cpp:412`, so the handler only reuses an existing public loader.
- No worldserver, no DB, no client.

## Open questions

1. The reload command is queued, so `RWReload` returning true means "accepted", not "done".
   A caller that needs the new data in the same tick has to wait for the next world update.
2. `spell_area` reload with an aura already applied by an area trigger: the aura is not
   re-evaluated until the next area check. That is the core's existing behaviour, not changed.
3. The rw_native DLL's upsert functions for these tables stay in place; this adds the reload
   route but does not remove them. Removing a DLL table entry should happen only after the
   reload route has been used in game for that table.

## How to check in game after deploy

1. Coordinator: apply the core patch, build, deploy, restart.
2. `.reload spell_ranks` in the console: Server.log shows "Reloading Spell Rank chains..." and
   ">> Loaded N spell ranks..." without errors, and chat gets the "reloaded" line.
3. In a Lua script the server loads: `RWReload("spell_ranks")` returns `true, "reload spell_ranks"`;
   after one world tick the rank chain of a known multi-rank spell (e.g. Frostbolt) is rebuilt
   (`GetSpellWithRank` / next-rank behaviour still correct), and an existing aura still ticks.
4. `RWReload("nope")` returns `nil` and sends nothing; `RWReloadTables()` lists 18 names.
