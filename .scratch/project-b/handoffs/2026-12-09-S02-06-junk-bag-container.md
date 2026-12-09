# S02-06: the Junk Bag as a real extra container

Status: Lua write-ahead journal done and tested; C++ container designed, not needed yet
Owner: SubQ Savant 1.4 (server/feature engineer subagent of the S02 run)
Branch: feat/s02-06-junk-bag-container (worktree D:/Projects/wow/worktrees/s02-06-junk-bag-container)
Issue: `.scratch/project-b/issues/S02-02-to-07-server-roadmap.md`, S02-06
Next: Coordinator review. Deploy with the existing Junk Bag script (the owner steps in
`.scratch/project-b/handoffs/2026-12-07-junk-bag.md` still apply); no client change.

## The field-layout limit (confirmed in the core source)

3.3.5a has a fixed carried inventory: 19 equipment slots, exactly 4 equipped bag slots, then the
16-slot backpack, then bank, buyback and keyring. The client is compiled for four bags.

| Fact | Source |
|---|---|
| The player item array is 150 fixed slots | `server/rw-dev/azerothcore/src/server/game/Entities/Player/Player.h:647-651` (`PLAYER_SLOT_START = 0`, `PLAYER_SLOT_END = 150`) |
| Backpack is bag 255 | `Player.h:656` (`#define INVENTORY_SLOT_BAG_0 255`) |
| Exactly 4 equipped bag slots, 19-22 | `Player.h:684-687` (`enum InventorySlots // 4 slots { INVENTORY_SLOT_BAG_START = 19, INVENTORY_SLOT_BAG_END = 23 }`) |
| Backpack is slots 23-38, 16 slots | `Player.h:690-693` (`enum InventoryPackSlots // 16 slots { INVENTORY_SLOT_ITEM_START = 23, INVENTORY_SLOT_ITEM_END = 39 }`) |
| Equipment + 4 bags live in one fixed field block of 46 longs (23 slots x 2) | `server/rw-dev/azerothcore/src/server/game/Entities/Object/Updates/UpdateFields.h:327` (`PLAYER_FIELD_INV_SLOT_HEAD ... Size: 46`) |
| The backpack is 32 longs (16 x 2) | `UpdateFields.h:328` (`PLAYER_FIELD_PACK_SLOT_1 ... Size: 32`) |
| The 7 bank bags are their own block | `UpdateFields.h:330` (`PLAYER_FIELD_BANKBAG_SLOT_1 ... Size: 14`) |
| The stock client knows four bags | `D:/Projects/wow/reference/wowdecomp-reference/WoW/Common/ComponentCore/Types.h:113` (`NUM_BAG_SLOTS = 4`), used by `WoW/Source/Ui/ContainerFrame.cpp:122,151` |

A fifth equipped bag (a "sixth container" beside the backpack) would have to be inserted at
inventory slot 23: it shifts the backpack and every later slot by one inside a 150-slot array
whose update-field block has a fixed size, it grows `PLAYER_FIELD_INV_SLOT_HEAD` and so moves
every later field, and the stock client would neither draw it nor send its bag index. A real bag
slot is therefore not an option; the Junk Bag must stay a server-side container, as the ticket
says.

## Design decision: Lua-only storage now, C++ only for item identity

**Decision: keep the characters-DB storage `rw_junk_bag` (entry + count) in Lua, and close the
crash gap with a Lua write-ahead journal. Do not move storage to C++ yet.**

Reasons:

- It is live-deployable. The server is not rebuilt (owner rule, 2026-11-20); ALE scripts reload
  in place. The Junk Bag already survives logout, reconnect, `.reload ALE` and restarts in
  `rw_junk_bag`.
- The dupe/loss gap is closable in Lua because ALE exposes both stores and the character save:
  `Player:SaveToDB` (`server/rw-dev/mod-ale/src/LuaEngine/methods/PlayerMethods.h:2285`, registered
  at `LuaEngine/LuaFunctions.cpp:823`) and synchronous character-DB queries
  (`CharDBQuery`/`CharDBExecute`, `LuaEngine/methods/GlobalMethods.h:1570` and after).
- The Junk Bag holds grey items only. Grey loot has at most a random suffix; it carries no
  enchants, no durability worth keeping and no S01-05 affixes (affixes are keyed by item guid in
  `item_instance_affix`, `Entities/Item/Item.cpp:998-1001`).

What Lua cannot do is keep item identity faithfully:

- ALE has no durability accessor at all: `ItemMethods.h` exposes `IsBroken` (`:113`, reading
  `ITEM_FIELD_DURABILITY`, `Item.h:261`) and no get or set of the value.
- Random property/suffix and enchant ids are exposed (`ItemMethods.h:376` `GetEnchantmentId`,
  `:579` `GetRandomProperty`, `:591` `GetRandomSuffix`, `:679` `SetEnchantment`, `:712`
  `SetRandomProperty`, `:724` `SetRandomSuffix`; core `Item.h:299-306`,
  `Item::SetItemRandomProperties` `Item.cpp:696`), but `SetEnchantment` writes duration 0 and
  charges 0, and the rest of the instance (creator, bind flags, affixes, enchant durations) has
  no Lua setter.
