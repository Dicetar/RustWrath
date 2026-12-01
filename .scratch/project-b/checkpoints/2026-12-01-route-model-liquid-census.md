# OpenCode checkpoint - route model and liquid census (C05/C06 dependency record)

Date: 2026-12-01. Owner: OpenCode (client/gameplay integration lead).
Base HEAD: `41a435e90` (branch `audit/p0-route`).
Work: issue 19 ticket 3 (`oc/c05-c06-blocker-record`). **Doc-only. No Cargo, test, client or
server run; the install was read-only and no game data was written.**

Scope: the pinned route tile `(32,48)` and its eight wanted neighbours (`31..33 x 47..49`), the
`ROUTE_INPUTS` sample, and the stock `base` profile against the owner's `wm-hd` profile.

## Method

- Reader: the existing `mpqx` binary, which drives `benilla_formats::Chain::open` (the same
  archive resolver the application uses), until another agent removed that worktree's build.
  The later actor pass used a small Python `WDBC`/MPQ reader (`F:/AI/tmp/opencode/route-census/
  mpqread.py`) that reproduces the same mount order and hash/block tables; it was validated
  byte-for-byte against the `mpqx` extraction of `DBFilesClient\Map.dbc` (43226 bytes, same
  SHA-1) before use. Every path was resolved through one of the two chains, never by guessing.
- `wm-hd` chain: the live install `D:/Projects/wow/server/world of warcraft 3.3.5a hd/Data`.
  `Chain::open`'s Wrath path mounts the base root archives, `patch.mpq`, then `patch-*.mpq`
  sorted, then the `enus` locale archives and `patch-enus*.mpq` sorted, skipping `.disabled`;
  `enus/backup-enus.mpq` and `enus/base-enus.mpq` match neither list and stay unmounted, as
  `wm-hd.mpqlist` requires.
- `base` chain: `D:/Projects/wow/tmp/base-profile-data`, sixteen hardlinks naming exactly the
  archives of `docs/profiles/base.mpqlist` (seven root + nine `enus`), so `Chain::open` mounts
  the same set in the same order. Hardlinks copy no bytes and the install is untouched.
- Scripts and raw results (external scratch, not in the repository):
  `F:/AI/tmp/opencode/route-census/{route_census.py,base_compare.py,verify.py,humanmale.py}`
  and `{route_census.json,base_compare.json,tile_parse.json}`.

## 1. Model census (tile 32_48: 75 `MMDX` models, 8 `MWMO` roots, 785 `MDDF`, 8 `MODF`)

| Fact | Result |
|---|---|
| Route tile `MMDX` model paths resolved in `wm-hd` | 75 / 75 |
| Same paths resolved in `base` | 75 / 75 |
| `M2` version | `MD20` **264** in `wm-hd` (75 / 75) and in `base` (75 / 75) |
| External LOD-0 skin `{stem}00.skin` present | 75 / 75 in both profiles |
| Models needing sibling `.anim` files (v264 external sequence flags) | **0 of 75** |
| Models byte-identical in `base` and `wm-hd` | 76 of 83 roots (75 M2 + 8 WMO) |
| `wm-hd` model overrides (HD replacements) | 7: `GNOLLTENT02`, `ELWYNNBUSH09`, `ELWYNNTREECANOPY01/02/03/04`, `HUMANTENTLARGE` |

The seven HD replacements reference five textures that stock `base` does not carry
(`Tent001.blp`, `8ZUL_Bush01.blp`, `ELWYNNTREECANOPY_BASE02/LEAVES01.blp`,
`humantentsdoor.blp`), but each model's **base** version resolves its own texture list in `base`
(12 / 12). `base` therefore can render the route with stock art; the five paths are an
owner-profile-only difference, not a base-profile gap.

WMO group coverage: all eight roots are byte-identical in `base` and `wm-hd` and declare
the same group count in their `MOHD` - `NSABBEY` 14 (`000..013`), `STORMWIND` 286,
`MD_SPIDERMINE` 12, `MD_GOLDMINE` 10, and 1 each for the two gates, the bridge and the stable -
326 group files in all, every one present in both profiles. The `MOGN` name table is longer than
the group count (`NSABBEY` 20 names, `STORMWIND` 547), so a group census must read `MOHD`'s
count and not the name list; `ROUTE_INPUTS` pins `NSABBEY_000` and `NSABBEY_013`, the true range.

## 2. Liquid census (nine route tiles, 2304 `MCNK`)

| Tile (x,y) | `MH2O` headers | active subchunks | `MCLQ` | `MCSE` | liquid type |
|---|---|---|---|---|---|
| 31,47 | 0 | 0 | 0 | 0 | - |
| 31,48 | 256 | 25 | 0 | 0 | 5 |
| 31,49 | 256 | 34 | 0 | 0 | 5 |
| 32,47 | 256 | 76 | 0 | 0 | 5 |
| 32,48 | 256 | 42 | 0 | 0 | 5 |
| 32,49 | 256 | 73 | 0 | 0 | 5 |
| 33,47 | 0 | 0 | 0 | 0 | - |
| 33,48 | 256 | 24 | 0 | 0 | 5 |
| 33,49 | 256 | 39 | 0 | 0 | 5 |

- 313 active `MH2O` subchunks over seven tiles, **all `LiquidType.dbc` id 5** (the id the client
  maps to still water in `crates/benilla-formats/src/liquid.rs`).
