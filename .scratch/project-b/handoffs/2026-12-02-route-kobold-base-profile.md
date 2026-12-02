# Route actor: Kobold Vermin from the base profile

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/route-kobold-base-profile
Issue: none
Next: add the focused benilla-assets test and land it
Files: crates/benilla-assets/src/lib.rs

Review task 3.2 (issue 20): one source-identified route actor. The route census
(`audit/p0-route`, `2026-12-01-route-model-liquid-census.md`) resolved six Northshire NPC
displays in both profiles; this slice picks the Kobold Vermin (`CreatureDisplayInfo` 10913 →
`CreatureModelData` 26, `Creature\Kobold\Kobold.mdx`) and checks it through the **stock
`base` profile** (not `wm-hd`): the display row's model and texture variations, the M2
loader's mesh, skin and texture batches, and the Stand/Walk sequence ids. The test names the
profile and skips when the census's base-profile dir is absent (set `BENILLA_BASE_PROFILE`).
Claimed before code.
