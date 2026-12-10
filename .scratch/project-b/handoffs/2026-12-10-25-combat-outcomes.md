# Ticket 25 — full-mitigation combat-log outcomes

Status: ready to merge
Owner: Codex / Sol
Branch: fix/25-combat-outcomes
Issue: 25
Next: Integrator reviews/reads final-push CI; owner checks a real fully mitigated cast/shot.

Base: fetched origin/main `4d3a88be5`; worktree `D:/Projects/wow/worktrees/25-combat-outcomes`.
Source: `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs` only, plus this note,
the ticket and the F05 combat-log source-slice ledger entry. Ticket 27, its reconnect test,
and ledger D05/D08/D09 are untouched.

Gap closed in source: zero-damage spell/Auto Shot damage packets now emit the 13-value
SPELL_MISSED/RANGE_MISSED tuple with ABSORB, BLOCK or RESIST and its integer amount,
in that precedence. Split damage keeps its damage tuple even at zero. Empty outcomes and
miss-type zero retire without an event or name wait; server state/damage are not simulated.

Reference: preserved 12340 checkout `D:/Projects/wow/reference/wowdecomp-reference`, pin
`e67b6ffef23655dc7da061cb2d36b7963f6ef71a`, `WoW/Source/Object/ObjectClient/UnitCombatLog_C.cpp`:
`UnitCombatLogSpellDamage` 0x00751C40 (manual VERIFY), `UnitCombatLogSplitDamage`
0x00752DE0, `CombatLogEntry::PushEvent` mitigation-amount slots. No reference code copied.
The separate HandleSpellLogMiss a5/event-41 reconstruction ambiguity remains; its existing
SPELL_MISSED classification is preserved rather than inferred from the damage-packet path.

Four focused Rust cases added to the existing feed tests: full-mitigation precedence/arity,
ranged absorb, silent/split zero outcomes, and queue retirement before name resolution.
Cases are source only, not executed locally. New calls were reread against existing APIs:
apply_spell_damage/apply_spell_miss take the hit, two u64 scope values and f64 time;
ScriptValue::Int takes i64; absorb/block are u32 and resist is i32, explicitly widened
to i64 in the new helper; RunSystemOnce is imported;
UiScript::run/eval and existing cast_display/cast_spells helpers are reused.

Verification: standalone rustfmt --edition 2021 --check and git diff --check before the
single push. No Cargo, live process inspection, game/server/database start or deploy.
CI is intentionally not watched or rerun; the integrator owns it under agents-board.md.
Owner checks remain: real spell and Auto Shot fully absorbed/blocked/resisted, correct
stock combat-log row/filter/history, one event per server result, then the pinned Firna
baseline attack/Heroic Strike route and visible refusal checks. No live acceptance closes.
