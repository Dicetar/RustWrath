//! Creating, editing, inviting to, answering and deleting 3.3.5a calendar events
//! (`crate::script::wrath_calendar`).

use super::common::wrath_script;
use crate::script::model::{
    CalendarEventRow, CalendarEventState, CalendarInviteRow, CalendarInviteeState,
    WrathCalendarRequest, WrathScopedCommand,
};
use crate::script::{CalendarNotice, GuildState, ScriptValue, UiScript, UnitState, WrathPacket};

const ME: u64 = 0x10;
const MATE: u64 = 0x20;
/// Friday 2026-11-06 14:30.
const NOW: u32 = 0x1AA1_6B9E;
/// Friday 2026-11-20 19:30.
const LATER: u32 = 30 | (19 << 6) | (5 << 11) | (19 << 14) | (10 << 20) | (26 << 24);

/// A player in the world on [`NOW`], with the calendar's errors and list signals kept in `LOG`.
fn calendar() -> UiScript {
    let mut s = wrath_script();
    s.set_unit(
        "player",
        Some(UnitState {
            exists: true,
            has_object: true,
            guid: ME,
            name: Some("Firna".into()),
            level: 80,
            ..Default::default()
        }),
    );
    s.set_wrath_scope(7, 9);
    s.set_calendar(1_700_000_000, NOW, 0, 1);
    s.run(
        r#"LOG = {}
        local f = CreateFrame("Frame")
        f:RegisterEvent("CALENDAR_UPDATE_ERROR")
        f:RegisterEvent("CALENDAR_UPDATE_INVITE_LIST")
        f:SetScript("OnEvent", function(_, e, a)
            tinsert(LOG, e == "CALENDAR_UPDATE_ERROR" and a or e)
        end)"#,
    )
    .unwrap();
    s
}

/// The errors and list signals since the last look.
fn log(s: &mut UiScript) -> String {
    s.tick(0.0);
    s.eval("local l = table.concat(LOG, ';'); LOG = {}; return l")
        .unwrap()
}

fn packet(opcode: u16, parts: &[&[u8]]) -> WrathPacket {
    WrathPacket {
        opcode,
        payload: parts.concat(),
    }
}

fn invitee(guid: u64, name: &str, status: u8, rank: u8) -> CalendarInviteeState {
    CalendarInviteeState {
        guid,
        name: name.into(),
        level: 80,
        status,
        rank,
        invite_id: guid + 0x100,
        ..Default::default()
    }
}

/// The server opens event 5, created by `creator`: the player accepted, a mate has not answered.
fn open(s: &mut UiScript, creator: u64) {
    let rank = |guid| if guid == creator { 2 } else { 0 };
    s.calendar_notice(CalendarNotice::Event {
        kind: 0,
        creator,
        guild_id: 0,
        lockout: 0,
        event: Box::new(CalendarEventState {
            event_id: 5,
            title: "Onyxia".into(),
            max_invites: 100,
            dungeon_id: -1,
            flags: 0x1,
            time: LATER,
            invitees: vec![
                invitee(MATE, "Bram", 0, rank(MATE)),
                invitee(ME, "Firna", 1, rank(ME)),
            ],
            ..Default::default()
        }),
    });
}

/// Event 5 of `creator` on the grid, the player's answer still open.
fn on_grid(s: &mut UiScript, creator: u64) {
    s.set_calendar_rows(
        vec![CalendarEventRow {
            event_id: 5,
            title: "Onyxia".into(),
            event_type: 0,
            time: LATER,
            flags: 0x1,
            dungeon_id: -1,
            creator,
            creator_name: "Bram".into(),
        }],
        vec![CalendarInviteRow {
            event_id: 5,
            invite_id: 0x110,
            status: 0,
            rank: if creator == ME { 2 } else { 0 },
            invite_type: 0,
            inviter: creator,
        }],
    );
}

