# Saved raid instances (Wrath layout)

Status: landed
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-saved-instances
Issue: none
Next: the next push to main runs CI over this slice; check its three tests there
Files: crates/benilla-protocol-wrath/src/gameplay/instance.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_party/feed.rs, crates/benilla-ui/src/script/party.rs

Follow-up from `2026-12-01-wrath-instance-binds.md`.

## The defect

`SMSG_RAID_INSTANCE_INFO` (`0x2CC`) was on `is_shared_12340_server_opcode`, so a Wrath session
read it with the 1.12 decoder. The 12340 row is 22 bytes (`CGChat::OnRaidInstanceInfo`,
`ChatFrame.cpp:5070`; AzerothCore `Player::SendRaidInfo`, `PlayerStorage.cpp:6641-6646`):
`u32 map, u32 difficulty, u64 instance, u8 locked, u8 extended, u32 reset`. The 1.12 row is 12
bytes (`map, reset, instance`). Every saved raid therefore came out garbled in the Raid Info pane
(`GetSavedInstanceInfo`, `UPDATE_INSTANCE_INFO`), and from the second row on every field was
taken from the wrong offset.

## What changed

- **Decoder.** `gameplay::instance::read_raid_instance_info` reads the 22-byte rows with an exact
  count. `ServerEvent::RaidInstanceInfo` carries them, and 0x2CC is off the shared list.
- **Shared rows.** `benilla_protocol::messages::RaidInstanceEntry` gains the four 3.3.5 fields
  (`instance_high`, `difficulty`, `locked`, `extended`); the 1.12 reader leaves them zero.
  `translate_gameplay` splits the 64-bit id into the binding's two words. The existing
  `ui_party` handler and the `UPDATE_INSTANCE_INFO` edge are unchanged.
- **Feed.** `ui_party::feed` adds the map id, difficulty, locked, extended, the high id word,
  is-raid (`Map.dbc` `InstanceType` 2) and the player cap (`Map.dbc` `MaxPlayers`) to
  `SavedInstanceInfo`.
- **`GetSavedInstanceInfo`.** On the Wrath target it returns the client's ten values
  (`ChatFrame_Scripts.cpp:1804`): name, id (low), reset, difficulty + 1, locked, extended,
  id (high), is-raid, player cap and difficulty name. A miss returns the ten-value miss tuple.
  The 1.12 target keeps its three values.
- **`SetSavedInstanceExtend(index, extend)`** was missing; it is new (`ChatFrame_Scripts.cpp:2365`):
  - a number and a boolean, or its usage error;
  - an index past the list does nothing;
  - otherwise it writes the row's flag in place, prints `RAID_INSTANCE_LOCK_EXTENDED` or
    `_NOT_EXTENDED` with the map's name, and sends `CMSG_SET_SAVED_INSTANCE_EXTEND` (`0x292`,
    `u32 map, u32 difficulty, u8`), which AzerothCore reads (`CalendarHandler.cpp:776`).

  It goes out as a real send even in the party sandbox, whose echo covers only group-changing
  calls.

Tests (3, focused):
- the 22-byte decoder;
- the translation and the shared-list removal;
- the Wrath binding's ten values, its miss, and the extend verb (line, request, flag).

## Deviations, named

- `MapDifficulty.dbc` is not loaded. So the difficulty name is `""`, the player cap is
  `Map.dbc` `MaxPlayers` (`GetMaxPlayersForMap`'s fallback), and the extend line's map name has
  no difficulty suffix. These are the reference's no-row answers.
- A saved map with no `Map.dbc` row (or no catalog) still shows its id, the feed's existing rule,
  where 12340 answers the miss tuple for that row.

## Owner checks

1. With a character saved to a raid (any Naxxramas or Ulduar lockout), open Social → Raid →
   Raid Info. Expected: each saved raid shows its own name, the correct time left and its size
   (10/25). Before, a Wrath session showed shifted or garbled rows.
2. In the same pane, use the extend control on a saved raid. Expected: chat says the lock is
   extended. Reopen the pane after `/reload` or relog: the row shows extended (the server
   kept it).

## Landing

Landed on `main` with `[skip ci]` in the head commit, at the owner's request ("skip CI"), so no
run was started for this push and none was cancelled. Code `f818d3d37`, merge `251d49632`.

- Compilation: not run by CI. rust-analyzer's check of this worktree (benilla-protocol,
  benilla-protocol-wrath, benilla-ui, benilla-app) showed no error and no new warning in the
  touched files; that is not clippy.
- Tests: not run. The next push to `main` runs CI over this code; the three new tests are
  `the_saved_raid_list_reads_22_byte_rows`, `wrath_saved_raids_keep_their_3_3_5_fields` and
  `the_wrath_saved_raid_binding_has_ten_values_and_extends`.
