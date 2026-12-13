# Calendar: create, edit, invite to and delete events

Status: done, landed on main as fd3692d86; nothing checked in game
Verification: CI 49160228851 (at 4526a9d82, which contains it): compiles; library tests pass; clippy not run
Owner: Claude (calendar editing session), 2026-12-13
Branch: feat/calendar-edit, landed on main
Issue: none (the calendar group of 2026-12-13-missing-stock-natives.md)
Next: play the paths under "Try in game"
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a

## What was added

`crates/benilla-ui/src/script/wrath_calendar.rs` owns the event the stock windows show or edit:
every native of the calendar group (61 names) and the few beside them that stock files do not call,
the packets they send, and what the server's calendar messages do to the event and the month grid.
`wrath_natives.rs` keeps the month grid's own reads.

The app no longer copies an open event into the VM. It hands each server message over once, in
order, as a `CalendarNotice`, so an edit in progress is not overwritten. It also looks up the names
of players the calendar shows. Three replies are newly read: `SMSG_CALENDAR_FILTER_GUILD`,
`SMSG_CALENDAR_ARENA_TEAM` and `SMSG_CALENDAR_CLEAR_PENDING_ACTION`. A refusal
(`SMSG_CALENDAR_COMMAND_RESULT`) now reaches the calendar's error line.

## Patching

It patches live and needs a `/reload`, as natives register when the VM is made. Held layouts are
unchanged: `WrathCalendarDetail::event` and `event_revision`, `CalendarState::selected`,
`CalendarEventState::revision` and one `Local` of the feed are unused and only keep their place.
Remove them with any change that needs a restart.

## Not done, or different from the reference

- Holiday, raid lockout and raid reset rows are still not on the grid, so CalendarGetHolidayInfo
  and CalendarGetRaidInfo answer as the reference does for a row that is not one.
- The selected invite is remembered by player, not invite id: an unsaved event's ids are all 0.
- An event's window opens before its invitees' names are known; the list is redrawn as they come.
- An invite to the grid is not filtered by the ignore list.
- A refusal code the reference has no line for still ends the waiting state.

## Try in game

After patching, `/reload`.

- Right-click a day, Create Event: title, type, picture, time, invite a name, Create
- open it again, change the title and Update; set a player's status, make them a moderator
- right-click the event: Copy, then Paste on another day; Delete
- with a second character: accept, tentative and decline from the window and from the menu
- a guild event and a guild announcement; the Mass Invite window
