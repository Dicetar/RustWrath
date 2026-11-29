# Nightly: frame-stall attribution

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: fix/frame-stall-attribution
Issue: none
Next: add a bounded frame-stall summary that names the last action or UI input before the window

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

## Boundaries

No gameplay path changes, no new packets, no runtime thresholds asserted as product budgets.
No Cargo, client, server or game data locally; CI is the build/test authority.
