# Wrath raid browser (LFR): the list and its eight natives

Status: in progress
Owner: Pi / Claude Opus 5.5
Branch: feat/wrath-lfr-browser
Issue: none
Next: finish the 12340 native survey, implement the smallest complete LFR list/model/feed/native slice, and run source-only checks
Files: crates/benilla-protocol-wrath/src/gameplay/raid_browser.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_lfr.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs

Review area 7, task 10a (P2). `SMSG_UPDATE_LFG_LIST` (0x360) is decoded in
`gameplay/raid_browser.rs` (`RaidBrowserList` with groups, players, characters, binds, area,
status, comment, encounter mask) and maps to `Vec::new()` in `translate_gameplay`. None of the
`SearchLFG*` natives exist, and `IsListedInLFR` is a constant false.

Parked with no code written: the session's context is nearly spent, so the claim stops at the
survey below. The branch holds only this note.

## Survey so far (12340 client, `WoW/Source/Ui/LFGInfo_Scripts.cpp`)

The list owner is `CGLookingForGroup::m_searchResults` (`LFGLIST`, `LFGLIST.h`) with
`m_lfgID`, `m_playerList`, `m_partyList`, `m_totalPlayers`, `m_totalParties`, and
`m_searchJoinedID` for the search the player is in.

| native | anchor | body (read) |
|---|---|---|
| `SearchLFGGetJoinedID()` | `:182`, `0x5529A0` | one value `m_searchJoinedID & 0xFFFFFF` when non-zero, else none |
| `SearchLFGGetNumResults()` | `:365`, `0x553BA0` | `m_lfgID` set: `(playerList.count + partyList.count, totalPlayers + totalParties)`; else `(0, 0)` — always two values |
| `SearchLFGLeave()` | `:1382`, `0x5594E0` | `CGGameUI::CanPerformAction(9)` then `LeaveLFGSearch()`, no values |
| `SearchLFGGetEncounterResults(i, enc)` | `:1514`, `0x553C30` | usage gate; the dungeon record from `m_searchResults.m_lfgID & 0xFFFFFF`; `GetLFGInfoByIndex(i-1, &party, &player)`; no player → `PushDungeonEncounterInfo(0,0,0,0)` (three nils); else that row's `m_encounterMask` over the record's map/difficulty and `enc-1` |
| `SearchLFGGetResults(index)` | `:1651`, `0x555FD0` | usage gate; 1-based index; dungeon record first — **body unread past its head** |
| `SearchLFGGetPartyResults(index, partyIndex)` | `:1715`, `0x…` | usage gate — **body unread** |
| `SearchLFGJoin(typeID, lfgID)` | `:1893`, `0x…` | usage gate — **body unread** (expect `JoinLFGSearch(lfgID)`, which sends `CMSG_LFG_LFR_JOIN` with the id, `CGLookingForGroup.cpp:…`) |
| `SearchLFGSort("type")` | `:1972`, `0x…` | usage gate — **body unread** (`ResortLFGLists`, `CGLookingForGroup.cpp:…`) |

Helpers the rows read:

- `GetLFGInfoByIndex(i, &party, &player)` (`LFGInfo_Scripts.cpp:…`, just above
  `GetEncounterResults`): splits the list into parties then players; a party's row reads
  `m_members.m_data[0]` as its player. **Tail unread.**
- `AddLFGPlayerInfo(L, player)` (`:1405`, `0x5529E0`): the long row —
  `(leader, tank, healer, damage)` role bits, `unk_0064`, three talents, `m_leader`, armor,
  spell damage, spell heal, three crits, ... — **tail unread**; it is `SearchLFGGetResults`'
  core.
- `PushDungeonEncounterInfo(L, mapId, difficulty, index, mask)` (`CGLookingForGroup.cpp:…`):
  `(name, icon, completed)` or three nils.

## Next step, exactly

1. Read `SearchLFGGetResults`, `SearchLFGGetPartyResults`, `SearchLFGJoin`, `SearchLFGSort`,
   `GetLFGInfoByIndex`'s tail and `AddLFGPlayerInfo`'s tail in `LFGInfo_Scripts.cpp`, and
   `JoinLFGSearch`/`LeaveLFGSearch` in `CGLookingForGroup.cpp`.
2. Check `opcode.rs` for `CMSG_LFG_LFR_JOIN`/`LEAVE` (0x35E/0x35F per the draft) and
   `SMSG_UPDATE_LFG_LIST` (0x360, present).
3. Build the owner on `WrathWorldView` (`lfr_browser: Option<RaidBrowserList>` + serial,
   cleared with the scope), push it into a new `benilla-ui/src/script/wrath_lfr.rs` model, and
   write the eight natives there against the bodies above; `IsListedInLFR` then reads the list.
4. Feed: fire `UPDATE_LFG_LIST`/`UPDATE_LFG_LIST_INCREMENTAL` (0x360 is the full list; the
   incremental opcode is 0x… in `opcode.rs`) once per list packet, as `ClearSearchResults`
   does (`CGLookingForGroup.cpp:704`).
5. Joins/leaves go through the scoped-command path (`WrathScopedCommand::LfrJoin { lfg_id }`,
   `LfrLeave`) drained in `wrath_rune_calendar_feed.rs` next to my LFG arms.
6. Tests: the owner/generation, one feed test, and two native tests (results row, join send).

## Not modelled (so far)

- The `LfgDungeonsRec`/encounter DBC lookups: the model's `lfg_dungeons` rows and a new
  encounter list are needed for names and icons; confirm what `crates/benilla-app` already holds
  before inventing a store.
- `SearchLFGSort`'s CVar-backed ordering (`m_unkBEA820`), unless the frame works without it.

No local Cargo, client or server run. Nothing on this branch is compiled.
