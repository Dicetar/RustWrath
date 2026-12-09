# Queue 6 — DeepSeek (OpenCode) summary: ticket 18 stock replacement inventory

Two PARTIAL rows of ticket 18's arena-team surface advanced at source, one branch each (the owner
said "up to four"; these two were the highest-value remaining source gaps). Source-only; no Cargo,
client, server or database command was run. `rustfmt --edition 2021` passed on every touched file;
no CI run was dispatched or watched — the integrator reads it.

## Branches

| Branch | Row | Change | State |
|---|---|---|---|
| `fix/18-arena-team-outbound-verbs` | D15 — arena team outbound | The outbound verb chain is wired: `CMSG_ARENA_TEAM_ROSTER/INVITE/ACCEPT/DECLINE/LEAVE/REMOVE/DISBAND/LEADER` writers, `ClientCommand`/`WrathScopedCommand` variants, and the stock `ArenaTeamRoster`/`ArenaTeamLeave`/`ArenaTeamDisband`/`ArenaTeamInviteByName`/`ArenaTeamUninviteByName`/`ArenaTeamSetLeaderByName`/`AcceptArenaTeam`/`DeclineArenaTeam` natives. Focused wire-layout and scoped-command tests. | pushed |
| `fix/18-arena-team-inbound-notices` | D15 — arena team inbound | `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` are owned instead of decoded-and-dropped: projected as `ARENA_TEAM_INVITE_REQUEST` (inviter, team), `ARENA_TEAM_ROSTER_UPDATE` (membership event), and `ARENA_TEAM_COMMAND_RESULT` (action, team, player, error). Focused state and projection tests. | pushed |

Each branch carries its own ticket status line, D15-row update, and a handoff note under
`.scratch/project-b/handoffs/`.

Base for both code branches: `origin/main` at `04876b443`. `origin/main` has since advanced
(`037093069` at the time this summary was cut); the integrator merges each branch against the
current tip.

## What was chosen and why

Queue 5 (the previous run) closed C09, C03 and D15 at source and its own summary named the exact
remainder: the arena-team outbound verbs and the inbound `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/
`_COMMAND_RESULT` owners. Those are the two highest-value source gaps left in the ticket-18
inventory — the rest of the fixed 32-row ledger is gated on owner runs or two-client receiver
checks, and the first-loop ledger's other named source gaps (initial cooldowns, item mutation tap
arms, movement flags) were already closed on `origin/main`. So this queue took the arena-team
remainder as two slices, one branch each.

## What is left (not this queue)

- **Calendar event detail and alerts (D14).** `WrathGameplayEvent::CalendarSendEvent` and the
  calendar invite/alert variants are still decoded-but-dropped in the `wrath.rs` "no app owner"
  arm; the calendar date/pending-invite natives already work. This is the next distinct source gap.
- **Arena-team error-text rendering.** The stock command-result/event strings
  (`ERR_ARENA_TEAM_*`, `ERR_INVITED_TO_GUILD_SSS`) are not in the local message catalog; the
  inbound notices fire with raw fields, so the chat-line text is a follow-up.
- **Live `PVPFrame` acceptance** of the invite popup, roster refresh and the outbound verbs stays
  with the owner (the rows remain PARTIAL until owner-visible or receiver evidence is recorded).

## Disjointness

Neither branch touches ClaudeJr's ticket 12/26 set. Both branches edit ticket 18's D15 row: the
outbound branch rewrites the row's missing-piece cell, the inbound branch appends to the evidence
cell and adds its own dated status line. When both land, the integrator keeps both status lines and
lets the missing-piece cell read "live `PVPFrame` behavior remains owner-run" (the inbound clause
is now done at source). No other file overlaps between the two branches except the ticket.

## Integration note (one shared code file)

Both branches edit `crates/benilla-ui/src/script/wrath_arena_team.rs` and conflict where each adds a
test at the end of the module. The inbound branch also widens the projection method from
`set_wrath_arena_teams(slots, revision, roster_revision) -> (bool, bool)` to
`set_wrath_arena_teams(slots, revision, roster_revision, notice, notice_revision) -> (bool, bool, bool)`.
Merge the inbound branch after the outbound branch and, in the outbound test
`outbound_verbs_resolve_the_index_and_queue_scoped_commands`, change the two calls to the new shape:

- `s.set_wrath_arena_teams([Some(team), None, None], 1, 1)` ->
  `s.set_wrath_arena_teams([Some(team), None, None], 1, 1, None, 0)` and `(true, true)` -> `(true, true, false)`.

No other source file is shared between the two branches.
