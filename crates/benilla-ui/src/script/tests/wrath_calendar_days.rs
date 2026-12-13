//! Holidays, raid lockouts and raid resets on the 3.3.5a calendar's grid
//! (`crate::script::wrath_calendar_days`).

use super::common::wrath_script;
use crate::script::model::{CalendarEventRow, WrathCalendarRequest, WrathScopedCommand};
use crate::script::{CalendarDays, CalendarHoliday, CalendarLockout, CalendarReset, UiScript};

/// Friday 2026-11-06 14:30; the month starts on a Sunday.
const NOW: u32 = 0x1AA1_6B9E;
const SERVER_NOW: u32 = 1_700_000_000;
const DAY: u32 = 86_400;

/// A start time in the holiday table, 1-based; 0 leaves the year, month or day unset.
fn date(year: u32, month: u32, day: u32, hour: u32) -> u32 {
    (hour << 6)
        | (7 << 11)
        | ((day.wrapping_sub(1) & 0x3F) << 14)
        | ((month.wrapping_sub(1) & 0xF) << 20)
        | (year.checked_sub(2000).unwrap_or(31) << 24)
}

/// Every Sunday at `hour`.
fn every_sunday(hour: u32) -> u32 {
    date(0, 0, 0, hour) & !(7 << 11)
}

fn holiday(id: u32, name: &str, start: u32, hours: &[u32]) -> CalendarHoliday {
    let mut durations = [0; 10];
    durations[..hours.len()].copy_from_slice(hours);
    CalendarHoliday {
        id,
        name: name.into(),
        description: format!("About {name}."),
        texture: format!("Calendar_{id}"),
        filter: -1,
        dates: vec![start],
        durations,
        sides: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        ..Default::default()
    }
}

fn calendar(days: CalendarDays) -> UiScript {
    let mut s = wrath_script();
    s.register_cvars([
        ("calendarShowWeeklyHolidays", "1"),
        ("calendarShowBattlegrounds", "0"),
        ("calendarShowLockouts", "1"),
        ("calendarShowResets", "0"),
    ]);
    s.set_wrath_scope(7, 9);
    s.set_calendar(SERVER_NOW, NOW, 0, 1);
    s.set_calendar_days(CalendarDays {
        server_time: SERVER_NOW,
        zone_time: NOW,
        ..days
    });
    s.run(
        r#"DIFFICULTY_25 = "25 Player"
        -- The days of the month at `offset` with a row named `name`.
        function daysOf(name, offset)
            local found = {}
            for day = 1, 31 do
                for i = 1, CalendarGetNumDayEvents(offset or 0, day) do
                    if CalendarGetDayEvent(offset or 0, day, i) == name then
                        tinsert(found, day)
                    end
                end
            end
            return table.concat(found, ",")
        end
        -- What the grid draws of one row.
        function show(offset, day, index)
            local title, hour, minute, kind, sequence, eventType, texture, _, _, _, difficulty,
                _, sequenceDay, sequenceDays, difficultyName = CalendarGetDayEvent(offset, day, index)
            return strjoin("|", tostring(title), hour, minute, kind, sequence, eventType, texture,
                difficulty, sequenceDay, sequenceDays, difficultyName)
        end"#,
    )
    .unwrap();
    s
}

fn text(s: &UiScript, lua: &str) -> String {
    s.eval(&format!("return {lua}")).unwrap()
}

#[test]
fn a_yearly_holiday_fills_its_days_from_start_to_end() {
    let feast = holiday(141, "Feast", date(0, 11, 14, 6), &[48]);
    let s = calendar(CalendarDays {
        holidays: vec![feast],
        ..Default::default()
    });
    assert_eq!(text(&s, "daysOf('Feast')"), "14,15,16");
    assert_eq!(
        text(&s, "show(0, 14, 1)"),
        "Feast|6|0|HOLIDAY|START|0|Calendar_141|0|1|3|"
    );
    assert_eq!(
        text(&s, "show(0, 15, 1)"),
        "Feast|6|0|HOLIDAY|ONGOING|0|Calendar_141|0|2|3|"
    );
    assert_eq!(
        text(&s, "show(0, 16, 1)"),
        "Feast|6|0|HOLIDAY|END|0|Calendar_141|0|3|3|"
    );
    assert_eq!(
        s.eval::<(i64, i64, String)>("return CalendarGetDayEventSequenceInfo(0, 16, 1)")
            .unwrap(),
        (2, 3, "END".into())
    );
}

#[test]
fn january_still_shows_the_holiday_december_began() {
    let mut s = calendar(CalendarDays {
        holidays: vec![holiday(141, "Winter Veil", date(0, 12, 15, 6), &[432])],
        ..Default::default()
    });
    s.run("CalendarSetAbsMonth(1, 2027)").unwrap();
    assert_eq!(text(&s, "daysOf('Winter Veil')"), "1,2");
    assert_eq!(
        text(&s, "show(0, 2, 1)"),
        "Winter Veil|6|0|HOLIDAY|END|0|Calendar_141|0|19|19|"
    );
    // A day between opens as the holiday's first, as in the reference.
    s.run("CalendarOpenEvent(0, 1, 1)").unwrap();
    assert_eq!(
        s.eval::<(i64, i64, i64)>("return CalendarGetEventIndex()")
            .unwrap(),
        (-1, 15, 1)
    );
    // February counts from its own December, so nothing of it is left to find.
    s.run("CalendarSetAbsMonth(2, 2027)").unwrap();
    assert_eq!(text(&s, "strjoin(',', CalendarGetEventIndex())"), "0,0,0");
}

