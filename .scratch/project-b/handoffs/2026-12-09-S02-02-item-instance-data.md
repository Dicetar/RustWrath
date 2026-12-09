# S02-02 - Item instance data

Status: written, not compiled, not built, not run on a server. Lua checks green.
Owner/agent: DeepSeek (OpenCode). Rules: S01-00. Ticket:
`.scratch/project-b/issues/S02-02-to-07-server-roadmap.md` (S02-02). Nothing pushed yet.

- Core worktree `D:/Projects/wow/server/rw-dev/wt/S02-02-core`, branch `s02-02` from
  `rw/batch1` (`257772e`, which already has S01-05 and S02-01). Patch:
  `integrations/server/patches/core/S02-02-item-instance-data.patch`.
- mod-ale worktree `D:/Projects/wow/server/rw-dev/wt/S02-02-ale`, branch `s02-02` from
  `rw/batch1` (`958435a`). Patch:
  `integrations/server/patches/mod-ale/S02-02-item-instance-data.patch`.
- RustWrath worktree `D:/Projects/wow/worktrees/s02-02-item-instance-data`, branch
  `feat/s02-02-item-instance-data`: `integrations/server/mod-rustwrath/`,
  `integrations/ale/rustwrath_forge.lua`, `integrations/ale/audit/forge_test.lua`, the client
  (`items.rs`, `server_rows.rs`, `wrath_item.rs`, `ui_char.rs`, `ui_items/feed.rs`,
  `benilla-ui` tooltip files) and this note.

## Design (the ticket's `design:` line)

Fixed columns plus the existing affix table, as recommended. `item_instance_data` has one row
per item guid with `grade` (0-2), `maker_guid` and `item_level_bonus`; `item_instance_affix`
stays the variable list. Fixed columns are typed, indexable and cheap to read by loot, vendor
and mail code; a free key/value table would make every reader parse strings and every write a
second table. Adding a column later is one ALTER, and S02-03 adds its stat columns that way.

## Core patch

- `Item.h`: `ItemDataField` (`ITEM_DATA_GRADE`, `ITEM_DATA_MAKER`, `ITEM_DATA_ITEM_LEVEL_BONUS`,
  `ITEM_DATA_FIELD_COUNT`), `ItemInstanceData` (grade, maker, itemLevelBonus; `IsEmpty`,
  `Equals`), `GetInstanceData/GetGrade/GetMaker/GetItemLevelBonus`, `GetData(uint8)`,
  `SetData(uint8, uint32)`, `LoadInstanceData`, `SaveInstanceData`,
  `DeleteInstanceDataFromDB`, `LoadAllInstanceData`,
  `DeleteInstanceDataForOwnerFromDB`, and the `m_instanceData`/`m_instanceDataDirty` members.
- `Item.cpp`: a file-local guid -> `ItemInstanceData` store with its own mutex, loaded once at
  startup and kept in step by save/delete, exactly like the S01-05 affix store.
  `LoadInstanceData` runs at the end of `LoadFromDB` next to `LoadAffixes`;
  `SaveInstanceData` runs in `SaveToDB`'s ITEM_NEW/ITEM_CHANGED arm (delete + REPLACE only
  when non-empty, so an item that saves for durability writes no data row); it is deleted in
  the ITEM_REMOVED arm, `Item::DeleteFromDB`, the buyback purge, deleted mail, expired and
  dropped mail, and by the owner on character delete.
  `SetData` validates (grade <= 2, item level bonus <= 100), marks the item changed so its
  next save writes the row, and leaves a new item new.
- `CharacterDatabase.h/.cpp`: `CHAR_SEL_ITEM_INSTANCE_DATA_ALL`,
  `CHAR_REP_ITEM_INSTANCE_DATA`, `CHAR_DEL_ITEM_INSTANCE_DATA`,
  `CHAR_DEL_ITEM_INSTANCE_DATA_BY_OWNER` (the owner delete joins `item_instance`, like the
  affix one).
- `World.cpp`: "Loading Item Instance Data..." then `Item::LoadAllInstanceData()`, right after
  the affixes and before the auction/mail items load.
- `Player.cpp`: `DeleteInstanceDataForOwnerFromDB` beside the affix owner delete.
- `PlayerStorage.cpp` (buyback, deleted mail), `ObjectMgr.cpp` (expired mail),
  `Mail.cpp` (dropped attachment): the data row goes wherever the affix rows go.