fn requests(s: &mut UiScript) -> Vec<WrathCalendarRequest> {
    s.take_wrath_scoped_commands()
        .into_iter()
        .map(|command| match command {
            WrathScopedCommand::Calendar { request, .. } => request,
            other => panic!("not a calendar command: {other:?}"),
        })
        .collect()
}

#[test]
fn a_new_event_is_filled_in_and_sent_once() {
    let mut s = calendar();
    s.run(
        "CalendarNewEvent() CalendarEventSetDate(11, 20, 2026) CalendarEventSetTime(19, 30)
         CalendarAddEvent()",
    )
    .unwrap();
    assert_eq!(
        log(&mut s),
        "CALENDAR_UPDATE_INVITE_LIST;CALENDAR_ERROR_NEEDS_TITLE"
    );
    assert!(s.take_wrath_packets().is_empty());

    s.run(
        "CalendarEventSetTitle('Raid') CalendarEventSetDescription('Cloaks')
         CalendarEventSetType(3) CalendarEventSetRepeatOption(2) CalendarEventSetLocked()
         CalendarAddEvent() CalendarAddEvent()",
    )
    .unwrap();
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x42D,
            &[
                b"Raid\0Cloaks\0",
                &[2, 1],
                &100u32.to_le_bytes(),
                &(-1i32).to_le_bytes(),
                &LATER.to_le_bytes(),
                &0u32.to_le_bytes(),
                &0x11u32.to_le_bytes(),
                &1u32.to_le_bytes(),
                &[0x01, 0x10, 3, 2],
            ]
        )],
        "one packet: the second call waits for the answer"
    );
    assert!(s.eval::<bool>("return CalendarIsActionPending()").unwrap());

    // The answer ends the wait; five seconds pass before another event may be made.
    s.calendar_notice(CalendarNotice::ClearPending);
    assert!(!s.eval::<bool>("return CalendarCanAddEvent()").unwrap());
    s.set_now(6.0);
    assert!(s.eval::<bool>("return CalendarCanAddEvent()").unwrap());
}

