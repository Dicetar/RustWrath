# H01-03 — Live `item_template` upsert

Status: in progress
Owner: Pi / Claude Opus 5.5
Branch: feat/h01-03-item-template-upsert
Issue: 8
Next: map the deployed item loader and expose the bounded Lua upsert through the loader registration seam.

## Scope

Owns `integrations/native/rw_native/item_template.cpp` and its registration line. H01-02's
contract is read-only and remains owned by its ticket. Server source, binaries, database and live
server remain read-only.

## Verification

- Source/reference: BridgeLab `ObjectMgr::LoadItemTemplates`, `ItemTemplate`, store accessors and
  database APIs inspected.
- Compilation: not run; the repository workflow reserves native DLL builds and live checks for the owner.
- Focused check: not run yet.
- Live server: not run; owner presence and a DB backup are required.
- In game: not run.

## Remaining

Implement the row read, validation/fixups, stable-node replacement, fast-index growth, category
index maintenance, Lua contract, and registration. Then commit and publish the task branch for
integration.
