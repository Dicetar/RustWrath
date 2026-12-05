# 05 — B-004: first-route assets + provenance loader

**Status (2026-12-04 audit):** Partly done — loader/provenance and the sample pass are in place (`benilla-profile`, `docs/baseline/route-assets.md`), external `.skin` loading is implemented (`crates/benilla-assets/src/m2.rs:272-283`), and route inputs/provenance were made executable and boot-logged (`fa418a3f1`, `a34b45cc6`, `crates/benilla-world/src/route_assets.rs`). Still open: the M2 version census, empirical MPQ load-order verification, and the remaining exact per-tile/model pin coverage.

**What to build:** manifest-defined patch-chain loader (profiles: base, wm-hd) with per-file source-MPQ provenance and failure classification (unknown-chunk vs corrupt vs missing; profile-dependent = override hypothesis, both-profile = parser hypothesis — never auto-blamed); extend parsers for the Northshire→Elwynn route only (terrain+neighbor tile, WMO, route M2s, BLP, DBC set validated against server fmt declarations + samples). WotLK layout deltas determined from samples, never by relaxing version gates. Diagnostic viewer output for the route.

**Blocked by:** 01.

**Status:** loader/sample pass done 2026-10-24; M2 version/external-skin route census done
(2026-12-01 route tile, [the 2026-12-01 refresh](#2026-12-01-refresh); 2026-12-04 both profiles,
`docs/baseline/route-assets.md`). External skins, Northshire WMO/doodad pinning and neighbour-tile
pinning are closed. **Still OPEN and owner-run:** empirical client load-order verification of the
nonstandard `enus/backup-enus.mpq` and `enus/base-enus.mpq`, which stay excluded from
`wm-hd.mpqlist` until then.

- [x] Loader honors owner's .disabled toggles; never renames/deletes user patches
- [x] Route asset dependency list closed (v1) (nothing silently missing)
- [x] Sample-verified M2/skin layout findings recorded (v264, external skins) (embedded vs external)
- [x] M2 version and external-skin census across base and wm-hd (2026-12-04; `docs/baseline/route-assets.md`)
- [x] Elwynn liquid format established: MH2O only, no MCLQ
- [x] Provenance-tagged resolution demoed (WMBridge = WmOnly) by classifying one deliberately introduced custom-patch asset

## 2026-12-01 refresh

- **M2 external skin (was OPEN):** implemented for v264 in `crates/benilla-assets/src/m2.rs:265` — the sibling `{stem}00.skin` is read through `benilla_formats::parse_external_skin`; a missing external sequence is warned at `:249`, never reinterpreted in the M2.
- **M2 version census (was OPEN):** [the route model and liquid census](../checkpoints/2026-12-01-route-model-liquid-census.md) — all 75 `MMDX` models of tile `(32,48)` are `MD20` v264 in `base` and `wm-hd`, 75/75 carry `{stem}00.skin` in both, and 0/75 need external `.anim`.
- **Northshire WMO/doodad pinning (was OPEN):** `crates/benilla-world/src/route_assets.rs:11` `ROUTE_INPUTS` pins the NSABBEY/gate/bridge WMOs, the route M2s, the DBCs and the icon; `crates/benilla-world/src/terrain_stream.rs:1523` `route_dependency_fixture_resolves_in_base_profile` resolves all of them through `docs/profiles/base.mpqlist`. The census adds the full tile set: 75 models and 8 WMO roots resolve in `base`, every WMO root and its groups are byte-identical in both profiles, and the only base-missing files are five HD-only doodad textures that each base model replaces with its own stock art.
- **Neighbour-tile pinning (was OPEN):** `crates/benilla-world/src/terrain_stream/window.rs:139` asserts the nine-tile 3x3 ring around `SPAWN_XY` is wanted.
- **Liquid format:** `MH2O` meshing lives at `crates/benilla-formats/src/terrain.rs:469` and the id mapping at `crates/benilla-formats/src/liquid.rs:61`; the census shows the nine route tiles are `MH2O`-only (313 wet subchunks, all `LiquidType` 5) with **zero `MCLQ` and zero `MCSE`** across 2304 `MCNK`s.
- **Still OPEN (owner-run):** empirical load-order verification of the nonstandard `enus/backup-enus.mpq` and `enus/base-enus.mpq` — excluded from the manifest at `docs/profiles/wm-hd.mpqlist:2` and tracked at `docs/baseline/route-assets.md:40` / `docs/baseline/identity-manifest.md:80`. No route gate or visible behavior is claimed by this refresh.
