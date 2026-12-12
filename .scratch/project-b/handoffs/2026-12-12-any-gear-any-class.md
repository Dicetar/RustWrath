# Any gear for any class, and plain staves as catalysts

Status: landed
Owner: Claude Code / Opus 5.5
Branch: feat/any-gear-any-class
Issue: none
Next: restart the worldserver once, then check in game (below)

Owner, 2026-12-12: any class uses any armor, weapon and shield, as in Elden Ring; a white staff
is a catalyst with minimal scaling.

## Any gear

- `integrations/ale/rustwrath_any_gear.lua` gives a player, at login or script reload, every weapon
  skill (new ones at the level's maximum), cloth to plate, shields, dual wield, Block and the shots.
  Playerbots are skipped: they choose gear by these skills.
- `integrations/sql/rustwrath_any_gear.sql` opens the skill lines to every class and takes the class
  list off 4747 weapons and pieces of armor (their old lists are in `rw_any_gear_undo`). Relics stay
  with their class. `_undo.sql` was checked in a rolled-back transaction.
- worldserver reads those tables only at start. Before that start the skills work, but a relog drops
  them and mails worn out-of-class gear back; the script warns in chat. After it, the script bumps
  the item cache epoch once so clients forget the old class lists.
- A quirk: ALE's `SetSkill(id, a, b, c)` sets maximum a, step b, value c.
- Bots may now pick tier sets of other classes, when the armor type is theirs.

## Catalysts

- Every staff and wand already was one. It did not show: a character with no spell in a slot swings
  the heavy as usual and sees no spell icon, and slots change only at an innkeeper.
- An empty slot list now fills itself with the attack spells the player knows (`C.fill_empty`).
- A white or grey staff or wand with no attunement scales at 0.05 instead of 0.15 (`PLAIN_SHARE`).
- The tooltip says `Catalyst: scales with Intellect (minor)` (`weapon_skills::catalyst_line`).

## To check in game

A warlock in plate with a shield and a sword; relog keeps them on; a white staff casts on the heavy.
