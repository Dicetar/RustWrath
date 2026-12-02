# H01-04 - Live gameobject_template and creature_template_model upsert

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/h01-04-object-and-model-upsert
Issue: 10
Next: land on main; then the owner builds the DLL and runs the first live upsert.

## Scope

`integrations/native/rw_native/`: the `gameobject_template` and `creature_template_model`
sub-tables, the one loader helper they need, and the contract amendment for how the first
implementations work.

## What exists now

- `api.h`: `rw_native::Symbol(char const*)` (a decorated symbol's address in the verified
  image, or null) and `rw_native::Log(std::string const&)`. One shared line each, so H01-03 and
  H01-04 do not each invent a Lua binding inside the loader.
- `loader.cpp`: those two definitions and the two registration lines in `RegisterTableHooks`
  (`gameobject_template`, `creature_template_model`). No other loader behavior changes.
- `table_support.h`: the Lua 5.2 calls a table module needs (push values, build a table, read an
  integer argument, refuse with `nil, reason`), resolved per module through `Symbol`. This is
  the shared piece H01-05/H01-06 can use.
- `gameobject_template.cpp`:
  - `upsert(entry)` re-reads `gameobject_template` and `gameobject_template_addon` through the
    core's own `ObjectMgr::LoadGameObjectTemplate` / `LoadGameObjectTemplateAddons`, so the
    type switch, `ScriptId`, AIName log and addon checks are the startup load's.
  - `type` is never replaced: the pre-reload row is snapshotted and restored when the DB type
    differs (a spawned object's C++ class is fixed at spawn).
  - `upsert_range` snapshots the range's types, reloads once, and checks each entry.
  - Returns `true, info` with `type`, `display_id`, `name`; one `[rw_native]` line per call.
- `creature_model.cpp`:
  - `upsert(creatureId)` snapshots every creature's `Models`, clears them, runs
    `ObjectMgr::LoadCreatureTemplateModels` once and keeps the result. On any failure the whole
    snapshot is restored, so a refused call changes nothing.
  - Refuses a creature the store does not already hold (adding a new `creature_template` live is
    out of scope) and a creature left with no models.
  - `upsert_range` is one snapshot/reload for the whole range.
  - Returns `true, info` with `model_count` and the `models` array.
- `CMakeLists.txt`: the two table files are added to the implementation DLL only.
- `CONTRACT.md` (owned by H01-02, amended here): the table-wide re-read rule and its cost, and the
  creature-model skip wording now match the implementation.

## Why a table-wide re-read

Per-row mutation would need a second copy of `LoadGameObjectTemplate`'s type switch and the
creature model checks, plus a synchronous world-DB query and Field ABI from this DLL — all
unverifiable without the owner's build. Calling the core's loader is correct by construction and
costs one startup-shaped read per call. `upsert_range` amortizes it. A later per-entry
implementation can replace it without changing the API.

## Verification

- Source: written against the deployed loader source (`ObjectMgr.cpp`) and the PDB's exact
  symbols (`?LoadGameObjectTemplate@ObjectMgr@@QEAAXXZ`,
  `?LoadCreatureTemplateModels@ObjectMgr@@QEAAXXZ`, the two getters, `ObjectMgr::instance`).
- Compilation: not run; no local C++ build (owner rule), and CI does not compile the DLL.
- Focused check: none. This is source-only until the owner builds.
- Live server: not run. First load needs the owner present, after a DB backup.
- In game: not run.

## Known limits

- A `CreatureDisplayID` the loader skips is logged by the core and silently absent from the list;
  the call cannot see the skipped row without its own DB query.
- The table-wide re-read blocks the world thread for the length of the startup load. That is the
  accepted first-version cost; measure it at the first owner run before deciding on a per-entry
  rewrite.
- A `.reload ALE` before the deferred call runs still drops the pending upsert (H01-02 rule).

## Remaining

- Owner: build `rw_native_2.dll` (the implementation version bumps) with the README's command,
  copy it beside `rw_native.dll`, `.reload ALE`.
- Owner: spawn an object of a newly added type and a creature using a newly added model, with the
  DB backup in place.
