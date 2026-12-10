# LW01 — Leatherworking on the Work Panel, plus the craft polish (icons, plain/Fine split)

Status: implemented in this worktree, not seen in game; the server script is not copied to the
server and the client is not built. Local commits only, no push.
Owner: DeepSeek V4.1 Flash (ticket LW01). SK01 (Skinning) runs in parallel on its own worktree; this
branch touches only the files below and never writes SK01's rows.
Branch: feat/lw01-leatherworking
Issue: .scratch/project-b/issues/LW01-leatherworking.md
Design: docs/architecture/skinning-and-leatherworking.md (Leatherworking and Polish sections)
Next: owner deploys the Lua, pulls/builds the client, then runs "In-game check" below.

## What changed

- integrations/ale/rustwrath_forge.lua
  - **CRAFTS.leather** (fourth craft) + CRAFT_ORDER: command `leather` (client `/leather`, server
    `.leather`), title "The Tanning Rack", brown tag, skill 165 Leatherworking, **no station**
    (`focus = nil`, the empty station texts, as Sewing), texts in the Anvil/Sewing style, and the
    design's sixteen action names with one line each: Stitch, Heavy Stitch, Saddle Stitch, Burnish,
    Fine Burnish, Quick Tool, Careful Tooling, Master's Mark, Work the Hide, Eye for Grain, Firm
    Grip, Cut to Pattern, Oil the Leather, Spare the Hide, Catch Your Breath, Let It Rest.
  - **Icons per craft:** every action of every craft now carries `icon` (a stock texture path) in
    its action table, and `send_state` appends it as the **new last field of the OPT line**. The
    Anvil's entries are the same textures its client table already fell back to (the Anvil keeps its
    icons); Sewing, Cooking and Leatherworking got their own (the list is below).
  - **Plain/Fine split:** new `material_split` and a **new last field on the RECIPE line**,
    `entry:plain:fine,...` (what is held plain and what of its Fine entry). The `have` field still
    carries plain + Fine together, so START is unchanged and the server still counts Fine itself.
  - **Recipes** (`RECIPE_ORDER` now ends `light, boots, gloves`):
    - `light` Light Leather 2318 from Ruined Leather Scraps 2934 x3, skill 1, 1/40/80/50; a
      stackable: Plain gives 2318, Fine and Masterwork give **Fine Light Leather 863000** and a
      Masterwork gives **two** of them.
    - `boots` Handstitched Leather Boots 2302 from 2318 x2 + Coarse Thread 2320 x1, skill 1,
      1/50/100/60; Plain/Fine (`mult` 1.25)/Masterwork (1.5) with the vest's slot-7 quality enchant.
    - `gloves` Embossed Leather Gloves 4239 from 2318 x3 + 2320 x2, skill 1, 1/60/120/70; same tiers.
  - **FINE_ENTRY[2318] = 863000**: Fine Light Leather is the Fine material of the two pieces, as Fine
    fish are for Cooking (it is used first and raises the start quality through the core).
  - `tier_entry(r, tier)`: the graded entry a tier makes, or the recipe's own item when the row is
    not live (one log line). `give_piece(player, r, tier, entry)` now takes the resolved entry, and
    `settle` resolves it once so a Masterwork's second Fine Light Leather follows the same fallback
    (never an undeliverable piece, never an AddItem of a row that is not live).
  - `ensure_food` now only inserts/binds **dishes** (`r.craft == "cook"`, 862500-862999). The
    leather band 863000+ is SK01's: the forge only names 863000 in FINE_ENTRY and Light Leather's
    tiers, and never writes or binds it.
  - New exports for the tests: `tier_entry`, `material_split`.
- crates/benilla-app/assets/ui/Forge.xml
  - `SLASH_CRAFT.leather = "/leather"` and `SlashCmdList["RUSTWRATHLEATHER"]`, so `/leather` opens
    the window on the Tanning Rack like `/cook`.
  - OPT parsing gained the icon field; `render_bar` uses the sent icon and falls back to the ICON
    table when the field is empty (or an older server sends none).
  - RECIPE gained field 13, parsed into `r.split` by material entry; the recipe page shows the count
    followed by `(N + M Fine)` when Fine material is held ("2/2  (1 + 1 Fine)  Light Leather").
  - Fixed a dead fallback: the Anvil's Inspiration used `Interface\\Icons\\Spell_Arcane_Intellect`,
    which is not in the 12340 archives; it is now `Spell_Holy_ArcaneIntellect` (verified present).
- integrations/ale/audit/forge_test.lua: five new cases (the leather craft, its station/words/.leather;
  Light Leather's Plain/Fine/Masterwork results plus the row-not-live fallback; a Fine Light Leather
  starting the boots higher with the slot-7 enchant and the gloves' split start quality; the split
  fields on RECIPE; icons on every action of every craft, each line under 255 bytes). The mock gained
  the stock leather item names; SK01's row is simulated by `FOOD_LIVE[863000]`.
