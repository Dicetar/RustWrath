# Landing rehearsal result — 2026-12-04 agent branches

Branch: `chore/landing-rehearsal-2026-12-04`, local only, cut from local `origin/main`
`5d4603341` in the `calm-rocket` worktree. No Cargo, client, server, push or source-branch
change was made. The twelve branches are unmodified; all commits below are on the rehearsal
branch only.

Task note: `fb3711373` (`.scratch/project-b/handoffs/2026-12-04-agent-landing-rehearsal.md`).

## Merge order and result

All merges used `git merge --no-ff` in the task's order.

| # | Branch | Result | Merge commit |
|---|---|---|---|
| 1 | `fix/player-diagnostics` | clean | `4ef9dfe3c` |
| 2 | `feat/wm-action-sent-non-cast` | clean | `fafea9ff9` |
| 3 | `fix/generation-aware-cleanup` | clean (auto-merged `wrath.rs`) | `1cb8679e4` |
| 4 | `feat/m2-track-error-ledger` | clean | `03758e067` |
| 5 | `fix/refuse-partial-route-profile` | clean | `011446e59` |
| 6 | `docs/m2-version-census` | clean | `d5303bfb4` |
| 7 | `fix/moving-correction-tolerance` | clean (auto-merged `wrath.rs`) | `ce58727fd` |
| 8 | `feat/reload-cache-rollback-revision` | clean (auto-merged `quest_trace.rs`) | `e3de7b99b` |
| 9 | `feat/content-offer-identity` | **conflicts** (2 files) | `18b0590a5` |
| 10 | `docs/addon-api-gaps` | **conflict** (1 file) | `68adb90fe` |
| 11 | `feat/addon-natives` | clean | `a0d2c6800` |
| 12 | `feat/addon-secure-handlers` | clean (auto-merged `wrath_security.rs`) | `160026815` |

All twelve branches shared `5d4603341` as their merge base with `origin/main`, so no branch
carried an unrelated history.

## Conflicts and resolutions

### 9. `feat/content-offer-identity` vs. `feat/reload-cache-rollback-revision`

`crates/benilla-assets/src/lib.rs` — both branches extended the same
`pub use profile_source::{...}` re-export list. Resolved to the union: reload-cache's
`ContentRevisionRollback` plus content-offer's `CommittedContentRevision`, `ContentArchive`,
`ContentInput`, `ContentInputKind`, `ContentMode`, `ContentRevisionError`,
`ContentRevisionStatus`, `StagedContentRevision` and `ValidatedContentInput`.

`crates/benilla-assets/src/profile_source.rs` — five content hunks:

- **`CommittedContentRevision` fields.** Reload-cache's struct had `serial/chain/archives/inputs/
  previous`; content-offer adds `package_id/version/content_hash/actor_scope/mode`. Kept the
  identity fields because content-offer's `provenance()` reads them. Reload-cache's
  `into_chain_and_rollback` still destructures with `..`.
- **`ContentRevisionRollback` + `describe_actor_scope`.** Both sides carried the same rollback
  struct; content-offer also adds the `describe_actor_scope` helper after it. Kept content-offer's
  block (struct body + helper); the shared closing brace closes the helper. Reload-cache's token
  fields and constructor were preserved.
- **`commit_content_revision` base check.** Reload-cache: `check_commit_base(base, active.serial)?`.
  Content-offer records `ContentRevisionStatus::Failed` and drops the lock before returning.
  Took content-offer's status-recording form; the refusal is the same `Superseded` error.
- **`CommittedContentRevision` construction.** Added content-offer's identity fields to the
  struct literal in `commit_content_revision`.
- **`rollback_content_revision` superseded path.** Reload-cache returned `Superseded` directly;
  content-offer records `Failed` and then returns the same error. Took content-offer's form.
  The successful rollback path already carried both branches' behavior (restore previous
  revision + record `Applied`).

The doc-comment hunk on `rollback_content_revision` was a wording-only difference; kept
content-offer's longer wording, which adds the cloned-reader note.

Auto-merged without conflict: `crates/benilla-app/src/wrath.rs` (content status publication) and
the remaining `profile_source.rs` hunks.

### 10. `docs/addon-api-gaps` vs. `fix/refuse-partial-route-profile`

`.scratch/project-b/issues/18-stock-replacement-inventory.md` — both branches appended an
independent section at the same end-of-file point:

- `fix/refuse-partial-route-profile`: "Route model and liquid coverage blockers (2026-12-04)".
- `docs/addon-api-gaps`: "Addon API gap inventory (2026-12-04, issue 12 slice)".

Kept both sections in that order with a blank line between. Neither section's rows were merged
or dropped.

## Semantic fixes made on the rehearsal branch

1. **Duplicate test helper in `crates/benilla-assets/src/profile_source.rs` (compile error).**
   Both content-offer and reload-cache added a `fn installed_profile_reader(tag: &str)` to the
   same `mod tests`, with different return types:
   content-offer returns `Option<(ProfileAssetReader, PathBuf, PathBuf)>`; reload-cache returns
   `Option<(ProfileAssetReader, PathBuf)>`. Git auto-merged the two insertions because they are
   in different regions, but Rust would reject the duplicate definition (E0428).
   Renamed reload-cache's helper to `installed_commit_reader` and updated its two callers
   (`"rollback"` and `"kept"` in `a_failed_load_after_commit_restores_the_previous_revision`
   and `a_successful_load_keeps_the_new_revision`). Content-offer's staging/identity helper and
   its seven callers are unchanged.

No other semantic edit was required. The following integration points were reviewed by reading
source and found compatible as merged:

- `quest_trace.rs`: every `Stage::UiReload` construction/match site carries reload-cache's
  `content_revision`/`affected_inputs` fields, including the lifecycle producer at
  `ui_script/lifecycle.rs:1443` and the tests. Player-diagnostics' unconditional recorder
  (`export_compiled`/`inspector_compiled`, plain `serde_json`/`tempfile`) and reload-cache's
  revision/scope row coexist; `DiagnosticCoverage` has one constructor.
- `profile_source.rs`: content-offer's `CommittedContentRevision` identity fields satisfy its
  `provenance()`; reload-cache's `into_chain_and_rollback`, `rollback_content_revision` and
  `SwapChain`/cache-eviction lifecycle callers still see the same API.
- `wrath.rs`: `fix/generation-aware-cleanup`'s per-entity `retire_wrath_generation` call and
  `fix/moving-correction-tolerance`'s self-pose rewrite are different arms of
  `wrath_apply_world`; both survive. Moving-correction's removed `W_FLAG_FORWARD/BACKWARD/
  STRAFE/TURN` constants have no remaining users. `apply_self_server_pose` uses the
  `MovementTolerance` resource and `distance_bucket` added on the same branch.
- `wrath_security.rs`: both allowlist additions survive (`GetActionInfo`, `IsHelpfulSpell`,
  `IsHarmfulSpell` from natives; `GetBindingKey`, `IsModifiedClick` from secure-handlers).
  `run_restricted_args` and the typed `run_snippet` signature are only called from the
  secure-handler branch's updated `event.rs`/`secure.rs`; the natives binding globals already
  exist in `keybind.rs` (`SetOverrideBindingClick`/`ClearOverrideBindings`) and the secure
  handle calls them with the matching owner/priority/key/button order. The `ChildUpdate`
  signature change and its test update merged together.
- `net/motion/remote.rs`: the `reconcile_lerp` signature change (added `tolerance_sq`) has only
  two call-site groups (the production extrapolator and `motion/tests.rs`), both updated on the
  same branch. `MovementTolerance` is re-exported from `net::motion` and installed by
  `regain_control_on_arrival`.
- `benilla-m2`: the branch is test-only (`#[cfg(test)] mod tests` in `error.rs`/`track.rs`);
  `ranges` and the v264 reader already exist at the merge base, and neither file gains a
  duplicate module.
