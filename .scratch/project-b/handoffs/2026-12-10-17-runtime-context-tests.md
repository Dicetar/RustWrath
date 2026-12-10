# Ticket 17 native context freshness and runtime tests

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: fix/17-runtime-context-tests
Issue: 17
Next: Integrator merges; WM-project lifecycle tests and the real receiver-to-context proof stay owner work.

## What exists now

`integrations/wm-native` already composes one store, receiver and loader in
`NativeObservationRuntime` and selects native-first with an existing fallback in
`FallbackNativeContextSnapshotLoader`. Two source gaps remained:

1. `ObservationStore.status_for` accepted and stored `max_age_ms` but never compared the
   snapshot age against it. An old observation stayed `valid` (and kept being served to WM)
   as long as source health was fresh, so "expired state falls back" could not hold.
2. No focused tests covered the runtime lifecycle or the context adapter; only the receiver
   had pytest cases.

## Changes

- `integrations/wm-native/src/wm_native/store.py`: `status_for` now classifies a snapshot as
  `stale` when its aggregate age exceeds the configured `max_age_ms` (source observation time,
  not receipt or repeated export). Stale status already returns no observation to readers.
- `integrations/wm-native/tests/test_runtime.py`: no-token disable, live health after start,
  idempotent close with `runtime_shutdown` invalidation, and one typed startup error for an
  invalid port.
- `integrations/wm-native/tests/test_context_adapter.py`: fresh accepted snapshot payload
  (unknown target, incomplete visibility), wrong player, expired snapshot, disconnected store,
  and native-first/fallback selection.

## Checks

- `pytest` is not installed in the available Python interpreters, so the required pytest command
  was not run.
- Ad-hoc focused execution of every test function in the three integration test files with a
  minimal local pytest stub (`python F:/AI/tmp/opencode/run_wm_tests_adhoc.py`, worktree cwd):
  the eight new cases pass. The one failure is the pre-existing receiver case
  `test_store_rejects_unchanged_state_with_a_new_source_timestamp`, which passes the whole
  `{"type", "observation"}` frame to `Observation.from_mapping`; that defect is on ticket 16,
  not this branch.
- No Cargo, Rust compiler, client, server, database or WM process was started.

## Not done / not proven

The WM-project lifecycle wiring (start the runtime in `AutoplayService`, thread the loader
through the context call sites, package/import `wm_native`) and the real receiver-to-context
evidence remain in the separate WM project, as the 2026-12-07 handoff records. This branch is
source plus focused unrun-by-pytest tests only.
