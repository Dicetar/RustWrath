# H01-06 - Live spellitemenchantment_dbc insert

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/h01-06-enchant-upsert
Issue: 11
Next: land after H01-04 (this branch carries its Symbol/table_support); then the owner builds.

## Scope

`integrations/native/rw_native/enchant.cpp`: the `spellitemenchantment_dbc` sub-table, its
registration line and its CMake source.

## What exists now

- `upsert(id)`: refuses an id the store already holds (DBC rows included) before doing anything;
  otherwise calls the core's own
  `DBCStorage<SpellItemEnchantmentEntry>::LoadFromDB("spellitemenchantment_dbc", fmt)` with the
  core's `SpellItemEnchantmentfmt` literal, then `SpellMgr::LoadEnchantCustomAttr`, and refuses
  if the row is still absent.
- Insert only: items store the enchant id and applied stats are cached, so a replay would make
  tooltips and stats disagree; the refusal is the contract's.
- `upsert_range` checks every id is absent, re-reads the override table once, checks every id
  landed, and returns the count.
- Returns `true, info` with `required_level`, `effect_types` and `amounts`; one
  `[rw_native]` line per call.
- Symbols: `?sSpellItemEnchantmentStore@@3V?$DBCStorage@USpellItemEnchantmentEntry@@@@A`,
  `?instance@SpellMgr@@SAPEAV1@XZ`, `?LoadEnchantCustomAttr@SpellMgr@@QEAAXXZ` (all confirmed
  in the deployed PDB).

## Verification

- Source: written against the deployed store and `DBCfmt.h`.
- Compilation: not run; no local C++ build (owner rule); CI does not compile the DLL.
- Focused check: none.
- Live server: not run. First load needs the owner present, after a DB backup.
- In game: not run.

## Remaining

- The roller change: `integrations/ale/rustwrath_random_enchants.lua` reads `RequiredLevel` from
  the DBC file once at load. Ids in the RustWrath band (100600-100999) must read
  `spellitemenchantment_dbc` or the `required_level` this call returns before the roller can pick
  them. Not done here: the ticket's live acceptance is the `SetEnchantment` stat/tooltip path.
- Owner: insert 100600+, apply it with `item:SetEnchantment`, check stats and tooltip.
