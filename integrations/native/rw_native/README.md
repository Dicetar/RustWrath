# `rw_native` loader

This directory contains the H01-01 native loader for the deployed BridgeLab
`worldserver.exe`. It is a Windows DLL loaded by ALE through
`require("rw_native")`. The loader never links against the statically linked Lua
runtime or against worldserver code.

## Build

Build it with the exact BridgeLab source and build tree that produced the running
executable, `run/bin/worldserver.exe` (`run/worldserver.exe` is a stale copy whose PDB does not
match). From a Visual Studio developer shell (checked 2026-12-03 with the VS 18 Build Tools,
MSVC 14.50, and the CMake/Ninja that ship with them):

```powershell
cmake -S integrations/native/rw_native -B integrations/native/rw_native/build -G Ninja `
  -DCMAKE_BUILD_TYPE=Release `
  -DAC_SOURCE_DIR=D:/Projects/wow/server/WM_BridgeLab/src/azerothcore `
  -DAC_BUILD_DIR=D:/Projects/wow/server/WM_BridgeLab/build `
  -DRW_NATIVE_IMPLEMENTATION_VERSION=8
cmake --build integrations/native/rw_native/build
```

`AC_DEPS_DIR` (Boost and OpenSSL) defaults to `<BridgeLab>/deps`, beside `src`. The include set
and definitions mirror the deployed `game` target (`build/src/server/game/game.vcxproj`).

## Install (live, no restart)

1. Copy `rw_native.dll` and `rw_native_<n>.dll` to `run/lua_cmodules/`. Never put a DLL under
   `lua_scripts`: ALE treats every file there as a script and the names collide.
2. Copy `integrations/ale/rw_native_bridge.lua` to `run/lua_scripts/`, keeping that name. A
   bridge named `rw_native.lua` makes `require("rw_native")` load the bridge itself (ALE's
   `lua_scripts/?.lua` path is searched before C modules) and the DLL never runs.
3. ALE auto-reloads (or `.reload ALE`). The bridge adds `lua_cmodules/?.dll` to `package.cpath`
   itself, so `ALE.RequireCPaths` stays empty. The first load in a process stalls the world
   thread for 10-25 s while symbols are looked up, or about 1 s when `rw_native.symbols` is there
   (see "Symbol file"); later reloads take under 1 s.
4. The server log shows `[rw_native] bridge loaded; tables: ...` (eight names).
   `run/lua_cmodules/rw_native.log` records every loader and upsert line with a time stamp;
   BridgeLab runs headless, so stderr is not visible.

Live on BridgeLab since 2026-12-03 (version 5, worldserver pid 21868): the acceptance in the
H01 finish note passed for H01-01, -03, -04, -05 and -06 and WM's H01-08 lane. Version 6 (same
day, no restart) adds `item_template.refresh_all()`; first use doubled every stack size. Version 7
(2026-12-05, no restart) adds `spellitemenchantment_dbc.set_required_level`; first use took the
required level off the 46 T6/T7 enchants. Version 8 (2026-12-14, no restart) adds `quest_template`.

## Symbol file

DbgHelp needs up to 1.5 s per function name, with the world stopped. From version 8 the answers are
kept in `rw_native.symbols` beside the DLL. Its first line names the exact server build, so a file
from another build is ignored and rewritten; deleting it only costs the next load its time. To
avoid the stall on a running server, load the new DLL once in a copy of the same
`worldserver.exe` and PDB and install that copy's file together with the DLL.

## Quest link test

`quest_links.h` (which quests a change relinks, and to what) does not need the server:

```powershell
cl /std:c++20 /EHsc /W4 tests\quest_links_test.cpp
```

Run `quest_links_test.exe`; it prints `quest links: ok`. It covers named cases and thousands of
random link changes, each compared with a full recomputation.

## Server-fed rows (client half)

A stock client DBC has no row for a live-added enchant (or the server-only bands). The bridge
sends such rows as `RWROW\t<table>\t<id>\tkey=value...` addon whispers (on live apply and, for
enchants 100500-100999, at login; `rw_native_send_rows(player, table, first, last)` resends).
The client applies them in `crates/benilla-app/src/server_rows.rs`, one handler with the whole
World: a new table is a new arm in `apply`, so it patches live; new rows need no client change.
Today: `spellitemenchantment_dbc` (name, flags, min_level) into the enchant catalog.

The server tree and live binaries are deployment targets only; no source or binary from
BridgeLab is committed here.

## ABI gate and versioning

At module open the implementation:

1. reads the running executable's RSDS CodeView GUID and age;
2. asks DbgHelp to load the PDB (eagerly, about 2 s once per process) and refuses if
   its GUID or age differs;
3. resolves the Lua entry points from the verified PDB, by their decorated names;
4. resolves `ObjectMgr::instance` and `ObjectMgr::GetItemTemplate` before exposing
   the diagnostic `probe_item_name(25)` call.

A failure returns no Lua module and emits a `[rw_native]` diagnostic. It does
not patch, rebuild, or alter `worldserver.exe`. A table module whose symbols are
missing, or (for `spell_dbc`) whose compiled layout differs from the PDB's type
records, is left out and logs why; the others still register.

Offline check, 2026-12-03, against `run/bin/worldserver.exe` (PDB GUID
`E6BE9B0C-9636-436D-A9AA-54D00FACAFD0`, age 230): every decorated name the modules
use resolves, and the `spell_dbc` layout gate's sizes and offsets equal the PDB's.
Live load: see "Install" above.

`rw_native.dll` is a stable shim. It loads the numerically newest
`rw_native_<n>.dll` beside itself. Because Windows keeps a loaded DLL mapped,
new implementations use a new number; never overwrite a versioned DLL while
worldserver is running. Keep the old file until the process has stopped, then
remove obsolete versions.

The implementation exports `version()`, `abi()`, `probe_item_name(25)`, and the
table sub-tables that are compiled in: `item_template` (H01-03),
`gameobject_template` and `creature_template_model` (H01-04),
`spellitemenchantment_dbc` (H01-06), `spell_dbc` (H01-05, insert only) and the `spell_proc` /
`spell_linked_spell` refreshes for loaded spells (H01-08), and `quest_template` (v8). Each has
`upsert(entry)` and `upsert_range(first, last)` returning `true, info` or
`nil, reason`; see `CONTRACT.md`. `probe_item_name(25)` is the H01-01 acceptance
probe and reads the stock item 25 name through the verified `ObjectMgr` call.

## Reload and owner check

`.reload ALE` closes and recreates the Lua state. It does not unload DLLs, so
this module remains mapped and the stable shim must not be replaced during a
reload. A first load is a live native-code operation: the owner must be
present, take a DB backup first, and keep the character session out of active
play. The owner should run:

```lua
local rw = require("rw_native")
assert(rw.version() == "1")
assert(#rw.abi() > 0)
assert(rw.probe_item_name(25) ~= "<missing>")
print(table.concat(rw_native_tables(), ", "))   -- the ALE bridge's list
```

Then one table call, deferred out of any map event as the contract requires:

```lua
CreateLuaEvent(function() rw_native_apply("item_template", 810000) end, 1)
```

Then test the negative gate only with a copied/mismatched PDB in a disposable
DLL load attempt. Do not swap the PDB beside the deployed executable. The
expected result is a clear `[rw_native] matching PDB GUID/age ...` refusal and
a still-running worldserver.
