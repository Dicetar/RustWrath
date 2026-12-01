# MH2O liquid kind from LiquidType.dbc (issue 21, ticket 1)
Status: landed
Owner: Claude Code / Opus 5.5 / ClaudeJR side session
Branch: oc/mh2o-liquid-type-dbc
Issue: 21 (ticket 1, `.scratch/project-b/issues/21-route-water-and-collision.md`)
Next: none; owner checks below
Files: crates/benilla-formats/src/liquid_type.rs, crates/benilla-formats/src/liquid.rs, crates/benilla-formats/src/lib.rs, crates/benilla-formats/src/terrain.rs, crates/benilla-assets/src/adt.rs, crates/benilla-formats/examples/liquid_depth_census.rs

## What changed

- New `benilla_formats::liquid_type` (`LiquidTypeCatalog`, `LiquidTypeRow`,
  `load_liquid_type_catalog`, `LIQUID_TYPE_DBC`): the 3.3.5a `LiquidType.dbc`, 45 columns /
  180-byte rows per `LiquidTypeRec.h` (reference pin e67b6ffe). It keeps id, name, `m_flags`,
  `m_soundBank` (`+0x0C`) and `m_materialID` (`+0x38`). Any other column count is a parse error,
  so a 1.12 table is refused, not misread.
- An MH2O instance's kind is its row's `m_soundBank`: 0 `Still`, 1 `Ocean`, 2 `Magma`, 3 `Slime`
  (`LiquidTypeRow::kind`). The client has no water/ocean/magma/slime class of its own; it reads
  flags, material and sound bank (`CMapChunk::CreateLiquids`). The hand-kept id table
  `LiquidKind::from_mh2o_liquid_type` is gone. `sound_nibble` still follows from the kind, so it
  equals the bank.
- No row → `Mh2oDropReason::UnknownLiquidType(id)` ("has no LiquidType.dbc row"). A row whose bank
  is outside 0..=3 → new `Mh2oDropReason::UnrenderedLiquidType { id, sound_bank }`. Both stay dry
  and both reach the existing per-tile `warn!` in `AdtLoader`.
- How the catalog reaches the async loader: `AdtLoader` reads
  `mpq://DBFilesClient/LiquidType.dbc` with `ctx.read_asset_bytes`. This is how it already reads
  terrain layer textures, and the `mpq://` source is the selected profile's archive set (see the
  comment in `benilla-world/src/assets/mod.rs`). No new dependency, no resource access from the
  loader. If the table can't be read, the catalog is empty and every MH2O instance is reported, with
  the read error added to that tile's warning.
- `adt_to_tile_mesh(bytes, &LiquidTypeCatalog)` takes the catalog. `load_tile_mesh(chain, ..)`
  reads it off the same `Chain` (empty on failure, so drops are reported).
  `load_tiles_around` reads it once per call. `liquid_depth_census` passes an empty catalog,
  because it only counts MCLQ.

Decided by ClaudeJR, vetoable: the loader reads and parses the small table once per tile instead of
caching it process-wide. That keeps it correct if the profile changes, and the cost is one small
DBC read for each ADT.

Behavior change to watch: an id the old hand table guessed now takes the kind its row's bank gives.
For example, an id the table called `Still` whose bank is 1 now renders as `Ocean`, and one with no
row is now dropped and logged.

## Tests (fixture bytes, no game data)

- `liquid_type::tests::liquid_type_catalog_resolves_the_route_water_row`: a 45-column fixture DBC,
  where row 5 (bank 0) resolves to `Still`, banks 1..3 to `Ocean`/`Magma`/`Slime`, and a
  4-column table is refused.
- `liquid_type::tests::an_unknown_liquid_type_id_is_reported_not_guessed`: an id with no row, a
  bank-9 row and an empty catalog each return the drop reason, never a kind.
- The existing `mh2o_fixture_tests` now build through a one-row catalog; the drop-message
  expectation is updated.

## Owner checks

1. Launch on the route profile and stand at Northshire / Elwynn water (Crystal Lake, the abbey
   stream). Expected: the water renders as before (still water), and the log has no
   `MH2O instance(s) build no water surface` warning for the route tiles.
2. In the same log, grep `build no water surface`. Any line names the tile, chunk and
   `liquid_type` id (plus sound bank, or the `LiquidType.dbc unread` reason). Each one is a
   ledger row for C03, not a bug to patch with a guess.

## Result

Landed on `main` as `9ac3e8c7e`. CI 46757771557 is green (windows, gates): it compiles and the
tests pass. `benilla-formats` ran `liquid_type::tests::liquid_type_catalog_resolves_the_route_water_row`,
`liquid_type::tests::an_unknown_liquid_type_id_is_reported_not_guessed` and both
`liquid::mh2o_fixture_tests`. The rendered water is not checked (owner checks above).
