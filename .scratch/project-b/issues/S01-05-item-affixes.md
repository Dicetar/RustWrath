# S01-05 — Item affixes: any number of extra enchants per item

Status: done, landed on main at 737a0a880 (CI 48220886085). Agent: DeepSeek (OpenCode).
Rules: S01-00. The server C++ and SQL are not deployed until the batch build.
Changes: core (dev clone `azerothcore`, branch `s01-05` from `rw/base`), `mod-rustwrath`, the
forge Lua, and the RustWrath client (a RustWrath worktree, branch `feat/s01-05-item-affixes`).

## Why

A 3.3.5 item has 12 enchant slots; our crafted quality uses the five free ones (7-11, three effect
lines each). The owner wants more: any number of enchants per item, kept with the item through
trade, mail and the auction house. The slot count itself cannot grow (the item field layout is
fixed by the protocol and stock clients), so affixes live beside the slots.

## Design to implement (change it only with a reason in the note)

- **Storage:** a characters-DB table `item_instance_affix (item_guid INT UNSIGNED, idx TINYINT
  UNSIGNED, enchant INT UNSIGNED, PRIMARY KEY (item_guid, idx))`, created by an SQL file in the
  module's `data/sql/db-characters/` (AzerothCore module SQL convention) and loaded with the item.
  Deleting an item deletes its rows (follow where the core deletes `item_instance` rows).
- **In memory:** a list of enchant ids per `Item` (the core needs a member; keep the patch small).
  Loaded in `Item::LoadFromDB` (or right after, where the item's guid is known), saved where
  `Item::SaveToDB` saves (including the ITEM_NEW/ITEM_CHANGED/ITEM_REMOVED states), copied when an
  item is cloned or moved between owners if the core copies anything there.
- **Applied like a slot:** when the item is equipped/unequipped (`Player::_ApplyItemMods`,
  `Player::ApplyEnchantment` paths, `Player::ApplyEnchantment(Item*, bool)`), each affix's
  `SpellItemEnchantment` effects apply exactly as a slot's would (stat, armor/resistance, damage,
  equip spell, combat spell procs: find where the core looks up an item's enchants for procs,
  `Player::CastItemCombatSpell`, and include affixes). Respect `requiredLevel` like a slot.
- **Lua (ALE) face:** `Item:GetAffixes() -> { id, ... }`, `Item:AddAffix(enchant) -> index`,
  `Item:RemoveAffix(index)`, `Item:ClearAffixes()`; each change re-applies the item's mods if it is
  equipped and marks the item changed so it saves. Add them where ALE methods can see core
  members (an ALE patch in `ItemMethods.h` + `LuaFunctions.cpp`, in its own mod-ale worktree branch
  `s01-05` from `rw/base`), or as global functions from `mod-rustwrath` if ALE cannot be extended
  cleanly; say which in the note.
- **Client:** the server tells the RustWrath client each item's affixes as server rows:
  `RWROW item_affix <item guid low> ids=<id,id,...>` (sent when the item is created, changed, or
  enters the player's view: login, bag and bank opening, mail and AH lists, trade). The client
  (`crates/benilla-app/src/server_rows.rs` arm + a static store like `items.rs` `CRAFT_GRADES`)
  adds the affixes' names as tooltip enchant lines on that item. Keep it live-code patchable (no new
  resources, fields or systems).
- **Forge:** `integrations/ale/rustwrath_forge.lua` gives quality enchants beyond the five slots as
  affixes when the build has them (detect the methods), so there is no line cap.

## Acceptance (after deploy, owner present)

An item with 8 affixes added from Lua: all 8 lines on the RustWrath tooltip, all stats applied when
worn and removed when taken off, still there after logout, trade, mail and an AH sale.
