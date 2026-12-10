# LW01: Leatherworking on the Work Panel, plus polish of the crafts

Design: `docs/architecture/skinning-and-leatherworking.md` (Leatherworking and Polish sections).
Model to follow: K01, Cooking (`.scratch/project-b/issues/K01-cooking.md`, its note
`.scratch/project-b/handoffs/2026-12-10-K01-cooking.md`), in `integrations/ale/rustwrath_forge.lua`,
`crates/benilla-app/assets/ui/Forge.xml` and `integrations/ale/audit/forge_test.lua`.

## To do

1. **Fourth craft** `CRAFTS.leather` (+ `CRAFT_ORDER`): command `leather`, skill 165, no station,
   texts in the Anvil/Sewing style, the design's 16 action names with one-line texts.
2. **Recipes:** Light Leather (2318 from 2934 x3), Handstitched Leather Boots (2302 from 2318 x2 +
   2320 x1), Embossed Leather Gloves (4239; stock reagents and learn rank from the stock recipe:
   say where you read them). Light Leather is a stackable: Fine/Masterwork give Fine Light Leather
   863000 (Masterwork two); if the row is not live, plain. Boots and gloves use the existing quality
   tiers (Plain/Fine/Masterwork, `mult`) and the slot-7 quality enchant like the vest. Fine Light
   Leather 863000 counts as their Fine material (like Fine fish for Cooking).
3. **Icons per craft:** each craft names a stock icon per action (Anvil keeps today's; Sewing,
   Cooking and Leatherworking get fitting stock icons: needle/thread, pan/fire/spice, leather/knife
   textures that exist in the 3.3.5 interface icons). The server sends the icon with each action
   line it already sends; `Forge.xml` uses the sent icon and falls back to today's table if none.
   Name the icon paths you chose in the note.
4. **Plain / Fine split on the recipe page:** RECIPE (or a new line, keep each under 255 bytes)
   carries per material the plain and Fine counts held; the page shows "N + M Fine". The server
   counts both; START keeps working as now.
5. **Client:** `/leather` opens the window like `/cook`.
6. **Tests:** extend `forge_test.lua` / `forge_hud_test.py`: the leather craft, Light Leather's
   graded result, a piece with Fine Light Leather starting higher, icons sent for every action of
   every craft, the split counts. Keep every existing case passing.

## Rules

Read `.scratch/project-b/issues/S01-00-how-server-tickets-work.md` (build-free parts apply). No
cargo, CMake, MSBuild, worldserver or DB writes; no edits under `D:\WOW\WM_BridgeLab`; no push;
never edit `rustwrath_alchemy*.lua`, `rustwrath_fishing.lua` or any file SK01 owns (`Skinning.xml`,
`rustwrath_skinning.lua`, `manifest.rs`, `wrath.rs`, `layer.toc`); no Cheat Engine folders or DLLs.
Note: `.scratch/project-b/handoffs/2026-12-10-LW01-leatherworking.md`.
