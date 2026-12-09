# Arena-team outbound verbs (ticket 18, D15 area)

Status: ready to merge
Owner: OpenCode / DeepSeek (queue 6)
Branch: fix/18-arena-team-outbound-verbs
Issue: 18
Next: Integrator lands it; the inbound `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT`
owners and the live `PVPFrame` checks stay with later slices / the owner.

## What changed

- `crates/benilla-protocol-wrath/src/opcode.rs`: the eight outbound arena-team CMSG ids
  (`CMSG_ARENA_TEAM_ROSTER/INVITE/ACCEPT/DECLINE/LEAVE/REMOVE/DISBAND/LEADER`) and a pin test
  (`arena_team_opcodes_match_the_azerothcore_table`).
- `crates/benilla-protocol-wrath/src/gameplay/arena_team.rs`: `arena_team_roster`,
  `arena_team_invite`, `arena_team_accept`, `arena_team_decline`, `arena_team_leave`,
  `arena_team_remove`, `arena_team_disband`, `arena_team_leader` writers (u32 team id then a
  null-terminated name), plus a wire-layout test.
- `crates/benilla-ui/src/script/model.rs`: matching `WrathScopedCommand` variants, scoped to the
  active Wrath world generation like the neighbouring LFG/vehicle commands.
- `crates/benilla-ui/src/script/wrath_arena_team.rs`: `ArenaTeamRoster`, `ArenaTeamLeave`,
  `ArenaTeamDisband`, `ArenaTeamInviteByName`, `ArenaTeamUninviteByName`,
  `ArenaTeamSetLeaderByName`, `AcceptArenaTeam`, `DeclineArenaTeam` natives (the stock
  `ArenaTeam_Scripts.cpp`/`GameUI_Scripts.cpp` names). Each resolves the 1-based index to the
  cached team id (out of range -> 0, as `Script_ArenaTeam*` does) and queues the scoped command;
  an empty scope or a missing/empty name drops the verb. A focused test covers index resolution,
  scope carry, the out-of-range 0 id and the empty-name drop.
- `crates/benilla-app/src/net.rs`, `net/io.rs`, `wrath.rs`,
  `ui_script/wrath_rune_calendar_feed.rs`: the `ClientCommand` variants, the io dispatch arm,
  the scope-checked tap arm (opcode + writer), and the scoped-command drain.

## What this does not prove

- No Cargo build/test run (queue rule: source only). `rustfmt --edition 2021` passed on every
  touched file; compilation and the focused tests are CI's job on the final push.
- Wire layouts follow the pinned AzerothCore handlers (`ArenaTeamHandler.cpp`) and the 12340
  reference (`GameUI_Scripts.cpp`, `Player_C.cpp`); they are not receiver-verified.
- Live server acceptance of these verbs, and the inbound `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/
  `_COMMAND_RESULT` owners, are separate slices.
