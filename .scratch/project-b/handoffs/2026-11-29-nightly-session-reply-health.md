# Nightly: reply-queue health and P1 diagnostics integration

Status: ready to merge (integration branch; one final CI run)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: integrate/p1-diagnostics-2026-11-29
Issue: none
Next: land on main after the one CI run; the owner package run remains the release gate

Base: `origin/main` `25f705ba8e951aae3bcd38032b1ef2b500b28efd` (latest main at admission).
Basis: four CI-green P1 diagnostics branches were still unmerged while main advanced through the
movement and achievements work, so the owner's package would have missed the selector guard,
candidate identity, startup marker and frame-stall attribution. The bounded translated-reply
queue still logged overload only to the client log, so a packaged tester run could not show how
deep the queue got, how much was dropped or whether it overflowed.

## Change

- Merge `fix/release-recovery-selector-guard` (3d31abb67), `fix/release-health-marker`
  (a011185be), `fix/diagnostics-candidate-identity` (5f9608099) and
  `fix/frame-stall-attribution` (afe3b945b) onto current main with `--no-ff`; all merged
  without conflicts.
- Add `Stage::SessionReplyHealth` (depth, peak, capacity, coalesced, dropped, overflowed,
  closed_pushes, delivered) as a `health` row in a new `session_reply_queue` diagnostic
  vector.
- Poll the current `WrathControl` reply counters in `Last`: counter movement is coalesced to
  at most one row per second, the first overflow is emitted immediately, and an unchanged queue
  keeps a 30-second heartbeat. The queue's all-zero pre-session state is not recorded.
- Summarize the most recent eight rows as `session_reply_health` in the inspector snapshot and
  the exported JSON header; `collect-diagnostics.ps1` prints a `Session Reply Queue` section.
- Document that `overflowed > 0` is the session-ending cap hit, while rising `dropped` with a
  flat `overflowed` is stale-scope pruning or a terminal backlog clear, not overload.

## Changed

- `crates/benilla-app/src/wrath.rs`: `WrathControl::reply_health()` exposes the counters last
  copied by the Net drain.
- `crates/benilla-app/src/quest_trace.rs`: new stage, vector, health classification, channel
  mapping, poll system, bounded summary, inspector/export wiring and three focused tests
  (newest-first summary, class/vector mapping including the shifted `unclassified` index, and
  the exported header).
- `tools/collect-diagnostics.ps1`: prints the new summary when the snapshot carries it;
  old snapshots without the key are unchanged.
- `docs/diagnostics.md` and the resident-diagnostics RFC: queue fields, cadence and the
  overload-vs-prune reading.
- Four task handoffs from the merged branches now travel with the integration.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/quest_trace.rs
  crates/benilla-app/src/wrath.rs`: clean.
- `collect-diagnostics.ps1` parses with 0 errors.
- No Cargo, client, server or game data run locally. CI compiles the workspace and runs the
  `benilla-app` tests because this push changes that crate.
- CI 46256898949 (push 21267ab82): gates failed on two pre-existing achievements guard
tests (the previous main run was cancelled before reporting them); the windows job continued.
- CI 46260176394 (main e2aef9dc6, includes this change): **success**, `gates` and `windows`.
  The one player-clippy finding on the poll's `map_or` was fixed in e2aef9dc6.

## Boundaries

No gameplay, protocol, server or package behavior changes in the new slice. The four merged
branches keep their previously recorded verification; this integration does not turn any of
them into runtime proof. The P0 owner-run gates are unchanged.
