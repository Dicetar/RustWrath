# 05 — B-004: first-route assets + provenance loader

**Status (2026-12-04 audit):** Partly done — loader/provenance and the sample pass are in place (`benilla-profile`, `docs/baseline/route-assets.md`), external `.skin` loading is implemented (`crates/benilla-assets/src/m2.rs:272-283`), and route inputs/provenance were made executable and boot-logged (`fa418a3f1`, `a34b45cc6`, `crates/benilla-world/src/route_assets.rs`). Still open: the M2 version census, empirical MPQ load-order verification, and the remaining exact per-tile/model pin coverage.

**What to build:** manifest-defined patch-chain loader (profiles: base, wm-hd) with per-file source-MPQ provenance and failure classification (unknown-chunk vs corrupt vs missing; profile-dependent = override hypothesis, both-profile = parser hypothesis — never auto-blamed); extend parsers for the Northshire→Elwynn route only (terrain+neighbor tile, WMO, route M2s, BLP, DBC set validated against server fmt declarations + samples). WotLK layout deltas determined from samples, never by relaxing version gates. Diagnostic viewer output for the route.

**Blocked by:** 01.

**Status:** loader/sample pass done 2026-10-24; M2 version/external-skin route census done 2026-12-04 (docs/baseline/route-assets.md); OPEN children: M2 external-skin implementation, Northshire WMO/doodad pinning, neighbor-tile pinning, empirical client load-order verification

- [x] Loader honors owner's .disabled toggles; never renames/deletes user patches
- [x] Route asset dependency list closed (v1) (nothing silently missing)
- [x] Sample-verified M2/skin layout findings recorded (v264, external skins) (embedded vs external)
- [x] M2 version and external-skin census across base and wm-hd (2026-12-04; `docs/baseline/route-assets.md`)
- [x] Elwynn liquid format established: MH2O only, no MCLQ
- [x] Provenance-tagged resolution demoed (WMBridge = WmOnly) by classifying one deliberately introduced custom-patch asset
