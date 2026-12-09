# Calendar event detail and alerts (ticket 18, D14)

Status: ready to merge
Owner: OpenCode / DeepSeek (queue 7)
Branch: `fix/18-d14-calendar-event-detail`
Issue: 18
Next: Integrator lands it; live `CalendarFrame` checks stay with the owner.

## What changed

- `crates/benilla-app/src/wrath.rs`: `WrathCalendarDetail` owns the ten calendar detail/alert
  messages that were decoded and dropped (`SMSG_CALENDAR_SEND_EVENT`, `_EVENT_INVITE`,
  `_EVENT_INVITE_REMOVED`, `_EVENT_STATUS`, `_EVENT_INVITE_ALERT`,
  `_EVENT_INVITE_REMOVED_ALERT`, `_EVENT_REMOVED_ALERT`, `_EVENT_UPDATED_ALERT`,
  `_EVENT_MODERATOR_STATUS_ALERT`, `_SEND_NUM_PENDING`). It keeps the open event's detail,
  applies the invite/status/moderator/removed/updated messages that name it, keeps the pending
  count, and queues one bounded notice per message (32 rows; the serial never rewinds across a
  scope clear; overflow is recorded). The packet loop routes them as
  `WrathFeedEvent::CalendarUpdate` instead of falling through unowned, and
  `clear_rune_calendar` clears the detail.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: projects the detail into the
  VM with creator/invitee names resolved through the same held `NameCache` reads the stock
  natives use, forwards `SMSG_CALENDAR_SEND_NUM_PENDING`, and fires one stock signal set per
  undrained notice: `CALENDAR_OPEN_EVENT`/`CALENDAR_NEW_EVENT` + `CALENDAR_UPDATE_EVENT_LIST`,
  `CALENDAR_UPDATE_INVITE_LIST`, `CALENDAR_UPDATE_EVENT_LIST` +
  `CALENDAR_UPDATE_PENDING_INVITES`, `CALENDAR_UPDATE_EVENT`, `CALENDAR_CLOSE_EVENT`.
- `crates/benilla-ui/src/script/model.rs` + `mod.rs`: `CalendarEventState`/`CalendarInviteeState`
  storage on the model, plus `calendar_pending`.
- `crates/benilla-ui/src/script/wrath_natives.rs`: `CalendarGetEventInfo` (the reference's
  25-value shape), `CalendarEventGetNumInvites`, `CalendarEventGetInvite` (9 values),
  `CalendarEventGetInviteResponseTime` (6 values), and `CalendarGetNumPendingInvites` now
  prefers the pending packet over the snapshot count. `wow_time_fields` is shared with
  `CalendarGetDate`. Scope changes clear the detail.

## What this does not prove

- No Cargo build/test run (queue rule: source only). `rustfmt --edition 2021` passed on every
  touched file; compilation and the focused tests are CI's job on the final push.
- No client, server or database run: live calendar behavior, the alarm timer
  (`CALENDAR_EVENT_ALARM`), the month-grid natives (`CalendarGetMonth`, `CalendarGetDayEvent`,
  `CalendarOpenEvent`, ...) and outbound calendar actions beyond `OpenCalendar()` remain open.
- Creator/invitee class names are empty: the wire carries no class and the name cache answers
  only names.
- The invite "pending" flag in `CalendarGetEventInfo` is the local invite's status == 0, not the
  stock pending-invite list; pending-list ownership is a follow-up.

## Verification

- `rustfmt --edition 2021` on the five touched files (pass).
- Focused tests added at source (not run):
  `wrath::tests::calendar_detail_owns_the_open_event_and_its_notices`,
  `wrath::tests::calendar_notice_queue_is_bounded`,
  `ui_script::wrath_rune_calendar_feed::tests::calendar_detail_projects_and_signals_once_per_notice`,
  `script::wrath_natives::tests::wrath_calendar_event_natives_read_the_open_event`.
