# H01-05 - Live spell_dbc insert: structural finding

Status: resolved 2026-12-03 by option 2 with a layout gate, see 2026-12-03-h01-finish.md (was: blocked)
Owner: OpenCode / DeepSeek V4.1 Flash (investigation only)
Branch: docs/h01-05-spell-dbc-blocker
Issue: none; this note records why the ticket cannot land as a DLL-only change.

## What the ticket asks

`rw_native.spell_dbc.upsert(id)` makes a new `spell_dbc` row castable: `CastSpell`,
`CastCustomSpell`, `AddAura` and item on-use spells work with it, with no restart. H01-05 itself
says it is the hardest table and asks the worker to map what a single new spell needs, and to
check the id-array growth first.

## What was checked (deployed source and PDB, 2026-12-03)

- `sSpellStore` is a public `DBCStorage<SpellEntry>` and can take the row: the public
  `DBCStorage::LoadFromDB("spell_dbc", SpellEntryfmt)` re-reads the override table, and
  `SetEntry` can install one. Neither deletes live `SpellInfo` objects.
- A `SpellEntry` alone is not castable. Every cast path goes through
  `SpellMgr::GetSpellInfo(id)`, which reads `mSpellInfoMap[id]` (`SpellMgr.h:733`).
- `mSpellInfoMap` is **private** (`SpellMgr.h:831`), and so is the non-const
  `SpellMgr::_GetSpellInfo` (`SpellMgr.h:767`). There is no public way to store a new
  `SpellInfo*` in an existing slot.
- The only public builder, `SpellMgr::LoadSpellInfoStore()` (`SpellMgr.cpp:2903`), calls
  `UnloadSpellInfoStore()` first, which `delete`s **every** `SpellInfo`. Live auras, casts and
  caches hold `SpellInfo const*`, so on a running server with players this is a dangling-pointer
  crash, not a reload.
- The per-spell post-processing passes (custom attributes, ranks, linked, procs, areas, pet auras,
  bonuses, enchant custom attr) are whole-store `SpellMgr` passes. They are safe to re-run, but
  they need the new `SpellInfo` to be in `mSpellInfoMap` first.
- Ids in RustWrath's 850000-859999 band are below the store's maximum (the server's Spell.dbc
  carries ids up to 997999), so `mSpellInfoMap` already has the slot; no vector growth is needed
  for the band. The blocker is writing that slot, not sizing it.

## Options and their cost

1. **A small core hook** — for example `SpellMgr::AddSpellInfo(uint32 id)` that grows the map if
   needed, constructs `SpellInfo` from `sSpellStore`, installs it, and runs the per-id passes.
   Correct and small, but it is a C++ core change: a rebuild is exactly what the owner's
   hotpatch-only rule forbids and is the owner's call (the 2026-10-31 client-host precedent).
2. **Private-layout surgery from the DLL** — read `SpellMgr`'s member offset for
   `mSpellInfoMap` from the PDB type information, construct `SpellInfo` through its resolved
   constructor, write the pointer into the existing slot, then re-run the whole-store passes.
   No rebuild. Risks: the constructor indexes effect/aura/target arrays and can `ASSERT` on a
   malformed row (the DLL would have to pre-validate every index); a wrong offset corrupts
   `SpellMgr`; any missed pass leaves a half-initialised spell. This is an owner-present
   experiment with a DB backup, not a blind landing.
3. **Blocked, insert-only refusal** — register `spell_dbc.upsert` returning
   `nil, "spell installation needs a core hook"`, and keep the rest of H01 live. Honest, but does
   not meet H01-05's goal.

## Recommendation

Option 1 if the owner will allow one rebuild for a supported loader; otherwise option 2 as a
separate, owner-present session. Do not land option 2 unbuilt: unlike items, game objects and
enchant rows, a wrong pointer here takes the whole server down on the first cast.

## What is not done here

No `spell.cpp`, no registration line, no contract change. The rest of H01 (items, objects,
models, enchants, the client notice) does not depend on this ticket and can proceed live.