#[test]
fn a_weekly_holiday_comes_each_week_and_a_looping_one_after_its_stages() {
    let mut fishing = holiday(301, "Fishing", every_sunday(14), &[2]);
    fishing.filter = 0;
    // From 2007-10-26, four days in every six weeks.
    let mut valley = holiday(283, "Alterac", date(2007, 10, 26, 0), &[96, 912]);
    valley.looping = true;
    valley.filter = 2;
    // The second stage alone is shown.
    let mut faire = holiday(374, "Faire", date(2026, 11, 8, 0), &[48, 168]);
    faire.sides = [0, 3, 0, 0, 0, 0, 0, 0, 0, 0];
    let mut s = calendar(CalendarDays {
        holidays: vec![fishing, valley, faire],
        ..Default::default()
    });
    assert_eq!(text(&s, "daysOf('Fishing')"), "1,8,15,22,29");
    assert_eq!(text(&s, "daysOf('Faire')"), "10,11,12,13,14,15,16");
    assert_eq!(
        text(&s, "show(0, 1, 1)"),
        "Fishing|14|0|HOLIDAY||0|Calendar_301|0|1|1|"
    );

    // The filters: battlegrounds start hidden.
    assert_eq!(text(&s, "daysOf('Alterac')"), "");
    s.run("SetCVar('calendarShowBattlegrounds', '1') SetCVar('calendarShowWeeklyHolidays', '0')")
        .unwrap();
    assert_eq!(text(&s, "daysOf('Alterac')"), "27,28,29,30");
    assert_eq!(text(&s, "daysOf('Fishing')"), "");
}

#[test]
fn raids_show_when_a_lockout_ends_and_when_they_reset() {
    let mut s = calendar(CalendarDays {
        relative_time: SERVER_NOW - DAY,
        lockouts: vec![CalendarLockout {
            map_id: 631,
            name: "Icecrown Citadel".into(),
            difficulty: 1,
            difficulty_key: "DIFFICULTY_25".into(),
            instance_id: 77,
            time_left: 2 * DAY + 1800,
        }],
        resets: vec![CalendarReset {
            map_id: 249,
            name: "Onyxia's Lair".into(),
            period: 7 * DAY as i32,
            ..Default::default()
        }],
        ..Default::default()
    });
    assert_eq!(
        text(&s, "show(0, 8, 1)"),
        "Icecrown Citadel|15|0|RAID_LOCKOUT||0||2|1|1|25 Player"
    );
    assert_eq!(text(&s, "daysOf(\"Onyxia's Lair\")"), "");
    s.run("SetCVar('calendarShowResets', '1')").unwrap();
    assert_eq!(text(&s, "daysOf(\"Onyxia's Lair\")"), "12,19,26");
    assert_eq!(
        text(&s, "show(0, 12, 1)"),
        "Onyxia's Lair|14|30|RAID_RESET||0||1|1|1|"
    );

    s.take_wrath_scoped_commands();
    s.run("CalendarOpenEvent(0, 8, 1)").unwrap();
    assert!(
        s.take_wrath_scoped_commands().is_empty(),
        "a raid opens without the server"
    );
    assert_eq!(
        text(
            &s,
            "strjoin('|', CalendarGetRaidInfo(CalendarGetEventIndex()))"
        ),
        "Icecrown Citadel|RAID_LOCKOUT|77|15|0|2|25 Player"
    );
    assert!(s
        .eval::<bool>("return CalendarGetHolidayInfo(0, 8, 1) == nil")
        .unwrap());
}

#[test]
fn events_come_before_holidays_and_a_holiday_opens_by_itself() {
    let mut low = holiday(5, "Aardvark Day", date(0, 11, 20, 0), &[24]);
    low.priority = 1;
    let mut high = holiday(6, "Zebra Day", date(0, 11, 20, 0), &[24]);
    high.priority = 9;
    let mut s = calendar(CalendarDays {
        holidays: vec![low, high],
        ..Default::default()
    });
    // An event with the id of a holiday, late that day.
    let late = (NOW & !((0x3F << 14) | 0x7FF)) | (19 << 14) | (23 << 6);
    s.set_calendar_rows(
        vec![CalendarEventRow {
            event_id: 6,
            title: "Guild Raid".into(),
            time: late,
            flags: 0x400,
            ..Default::default()
        }],
        Vec::new(),
    );
    let names = "strjoin(',', (CalendarGetDayEvent(0, 20, 1)), (CalendarGetDayEvent(0, 20, 2)), \
                 (CalendarGetDayEvent(0, 20, 3)))";
    assert_eq!(text(&s, names), "Guild Raid,Zebra Day,Aardvark Day");

    s.take_wrath_scoped_commands();
    s.run("CalendarOpenEvent(0, 20, 2)").unwrap();
    assert!(s.take_wrath_scoped_commands().is_empty());
    assert_eq!(
        text(
            &s,
            "strjoin('|', CalendarGetHolidayInfo(CalendarGetEventIndex()))"
        ),
        "Zebra Day|About Zebra Day.|Calendar_6"
    );

    // The menu over a holiday answers nothing to the server.
    s.run("CalendarContextSelectEvent(0, 20, 3) CalendarContextInviteAvailable()")
        .unwrap();
    assert!(s.take_wrath_scoped_commands().is_empty());
    assert_eq!(
        s.eval::<(i64, i64, i64)>("return CalendarContextGetEventIndex()")
            .unwrap(),
        (0, 20, 3)
    );

    // The event of the same id still asks the server.
    s.run("CalendarOpenEvent(0, 20, 1)").unwrap();
    assert!(matches!(
        s.take_wrath_scoped_commands().as_slice(),
        [WrathScopedCommand::Calendar {
            request: WrathCalendarRequest::GetEvent { event_id: 6 },
            ..
        }]
    ));
}
