# Queue 5 — DeepSeek (OpenCode) summary: ticket 18 stock replacement inventory

Three PARTIAL rows closed at source (one branch each), no owner run needed for the source part.
Source-only; no Cargo, client, server or DB command was run.

## Branches

| Branch | Row | Change | State |
|---|---|---|---|
| `fix/18-c09-aura-all-replacement` | first-loop C09 (aura state) | A full `SMSG_AURA_UPDATE_ALL` snapshot replaces the held set; durations presented; Wrath slots reach 128. Focused reducer test. | pushed (prior run) |
| `fix/18-c03-spell-targets` | first-loop C03 (spell targets) | Corpse masks (`TARGET_FLAG_CORPSE_ENEMY/ALLY`) resolve the one object guid as the unit instead of dropping it. Focused reader test. | pushed |
| `feat/18-d15-arena-team-state` | ledger D15 (`GetArenaTeam` stub) | `GetArenaTeam` + roster getters read real state projected from `SMSG_ARENA_TEAM_QUERY_RESPONSE`/`_ROSTER`/`_STATS`. App state owner + feed + UI natives, focused tests. | pushed |

Each branch carries its own ticket status line, ledger-row update, and a handoff note under
`.scratch/project-b/handoffs/`.

## What is left (not this queue)

- Outbound arena-team verbs (`ArenaTeamRoster`, `ArenaTeamInviteByName`, `ArenaTeamLeave`,
  `ArenaTeamDisband`, `AcceptArenaTeam`/decline, uninvite/set-leader) need the outbound CMSG
  chain (`ClientCommand` variants + `CMSG_ARENA_TEAM_*` writers) — a separate slice.
- `SMSG_ARENA_TEAM_INVITE`/`_EVENT`/`_COMMAND_RESULT` still have no app owner.
- All three rows remain PARTIAL until the named owner-runs (aura raid filtering, live target/cast,
  live `PVPFrame` roster) and the two-client/receiver checks are recorded; no row is claimed
  WORKING without owner-visible or receiver evidence.

## Disjointness

None of these files overlap the ClaudeJr ticket 12/26 set. C03 and D15 both touch the ticket's
F05/D15 rows respectively and add distinct status lines; the integrator keeps both notes when
merging (C09 also appended to F05 on its branch).
