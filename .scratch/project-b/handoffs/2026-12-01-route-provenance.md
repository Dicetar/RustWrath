# Route input provenance at boot

Status: landed on main (a34b45cc6)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/route-provenance
Issue: 19 (ticket 2)
Next: issue 19 ticket 3 (the C05/C06 blocker record)

Base: origin/main fa418a3f121117faa6b26e4a1f34b832199510be (the route-pin commit).

## Problem

The route's required inputs had no boot-time provenance: a profile that opened but lacked the
central ADT/WDT, an abbey WMO, a route model, a DBC or the reward icon streamed an empty or
partial world with no line naming the missing input or the archive that won the others.

## Change

- route_assets::ROUTE_INPUTS owns the checkpoint's exact 25-path list (the terrain pin test now
  reads the same list instead of keeping a copy).
- required_inputs resolves each path through a caller-supplied resolver and keeps a missing input
  as None; log_required_inputs emits one line per input with its winning archive and a
  resolved/missing summary.
- open_world_assets logs the report for a manifest profile before inserting WorldAssets; the
  non-manifest donor path is unchanged.
- Tests: the report unit test pins archive naming and the missing-input row; the data-gated route
  pin test resolves the list through the stock base profile and asserts no missing input.

## Verification

- Read-only local base-profile check: all 25 paths resolve from the stock base archives (central
  ADT patch.mpq, WDT patch-3.mpq, abbey/gates common-2.mpq, models common-2/patch/patch-3, DBCs
  patch-enus-3, icon locale-enus).
- CI 46551964426 (merged tip 91d4f9388): **success**, gates and windows, changed package
  benilla-world. These ran in both jobs:
  route_assets::tests::the_report_names_the_winning_archive_and_keeps_missing_inputs,
  terrain_stream::route_pin_tests::route_dependency_fixture_resolves_in_base_profile and
  terrain_stream::window::tests::route_start_tile_and_neighbours_are_wanted_at_spawn.

## Boundaries

The report proves path presence and the winning archive; rendered scale, orientation, collision
and pixels remain the owner-run C04/C05 gate. The listener is a boot log, not a fatal profile
check.
