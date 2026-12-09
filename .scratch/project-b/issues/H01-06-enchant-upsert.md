# H01-06 — Live `spellitemenchantment_dbc` insert

Status: accepted live 2026-12-07; BridgeLab v5 enchant application/tooltip proof and v7 required-level refresh are recorded in `handoffs/2026-12-03-h01-finish.md` and `integrations/native/rw_native/README.md`. Priority: P0 (series H01, see H01-01).
Blocked by: owner follow-up only if the accepted live contract changes. Runs in parallel with H01-03, H01-04 and H01-05. It owns
`enchant.cpp` in the DLL.

## Goal

`rw_native.spellitemenchantment_dbc.upsert(id)` adds an enchant row the running server can apply
to items. The first use is tier-6+ random enchants for the Enchant Bottle and random-enchant
roller (`integrations/ale/rustwrath_random_enchants.lua`, which has `MAX_TIER 5` until those
exist).

## Notes

- Follow how the core loads `SpellItemEnchantment` (the DBC store plus `spellitemenchantment_dbc`
  overrides) and anything indexed from it. `rustwrath_random_enchants.lua` reads required
  levels from the DBC file on disk, so it has to learn about live-added rows too (`upsert`'s
  return, or a reread).
- The client needs the enchant text: a `SpellItemEnchantment.dbc` patch row for stock clients.
  RustWrath can take it from the server (H01-07).
- WM's enchant range is 100500–100599 (100520, 100525 and 100530 taken). Agree a RustWrath range
  in H01-02.

## Acceptance

On BridgeLab with the owner present: insert a new enchant, apply it with
`item:SetEnchantment`, and see the stats on the character and the text on the RustWrath tooltip.
