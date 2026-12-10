# Ticket 25 — reflected spell outcome attribution

Status: ready to merge
Owner: Codex / Sol
Branch: fix/25-reflected-spell-source
Issue: 25
Next: Integrator reviews/reads final-push CI; owner checks a real reflected spell in the stock log.

Base: fetched origin/main `4d3a88be5`; own worktree `25-reflected-spell-source`.
Source change: `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs` only.
It shares that existing owner with the separate full-mitigation branch; combine both changes
when integrating. Each branch starts from fresh main and implements one independent gap.
Ticket 27, `benilla-combat-core/tests/reconnect.rs` and ledger D05/D08/D09 are untouched.

Gap closed in source: hitInfo 0x10 uses the target's GUID, name and type flags as the
combat-log source. The name-resolution queue asks for the effective source, so a known
reflecting target no longer waits for an irrelevant original caster. Split-damage bit 0x8
retains original-caster attribution even if 0x10 is also present. Normal outcomes are retained.

Reference: preserved 12340 checkout `D:/Projects/wow/reference/wowdecomp-reference`, pin
`e67b6ffef23655dc7da061cb2d36b7963f6ef71a`, `WoW/Source/Object/ObjectClient/UnitCombatLog_C.cpp`,
`CombatLog::HandleSpellNonMeleeDamageLog` 0x006D3840 (manual VERIFY), split early-return
and source-GUID selection before `UnitCombatLogSpellDamage`. No reference code copied.

Three focused cases added in the existing feed test module: reflected header identity/name/
flags; split/normal precedence; and delivery with an unknown original caster without replay.
Not run locally. API reread: effective GUID is u64; endpoint_name accepts &UiScript,
&WrathWorldView, optional &NameCache, u64 and Ask and returns Option<String>;
combat_log_header accepts &str names; apply_spell_damage takes the hit, two u64 scope
values and f64 time. Existing ScriptValue, script_with_units and RunSystemOnce are reused;
the trait import is local to the feed test and UiScript::eval::<i64/bool> is supported.

Before the single push: merge origin/main, standalone rustfmt --edition 2021 --check on
the sole touched Rust file, git diff --check and board/merged-branch check. No local Cargo,
client/server/database start, deploy, process inspection, CI watch or rerun.
Owner acceptance remains open: trigger a real reflection, verify source/dest identity and
stock filters/history, and compare a normal cast and split-damage event. No damage,
credit or reflection outcome is created client-side. CI is for the integrator to read.
