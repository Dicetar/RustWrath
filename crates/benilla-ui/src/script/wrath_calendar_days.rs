//! The 3.3.5a calendar's rows that are not events of the server: holidays, raid lockouts and raid
//! resets (`CGCalendar::InitHolidays`, `CalculateEvents`, `InsertEvent`, `QSortEvents` and the
//! lockout half of `PH_SMSG_CALENDAR_SEND_CALENDAR`, `Calendar.cpp`).
//!
//! The app hands over the holiday table and the raids of each calendar reply
//! ([`UiScript::set_calendar_days`]). The rows of the three months the grid reaches are worked out
//! when it first asks, and kept until the month or the reply changes. [`day_rows`] puts them with
//! the events of one day, in the reference's order and behind its filter CVars.
//!
//! One answer differs: a raid row is found again by its difficulty too, where the reference takes
//! the first row of the same map.

use std::cell::RefCell;
use std::cmp::Reverse;
use std::rc::Rc;

use mlua::{Lua, MultiValue, Value};

use super::binding_abi::{number_arg, s_str_to_int};
use super::model::CalendarEventRow;
use super::wrath_calendar::{date_of, days, minutes, with_date, with_time, RowFacts};
use super::wrath_natives::{calendar_month, calendar_type_string, month_length, wow_time_fields};
use super::{Model, UiScript};

const HOLIDAY: u32 = 0x8;
const LOCKOUT: u32 = 0x80;
const RESET: u32 = 0x200;
/// The kinds of event the server holds.
const SERVER_KINDS: u32 = 0x543;

const DAY: i64 = 1440;
const WEEK: i64 = 7 * DAY;
/// No stage of a holiday lasts longer, whatever the server sends (hours).
const LONGEST_STAGE: u32 = 24 * 366;
/// The region bit of an enUS client, the only one a holiday (Fireworks Spectacular) asks for.
const REGION: u32 = 1;

/// One holiday: its `Holidays.dbc` row, or the server's in its place.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CalendarHoliday {
    pub id: u32,
    pub name: String,
    pub description: String,
    pub texture: String,
    pub region: u32,
    pub looping: bool,
    pub priority: i32,
    /// 0 weekly, 1 the Darkmoon Faire, 2 a battleground.
    pub filter: i32,
    /// Packed start times, 0 for none. A field may be unset: every year, or every week.
    pub dates: Vec<u32>,
    /// The hours of its stages, one after the other.
    pub durations: [u32; 10],
    /// Which side sees each stage: 1 Alliance, 2 Horde.
    pub sides: [u32; 10],
}

/// A raid the player is locked to.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CalendarLockout {
    pub map_id: u32,
    pub name: String,
    pub difficulty: u32,
    /// The global string naming the difficulty, or empty.
    pub difficulty_key: String,
    pub instance_id: u64,
    /// Seconds until it ends.
    pub time_left: u32,
}

/// A raid that resets for everyone every `period` seconds.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CalendarReset {
    pub map_id: u32,
    pub name: String,
    pub difficulty_key: String,
    pub period: i32,
    pub offset: i32,
}

/// What one calendar reply shows beside its events.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct CalendarDays {
    /// The server's clock in seconds, and the same moment packed.
    pub server_time: u32,
    pub zone_time: u32,
    /// The moment the raid resets are counted from, in seconds.
    pub relative_time: u32,
    pub holidays: Vec<CalendarHoliday>,
    pub lockouts: Vec<CalendarLockout>,
    pub resets: Vec<CalendarReset>,
}

/// What a row that is no event is. Two days of one holiday share it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(super) struct Identity {
    kind: u32,
    /// The holiday, or the locked instance.
    id: u64,
    map: u32,
    difficulty: u32,
    /// Minutes since 2000 at its first day.
    start: i64,
}

