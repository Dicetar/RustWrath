# Calendar month grid and open/RSVP/signup sends (ticket 18, D14)

Status: pushed
Owner: OpenCode / DeepSeek (queue 8)
Branch: `fix/18-d14-calendar-month-grid`
Issue: 18
Next: Integrator lands it; live `CalendarFrame` checks stay with the owner.

## What changed

- `crates/benilla-ui/src/script/model.rs`: `CalendarEventRow`, `CalendarInviteRow` and
  `CalendarSelection`; `CalendarState` now keeps the snapshot's event/invite rows, the grid's
  absolute month and the opened row (so it is no longer `Copy`). `WrathCalendarRequest` is the
  outbound payload, queued as `WrathScopedCommand::Calendar`.
- `crates/benilla-ui/src/script/wrath_natives.rs`: the grid natives read the snapshot rows:
  `CalendarGetMonth`, `CalendarGetAbsMonth`, `CalendarSetMonth`, `CalendarSetAbsMonth`,
  `CalendarGetMonthNames`, `CalendarGetWeekdayNames`, `CalendarGetNumDayEvents`,
  `CalendarGetDayEvent` (the 15-value shape), `CalendarGetDayEventSequenceInfo`,
  `CalendarGetFirstPendingInvite`, `CalendarGetEventIndex`, `CalendarOpenEvent`,
  `CalendarCloseEvent`, plus the outbound `CalendarEventSetStatus` and
  `CalendarEventSignUp`. Date helpers mirror `CGCalendar::GetMonth`/`ClampAbsMonthDay`/
  `GetDaysInMonth`; the day list mirrors the `SMSG_CALENDAR_SEND_CALENDAR` parser's admission
  rule (invite row or public/raid type) and start-time sort. `set_calendar` keeps the rows of an
  unchanged revision and preserves the grid scroll/selection across a new snapshot.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: projects the event/invite
  rows once per `calendar_revision` (creator names through the held `NameCache`) and drains
  `WrathScopedCommand::Calendar` into the matching `ClientCommand`.
- `crates/benilla-protocol-wrath`: `CMSG_CALENDAR_GET_EVENT` (0x42A) and
  `encode_calendar_get_event`; the existing RSVP/SIGNUP writers are reused.
- `crates/benilla-app/src/net.rs`, `net/io.rs`, `wrath.rs`: the three scoped commands,
  refused by the Wrath tap outside the active session/world generation.

## Evidence

- `rustfmt --edition 2021` on the nine touched files (pass).
- No Cargo, client, server or database command was run; compilation and tests are CI's job on
  the branch's one push.
- Focused test added at source: `script::wrath_natives::tests::
  wrath_calendar_month_grid_reads_the_snapshot_and_queues_outbound` (month shape, sorted day
  rows, pending index, selection, abs-month clamp, month scroll, names, and the three sends).

## What this does not prove

- Live `CalendarFrame` behavior remains owner-run.
- The grid places a snapshot event on its start day only: multi-day sequences, holiday
  recurrence and raid-reset rows from `CGCalendar::CalculateEvents` are not recreated, and
  texture/difficulty columns read empty because those DBC tables have no VM owner.
- The event editor natives (`CalendarAddEvent`, `CalendarUpdateEvent`, `CalendarRemoveEvent`,
  `CalendarEventInvite`, `CalendarEventRemoveInvite`, `CalendarEventSetModerator`,
  `CalendarEventClearModerator`) and their draft setters remain open.
