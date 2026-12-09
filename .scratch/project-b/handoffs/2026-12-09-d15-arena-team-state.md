# D15 — `GetArenaTeam` reads real arena-team state

Ticket 18 slice (D15). Source-only; no Cargo, client, server or DB command was run.

## Change

The remaining named stub from the 2026-12-07 re-check is retired at source. `GetArenaTeam` now
returns the reference's 22-value tuple from real state instead of the fixed `(nil, 0 x 21)`
empty shape, backed by the already-decoded arena-team readers
(`benilla-protocol-wrath/src/gameplay/arena_team.rs`).

- `crates/benilla-app/src/wrath_arena_team.rs` (new): `WrathArenaTeams` state owner for the
  three bracket slots (2v2/3v3/5v5) plus `ArenaTeamPacket::{Query,Stats,Roster}`. The query
  reply keys the slot by `team_type`, stats/roster update by `team_id`; a stats-before-query
  ordering is a no-op (the live run observes the order).
- `crates/benilla-app/src/wrath.rs`: `WrathFeedEvent::ArenaTeam`, the three
  `WrathGameplayEvent::ArenaTeam*` conversions, the apply arm, the
  `WrathWorldView::arena_teams` field, and the scope-clear leg.
- `crates/benilla-app/src/ui_script/wrath_arena_team_feed.rs` (new): projects the slots and
  fires `ARENA_TEAM_UPDATE`/`ARENA_TEAM_ROSTER_UPDATE` on revision changes.
- `crates/benilla-ui/src/script/wrath_arena_team.rs` (new): `GetArenaTeam`,
  `GetNumArenaTeamMembers`, `GetArenaTeamRosterInfo`,
  `Get/SetArenaTeamRosterShowOffline`, `Get/SetArenaTeamRosterSelection`,
  `IsArenaTeamCaptain`, plus `WrathArenaTeamsUiState` on the model. The old `GetArenaTeam`
  stub in `wrath_natives.rs` is removed.

Focused tests: `wrath_arena_team.rs` (app) covers query/stats slot placement, the captain→rank 0
mapping, and scope clear; `wrath_arena_team.rs` (ui) covers the getters, offline filtering, the
captain check, and the reset.

## Not done / next

- Outbound arena-team verbs (`ArenaTeamRoster`, `ArenaTeamInviteByName`,
  `ArenaTeamUninviteByName`, `ArenaTeamSetLeaderByName`, `ArenaTeamLeave`,
  `ArenaTeamDisband`, `AcceptArenaTeam`, `DeclineArenaTeam`) need the outbound CMSG chain
  (`ClientCommand` variants + `CMSG_ARENA_TEAM_*` writers) and are a separate slice.
- `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` have no app owner yet.
- Live `PVPFrame` acceptance (the frame drawing the roster, the stats-before-query ordering) is
  owner-run.

## Handoff

- Exact identity: `feat/18-d15-arena-team-state`, one commit on top of `origin/main`.
- Changed paths: `crates/benilla-app/src/wrath_arena_team.rs` (new),
  `crates/benilla-app/src/ui_script/wrath_arena_team_feed.rs` (new),
  `crates/benilla-app/src/{lib.rs,wrath.rs,ui_script/mod.rs}`,
  `crates/benilla-ui/src/script/wrath_arena_team.rs` (new),
  `crates/benilla-ui/src/script/{mod.rs,model.rs,wrath_natives.rs}`,
  `.scratch/project-b/issues/18-stock-replacement-inventory.md` (status + D15 row),
  `.scratch/project-b/handoffs/2026-12-09-d15-arena-team-state.md`.
