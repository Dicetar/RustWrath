# `rw_native` loader

This directory contains the H01-01 native loader for the deployed BridgeLab
`worldserver.exe`. It is a Windows DLL loaded by ALE through
`require("rw_native")`. The loader never links against the statically linked Lua
runtime or against worldserver code.

## Build

The owner builds this DLL with the exact BridgeLab source and build tree that
produced the running executable. From a Visual Studio 2022 developer shell:

```powershell
cmake -S integrations/native/rw_native -B integrations/native/rw_native/build `
  -G "Visual Studio 17 2022" -A x64 `
  -DAC_SOURCE_DIR=D:/Projects/wow/server/WM_BridgeLab/src/azerothcore `
  -DAC_BUILD_DIR=D:/Projects/wow/server/WM_BridgeLab/build `
  -DRW_NATIVE_IMPLEMENTATION_VERSION=1
cmake --build integrations/native/rw_native/build --config Release
```

Copy both `rw_native.dll` and the versioned implementation (the build
above produces `rw_native_2.dll`; H01-04/H01-06 added table modules, so the
version is 2) to `D:/Projects/wow/server/WM_BridgeLab/run/lua_cmodules/`.
Add that directory to `ALE.RequireCPaths`, then use `.reload config` followed
by `.reload ALE`. Copy `integrations/ale/rw_native.lua` to
`run/lua_scripts/` as well: it loads the module, applies a row and sends the
`RWNATIVE` client notice. The server tree and live binaries are deployment
targets only; no source or binary from BridgeLab is committed here.

## ABI gate and versioning

At module open the implementation:

1. reads the running executable's RSDS CodeView GUID and age;
2. asks DbgHelp to load the PDB and refuses if its GUID or age differs;
3. resolves the Lua entry points from the verified PDB;
4. resolves `ObjectMgr::instance` and `ObjectMgr::GetItemTemplate` before exposing
   the diagnostic `probe_item_name(25)` call.

A failure returns no Lua module and emits a `[rw_native]` diagnostic. It does
not patch, rebuild, or alter `worldserver.exe`.

`rw_native.dll` is a stable shim. It loads the numerically newest
`rw_native_<n>.dll` beside itself. Because Windows keeps a loaded DLL mapped,
new implementations use a new number; never overwrite a versioned DLL while
worldserver is running. Keep the old file until the process has stopped, then
remove obsolete versions.

The implementation exports `version()`, `abi()`, `probe_item_name(25)`, and the
table sub-tables that are compiled in: `item_template` (H01-03),
`gameobject_template` and `creature_template_model` (H01-04), and
`spellitemenchantment_dbc` (H01-06). Each has `upsert(entry)` and
`upsert_range(first, last)` returning `true, info` or `nil, reason`; see
`CONTRACT.md`. `probe_item_name(25)` is the H01-01 acceptance probe and reads
the stock item 25 name through the verified `ObjectMgr` call. `spell_dbc` is
not registered: H01-05 is blocked on a core hook (see
`.scratch/project-b/handoffs/2026-12-03-h01-spell-dbc-blocker.md`).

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
