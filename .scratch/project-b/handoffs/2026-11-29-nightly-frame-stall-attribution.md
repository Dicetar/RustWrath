# Nightly: frame-stall attribution

Status: landed on main (682666187, merge d75111d77)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/frame-stall-attribution
Issue: none
Next: the integrator can land; no Cargo, client, server or game data was run

Base: `origin/main` `2f66b9717` (latest main at admission).
Basis: the owner's 2026-11-28 assessment rates performance/session resilience at 50-65% P1 and
asks for frame stalls to be captured on the packaged route. The recorder already writes
`FrameWindow` rows with mean/max frame time, but a stall is not tied to the click, quest, loot or
cast that preceded it, so the report cannot say what the tester was doing when the screen froze.

## Problem

`Stage::FrameWindow` carries `frames`, `mean_us`, `max_us` and `window_ms`, but the snapshot
presents only the raw rows. A 300 ms stall is readable as a number, not as "the frame after the
loot click" or "the frame after the quest accept".

## Change

- A bounded `frame_stalls` summary scans retained `FrameWindow` rows whose `max_us` is at least
  100 ms and names the most recent retained `Action` or `UiInput` row before the window, with
  its elapsed-time distance.
- The summary is added to the inspector snapshot and the exported JSON header, capped at eight
  lines like the other diagnostic vectors.
- The collector prints a `Frame Stalls` section.
- A focused Rust test covers a stall with a preceding quest action, a below-threshold window and
  the no-action case.

## Changed

- `quest_trace.rs`: a bounded `frame_stalls` summary scans retained `FrameWindow` rows with a
  slowest frame at or above 100 ms and names the most recent retained `Action`/`UiInput` row
  before the window, with its elapsed-time distance. It is capped at eight lines, added to the
  inspector snapshot and exported as `frame_stalls` in the JSON header.
- `collect-diagnostics.ps1` prints a `Frame Stalls` section.
- The resident-diagnostics RFC states the 100 ms threshold and that attribution is a lead, not
  proof of causality.
- Focused tests cover a stall after a quest action, a normal window and a stall with no retained
  action.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-app/src/quest_trace.rs`: clean.
- Static parser: `collect-diagnostics.ps1` parses with 0 errors.
- No Cargo, client, server or game data locally. CI compiles the workspace and runs the
  `benilla-app` tests because this push changes that crate.
- CI 46208953618 (push `682666187`): **success**, `gates` 21m23s and `windows` 27m4s.
  `changed` selected `benilla-app` on both jobs, so the new focused tests actually ran.

## Boundaries

No gameplay path changes, no new packets, no runtime thresholds asserted as product budgets.
