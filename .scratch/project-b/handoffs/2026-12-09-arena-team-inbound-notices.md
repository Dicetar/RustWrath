# Arena-team inbound notices (ticket 18, D15 area)

Status: ready to merge
Owner: OpenCode / DeepSeek (queue 6)
Branch: fix/18-arena-team-inbound-notices
Issue: 18
Next: Integrator lands it; the error-text rendering (GlobalStrings templates) and the live
`PVPFrame` checks stay with later slices / the owner.

## What changed

- `crates/benilla-app/src/wrath_arena_team.rs`: `ArenaTeamPacket` gains `Invite`/`Event`/
  `CommandResult`; `WrathArenaTeams` gains a `notice` + `notice_revision` pair that records
  the latest transient notice (invite, broadcast event, command result), with focused tests.
- `crates/benilla-app/src/wrath.rs`: `WrathGameplayEvent::ArenaTeamInvite/Event/CommandResult`
  now route into `WrathFeedEvent::ArenaTeam` instead of being decoded-and-dropped.
- `crates/benilla-app/src/ui_script/wrath_arena_team_feed.rs`: projects the notice once per
  revision — `ARENA_TEAM_INVITE_REQUEST` (inviter, team), `ARENA_TEAM_ROSTER_UPDATE` for a
  membership event, and `ARENA_TEAM_COMMAND_RESULT` (action, team, player, error).
- `crates/benilla-ui/src/script/wrath_arena_team.rs` + `mod.rs`: `WrathArenaTeamNotice`
  (re-exported) and the extended `set_wrath_arena_teams` that diffs the notice revision, with tests.

## What this does not prove

- No Cargo build/test run (queue rule: source only). `rustfmt --edition 2021` passed on every
  touched file; compilation and the focused tests are CI's job on the final push.
- The stock command-result/event error strings (`ERR_ARENA_TEAM_*`, `ERR_INVITED_TO_GUILD_SSS`)
  are not in the local message catalog yet; the events fire with the raw fields and the text
  rendering is a follow-up.
- Live `PVPFrame` acceptance of the invite popup and roster refresh remains owner-run.

## Merge note

Both this branch and `fix/18-arena-team-outbound-verbs` edit ticket 18's D15 row. This branch
appends to the row's evidence cell and adds its own dated status line; the integrator keeps both
status lines and drops the "inbound ... remain owner-run" clause from the missing-piece cell once
both land.