- **`MCLQ` count is zero in all 2304 `MCNK`s**, so the legacy liquid path is never exercised on
  this route; the terrain path is `MH2O`-only. **`MCSE` is also zero**, so the route carries no
  ambient-liquid sound emitters.
- Tiles `31,47` and `33,47` have no `MH2O` chunk at all - no liquid was authored there - rather than an empty one.
- All nine `ADT`s are byte-identical in `base` and `wm-hd`, served by `patch.mpq` / `patch-2.mpq`
  in both. `Azeroth.wdt` is the same 32839 bytes in both, from `patch-6.mpq` (wm) versus
  `patch-3.mpq` (base).
- `LiquidType.dbc` resolves in `base` from `patch-enus.mpq` and in `wm-hd` from
  `patch-enus-w.mpq`. No profile lacks it.

## 3. Terrain and actor data

- Sixteen unique terrain textures across the nine tiles: `base` serves stock `common.mpq`
  art for all sixteen; `wm-hd` overrides fifteen of them from `patch-6.mpq` (`ElwynnCrop92`
  stays `common.mpq`). Nothing is missing in `base`.
- `CreatureModelData.dbc` is overridden by `wm-hd` (`patch-enus-f.mpq`) against stock
  `patch-enus-3.mpq`; `Map.dbc`, `SpellVisual.dbc` and `ItemDisplayInfo.dbc` come from
  `patch-enus-3.mpq` in both. Actor model data is therefore profile-dependent.
- `Character\Human\Male\HumanMale.m2` is v264 with 22 external animations; all 22
  `HumanMaleNNNN-00.anim` files resolve in both profiles, as does `HumanMale00.skin`.

## 4. Route actors (six NPCs of the Northshire route)

Read-only query of `acore_world.creature_template` / `creature_template_model`
(127.0.0.1:33307), then the profile DBCs:

| NPC | Display | Model id | Model path | Display textures |
|---|---|---|---|---|
| Kobold Vermin | 10913 | 26 | `Creature\Kobold\Kobold.mdx` | `koboldskinNormal` (base); + `Kobold2_Hat01` (wm) |
| Young Wolf | 447 | 43 | `Creature\Wolf\Wolf.mdx` | `WolfSkinTimber`, `WolfSkinTimberAlpha` |
| Garrick Padfoot | 2073 | 49 | `Character\Human\Male\HumanMale.mdx` | - |
| Eagan Peltskinner | 3251 | 49 | `Character\Human\Male\HumanMale.mdx` | - |
| Marshal McBride | 1859 | 49 | `Character\Human\Male\HumanMale.mdx` | - |
| Deputy Willem | 2072 | 49 | `Character\Human\Male\HumanMale.mdx` | - |

Every model, its `{stem}00.skin` and every variation joined the client's way
(`<model dir>\<name>.blp`, `entities/display.rs` `skin_url`) resolves in both profiles:
Kobold `patch.mpq` (base) / `patch-f.mpq` (wm), Wolf `common-2.mpq` / `patch-f.mpq`, and
`HumanMale` `patch-3 + patch-2` / `patch-a`. There is no base gap for the six.

The owner profile changes actor appearance data broadly, not just `CreatureModelData`:
`CreatureDisplayInfo.dbc` is overridden by `wm-hd` too (`patch-enus-f.mpq`), with 8034 of
24262 rows differing, and `CreatureModelData.dbc` has 1490 rows against stock's 1331 (1075
shared rows differ, 159 are wm-only). The route NPCs' own paths are unchanged; their *textures*
and models are the HD versions under `wm-hd`, so an actor screenshot is profile-specific.

## Unresolved - the C05/C06 blockers

**C05 (route actor).** The route's `v264` external-skin path and the HD model overrides are
proven only by source plus file presence here: no client has shown one of these models load,
skin and animate on screen, and both `CreatureDisplayInfo.dbc` and `CreatureModelData.dbc`
differ between profiles (8034 display rows, 1075 model rows), so actor appearance must be
checked against the profile that is actually selected. The seven HD doodads
are `wm-hd`-only geometry and have no stock visual baseline to diff against.

**C06 (water and collision).** The route's 313 wet subchunks are all `LiquidType` 5 and have
never been rendered or queried in a client: winding, depth swatch, terrain z-fighting and the
liquid-height/collision queries are unverified. The `MCLQ` branch is dead on this route, so a
green test there proves nothing, and `MCSE` is absent, so no ambient water emitter can fire.

**Both.** Visible pixels, scale and orientation, and the base-versus-owner visual delta need the
owner's client run (issue 19 acceptance line 4). This record does **not** close the route gate.

## Evidence pointers

- Ticket 1 pins: `crates/benilla-world/src/terrain_stream.rs` (`SPAWN_XY` + the base-profile
  dependency test) and `crates/benilla-world/src/terrain_stream/window.rs` (3x3 wanted ring).
- Ticket 2 report: `crates/benilla-world/src/route_assets.rs` (`ROUTE_INPUTS`,
  `required_inputs`, `log_required_inputs`) and the boot wiring in
  `crates/benilla-world/src/assets/mod.rs`.
- External skin: `crates/benilla-assets/src/m2.rs` (LOD-0 sibling `00.skin`, v264 branch).
- `MH2O` meshing: `crates/benilla-formats/src/terrain.rs` and `crates/benilla-formats/src/liquid.rs`
  (`from_mh2o_liquid_type`, id 5 -> still water).
- Projection: `crates/benilla-profile/src/lib.rs` + `crates/benilla-profile/src/classify.rs`.
