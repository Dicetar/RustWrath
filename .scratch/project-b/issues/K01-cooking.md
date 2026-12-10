# K01: Cooking on the Work Panel

Design: `docs/architecture/fishing-and-cooking.md` (Cooking section, graded stackables rule).
Pattern to follow: ticket C01 (`.scratch/project-b/issues/C01-work-panel.md`) and what it built:
`integrations/ale/rustwrath_forge.lua` + `rustwrath_craft_core.lua` + `crates/benilla-app/assets/ui/Forge.xml`.

## To do

1. **Third craft** in `rustwrath_forge.lua` `CRAFTS.cook` (and `CRAFT_ORDER`): command `cook`,
   skill 185 Cooking, a tag colour, texts in the Anvil/Sewing style, the 16 action names and
   one-line texts from the design. Station: the cooking-fire spell focus. Find its
   `SpellFocusObject` id from the stock cooking recipe spells' `RequiresSpellFocus` (Spell.dbc;
   `LookupEntry("Spell", id)` or the client DBC export the repo already reads) and record where it
   came from; the station query then works as for the Anvil.
2. **Recipes:** Brilliant Smallfish (6290 from 6291) and Longjaw Mud Snapper (4592 from 6289), plus
   one meat dish an early character can make (pick from stock Cooking, say which). Use the stock
   material counts; difficulty, max quality and durability scaled from the girdle/vest numbers for
   their skill level (low-level dishes should be short crafts). Fine materials: the Fine fish
   entries 862000 (6291) and 862001 (6289) from the design's table; until F01 writes those rows,
   the recipe must still work with plain fish only (a missing Fine entry = 0 Fine).
3. **Graded food entries** 862500+: `Fine <dish>` (Uncommon) and `Masterwork <dish>` (Rare) for each
   dish, copying the base row (same use spell, stack size; price x1.5 / x2), inserted if missing and
   applied with `rw_native_apply("item_template", entry)` at load like `rustwrath_charms.lua` does.
   Plain grade gives the stock dish; Fine/Masterwork give these; Masterwork gives one extra.
4. **Well Fed boost:** eating a Fine/Masterwork dish makes the Well Fed aura it leads to x1.25 /
   x1.5 with `Aura:GetEffect(i)` + `AuraEffect:SetAmount` (server batch 1, S01-03, live). Find how
   the dish's use spell leads to the Well Fed aura (often: eating aura, then a triggered Well Fed
   spell when eating ends) and the hook or timer that catches it; only boost the aura that came
   from a graded dish, once. Item tooltip line for the bonus.
5. **Client:** `Forge.xml` shows the third craft (title, its action names arrive from the server
   already; check nothing is hard-coded to two crafts) and `/cook` opens it like `/forge`.
6. **Tests:** extend `integrations/ale/audit/` forge tests (lupa, Lua 5.2) for the cook craft: the
   station check, a recipe finishing with plain fish, Fine fish raising start quality, the graded
   result entry, the Well Fed boost math. Keep the existing forge tests passing.

## Rules

Read `.scratch/project-b/issues/S01-00-how-server-tickets-work.md` for how tickets work (the
build-free parts apply). No cargo, CMake, MSBuild, worldserver or DB writes; read the world DB only
through the repo's existing read-only scripts or not at all; do not touch `D:\WOW\WM_BridgeLab`;
no push; never edit `rustwrath_alchemy*.lua`; no Cheat Engine folders or DLLs (lupa only).
Note: `.scratch/project-b/handoffs/2026-12-10-K01-cooking.md`.
