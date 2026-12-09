# H01-01 — Live native loader for the worldserver (gate)

Status: accepted live 2026-12-07 (BridgeLab v5/v6/v7 evidence in the 2026-12-03 finish handoff and `integrations/native/rw_native/README.md`). **Priority: P0, the owner's top priority** (2026-12-02: "make it hotpatchable"). Series H01 makes the world-DB tables that the running worldserver only reads at startup loadable live, so new content (items, objects, models, spells, enchants) never waits for a restart. This ticket is the gate: every other H01 ticket needs its loader.
Blocked by: nothing. Runs in parallel with H01-02.

## Why

The hotpatch-only rule (`.scratch/project-b/server-rebuild-batch.md`: no rebuild, no restart)
meets tables the core loads once: `item_template`, `gameobject_template`,
`creature_template_model`, `spell_dbc`, `spellitemenchantment_dbc`
(`integrations/sql/DUMMY_POOLS.md`). Today, new content in them waits for a start that's never
forced. The first consumer waiting on this is experimental alchemy
(`docs/architecture/alchemy-experimental-brewing.md`), whose brews, extracts and sludge must be
real, tradeable items.

## Facts found 2026-12-02 (re-check them when you start)

- Server: `D:\Projects\wow\server\WM_BridgeLab` (old path `D:\WOW\WM_BridgeLab`).
  `run\bin\worldserver.exe` and `run\bin\worldserver.pdb` both have the timestamp
  2026-11-17 01:47, from the deployed rebuild. Generator: Visual Studio 17 2022
  (`build\CMakeCache.txt`).
- ALE runs Lua 5.2 **linked statically** into `worldserver.exe` (`CMakeCache.txt`: "link lua
  statically"). The exe exports only `argon2*` functions, **not the Lua C API**.
- ALE calls `luaL_openlibs`, so `package.loadlib` and `require` of C modules are available
  (`modules/mod-ale/src/LuaEngine/LuaEngine.cpp:266`). `ALE.RequireCPaths` (in
  `configs/modules/mod_ale.conf`, currently empty) appends to the C path when ALE (re)loads.
- The stores live in `ObjectMgr` (`src/server/game/Globals/ObjectMgr.h`):
  `_itemTemplateStore` (`ItemTemplateContainer`) with the index `_itemTemplateStoreFast`
  (`std::vector<ItemTemplate*>`), `_gameObjectTemplateStore`, and `_creatureModelStore`.

## The route

1. A Windows DLL, built with the same compiler and the **same server headers and defines** as the
   deployed exe so that struct layouts match. ALE loads it with `require("rw_native")` from a
   folder named in `ALE.RequireCPaths`, which goes live with `.reload config` and `.reload ALE`.
2. The DLL can't link the Lua API or engine functions, because the exe doesn't export them. At
   `luaopen_rw_native` it resolves them from `worldserver.pdb` through DbgHelp: `lua_*` and
   `luaL_*`, `sObjectMgr`, and the functions each later ticket needs. Before resolving anything it
   checks that the PDB's GUID and age match the running exe's CodeView record, and **refuses to
   load** otherwise. A rebuilt exe must never get a stale DLL.
3. The DLL exposes a Lua table `rw_native` with `version()`, `abi()` (exe and PDB identity) and a
   registration hook, so each later ticket adds one file plus one registration line (see
   "Parallel work").
4. Everything runs on the thread that calls into ALE (the world update thread), and nothing is
   kept across ticks, matching the existing ALE scripts.
5. Unloading: `.reload ALE` closes the Lua state but the DLL stays mapped. Decide and write down
   whether a changed DLL needs a new file name per version (recommended: `rw_native_<n>.dll`, with
   the loader picking the newest) or whether it can't be replaced without a start.

## Where things go

- Source: `integrations/native/rw_native/` in this repo, with a CMake project that takes the server
  source and build paths as parameters. Never write into the server tree, which is read-only.
- The built DLL goes in `run\lua_cmodules\` (new folder, named in `ALE.RequireCPaths`). It is never
  committed.

## Acceptance

- `require("rw_native")` loads on the running BridgeLab server without a restart.
  `rw_native.abi()` reports the matching exe/PDB identity, and one resolved call works (for
  example reading `sObjectMgr->GetItemTemplate(25)` and returning its name).
- A mismatched PDB is refused with a clear log line, and the server keeps running.
- Written down: build steps, the PDB check, the versioned-file rule, and what `.reload ALE` does
  to the module.

## Risks and rules

- Native code inside the live server can crash it, and a crash *is* a restart. Do the first load
  only with the owner present, after a DB backup, and never during an owner's play session
  without asking.
- Building the DLL is not a server rebuild, but it is a build: the owner assigns it, as for Cargo
  (`AGENTS.md`). Source and the design can land first.
- Do not patch or rebuild `worldserver.exe`. If the PDB route proves impossible, stop and write
  down the structural reason and the smallest alternative. A one-time rebuild that adds a
  supported loader is the owner's call, as the client host was on 2026-10-31.

## Parallel work

H01-02 (contract) runs now. After this ticket lands its skeleton and registration hook, H01-03 to
H01-06 each own one table file in the DLL and can run at the same time. H01-07 (client) and
H01-08 (WM) need only H01-02. Claim each ticket with a GitHub issue that cites its file
(`docs/agents/issue-tracker.md`).
