# H01-05 — Live `spell_dbc` insert (new spells)

Status: accepted live 2026-12-07; BridgeLab v5 live spell insertion and the remaining startup-only limitations are recorded in `handoffs/2026-12-03-h01-finish.md` and `integrations/native/rw_native/CONTRACT.md`. Priority: P0 (series H01, see H01-01). The hardest table in the series.
Blocked by: H01-01, H01-02. Runs in parallel with H01-03, H01-04 and H01-06. It owns `spell.cpp`
in the DLL.

## Goal

`rw_native.spell_dbc.upsert(id)` adds a spell row from `spell_dbc` to the running server, so
that `CastSpell`, `CastCustomSpell`, `AddAura` and item on-use spells work with it. Insert only
at first. Replacing a spell that's already loaded is out of scope unless H01-02 allows a safe
subset.

## Notes

- The core builds `SpellEntry` (the DBC store and the `spell_dbc` overrides) and then `SpellInfo`
  objects in `SpellMgr`, followed by many post-processing passes: spell custom attributes,
  ranks, linked spells, proc data, area and pet links, bonus data. Map out what a single new
  spell needs and in what order, then add only those passes for one id.
- Existing spell-id arrays in `SpellMgr` can be sized to the DBC's maximum id. A new id past
  that maximum needs the arrays to grow without moving live `SpellInfo` objects that auras point
  to. Check this first.
- The client also needs the spell (name, icon, cast bar): a `Spell.dbc` patch row for stock
  clients. RustWrath can read spell data from the server instead (H01-07).
- Spellwright v3 and Spellforge already hold about 26,000 custom ids
  (`integrations/sql/DUMMY_POOLS.md`). Use the 850000+ band; WM's ranges belong to WM.

## Acceptance

On BridgeLab with the owner present: insert a new damage spell and a new aura spell, cast both
from ALE on a creature, and see damage and the aura applied and removed correctly. Nothing
restarts.
