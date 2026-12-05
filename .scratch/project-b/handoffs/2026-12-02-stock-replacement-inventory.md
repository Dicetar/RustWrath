# Stock replacement inventory — combat-log swing reconciliation

Status: ready to merge
Owner: Pi / Claude Opus 5.5
Branch: audit/stock-replacement-inventory
Issue: 18
Next: owner runtime observation for filtered combat-log delivery and stock history walk; continue with the next unowned ledger row

## Scope

This pass reconciles the stale issue-18 “Combat-log swing damage/miss” gap against the current `origin/main` source. The former gap was already landed by `oc/wrath-combat-log-swing`, so no duplicate implementation was created.

## Current source evidence

- `crates/benilla-protocol-wrath/src/gameplay.rs:2315-2331` defines the raw Wrath `AttackerState` facts; `:4491` decodes `SMSG_ATTACKERSTATEUPDATE` into that event.
- `crates/benilla-app/src/wrath.rs:3978-4000` owns the scoped, bounded `WrathSwing` queue and records overflow in `swing_dropped`; the packet bridge applies the raw hit fields at `:11802`.
- `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs:478-526` drains the queue and signals `COMBAT_LOG_EVENT_UNFILTERED`; `:1665-1939` applies the 12340 classification and builds `SWING_DAMAGE` / `SWING_MISSED` tuples.
- Focused feed coverage in the same module exercises damage, block, absorb/resist, dodge, parry, retired melee-spell rows, and the exact event argument shapes.
- `crates/benilla-ui/src/script/combat_log.rs` records every unfiltered tuple, retains bounded history, prunes by `combatLogRetentionTime`, and implements filter/cursor/current-entry queries.

## Changes

- Updated `.scratch/project-b/issues/18-stock-replacement-inventory.md` with a dated reconciliation section.
- Updated the combat-log row evidence to include focused swing coverage and the landed source slice.
- Replaced swing implementation-gap wording in the overseer list with the remaining owner runtime proof: filtered event delivery and the stock `Blizzard_CombatLog.lua` history walk.

## Verification

- `git diff --check` passed.
- No Cargo command, test, build, client, server, or database command was run, per repository instructions and the owner’s existing build reservation.

## Remaining acceptance

The owner must exercise a live 3.3.5 client to confirm stock combat-log frame rendering and history traversal. Class-specific combat outcomes and the separate aura `RAID` policy gap remain open. This inventory update does not claim full stock replacement.
