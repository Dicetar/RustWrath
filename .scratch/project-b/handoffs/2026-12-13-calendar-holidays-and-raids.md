# Calendar: holidays, raid lockouts and raid resets

Status: on main as c1966d43f; nothing checked in game
Verification: CI run 49165566318 (a7969d213) passed, with the eight new tests; clippy and binary tests not run
Owner: Claude (calendar editing session), 2026-12-13
Branch: feat/calendar-edit
Issue: none (left over from 2026-12-13-calendar-event-editing.md)
Next: play the paths under "Try in game"
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a

## What was added

- `benilla-formats/src/holidays.rs` reads Holidays, HolidayNames, HolidayDescriptions and the
  difficulty names of MapDifficulty from the install, with the first calendar reply.
- `benilla-app/src/wrath_calendar_days.rs` (run from `live_pass::feed_pass`) hands each reply's
  holidays, lockouts and resets to the VM. A holiday the server sends replaces the table's row but
  keeps its name and description.
- `benilla-ui/src/script/wrath_calendar_days.rs` places them on the days of the three months the
  grid reaches, and owns CalendarGetDayEventSequenceInfo, CalendarGetHolidayInfo and
  CalendarGetRaidInfo. `day_rows` is now the one list of a day's rows, events included, in the
  reference's order: waiting invites, events, holidays by priority, raids.
- The five filter CVars of the calendar's menu are registered with their stock defaults. Resets and
  battleground holidays start hidden, as in the reference.

## Patching

It patches live and needs a `/reload`, for the natives and the filter CVars. No held layout changed.

## Not done, or different from the reference

- `SMSG_CALENDAR_RAID_LOCKOUT_ADDED`, `_REMOVED` and `_UPDATED` are not read. A lockout won while
  the calendar is open shows the next time it is opened, because every opening asks again.
- A raid row is found again by its difficulty too; the reference takes the first of the same map.
- A holiday that began before the months shown opens on its first day shown; the reference finds
  no row and opens an empty window.
- The client has no region setting; holidays are shown as in the US region (it matters only for
  Fireworks Spectacular). Realm time zones are not applied to holiday times.

## Try in game

After patching, `/reload`.

- November and December: Pilgrim's Bounty, Feast of Winter Veil with the picture over its days
- January: the end of Winter Veil; click a holiday for its description
- a raid lockout: its day, time and difficulty; click it
- the Filters menu: battlegrounds, resets, weekly holidays, Darkmoon Faire, lockouts
