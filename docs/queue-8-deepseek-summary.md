# Queue 8 - DeepSeek (OpenCode) summary

Repo: `D:/Projects/wow/client`. Source-only run: no Cargo, client, server or database command was
run; `rustfmt --edition 2021` passed on every touched Rust file. Branches are cut from
`origin/main` at `bc0a1ccd5`, each merged `origin/main` once (`7aeb6f2cb`) and pushed once; the
integrator lands them. No subagent was needed.

## Branches

| Branch | Item | State |
|---|---|---|
| `fix/18-arena-team-command-result` | Ticket 18 D15 - arena-team command-result/event error texts | pushed |
| `fix/18-d14-calendar-month-grid` | Ticket 18 D14 - calendar month grid and open/RSVP/signup sends | pushed |
| `docs/queue-8-deepseek-summary` | Ticket ledger, handoffs, this summary | pushed |

## Arena-team error texts (D15)

`SMSG_ARENA_TEAM_COMMAND_RESULT` and `SMSG_ARENA_TEAM_EVENT` now show the stock
`ERR_ARENA_TEAM_*` lines the 3.3.5 client shows, mapped from the reference's own switches
(`Player_C.cpp` `0x006CCB20`/`0x006CC980`): success actions 0/1/3/14, error codes 1..=30 with
error 8's action-3 split, event 3's self/other join split, the 4..=8 families, and the unknown-event
`ERR_GUILD_INTERNAL` default. `app/wrath_arena_team.rs` owns the mapping, `app/wrath.rs` queues the
line into `UiErrorKeys` under the world-scope guard, and `ui/messages/wrath.rs` carries the
Wrath-only message rows (ids from `Types.h`, surface/sound from `GameUI.cpp`) beside - not inside -
the generated 1.12 catalog. The non-stock `ARENA_TEAM_COMMAND_RESULT` Lua event is removed; the
invite and roster signals stay.

Handoff: `.scratch/project-b/handoffs/2026-12-10-arena-team-error-texts.md`.

## Calendar month grid and outbound sends (D14)

The VM now keeps the `SMSG_CALENDAR_SEND_CALENDAR` event and invite rows, the grid's absolute
month and the opened row. `ui/wrath_natives.rs` implements `CalendarGetMonth`,
`CalendarGetAbsMonth`, `CalendarSetMonth`, `CalendarSetAbsMonth`, `CalendarGetMonthNames`,
`CalendarGetWeekdayNames`, `CalendarGetNumDayEvents`, `CalendarGetDayEvent`,
`CalendarGetDayEventSequenceInfo`, `CalendarGetFirstPendingInvite`, `CalendarGetEventIndex`,
`CalendarOpenEvent`, `CalendarCloseEvent`, `CalendarEventSetStatus` and
`CalendarEventSignUp`, with the reference's month clamping and the snapshot parser's day
admission rule. The feed projects the rows once per calendar revision (creator names through the
held `NameCache`) and drains `WrathScopedCommand::Calendar` into scoped
`CMSG_CALENDAR_GET_EVENT` (new `0x42A` writer), `CMSG_CALENDAR_EVENT_RSVP` and
`CMSG_CALENDAR_EVENT_SIGNUP` commands.

Handoff: `.scratch/project-b/handoffs/2026-12-10-d14-calendar-month-grid.md`.

## What is left

- Live `PVPFrame` acceptance of the arena-team lines (owner-run).
- Live `CalendarFrame` acceptance of the month grid and the three sends (owner-run).
- Calendar grid rows for multi-day sequences, holiday recurrence and raid resets; the texture
  and difficulty columns.
- The event-editor natives and their draft state: `CalendarAddEvent`, `CalendarUpdateEvent`,
  `CalendarRemoveEvent`, `CalendarEventInvite`, `CalendarEventRemoveInvite`,
  `CalendarEventSetModerator`, `CalendarEventClearModerator`, and the title/date/time setters.
- D14's rune and vehicle live checks.
