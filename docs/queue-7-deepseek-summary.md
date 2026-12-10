# Queue 7 - DeepSeek (OpenCode) summary

Repo: `D:/Projects/wow/client`. Source-only run: no Cargo, client, server or database command
was run; `rustfmt --edition 2021` passed on every touched Rust file. Branches are cut from
`origin/main`; each is pushed once and the integrator lands it.

## Branches

| Branch | Item | State |
|---|---|---|
| `fix/18-d14-calendar-event-detail` | Ticket 18 row D14 - calendar event detail and alerts | pushed |
| - | `ERR_ARENA_TEAM_*` error-text catalog entries | deferred: needs `wrath_arena_team.rs` |

## Ticket 18 D14 - calendar event detail and alerts

The ten decoded-but-dropped calendar messages now have an app owner: `WrathCalendarDetail` in
`crates/benilla-app/src/wrath.rs` keeps the open event's `SMSG_CALENDAR_SEND_EVENT` detail,
applies the invite/status/moderator/removed/updated messages that name it, keeps
`SMSG_CALENDAR_SEND_NUM_PENDING`, and queues one bounded notice per message. The calendar feed
projects the detail into the VM (names through the held name cache) and fires the stock
`CALENDAR_*` signals per notice; `wrath_natives.rs` gains `CalendarGetEventInfo`,
`CalendarEventGetNumInvites`, `CalendarEventGetInvite` and `CalendarEventGetInviteResponseTime`,
and `CalendarGetNumPendingInvites` prefers the pending packet.

The D14 ledger row is updated and stays PARTIAL: the calendar month grid, outbound calendar
actions and the live calendar/rune/vehicle checks remain open (the last is owner-run).
Handoff: `.scratch/project-b/handoffs/2026-12-09-d14-calendar-event-detail.md`.

## ERR_ARENA_TEAM_* catalog entries - deferred

The item was conditional on not needing
`crates/benilla-ui/src/script/wrath_arena_team.rs`. That file now owns the arena-team UI state
and natives on `origin/main`, and nothing renders the command-result/event error text yet, so
the catalog rows would have no consumer and the change would need the forbidden file. Deferred
to the arena-team renderer slice.
Handoff: `.scratch/project-b/handoffs/2026-12-09-err-arena-team-catalog.md`.

## What is left

- Live calendar/rune/vehicle verification (owner-run).
- Calendar month-grid natives and outbound calendar actions.
- Arena-team error-text rendering, in `wrath_arena_team.rs`.
