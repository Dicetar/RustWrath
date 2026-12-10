# Ticket 25 — loaded spell outcome visibility

Status: ready to merge
Owner: Codex / Sol
Branch: fix/25-hidden-spell-outcomes
Issue: 25
Next: Integrator reviews; owner verifies visible combat outcomes against hidden spell metadata.

Base: fetched origin/main `4d3a88be5`; own worktree `25-hidden-spell-outcomes`.
Only source file: `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs`, shared with
Sol's separate mitigation and reflection slices. Preserve all three independent changes
when integrating. Ticket 27, its reconnect test and ledger D05/D08/D09 are untouched.

Gap closed for loaded spell definitions: damage and miss queues retire rows marked
Attributes 0x80/0x100 or with an empty name before resolving endpoint names. They reuse
the existing narrow outcome gate. Cast-only learn-effect/AttributesEx4 restrictions do
not suppress damage/miss outcomes. Existing missing-catalog nil-name fallback is preserved;
this does not claim that the missing-record path now matches the original client's drop.

Reference: preserved 12340 checkout `D:/Projects/wow/reference/wowdecomp-reference`, pin
`e67b6ffef23655dc7da061cb2d36b7963f6ef71a`, `WoW/Source/Object/ObjectClient/UnitCombatLog_C.cpp`:
`UnitCombatLogSpellDamage` 0x00751C40 (manual VERIFY), `UnitCombatLogSplitDamage`
0x00752DE0, and `UnitCombatLogSpellMissed` 0x00751B80. The named-record/Attributes gate
is narrower than `SpellIsHiddenInCombatLog`'s cast-only filter. No source was copied.

Two focused cases added in the existing feed module: hidden/unnamed metadata drains
both queues without waiting for unknown casters; cast-only restrictions still deliver
normal damage and miss rows. Not executed locally. New calls reread: catalog.get(u32)
returns Option<&SpellDisplay>, matching the existing narrow helper; apply_spell_damage
and apply_spell_miss take hit + u64/u64/f64; UiScript::run/eval use &self; test count is
i64, queue length usize, unresolved counters u64. RunSystemOnce is imported at the helper.

Checks before the single push: fresh origin/main merge; standalone rustfmt --edition 2021
--check on the touched file; git diff --check; current board and merged-branch review.
No Cargo, client/server/database start, deploy, process inspection, CI commands/watch/
rerun/cancel. Existing CI runs are left untouched; the integrator handles their results.

Owner checks remain open: ordinary/critical/ranged/spell combat-log rows still appear;
hidden spell results do not leak into stock log filters/history; resource, target reaction,
damage and credit are server-owned. Firna's real fight/cast/refusal route is unchanged.