/// The half of a grid row only holidays and raids have.
#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct DayPart {
    pub(super) identity: Identity,
    pub(super) difficulty_key: String,
    texture: String,
    description: String,
    priority: i32,
    filter: Option<&'static str>,
    /// The 0-based day of a longer holiday, and how many it has.
    pub(super) index: i64,
    pub(super) length: i64,
}

impl DayPart {
    fn is_raid(&self) -> bool {
        self.identity.kind & (LOCKOUT | RESET) != 0
    }

    /// `GetSequenceLabel`.
    pub(super) fn label(&self) -> &'static str {
        if self.identity.kind != HOLIDAY || self.length <= 1 {
            ""
        } else if self.index == 0 {
            "START"
        } else if self.index == self.length - 1 {
            "END"
        } else {
            "ONGOING"
        }
    }

    /// `CalendarDayEvent::GetSequenceType`, which orders first days before last ones, and both
    /// before the days between and the holidays of one day.
    fn rank(&self) -> u8 {
        match self.label() {
            "START" => 1,
            "END" => 2,
            "ONGOING" => 3,
            _ => 4,
        }
    }

    pub(super) fn texture(&self) -> &str {
        &self.texture
    }

    /// The difficulty a raid row answers, 1-based; 0 for a holiday.
    pub(super) fn difficulty(&self) -> i64 {
        if self.is_raid() {
            i64::from(self.identity.difficulty) + 1
        } else {
            0
        }
    }
}

/// One row of one day of the grid.
#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct DayRow {
    pub(super) row: CalendarEventRow,
    pub(super) facts: RowFacts,
    /// `None` for an event of the server.
    pub(super) part: Option<DayPart>,
}

/// A holiday or raid row with its day since 2000.
type Placed = (i64, DayRow);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Key {
    month: i64,
    year: i64,
    side: u32,
}

#[derive(Default)]
pub(super) struct DayStore {
    days: CalendarDays,
    placed: RefCell<Option<(Key, Rc<Vec<Placed>>)>>,
    /// The row the window shows and the one the context menu is over, when
    /// [`super::wrath_calendar`] remembers a row that is no event: what it is, and its time.
    pub(super) selected: Option<(Identity, u32)>,
    pub(super) context: Option<(Identity, u32)>,
}

/// The first and last day since 2000 the grid shows: the month before to the month after.
fn shown_days(model: &Model) -> (i64, i64) {
    let state = model.calendar.as_ref();
    let (month, year, ..) = calendar_month(state, -1);
    let (last_month, last_year, length, _) = calendar_month(state, 1);
    (
        day_number(month, 0, year),
        day_number(last_month, length - 1, last_year),
    )
}

fn day_number(month: i64, day: i64, year: i64) -> i64 {
    with_date(0, month, day, year).and_then(days).unwrap_or(0)
}

/// A moment in minutes since 2000, packed; `None` past the calendar's last year.
fn packed(at: i64) -> Option<u32> {
    let (month, day, year) = date_of(at.div_euclid(DAY));
    let time = at.rem_euclid(DAY);
    with_time(with_date(0, month, day, year)?, time / 60, time % 60)
}

/// The hours of a holiday's stage; a stage of none lasts a day.
fn stage_hours(holiday: &CalendarHoliday, stage: usize) -> i64 {
    match holiday.durations[stage].min(LONGEST_STAGE) {
        0 => 24,
        hours => i64::from(hours),
    }
}