- Route boot refusal: `fix/refuse-partial-route-profile` returns before inserting
  `WorldAssets` when a required route input is missing; reload-cache's lifecycle already treats
  an absent `WorldAssets` as a named no-chain branch, so the combination is not a panic.
- Duplicate test names, module names, and module-scoped helper definitions were scanned across
  every touched `.rs` file; the helper rename above was the only collision introduced by the
  merges.

## Verification performed

- `rustfmt --edition 2021 --check` is clean on all 42 changed `.rs` files, including the two
  resolved files and the helper rename.
- `git grep` found no leftover conflict markers in tracked `.rs`/`.md`/`.toml` files.
- No Cargo/build/test/clippy, client or server run was performed, per the task rules.

## Risks left for CI

- **No compilation or test execution was done.** The main unproven area is the merged
  `profile_source.rs`: the conflict resolution and the helper rename are syntax-clean, but
  type-checking and the data-gated staging/rollback tests only run in CI (and those tests skip
  when no WoW install is present).
- **Player build (`--no-default-features`).** `fix/player-diagnostics` moves the recorder,
  JSONL export, candidate identity and export gate out of `dev`. Watch for any item used by that
  code that is still gated in `benilla-assets`/`benilla-formats`/`benilla-world` or in another
  `benilla-app` module. The handoff names this as the primary compile risk.
- **Content staging behavior changed.** Content-offer records `Delivered/Validated/Failed` on
  staging and enforces the data/UI-only + identity + archive-origin gates. Reload-cache's default
  reload scope must still pass those gates on a real profile; a profile missing a default UI
  input (or serving an executable input) is now refused rather than staged.
- **Route boot refusal.** A profile that cannot serve every `ROUTE_INPUTS` entry now leaves the
  world closed by design. CI tests that open a partial profile may need to expect the refusal;
  runtime acceptance is owner-run.
- **Moving correction.** The rest-only gate is gone and the reconciliation epsilon is now the
  configurable `reconcile_tol_sq`; visible behavior is not live-verified. The forced-mode
  inventory test is source-level only.
- **Addon paths.** The natives and secure-handler tests exercise the Lua VM; the combined
  allowlist, wrapped-script dispatch, `_onstate` execution and binding overrides are
  source/unit-level only. No addon was loaded and Bartender4 remains runtime-unverified.
- **M2 ledger.** The new tests are test-only; if the fixture assumptions differ from the merged
  v264 reader, they fail in CI rather than at compile time.
- **Docs-only merges** (`docs/m2-version-census`, `docs/addon-api-gaps`, and the task note) add
  no code risk; the issue-18 section merge kept both branches' text.

## Files changed by the rehearsal itself

- `.scratch/project-b/handoffs/2026-12-04-agent-landing-rehearsal.md` (task note)
- `crates/benilla-assets/src/profile_source.rs` (conflict resolution + helper rename)
- `crates/benilla-assets/src/lib.rs` (conflict resolution)
- `.scratch/project-b/issues/18-stock-replacement-inventory.md` (conflict resolution)
- `.scratch/project-b/handoffs/2026-12-04-landing-rehearsal-result.md` (this file)
