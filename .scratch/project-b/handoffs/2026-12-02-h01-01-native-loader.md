# H01-01 — Live native loader for the worldserver (gate)

Status: ready to merge
Owner: Codex / Claude Opus 5.5
Branch: feat/h01-01-native-loader
Issue: 4
Next: owner builds the DLL against BridgeLab and performs the first guarded live ALE load after a DB backup.

## Scope

Owns `integrations/native/rw_native/` for the H01-01 loader skeleton, ABI identity check,
DbgHelp symbol resolution, Lua module registration, and build/run documentation. H01-02 owns
`CONTRACT.md`; later table tickets own their individual DLL source files and registration lines.

## Verification

- Source: loader skeleton, PDB identity gate, DbgHelp resolution, stable shim, versioned implementation selection, registration hook, CMake and owner runbook reviewed.
- Compilation: not run; owner/build boundary forbids unasked DLL builds.
- Focused check: source structure and `git diff --check` passed; no binary check.
- Live server: not run; requires owner, DB backup, and first-load presence.
- In game: not run.

## Delivered

`integrations/native/rw_native/` contains the stable `rw_native.dll` shim, versioned
`rw_native_<n>.dll` implementation target, shared API registration hook, PDB GUID/age gate,
Lua/ObjectMgr symbol resolution, `version`, `abi`, and `probe_item_name(25)`, plus the owner
build and live-load runbook. No server tree, binary, PDB, DB, Cargo, or client changes are in scope.

The owner must build with the exact deployed BridgeLab source/build paths, copy both DLLs to
`run/lua_cmodules`, configure `ALE.RequireCPaths`, back up the DB, and be present for the first
`.reload config` / `.reload ALE` load. Later H01 tickets add the table hooks at the marked
registration seam.