- integrations/ale/audit/forge_hud_test.py: the SetTexture record in the mock, `/leather` bound and
  sending `OPEN<TAB>leather`, the recipe page's "(1 + 1 Fine)" split, a material without a Fine entry
  showing the count only, the button using the sent icon, and an empty icon field falling back.
- rustwrath_craft_core.lua, rustwrath_alchemy*.lua, rustwrath_fishing.lua and SK01's files are
  untouched.
## Where the numbers come from (all read-only, no DB, no Cargo)

Read from the client's 12340 DBCs through the repo's own MPQ reader
(`scripts/mpq-m2-census.py`'s `Profile`/`MPQ`, data dir the live install's `Data`, profile
`docs/profiles/base.mpqlist` - stock archives only), columns named as in
`integrations/ale/audit/alchemy_data/spell_dbc_columns.txt`:

| Spell.dbc row | Name | Reagent_1/Count_1 | Reagent_2/Count_2 | EffectItemType_1 | RequiresSpellFocus |
| --- | --- | --- | --- | --- | --- |
| 2881 | Light Leather | 2934 Ruined Leather Scraps x3 | - | 2318 | 0 |
| 2149 | Handstitched Leather Boots | 2318 Light Leather x2 | 2320 Coarse Thread x1 | 2302 | 0 |
| 3756 | Embossed Leather Gloves | 2318 Light Leather x3 | 2320 Coarse Thread x2 | 4239 | 0 |

- **Item ids** (2318, 2934, 2320, 2302, 4239) come from those two columns, not from a mock, and the
  names from `Name_Lang_enUS` of the same rows.
- **Reagents and counts** are the stock ones above; the design's "stock counts" match.
- **Learn rank**: SkillLineAbility.dbc (14 fields; field 1 SkillLine, 2 Spell, 7 MinSkillLineRank,
  10/11 the trivial thresholds) rows `1708 = (165, 2881, rank 1, 40/20)`,
  `1353 = (165, 2149, rank 1, 70/40)`, `2164 = (165, 3756, rank 1, 115/85)`. All three say
  **rank 1**, which is also what the ticket gives for Light Leather and the boots. The read is
  cross-checked against the already-live cooking recipes in the same file (rows 4353 (185, 7751),
  4355 (185, 7753), 1535 (185, 2538) exist and name the same skill line).
  **Caveat, worth the owner's eye:** MinSkillLineRank is 1 for most trainer recipes (it is 1 for
  Light Leather and the boots too), yet the gloves' trivial band (85/115, i.e. it greys out far
  later than the boots' 70/40) suggests the stock recipe is met around Leatherworking 60-85. Other
  trainer rows do carry a rank there (e.g. Handstitched Leather Pants 30, Embossed Leather Vest 50),
  so the field is inconsistent. The recipe is set to `skill = 1` (what the field the ticket names
  says); `skill` is one number in `RECIPES.gloves` if the owner wants it at 25 or 60 instead.
- **Craft size**: the girdle/vest are 120 difficulty / 240 quality / 80 durability at skill 30; the
  cooking dishes are short crafts at their skill. The three leather recipes follow the dish shape
  (base progress 20, base quality 16 at Leatherworking 1): Light Leather 40/80/50 (the same as
  Brilliant Smallfish: two Stitches, three Burnishes), the boots 50/100/60, the gloves 60/120/70 -
  cheap and short, as stock leatherworking is. All three numbers are one line each in `RECIPES`.
- **Fine Light Leather 863000** is SK01's row from the design's table
  (`skinning-and-leatherworking.md`, "Fine entries": Light Leather 2318 -> 863000). This branch does
  not write it; until it is live, Light Leather's Fine and Masterwork give plain Light Leather.

## The icons (each verified present in the 12340 base archives' Interface\\Icons listfile)

