# Route actor: Kobold Vermin from the base profile

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/route-kobold-base-profile
Issue: none
Next: the owner's local run with the base profile (below)
Files: crates/benilla-assets/src/lib.rs

Review task 3.2 (issue 20): one source-identified route actor. The route census
(`audit/p0-route`, `2026-12-01-route-model-liquid-census.md`) resolved six Northshire NPC
displays in both profiles; this slice picks the Kobold Vermin and checks it through the **stock
`base` profile** (not `wm-hd`).

## Reference and census

- `CreatureDisplayInfo` 10913 → `CreatureModelData` 26 → `Creature\Kobold\Kobold.mdx`.
- Display texture variations: `koboldskinNormal` in `base` (the `wm-hd` profile adds
  `Kobold2_Hat01`).
- The census read the base chain as sixteen hardlinks under
  `D:/Projects/wow/tmp/base-profile-data` (the archives named by `docs/profiles/base.mpqlist`);
  all six displays' model, skin and textures resolve there.

## Change

One focused test in `benilla-assets`, `route_kobold_display_loads_from_the_base_profile`:

1. Resolve the base profile from `BENILLA_BASE_PROFILE` or the census path; skip (with
   `benilla_formats::skipped`) when it is absent, so CI and machines without the installs pass.
2. Load the DBCs through `load_creature_catalog` and assert display 10913's model path and
   `koboldskin` texture variation.
3. Load `mpq://Creature/Kobold/Kobold.mdx` through the real `M2ModelLoader` on that profile
   and assert the mesh and skin batches (`positions`/`indices`), a resolved texture batch, and
   the Stand (AnimationData 0) and Walk (AnimationData 4) sequence ids.

## Not modelled

- Pixels, scale and orientation: the census explicitly left those to the owner's route run.
- The `wm-hd` profile: the census already resolved it; this test names the base profile only.
- The other five route displays: one display is the acceptance unit for issue 20.

## Test (one)

`benilla_assets::tests::route_kobold_display_loads_from_the_base_profile`.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile. On the owner's machine the test needs the census's base-profile dir or
`BENILLA_BASE_PROFILE`.

## Owner check

1. Run `cargo test -p benilla-assets route_kobold_display_loads_from_the_base_profile` with
   `BENILLA_BASE_PROFILE` set to the base-profile data dir (or the census path present). Expect
   the DBC, mesh/skin, texture and Stand/Walk assertions to pass.

## Landing

Landed on `main` as `943748272`. CI 46933041217: **success** (`gates` and `windows`); the test
compiled and skipped there (no base-profile data), so the owner's local run is the first
execution of its assertions.
