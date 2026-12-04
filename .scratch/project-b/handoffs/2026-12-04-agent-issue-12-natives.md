# Agent task: issue 12 natives (2026-12-04)

Branch: `feat/addon-natives` cut from current `origin/main` (fetch first). Your own worktree only.

## Read first
- `AGENTS.md` and the docs it links (workflow, sync, active ownership).
- The issue note: `.scratch/project-b/issues/12-b009-addon-compatibility.md` — its acceptance list and named tests.
- Audit notes (2026-12-04): cited paths may have moved — re-ground every claim in current
  source. `net/gameplay{,/mover_control}.rs` now live in `crates/benilla-protocol-wrath/src/gameplay.rs`
  and `gameplay/mover_control.rs`. `docs/opencode/live-change-integration.md` and other
  docs retired by `da654b846` must not be cited.

## The slice
Implement "Next source slices" 1, 2 and 4 from the attached `addon-api-gaps.md` (on unmerged branch `feat/addon-natives`, commit `1fdd0c543`): register `GetClickFrame`, `SetBindingClick`, `SetOverrideBindingClick`, `ClearOverrideBindings`, `IsHelpfulSpell`, `IsHarmfulSpell` as real natives with existing owners (bindings, spell data) in the Rust UI host (`crates/benilla-app/src/ui_script/`, `wrath_security.rs`); make `JoinTemporaryChannel` submit the same join as `JoinChannelByName`. Follow 3.3.5 semantics (cite the reference). Add a focused test per native. Slice 3 (WrapScript/_onstate) is out of scope.
## Rules
- No Cargo, no client, no server, no push, no merge. Commit locally on the branch only.
- Rust: keep `rustfmt --edition 2021 --check <file>` clean on every touched .rs file.
- Do not touch alchemy (`integrations/ale/rustwrath_alchemy*`, alchemy docs).
- Use existing owners; no stub/constant returns; name unsupported branches.
- Finish by adding a short "Result" section to this brief file (what changed, files, tests
  added, what is not verified) and commit it with the work.

## Result

Implemented slices 1, 2 and 4; slice 3 (`WrapScript`/`_onstate`) was left out of scope.

### What changed
- `JoinTemporaryChannel` now shares `JoinChannelFromScript`'s body with `JoinChannelByName`,
  registering both names on the Wrath target only for the newer verb. This submits the same
  `ChannelCommand::Join` and returns the same `(id, shortcut)` pair. Reference:
  `ChatFrame_Scripts.cpp:2299-2356` (both `Script_JoinChannelByName` and
  `Script_JoinTemporaryChannel` return `JoinChannelFromScript(L, 0)`).
- Added the 3.3.5a binding natives to `crates/benilla-ui/src/script/keybind.rs`:
  - `GetClickFrame(name)` resolves a live frame wrapper whose own name matches the global.
  - `SetBindingClick(key, buttonName[, mouseButton][, mode])` stores
    `CLICK <button>:<mouse>` (mouse defaults to `LeftButton`), signals `UPDATE_BINDINGS`
    and returns 1/nil. Reference: `UIBindings_Scripts.cpp:468-505` (`0x00563940`).
  - `SetOverrideBindingClick(owner, isPriority, key, buttonName[, mouseButton])` stores a
    per-owner override in two priority lists. Reference: `UIBindings_Scripts.cpp:586-616`
    (`0x00563F10`), `UIBindings.cpp:1634-1647`, `OVERRIDEKEYBINDING::SetOverrideBinding`
    (`0x005603D0`).
  - `ClearOverrideBindings(owner)` removes every key's entry for that owner. Reference:
    `UIBindings_Scripts.cpp:200-214` (`0x005604F0`).
  - The dispatch view (`binding_keys`) now lays active overrides over the live table, so a
    priority-1 entry wins over priority 0 and an override key with no base binding joins the
    dispatch map (`CGUIBindings::GetKeyBinding`, `0x00562140`).
  - `execute_binding` runs the `CLICK <frame>:<button>` command on release, resolving the
    frame and using the host's one click slot. This is the consumer for the stored command;
    the reference's `ExecKey` arm is `0x00563150`.
