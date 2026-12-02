# H01-01 — Live native loader for the worldserver (gate)

Status: in progress
Owner: Codex / Claude Opus 5.5
Branch: feat/h01-01-native-loader
Issue: 4
Next: inspect the BridgeLab ABI and implement the loader skeleton with guarded symbol resolution.

## Scope

Owns `integrations/native/rw_native/` for the H01-01 loader skeleton, ABI identity check,
DbgHelp symbol resolution, Lua module registration, and build/run documentation. H01-02 owns
`CONTRACT.md`; later table tickets own their individual DLL source files and registration lines.

## Verification

- Source: ticket and repository workflow read; implementation not started.
- Compilation: not run; owner/build boundary forbids unasked DLL builds.
- Focused check: not run.
- Live server: not run; requires owner, DB backup, and first-load presence.
- In game: not run.

## Remaining

Need determine the smallest safe exported loader contract from the deployed executable/PDB and
server headers, then prepare exact owner build/load/check steps. No server tree, binary, PDB,
DB, Cargo, or client changes are in scope.
