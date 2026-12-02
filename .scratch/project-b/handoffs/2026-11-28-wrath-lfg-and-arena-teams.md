# Handoff: Wrath 3.3.5a Extended Dungeon Finder (LFD) & Arena Teams

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

- **Date**: 2026-11-28
- **Status**: SOURCE-OBSERVED ONLY (no `cargo`/`rustc` or live AzerothCore run executed in this environment; all changes statically audited for enum exhaustiveness, types, and borrows)
- **Disjointness**: Untouched `caludeJr` crate-splitting targets (`addon_harness`, `ui_tooltip`, `sound`, leaf UI panel extractions)

## Scope Delivered

### Slice 3 — Complete Wrath 3.3.5a Dungeon Finder (LFD) Wire + State + UI
1. **Protocol (`benilla-protocol-wrath`)**:
   - `crates/benilla-protocol-wrath/src/opcode.rs`: `SMSG_LFG_TELEPORT_DENIED` (`0x200`), `SMSG_LFG_ROLE_CHECK_UPDATE` (`0x363`), `CMSG_LFG_SET_BOOT_VOTE` (`0x36C`), `SMSG_LFG_BOOT_PROPOSAL_UPDATE` (`0x36D`), `CMSG_LFG_GET_PLAYER_INFO` (`0x36E`), `SMSG_LFG_PLAYER_INFO` (`0x36F`), `CMSG_LFG_TELEPORT` (`0x370`).
   - `crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs`: encoders (`encode_lfg_get_player_info`, `encode_lfg_set_boot_vote`, `encode_lfg_teleport`), bounded decoders (`read_lfg_role_check_update`, `read_lfg_boot_proposal_update`, `read_lfg_player_info`, `read_lfg_teleport_denied`), structs, and round-trip unit tests.
   - `crates/benilla-protocol-wrath/src/gameplay.rs`: `DecoderFamily::WrathSystems` routing and `ServerEvent::{LfgRoleCheckUpdate, LfgBootProposalUpdate, LfgPlayerInfo, LfgTeleportDenied}`.
2. **UI VM (`benilla-ui`)**:
   - `crates/benilla-ui/src/script/model.rs` & `mod.rs`: `WrathLfgRoleCheckMemberState`, `WrathLfgRoleCheckState`, `WrathLfgBootProposalState`, `WrathLfgRewardItemState`, `WrathLfgRandomDungeonState`, extended `WrathLfgState`, and scoped commands `LfgGetPlayerInfo`, `LfgSetBootVote`, `LfgTeleport`.
   - `crates/benilla-ui/src/script/wrath_natives.rs`: replaced stubs (`GetLFGRoleUpdate`, `RequestLFDPlayerLockInfo`, `GetNumRandomDungeons`) and added `GetLFGRoleUpdateSlot`, `GetLFGRoleUpdateMember`, `CompleteLFGRoleCheck`, `GetLFGBootProposal`, `SetLFGBootVote`, `LFGTeleport`, `GetLFGRandomDungeonInfo`, `GetLFGDungeonRewards`, `GetLFGDungeonRewardInfo`, `GetLFDChoiceLockedState`, setters, and unit tests.
