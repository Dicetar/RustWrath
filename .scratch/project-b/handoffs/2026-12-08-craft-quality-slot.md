# Crafted quality: one item per recipe, a quality enchant for Fine and Masterwork

Status: landed on main, server script deployed (see Verification)
Branch: feat/craft-quality-slot
Owner request (2026-12-08): "add an additional enchantment slot that will increase rarity of an
item and grant a multiplier to all its stats, and fill it with the resulting quality of a craft."
Defaults the owner approved: Fine x1.25 stats and +1 grade, Masterwork x1.5 and +2 grades, every
stat line at least +1.

## Design

- Each minigame recipe now makes one item (`makes`): the Anvil's girdle is the Copper Chain Belt
  (2851), the Sewing Table's vest the Brown Linen Vest (2568). Plain gives the item as it is.
  The Masterwork girdle still gives 2 Copper Bars back.
- Fine and Masterwork put a quality enchant in item enchant slot 7 (`PROP_ENCHANTMENT_SLOT_0`,
  which crafted items never use for a random property). Its effects are the item's own stats and
  armor from `item_template` times the tier's multiplier, minus the item's own values. Every line
  gets at least +1, and an enchant holds at most three lines, so the three largest are kept. The
  name reads like "Masterwork: +7 Armor, +1 Stamina".
- Ids: 100700-100749 Fine, 100750-100799 Masterwork (`integrations/native/rw_native/CONTRACT.md`).
  Used now: girdle 100700/100750, vest 100701/100751. On load, `rustwrath_forge.lua` inserts each
  missing `spellitemenchantment_dbc` row and loads it live through the rw_native bridge, which also
  sends the client its name (RWROW).
- Why slot 7 is written directly: ALE's `Item:SetEnchantment` refuses slots past 6, and slot 6
  (PRISMATIC) makes the core treat the item as having an extra gem socket. So the id goes straight
  into `ITEM_FIELD_ENCHANTMENT_1_1 + 21` (field 43) while the new item is in the bags.
  `Player::ApplyEnchantment` walks every slot when the item is equipped, and the player save in
  `settle` stores the new item with its enchantments.
- Rarity is drawn only by the RustWrath client. `crafted_quality` (crates/benilla-app/src/items.rs)
  raises the template's quality by 1 (Fine) or 2 (Masterwork), up to Epic, from the id in slot 7.
  It applies to the bag slot (border, tooltip name), the item link (chat and tooltip colour) and the
  equipped slot. The server, other players' stock clients, vendors and loot rules keep the template
  quality.
- Full bags: the piece is not mailed, because mail would lose the enchant. The session row
  becomes `owed`. Opening the window, `.forge`/`.sew` or logging in gives it as soon as there is
  room, once (the row turns `done` before the player save).

## Limits

- The enchant rows are insert-only on a running server. If an item's numbers are changed, the
  row must be deleted and the server restarted before a new row takes effect.
- Other places that show a quality (loot window, trade window, mail, auction, inspect of another
  player) still show the template's grade. Only the holder's own bags, links and paper doll were
  changed.
- Re-enchanting never touches slot 7. A belt buckle (slot 6) still works next to it.

## Checks

- lupa lua52: `python integrations/ale/audit/forge_test.py` -> 16 PASS (the earlier 13 updated,
  plus quality enchant rows, Plain without an enchant, and owed-then-given-once on full bags).
- Client: new test `a_crafted_quality_enchant_raises_the_grade` (wrath_item.rs). rustfmt check on
  the touched files. Cargo: not run locally (owner rule); CI result below.
- Live server: deployed the script; Server.log lines below.
- In game: not seen.

## Owner steps

1. Pull main into the client checkout, build, relaunch (the change is in function bodies, so a
   -LiveCode patch may pick it up; a relaunch is safe).
2. `/forge` at an anvil: make a Fine or Masterwork girdle. Check the belt is green (Fine) or blue
   (Masterwork) in the bags, its tooltip shows the "Masterwork: ..." line, and equipping it raises
   armor/stamina by that line.
3. `/sew`: the same with the vest.
4. Fill the bags, finish a piece: the DONE line says it waits; free a slot, `/sew` again: the vest
   arrives once.

## Verification

- Landed on main at a565f1508 (no other commits to merge).
- CI 48158150974 on a565f1508: success, 6991 passed, 0 failed;
  `a_crafted_quality_enchant_raises_the_grade` ok.
- Server: the live script matched main before it was replaced. After the copy, Server.log shows
  "[rustwrath_forge] loaded" and "quality enchants: 4 rows made, 4 live".
- World DB rows: 100700 "Fine: +15 Armor", 100750 "Masterwork: +31 Armor" (Copper Chain Belt,
  61 armor, white), 100701 "Fine: +4 Armor", 100751 "Masterwork: +8 Armor" (Brown Linen Vest,
  15 armor, white). Both items have armor only, so each enchant has one line.
- In game: not seen.
