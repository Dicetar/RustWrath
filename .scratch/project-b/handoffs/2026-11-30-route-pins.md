# Executable pins for the sampled Northshire route

Status: landed on main (fa418a3f1)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/route-pins
Issue: 19 (ticket 1)
Next: issue 19 tickets 2 (boot provenance) and 3 (C05/C06 blocker record)

Base: origin/main 80dd7292d793a33085fa42370dfc6acf90a929ba (code e63c67f06).

## Problem

The sampled route start, its 3x3 readiness ring and its asset dependencies lived only in the
2026-10-26 checkpoint. Nothing executable failed if the start tile moved, a neighbour fell out of
the wanted window, or a base-profile dependency disappeared.

## Change

- terrain_stream::window tests now pin SPAWN_XY at farclip 350 to tile (32, 48) and assert all
  eight neighbouring tiles are in wanted_tiles.
- A new data-gated terrain_stream test resolves the checkpoint's exact route dependencies through
  open_profile_chain with docs/profiles/base.mpqlist: the central ADT and WDT, the abbey and gate
  WMOs, the route environment M2s, the human male model, the DBCs and the reward icon.

## Verification

- Read-only local check against a hardlinked stock base archive set: all 25 fixture paths resolve
  from the base profile (central ADT from patch.mpq, WDT from patch-3.mpq, abbey/gates from
  common-2.mpq, models from common-2/patch/patch-3, DBCs from patch-enus-3, icon from
  locale-enus).
- CI 46547003583 (this commit alone): **cancelled** by the concurrent wrath-system-decoders merge.
- CI 46551964426 (merged tip 91d4f9388, which includes this commit and the provenance report):
  **success**, gates and windows, changed package benilla-world; route_start_tile and
  route_dependency_fixture both ran and passed in both jobs.

## Boundaries

The test proves data presence and the wanted-window membership, not rendered scale, orientation,
collision or pixels. Visible route acceptance remains the owner run.