#[test]
fn an_event_is_not_made_in_the_past_or_out_of_the_world() {
    let mut s = calendar();
    s.run(
        "CalendarNewEvent() CalendarEventSetTitle('Raid') CalendarEventSetDate(11, 6, 2026)
         CalendarEventSetTime(9, 0) CalendarAddEvent() CalendarEventSetDate(2, 30, 2027)",
    )
    .unwrap();
    assert_eq!(
        log(&mut s),
        "CALENDAR_UPDATE_INVITE_LIST;CALENDAR_ERROR_EVENT_TIME_PASSED;CALENDAR_ERROR_INVALID_DATE"
    );
    s.clear_wrath_scoped_ui();
    s.run("CalendarAddEvent()").unwrap();
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn only_an_editor_changes_an_event_and_only_a_change_is_sent() {
    let mut s = calendar();
    open(&mut s, ME);
    s.run("CalendarUpdateEvent()").unwrap();
    assert!(s.take_wrath_packets().is_empty(), "nothing changed");

    s.run("CalendarEventSetTitle('Naxxramas')").unwrap();
    assert!(s
        .eval::<bool>("return CalendarEventCanEdit() and CalendarEventHaveSettingsChanged()")
        .unwrap());
    s.run("CalendarUpdateEvent()").unwrap();
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x42E,
            &[
                &5u64.to_le_bytes(),
                &(ME + 0x100).to_le_bytes(),
                b"Naxxramas\0\0",
                &[0, 0],
                &100u32.to_le_bytes(),
                &(-1i32).to_le_bytes(),
                &LATER.to_le_bytes(),
                &0u32.to_le_bytes(),
                &1u32.to_le_bytes(),
            ]
        )]
    );

    let mut s = calendar();
    open(&mut s, MATE);
    s.run("CalendarEventSetTitle('Mine') CalendarUpdateEvent()")
        .unwrap();
    assert_eq!(
        s.eval::<(String, bool)>("return (CalendarGetEventInfo()), CalendarEventCanEdit()")
            .unwrap(),
        ("Onyxia".into(), false)
    );
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn invites_go_out_by_name_and_come_back_as_rows() {
    let mut s = calendar();
    s.run("CalendarNewEvent() CalendarEventInvite('bRAM') CalendarEventInvite('Other')")
        .unwrap();
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x431,
            &[&[0; 8], &1u64.to_le_bytes(), b"Bram\0", &[1, 0]]
        )]
    );

    // The server found the player: a row, and the wait is over.
    let events = s.calendar_notice(CalendarNotice::Invite {
        event_id: 0,
        invitee: invitee(MATE, "", 0, 0),
        clear: true,
    });
    assert_eq!(
        events,
        [
            ("CALENDAR_UPDATE_INVITE_LIST", Vec::new()),
            ("CALENDAR_ACTION_PENDING", vec![ScriptValue::Bool(false)]),
        ]
    );
    assert_eq!(s.calendar_unnamed(), [ME, MATE]);
    s.name_calendar_players(vec![
        (ME, "Firna".into(), 5, true),
        (MATE, "Bram".into(), 1, false),
    ]);
    assert!(s.calendar_unnamed().is_empty());
    log(&mut s);

    // Already invited; the creator stays; the mate goes. A new event's list is the player's own.
    s.set_now(3.0);
    s.run("CalendarEventInvite('bram') CalendarEventRemoveInvite(1) CalendarEventRemoveInvite(2)")
        .unwrap();
    assert_eq!(
        log(&mut s),
        concat!(
            "CALENDAR_ERROR_ALREADY_INVITED_TO_EVENT_S;",
            "CALENDAR_ERROR_DELETE_CREATOR_FAILED;CALENDAR_UPDATE_INVITE_LIST"
        )
    );
    assert_eq!(
        s.eval::<(i64, String)>("return CalendarEventGetNumInvites(), (CalendarEventGetInvite(1))")
            .unwrap(),
        (1, "Firna".into())
    );
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn an_editor_sets_a_mates_status_and_rank_and_takes_the_invite_back() {
    let mut s = calendar();
    open(&mut s, ME);
    // By name Bram is first; by status the one who accepted was.
    s.run(
        "CalendarEventSortInvites('name', false) CalendarEventSetStatus(1, 4)
         CalendarEventSetModerator(1) CalendarEventRemoveInvite(1)",
    )
    .unwrap();
    let mate: &[u8] = &[0x01, 0x20];
    let event = 5u64.to_le_bytes();
    let invite = (MATE + 0x100).to_le_bytes();
    let editor = (ME + 0x100).to_le_bytes();
    assert_eq!(
        s.take_wrath_packets(),
        [
            packet(
                0x434,
                &[mate, &event, &invite, &editor, &3u32.to_le_bytes()]
            ),
            packet(
                0x435,
                &[mate, &event, &invite, &editor, &1u32.to_le_bytes()]
            ),
            packet(0x433, &[mate, &invite, &editor, &event]),
        ]
    );
}

#[test]
fn a_creator_deletes_the_event_and_the_servers_word_closes_it() {
    let mut s = calendar();
    on_grid(&mut s, ME);
    open(&mut s, ME);
    s.run("CalendarRemoveEvent()").unwrap();
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x42F,
            &[&5u64.to_le_bytes(), &(ME + 0x100).to_le_bytes(), &[0]]
        )]
    );
    let events = s.calendar_notice(CalendarNotice::Removed {
        event_id: 5,
        clear: true,
    });
    assert!(events
        .iter()
        .any(|(event, _)| *event == "CALENDAR_CLOSE_EVENT"));
    assert_eq!(
        s.eval::<(i64, bool, bool)>(
            "return CalendarGetNumDayEvents(0, 20), CalendarGetEventInfo() == nil,
                CalendarIsActionPending()"
        )
        .unwrap(),
        (0, true, false)
    );
}