- Items are created through `Player:AddItem` (`PlayerMethods.h:3306`), which picks a random
  property itself (`GenerateItemRandomPropertyId`) and may merge into an existing stack; it is
  not an "create this exact instance" call.

Greys make that acceptable today. If the Junk Bag should ever hold items whose identity matters,
the fix is the C++ container in the last section.

## What changed

### `integrations/ale/rustwrath_junk_bag.lua`

The RWJUNK window protocol, the sell rule, the stack rules, the commands and the exports are
unchanged. Only storage bookkeeping is new.

- Header comment: the storage paragraph now describes the two stores and the journal.
- New table `rw_junk_bag_journal` (created at load next to `rw_junk_bag`): `id`, `guid` (character),
  `op` (`IN`/`OUT`), `item_guid` (the item's GUID low), `slot`, `before_entry`, `before_count`,
  `moved`, `have`.
- `journal_write(player, op, item_guid, slot, before_entry, before_count, moved, have)`: one row per
  Junk slot a move touches, written **before** the slot changes.
- `journal_done(player)`: deletes the character's rows.
- `journal_commit(player)`: `player:SaveToDB()` then `journal_done`. The save is what makes the
  inventory side durable, so it must come before the rows go.
- `find_item(player, guid_low)`: finds a carried item by GUID low (backpack 23-38 and the four
  equipped bags). The full `ObjectGuid` is pushed to Lua as a userdata and read back as
  `ObjectGuid(uint64(number))` (`LuaEngine/LuaEngine.cpp:1026`, `:1189-1191`); a 64-bit value does
  not survive MySQL and a Lua 5.2 double exactly, so the journal stores the 32-bit counter
  (`GetGUIDLow`), which is unique per item instance.
- `reconcile(player)`: runs at login, after `forget`. Reads the character's rows in descending id
  order and finishes or undoes each move (below), then deletes the rows. Every action is a set,
  so a crash inside reconcile converges on the next login.
- `put(player, entry, n, item_guid)`: optional journal. Every slot it merges into or fills gets a
  row with the slot's state before the write and `have = n` (the source stack's count).
- `collect_item(player, item)`: passes `item:GetGUIDLow()` to `put`; the caller commits.
- `withdraw(player, slot)`: measures the entry count before the add, adds to the bags, journals an
  `OUT` row (`moved` = what `AddItem` put in, `have` = the count before), **saves the character**,
  then drops the Junk slot and the journal row.
- Commits: `settle` once after its loop, `sweep` once after its loop, `put_by_hand` after its
  collect, and `reverse` before its mail fallback (the mail is durable at once, so the character
  must be saved before it).
- `note` keeps `guid_low` beside the full `guid`; `reverse` journals with it.
- `on_login`: `forget`, then `reconcile`.

### How a crash reconciles

`IN` (a stack went from the bags into the Junk Bag):

| Crash point | Saved inventory | Check at login | Action |
|---|---|---|---|
| before the save | stack still there, same count | item found, `count >= have` | restore each touched slot to its before state (undo) |
| after the save | stack gone or shorter (partial collect) | item missing, or `count < have` | keep the Junk rows |

`OUT` (a stack went from the Junk Bag into the bags):

| Crash point | Saved inventory | Check at login | Action |
|---|---|---|---|
| before the save | entry count is `have` | `GetItemCount(entry, true) < have + moved` | keep the Junk slot (nothing lost; the unsaved add is discarded) |
| after the save | entry count is `have + moved` | `>= have + moved` | finish the take: drop the slot only if it still equals its before state (idempotent) |

The partial-collect row is why `have` exists: a partially collected stack keeps its GUID, so
"the GUID still exists" alone would wrongly undo a saved removal.

### `integrations/ale/audit/junk_bag_test.lua`

- The mock now models the two characters-DB tables by parsing the exact SQL the script sends, and
  models the character save as a snapshot. A simulated crash is injected at a chosen statement
  (`SaveToDB`, the journal delete, the Junk row delete), then the player is restored to the
  snapshot, the script is loaded fresh (`dofile`) and login runs `reconcile`.
- New cases (7): journal empty after a committed move; IN crash before the save (undo); IN crash
  after the save (keep); IN crash on a merge (slot restored to its earlier count); IN partial
  crash after the save (the stored part stays); OUT crash after the save (take finished, no
  dupe); OUT crash before the save (Junk Bag keeps the stack).
- All 23 pre-existing cases are unchanged.

## Test

```
cd D:/Projects/wow/worktrees/s02-06-junk-bag-container
python integrations/ale/audit/junk_bag_test.py
```

Result: **31 PASS, 0 FAIL**, exit 0 (lupa's Lua 5.2, ALE's dialect). The output is the 23 old
lines plus:

