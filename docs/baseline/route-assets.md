# B-004 findings — route assets, profiles, and first WotLK format facts

2026-10-24. All facts sampled first-hand via `profile-probe` (benilla-profile crate) and `benilla-extract` against the owner's install. Companion code: `crates/benilla-profile` (+ `profile-probe` CLI), manifests `docs/profiles/{base,wm-hd}.mpqlist`.

## Profile loader (delivered)

- Manifest-defined chains (`stock|wm <name.mpq>`, ascending precedence); **no auto-discovery, no writes to Data**; a manifest entry that is `.disabled` on disk is a **hard error naming both files** (the owner's toggles are law).
- Per-file provenance (`status`, `classify`, `read`, `list` commands); `reload()` is the C1 hot-swap seam for client-side patching.
- Failure classification per plan rev 3: profile-dependent = override/interaction hypothesis; both-profile = parser/dependency hypothesis. Never auto-blame.
- 3 unit tests green; builds clean under the workspace lints.

## Provenance results (acceptance demos)

| File | base | wm-hd | Class / meaning |
|---|---|---|---|
| `Interface\AddOns\WMBridge\WMBridge.lua` | missing | **patch-z.mpq (wm)**, 20,086 B | **WmOnly** — the deliberately introduced custom asset, classified as HD-profile-caused ✓ |
| `World\Maps\Azeroth\Azeroth.wdt` | patch-3.mpq, 32,839 B | **patch-6.mpq (wm)**, 32,839 B | Shared-readable but **archive-overridden**: WM's patch-6 replaces the world tile table (custom terrain registration) |
| `World\Maps\Azeroth\Azeroth_30..33_48.adt` | patch.mpq / patch-2.mpq | same stock archives | Shared — route terrain is stock in both profiles |
| `Creature\Wolf\Wolf.m2` | common-2.mpq, 431,152 B | **patch-f.mpq (wm)**, 625,352 B | Shared-readable, HD model swap (real HD-pack evidence) |

## First WotLK format facts (sample-verified)

1. **Terrain layout**: `World\Maps\<Map>\<Map>_<col>_<row>.adt` (not 1.12's `Maps\...`); route tiles confirmed at 30..33 × 48 (Northshire→Elwynn). ADT header: **version 18**, chunk IDs appear byte-reversed on disk in this install (`REVM` + size 4 + `18` + `RDHM`…); readers that compare chunk magic as u32 are unaffected — verify per file family when parsing.
2. **Elwynn liquid = MH2O only**: `Azeroth_31_48.adt` has 1 × `MH2O`, 256 × `MCNK`, **zero `MCLQ`**. The route needs the modern liquid reader; legacy MCLQ is not required for this route (per-tile check for others).
3. **M2 corpus mixes model versions**: stock `Creature\Boar\Boar.m2` = `MD20` **version 264** with **external `.skin` companions** (`Boar00/01.skin`). 264 was outside benilla's original `256..=263` gate; the gate at
   `crates/benilla-m2/src/lib.rs:46` now accepts `256..=264`. The retarget's M2 work is: implement external-`.skin` loading (upstream documents embedded vanilla profiles only — new work, not preserved behavior), add WotLK header/animation blocks per layout, and raise the version gate only per supported layout — never to the corpus max wholesale. The full corpus version census is in the 2026-12-04 section below.
4. **benilla-mpq decompresses this install's WotLK archives correctly** (ADT/M2 bytes verified by structure) — the MPQ reader needs no retarget work for read/list/extract.

## M2 version and external-skin census (2026-12-04)

Read-only census of the owner's 3.3.5a install, taken with `scripts/mpq-m2-census.py` (a
pure-stdlib MPQ V1/V2 reader; no Cargo, client, server, archive write, push or merge). It
opens the archives named by each manifest, resolves each name in the union of every archive's
`(listfile)`, later manifest entries winning, matching the precedence of
`crates/benilla-profile/src/lib.rs:170` (`resolve`) / `:175` (`status`), then reads each winning
M2's header and the first bytes of its sibling `<stem>00.skin`. This is a census
of what the declared profiles resolve, not an observation of the client's own archive I/O.

| Profile | Archives | M2 files | `.skin` files | Version histogram |
|---|---:|---:|---:|---|
| `base` | 16 | 22,112 | 24,009 | 264 x 22,112 |
| `wm-hd` | 36 | 22,628 | 25,091 | 264 x 22,625; 272 x 2; 274 x 1 (MD21-wrapped) |

- **`base` is single-version.** Every one of its 22,112 M2s is `MD20` version 264, and every
  one resolves a `<stem>00.skin` path. This is the corpus the base-profile parser must accept;
  the 2026-10-24 note that 264 was outside the `256..=263` gate is now historical:
  `crates/benilla-m2/src/lib.rs:46` accepts `256..=264`.
- **`wm-hd` adds 516 M2 names and 1,082 `.skin` files over `base`.** 7,245 of its 22,628 M2
  winners come from `wm` archives (the rest are stock); profile-dependent M2 overrides are
  common, so a model that parses in `base` cannot be assumed to be the model the HD profile
  renders.
- **Three `wm-hd` winners are outside the gate**, all custom/non-route files:
  `Character\Human\Male\HumanMale_CATA.m2` (v272, `patch-a.mpq`),
  `Creature\Varimathras\varimathras.m2` (v272, `patch-f.mpq`), and
  `Creature\unk_exp09_4416923\drakeold.m2` (`MD21` wrapper with an inner `MD20` v274,
  `patch-f.mpq`). The third's offset-4 word is the outer `MD21` chunk size, not a version; the
  census unwraps it, while the runtime reader has no `MD21` branch and refuses the file as
  `NotMd20` before the version gate (`crates/benilla-m2/src/lib.rs:40-46`). All three also
  resolve a `00.skin`, but the model is refused before skin use.
- **Six of 22,625 v264 `wm-hd` winners lack the expected `<stem>00.skin`**, all non-route
  custom files: `Creature\druidcattauren\druidcat.m2`, `Creature\saberon\saberon_noweapon.m2`,
  `Creature\steward\steward_gold.m2` (`patch-f.mpq`), `Interface\Glues\Models\ui_mechagnome\ui_mechagnome_o.m2`,
  `Interface\Glues\Models\ui_orc\ui_orc %14 %3A%3E%3F8O.m2` (`patch-c.mpq`), and
  `World\Azeroth\DUSKWOOD\passivedoodads\bush\duskwoodbush0100.m2` (`patch-6.mpq`). The
  Duskwood bush does carry a `duskwoodbush0100.skin` sibling, but not the loader's
  `duskwoodbush010000.skin` name. The M2 loader reads a companion only for a version word of
  exactly 264 (`crates/benilla-assets/src/m2.rs:265`) and would fail those six models; none is
  a route input.

### The 12 route M2s

The M2 inputs in `crates/benilla-world/src/route_assets.rs:11` all resolve as `MD20` version
264 with a `SKIN` `<stem>00.skin` in both profiles. Nine are the same stock resolution in
`base` and `wm-hd`; three are `wm-hd` overrides, each carrying its own skin in the same patch.

| Route M2 (stem) | base model | base `00.skin` | wm-hd model | wm-hd `00.skin` |
|---|---|---|---|---|
| `ELWYNNPINE01` | common-2 | common-2 | common-2 | common-2 |
| `ELWYNNTREEMID01` | common-2 | common-2 | common-2 | common-2 |
| `ELWYNNTREECANOPY01` | common-2 | common-2 | **patch-6** | **patch-6** |
| `ELWYNNCLIFFROCK01` | common-2 | common-2 | common-2 | common-2 |
| `ELWYNNSTONEFENCE` | common-2 | common-2 | common-2 | common-2 |
| `ELWYNNWOODFENCE01` | patch | common-2 | patch | common-2 |
| `LAMPPOST` | patch | patch | patch | patch |
| `ELWYNNVINEYARD01` | common-2 | common-2 | common-2 | common-2 |
| `WATERBASIN` | common-2 | common-2 | common-2 | common-2 |
| `ELWYNNTALLWATERFALL01` | common-2 | common-2 | common-2 | common-2 |
| `HUMANTENTLARGE` | common-2 | common-2 | **patch-f** | **patch-f** |
| `Character\Human\Male\HumanMale` | patch-3 | patch-2 | **patch-a** | **patch-a** |

- **External-skin support is not a route blocker.** All 12 resolve a `SKIN` companion in both
  declared profiles. The three `wm-hd` overrides (canopy, large human tent, human male) are v264
  and their skin resolves from the same patch as the model.
- **Skin resolution is profile-global, not same-archive.** The base `HumanMale.m2` wins in
  `patch-3.mpq` while its skin wins in `patch-2.mpq`; `ELWYNNWOODFENCE01.m2` wins in
  `patch.mpq` while its skin wins in `common-2.mpq`. The loader reads the sibling through the
  model's asset source (`crates/benilla-assets/src/m2.rs:271-283`), so these cross-archive pairs
  are legitimate. A same-archive assumption would be wrong.
- **Unsupported branches named, not relaxed.** v272/v274/`MD21` models and the six v264 models
  without `00.skin` are outside the supported Wrath corpus. The census does not widen the
  `256..=264` gate; it records what the route actually needs.
- **Issue 18 C05 rows answered.** This is the per-model/per-version evidence the C05 rows in
  issue 18's "Route model and liquid coverage blockers (2026-12-04)" section (commit
  `a5460cdf9`) asked for; the C06 per-route-tile MH2O/MCLQ row is untouched.

