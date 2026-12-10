# Integrate final (2026-12-10)

Status: ready for the 12:34 push (local only; nothing pushed)
Owner: OpenCode / DeepSeek (SubQ Savant 1.4 Free)
Branch: `integrate-final` (local)
Worktree: `D:/Projects/wow/worktrees/integrate-final`
Issue: none (fifth list of `docs/deepseek-backlog.md`)
Base: fresh `origin/main` `1e5565bfe`; final branch is 31 commits ahead of it.

## Merged, in the backlog's order

| # | Ref | Tip |
|---|---|---|
| 1 | local `integrate-1234` | `e30742312` |
| 2 | `origin/fix/24-reconnect-realm-list` | `84404a0e6` |
| 3 | `origin/fix/24-session-scope-boundaries` | `26b45686a` |
| 4 | `origin/fix/25-combat-outcomes` | `dbb4c9a34` |
| 5 | `origin/fix/25-reflected-spell-source` | `66e68c891` |
| 6 | `origin/fix/25-hidden-spell-outcomes` | `c3a2c0bb4` |
| 7 | local `fix/12-unit-watch-host` | `715d1c7c1` |
| 8 | local `fix/16-receiver-test-frame` | `87e1dcda5` |
| 9 | local `fix/17-runtime-context-tests` | `558bb3675` |
| 10 | local `docs/21-liquid-variant-ledger` | `8fe1fef36` |
| 11 | local `fix/ale-audit-health` | `76bf5a06e` |

The `fix/26-*` branches were not merged (Sol combines them).

## Conflict resolutions

- **integrate-1234, `crates/benilla-ui/src/script/quest_log.rs`**: kept main's
  `is_complete` helper (`let index` + table lookup, Lua 5.0 safe) and dropped
  integrate's target-dependent `chunk` duplicate. The merged file is identical to
  `origin/main`. Restoring main's block alone would have left `index` undefined, so
  main's `let index` lines were kept with it.
- **fix/25-reflected-spell-source over fix/25-combat-outcomes,
  `crates/benilla-app/src/ui_script/wrath_combat_log_feed.rs`**: kept both
  `spell_damage_miss` (combat) and `spell_damage_source` (reflected) as separate
  functions; in `spell_damage_args` kept combat's `missed` guard first, then
  reflected's `source`/`source_name` shadowing. The guard returns before `source`
  is read. Both issue notes keep every status line.
- **fix/25-hidden-spell-outcomes over that merge, same file**: in the feed loop, kept
  hidden's unnameable/hidden removal block first, then reflected's
  `endpoint_name(..., spell_damage_source(&hit), ask)`. The test-module conflict
  interleaved both branches' additions, so the whole region was rebuilt as
  reflected's three tests (including `reflected_feed_does_not_wait_for_the_original_caster_name_or_replay`)
  followed by hidden's `feed_damage_and_miss_with_definition` helper and its two tests.
  Both issue notes keep every status line.
- **docs/21-liquid-variant-ledger, `issues/18-stock-replacement-inventory.md`**:
  kept the F05 combat/reflected/hidden sections and appended ticket 21's liquid
  variant section after them.

No other merge conflicted. No resolution was left unresolved.

## Verification (no Cargo or rustc run)

- `rustfmt --edition 2021 --check` passes on every changed Rust file:
  `glue_session/reconnect.rs`, `ui_quest/mod.rs`, `ui_script/wrath_combat_log_feed.rs`,
  `benilla-combat-core/tests/reconnect.rs`, `protocol-wrath/src/session.rs`,
  `protocol-wrath/tests/session.rs`, `ui/script/secure.rs`.
- Lupa audit suite rerun on the merged tree: all 16 `*_test.py` runners pass
  (including `skinning_test.py`), and the 10 standalone Lua tests pass through
  `run_lua_test.py` (souls shot/dummy/bosses/attune/bounties, charms, nightfall,
  weapon skills/play/movesets).
- Conflict resolutions reread against the real API: `WrathSpellMiss.caster: u64`,
  `cast_spells(impl IntoIterator<Item = (u32, SpellDisplay)>)`,
  `cast_display(u32, &str)`, `endpoint_name(..., unit: u64, ask)`,
  `SpellDisplay::{attributes, attributes_ex3, attributes_ex4, effects}`;
  `spell_damage_miss`/`spell_damage_source` each defined once; `missed` and
  `source` stay in scope at their uses; no duplicate fn names.

## Left

Nothing source-side for the integration itself. The single push, CI run and the
owner-run checks (route, combat, WM, liquid, addon taint, fishing/cooking) remain
with the integrator/owner. No ledger row names this item.
