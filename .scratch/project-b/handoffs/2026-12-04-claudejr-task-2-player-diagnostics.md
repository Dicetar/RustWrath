# ClaudeJr task 2: diagnostics in the player build

Owner: ClaudeJr (Pi) → taken over by DeepSeek (OpenCode) on 2026-12-04. Queued 2026-12-04 by the
coordinator; starts after the Souls-split task.

## Why
`.scratch/project-b/release-campaign.md`, "Build-profile warning": the in-game InteractionDiagnostics
snapshot, its JSONL export and the candidate identity fields compile only with the `dev` feature.
A `--no-default-features` player build therefore produces a log-only report with no
action/loot/frame snapshot, so an alpha player's bug report lacks the evidence we need.

## Do
1. Find everything gated on `dev` that belongs to the recorder (InteractionDiagnostics snapshot,
   JSONL export, candidate identity fields) and what it pulls in (`grep -rn 'feature = "dev"'
   crates/`, Cargo.toml feature lists).
2. Move the recorder into the player feature set (or a new small feature that the player build
   enables by default), keeping dev-only tooling (probes, hotpatch, capture services) under `dev`.
3. Keep it cheap: no per-frame cost when nothing is being recorded; no new dependencies.
4. Update the "Build-profile warning" section and any doc that describes the feature split.

## Rules
- Work in your own git worktree on a new branch from origin/main. Read AGENTS.md first.
- Do NOT run Cargo (no build/check/test/clippy) and do not start the client: CI compiles the final
  push. Read every type and cfg you touch; `rustfmt --edition 2021 --check` each Rust file.
- No push. Commit with messages ending `Co-Authored-By: DeepSeek (OpenCode)`.
- Don't touch `integrations/`, alchemy, or Souls files.
- Finish with "## Result" here: the new feature layout, what moved, compile risks.

## Result

Branch `fix/player-diagnostics`, first commit `9626a9b24` (code and docs; this note is a
follow-up commit). The worktree started detached at `origin/main` `5d4603341` and has no push.

### Feature layout

No new feature was added. The recorder is now unconditional in `benilla-app`; the player build is
still `--no-default-features`, so an always-on recorder is the only layout that reaches it
without changing every player build invocation.

- **Every build (dev and player):** the resident `quest_trace` recorder (already unconditional),
  the InteractionDiagnostics snapshot payload, the JSONL writer, the one-writer export gate,
  automatic incident export, exit export, `run_id`, the asset-profile label and the candidate
  identity fields from `RUSTWRATH_*`.
- **`dev` only:** the in-game `InspectorSnapshot`/debug panel, the snapshot-header reader
  (`validate_snapshot_header`, `SnapshotProbe`, `serde::Deserialize`), `bevy_egui`, hotpatch,
  probes and capture tooling.
- **Cargo:** `serde_json = "1"` and `tempfile = "3"` are plain dependencies now (they were already
  in the tree behind `dev`); `dev` is reduced to `["benilla-assets/dev",
  "benilla-formats/dev", "benilla-world/dev", "dep:bevy_egui"]`. No new crate was introduced.

### What moved

`crates/benilla-app/src/quest_trace.rs`:

- `CandidateIdentity` and the `identity_*` validators (bounded package version, manifest hashes,
  addon mode and addons path).
- `Ingress` fields `run_id`, `asset_profile`, `candidate`, `export_gate` and `export_finished`.
- `ExportStatus`, `EXPORT_EXIT_WAIT`, `ExportWriter`, its `Drop` gate release and
  `spawn_export_writer` (the forced-failure thread-local is now `cfg(test)`).
- The whole summary/export `impl History`: action/panel/slot/turn-in/UI/cast/loot/vendor/quest,
  session, movement, frame-stall, reply-health, audio, asset and hotpatch correlation strings,
  `build_export_payload`, `write_export_snapshot`, `export`, `export_sync`, `coverage`,
  `export_status`, and the `UiClickOutcome`/`click_outcome`/`confidence_rank` helpers.
- `install` now registers `auto_export_incidents` and the exit export in every build, and
  `resolve_protocol_mode`, `AutoExportState`, `auto_export_incidents` and `export_on_exit` are
  player code.
- The player export runs on a recorded incident (bounded to one attempt per 10 s) and on exit. A
  manual export remains a debug-panel action.
- `DiagnosticCoverage` keeps the schema-v1 `export_and_inspector_compiled` conjunction (false in
  a player build) and adds `export_compiled: true` / `inspector_compiled: cfg!(feature = "dev")`
  so a reader can tell the two apart.

Cost: nothing new runs per frame beyond the existing recorder. `auto_export_incidents` now checks
the incident counter before it reads the environment or the state root, so an idle player build
pays one comparison and returns.

### Docs

Updated the release-campaign "Build-profile warning" (now a note: diagnostics ship in the player
build; `-BuildRelease` is still hotpatch-enabled for hotpatch reasons, not diagnostics),
`docs/diagnostics.md`, `docs/architecture/windows-release-assembly.md`, the RFC's export/
"collection stays in memory" note, the assembly receipt line in
`tools/assemble-windows-release.ps1`, and the stale `tempfile`-behind-`dev` comment in
`screenshot.rs` (that test is no longer dev-gated).

### Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/quest_trace.rs` — clean.
- `rustfmt --edition 2021 --check crates/benilla-app/src/screenshot.rs` — clean.
- `git diff --check` — clean.
- No Cargo build/check/test/clippy, client, server or package run was performed, per the rules.
  CI has not run; no push was made.

### Compile risks for the one CI push

- The player build now compiles the previously dev-only export/summary code and the two formerly
  optional deps. Every cross-module path in that code was checked (only `crate::local_state::home`,
  `crate::wrath::WrathInput` and `crate::net::NetOffline`; all are ungated). Watch the
  `--no-default-features` clippy/test jobs for an item that was silently dev-only elsewhere.
- `export_gate_tests` and the screenshot suffix test now run in player tests; both write under a
  pinned `BENILLA_HOME`/temp dir and need no new test dependency.
- External readers of the snapshot header should prefer `export_compiled`/`inspector_compiled`;
  the legacy conjunction stays for schema-v1 readers.
