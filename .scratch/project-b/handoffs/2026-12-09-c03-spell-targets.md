# C03 — Preserve full received spell target blocks (corpse masks)

Ticket 18 slice (first-loop C03). Source-only; no Cargo, client, server or DB command was run.

## Change

`crates/benilla-protocol-wrath/src/gameplay.rs` `read_spell_targets`: the single packed object
guid already read for unit/minipet/gameobject now also resolves the two corpse masks
(`TARGET_FLAG_CORPSE_ENEMY`, `TARGET_FLAG_CORPSE_ALLY`) into `SpellTargets::unit` instead of
silently dropping them. The reference resolves a corpse guid through
`ClntObjMgrObjectPtr(..., TYPE_UNIT)` (`Spell_C.cpp:7867`), so a corpse target is a unit, not a
gameobject.

Focused reader test `a_corpse_target_keeps_its_object_guid_as_the_unit` covers the corpse-ally
branch (unit, no gameobject) and the gameobject branch (gameobject, no unit).

## Not done / next

- Live target/cast acceptance remains owner-run (F05).
- The other spell-target mask arms (item, source/dest, string) are unchanged.

## Handoff

- Exact identity: `fix/18-c03-spell-targets`, one commit on top of `origin/main`.
- Changed paths: `crates/benilla-protocol-wrath/src/gameplay.rs`,
  `.scratch/project-b/compatibility/first-loop-behaviors.md` (C03 row),
  `.scratch/project-b/issues/18-stock-replacement-inventory.md` (status line + F05 evidence),
  `.scratch/project-b/handoffs/2026-12-09-c03-spell-targets.md`.
- F05 evidence is appended by both this branch and `fix/18-c09-aura-all-replacement`; the
  integrator should keep both notes when merging.