#[test]
fn an_invited_player_answers_from_the_window_and_from_the_menu() {
    let mut s = calendar();
    on_grid(&mut s, MATE);
    s.run("CalendarContextSelectEvent(0, 20, 1)").unwrap();
    assert_eq!(
        s.eval::<(i64, bool)>(
            "return CalendarGetNumPendingInvites(), CalendarContextInviteIsPending()"
        )
        .unwrap(),
        (1, true)
    );
    let answer = |status| WrathCalendarRequest::Rsvp {
        event_id: 5,
        invite_id: 0x110,
        status,
    };
    s.run("CalendarContextInviteTentative()").unwrap();
    assert_eq!(requests(&mut s), [answer(8)]);
    s.calendar_notice(CalendarNotice::Status {
        event_id: 5,
        guid: ME,
        status: 8,
        status_time: NOW,
        clear: true,
    });
    assert_eq!(
        s.eval::<i64>("return CalendarGetNumPendingInvites()")
            .unwrap(),
        0
    );

    open(&mut s, MATE);
    s.run("CalendarEventAvailable() CalendarEventDecline()")
        .unwrap();
    assert_eq!(
        requests(&mut s),
        [answer(1)],
        "the second answer waits for the first"
    );
}

#[test]
fn an_event_is_copied_to_another_day_at_its_own_hour() {
    let mut s = calendar();
    on_grid(&mut s, ME);
    s.run("CalendarContextEventCopy(0, 20, 1) CalendarContextEventPaste(0, 21)")
        .unwrap();
    let next_day = LATER + (1 << 11) + (1 << 14);
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x430,
            &[
                &5u64.to_le_bytes(),
                &0x110u64.to_le_bytes(),
                &next_day.to_le_bytes()
            ]
        )]
    );

    let mut s = calendar();
    on_grid(&mut s, MATE);
    s.run("CalendarContextEventCopy(0, 20, 1)").unwrap();
    assert_eq!(log(&mut s), "CALENDAR_ERROR_PERMISSIONS");
    assert!(!s
        .eval::<bool>("return CalendarContextEventClipboard()")
        .unwrap());
}

#[test]
fn a_refusal_shows_its_line_and_ends_the_wait() {
    let mut s = calendar();
    s.run(
        "CALENDAR_ERROR_OTHER_INVITES_EXCEEDED = '%s has too many invites.'
         CalendarNewEvent() CalendarEventInvite('Bram')",
    )
    .unwrap();
    assert_eq!(
        s.calendar_notice(CalendarNotice::Refused {
            error: 4,
            param: Some("Bram".into()),
        }),
        [
            (
                "CALENDAR_UPDATE_ERROR",
                vec![ScriptValue::Str("Bram has too many invites.".into())]
            ),
            ("CALENDAR_ACTION_PENDING", vec![ScriptValue::Bool(false)]),
        ]
    );
    assert!(!s.eval::<bool>("return CalendarIsActionPending()").unwrap());
}

#[test]
fn a_guild_mass_invite_fills_a_new_events_list() {
    let mut s = calendar();
    s.run("CalendarNewEvent() CalendarMassInviteGuild(70, 80, 3)")
        .unwrap();
    assert!(s.take_wrath_packets().is_empty(), "not in a guild");
    s.set_guild(GuildState {
        in_guild: true,
        ..Default::default()
    });
    s.run("CalendarMassInviteGuild(70, 80, 3)").unwrap();
    assert_eq!(
        s.take_wrath_packets(),
        [packet(
            0x42B,
            &[
                &70u32.to_le_bytes(),
                &80u32.to_le_bytes(),
                &2u32.to_le_bytes()
            ]
        )]
    );
    s.calendar_notice(CalendarNotice::MassInvite(vec![(ME, 80), (MATE, 74)]));
    assert_eq!(
        s.eval::<i64>("return CalendarEventGetNumInvites()")
            .unwrap(),
        2
    );
}
