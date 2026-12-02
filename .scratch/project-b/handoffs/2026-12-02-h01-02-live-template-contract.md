# H01-02 - The live-template contract (Lua API and guarantees)

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: docs/h01-02-live-template-contract
Issue: 6
Next: merge origin/main once and push HEAD:main, then close issue #6.

## Scope

One document, `integrations/native/rw_native/CONTRACT.md`: the Lua API and the per-table
insert/replace/refusal rules that H01-03 to H01-08 code against. No loader source, no server
tree, no build, no live run.

`CONTRACT.md` belongs to this ticket after landing. Other tickets comment on issue #6 instead
of editing it.

## What landed

- `integrations/native/rw_native/CONTRACT.md`: the module surface (`version`, `abi`, `tables`,
  `<table>.upsert`, `<table>.upsert_range`), the never-raise return shape, the world-thread /
  `CreateLuaEvent(fn, 1)` rule with the `ALE::OnWorldUpdate`-after-`sMapMgr->Update` evidence,
  the `RWNATIVE <table> <entry>` whisper notice and its Lua helper, logging, id bands, and one
  section per table with insert, replace, refused fields, `info` fields, client effect and the
  ticket's live acceptance.
- Key server facts the contract fixes:
  - `item_template` overwrites in place, so the map node and `ItemTemplate const*` stay valid;
    the fast index grows; the loader's corrections, price rates and `sSpellsByCategoryStore`
    entries are part of an insert.
  - `gameobject_template` refuses a `type` change: a spawned object's C++ class is fixed at spawn.
  - `creature_template_model` replaces the creature's whole `Models` vector and only works for a
    creature the store already holds; `_creatureModelStore` is `creature_model_info`, a different
    table.
  - `spell_dbc` and `spellitemenchantment_dbc` are insert-only; `DBCStorage::SetEntry` grows the
    index but deletes the replaced entry, and `SpellInfo` copies data, so a replay is not safe.
  - RustWrath enchant band 100600-100999 (WM 100500-100599).

## Verification

- Source: contract written against the deployed loader code (read-only reads of
  `D:/WOW/WM_BridgeLab/src/azerothcore`).
- Compilation: not applicable, no code.
- Focused check: not run.
- Live server: not run. Each H01-03..H01-06 ticket keeps its own live acceptance with the owner;
  this ticket claims nothing beyond the contract text.
- In game: not run.

## Remaining after landing

- Tell H01-01 (issue #4) what the loader must expose: the five table names, the never-raise
  return shape, and that the client notice is the caller's step (the loader only needs to provide
  the table hook).
