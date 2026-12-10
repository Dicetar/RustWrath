# Ticket 16 receiver test frame repair

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: fix/16-receiver-test-frame
Issue: 16
Next: Integrator merges; the producer-to-receiver lab proof still needs owner-started WM processes.

## What exists now

The receiver pytest file landed with ticket 16's receiver slice, but its store-level case could
never pass:

- it passed the whole `{"type", "observation"}` wire frame to `Observation.from_mapping`, which
  requires exactly the observation keys; and
- its "unchanged state, new source timestamp" pair also moved `position_observed_at_unix_ms`, so
  even after unwrapping, the store would reject it as `state_revision_conflict` before the
  intended `unchanged_state_refresh` check.

## Changes

`integrations/wm-native/tests/test_receiver.py` only: unwrap `["observation"]` at the two
`Observation.from_mapping` calls, give the helper an explicit `position_observed_at`, and keep
that timestamp fixed in the second observation so the case exercises the unchanged-state rule.

## Checks

- pytest is not installed in the available interpreters; the required pytest command was not run.
- Ad-hoc focused execution with a minimal local pytest stub
  (`python F:/AI/tmp/opencode/run_wm_tests_adhoc.py <worktree>`): all four receiver cases pass.
- No Cargo, Rust compiler, client, server, database or WM process was started.