/// The first time a holiday's stage meets `from..=to` and the minutes after which it comes again,
/// 0 for never (`ComputeEventOccurrence`). `month` and `year` are the grid's, `now` the realm's.
fn occurrence(
    holiday: &CalendarHoliday,
    stage: usize,
    (from, to): (i64, i64),
    (month, year): (i64, i64),
    now: u32,
) -> Option<(i64, i64, i64)> {
    if stage > 0 && holiday.durations[stage] == 0 {
        return None;
    }
    let length = stage_hours(holiday, stage) * 60;
    let before: i64 = (0..stage).map(|s| stage_hours(holiday, s) * 60).sum();
    // A looping holiday comes again after all its stages (`InitHolidays`).
    let cycle = 60
        * (0..10)
            .map(|s| {
                let hours = i64::from(holiday.durations[s].min(LONGEST_STAGE));
                let unset = if s == 0 && hours == 0 { 3 } else { 0 };
                unset
                    + if s == stage {
                        stage_hours(holiday, s)
                    } else {
                        hours
                    }
            })
            .sum::<i64>();
    for date in holiday.dates.iter().copied().filter(|date| *date != 0) {
        let (weekday, on_month, on_day, on_year, hour, minute) = wow_time_fields(date);
        let weekly = weekday >= 0 && on_month < 0 && on_day < 0 && on_year < 0;
        let reference = if weekly { packed(from)? } else { now };
        let (from_weekday, its_month, its_day, _, its_hour, its_minute) =
            wow_time_fields(reference);
        let or = |field: i64, other: i64| if field < 0 { other } else { field };
        let start_month = or(on_month, its_month);
        let start_year = if on_year >= 0 {
            on_year
        } else if month == 0 && start_month == 11 {
            // January still shows the holidays that began in December.
            year - 1
        } else {
            year
        };
        let start_day = or(on_day, its_day);
        if !(0..12).contains(&start_month)
            || !(0..31).contains(&start_year)
            || start_day < 0
            || start_day > month_length(start_month, start_year)
        {
            continue;
        }
        let skip = if weekly {
            (weekday - from_weekday).rem_euclid(7)
        } else {
            0
        };
        let mut start = (day_number(start_month, 0, start_year) + start_day + skip) * DAY
            + or(hour, its_hour).max(0) * 60
            + or(minute, its_minute).max(0)
            + before;
        let repeat = if weekly {
            WEEK
        } else if holiday.looping {
            cycle
        } else {
            0
        };
        if holiday.looping {
            if start > to {
                return None;
            }
            if from >= start + length {
                start += ((from - start - length) / cycle + 1) * cycle;
            }
            if start > to {
                return None;
            }
        } else if start > to || start + length < from {
            continue;
        }
        let mut end = start + length;
        // A holiday from midnight to midnight does not touch the day after.
        start += i64::from(start % DAY == 0);
        end -= i64::from(end % DAY == 0);
        return Some((start, end, repeat));
    }
    None
}

/// `CGCalendar::InsertEvent`: a row on each day from `start` to `end` the grid shows. The last day
/// of a longer one answers the time it ends.
fn place(out: &mut Vec<Placed>, shown: (i64, i64), row: &DayRow, start: i64, end: i64) {
    let (first, last) = (start.div_euclid(DAY), end.div_euclid(DAY));
    let length = (end - start) / DAY + 1;
    for day in first.max(shown.0)..=last.min(shown.1) {
        let ends = length > 1 && day == last;
        let Some(time) = packed(if ends { end } else { start }) else {
            continue;
        };
        let mut row = row.clone();
        row.row.time = time;
        if let Some(part) = &mut row.part {
            part.identity.start = start;
            part.index = day - first;
            part.length = length;
        }
        out.push((day, row));
    }
}

/// A row before it has a day.
fn new_row(identity: Identity, name: &str, filter: Option<&'static str>) -> DayRow {
    DayRow {
        row: CalendarEventRow {
            event_id: identity.id,
            title: name.to_string(),
            flags: identity.kind,
            ..CalendarEventRow::default()
        },
        facts: RowFacts::default(),
        part: Some(DayPart {
            identity,
            priority: -1,
            filter,
            ..DayPart::default()
        }),
    }
}