- Added `IsHelpfulSpell`/`IsHarmfulSpell` to
  `crates/benilla-ui/src/script/spellbook.rs`, Wrath-only. They resolve the numeric
  `(slot, bookType)` form or the reference's name/rank form through `GetSlotFromLua`, then ask
  the existing spell catalog. Reference: `SpellBookFrame_Scripts.cpp:448,469,1306-1307`.
- Added `SpellDisplay::helpful_or_harmful` in
  `crates/benilla-formats/src/spells/display.rs`, the exact
  `SpellRec::IsHelpfulOrHarmful` walk (`0x007FE1B0`): ally flag, enemy flag, enemy implicit
  targets, then helpful implicit targets with target 1 gated on `SPELL_AURA_DUMMY`.
- Added `CallHost::spell_classification` (default `None`) and its app implementation in
  `crates/benilla-app/src/script_calls.rs` / `crates/benilla-app/src/ui_script/wrath_queries.rs`,
  backed by the existing `Spell.dbc` catalog.
- The secure-handle helpers in `wrath_security.rs` already checked
  `_G.SetOverrideBindingClick`/`_G.ClearOverrideBindings`; they now reach real globals. The
  restricted-environment allowlist now exposes `GetActionInfo`, `IsHelpfulSpell` and
  `IsHarmfulSpell` for Bartender's auto-assist snippet. Tests cover both paths.

### Files
- `crates/benilla-ui/src/script/channel.rs`
- `crates/benilla-ui/src/script/keybind.rs`
- `crates/benilla-ui/src/script/input_verbs.rs`
- `crates/benilla-ui/src/script/spellbook.rs`
- `crates/benilla-ui/src/script/host.rs`
- `crates/benilla-ui/src/script/wrath_security.rs`
- `crates/benilla-formats/src/spells/display.rs`
- `crates/benilla-app/src/script_calls.rs`
- `crates/benilla-app/src/ui_script/wrath_queries.rs`

### Tests added
- `channel.rs`: `join_temporary_channel_sends_the_same_join_as_join_channel_by_name`.
- `keybind.rs`: `get_click_frame_answers_the_named_frame_and_nil_elsewhere`,
  `set_binding_click_stores_and_dispatches_a_click_command`,
  `override_click_bindings_overlay_dispatch_and_clear_per_owner`.
- `spellbook.rs`: `is_helpful_spell_reads_the_book_slot_and_the_spell_owner`,
  `is_harmful_spell_reads_the_book_slot_and_the_spell_owner`.
- `wrath_security.rs`: `a_secure_handle_set_binding_click_reaches_the_binding_owner`,
  `the_restricted_environment_exposes_the_auto_assist_queries`.
- `benilla-formats/src/spells/display.rs`:
  `helpful_or_harmful_follows_the_client_classifier`.

### Not verified
- No Cargo build, test run, client, server or database command was run, per the brief.
- Only `rustfmt --edition 2021 --check` was run on every touched `.rs` file (all clean).
- The tests above were not executed; compilation and test results are unverified.
- `IsHelpfulSpell`/`IsHarmfulSpell` read the lent `Spell.dbc` catalog, so they answer nil with
  no call host lent (the same host-backed path as `GetSpellInfo`); the focused tests seat a host.
- The `CLICK` command uses the host's one click slot (`click_button`) on release rather than
  the reference's `OnLayerMouseDown`/`OnLayerMouseUp` pair; the secure-click/WrapScript
  execution path remains the slice-3 gap.
- The `mode` argument of `SetBindingClick` is accepted but not modelled: the host keeps one
  command per key.
- Deviation: the reference's `CanPerformAction(13)` permission check on the override setters is
  not modelled; the host has no equivalent action-13 gate, and Bartender's callers already
  return under `InCombatLockdown`.
- Deviation: `GetClickFrame` resolves the global name on each call instead of filling the
  reference's `s_clickFrames` cache, so a frame renamed after its first lookup would not be
  found by a later `CLICK` command. Bartender does not rename its buttons.
- The restricted environment is rebuilt per snippet, so a `_childupdate-assist-help` global
  (`G_assist_help`) does not persist into the later `UpdateAutoAssist` snippet. That secure
  execution-context gap is outside this slice; the allowlist now exposes the three queries the
  snippet needs.
- Bartender4/WMBridge were not loaded; only source-level native contracts are covered here.