### MPQ load-order note

The nonstandard `enus/base-enus.mpq` (29,225,789 B) and `enus/backup-enus.mpq`
(163,372,036 B) exist on disk but are outside both manifests. Their listfiles hold 188 and 192
names respectively, all installer/documentation payloads (HTML/JPG/GIF, Mac app bundles, TOS,
`REALMLIST.WTF`); neither lists any `World\`, `DBFilesClient\`, `Character\`, `Creature\`
or `Interface\` path. **They cannot supply any route asset, so excluding them is safe for the
route regardless of client load order.** Whether the 3.3.5a client loads them for non-route
files is still an empirical load-order question: `wow.exe` contains no literal
`base-enus`/`backup-enus`/`locale-enus`/`patch-enus` strings, so a file-level string check
cannot establish its dynamically constructed chain.

The four archives with listfile counts below their block counts (`patch-y.mpq`,
`patch-z.mpq`, `enus/patch-enus-f.mpq`, `enus/patch-enus-w.mpq`) have exactly two extra
blocks each, `(listfile)` and `(attributes)`; no hidden asset names. Every archive in both
profiles has a readable `(listfile)`, and the census recorded no read failures.

## Route dependency list (v1 — closed for the base profile)

- WDT `World\Maps\Azeroth\Azeroth.wdt` (+ wm-hd override via patch-6)
- ADTs 30..33 × 48 (+1 neighbor row/col to be pinned when the exact walk path is fixed)
- Liquid: MH2O (this route)
- Models: player race M2+skins, `Creature\Boar\Boar.m2` + skins (sample verified), route doodads/WMOs (Northshire abbey WMO id pending pinning), BLP textures via MTEX/MMDX references
- DBCs (resolve from locale patches last): Map, AreaTable, Light*, CreatureDisplayInfo(+Extra)/CreatureModelData, ChrRaces/ChrClasses/CharSections, minimal Item display chain, SpellVisual* only when P4 spell is pinned

## Open items carried

- [x] M2 version census across both profiles (max version, count per version) — done 2026-12-04 in the section above (base 22,112 x v264; wm-hd 22,625 x v264, 2 x v272, 1 x v274 MD21-wrapped)
- [x] Route M2 external-skin presence — done 2026-12-04: all 12 route M2s resolve a `SKIN` `<stem>00.skin` in both profiles
- [ ] Northshire WMO + doodad set pinned to exact internal paths
- [ ] Nonstandard `enus/backup-enus.mpq`, `enus/base-enus.mpq`: excluded from manifests; the 2026-12-04 census shows they carry only installer/documentation payloads and no route assets, but client load order for non-route files remains empirical
- [ ] Chunk byte-order convention surveyed across file families (ADT confirmed reversed here)
