# Issue 21: name dropped MH2O instances; a fixture-bytes water height test
Status: in progress
Owner: Claude Code / Claude Opus 5.5
Branch: feat/mh2o-diagnostics
Issue: 21
Next: survey build_mh2o_instance's drop paths and the MH2O reader's byte layout
Files: crates/benilla-formats/src/liquid.rs

Shared pool, "Issue 21 water height query over MH2O" (review 3.3). The height query already exists
(`benilla-world/src/liquid/query.rs` `surface_z_at`). The source work left is the issue-21
survey's ticket 2 (`oc/mh2o-unsupported-id-diagnostic`: name every MH2O instance the build drops)
plus a focused test that drives synthetic MH2O bytes through the reader and the mesh build to a
known height, needing no game data.

Ticket 1 (`LiquidType.dbc` instead of the hand-kept id table) is not part of this task.