3. **App (`benilla-app`)**:
   - `crates/benilla-app/src/net.rs` & `net/io.rs`: `ClientCommand::{LfgGetPlayerInfo, LfgSetBootVote, LfgTeleport}`.
   - `crates/benilla-app/src/wrath.rs`: `WrathFeedEvent`, `WrathWorldView` state + reset, recv dispatch, `apply_wrath_feed`, and `wrath_tap_commands` encoders.
   - `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: projections + events (`LFG_ROLE_CHECK_SHOW`/`UPDATE`/`HIDE`, `LFG_BOOT_PROPOSAL_UPDATE`, `LFG_UPDATE_RANDOM_INFO`, `LFG_LOCK_INFO_RECEIVED`), victim name resolution via `GroupState`/`NameCache`, and scoped command drains.

### Slice 4 — Complete Wrath 3.3.5a Arena Teams Wire + State + UI
1. **Protocol (`benilla-protocol-wrath`)**:
   - `crates/benilla-protocol-wrath/src/opcode.rs`: all 15 Arena Team opcodes (`0x349`, `0x34B`–`0x357`, `0x35B`).
   - `crates/benilla-protocol-wrath/src/gameplay/arena_team.rs` (new): all 9 client encoders, all 6 bounded server decoders, wire structs, and unit tests.
   - `crates/benilla-protocol-wrath/src/gameplay.rs`: `pub mod arena_team`, `DecoderFamily::WrathSystems`, `ServerEvent::ArenaTeam*` variants, and dispatch test.
2. **UI VM (`benilla-ui`)**:
   - `crates/benilla-ui/src/script/wrath_arena_team.rs` (new): `WrathArenaTeamMemberView`, `WrathArenaTeamView`, `WrathArenaTeamsUiState`, 16 Lua natives (`GetArenaTeam` preserving exact 22-value empty shape and `Usage: GetArenaTeam(team)` error, `GetNumArenaTeamMembers`, `GetArenaTeamRosterInfo`, `GetArenaTeamRosterShowOffline`, `SetArenaTeamRosterShowOffline`, `GetArenaTeamRosterSelection`, `SetArenaTeamRosterSelection`, `ArenaTeamRoster`, `ArenaTeamInviteByName`, `ArenaTeamLeave`, `ArenaTeamUninviteByName`, `ArenaTeamSetLeaderByName`, `ArenaTeamDisband`, `AcceptArenaTeam`, `DeclineArenaTeam`, `IsArenaTeamCaptain`), setters, and unit tests.
   - `crates/benilla-ui/src/script/model.rs`, `mod.rs`, `wrath_natives.rs`: `wrath_arena_teams` field, 9 `WrathScopedCommand::ArenaTeam*` variants, `clear_wrath_scoped_ui()` reset, and replacing the old `GetArenaTeam` stub with `super::wrath_arena_team::install(lua)?`.
3. **App (`benilla-app`)**:
   - `crates/benilla-app/src/net.rs` & `net/io.rs`: all 9 `ClientCommand::ArenaTeam*` variants.
   - `crates/benilla-app/src/wrath.rs`: `WrathArenaTeamRecord`, `WrathArenaTeamsState` (`2v2`/`3v3`/`5v5` bracket merging + disband clearing), `WrathFeedEvent::ArenaTeam*`, recv dispatch, `apply_wrath_feed`, `wrath_tap_commands` encoders, and `wrath_arena_team_feed::feed` registration in `WrathPlugin`.
   - `crates/benilla-app/src/ui_script/wrath_arena_team_feed.rs` (new): read-only projector firing `ARENA_TEAM_UPDATE`, `ARENA_TEAM_ROSTER_UPDATE`, and `ARENA_TEAM_INVITE_REQUEST`, plus Bevy `World::new()` + `run_system_once` unit test.
   - `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: single-owner drain of `WrathScopedCommand::ArenaTeam*` into `ClientCommand::ArenaTeam*`.

## Workstation Verification Commands (Not Yet Run)
```powershell
cargo test -p benilla-protocol-wrath arena_team
cargo test -p benilla-protocol-wrath lfg_role_check_boot_player_info_and_teleport_denied_round_trip
cargo test -p benilla-protocol-wrath lfg_extended_and_arena_team_opcodes_dispatch_to_wrath_systems
cargo test -p benilla-ui arena_team_getters_roster_filtering_captain_and_scoped_commands
cargo test -p benilla-ui wrath_lfg_role_check_boot_proposal_player_info_and_teleport_natives
cargo test -p benilla-app arena_team_feed_projects_teams_roster_and_invite_events
```