/// The holiday and raid rows of the months shown (`CGCalendar::CalculateEvents`).
fn place_all(days_of: &CalendarDays, key: Key, shown: (i64, i64)) -> Vec<Placed> {
    let mut out = Vec::new();
    let month_start = day_number(key.month, 0, key.year) * DAY;
    let (from, to) = (month_start - 6 * DAY, month_start + 42 * DAY);
    for holiday in &days_of.holidays {
        if holiday.region != 0 && holiday.region & REGION == 0 {
            continue;
        }
        let filter = match holiday.filter {
            0 => Some("calendarshowweeklyholidays"),
            1 => Some("calendarshowdarkmoon"),
            2 => Some("calendarshowbattlegrounds"),
            _ => None,
        };
        for stage in (0..10).filter(|stage| holiday.sides[*stage] & key.side != 0) {
            let Some((mut start, mut end, repeat)) = occurrence(
                holiday,
                stage,
                (from, to),
                (key.month, key.year),
                days_of.zone_time,
            ) else {
                continue;
            };
            let identity = Identity {
                kind: HOLIDAY,
                id: u64::from(holiday.id),
                ..Identity::default()
            };
            let mut row = new_row(identity, &holiday.name, filter);
            if let Some(part) = &mut row.part {
                part.texture.clone_from(&holiday.texture);
                part.description.clone_from(&holiday.description);
                part.priority = holiday.priority;
            }
            loop {
                place(&mut out, shown, &row, start, end);
                start += repeat;
                end += repeat;
                if repeat == 0 || start >= to {
                    break;
                }
            }
        }
    }

    let Some(now) = minutes(days_of.zone_time) else {
        return out;
    };
    for lockout in &days_of.lockouts {
        let identity = Identity {
            kind: LOCKOUT,
            id: lockout.instance_id,
            map: lockout.map_id,
            difficulty: lockout.difficulty,
            start: 0,
        };
        let mut row = new_row(identity, &lockout.name, Some("calendarshowlockouts"));
        if let Some(part) = &mut row.part {
            part.difficulty_key.clone_from(&lockout.difficulty_key);
        }
        let at = now + i64::from(lockout.time_left) / 60;
        place(&mut out, shown, &row, at, at);
    }
    for reset in &days_of.resets {
        let period = i64::from(reset.period);
        // No raid resets more than once an hour; a shorter period is no reset.
        if period < 3600 {
            continue;
        }
        let identity = Identity {
            kind: RESET,
            map: reset.map_id,
            ..Identity::default()
        };
        let mut row = new_row(identity, &reset.name, Some("calendarshowresets"));
        if let Some(part) = &mut row.part {
            part.difficulty_key.clone_from(&reset.difficulty_key);
        }
        // The last reset before now; the ones to come are shown.
        let base = i64::from(days_of.relative_time) + i64::from(reset.offset);
        let since = (i64::from(days_of.server_time) - base).rem_euclid(period);
        let step = period / 60;
        let mut at = now - since / 60 + step;
        if at <= from {
            at += ((from - at) / step + 1) * step;
        }
        while at < to {
            place(&mut out, shown, &row, at, at);
            at += step;
        }
    }
    out
}

impl DayStore {
    fn placed(&self, model: &Model) -> Rc<Vec<Placed>> {
        let (month, year, ..) = calendar_month(model.calendar.as_ref(), 0);
        let side = match model
            .unit("player")
            .and_then(|player| player.faction_group.as_deref())
        {
            Some("Horde") => 2,
            Some("Alliance") => 1,
            _ => 3,
        };
        let key = Key { month, year, side };
        let mut held = self.placed.borrow_mut();
        if let Some((at, rows)) = &*held {
            if *at == key {
                return rows.clone();
            }
        }
        let rows = Rc::new(place_all(&self.days, key, shown_days(model)));
        *held = Some((key, rows.clone()));
        rows
    }

