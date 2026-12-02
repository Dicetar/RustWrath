# Wrath raid browser (LFR): the list and its eight natives

Status: landed on main (`1d63dd612`)
Owner: Pi / Claude Opus 5.5
Branch: feat/wrath-lfr-browser
Issue: none
Next: owner-only game-client runtime validation for LFR, boss frames, and threat presentation remains open
Files: crates/benilla-protocol-wrath/src/gameplay/raid_browser.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs

Review area 7, task 10a (P2). `SMSG_UPDATE_LFG_LIST` (0x360) is decoded in
`gameplay/raid_browser.rs` (`RaidBrowserList` with groups, players, characters, binds, area,
status, comment, encounter mask) and maps to `Vec::new()` in `translate_gameplay`. None of the
`SearchLFG*` natives exist, and `IsListedInLFR` is a constant false.

The implementation is complete in the assigned worktree. The branch adds the scoped wire, world, feed, model, native, protected-action, and join/leave command paths described below.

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

## Completed implementation

1. Added the 12340 LFR tuple, party-index, 1-based result, sorting, joined-ID, and encounter-result native behavior. Encounter results remain three nils because this repository has no DungeonEncounter catalog seam.
2. Added `CMSG_LFG_LFR_JOIN` (`0x35E`), `CMSG_LFG_LFR_LEAVE` (`0x35F`), and the existing `SMSG_UPDATE_LFG_LIST` (`0x360`) ownership, plus packed little-endian encoders and scoped app commands.
3. Added `WrathWorldView::lfr` with full/differential GUID merging, removals, total counts, group membership, leader ordering, and scope cleanup.
4. Added the feed projection, `UPDATE_LFG_LIST` delivery, name/area/class enrichment, and state-backed `IsListedInLFR`.
5. Added protected action 9 handling for `SearchLFGJoin` and `SearchLFGLeave`.
6. Join and leave now clear the local snapshot and signal `UPDATE_LFG_LIST` immediately, while a UI revision latch prevents the feed from reprojecting the stale world snapshot until a newer `SMSG_UPDATE_LFG_LIST` arrives.
7. Validation completed: `cargo fmt --all -- --check` and `git diff --check` pass. CI run `46865928610` for source `4bdd84f97` passed Windows, gates, formatting, clippy, player-clippy, player-tests, live-code-check, workspace tests, and build. A targeted explicit-compiler build reached dependency compilation but was blocked by pre-existing shared target artifacts built by rustc 1.83 while the pinned compiler is rustc 1.98.1; no target cleanup was performed. Owner game-client runtime validation remains open.

## Deliberate limits and validation

- `SearchLFGGetEncounterResults` returns nil slots because no DungeonEncounter catalog seam exists; names and icons are not fabricated.
- The local Rust build remains environment-blocked by incompatible shared target artifacts and the concurrent rustup/toolchain repair. No target cleanup was performed.
- Owner game-client runtime validation remains open.
- Landed on `main`; the synchronized LFR landing was merged at `b5fa9c9d8`, and current main is `1d63dd612` after repository integration fixes. Final green CI is run `46875404488`.