## mod-ale patch

`ItemMethods.h` and `LuaFunctions.cpp`:

- `Item:GetData(key)` -> number, or `nil` for an unknown key. Keys: `grade`, `maker` (guid low),
  `item_level_bonus` (also `ilvl`).
- `Item:SetData(key, value)` -> bool. Refused for an unknown key or an out-of-range value.
- The affix row sender was split into `SendRowText` and `SendAffixRow`; `SendDataRow` sends
  `RWROW\titem_data\t<guid>\tgrade=<n>\tilvl=<n>[\tmaker=<name>]`, the maker name from
  `sCharacterCache`.

## mod-rustwrath

- `mod_rustwrath_rows.{h,cpp}`: the one RWROW sender, over `SMSG_RW_MESSAGE` when the
  session has the S02-01 channel, else the addon whisper (this replaces the S01-05 open
  question about switching the affix sender to the channel).
- `mod_rustwrath_item_data.{h,cpp}`: `item_data` rows for the same moments as the affixes
  (login walk, `OnPlayerStoreNewItem`, `OnPlayerItemReceived`, `OnPlayerEquip`).
- `mod_rustwrath_item_affix.cpp` now uses the shared sender; the loader registers both.
- `data/sql/db-characters/base/rustwrath_item_data.sql` and
  `updates/2026_12_09_01_rustwrath_item_data.sql`. Deploy order: apply the SQL before the new
  worldserver starts, because the store is read once at startup.

## Forge Lua

- `give_piece` writes `grade` (from the quality band) and `maker` (the player's guid) through
  `Item:SetData` when the build has it; the slot-7 write stays for clients without the row.
- The mail list now sends `item_data` rows (grade, ilvl, maker name) from
  `item_instance_data` instead of `craft_grade_mail`. `craft_grade_auction` stays: an auction
  view is keyed by auction id and carries no item guid.

## Client

- `wrath_item.rs`: `ItemRead::guid()` (OBJECT_FIELD_GUID's two words).
- `items.rs`: `ItemData` and the `ITEM_DATA` static (guid low -> data, like the affixes),
  `set_item_data`, `item_data`. `crafted_quality` uses the server data when the item has a row
  and only falls back to enchant slot 7 otherwise.
- `server_rows.rs`: the `item_data` arm and a test.
- `benilla-ui`: `ContainerSlot`/`InvSlotView` gain `rw_item_level_bonus`, `ItemInstance` gains
  it too, and the line law prints `+N Item Level` as its own white line. The maker fills the
  existing `<Made by>` creator line when the item's creator field is empty.
- Tests written, not run (no cargo).

## Checks run

- `python integrations/ale/audit/forge_test.py`: 25 PASS, including the new "item data (S02-02)"
  case and the mail row case now expecting `item_data 5001 2`.
- lupa lua52 `load` of the two changed Lua files: OK.
- `rustfmt --edition 2021 --check --config skip_children=true` on the nine changed Rust files:
  clean.
- Not run: any C++ compile, cargo, worldserver, client, DB.

## Risks and open questions for the coordinator

1. **Core layout.** `Item` gained a struct and a bool at the end of its private members, like
   S01-05; no earlier member moved. rw_native is re-checked by S01-09 anyway.
2. **No core consumer of `GetGrade` yet.** Loot rules, vendors and mail can now read it, but no
   existing core path did before, so wiring those rules is separate gameplay work. The forge and
   the client are the consumers today.
3. **Auction grades** still use `craft_grade_auction` (no item guid on the client's auction
   view), so "replaces craft_grade_mail/_auction" is done for mail only. The slot-7 read stays
   only as the fallback for items with no `item_data` row.
4. **The ALE row sender is a whisper, not the channel.** `Item:SetData` still builds
   `SMSG_MESSAGECHAT` (mod-rustwrath rows use the channel when open). Switching it needs
   `Player:SendRW` in the same header; the row text is identical, so the client sees no
   difference. Left for the coordinator to sequence with S02-01's sender list.
5. **Maker name at login.** The row carries the name only when `sCharacterCache` has it; an
   unknown maker still shows the grade and item level bonus.
6. **Deploy order.** `item_instance_data` SQL before the exe; a missing table logs one SQL error
   at startup and leaves the store empty (items still load).