    /// Where a remembered row is, as `CGCalendar::ComputeEventIndex` answers: on the day of its own
    /// time, which for a later day of a holiday is its first. One that began before the months
    /// shown is found on the first day shown, where the reference finds nothing.
    pub(super) fn place_of(
        &self,
        model: &Model,
        now: Option<i64>,
        (identity, time): &(Identity, u32),
    ) -> Option<(i64, i64, i64)> {
        let is_it = |row: &DayRow| {
            let part = row.part.as_ref();
            part.is_some_and(|part| part.identity == *identity)
        };
        let own_day = days(*time)?;
        let placed = self.placed(model);
        let on = |day: i64| placed.iter().any(|(at, row)| *at == day && is_it(row));
        let day = if on(own_day) {
            own_day
        } else {
            placed
                .iter()
                .filter(|(_, row)| is_it(row))
                .map(|(day, _)| *day)
                .min()?
        };
        let (month, month_day, year) = date_of(day);
        let offset = (-1..=1).find(|offset| {
            let (shown_month, shown_year, ..) = calendar_month(model.calendar.as_ref(), *offset);
            (shown_month, shown_year) == (month, year)
        })?;
        let index = day_rows(model, Some(self), now, offset, month_day)
            .iter()
            .position(is_it)?;
        Some((offset, month_day, index as i64))
    }
}

/// Whether a filter CVar, by its lower-case name, lets its rows show. One never registered has
/// its stock default.
fn filter_shows(model: &Model, name: &str) -> bool {
    model.cvars.get(name).map_or_else(
        || !matches!(name, "calendarshowbattlegrounds" | "calendarshowresets"),
        |slot| s_str_to_int(&slot.value) != 0,
    )
}

/// The rows of one 0-based day of the month at `offset`: the events of the server, the holidays
/// and the raids the filters let through (`CGCalendar::UpdateDisplayList`, `QSortEvents`).
pub(super) fn day_rows(
    model: &Model,
    store: Option<&DayStore>,
    now: Option<i64>,
    offset: i64,
    day: i64,
) -> Vec<DayRow> {
    let Some(state) = model.calendar.as_ref() else {
        return Vec::new();
    };
    let (month, year, length, _) = calendar_month(Some(state), offset);
    if !(-1..=1).contains(&offset) || !(0..length).contains(&day) {
        return Vec::new();
    }
    let own = super::wrath_calendar::own_guid(model);
    let mut rows: Vec<DayRow> = state
        .events
        .iter()
        .filter(|row| {
            let (_, on_month, on_day, on_year, _, _) = wow_time_fields(row.time);
            (on_month, on_day, on_year) == (month, day, year)
                // An event shows to who is invited, and to the whole guild.
                && (row.flags & 0x448 != 0
                    || state
                        .invites
                        .iter()
                        .any(|invite| invite.event_id == row.event_id))
        })
        .map(|row| DayRow {
            row: row.clone(),
            facts: super::wrath_calendar::row_facts(state, row, own, now),
            part: None,
        })
        .collect();
    if let Some(store) = store {
        let at = day_number(month, day, year);
        rows.extend(
            store
                .placed(model)
                .iter()
                .filter(|(day, row)| {
                    let filter = row.part.as_ref().and_then(|part| part.filter);
                    *day == at && filter.is_none_or(|name| filter_shows(model, name))
                })
                .map(|(_, row)| row.clone()),
        );
    }
    rows.sort_by_cached_key(|DayRow { row, facts, part }| {
        (
            !facts.pending,
            row.flags & SERVER_KINDS == 0,
            row.flags & HOLIDAY == 0,
            Reverse(part.as_ref().map_or(-1, |part| part.priority)),
            part.as_ref().map_or(4, DayPart::rank),
            row.time,
            row.title.to_lowercase(),
            row.event_id,
        )
    });
    rows
}

/// The row three native arguments name, and the model it is read under.
fn row_at(
    lua: &Lua,
    (offset, day, index): (Value, Value, Value),
    usage: &'static str,
) -> mlua::Result<Option<DayRow>> {
    let offset = i64::from(number_arg(lua, offset, usage)?);
    let day = i64::from(number_arg(lua, day, usage)?) - 1;
    let index = i64::from(number_arg(lua, index, usage)?) - 1;
    let mut rows = super::wrath_calendar::rows_of(lua, offset, day);
    Ok(usize::try_from(index)
        .ok()
        .filter(|index| *index < rows.len())
        .map(|index| rows.swap_remove(index)))
}

