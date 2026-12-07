# M2 / skin / animation variant ledger

Date: 2026-12-04. Owner: OpenCode / DeepSeek V4.1 Flash.
Scope: the `benilla-m2` reader and the `benilla-assets` / `benilla-formats` consumers named in
the rows below. This is a compatibility ledger, not a claim of universal model support and not a
substitute for the owner's visible route check.

## Supported path

The parser accepts `MD20` versions 256 through 264. The version word selects two layouts; the
supported range is stated once here and is not a promise that every file in that range is
exercised.

| Variant | Current handling | Source |
|---|---|---|
| `MD20` 256–263 (pre-Wrath) | Pre-Wrath header array walk, `0x1c` tracks, 108-byte bones, 48-byte attachments, 44-byte event records, embedded `M2View` skins (32-byte skin sections below 260, 48 from 260) | `crates/benilla-m2/src/lib.rs`, `track.rs`, `skin.rs` |
| `MD20` 264 (Wrath) | Wrath header array walk, `0x14` per-sequence tracks, 88-byte bones, 40-byte attachments, 36-byte event records; the asset loader reads the sibling `Foo00.skin` | `crates/benilla-m2/src/lib.rs`, `track.rs`, `skin.rs`, `crates/benilla-assets/src/m2.rs` |
| v264 per-sequence keys | Each inner timestamps/values array flattens in file order; `M2Track::ranges` holds one inclusive `(lo, hi)` window per sequence, and a global-sequence track reads its first inner timeline | `crates/benilla-m2/src/track.rs`; tests `v264_track_keeps_each_sequences_keys_in_its_band`, `v256_track_still_parses` |
| External `SKIN` profile | 48-byte `M2SkinProfile` header, 48-byte skin sections, 24-byte batches; a 48-byte particle-only profile (no sections, no batches) parses | `crates/benilla-m2/src/skin.rs` |
| External `.anim` sequences at v264 | Sibling `ModelNNNN-VV.anim` files are loaded through the same asset source; `0x40` alias records resolve to their source slot; a missing file omits that sequence and logs a warning | `crates/benilla-formats/src/models/anim.rs`, `crates/benilla-assets/src/m2.rs` |
| Cubic camera tracks | Step, linear, Bézier and Hermite interpolation (`interp` 0–3) over value/in/out tangent keys; scalar tracks use step/linear | `crates/benilla-m2/src/track.rs` |
| Version 257 texture combiners | `0x101` reads the header `0x144` preset array by stage; every other version uses the material blend table | `crates/benilla-m2/src/model.rs`, `lib.rs` |


## Route actor and player variant (2026-12-07)

Ticket 20 acceptance names one required creature and the selected player's model variant. The
source-level selection is fixed by the route census; neither actor has been rendered.

| Variant | Model and dependencies | State |
|---|---|---|
| Kobold Vermin (display 10913) | `Creature\Kobold\Kobold.mdx` → v264, `Kobold00.skin`, `koboldskinNormal` (base) plus `Kobold2_Hat01` (wm-hd); test `route_kobold_display_loads_from_the_base_profile` (`crates/benilla-assets/src/lib.rs:626`) | SOURCE-OBSERVED; no owner visual run recorded |
| Player body, human male | `Character\Human\Male\HumanMale.m2` → v264, `HumanMale00.skin`, 22 external `HumanMaleNNNN-00.anim`, all resolving in both profiles | SOURCE-OBSERVED; never rendered |
| Northshire NPCs | Garrick Padfoot, Eagan Peltskinner, Marshal McBride and Deputy Willem all use `Character\Human\Male\HumanMale.mdx` | SOURCE-OBSERVED; no owner visual run recorded |

Evidence: [the route model and liquid census](../../.scratch/project-b/checkpoints/2026-12-01-route-model-liquid-census.md)
(M2 version census, the per-display table and the per-profile archive winners). Whether the
selected variant, its texture and its bone/animation set look right on screen stays with the
owner's base-profile run.

## Diagnostics (2026-12-07)

`crates/benilla-m2/src/error.rs` names every parse refusal: `Error::NotMd20` ("not an MD20
model"), `Error::NotSkin` ("not a SKIN profile"), `Error::UnsupportedVersion(v)`
("unsupported M2 version N (expected 256..=264)") and `Error::Truncated` ("truncated M2").
`m2_parse_errors_name_the_failure` (`error.rs:41`) checks the three strings a caller sees;
`v264_track_keeps_each_sequences_keys_in_its_band` (`track.rs:436`) and
`v256_track_still_parses` (`track.rs:493`) cover the track windows. `parse_external_skin`
returns the same `NotSkin`/`Truncated` errors for a malformed `.skin`. A missing or
incomplete `.anim` sibling is the exception: it omits that sequence with a loader warning
(the known-gap row above), so it does not fail the model load.

## Known gaps (not universal support)

| Variant | Current behavior | Gap |
|---|---|---|
| `MD20` version below 256 or above 264 | `parse_m2` returns `Error::UnsupportedVersion(v)` | Refused on purpose; a new version needs its own header/layout work before the gate widens |
| `MD20` 260–263 with the v264 layout or external skin | The gate accepts the version, but `track_read` switches at `>= 264`, `M2ModelLoader` selects `Foo00.skin` only at exactly 264, and `parse_m2_animations_with_external` dispatches to the Wrath reader only at 264 | Treated as pre-Wrath; no 260–263 sample is exercised. Add a sample and layout branch before calling these supported |
| External skin `m_bones` remap | `parse_external_skin` reads the arrays at `+0x04`, `+0x0c`, `+0x1c` and `+0x24`; it does not read the `m_bones` lookup at `+0x14`, and `Skin` has no field for it | The renderer uses the model's bone indices directly; a skin whose local bone order differs is not remapped |
| Skin LODs above zero | `M2ModelLoader` reads only `Foo00.skin` (LOD 0) | `Foo01.skin` and later LODs are not loaded |
| Skin batch flags and shader id | `SkinBatch::flags` and `SkinBatch::shader_id` are parsed raw; the renderer ignores them | Shader/per-batch variant behavior is not implemented |
| Texture types outside 0, 11, 12, 13 | `M2TextureType::Other(u32)` keeps the raw type and does not resolve a slot-specific texture | Character/player/hair and other type-specific fills are not covered |
| `PlayableAnimationLookup` direction flags | `ResolvedAnim.dir_flags` is carried from the table, but the reference's play-rate negation (code 1) and zeroing (codes 2 and 3) are not applied | Direction/variant playback is not modelled; the resolved clip plays at its normal rate |
| Wrath external animation payload missing | `parse_m2_animations_wrath` leaves a sequence's tracks empty when its `.anim` sibling is absent; it does not interpret that sequence's offsets in the model | An incomplete asset install loses that sequence's keys apart from the loader warning |
| Embedded skin on a v264 model | `parse_embedded_skin` still decodes an embedded `M2View` if one is present, but `M2ModelLoader` requires the external `Foo00.skin` at 264 | A 264 file without the companion skin fails the loader even if it carries an embedded profile |
| Particle emitters, lights and ribbons | `benilla-m2` does not parse them; `benilla-formats` reads them from the raw bytes for the effect path | Out of the actor mesh/skin path; do not read this ledger as effect-format support |
