# Agent task: issue 12 secure handlers (2026-12-04)

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/addon-secure-handlers
Issue: 12
Next: Integrator review; owner-driven Bartender visibility/stance/drag checks remain.

Branch: `feat/addon-secure-handlers` cut from current `origin/main` (fetch first). Your own worktree only.

## Read first
- `AGENTS.md` and the docs it links (workflow, sync, active ownership).
- The issue note: `.scratch/project-b/issues/12-b009-addon-compatibility.md` — its acceptance list and named tests.
- Audit notes (2026-12-04): cited paths may have moved — re-ground every claim in current
  source. `net/gameplay{,/mover_control}.rs` now live in `crates/benilla-protocol-wrath/src/gameplay.rs`
  and `gameplay/mover_control.rs`. `docs/opencode/live-change-integration.md` and other
  docs retired by `da654b846` must not be cited.

## The slice
Implement "Next source slices" item 3 from the attached `addon-api-gaps.md`: wire `WrapScript` before/after bodies into the wrapped-script dispatch and run `_onstate-<state>` handlers from the state-driver tick, with 3.3.5 semantics (cite the reference: SecureHandlers / RestrictedEnvironment). Host: `crates/benilla-ui/src/script/wrath_security.rs` and its state-driver owner. Sibling unmerged branch `feat/addon-secure-handlers` (commit `c2a4ca0f1`) touched `wrath_security.rs`; read it with `git show c2a4ca0f1` and stay compatible. Add focused tests (wrapped pre-body can veto, post-body runs, `_onstate` fires on a state change).
## Rules
- No Cargo, no client, no server, no push, no merge. Commit locally on the branch only.
- Rust: keep `rustfmt --edition 2021 --check <file>` clean on every touched .rs file.
- Do not touch alchemy (`integrations/ale/rustwrath_alchemy*`, alchemy docs).
- Use existing owners; no stub/constant returns; name unsupported branches.
- Finish by adding a short "Result" section to this brief file (what changed, files, tests
  added, what is not verified) and commit it with the work.

## Result

Implemented slice 3: wrapped-script dispatch and `_onstate-<state>` execution.

### What changed
- `event::fire` now looks up the target frame's stored `WrapScript` rows and runs them around
  the original widget script. The newest wrapper is outermost, matching
  `CreateWrapClosure`/`CreateWrapper` in 3.3.5 `SecureHandlers.lua`.
  - Click family (`OnClick`, `OnDoubleClick`, `PreClick`, `PostClick`): pre returns
    `newbutton, message`; `false` halts the original and post, a new button replaces `arg1`,
    and a non-nil message runs post with `self,message,button,down` (`Wrapped_Click`).
  - `OnShow`/`OnHide` and `OnEnter`/`OnLeave`: pre returns `allow, message`; `false`
    halts and a non-nil message runs post (`Wrapped_ShowHide`/`Wrapped_EnterLeave`).
  - `OnMouseWheel` and `OnAttributeChanged` follow their reference signatures and post
    arguments; `_`-prefixed attribute names skip the pre body (`Wrapped_Attribute`).
  - `OnDragStart`/`OnReceiveDrag` follow `Wrapped_Drag`: `false` halts, `"message"`
    continues with a post message, any other truthy kind runs the reference `PickupAny` verb and
    halts, and `nil` lets the wrapped handler run.
- `WrapScript` registration now rejects names outside the reference `LOCAL_Wrap_Handlers`
  table, as the reference `_wrap` handler does.
- `event::has_widget_handler` now reports a wrapped script with no original handler, so the
  click/pointer/keyboard/wheel presence walks still fire the pre/post bodies.
- The state-driver tick now runs `_onstate-<state>` with `self,stateid,newstate` when a
  non-visibility state's evaluated value changes, matching
  `SecureHandler_StateOnAttributeChanged` and `SecureStateDriverManager`. `visibility` remains
  the reference's Show/Hide command and writes no state attribute.
- The restricted runner now compiles the 3.3.5 parameter signature
  (`CallRestrictedClosure`/`SecureHandler_Self_Execute`) instead of always
  `function(self, ...)`, so bodies can read named arguments such as `newstate`, `button`,
  `down`, `stateid` and `message`. `Run`/`RunFor`/`RunAttribute` keep `self,...`;
  `ChildUpdate` uses `self,scriptid,message`.
- Added `IsModifiedClick` and `GetBindingKey` to the restricted allowlist, matching 3.3.5
  `RestrictedEnvironment.lua`. They are needed by Bartender's wrapped drag pre-body and
  `_onstate-vehicle` body.
- Compatibility with `c2a4ca0f1`: its `GetActionInfo`/`IsHelpfulSpell`/`IsHarmfulSpell`
  allowlist additions and binding-native tests are untouched; this change adds the runner and
  dispatch around them.

### Files
- `crates/benilla-ui/src/script/event.rs`
- `crates/benilla-ui/src/script/secure.rs`
- `crates/benilla-ui/src/script/wrath_security.rs`
- `crates/benilla-ui/src/script/model.rs` (storage comments only)

### Tests added
- `secure.rs::wrapped_script_pre_can_veto_and_post_runs_on_a_message` — a `false` pre return
  halts the original and post; a non-nil message runs the original and then the post body; the
  pre body also checks `IsModifiedClick` is in the restricted environment.
- `secure.rs::state_driver_runs_onstate_when_the_value_changes` — registration runs
  `_onstate-vis` with `show`/`vis`, a combat change re-runs it with `hide`, and an unchanged
  tick does not re-run it; the body checks `GetBindingKey` is in the restricted environment.
- `secure.rs::wrap_script_stores_bounded_bodies_and_never_executes_them` extended to reject an
  unsupported `OnEvent` wrap at admission.
- `wrath_security.rs` frame-handle test updated for the reference `ChildUpdate` signature
  (`scriptid,message`).

### Not verified
- No Cargo build/test, client, server or database command was run, per the brief. Only
  `rustfmt --edition 2021 --check` was run on every touched `.rs` file (all clean); the
  compilation and the tests above are unverified.
- No addon was loaded. Bartender4's visibility, stance and vehicle paths, and its auto-assist
  refresh, remain runtime-unverified.
- The host still has no taint/provenance model, no `IsWrapEligible` combat gate and no
  secure-call isolation; the restricted environment remains an allowlist, not a sandbox.
- Multiple owners wrapping the same target/script have a stable per-owner order but no global
  call-order record; the newest wrapper is outermost within an owner.
- `OnEnter`/`OnLeave` pre bodies run on both edges instead of the reference's
  `motion`/`_wrapentered` gate, because the host's enter/leave dispatch has no motion payload.
- A loaded stock `SecureHandlers.lua` is not supported: the host does not register
  `CallRestrictedClosure`/`GetManagedEnvironment`, and it runs `_onstate` directly from the
  state tick rather than through that Lua `OnAttributeChanged` path.
- Drag `PickupAny` reports a clear error when the selected native (for example `PickupItem`) is
  not registered; that is an existing native gap, not a silent success.