Anvil (unchanged choices, now sent): FistOfJustice, Nature_EarthQuake, Holy_BorrowedTime x2,
Holy_HolyBolt, Fire_Fire x2, Frost_FrostBolt02, Holy_Heal, Rogue_Sprint, Holy_ArcaneIntellect,
Nature_Rejuvenation, Nature_EarthBind, Nature_Thorns, Nature_Regeneration, Holy_PrayerOfHealing.
Sewing: Trade_Tailoring, INV_Misc_Thread_01, INV_Misc_ClothScrap_01/02/03/04/05, INV_Shirt_03,
INV_Boots_Cloth_01, INV_Pants_Cloth_02, INV_Gauntlets_04, INV_Chest_Cloth_01, INV_Misc_Bandage_01,
INV_Misc_WartornScrap_Cloth, Spell_Nature_Rejuvenation, Spell_Holy_PrayerOfHealing.
Cooking: Spell_Fire_Fire, Spell_Fire_FlameBolt, INV_Misc_Cauldron_Fire, INV_Holiday_TOW_SpiceBowl,
INV_Misc_Bowl_01, Spell_Fire_FlameShock, INV_Misc_Food_01, INV_Misc_Food_123_Roast,
Spell_Fire_Fireball02, INV_Misc_Food_02, INV_Misc_Food_66, INV_Misc_Food_117_HeartySoup,
INV_Drink_05, INV_Misc_Cauldron_Frost, Spell_Holy_Renew, INV_Misc_PocketWatch_02.
Leatherworking: Trade_LeatherWorking, INV_Misc_LeatherScrap_01..05, INV_Weapon_ShortBlade_01/04,
INV_Misc_Pelt_01, INV_Misc_Pelt_Bear_01, INV_Misc_Pelt_Bear_Ruin_01, INV_Misc_Eye_01,
INV_Gauntlets_05, INV_Potion_01, Spell_Nature_Regeneration, INV_Misc_PocketWatch_01.
## Tests run

- `python integrations/ale/audit/forge_test.py` -> **37 cases PASS, exit 0** (32 existing + 5 new).
  New: the leather craft (three recipes, stock reagents and ranks, no station, title, the
  `.leather` command, a piece starting with no station, all sixteen names/lines, Heavy Stitch
  50%/risky); Light Leather's Plain/Fine/Masterwork results (2318; 863000; two 863000), no S02-02
  grade raise on a graded stackable, and the not-live fallback giving plain leather twice with no
  row written; a Fine Light Leather consumed before the plain one, start quality 16/100 for the
  boots and 24/120 for the gloves, and the boots' Masterwork in slot 7; the RECIPE split fields
  (plain and Fine per material, a material with no Fine entry, the shortfall refusal); icons on all
  sixteen lines of all eight recipes with every line under 255 bytes and each craft's own texture.
- `python integrations/ale/audit/forge_hud_test.py` -> **14 PASS, exit 0** (7 existing + 7 new);
  it also proves Forge.xml's CDATA Lua compiles in Lua 5.2.
- `python integrations/ale/audit/craft_core_test.py` -> unchanged, "all ok" (the core was not edited).
- No Cargo/build, no CI, no client, no worldserver, no DB command, nothing copied to the server, no
  push. Lua only through lupa (Lua 5.2).

## Not checked / limits

- **The world DB was not read** (rule). So not verified: that item_template has rows for 2302 and
  4239 with the armor/stats `ensure_quality` reads (if a row is missing the log names it and those
  grades are given without their enchants), and that the stock recipe spells 2881/2149/3756 are
  trainable at rank 1 for the owner's character (the DBC says 1; see the caveat above).
- **SK01's Fine leather row is not deployed from here.** Until 863000 is live: Light Leather's Fine
  and Masterwork give plain Light Leather with a log line; the boots/gloves simply have no Fine
  material to take. Nothing breaks and nothing undeliverable is given (tested).
- The icons are verified against the archives' listfile, not seen rendered; the Anvil's buttons now
  show the sent texture for every action (previously the client preferred an item's own icon when it
  was in the cache), so the Anvil might look a shade different.
- Not seen in game: the window, the four crafts, the split line, the graded Light Leather's name and
  colour, the grade enchant's numbers on the boots/gloves.
- The design doc's status line still says "plan"; the coordinator owns that doc.

## In-game check

1. Copy rustwrath_forge.lua into the server's `lua_scripts` and `.reload ALE`. Server.log:
   `[rustwrath_forge] quality enchants: N rows made, N live` (expect new rows for the boots and the
   gloves if their item rows are in the world DB; the log names anything not live), then
   `graded food: ...` as before, and **no** `graded item 863000 is not live` line once SK01's row is
   applied. Errors.log: no new lines.
2. Build the client with Forge.xml, relaunch. `/leather` (or `.leather`) opens "The Tanning Rack:
   Light Leather" with three recipes, no station requirement, and their held ingredients.
3. Light Leather: Stitch, Burnish three times, Stitch -> a Plain Light Leather. With SK01's Fine Light
   Leather rows live, a Fine/Masterwork result gives green Fine Light Leather (two at Masterwork).
4. Boots: the page shows `2/2  (1 + 1 Fine)  Light Leather` when one plain and one Fine are held;
   Start shows quality 16/100 and the Fine leather goes from the bags first. Finish a Masterwork: the
   piece carries the grade (slot 7) and its stats are raised.
5. Gloves the same, longer (3 Light Leather + 2 Coarse Thread); check the icon rows: Sewing needle and
   thread, Cooking pan/fire/spice, Leatherworking hide and knife, Anvil as before.
6. `/forge` and `/cook` still behave as they did; the Anvil's Inspiration icon is no longer blank.