/// The text of a raid's difficulty.
pub(super) fn difficulty_name(lua: &Lua, part: &DayPart) -> String {
    if part.difficulty_key.is_empty() {
        return String::new();
    }
    crate::strings::global(lua, &part.difficulty_key).unwrap_or_default()
}

pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.set_app_data(DayStore::default());
    let g = lua.globals();
    // CalendarGetDayEventSequenceInfo([-1,0,1], monthDay, index): the 0-based day of a longer
    // holiday, how many days it has, and which end of it this is.
    g.set(
        "CalendarGetDayEventSequenceInfo",
        lua.create_function(|lua, at: (Value, Value, Value)| {
            let usage = "Usage: CalendarGetDayEventSequenceInfo([-1.0.1], monthDay, index)";
            Ok(match row_at(lua, at, usage)?.map(|row| row.part) {
                Some(Some(part)) => (part.index, part.length, part.label()),
                Some(None) => (0, 1, ""),
                None => (0, 0, ""),
            })
        })?,
    )?;
    // CalendarGetHolidayInfo([-1,0,1], monthDay, index): name, description and picture, or three
    // nils for any other row.
    g.set(
        "CalendarGetHolidayInfo",
        lua.create_function(|lua, at: (Value, Value, Value)| {
            let usage = "Usage: CalendarGetHolidayInfo([-1,0,1], monthDay, index)";
            let Some(DayRow {
                row,
                part: Some(part),
                ..
            }) = row_at(lua, at, usage)?.filter(|row| row.row.flags == HOLIDAY)
            else {
                return Ok((None, None, None));
            };
            Ok((Some(row.title), Some(part.description), Some(part.texture)))
        })?,
    )?;
    // CalendarGetRaidInfo([-1,0,1], monthDay, index): name, kind, instance, hour, minute,
    // difficulty and its name.
    g.set(
        "CalendarGetRaidInfo",
        lua.create_function(
            |lua, at: (Value, Value, Value)| -> mlua::Result<MultiValue> {
                let usage = "Usage: CalendarGetRaidInfo([-1,0,1], monthDay, index)";
                let text =
                    |text: &str| Ok::<_, mlua::Error>(Value::String(lua.create_string(text)?));
                let number = |number: i64| Value::Number(number as f64);
                let Some(found) = row_at(lua, at, usage)? else {
                    return Ok(MultiValue::from_vec(vec![
                        Value::Nil,
                        text("")?,
                        number(0),
                        number(0),
                        number(0),
                        number(0),
                        text("")?,
                    ]));
                };
                let raid = found.part.filter(DayPart::is_raid);
                let name = raid.as_ref().map_or("", |_| found.row.title.as_str());
                let (_, _, _, _, hour, minute) = wow_time_fields(found.row.time);
                let difficulty = raid.as_ref().map_or(1, DayPart::difficulty);
                let difficulty_name = raid
                    .as_ref()
                    .map_or_else(String::new, |part| difficulty_name(lua, part));
                Ok(MultiValue::from_vec(vec![
                    text(name)?,
                    text(calendar_type_string(found.row.flags))?,
                    number(i64::from(found.row.event_id as i32)),
                    number(hour),
                    number(minute),
                    number(difficulty),
                    text(&difficulty_name)?,
                ]))
            },
        )?,
    )
}

impl UiScript {
    /// Replace the holidays and raids with those of a new calendar reply.
    pub fn set_calendar_days(&mut self, days: CalendarDays) {
        // A remembered row stays remembered: the same holiday is in the next reply too.
        let held = self.lua.remove_app_data::<DayStore>().unwrap_or_default();
        self.lua.set_app_data(DayStore {
            days,
            placed: RefCell::default(),
            ..held
        });
        let mut model = self.model_mut();
        if model.calendar.is_some() {
            model.raise("CALENDAR_UPDATE_EVENT_LIST", Vec::new());
        }
    }
}