```
PASS journal: empty after a committed move
PASS crash setup: Junk Bag row written, save not reached
PASS IN crash before the save: Junk Bag undone, stack back in the bags
PASS IN crash after the save: the Junk Bag keeps the stack
PASS IN crash on a merge: slot restored to its earlier count
PASS IN partial crash after the save: the stored part stays
PASS OUT crash after the save: take finished, no dupe
PASS OUT crash before the save: Junk Bag keeps the stack, bags unchanged
```

What the mock cannot make deterministic, and is therefore not claimed: the exact ordering of the
world tick against an actual process kill, and the SELL path (a vendor sale deletes the Junk row
immediately while the money is saved later: a crash in between can lose the item and not pay the
money; money alone is not a reliable "was it saved" marker because other income changes it). That
gap predates this ticket; it is listed under open questions.

## Not compiled or run

- No Cargo, CMake, MSBuild, `cl`, `make`, no worldserver, no client, no database. This ticket is
  Lua and a note.
- Only the lupa test above was run.
- Not proven: the behaviour of `PLAYER_EVENT_ON_LOGIN` in the live server beyond the source read
  (the core calls `sScriptMgr->OnPlayerLogin` at `Handlers/CharacterHandler.cpp:1112`, after
  `LoadFromDB` at `:794` and the initial packets, so the inventory is loaded); the cost of a
  full character save per collect batch and per take; that a live crash lands where the mock
  injects one.

## Open questions

1. **SELL is not journalled.** `sell_slot` deletes the Junk row before `ModifyMoney`; a crash
   before the next character save loses the stack and the money. Fixing it needs a durable
   marker for the money side (a journal row with the money before/after is only reliable if no
   other money change intervenes). Should it save the character around the sale?
2. **Character deletion** leaves `rw_junk_bag`/`rw_junk_bag_journal` orphans (already true for
   the first table). A cleanup query or an ALE delete hook is not part of this ticket.
3. **One save per batch.** A loot that fills the Junk Bag with 16 stacks currently does one save
   per settle batch (all records of one tick), which is fine; a very large batch is a full
   character save. Acceptable?
4. **Identity.** If the Junk Bag should hold anything with durability/enchants/affixes, the C++
   container below is the answer; nothing in Lua restores them.
5. **GUID reuse.** Reconcile assumes item GUID counters are never reused (item_instance
   auto-increment). A truncated item_instance table would break that assumption.

## In-game check after deploy

1. Copy `integrations/ale/rustwrath_junk_bag.lua` into the server's `lua_scripts` (the 2026-12-07
   note's owner steps). ALE reloads within a second; Server.log shows
   `[rustwrath_junk_bag] loaded`.
2. In `acore_characters`: `SHOW TABLES LIKE 'rw_junk_bag%';` lists both tables, and
   `SELECT * FROM rw_junk_bag_journal;` is empty in normal play.
3. Put a grey item in the Junk Bag (drag it onto the Junk view), take it out, log out and back in:
   the Junk Bag keeps its items in their slots and the journal stays empty.
4. Loot several kept greys at once, then relog: nothing is in both the bags and the Junk Bag, and
   nothing is missing.
5. A real crash cannot be forced on demand. If one happens, the next login runs the reconcile
   silently: check the same "exactly once" property (sum of the item in bags + Junk Bag unchanged)
   and that the journal is empty afterwards.

## If C++ is needed: the guild-bank-shaped container

The pattern is the guild bank's, which stores the real `Item` outside any bag:

- Table `rw_junk_bag_item (guid INT UNSIGNED, slot SMALLINT UNSIGNED, item_guid INT UNSIGNED,
  PRIMARY KEY (guid, slot))`, shaped like `guild_bank_item`
  (`CharacterDatabase.cpp:182-184`).
- Store: `Item* item = player->GetItemByPos(bag, slot)`;
  `player->MoveItemFromInventory(bag, slot, true)` (`Player.h:1359`,
  `PlayerStorage.cpp:3072`); `item->DeleteFromInventoryDB(trans)`; write the mapping row;
  clear `ITEM_FIELD_CONTAINED` and `ITEM_FIELD_OWNER` (or keep the character as owner);
  `item->SaveToDB(trans)` (`Item.cpp:351`). The guild bank does exactly this at
  `Guilds/Guild.cpp:474-499`.
- Withdraw: load the item by `item_guid`, `player->MoveItemToInventory(dest, item, true)`
  (`Player.h:1361`, `Guild.cpp:800-803`), delete the mapping row,
  `player->SaveInventoryAndGoldToDB(trans)`.
- Both sides in one `CharacterDatabaseTransaction`: either the item is in the inventory or in the
  container, never both, never neither. No journal is needed.
- Durability, enchants, random properties and S01-05 affixes survive because the `Item` is never
  destroyed: `item_instance` and `item_instance_affix` stay keyed by the same guid.

This is the design to pick up if the Junk Bag stops being grey-only.
