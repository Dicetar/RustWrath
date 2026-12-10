# Arena-team error texts (ticket 18, D15)

Status: pushed
Owner: OpenCode / DeepSeek (queue 8)
Branch: `fix/18-arena-team-command-result`
Issue: 18
Next: Integrator lands it; live `PVPFrame` checks stay with the owner.

## What changed

- `crates/benilla-ui/src/messages/wrath.rs` (new): the Wrath-only message rows for every
  `ERR_ARENA_TEAM_*` key the two handlers can show. Ids are the 3.3.5 `UIErrors` values
  (`WoW/Source/Ui/Types.h`), surface and sound the `CGGameUI::s_errorMessages` entries
  (`WoW/Source/Ui/GameUI.cpp`): all chat lines, `LEVELUP` only for `ERR_ARENA_TEAM_CREATE_S`
  and `ERR_INVITED_TO_ARENA_TEAM`. `by_key` consults it after the 1.12 catalog; `by_id` stays
  the 1.12 table's dense id space, so the 1.12 catalog is not widened.
- `crates/benilla-app/src/wrath_arena_team.rs`: `command_result_line` maps
  `Packet_SMSG_ARENA_TEAM_COMMAND_RESULT` (`Player_C.cpp:5610`): success actions 0, 1, 3 and 14
  show their own message, errors 1..=30 map as the switch does (error 8 is the leader-leave line
  only for action 3), and an unknown action/error shows nothing.
  `event_line` maps `Packet_SMSG_ARENA_TEAM_EVENT` (`Player_C.cpp:5395`): event 3 compares the
  first string with the local name (case-insensitive ASCII, the reference's `SStrCmpUTF8I`) and
  shows `ERR_ARENA_TEAM_YOU_JOIN_S` with the team for yourself, `ERR_ARENA_TEAM_JOIN_SS`
  otherwise; events 4..=8 keep the packet's strings; an unknown event is the reference's
  `ERR_GUILD_INTERNAL` default.
- `crates/benilla-app/src/wrath.rs`: `wrath_net_drain` resolves the local name from the held
  `NameCache` (read only, never an ask) and queues the line into `UiErrorKeys` inside the same
  world-scope guard, before the packet moves into `WrathArenaTeams`. The action feed resolves the
  text from the install's `GlobalStrings.lua` and shows it on the row's surface.
- `crates/benilla-app/src/ui_script/wrath_arena_team_feed.rs`: the non-stock
  `ARENA_TEAM_COMMAND_RESULT` Lua event is gone (3.3.5 does not signal it; `Player_C.cpp` shows
  the line natively). `ARENA_TEAM_INVITE_REQUEST` and `ARENA_TEAM_ROSTER_UPDATE` stay.

## Evidence

- `rustfmt --edition 2021` on the five touched files (pass).
- No Cargo, client, server or database command was run; compilation and tests are CI's job on
  the branch's one push.
- Focused tests added at source: `wrath_arena_team::line_tests::
  command_result_success_names_the_action_and_failures_the_team_error`,
  `event_join_splits_self_from_another_member`,
  `event_families_keep_the_packet_strings_and_unknown_is_guild_internal`,
  `every_line_key_resolves_to_a_chat_row`; `messages::tests::
  wrath_rows_extend_by_key_without_touching_the_1_12_table`.

## What this does not prove

- Live `PVPFrame` visibility of the lines, and that the install's Wrath `GlobalStrings.lua`
  carries every key (the rows are key-only; no game text is committed).
- The `LEVELUP` sound rows play through `MessageSounds`; that is source-wired, not heard.
