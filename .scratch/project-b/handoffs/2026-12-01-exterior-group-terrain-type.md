# Footstep ground type on exterior WMO groups (issue 21, ticket 3)
Status: landed on main (ec03f7bc5, f8e8729f7; tip 046f69d88); CI 46746202933 passed
Owner: Claude Code / Opus 5.5
Branch: feat/exterior-group-terrain-type
Issue: 21 (ticket 3, `oc/exterior-group-terrain-type`)
Next: owner live check (below)
Files: crates/benilla-formats/src/models/wmo/group.rs, crates/benilla-assets/src/wmo.rs, crates/benilla-world/src/wmo_portal/interior.rs, crates/benilla-world/src/surface.rs

## What was wrong

A unit's `TerrainType` id (read by the `$FSD` footstep sound, the footprint decal and the death
thud) came from the WMO room claim, which keeps interior groups only. Two cases fell through:

- **Exterior groups** (`MOGP 0x8`: bridges, docks, decks) made no claim, so the unit took the
  terrain leg and heard the ground under the bridge.
- **`0x40`-lit groups without `0x8`** (Stormwind's Trade District street is `MOGP 0x2a41`) are
  claimed as rooms, but the footprint faces the material ray reads are built only for
  `flags & 0x48 == 0` groups with MOCV. These groups had none, so the answer was `None`: silent
  footsteps. This was found while reading the code and is not confirmed in game.

## Reference

- `CMap::LinkStaticEntitySingle2` (`0x7c2a70`): when any map-object group is hit, the entity's
  ground type is `groundHit.def->GetGroundType(group, face)`, whether the group is interior or
  exterior; only with no hit does it use `QueryGroundTypeTerrain`.
- `CMap::LinkIntersectMapObjDef` (`0x7c25d0`) tests every group except `0x410080`, exterior
  ones included.
- `BspQuery_SegmentLink::operator()` (`0x7c6600`): the ignore mask is `0x82`. A `0x20` face
  counts for both the interior and the ground hit; a `0x8` face without `0x20` counts only for
  the interior hit; a `0x4` face counts only for the ground hit. On a tie, the later face wins
  (`t <= best`).
- `CMapObjDef::GetGroundType` (`0x7b39b0`): the face's `MOPY.materialId` → `MOMT` ground type.

## Change

- `benilla-formats`: `wmo_group_ground_faces` returns a group's ground faces and their MOPY
  material (`GroundFaces`), using the reference's face filter above.
- `benilla-assets`: new `WmoModel.group_ground_faces` (`WmoGroundFaces`: faces, AABB,
  `ColumnGrid`). It is filled only for groups without footprint faces, so true interior groups
  keep their existing data and answer.
- `benilla-world`:
  - `UnitWmoRoom` gains `surface()`: the room when there is one, else the exterior group that the
    feet-level down-ray hit.
  - `room()` is unchanged, so the liquid scope, LOD, culling and particles are unaffected.
  - `surface_terrain_sample` answers from a group's ground faces when it has them, and from its
    footprint faces otherwise.
  - `SurfaceUnderfoot::terrain_type` reads `surface()`.
- The second, under-floor pass of the room ray casts from above the feet, so it never supplies an
  exterior surface. Otherwise a low pier over a beach would win, and the material ray, cast from
  the feet, would find no face below and go silent. The Early Review before landing caught this.

## Known deviations

- The group comes from the collision-face claim. The material is then re-cast over that group's
  faces only. The reference takes its ground face across every group in one query, so a ground
  face in a different group from the collision winner answers here as silence, where the
  reference reads that face's material. This is the same structure as the existing interior path.
- `0xFF` materials are kept on ground faces and are silent through the checked `MOMT` lookup.
  The reference indexes `MOMT` unchecked.
- Cost: each group without footprint faces stores its ground faces as triangles, plus a column
  grid for groups with 64 or more faces. Each such group is also parsed one more time at load.
  Not measured.

## Verification

- Source only. No local Cargo, client or server run (owner rule). rust-analyzer in this worktree
  reported no diagnostics in the touched files.
- `rustfmt --edition 2021 --check` is clean on every touched `.rs` file.
- Focused tests (3 new, 1 adapted; all in `wmo_portal/interior.rs`):
  - `an_exterior_group_floor_reports_its_own_terrain_type`: an `0x8` deck and an `0x40` street
    over a buried interior. The room is `None` for the deck and the street for the street; the
    surface is the deck or street; the material ray answers Wood (4).
  - `an_interior_floor_answer_is_unchanged`: room = surface; the footprint material gives Snow (3).
  - `a_low_pier_overhead_leaves_the_terrain_answer`: a deck 1 yd above the feet makes no surface.
  - `a_units_room_is_the_nearest_buildings`: adapted to the `(room, surface)` return.
- Gap: the switch from `room()` to `surface()` inside `SurfaceUnderfoot::terrain_type` has no
  test. `FootstepCatalog` can only be built from DBC bytes, so the tests call the claim and the
  material ray directly.
- CI 46746202933 on `046f69d88`: **success**, `windows` and `gates`: compiles, the workspace
  clippy step is clean, and all four tests above passed on both jobs.
- Not verified in game.

## Owner checks

- Walk the player across a wooden dock or bridge that is part of a WMO (not a doodad). Footsteps
  should follow the bridge's material (wood on a wooden deck), not the grass or dirt below.
- Walk the Stormwind Trade District street. Footsteps should play; they may have been silent
  before.
- Walk on the sand or grass under a low pier. Footsteps should still sound like the ground.
