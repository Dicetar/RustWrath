# C01 — Crafting Work Panel (phase 1 of docs/architecture/crafting-synthesis.md)

Status: landed on main (2026-12-09; CI green, deploy waits for the next client build). DeepSeek. Owner 2026-12-09: replace the Anvil and
Sewing timing bars with the Work Panel, keep timing as the press of the risky actions.

## Done already (coordinator)

`integrations/ale/rustwrath_craft_core.lua` (global `RustWrathCraftCore`): the rules, pure.
Actions (16 ids shared by all crafts), conditions, Rhythm, buffs, durability, focus, Set Shape,
timing press (`press` 0-100 adds up to +30 chance to `risky` actions), Fine-material start quality,
grade curves, Quick Craft, `Core.encode(state)`. Tests: `integrations/ale/audit/craft_core_test.py`
(lupa lua52; 23 cases + a rotation simulation: steady play at rank finishes 100%, Fine+ 58%,
Masterwork 37%).

## To do

1. **Server wiring** (`integrations/ale/rustwrath_forge.lua`): replace its engine section (state,
   `option`, `apply`, tiers by `from`) with the core:
   - per craft: names and one-line texts for each of the 16 core action ids (Anvil: Hammer Blow,
     Heavy Blow, Measured Blow, Polish, Fine Polish, Risky Polish, Careful Polish, Masterstroke,
     Momentum, Inspiration, Steady Hands, Set the Shape, Temper, Spare the Metal, Second Wind,
     Watch; Sewing Table: its own words for the same: Running Stitch, Long Stitch, ..., Press,
     Fine Needlework, ...). Drop the heat track and scrap actions (Junk Bag rags may come back as
     a material later; say so in the note).
   - recipes get `level`, `difficulty`, `max_quality`, `durability` (start: girdle and vest
     level 30, 120, 240, 80; tune with the test), keep `needs`, `makes`, and `tiers` only for
     `mult`/`extra` by name (Plain/Fine/Masterwork); the grade comes from `Core.grade` at the end.
   - stats: `Core.stats_from_rank(player:GetSkillValue(c.skill_id))`.
   - Fine materials: the START message carries `entry:fine_count,...`; a material is Fine when the
     player has that many of it... (we have no Fine material items yet: accept the field, treat
     every count as 0, and leave a TODO naming S02-02 item data).
   - ACT carries `press` (0-100, only used by risky actions); rolls from `math.random(100)`.
   - PRACTICE <recipe>: a session flagged practice: nothing used up, nothing given, no DB row,
     DONE says "Practice: would have been <grade>".
   - Keep: one open piece per character, DB session row and settle-once rules, owed delivery,
     quality enchants (`give_piece`), stations, `.forge`/`.sew` commands.
   - New STATE line = `Core.encode(state)` fields; OPT lines from `Core.options` (name, usable,
     reason, focus, wear, progress, quality, chance, eff_p, eff_q, risky, end_hit, end_miss, text).
   - Update `forge_test.lua` mocks and cases to the new protocol (keep the settle/owed/quality
     cases); all must PASS in lupa lua52.
2. **Window** (`crates/benilla-app/assets/ui/Forge.xml`, our FrameXML layer): the Work Panel:
   item icon and name, Step N, durability number + pips, condition name with colour (steady white,
   bright gold, brilliant rainbow-ish/cyan, dim grey), progress bar `x / difficulty`, quality bar
   `x / max` with Fine% and Masterwork%, Rhythm pips (0-10), active buffs with steps left, the action
   buttons (icons from existing spell icons; tooltips = OPT text + numbers), a **Calculations**
   popup listing every action's "at N% efficiency, progress +X / quality +Y" (greyed + reason when
   unusable), **Quit**, and **Practice** on the recipe line. Risky actions open the timing press:
   a marker sweeps a bar for ~1.5 s; click/key stops it; distance to the centre maps to press
   0-100 (centre 100); Esc/timeout = 0. Remove the old timing bars.
3. Note `.scratch/project-b/handoffs/2026-12-09-C01-work-panel.md`: protocol (every line), what
   was tested, what was not run, how to check in game (both crafts, practice, a failure, a press).

Rules: no cargo, no server/DB commands, no deploy (the coordinator copies the Lua to the server),
do not edit `rustwrath_alchemy*.lua`, Lua tests via lupa only, commit in the worktree, no push.
