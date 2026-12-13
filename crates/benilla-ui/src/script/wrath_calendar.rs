//! The 3.3.5a calendar's current event: creating, editing, inviting to, answering and deleting one
//! (`CGCalendar` and `CGCalendarEvent`, `Calendar.cpp`, `CalendarEvent.cpp`,
//! `Calendar_Scripts.cpp`), and what the server's calendar messages do to it and to the month grid.
//!
//! The month grid's rows and the open event's body are [`Model::calendar`] and
//! [`Model::calendar_event`], read by the calendar natives of [`super::wrath_natives`]. What the
//! reference keeps beside them (the unsaved edit, the clipboard, the context row, the sort, the
//! action-pending latch) is [`CalendarStore`], app data beside the model.
//!
//! The app hands each server message over as a [`CalendarNotice`], in arrival order, and fires the
//! events [`UiScript::calendar_notice`] answers. So an edit in progress is never overwritten by a
//! projection, as in the reference.
//!
//! Two answers differ from the reference: the selected invite is held by player instead of by
//! invite id, because the rows of an unsaved event all have the id 0, and an event's window opens
//! before its invitees' names are known, with `CALENDAR_UPDATE_INVITE_LIST` once they are.

use std::collections::{HashMap, HashSet};

use mlua::{Lua, MultiValue, Value};

use super::binding_abi::{bool_or_default, is_number, number_arg, optional_string};
use super::model::{
    CalendarEventRow, CalendarEventState, CalendarInviteRow, CalendarInviteeState, CalendarState,
    WrathCalendarRequest, WrathScopedCommand,
};
use super::wrath_calendar_days::{self, day_rows, DayPart, DayRow, DayStore};
use super::wrath_natives::{
    calendar_month, calendar_type_string, days_before_year, month_length, month_shape,
    wow_time_fields,
};
use super::{guild, wrath_outbox, Model, ScriptValue, UiScript};

const CMSG_CALENDAR_GUILD_FILTER: u16 = 0x42B;
const CMSG_CALENDAR_ARENA_TEAM: u16 = 0x42C;
const CMSG_CALENDAR_ADD_EVENT: u16 = 0x42D;
const CMSG_CALENDAR_UPDATE_EVENT: u16 = 0x42E;
const CMSG_CALENDAR_REMOVE_EVENT: u16 = 0x42F;
const CMSG_CALENDAR_COPY_EVENT: u16 = 0x430;
const CMSG_CALENDAR_EVENT_INVITE: u16 = 0x431;
const CMSG_CALENDAR_EVENT_REMOVE_INVITE: u16 = 0x433;
const CMSG_CALENDAR_EVENT_STATUS: u16 = 0x434;
const CMSG_CALENDAR_EVENT_MODERATOR_STATUS: u16 = 0x435;
const CMSG_CALENDAR_COMPLAIN: u16 = 0x446;

/// The event flags (`CalendarFlags`, `CalendarMgr.h`).
const LOCKED: u32 = 0x10;
const AUTO_APPROVE: u32 = 0x20;
const ANNOUNCEMENT: u32 = 0x40;
const GUILD_EVENT: u32 = 0x400;
/// Either guild kind: no invite list of one's own, and the guild's edit right instead of a role.
const GUILD_KINDS: u32 = ANNOUNCEMENT | GUILD_EVENT;
/// The kinds whose detail the server holds (`CGCalendar::GetEvent`).
const SERVER_KINDS: u32 = 0x543;

/// `CalendarInviteStatus`.
const ACCEPTED: u8 = 1;
const DECLINED: u8 = 2;
const CONFIRMED: u8 = 3;
const SIGNED_UP: u8 = 6;
const NOT_SIGNED_UP: u8 = 7;
const TENTATIVE: u8 = 8;

/// `CalendarModerationRank`.
const MODERATOR: u8 = 1;
const CREATOR: u8 = 2;

/// The most an event takes, its creator among them.
const MAX_INVITES: u32 = 100;
/// `m_lastEventTime` and `m_lastInviteTime`: the seconds between two created events, and between
/// two invites.
const EVENT_THROTTLE: f64 = 5.0;
const INVITE_THROTTLE: f64 = 2.0;
/// A packed time with every field unset.
const UNSET: u32 = 0x1FFF_FFFF;

/// The remembered row is a holiday or raid: no id an event can have.
const NO_EVENT: u64 = u64::MAX;

const TYPES: &[&str] = &[
    "CALENDAR_TYPE_RAID",
    "CALENDAR_TYPE_DUNGEON",
    "CALENDAR_TYPE_PVP",
    "CALENDAR_TYPE_MEETING",
    "CALENDAR_TYPE_OTHER",
];
const REPEATS: &[&str] = &[
    "CALENDAR_REPEAT_NEVER",
    "CALENDAR_REPEAT_WEEKLY",
    "CALENDAR_REPEAT_BIWEEKLY",
    "CALENDAR_REPEAT_MONTHLY",
];
/// The invite statuses' names; [`NOT_SIGNED_UP`] has none.
const STATUSES: [&str; 9] = [
    "CALENDAR_STATUS_INVITED",
    "CALENDAR_STATUS_ACCEPTED",
    "CALENDAR_STATUS_DECLINED",
    "CALENDAR_STATUS_CONFIRMED",
    "CALENDAR_STATUS_OUT",
    "CALENDAR_STATUS_STANDBY",
    "CALENDAR_STATUS_SIGNEDUP",
    "",
    "CALENDAR_STATUS_TENTATIVE",
];
/// Where each status stands in the status sort.
const STATUS_ORDER: [u8; 9] = [9, 3, 6, 1, 7, 4, 2, 8, 5];

/// The account expansions' level caps (`s_expansionMaxLevels`).
const EXPANSION_LEVELS: [i64; 3] = [60, 70, 80];

/// One server calendar message, as the app decoded it. `clear` is the message's own byte for
/// whether it ends the player's pending action.
#[derive(Clone, Debug, PartialEq)]
pub enum CalendarNotice {
    /// `SMSG_CALENDAR_SEND_EVENT`: `kind` 0 opens the event, 1 is one just created, 2 a copy.
    Event {
        kind: u8,
        creator: u64,
        guild_id: u32,
        lockout: u32,
        event: Box<CalendarEventState>,
    },
    /// `SMSG_CALENDAR_EVENT_INVITE`.
    Invite {
        event_id: u64,
        invitee: CalendarInviteeState,
        clear: bool,
    },
    /// `SMSG_CALENDAR_EVENT_INVITE_REMOVED`.
    InviteRemoved {
        event_id: u64,
        guid: u64,
        flags: u32,
        clear: bool,
    },
    /// `SMSG_CALENDAR_EVENT_STATUS`.
    Status {
        event_id: u64,
        guid: u64,
        status: u8,
        status_time: u32,
        clear: bool,
    },
    /// `SMSG_CALENDAR_EVENT_INVITE_ALERT`: the player was invited.
    InviteAlert {
        event: CalendarEventRow,
        invite: CalendarInviteRow,
    },
    /// `SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT`: the player's invite is gone.
    InviteRemovedAlert { event_id: u64 },
    /// `SMSG_CALENDAR_EVENT_REMOVED_ALERT`.
    Removed { event_id: u64, clear: bool },
    /// `SMSG_CALENDAR_EVENT_UPDATED_ALERT`; `event` carries the changed fields only.
    Updated {
        event: Box<CalendarEventState>,
        lockout: u32,
        clear: bool,
    },
    /// `SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT`.
    Moderator {
        event_id: u64,
        guid: u64,
        rank: u8,
        clear: bool,
    },
    /// `SMSG_CALENDAR_SEND_NUM_PENDING`.
    NumPending(u32),
    /// `SMSG_CALENDAR_COMMAND_RESULT`: the server refused, over `param` for the errors that name
    /// a player.
    Refused { error: u32, param: Option<String> },
    /// `SMSG_CALENDAR_FILTER_GUILD` and `SMSG_CALENDAR_ARENA_TEAM`: the guid and level of each
    /// player a mass invite found.
    MassInvite(Vec<(u64, u8)>),
    /// `SMSG_CALENDAR_CLEAR_PENDING_ACTION`.
    ClearPending,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum Sort {
    Name,
    Level,
    Class,
    #[default]
    Status,
    Party,
    Notes,
}

impl Sort {
    const NAMED: [(Sort, &'static str); 6] = [
        (Sort::Name, "name"),
        (Sort::Level, "level"),
        (Sort::Class, "class"),
        (Sort::Status, "status"),
        (Sort::Party, "party"),
        (Sort::Notes, "notes"),
    ];

    /// An unknown criterion sorts by status.
    fn named(name: &str) -> Sort {
        Sort::NAMED
            .iter()
            .find(|(_, n)| n.eq_ignore_ascii_case(name))
            .map_or(Sort::Status, |(sort, _)| *sort)
    }

    fn name(self) -> &'static str {
        Sort::NAMED
            .iter()
            .find(|(sort, _)| *sort == self)
            .map_or("", |(_, name)| name)
    }
}

#[derive(Clone, Debug, Default)]
struct Identity {
    name: String,
    class: u8,
    female: bool,
}

#[derive(Clone, Copy, Debug)]
struct Clipboard {
    event_id: u64,
    invite_id: u64,
    time: u32,
}

/// `CGCalendar`'s own statics and the fields of `m_curEvent` the model's body has no place for.
#[derive(Default)]
pub(super) struct CalendarStore {
    /// `m_curEvent` is set. Its body is [`Model::calendar_event`].
    exists: bool,
    /// `m_new`: never sent to the server.
    is_new: bool,
    /// `m_changed`.
    changed: bool,
    creator: u64,
    guild_id: u32,
    lockout: u32,
    /// `m_moderatorInviteID`: nonzero while the player may edit.
    moderator_invite: u64,
    selected_invite: u64,
    sort: Sort,
    reverse: bool,
    /// `m_actionPending`.
    pending: bool,
    /// `GetTime` at the last created event and at the last invite.
    last_event: Option<f64>,
    last_invite: Option<f64>,
    /// The grid row the detail window opened, and the one the context menu is over: an event's
    /// id, or [`NO_EVENT`] for a holiday or raid, which [`DayStore`] then remembers.
    selected: u64,
    context: u64,
    clipboard: Option<Clipboard>,
    /// The players named so far, and those shown without a name yet.
    identities: HashMap<u64, Identity>,
    unnamed: Vec<u64>,
    complained: HashSet<u64>,
    /// The realm's time in minutes since 2000 at the last snapshot, and `GetTime` then.
    clock: Option<(i64, f64)>,
}

/// One grid row as the player stands to it: `CalendarDayEvent`'s invite fields and its flags.
#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct RowFacts {
    pub(super) invite_id: u64,
    pub(super) status: u8,
    /// Who the row names: the inviter, or the creator of a guild event or announcement.
    pub(super) sender: u64,
    /// The invite waits for an answer.
    pub(super) pending: bool,
    pub(super) moderator: bool,
    pub(super) creator: bool,
    /// A guild event the player signs up to instead of being invited.
    pub(super) signup: bool,
}

enum Out {
    Event(&'static str, Vec<ScriptValue>),
    Error(&'static str, ErrorArg),
}

enum ErrorArg {
    None,
    Number(i64),
    Text(String),
}

/// The event a mouse-driven call names: a grid row and how the player stands to it.
struct Target {
    row: CalendarEventRow,
    facts: RowFacts,
    /// Set for a holiday or raid, which is no event.
    part: Option<DayPart>,
}

/// The calendar under one native call or one message.
struct Calendar<'a> {
    model: &'a mut Model,
    store: &'a mut CalendarStore,
    days: &'a mut DayStore,
    commands: Vec<(u16, Vec<u8>)>,
    out: Vec<Out>,
}

/// Run `f` on the calendar, send what it filed, and answer the events it signalled.
fn run<R>(
    lua: &Lua,
    f: impl FnOnce(&mut Calendar<'_>) -> R,
) -> (R, Vec<(&'static str, Vec<ScriptValue>)>) {
    if lua.app_data_ref::<CalendarStore>().is_none() {
        lua.set_app_data(CalendarStore::default());
    }
    if lua.app_data_ref::<DayStore>().is_none() {
        lua.set_app_data(DayStore::default());
    }
    let (result, commands, out) = {
        let mut model = lua.app_data_mut::<Model>().expect("model app_data");
        let mut store = lua
            .app_data_mut::<CalendarStore>()
            .expect("calendar app_data");
        let mut days = lua.app_data_mut::<DayStore>().expect("days app_data");
        let mut calendar = Calendar {
            model: &mut model,
            store: &mut store,
            days: &mut days,
            commands: Vec::new(),
            out: Vec::new(),
        };
        let result = f(&mut calendar);
        (result, calendar.commands, calendar.out)
    };
    for (opcode, body) in commands {
        wrath_outbox::send(lua, opcode, body);
    }
    // The error texts are Lua globals, read once nothing here is borrowed.
    let mut events = Vec::new();
    for out in out {
        match out {
            Out::Event(event, args) => events.push((event, args)),
            Out::Error(key, arg) => {
                let template = crate::strings::global(lua, key).unwrap_or_else(|| key.to_string());
                let text = match &arg {
                    ErrorArg::None => template,
                    ErrorArg::Number(n) => {
                        crate::strings::fill(&template, &[crate::strings::Arg::D(*n)])
                    }
                    ErrorArg::Text(s) => {
                        crate::strings::fill(&template, &[crate::strings::Arg::S(s)])
                    }
                };
                events.push(("CALENDAR_UPDATE_ERROR", vec![ScriptValue::Str(text)]));
                events.push(("CALENDAR_ACTION_PENDING", vec![ScriptValue::Bool(false)]));
            }
        }
    }
    (result, events)
}

/// [`run`] for a native: what it signalled is raised on the VM.
fn act<R>(lua: &Lua, f: impl FnOnce(&mut Calendar<'_>) -> R) -> R {
    let (result, events) = run(lua, f);
    if !events.is_empty() {
        let mut model = lua.app_data_mut::<Model>().expect("model app_data");
        for (event, args) in events {
            model.raise(event, args);
        }
    }
    result
}

/// Minutes since 2000-01-01 of a packed time; `None` with a field unset.
pub(super) fn minutes(packed: u32) -> Option<i64> {
    let (_, _, _, _, hour, minute) = wow_time_fields(packed);
    if hour < 0 || minute < 0 {
        return None;
    }
    Some(days(packed)? * 1440 + hour * 60 + minute)
}

/// Days since 2000-01-01 of a packed time's date.
pub(super) fn days(packed: u32) -> Option<i64> {
    let (_, month, day, year, _, _) = wow_time_fields(packed);
    if month < 0 || day < 0 || year < 0 {
        return None;
    }
    let before: i64 = (0..month).map(|m| month_length(m, year)).sum();
    Some(days_before_year(year) + before + day)
}

/// The 0-based month and day and the year since 2000 of a day count.
pub(super) fn date_of(days: i64) -> (i64, i64, i64) {
    let mut year = 0;
    while days_before_year(year + 1) <= days && year < 39 {
        year += 1;
    }
    let mut day = days - days_before_year(year);
    let mut month = 0;
    while month < 11 && day >= month_length(month, year) {
        day -= month_length(month, year);
        month += 1;
    }
    (month, day, year)
}

/// The 1-based weekday, month and day and the full year the date natives answer.
fn date_values(month: i64, day: i64, year: i64) -> (i64, i64, i64, i64) {
    let (_, first) = month_shape(month, year);
    ((first + day) % 7 + 1, month + 1, day + 1, year + 2000)
}

/// `WowTime::SetDate`: the packed time on another day, `None` for a day no calendar has.
pub(super) fn with_date(packed: u32, month: i64, day: i64, year: i64) -> Option<u32> {
    if !(0..31).contains(&year) || !(0..month_length(month, year)).contains(&day) {
        return None;
    }
    let (_, first) = month_shape(month, year);
    let weekday = (first + day) % 7;
    Some(
        (packed & 0x7FF)
            | ((weekday as u32) << 11)
            | ((day as u32) << 14)
            | ((month as u32) << 20)
            | ((year as u32) << 24),
    )
}

/// `WowTime::SetHourAndMinutes`.
pub(super) fn with_time(packed: u32, hour: i64, minute: i64) -> Option<u32> {
    ((0..24).contains(&hour) && (0..60).contains(&minute))
        .then_some((packed & !0x7FF) | ((hour as u32) << 6) | minute as u32)
}

/// `CGCalendar::ValidateDate`: 2004-11-24, the first day the calendar shows, to 2030-12-31.
fn shown_date(days: i64) -> bool {
    let first = days_before_year(4) + (0..10).map(|m| month_length(m, 4)).sum::<i64>() + 23;
    (first..days_before_year(31)).contains(&days)
}

/// A packed guid (`SmartGUID`).
fn put_guid(body: &mut Vec<u8>, guid: u64) {
    let at = body.len();
    body.push(0);
    for (i, byte) in guid.to_le_bytes().into_iter().enumerate() {
        if byte != 0 {
            body[at] |= 1 << i;
            body.push(byte);
        }
    }
}

fn put_text(body: &mut Vec<u8>, text: &str) {
    body.extend(text.bytes().filter(|b| *b != 0));
    body.push(0);
}

/// `ScrubString`: no control characters, at most `max` bytes.
fn scrubbed(text: &str, max: usize, lines: bool) -> String {
    let mut out = String::new();
    for c in text.chars() {
        if c.is_control() && !(lines && c == '\n') {
            continue;
        }
        if out.len() + c.len_utf8() > max {
            break;
        }
        out.push(c);
    }
    out
}

/// `FixCharacterNameCase`: a capital, then small letters.
fn name_case(name: &str) -> String {
    let mut chars = name.chars();
    chars.next().map_or_else(String::new, |first| {
        first
            .to_uppercase()
            .chain(chars.flat_map(char::to_lowercase))
            .collect()
    })
}

/// How the player `own` stands to a grid row (`PH_SMSG_CALENDAR_SEND_CALENDAR`). An unknown `now`
/// takes every event as still to come.
pub(super) fn row_facts(
    state: &CalendarState,
    row: &CalendarEventRow,
    own: u64,
    now: Option<i64>,
) -> RowFacts {
    let created = own != 0 && row.creator == own;
    let invite = state
        .invites
        .iter()
        .find(|invite| invite.event_id == row.event_id);
    let Some(invite) = invite.filter(|_| row.flags & ANNOUNCEMENT == 0) else {
        let signup = row.flags & GUILD_EVENT != 0;
        return RowFacts {
            status: if signup { NOT_SIGNED_UP } else { 0 },
            sender: row.creator,
            creator: created,
            signup,
            ..RowFacts::default()
        };
    };
    let signup = invite.invite_type == 1;
    let passed = matches!((minutes(row.time), now), (Some(at), Some(now)) if at <= now);
    RowFacts {
        invite_id: invite.invite_id,
        status: invite.status,
        sender: if signup || invite.inviter == 0 {
            row.creator
        } else {
            invite.inviter
        },
        pending: invite.status == 0 && row.flags & LOCKED == 0 && !passed,
        moderator: invite.rank != 0,
        creator: created || invite.rank == CREATOR,
        signup,
    }
}

/// [`day_rows`] for a native that only reads the grid.
pub(super) fn rows_of(lua: &Lua, offset: i64, day: i64) -> Vec<DayRow> {
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    let store = lua.app_data_ref::<CalendarStore>();
    let now = store.and_then(|store| now_minutes(&store, &model));
    let days = lua.app_data_ref::<DayStore>();
    day_rows(&model, days.as_deref(), now, offset, day)
}

/// The name a grid row shows: who sent it, or the event's creator until that player is named.
pub(super) fn sender_name(lua: &Lua, row: &CalendarEventRow, facts: &RowFacts) -> String {
    lua.app_data_ref::<CalendarStore>()
        .and_then(|store| store.identities.get(&facts.sender).map(|i| i.name.clone()))
        .unwrap_or_else(|| row.creator_name.clone())
}

/// The picture of a row the server holds, an `LFGDungeons.dbc` texture name.
pub(super) fn row_texture(model: &Model, row: &CalendarEventRow) -> String {
    if row.flags & SERVER_KINDS == 0 {
        return String::new();
    }
    u32::try_from(row.dungeon_id)
        .ok()
        .and_then(|id| model.lfg_dungeons.iter().find(|d| d.id == id))
        .map_or_else(String::new, |d| d.texture.clone())
}

/// `CalendarGetNumPendingInvites`: the invites waiting on the grid, or the server's count when
/// that is higher.
pub(super) fn pending_invites(model: &Model) -> i64 {
    let listed = model.calendar.as_ref().map_or(0, |c| c.pending_invites);
    i64::from(model.calendar_pending.unwrap_or(0)).max(listed as i64)
}

/// The opened row, as `CalendarGetEventIndex` answers it: the month beside the shown one, and the
/// 0-based day and place in that day.
pub(super) fn selected_place(lua: &Lua, model: &Model) -> Option<(i64, i64, i64)> {
    let store = lua.app_data_ref::<CalendarStore>()?;
    let days = lua.app_data_ref::<DayStore>();
    let days = days.as_deref();
    let held = days.and_then(|days| days.selected.clone());
    place_of(
        model,
        days,
        now_minutes(&store, model),
        store.selected,
        &held,
    )
}

/// `CGCalendar::ComputeEventIndex`: where a remembered row is in the three months the grid
/// reaches. `held` is the row of [`NO_EVENT`].
fn place_of(
    model: &Model,
    days: Option<&DayStore>,
    now: Option<i64>,
    event_id: u64,
    held: &Option<(wrath_calendar_days::Identity, u32)>,
) -> Option<(i64, i64, i64)> {
    let state = model.calendar.as_ref()?;
    if event_id == NO_EVENT {
        return days?.place_of(model, now, held.as_ref()?);
    }
    if event_id == 0 {
        return None;
    }
    let row = state.events.iter().find(|row| row.event_id == event_id)?;
    let (_, month, day, year, _, _) = wow_time_fields(row.time);
    let offset = (-1..=1).find(|offset| {
        let (shown_month, shown_year, _, _) = calendar_month(Some(state), *offset);
        (shown_month, shown_year) == (month, year)
    })?;
    let index = day_rows(model, days, now, offset, day)
        .iter()
        .position(|row| row.part.is_none() && row.row.event_id == event_id)?;
    Some((offset, day, index as i64))
}

pub(super) fn own_guid(model: &Model) -> u64 {
    model.unit("player").map_or(0, |unit| unit.guid)
}

fn now_minutes(store: &CalendarStore, model: &Model) -> Option<i64> {
    store
        .clock
        .map(|(at, seen)| at + ((model.now - seen).max(0.0) / 60.0) as i64)
}

/// The dungeons (event type 1) or raids (type 0) an event can be about, newest expansion first
/// and then by name (`s_eventTextures`).
fn textures(model: &Model, event_type: u8) -> Vec<&super::LfgDungeon> {
    let kind = match event_type {
        0 => 2,
        1 => 1,
        _ => return Vec::new(),
    };
    let side = match model
        .unit("player")
        .and_then(|player| player.faction_group.as_deref())
    {
        Some("Horde") => 0,
        Some("Alliance") => 1,
        _ => -1,
    };
    let mut rows: Vec<_> = model
        .lfg_dungeons
        .iter()
        .filter(|d| d.kind == kind && (d.side < 0 || side < 0 || d.side == side))
        .collect();
    rows.sort_by(|a, b| {
        b.expansion_level
            .cmp(&a.expansion_level)
            .then_with(|| a.name.cmp(&b.name))
            .then_with(|| a.id.cmp(&b.id))
    });
    rows
}

/// The string key of a raid's `MapDifficulty.dbc` row, which is its size and, from the third
/// difficulty on, heroic. A raid outside the raid sizes has no key.
fn raid_difficulty_key(dungeon: &super::LfgDungeon) -> Option<String> {
    let players = dungeon
        .max_players
        .filter(|n| matches!(n, 10 | 20 | 25 | 40))?;
    let heroic = if dungeon.difficulty >= 2 {
        "_HEROIC"
    } else {
        ""
    };
    Some(format!("RAID_DIFFICULTY_{players}PLAYER{heroic}"))
}

/// A player class's local name and file token; both empty for a player not named yet.
fn class_names(model: &Model, identity: Option<&Identity>) -> (String, String) {
    let row = identity.and_then(|identity| {
        model
            .localized_class_names
            .as_ref()?
            .rows
            .iter()
            .find(|row| row.id == identity.class)
    });
    let Some(row) = row else {
        return (String::new(), String::new());
    };
    let female = identity.is_some_and(|i| i.female) && !row.female.is_empty();
    let name = if female { &row.female } else { &row.male };
    (name.clone(), row.file.clone())
}

impl Calendar<'_> {
    // ── What is true now ─────────────────────────────────────────────────────────────────────

    fn own(&self) -> u64 {
        own_guid(self.model)
    }

    fn now(&self) -> Option<i64> {
        now_minutes(self.store, self.model)
    }

    fn event(&mut self) -> &mut CalendarEventState {
        &mut self.model.calendar_event
    }

    fn flags(&self) -> u32 {
        self.model.calendar_event.flags
    }

    fn is_current(&self, event_id: u64) -> bool {
        self.store.exists && self.model.calendar_event.event_id == event_id
    }

    /// `CGCalendarEvent::IsModerator`.
    fn is_moderator(&self) -> bool {
        self.store.exists
            && (self.store.moderator_invite != 0
                || (self.store.creator != 0 && self.store.creator == self.own()))
    }

    /// `CGCalendar::CanEditCurrentEvent`.
    fn can_edit(&self) -> bool {
        self.store.exists
            && if self.flags() & ANNOUNCEMENT != 0 {
                guild::can_edit_guild_event(self.model)
            } else {
                self.is_moderator()
            }
    }

    fn since(&self, last: Option<f64>, seconds: f64) -> bool {
        last.is_none_or(|at| self.model.now - at >= seconds)
    }

    fn facts(&self, row: &CalendarEventRow) -> RowFacts {
        self.model.calendar.as_ref().map_or_else(
            || RowFacts {
                sender: row.creator,
                ..RowFacts::default()
            },
            |state| row_facts(state, row, self.own(), self.now()),
        )
    }

    fn row(&mut self, event_id: u64) -> Option<&mut CalendarEventRow> {
        self.model
            .calendar
            .as_mut()?
            .events
            .iter_mut()
            .find(|row| row.event_id == event_id)
    }

    /// `CGCalendar::ValidateCreateDate`: from today to the last day of the month a year ahead.
    /// Without a snapshot there is no today, and no date is one to create on.
    fn can_create_on(&self, packed: u32) -> bool {
        let (Some(day), Some(now)) = (days(packed), self.now()) else {
            return false;
        };
        let today = now / 1440;
        let (month, last, year) = last_create_date(today);
        let limit = with_date(0, month, last, year).and_then(days);
        shown_date(day) && day >= today && limit.is_some_and(|limit| day <= limit)
    }

    // ── What a call does ─────────────────────────────────────────────────────────────────────

    fn fire(&mut self, event: &'static str, args: Vec<ScriptValue>) {
        self.out.push(Out::Event(event, args));
    }

    /// `CGCalendar::SetActionPending`.
    fn set_pending(&mut self, pending: bool) {
        self.store.pending = pending;
        self.fire("CALENDAR_ACTION_PENDING", vec![ScriptValue::Bool(pending)]);
    }

    /// `CGCalendar::CalendarError`, which ends the pending action too.
    fn error(&mut self, key: &'static str) {
        self.error_with(key, ErrorArg::None);
    }

    fn error_with(&mut self, key: &'static str, arg: ErrorArg) {
        self.store.pending = false;
        self.out.push(Out::Error(key, arg));
    }

    /// File a packet. Out of the world nothing is sent, and nothing may wait for the answer.
    fn send(&mut self, opcode: u16, body: Vec<u8>) -> bool {
        let live = self.model.wrath_scope.is_some();
        if live {
            self.commands.push((opcode, body));
        }
        live
    }

    /// [`Self::send`] for the three sends the app already takes as typed commands.
    fn request(&mut self, request: WrathCalendarRequest) -> bool {
        let Some((session_epoch, world_generation)) = self.model.wrath_scope else {
            return false;
        };
        if self.model.wrath_scoped_commands.len() >= 16 {
            return false;
        }
        self.model
            .wrath_scoped_commands
            .push_back(WrathScopedCommand::Calendar {
                request,
                session_epoch,
                world_generation,
            });
        true
    }

    /// Send, and wait for the answer.
    fn send_and_wait(&mut self, opcode: u16, body: Vec<u8>) {
        if self.send(opcode, body) {
            self.set_pending(true);
        }
    }

    fn request_and_wait(&mut self, request: WrathCalendarRequest) {
        if self.request(request) {
            self.set_pending(true);
        }
    }

    /// Change the current event as its window does, if the player may.
    fn edit(&mut self, change: impl FnOnce(&mut CalendarEventState) -> bool) {
        if self.can_edit() && change(&mut self.model.calendar_event) {
            self.store.changed = true;
        }
    }

    /// `CGCalendar::CreatePlayerEvent`, `CreateGuildAnnouncement` and `CreateGuildEvent`.
    fn new_event(&mut self, flags: u32) {
        if flags & GUILD_KINDS != 0 && !self.model.guild.in_guild {
            self.error("ERR_GUILD_PLAYER_NOT_IN_GUILD");
            return;
        }
        let Some((guid, name, level, guild_id)) = self.model.unit("player").map(|player| {
            (
                player.guid,
                player.name.clone().unwrap_or_default(),
                player.level,
                player.guild_id,
            )
        }) else {
            return;
        };
        let invitees = if flags & ANNOUNCEMENT != 0 {
            Vec::new()
        } else {
            vec![CalendarInviteeState {
                guid,
                name: name.clone(),
                level: level.min(255) as u8,
                status: CONFIRMED,
                rank: CREATOR,
                guild_member: flags & GUILD_EVENT != 0,
                ..CalendarInviteeState::default()
            }]
        };
        self.adopt(
            CalendarEventState {
                creator_name: name,
                max_invites: MAX_INVITES,
                dungeon_id: -1,
                flags,
                time: UNSET,
                invitees,
                ..CalendarEventState::default()
            },
            guid,
        );
        self.store.guild_id = guild_id;
        self.store.moderator_invite = 1;
        self.store.is_new = true;
        self.store.selected = 0;
        if flags & GUILD_KINDS == 0 {
            self.fire("CALENDAR_UPDATE_INVITE_LIST", vec![ScriptValue::Bool(true)]);
        }
    }

    /// Make `event` the current one, with a fresh event's bookkeeping.
    fn adopt(&mut self, event: CalendarEventState, creator: u64) {
        self.model.calendar_event = event;
        let store = &mut *self.store;
        store.exists = true;
        store.is_new = false;
        store.changed = false;
        store.creator = creator;
        store.guild_id = 0;
        store.lockout = 0;
        store.moderator_invite = 0;
        store.selected_invite = 0;
        store.sort = Sort::Status;
        store.reverse = false;
        self.want_names();
    }

    fn close(&mut self) {
        self.model.calendar_event = CalendarEventState::default();
        self.store.exists = false;
        self.store.is_new = false;
        self.store.changed = false;
        self.store.moderator_invite = 0;
        self.store.creator = 0;
    }

    /// The event's own fields as `CMSG_CALENDAR_ADD_EVENT` and `CMSG_CALENDAR_UPDATE_EVENT` carry
    /// them.
    fn put_event(&self, body: &mut Vec<u8>) {
        let event = &self.model.calendar_event;
        put_text(body, &event.title);
        put_text(body, &event.description);
        body.push(event.event_type);
        body.push(event.repeat);
        body.extend(event.max_invites.to_le_bytes());
        body.extend(event.dungeon_id.to_le_bytes());
        body.extend(event.time.to_le_bytes());
        body.extend(self.store.lockout.to_le_bytes());
        body.extend(event.flags.to_le_bytes());
    }

    /// `CGCalendar::AddEvent` and `CGCalendarEvent::AddEvent`.
    fn add_event(&mut self) {
        if self.store.pending {
            return;
        }
        if !self.store.exists {
            self.error("CALENDAR_ERROR_INTERNAL");
            return;
        }
        if !self.since(self.store.last_event, EVENT_THROTTLE) {
            self.error("CALENDAR_ERROR_EVENT_THROTTLED");
            return;
        }
        let time = self.model.calendar_event.time;
        if !self.can_create_on(time) || !self.store.is_new {
            return;
        }
        if self.model.calendar_event.title.is_empty() {
            self.error("CALENDAR_ERROR_NEEDS_TITLE");
            return;
        }
        if self.flags() & GUILD_KINDS != 0 {
            if !self.model.guild.in_guild {
                self.error("ERR_GUILD_PLAYER_NOT_IN_GUILD");
                return;
            }
        } else if self.model.calendar_event.max_invites == 0 {
            return;
        } else if self.model.calendar_event.max_invites > MAX_INVITES {
            self.error_with(
                "CALENDAR_ERROR_INVITES_EXCEEDED",
                ErrorArg::Number(i64::from(MAX_INVITES)),
            );
            return;
        }
        let Some(at) = minutes(time) else {
            self.error("CALENDAR_ERROR_INVALID_TIME");
            return;
        };
        if self.now().is_some_and(|now| at <= now) {
            self.error("CALENDAR_ERROR_EVENT_TIME_PASSED");
            return;
        }
        let mut body = Vec::new();
        self.put_event(&mut body);
        if self.flags() & ANNOUNCEMENT == 0 {
            let invitees = &self.model.calendar_event.invitees;
            body.extend((invitees.len() as u32).to_le_bytes());
            for invitee in invitees {
                put_guid(&mut body, invitee.guid);
                body.push(invitee.status);
                body.push(invitee.rank);
            }
        }
        if self.send(CMSG_CALENDAR_ADD_EVENT, body) {
            self.store.last_event = Some(self.model.now);
            self.set_pending(true);
        }
    }

    /// `CGCalendar::UpdateEvent`.
    fn update_event(&mut self) {
        if self.store.pending || !self.store.exists || self.store.is_new {
            return;
        }
        if !self.can_edit() {
            self.error("CALENDAR_ERROR_PERMISSIONS");
            return;
        }
        if !std::mem::take(&mut self.store.changed) {
            return;
        }
        let at = minutes(self.model.calendar_event.time);
        if matches!((at, self.now()), (Some(at), Some(now)) if at <= now) {
            self.error("CALENDAR_ERROR_EVENT_PASSED");
            return;
        }
        let mut body = Vec::new();
        body.extend(self.model.calendar_event.event_id.to_le_bytes());
        body.extend(self.store.moderator_invite.to_le_bytes());
        self.put_event(&mut body);
        self.send_and_wait(CMSG_CALENDAR_UPDATE_EVENT, body);
    }

    /// `CGCalendar::RemoveEvent`: delete the event, or only leave one the player may not edit.
    fn remove_event(&mut self) {
        if self.store.pending || !self.store.exists || self.store.is_new {
            return;
        }
        if !self.can_edit() {
            let own = self.own();
            let invitees = &self.model.calendar_event.invitees;
            if let Some(index) = invitees.iter().position(|i| own != 0 && i.guid == own) {
                self.remove_invite(index);
            }
            return;
        }
        if !self.is_moderator() {
            self.error("CALENDAR_ERROR_PERMISSIONS");
            return;
        }
        let mut body = Vec::new();
        body.extend(self.model.calendar_event.event_id.to_le_bytes());
        body.extend(self.store.moderator_invite.to_le_bytes());
        body.push(u8::from(self.flags() & GUILD_KINDS != 0));
        self.send_and_wait(CMSG_CALENDAR_REMOVE_EVENT, body);
    }

    /// `CGCalendar::Invite`: by name, which the server looks up.
    fn invite(&mut self, name: &str) {
        if self.store.pending || !self.is_moderator() {
            return;
        }
        if !self.since(self.store.last_invite, INVITE_THROTTLE) {
            self.error("CALENDAR_ERROR_INVITE_THROTTLED");
            return;
        }
        if self.flags() & ANNOUNCEMENT != 0 {
            self.error("CALENDAR_ERROR_INVITES_DISABLED");
            return;
        }
        if self.model.calendar_event.invitees.len() >= MAX_INVITES as usize {
            self.error_with(
                "CALENDAR_ERROR_INVITES_EXCEEDED",
                ErrorArg::Number(i64::from(MAX_INVITES)),
            );
            return;
        }
        let name = name_case(name.trim());
        if name.is_empty() {
            return;
        }
        let invitees = &self.model.calendar_event.invitees;
        if invitees.iter().any(|i| self.name_of(i) == name) {
            self.error_with(
                "CALENDAR_ERROR_ALREADY_INVITED_TO_EVENT_S",
                ErrorArg::Text(name),
            );
            return;
        }
        let mut body = Vec::new();
        body.extend(self.model.calendar_event.event_id.to_le_bytes());
        body.extend(self.store.moderator_invite.to_le_bytes());
        put_text(&mut body, &name);
        body.push(u8::from(self.store.is_new));
        body.push(u8::from(self.flags() & GUILD_EVENT != 0));
        if self.send(CMSG_CALENDAR_EVENT_INVITE, body) {
            self.store.last_invite = Some(self.model.now);
            self.set_pending(true);
        }
    }

    /// `CGCalendar::RemoveInvite`.
    fn remove_invite(&mut self, index: usize) {
        if self.store.pending || !self.store.exists {
            return;
        }
        let Some(invitee) = self.model.calendar_event.invitees.get(index).cloned() else {
            return;
        };
        if invitee.rank == CREATOR {
            self.error("CALENDAR_ERROR_DELETE_CREATOR_FAILED");
            return;
        }
        if invitee.guid != self.own() && !self.is_moderator() {
            self.error("CALENDAR_ERROR_PERMISSIONS");
            return;
        }
        if self.store.is_new {
            self.event().invitees.remove(index);
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
            return;
        }
        let mut body = Vec::new();
        put_guid(&mut body, invitee.guid);
        body.extend(invitee.invite_id.to_le_bytes());
        body.extend(self.store.moderator_invite.to_le_bytes());
        body.extend(self.model.calendar_event.event_id.to_le_bytes());
        self.send_and_wait(CMSG_CALENDAR_EVENT_REMOVE_INVITE, body);
    }

    /// `CGCalendarEvent::CanSetInviteStatus`.
    fn can_set_status(&self, index: usize, status: u8) -> bool {
        let Some(invitee) = self.model.calendar_event.invitees.get(index) else {
            return false;
        };
        self.is_moderator()
            && (1..=8).contains(&status)
            && !matches!(status, SIGNED_UP | NOT_SIGNED_UP)
            && !(self.flags() & GUILD_EVENT != 0 && matches!(status, ACCEPTED | DECLINED))
            && status != invitee.status
    }

    /// The gate of the two invite setters: an editor, and no action pending on a saved event.
    fn may_set_invites(&self) -> bool {
        self.can_edit() && (self.store.is_new || !self.store.pending)
    }

    /// `CMSG_CALENDAR_EVENT_STATUS` and `CMSG_CALENDAR_EVENT_MODERATOR_STATUS`.
    fn send_invite_change(&mut self, opcode: u16, index: usize, value: u8) {
        let event = &self.model.calendar_event;
        let invitee = &event.invitees[index];
        let mut body = Vec::new();
        put_guid(&mut body, invitee.guid);
        body.extend(event.event_id.to_le_bytes());
        body.extend(invitee.invite_id.to_le_bytes());
        body.extend(self.store.moderator_invite.to_le_bytes());
        body.extend(u32::from(value).to_le_bytes());
        self.send(opcode, body);
    }

    fn set_status(&mut self, index: usize, status: u8) {
        if !self.may_set_invites() || !self.can_set_status(index, status) {
            return;
        }
        if self.store.is_new {
            self.event().invitees[index].status = status;
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
        } else {
            self.send_invite_change(CMSG_CALENDAR_EVENT_STATUS, index, status);
        }
    }

    /// `CGCalendarEvent::CanModerate`: who signed up to a guild event can, an outsider invited to
    /// one cannot.
    fn can_moderate(&mut self, index: usize) -> bool {
        let Some(invitee) = self.model.calendar_event.invitees.get(index) else {
            return false;
        };
        if self.flags() & GUILD_EVENT != 0 && !invitee.guild_member {
            self.error("CALENDAR_ERROR_NO_MODERATOR");
            return false;
        }
        true
    }

    fn set_moderator(&mut self, index: usize, rank: u8) {
        if !self.may_set_invites() {
            return;
        }
        if !self.is_moderator() {
            self.error("CALENDAR_ERROR_PERMISSIONS");
            return;
        }
        if !self.can_moderate(index) || self.model.calendar_event.invitees[index].rank == rank {
            return;
        }
        if self.store.is_new {
            self.event().invitees[index].rank = rank;
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
        } else {
            self.send_invite_change(CMSG_CALENDAR_EVENT_MODERATOR_STATUS, index, rank);
        }
    }

    /// The current event is one of the player's own guild, which is signed up to.
    fn own_guild_event(&self) -> bool {
        self.flags() & GUILD_EVENT != 0
            && self
                .model
                .unit("player")
                .is_some_and(|player| player.guild_id == self.store.guild_id)
    }

    fn own_invite(&self) -> Option<&CalendarInviteeState> {
        let own = self.own();
        self.model
            .calendar_event
            .invitees
            .iter()
            .find(|invitee| own != 0 && invitee.guid == own)
    }

    /// `CGCalendar::InviteRSVP`.
    fn answer(&mut self, status: u8) {
        if self.store.pending || !self.store.exists || self.store.is_new {
            return;
        }
        let event_id = self.model.calendar_event.event_id;
        if self.own_guild_event() {
            if status == TENTATIVE {
                self.request_and_wait(WrathCalendarRequest::SignUp {
                    event_id,
                    tentative: true,
                });
            }
            return;
        }
        let guild_event = self.flags() & GUILD_EVENT != 0;
        let Some(invite_id) = self
            .own_invite()
            .filter(|invite| !(guild_event && invite.guild_member))
            .map(|invite| invite.invite_id)
        else {
            return;
        };
        self.request_and_wait(WrathCalendarRequest::Rsvp {
            event_id,
            invite_id,
            status,
        });
    }

    /// `CGCalendar::EventSignUp`.
    fn sign_up(&mut self) {
        if self.store.pending
            || !self.store.exists
            || self.store.is_new
            || self.flags() & GUILD_EVENT == 0
            || self.own_invite().is_some()
        {
            return;
        }
        let event_id = self.model.calendar_event.event_id;
        self.request_and_wait(WrathCalendarRequest::SignUp {
            event_id,
            tentative: false,
        });
    }

    /// `CGCalendar::GuildFilter` and `ArenaTeam`: ask who a new event's mass invite finds.
    fn mass_invite(&mut self, opcode: u16, body: Vec<u8>) {
        if self.store.pending
            || !self.store.exists
            || !self.store.is_new
            || self.flags() & GUILD_KINDS != 0
        {
            return;
        }
        self.send_and_wait(opcode, body);
    }

    // ── Names and order ──────────────────────────────────────────────────────────────────────

    fn name_of(&self, invitee: &CalendarInviteeState) -> String {
        if !invitee.name.is_empty() {
            return invitee.name.clone();
        }
        self.store
            .identities
            .get(&invitee.guid)
            .map_or_else(String::new, |identity| identity.name.clone())
    }

    /// List the players shown without a name, for the app to ask.
    fn want_names(&mut self) {
        let mut wanted: Vec<u64> = self
            .model
            .calendar_event
            .invitees
            .iter()
            .map(|invitee| invitee.guid)
            .collect();
        wanted.push(self.store.creator);
        if let Some(state) = self.model.calendar.as_ref() {
            let own = own_guid(self.model);
            wanted.extend(
                state
                    .events
                    .iter()
                    .filter(|row| row.flags & SERVER_KINDS != 0)
                    .map(|row| row_facts(state, row, own, None).sender),
            );
        }
        wanted.retain(|guid| *guid != 0 && !self.store.identities.contains_key(guid));
        wanted.sort_unstable();
        wanted.dedup();
        self.store.unnamed = wanted;
    }

    /// `CGCalendarEvent::SortInvites`: by the criterion, then by name.
    fn sort(&mut self) {
        let mut invitees = std::mem::take(&mut self.event().invitees);
        let party: HashSet<u64> = self.model.party.members.iter().map(|m| m.guid).collect();
        let own = self.own();
        let key = |invitee: &CalendarInviteeState| {
            let name = self.name_of(invitee).to_lowercase();
            let (number, text) = match self.store.sort {
                Sort::Name => (0, String::new()),
                Sort::Level => (u32::from(invitee.level), String::new()),
                Sort::Class => {
                    let identity = self.store.identities.get(&invitee.guid);
                    (0, class_names(self.model, identity).0)
                }
                Sort::Status => {
                    let order = STATUS_ORDER.get(usize::from(invitee.status));
                    (u32::from(*order.unwrap_or(&u8::MAX)), String::new())
                }
                Sort::Party => {
                    let mine = invitee.guid == own || party.contains(&invitee.guid);
                    (u32::from(!mine), String::new())
                }
                Sort::Notes => (0, invitee.text.to_lowercase()),
            };
            (number, text, name)
        };
        invitees.sort_by_cached_key(key);
        if self.store.reverse {
            invitees.reverse();
        }
        self.event().invitees = invitees;
    }

    // ── The month grid ───────────────────────────────────────────────────────────────────────

    /// Count the invites waiting for an answer again.
    fn recount(&mut self) -> bool {
        let (own, now) = (self.own(), self.now());
        let Some(state) = self.model.calendar.as_mut() else {
            return false;
        };
        let count = state
            .events
            .iter()
            .filter(|row| row_facts(state, row, own, now).pending)
            .count();
        let changed = count != state.pending_invites;
        state.pending_invites = count;
        changed
    }

    /// The grid changed: its rows, and the pending count when that moved with them.
    fn grid_changed(&mut self) {
        if self.recount() {
            self.fire("CALENDAR_UPDATE_PENDING_INVITES", Vec::new());
        }
        self.fire("CALENDAR_UPDATE_EVENT_LIST", Vec::new());
        self.want_names();
    }

    /// Forget an event everywhere it is remembered, and close its window.
    fn forget(&mut self, event_id: u64) {
        if self.store.selected == event_id {
            self.store.selected = 0;
        }
        if self.store.context == event_id {
            self.store.context = 0;
        }
        if event_id != 0 && self.is_current(event_id) {
            self.close();
            self.fire("CALENDAR_CLOSE_EVENT", Vec::new());
        }
        let Some(state) = self.model.calendar.as_mut() else {
            return;
        };
        let rows = state.events.len();
        state.events.retain(|row| row.event_id != event_id);
        state.invites.retain(|invite| invite.event_id != event_id);
        if state.events.len() != rows {
            self.grid_changed();
        }
    }

    /// Change the player's own invite on the grid.
    fn own_row_invite(&mut self, event_id: u64, change: impl FnOnce(&mut CalendarInviteRow)) {
        if let Some(invite) = self.model.calendar.as_mut().and_then(|state| {
            state
                .invites
                .iter_mut()
                .find(|invite| invite.event_id == event_id)
        }) {
            change(invite);
        }
    }

    fn set_own_row_invite(&mut self, row: CalendarInviteRow) {
        if let Some(state) = self.model.calendar.as_mut() {
            state
                .invites
                .retain(|invite| invite.event_id != row.event_id);
            state.invites.push(row);
        }
    }

    // ── What the server says ─────────────────────────────────────────────────────────────────

    fn notice(&mut self, notice: CalendarNotice) {
        let clears = match &notice {
            CalendarNotice::Invite { clear, .. }
            | CalendarNotice::InviteRemoved { clear, .. }
            | CalendarNotice::Status { clear, .. }
            | CalendarNotice::Removed { clear, .. }
            | CalendarNotice::Updated { clear, .. }
            | CalendarNotice::Moderator { clear, .. } => *clear,
            CalendarNotice::InviteAlert { .. }
            | CalendarNotice::InviteRemovedAlert { .. }
            | CalendarNotice::Refused { .. } => false,
            CalendarNotice::Event { .. }
            | CalendarNotice::NumPending(_)
            | CalendarNotice::MassInvite(_)
            | CalendarNotice::ClearPending => true,
        };
        match notice {
            CalendarNotice::Event {
                kind,
                creator,
                guild_id,
                lockout,
                event,
            } => self.on_event(kind, creator, guild_id, lockout, *event),
            CalendarNotice::Invite {
                event_id, invitee, ..
            } => self.on_invite(event_id, invitee),
            CalendarNotice::InviteRemoved {
                event_id,
                guid,
                flags,
                ..
            } => self.on_invite_removed(event_id, guid, flags),
            CalendarNotice::Status {
                event_id,
                guid,
                status,
                status_time,
                ..
            } => self.on_status(event_id, guid, status, status_time),
            CalendarNotice::InviteAlert { event, invite } => self.on_invite_alert(event, invite),
            CalendarNotice::InviteRemovedAlert { event_id } => {
                self.on_invite_removed_alert(event_id);
            }
            CalendarNotice::Removed { event_id, .. } => {
                if self
                    .store
                    .clipboard
                    .is_some_and(|clipboard| clipboard.event_id == event_id)
                {
                    self.store.clipboard = None;
                }
                self.forget(event_id);
            }
            CalendarNotice::Updated { event, lockout, .. } => self.on_updated(*event, lockout),
            CalendarNotice::Moderator {
                event_id,
                guid,
                rank,
                ..
            } => self.on_moderator(event_id, guid, rank),
            CalendarNotice::NumPending(pending) => {
                if self.model.calendar_pending.replace(pending) != Some(pending) {
                    self.fire("CALENDAR_UPDATE_PENDING_INVITES", Vec::new());
                }
            }
            CalendarNotice::Refused { error, param } => self.on_refused(error, param),
            CalendarNotice::MassInvite(found) => self.on_mass_invite(found),
            CalendarNotice::ClearPending => {}
        }
        if clears {
            self.set_pending(false);
        }
    }

    /// `CGCalendar::ProcessGetEvent`.
    fn on_event(
        &mut self,
        kind: u8,
        creator: u64,
        guild_id: u32,
        lockout: u32,
        event: CalendarEventState,
    ) {
        let (event_id, flags) = (event.event_id, event.flags);
        self.adopt(event, creator);
        self.store.guild_id = guild_id;
        self.store.lockout = lockout;
        self.store.moderator_invite = self
            .own_invite()
            .filter(|invite| invite.rank != 0)
            .map_or(0, |invite| invite.invite_id);
        self.sort();
        if kind != 0 {
            self.fire("CALENDAR_NEW_EVENT", vec![ScriptValue::Bool(kind == 2)]);
            return;
        }
        self.store.selected = event_id;
        self.fire(
            "CALENDAR_OPEN_EVENT",
            vec![ScriptValue::Str(calendar_type_string(flags).to_string())],
        );
    }

    /// `CGCalendar::ProcessInvite`. A new event's invites answer with the event id 0.
    fn on_invite(&mut self, event_id: u64, mut invitee: CalendarInviteeState) {
        if invitee.guild_member && invitee.guid == self.own() && self.row(event_id).is_some() {
            self.set_own_row_invite(CalendarInviteRow {
                event_id,
                invite_id: invitee.invite_id,
                status: invitee.status,
                rank: 0,
                invite_type: 1,
                inviter: 0,
            });
            self.grid_changed();
        }
        if !self.is_current(event_id) {
            return;
        }
        if invitee.guid == self.own() && !invitee.guild_member {
            invitee.rank = CREATOR;
        }
        let guid = invitee.guid;
        self.event().invitees.retain(|held| held.guid != guid);
        self.event().invitees.push(invitee);
        self.sort();
        self.want_names();
        self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
    }

    /// `CGCalendar::ProcessInviteRemoved`. The reference marks the grid row not signed up whoever
    /// left; here only the player's own sign-up changes it.
    fn on_invite_removed(&mut self, event_id: u64, guid: u64, flags: u32) {
        if flags & GUILD_EVENT != 0 && guid == self.own() {
            if let Some(state) = self.model.calendar.as_mut() {
                state.invites.retain(|invite| invite.event_id != event_id);
            }
            if self.row(event_id).is_some() {
                self.grid_changed();
            }
        }
        if self.is_current(event_id) {
            self.event().invitees.retain(|held| held.guid != guid);
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
        }
    }

    /// `CGCalendar::ProcessInviteStatus`.
    fn on_status(&mut self, event_id: u64, guid: u64, status: u8, status_time: u32) {
        if guid == self.own() && self.row(event_id).is_some() {
            self.own_row_invite(event_id, |invite| invite.status = status);
            self.grid_changed();
        }
        if !self.is_current(event_id) {
            return;
        }
        if let Some(held) = self.event().invitees.iter_mut().find(|i| i.guid == guid) {
            held.status = status;
            if status_time != 0 {
                held.status_time = status_time;
            }
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
        }
    }

    /// `CGCalendar::ProcessInviteAlert`.
    fn on_invite_alert(&mut self, event: CalendarEventRow, mut invite: CalendarInviteRow) {
        if matches!(invite.status, SIGNED_UP | NOT_SIGNED_UP) {
            invite.invite_type = 1;
        }
        let Some(state) = self.model.calendar.as_mut() else {
            // The grid is not loaded: the invite shows as a count until it is.
            if invite.status == 0 && event.flags & ANNOUNCEMENT == 0 {
                self.fire("CALENDAR_UPDATE_PENDING_INVITES", Vec::new());
            }
            return;
        };
        state.events.retain(|row| row.event_id != event.event_id);
        state.invites.retain(|held| held.event_id != event.event_id);
        if event.flags & ANNOUNCEMENT == 0 {
            state.invites.push(invite);
        }
        state.events.push(event);
        self.grid_changed();
    }

    /// `CGCalendar::ProcessInviteRemovedAlert`: a guild event stays, not signed up to; any other
    /// goes with the invite.
    fn on_invite_removed_alert(&mut self, event_id: u64) {
        let row = self.row(event_id).cloned();
        let signup = row
            .as_ref()
            .is_some_and(|row| row.flags & GUILD_EVENT != 0 && self.facts(row).signup);
        if !signup {
            self.forget(event_id);
            return;
        }
        if let Some(state) = self.model.calendar.as_mut() {
            state.invites.retain(|invite| invite.event_id != event_id);
        }
        if self.is_current(event_id) {
            let own = self.own();
            self.event().invitees.retain(|held| held.guid != own);
            self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
        }
        self.grid_changed();
    }

    /// `CGCalendar::ProcessEventUpdatedAlert` and `CGCalendarEvent::ProcessUpdateEvent`.
    fn on_updated(&mut self, changed: CalendarEventState, lockout: u32) {
        if let Some(row) = self.row(changed.event_id) {
            row.title = changed.title.clone();
            row.flags = changed.flags;
            row.event_type = u32::from(changed.event_type);
            row.dungeon_id = changed.dungeon_id;
            row.time = changed.time;
            self.grid_changed();
        }
        if !self.is_current(changed.event_id) {
            return;
        }
        let event = self.event();
        event.title = changed.title;
        event.description = changed.description;
        event.event_type = changed.event_type;
        event.repeat = changed.repeat;
        event.max_invites = changed.max_invites;
        event.dungeon_id = changed.dungeon_id;
        event.flags = changed.flags;
        event.time = changed.time;
        self.store.lockout = lockout;
        self.fire("CALENDAR_UPDATE_EVENT", Vec::new());
    }

    /// `CGCalendar::ProcessInviteModeratorStatusAlert`.
    fn on_moderator(&mut self, event_id: u64, guid: u64, rank: u8) {
        let own = guid == self.own();
        if self.is_current(event_id) {
            let invite = self
                .event()
                .invitees
                .iter_mut()
                .find(|invitee| invitee.guid == guid)
                .map(|invitee| {
                    invitee.rank = rank;
                    invitee.invite_id
                });
            if let Some(invite_id) = invite {
                if own {
                    self.store.moderator_invite = if rank == MODERATOR { invite_id } else { 0 };
                }
                self.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
            }
        }
        if own {
            self.own_row_invite(event_id, |invite| invite.rank = rank);
            self.fire("CALENDAR_UPDATE_EVENT_LIST", Vec::new());
        }
    }

    /// `Packet_SMSG_CALENDAR_COMMAND_RESULT` (`Player_C.cpp`). A code it has no line for still
    /// ends the pending action, which nothing else would.
    fn on_refused(&mut self, error: u32, param: Option<String>) {
        let name = ErrorArg::Text(param.unwrap_or_default());
        let (key, arg) = match error {
            0 => return,
            1 => (
                "CALENDAR_ERROR_GUILD_EVENTS_EXCEEDED",
                ErrorArg::Number(100),
            ),
            2 => ("CALENDAR_ERROR_EVENTS_EXCEEDED", ErrorArg::Number(30)),
            3 => ("CALENDAR_ERROR_SELF_INVITES_EXCEEDED", ErrorArg::None),
            4 => ("CALENDAR_ERROR_OTHER_INVITES_EXCEEDED", name),
            5 => ("CALENDAR_ERROR_PERMISSIONS", ErrorArg::None),
            6 => ("CALENDAR_ERROR_EVENT_INVALID", ErrorArg::None),
            7 => ("CALENDAR_ERROR_NOT_INVITED", ErrorArg::None),
            8 => ("CALENDAR_ERROR_INTERNAL", ErrorArg::None),
            9 => ("ERR_GUILD_PLAYER_NOT_IN_GUILD", ErrorArg::None),
            10 => ("CALENDAR_ERROR_ALREADY_INVITED_TO_EVENT_S", name),
            11 => ("PLAYER_NOT_FOUND", ErrorArg::None),
            12 => ("CALENDAR_ERROR_NOT_ALLIED", ErrorArg::None),
            13 => ("ERR_IGNORING_YOU_S", name),
            14 => ("CALENDAR_ERROR_INVITES_EXCEEDED", ErrorArg::Number(100)),
            16 => ("CALENDAR_ERROR_INVALID_DATE", ErrorArg::None),
            17 => ("CALENDAR_ERROR_INVALID_TIME", ErrorArg::None),
            19 => ("CALENDAR_ERROR_NEEDS_TITLE", ErrorArg::None),
            20 => ("CALENDAR_ERROR_EVENT_PASSED", ErrorArg::None),
            21 => ("CALENDAR_ERROR_EVENT_LOCKED", ErrorArg::None),
            22 => ("CALENDAR_ERROR_DELETE_CREATOR_FAILED", ErrorArg::None),
            24 => ("ERR_SYSTEM_DISABLED", ErrorArg::None),
            25 => ("ERR_RESTRICTED_ACCOUNT", ErrorArg::None),
            26 => ("CALENDAR_ERROR_ARENA_EVENTS_EXCEEDED", ErrorArg::None),
            27 => ("CALENDAR_ERROR_RESTRICTED_LEVEL", ErrorArg::None),
            28 => ("ERR_USER_SQUELCHED", ErrorArg::None),
            29 => ("CALENDAR_ERROR_NO_INVITE", ErrorArg::None),
            36 => ("CALENDAR_ERROR_EVENT_WRONG_SERVER", ErrorArg::None),
            37 => ("CALENDAR_ERROR_INVITE_WRONG_SERVER", ErrorArg::None),
            38 => ("CALENDAR_ERROR_NO_GUILD_INVITES", ErrorArg::None),
            39 => ("CALENDAR_ERROR_INVALID_SIGNUP", ErrorArg::None),
            40 => ("CALENDAR_ERROR_NO_MODERATOR", ErrorArg::None),
            _ => {
                self.set_pending(false);
                return;
            }
        };
        self.error_with(key, arg);
    }

    /// `CGCalendarEvent::ProcessInitialInviteList`: the list becomes who the filter found, with
    /// the player as its creator.
    fn on_mass_invite(&mut self, found: Vec<(u64, u8)>) {
        if !self.store.exists {
            return;
        }
        let (own, level) = self
            .model
            .unit("player")
            .map_or((0, 0), |player| (player.guid, player.level.min(255) as u8));
        let mut invitees: Vec<CalendarInviteeState> = found
            .into_iter()
            .filter(|(guid, _)| *guid != own)
            .map(|(guid, level)| CalendarInviteeState {
                guid,
                level,
                ..CalendarInviteeState::default()
            })
            .collect();
        if own != 0 {
            invitees.push(CalendarInviteeState {
                guid: own,
                level,
                status: CONFIRMED,
                rank: CREATOR,
                ..CalendarInviteeState::default()
            });
        }
        self.event().invitees = invitees;
        self.store.moderator_invite = 1;
        self.store.is_new = true;
        self.store.sort = Sort::Status;
        self.store.reverse = false;
        self.sort();
        self.want_names();
        self.fire("CALENDAR_UPDATE_INVITE_LIST", vec![ScriptValue::Bool(true)]);
    }

    // ── The context menu ─────────────────────────────────────────────────────────────────────

    fn target(&self, event_id: u64) -> Option<Target> {
        let row = self
            .model
            .calendar
            .as_ref()?
            .events
            .iter()
            .find(|row| row.event_id == event_id && event_id != 0)?
            .clone();
        let facts = self.facts(&row);
        Some(Target {
            row,
            facts,
            part: None,
        })
    }

    fn target_at(&self, offset: i64, day: i64, index: i64) -> Option<Target> {
        let index = usize::try_from(index).ok()?;
        let rows = day_rows(self.model, Some(&*self.days), self.now(), offset, day);
        let DayRow { row, facts, part } = rows.into_iter().nth(index)?;
        Some(Target { row, facts, part })
    }

    /// The row the context menu is over.
    fn context_row(&self) -> Option<Target> {
        if self.store.context != NO_EVENT {
            return self.target(self.store.context);
        }
        let (offset, day, index) = self.context_place()?;
        self.target_at(offset, day, index)
    }

    fn context_place(&self) -> Option<(i64, i64, i64)> {
        let (event_id, held) = (self.store.context, &self.days.context);
        place_of(self.model, Some(&*self.days), self.now(), event_id, held)
    }

    /// Who may edit, delete or copy a grid row.
    fn can_edit_row(&self, target: &Target) -> bool {
        if target.row.flags & GUILD_KINDS != 0 {
            guild::can_edit_guild_event(self.model)
        } else {
            target.facts.moderator || target.facts.creator
        }
    }

    /// `CGCalendar::ContextMenuInviteRSVP`.
    fn answer_row(&mut self, target: &Target, status: u8) {
        if target.part.is_none()
            && !self.store.pending
            && !(target.row.flags & GUILD_EVENT != 0 && target.facts.signup)
        {
            self.request_and_wait(WrathCalendarRequest::Rsvp {
                event_id: target.row.event_id,
                invite_id: target.facts.invite_id,
                status,
            });
        }
    }

    /// `CGCalendar::ContextMenuEventSignUp`.
    fn sign_up_row(&mut self, target: &Target, tentative: bool) {
        if !self.store.pending && target.facts.status == NOT_SIGNED_UP {
            self.request_and_wait(WrathCalendarRequest::SignUp {
                event_id: target.row.event_id,
                tentative,
            });
        }
    }

    /// `CGCalendar::ContextMenuInviteRemove`.
    fn leave_row(&mut self, target: &Target) {
        if self.store.pending || self.own() == 0 {
            return;
        }
        let mut body = Vec::new();
        put_guid(&mut body, self.own());
        body.extend(target.facts.invite_id.to_le_bytes());
        body.extend(0u64.to_le_bytes());
        body.extend(target.row.event_id.to_le_bytes());
        self.send_and_wait(CMSG_CALENDAR_EVENT_REMOVE_INVITE, body);
    }

    /// `CGCalendar::ContextMenuEventRemove`.
    fn remove_row(&mut self, target: &Target) {
        if !self.can_edit_row(target) {
            self.error("CALENDAR_ERROR_PERMISSIONS");
            return;
        }
        if self.store.pending {
            return;
        }
        let mut body = Vec::new();
        body.extend(target.row.event_id.to_le_bytes());
        body.extend(target.facts.invite_id.to_le_bytes());
        body.extend(target.row.flags.to_le_bytes());
        self.send_and_wait(CMSG_CALENDAR_REMOVE_EVENT, body);
    }

    fn copy_row(&mut self, target: &Target) {
        if self.can_edit_row(target) {
            self.store.clipboard = Some(Clipboard {
                event_id: target.row.event_id,
                invite_id: target.facts.invite_id,
                time: target.row.time,
            });
        } else {
            self.error("CALENDAR_ERROR_PERMISSIONS");
        }
    }

    /// `CGCalendar::ContextMenuEventPaste`: the copied event on another day, at its own hour.
    fn paste(&mut self, offset: i64, day: i64) {
        let Some(clipboard) = self.store.clipboard.filter(|_| !self.store.pending) else {
            return;
        };
        if !self.since(self.store.last_event, EVENT_THROTTLE) {
            self.error("CALENDAR_ERROR_EVENT_THROTTLED");
            return;
        }
        let (month, year, _, _) = calendar_month(self.model.calendar.as_ref(), offset);
        let Some(time) = with_date(clipboard.time, month, day, year) else {
            return;
        };
        if !self.can_create_on(time) {
            return;
        }
        let mut body = Vec::new();
        body.extend(clipboard.event_id.to_le_bytes());
        body.extend(clipboard.invite_id.to_le_bytes());
        body.extend(time.to_le_bytes());
        if self.send(CMSG_CALENDAR_COPY_EVENT, body) {
            self.store.last_event = Some(self.model.now);
            self.set_pending(true);
        }
    }

    /// `CGCalendar::CanComplainAboutEvent`: a player's invite, from neither ourselves nor a friend.
    fn can_complain(&self, target: &Target) -> bool {
        let sender = target.facts.sender;
        let name = self.store.identities.get(&sender).map(|i| i.name.as_str());
        let friend = name.is_some_and(|name| {
            self.model
                .social
                .friends
                .iter()
                .any(|f| f.listed && f.name.as_deref() == Some(name))
        });
        target.row.flags & 0x6CC == 0 && sender != 0 && sender != self.own() && !friend
    }

    /// `CGCalendar::Complain`: the second report of one player only leaves the event.
    fn complain(&mut self, target: &Target) {
        if self.store.pending || !self.can_complain(target) {
            return;
        }
        if !self.store.complained.insert(target.facts.sender) {
            self.error("COMPLAINT_ADDED");
            self.leave_row(target);
            return;
        }
        let mut body = Vec::new();
        body.extend(target.facts.sender.to_le_bytes());
        body.extend(target.row.event_id.to_le_bytes());
        body.extend(target.facts.invite_id.to_le_bytes());
        self.send_and_wait(CMSG_CALENDAR_COMPLAIN, body);
    }
}

/// `GameCalendarGetMaxCreateDate`: the last day of the month twelve ahead.
fn last_create_date(today: i64) -> (i64, i64, i64) {
    let (month, _, year) = date_of(today);
    let year = (year + 1).min(30);
    (month, month_length(month, year) - 1, year)
}

/// A 1-based Lua index as a 0-based one; an index below 1 is past every list.
fn slot(index: i32) -> usize {
    usize::try_from(index)
        .ok()
        .and_then(|i| i.checked_sub(1))
        .unwrap_or(usize::MAX)
}

fn flag_value(set: bool) -> Value {
    if set {
        Value::Number(1.0)
    } else {
        Value::Nil
    }
}

fn text_value(lua: &Lua, text: &str) -> mlua::Result<Value> {
    Ok(Value::String(lua.create_string(text)?))
}

/// The text of a global string, or nothing.
fn global_value(lua: &Lua, key: &str) -> mlua::Result<Value> {
    text_value(lua, &crate::strings::global(lua, key).unwrap_or_default())
}

/// The six values of a packed time, 1-based as the date natives answer.
fn time_values(out: &mut Vec<Value>, packed: u32) {
    let (weekday, month, day, year, hour, minute) = wow_time_fields(packed);
    for value in [weekday + 1, month + 1, day + 1, year + 2000, hour, minute] {
        out.push(Value::Number(value as f64));
    }
}

/// The event a context native is about: the grid row its arguments name, else the one
/// `CalendarContextSelectEvent` chose, which must then exist.
fn context_target(
    lua: &Lua,
    args: &MultiValue,
    usage: &'static str,
) -> mlua::Result<Option<Target>> {
    let number = |i: usize| args.get(i).and_then(|v| is_number(lua, v.clone()));
    if let (Some(offset), Some(day), Some(index)) = (number(0), number(1), number(2)) {
        return Ok(act(lua, |c| {
            c.target_at(offset as i64, day as i64 - 1, index as i64 - 1)
        }));
    }
    act(lua, |c| c.context_row())
        .map(Some)
        .ok_or_else(|| mlua::Error::runtime(usage))
}

/// Register the natives, over the model's calendar.
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.set_app_data(CalendarStore::default());
    wrath_calendar_days::install(lua)?;
    install_reads(lua)?;
    install_edits(lua)?;
    install_invites(lua)?;
    install_context(lua)
}

fn install_reads(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // The dates the calendar opens on and creates on (`Calendar_Scripts.cpp`). With no snapshot
    // there is no today, and the two that count from it answer zeros as `CalendarGetDate` does.
    g.set(
        "CalendarGetMinDate",
        lua.create_function(|_, ()| Ok(date_values(10, 23, 4)))?,
    )?;
    g.set(
        "CalendarGetMaxDate",
        lua.create_function(|_, ()| Ok(date_values(11, 30, 30)))?,
    )?;
    g.set(
        "CalendarGetMinHistoryDate",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| c.now()).map_or((0, 0, 0, 0), |now| {
                let (month, day, year) = date_of(now / 1440 - 14);
                date_values(month, day, year)
            }))
        })?,
    )?;
    g.set(
        "CalendarGetMaxCreateDate",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| c.now()).map_or((0, 0, 0, 0), |now| {
                let (month, day, year) = last_create_date(now / 1440);
                date_values(month, day, year)
            }))
        })?,
    )?;

    // CalendarIsActionPending(), CalendarCanAddEvent(), CalendarCanSendInvite().
    g.set(
        "CalendarIsActionPending",
        lua.create_function(|lua, ()| Ok(act(lua, |c| c.store.pending)))?,
    )?;
    g.set(
        "CalendarCanAddEvent",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                !c.store.pending && c.since(c.store.last_event, EVENT_THROTTLE)
            }))
        })?,
    )?;
    g.set(
        "CalendarCanSendInvite",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                !c.store.pending && c.since(c.store.last_invite, INVITE_THROTTLE)
            }))
        })?,
    )?;

    // CalendarGetEventInfo(): the current event's 25 values.
    g.set(
        "CalendarGetEventInfo",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let event = act(lua, |c| {
                c.store.exists.then(|| {
                    let event = c.model.calendar_event.clone();
                    let own = c.own_invite().map(|i| (i.status, i.guild_member));
                    let pending = c.target(event.event_id).map_or_else(
                        || own.is_some_and(|(status, _)| status == 0),
                        |target| target.facts.pending,
                    );
                    let texture = textures(c.model, event.event_type)
                        .iter()
                        .position(|d| i64::from(d.id) == i64::from(event.dungeon_id))
                        .map_or(0, |index| index + 1);
                    let creator = if event.creator_name.is_empty() {
                        let held = c.store.identities.get(&c.store.creator);
                        held.map_or_else(String::new, |identity| identity.name.clone())
                    } else {
                        event.creator_name.clone()
                    };
                    (event, own, pending, texture, creator, c.store.lockout)
                })
            });
            let mut out = Vec::with_capacity(25);
            let Some((event, own, pending, texture, creator, lockout)) = event else {
                out.extend([Value::Nil, Value::Nil, text_value(lua, "")?]);
                out.extend(std::iter::repeat_n(Value::Number(0.0), 16));
                out.extend([Value::Nil, Value::Nil, Value::Nil]);
                out.extend([Value::Number(0.0), Value::Number(0.0), text_value(lua, "")?]);
                return Ok(MultiValue::from_vec(out));
            };
            out.push(text_value(lua, &event.title)?);
            out.push(text_value(lua, &event.description)?);
            out.push(text_value(lua, &creator)?);
            out.push(Value::Number(f64::from(event.event_type) + 1.0));
            out.push(Value::Number(f64::from(event.repeat) + 1.0));
            out.push(Value::Number(f64::from(event.max_invites)));
            out.push(Value::Number(texture as f64));
            time_values(&mut out, event.time);
            time_values(&mut out, lockout);
            out.push(flag_value(event.flags & LOCKED != 0));
            out.push(flag_value(event.flags & AUTO_APPROVE != 0));
            out.push(flag_value(pending));
            let (status, kind) = match own {
                Some((status, member)) => (f64::from(status) + 1.0, if member { 2.0 } else { 1.0 }),
                None if event.flags & GUILD_EVENT != 0 => (f64::from(NOT_SIGNED_UP) + 1.0, 2.0),
                None => (0.0, 0.0),
            };
            out.push(Value::Number(status));
            out.push(Value::Number(kind));
            out.push(text_value(lua, calendar_type_string(event.flags))?);
            Ok(MultiValue::from_vec(out))
        })?,
    )?;

    // CalendarOpenEvent([-1,0,1], monthDay, index): the detail of an event the server holds is
    // asked for and opens with the answer; any other row opens here.
    g.set(
        "CalendarOpenEvent",
        lua.create_function(|lua, (offset, day, index): (Value, Value, Value)| {
            let usage = "Usage: CalendarOpenEvent([-1,0,1], monthDay, index)";
            let offset = i64::from(number_arg(lua, offset, usage)?);
            let day = i64::from(number_arg(lua, day, usage)?) - 1;
            let index = i64::from(number_arg(lua, index, usage)?) - 1;
            act(lua, |c| {
                let Some(target) = c.target_at(offset, day, index).filter(|_| !c.store.pending)
                else {
                    return;
                };
                let event_id = target.row.event_id;
                if let Some(part) = target.part {
                    c.store.selected = NO_EVENT;
                    c.days.selected = Some((part.identity, target.row.time));
                } else if target.row.flags & SERVER_KINDS != 0 {
                    c.request_and_wait(WrathCalendarRequest::GetEvent { event_id });
                    return;
                } else {
                    c.store.selected = event_id;
                }
                let kind = calendar_type_string(target.row.flags).to_string();
                c.fire("CALENDAR_OPEN_EVENT", vec![ScriptValue::Str(kind)]);
            });
            Ok(())
        })?,
    )?;
    // CalendarCloseEvent(): the current event and the selection go, an unsaved one with them.
    g.set(
        "CalendarCloseEvent",
        lua.create_function(|lua, ()| {
            act(lua, |c| {
                c.store.selected = 0;
                c.close();
            });
            Ok(())
        })?,
    )?;

    // CalendarDefaultGuildFilter(): the account's level cap twice, and the lowest guild rank.
    g.set(
        "CalendarDefaultGuildFilter",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let expansion = usize::from(model.glue.account_expansion).min(2);
            let level = EXPANSION_LEVELS[expansion];
            Ok((level, level, model.guild.ranks.len() as i64))
        })?,
    )
}

fn install_edits(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // CalendarNewEvent(), CalendarNewGuildAnnouncement(), CalendarNewGuildEvent().
    for (name, flags) in [
        ("CalendarNewEvent", 0x1),
        ("CalendarNewGuildAnnouncement", ANNOUNCEMENT),
        ("CalendarNewGuildEvent", GUILD_EVENT),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, ()| {
                act(lua, |c| c.new_event(flags));
                Ok(())
            })?,
        )?;
    }
    // CalendarAddEvent(), CalendarUpdateEvent(): an addon may only send these from a click
    // (`CanPerformAction(19)`). CalendarRemoveEvent() has no such gate.
    g.set(
        "CalendarAddEvent",
        lua.create_function(|lua, ()| {
            if super::protected::can_perform_action(lua, 19, "CalendarAddEvent") {
                act(lua, |c| c.add_event());
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarUpdateEvent",
        lua.create_function(|lua, ()| {
            if super::protected::can_perform_action(lua, 19, "CalendarUpdateEvent") {
                act(lua, |c| c.update_event());
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarRemoveEvent",
        lua.create_function(|lua, ()| {
            act(lua, |c| c.remove_event());
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventHaveSettingsChanged",
        lua.create_function(|lua, ()| Ok(act(lua, |c| c.store.exists && c.store.changed)))?,
    )?;
    g.set(
        "CalendarEventCanEdit",
        lua.create_function(|lua, ()| Ok(act(lua, |c| c.can_edit())))?,
    )?;
    g.set(
        "CalendarEventIsModerator",
        lua.create_function(|lua, ()| Ok(act(lua, |c| c.is_moderator())))?,
    )?;
    g.set(
        "CalendarEventGetCalendarType",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                c.store.exists.then(|| calendar_type_string(c.flags()))
            }))
        })?,
    )?;

    // CalendarEventSetTitle(text) and SetDescription(text): anything but text is ignored.
    g.set(
        "CalendarEventSetTitle",
        lua.create_function(|lua, text: Value| {
            if let Some(text) = optional_string(lua, &text) {
                let text = scrubbed(&text, 31, false);
                act(lua, |c| {
                    c.edit(|event| std::mem::replace(&mut event.title, text.clone()) != text);
                });
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventSetDescription",
        lua.create_function(|lua, text: Value| {
            if let Some(text) = optional_string(lua, &text) {
                let text = scrubbed(&text, 255, true);
                act(lua, |c| {
                    c.edit(|event| std::mem::replace(&mut event.description, text.clone()) != text);
                });
            }
            Ok(())
        })?,
    )?;
    // CalendarEventSetType(type), SetRepeatOption(option), SetSize(size): a value outside the
    // list is ignored, as is anything but a number.
    g.set(
        "CalendarEventSetType",
        lua.create_function(|lua, value: Value| {
            let value = is_number(lua, value).map(|n| n as i64 - 1);
            if let Some(value) = value.filter(|n| (0..TYPES.len() as i64).contains(n)) {
                act(lua, |c| {
                    c.edit(|event| {
                        std::mem::replace(&mut event.event_type, value as u8) != value as u8
                    });
                });
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventSetRepeatOption",
        lua.create_function(|lua, value: Value| {
            let value = is_number(lua, value).map(|n| n as i64 - 1);
            if let Some(value) = value.filter(|n| (0..REPEATS.len() as i64).contains(n)) {
                act(lua, |c| {
                    c.edit(|event| {
                        std::mem::replace(&mut event.repeat, value as u8) != value as u8
                    });
                });
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventSetSize",
        lua.create_function(|lua, value: Value| {
            let value = is_number(lua, value).map(|n| n as i64);
            if let Some(value) = value.filter(|n| (2..=i64::from(u32::MAX)).contains(n)) {
                act(lua, |c| {
                    c.edit(|event| {
                        event.flags & GUILD_KINDS == 0
                            && std::mem::replace(&mut event.max_invites, value as u32)
                                != value as u32
                    });
                });
            }
            Ok(())
        })?,
    )?;

    // CalendarEventSetDate(month, day, year) and SetTime(hour, minute), and the raid lockout's
    // own pair, which a guild event has none of. One refused for any reason shows the bad-date
    // or bad-time line, as the reference does for a player who may not edit too.
    for (name, usage, lockout) in [
        (
            "CalendarEventSetDate",
            "Usage: CalendarEventSetDate(month, day, year)",
            false,
        ),
        (
            "CalendarEventSetLockoutDate",
            "Usage: CalendarEventSetLockoutDate(month, day, year)",
            true,
        ),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, (month, day, year): (Value, Value, Value)| {
                let month = i64::from(number_arg(lua, month, usage)?) - 1;
                let day = i64::from(number_arg(lua, day, usage)?) - 1;
                let year = i64::from(number_arg(lua, year, usage)?) - 2000;
                act(lua, |c| {
                    c.set_when(lockout, "CALENDAR_ERROR_INVALID_DATE", |packed| {
                        with_date(packed, month, day, year)
                    });
                });
                Ok(())
            })?,
        )?;
    }
    for (name, usage, lockout) in [
        (
            "CalendarEventSetTime",
            "Usage: CalendarEventSetTime(hour, minute)",
            false,
        ),
        (
            "CalendarEventSetLockoutTime",
            "Usage: CalendarEvenSettLockoutTime(hour, minute)",
            true,
        ),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, (hour, minute): (Value, Value)| {
                let hour = i64::from(number_arg(lua, hour, usage)?);
                let minute = i64::from(number_arg(lua, minute, usage)?);
                act(lua, |c| {
                    c.set_when(lockout, "CALENDAR_ERROR_INVALID_TIME", |packed| {
                        with_time(packed, hour, minute)
                    });
                });
                Ok(())
            })?,
        )?;
    }

    // The locked and auto-approve boxes.
    for (name, flag, set) in [
        ("CalendarEventSetLocked", LOCKED, true),
        ("CalendarEventClearLocked", LOCKED, false),
        ("CalendarEventSetAutoApprove", AUTO_APPROVE, true),
        ("CalendarEventClearAutoApprove", AUTO_APPROVE, false),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, ()| {
                act(lua, |c| {
                    c.edit(|event| {
                        let flags = if set {
                            event.flags | flag
                        } else {
                            event.flags & !flag
                        };
                        std::mem::replace(&mut event.flags, flags) != flags
                    });
                });
                Ok(())
            })?,
        )?;
    }

    // CalendarEventSetTextureID(index): the dungeon or raid the event is about, by its place in
    // CalendarEventGetTextures.
    g.set(
        "CalendarEventSetTextureID",
        lua.create_function(|lua, index: Value| {
            let index = number_arg(lua, index, "Usage: CalendarEventSetTextureID(textureIndex)")?;
            act(lua, |c| {
                let chosen = textures(c.model, c.model.calendar_event.event_type)
                    .get(slot(index))
                    .map(|dungeon| dungeon.id as i32);
                if let Some(id) = chosen {
                    c.edit(|event| std::mem::replace(&mut event.dungeon_id, id) != id);
                }
            });
            Ok(())
        })?,
    )?;
    // CalendarEventGetTextures(eventType): name, picture, expansion and difficulty of each raid
    // (type 1) or dungeon (type 2). A difficulty is named for raids only.
    g.set(
        "CalendarEventGetTextures",
        lua.create_function(|lua, event_type: Value| -> mlua::Result<MultiValue> {
            let usage = "Usage: CalendarEventGetTextures(eventType)";
            let event_type = match number_arg(lua, event_type, usage)? {
                1 => 0,
                2 => 1,
                _ => return Ok(MultiValue::new()),
            };
            let rows: Vec<_> = act(lua, |c| {
                textures(c.model, event_type)
                    .into_iter()
                    .map(|d| {
                        let difficulty = (event_type == 0).then(|| raid_difficulty_key(d));
                        (
                            d.name.clone(),
                            d.texture.clone(),
                            d.expansion_level,
                            difficulty.flatten(),
                        )
                    })
                    .collect()
            });
            let mut out = Vec::with_capacity(rows.len() * 4);
            for (name, texture, expansion, difficulty) in rows {
                out.push(text_value(lua, &name)?);
                out.push(text_value(lua, &texture)?);
                out.push(Value::Integer(i64::from(expansion)));
                out.push(match difficulty {
                    Some(key) => global_value(lua, &key)?,
                    None => text_value(lua, "")?,
                });
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;
    for (name, keys) in [
        ("CalendarEventGetTypes", TYPES),
        ("CalendarEventGetRepeatOptions", REPEATS),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, ()| {
                keys.iter()
                    .map(|key| global_value(lua, key))
                    .collect::<mlua::Result<Vec<_>>>()
                    .map(MultiValue::from_vec)
            })?,
        )?;
    }
    Ok(())
}

impl Calendar<'_> {
    /// `CGCalendar::SetEventDate` and its three siblings.
    fn set_when(
        &mut self,
        lockout: bool,
        error: &'static str,
        change: impl FnOnce(u32) -> Option<u32>,
    ) {
        let allowed = self.can_edit() && !(lockout && self.flags() & GUILD_KINDS != 0);
        let held = if lockout {
            self.store.lockout
        } else {
            self.model.calendar_event.time
        };
        let Some(packed) = change(held).filter(|_| allowed) else {
            self.error(error);
            return;
        };
        if packed != held {
            self.store.changed = true;
        }
        if lockout {
            self.store.lockout = packed;
        } else {
            self.model.calendar_event.time = packed;
        }
    }
}

fn install_invites(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    g.set(
        "CalendarEventGetNumInvites",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.calendar_event.invitees.len() as i64)
        })?,
    )?;
    // CalendarEventGetInvite(index): name, level, class, class file, status, role, whether it is
    // the player, invite type and note. A player not named yet has no class, as empty text.
    g.set(
        "CalendarEventGetInvite",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = number_arg(lua, index, "Usage: CalendarEventGetInvite(index)")?;
            let row = act(lua, |c| {
                let invitee = c.model.calendar_event.invitees.get(slot(index))?.clone();
                let identity = c.store.identities.get(&invitee.guid);
                let (class, file) = class_names(c.model, identity);
                let mine = invitee.guid != 0 && invitee.guid == c.own();
                Some((c.name_of(&invitee), class, file, mine, invitee))
            });
            let Some((name, class, file, mine, invitee)) = row else {
                return Ok(MultiValue::from_vec(vec![
                    Value::Nil,
                    Value::Number(0.0),
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                    Value::Boolean(false),
                    Value::Integer(0),
                    Value::Nil,
                ]));
            };
            let role = match invitee.rank {
                MODERATOR => "MODERATOR",
                CREATOR => "CREATOR",
                _ => "",
            };
            Ok(MultiValue::from_vec(vec![
                text_value(lua, &name)?,
                Value::Number(f64::from(invitee.level)),
                text_value(lua, &class)?,
                text_value(lua, &file)?,
                Value::Number(f64::from(invitee.status) + 1.0),
                text_value(lua, role)?,
                Value::Boolean(mine),
                Value::Number(if invitee.guild_member { 2.0 } else { 1.0 }),
                text_value(lua, &invitee.text)?,
            ]))
        })?,
    )?;
    // CalendarEventInvite("player"), CalendarEventRemoveInvite(index).
    g.set(
        "CalendarEventInvite",
        lua.create_function(|lua, name: Value| {
            if let Some(name) = optional_string(lua, &name) {
                act(lua, |c| c.invite(&name));
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventRemoveInvite",
        lua.create_function(|lua, index: Value| {
            let index = number_arg(lua, index, "Usage: CalendarEventRemoveInvite(index)")?;
            act(lua, |c| c.remove_invite(slot(index)));
            Ok(())
        })?,
    )?;
    // CalendarEventSelectInvite(index), CalendarEventGetSelectedInvite().
    g.set(
        "CalendarEventSelectInvite",
        lua.create_function(|lua, index: Value| {
            let index = number_arg(lua, index, "Usage: CalendarEventSelectInvite(index)")?;
            act(lua, |c| {
                if let Some(invitee) = c.model.calendar_event.invitees.get(slot(index)) {
                    c.store.selected_invite = invitee.guid;
                }
            });
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventGetSelectedInvite",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                let selected = c.store.selected_invite;
                let invitees = &c.model.calendar_event.invitees;
                invitees
                    .iter()
                    .position(|i| selected != 0 && i.guid == selected)
                    .map_or(0, |index| index as i64 + 1)
            }))
        })?,
    )?;

    // CalendarEventSetStatus(index, status) and GetStatusOptions(index): what an editor makes an
    // invite. The player's own answer is CalendarEventAvailable and its siblings.
    g.set(
        "CalendarEventSetStatus",
        lua.create_function(|lua, (index, status): (Value, Value)| {
            let usage = "Usage: CalendarEventSetStatus(index, status)";
            let index = number_arg(lua, index, usage)?;
            let status = number_arg(lua, status, usage)?;
            if let Ok(status) = u8::try_from(i64::from(status) - 1) {
                act(lua, |c| c.set_status(slot(index), status));
            }
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventGetStatusOptions",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = number_arg(lua, index, "Usage: CalendarEventGetStatusOptions(index)")?;
            let options: Vec<u8> = act(lua, |c| {
                if c.store.exists && !c.is_moderator() {
                    c.error("CALENDAR_ERROR_PERMISSIONS");
                }
                (0..9)
                    .filter(|status| c.can_set_status(slot(index), *status))
                    .collect()
            });
            let mut out = Vec::with_capacity(options.len() * 2);
            for status in options {
                out.push(Value::Integer(i64::from(status) + 1));
                out.push(global_value(lua, STATUSES[usize::from(status)])?);
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;
    // CalendarEventSetModerator(index), ClearModerator(index), CanModerate(index).
    for (name, usage, rank) in [
        (
            "CalendarEventSetModerator",
            "Usage: CalendarEventSetModerator(index)",
            MODERATOR,
        ),
        (
            "CalendarEventClearModerator",
            "Usage: CalendarEventClearModerator(index)",
            0,
        ),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, index: Value| {
                let index = number_arg(lua, index, usage)?;
                act(lua, |c| c.set_moderator(slot(index), rank));
                Ok(())
            })?,
        )?;
    }
    g.set(
        "CalendarEventCanModerate",
        lua.create_function(|lua, index: Value| {
            let index = number_arg(lua, index, "Usage: CalendarEventCanModerate(index)")?;
            Ok(act(lua, |c| c.store.exists && c.can_moderate(slot(index))))
        })?,
    )?;

    // CalendarEventSortInvites("criteria", reverse), CalendarEventGetInviteSortCriterion(). A
    // true `reverse`, which is also what leaving it out means, turns the order round.
    g.set(
        "CalendarEventSortInvites",
        lua.create_function(|lua, args: MultiValue| {
            let criterion = args
                .front()
                .and_then(|name| optional_string(lua, name))
                .ok_or_else(|| {
                    mlua::Error::runtime("Usage: CalendarEventSortInvites(\"criteria\", reverse)")
                })?;
            let toggle = bool_or_default(args.get(1), true);
            act(lua, |c| {
                if !c.store.exists {
                    return;
                }
                let sort = Sort::named(&criterion);
                let held = c.store.sort == sort && c.store.reverse;
                c.store.sort = sort;
                c.store.reverse = held != toggle;
                c.sort();
                c.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
            });
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventGetInviteSortCriterion",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                if c.store.exists {
                    (c.store.sort.name(), c.store.reverse)
                } else {
                    ("", false)
                }
            }))
        })?,
    )?;

    // The player's own answer: CalendarEventAvailable(), Tentative(), Decline() and SignUp().
    for (name, status) in [
        ("CalendarEventAvailable", ACCEPTED),
        ("CalendarEventTentative", TENTATIVE),
        ("CalendarEventDecline", DECLINED),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, ()| {
                act(lua, |c| c.answer(status));
                Ok(())
            })?,
        )?;
    }
    g.set(
        "CalendarEventSignUp",
        lua.create_function(|lua, ()| {
            act(lua, |c| c.sign_up());
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarEventHasPendingInvite",
        lua.create_function(|lua, ()| {
            Ok(act(lua, |c| {
                let event_id = c.model.calendar_event.event_id;
                c.target(event_id)
                    .is_some_and(|target| target.facts.pending)
            }))
        })?,
    )?;

    // CalendarMassInviteGuild(minLevel, maxLevel, minRank), CalendarMassInviteArenaTeam(index):
    // fill a new event's list; the server answers with who they found.
    g.set(
        "CalendarMassInviteGuild",
        lua.create_function(|lua, (low, high, rank): (Value, Value, Value)| {
            let usage = "Usage: CalendarMassInviteGuild(minLevel, maxLevel, minRank)";
            let low = number_arg(lua, low, usage)?;
            let high = number_arg(lua, high, usage)?;
            let rank = number_arg(lua, rank, usage)?;
            act(lua, |c| {
                if c.store.pending {
                    return;
                }
                if !c.model.guild.in_guild {
                    c.error("ERR_GUILD_PLAYER_NOT_IN_GUILD");
                    return;
                }
                let mut body = Vec::new();
                body.extend(low.to_le_bytes());
                body.extend(high.to_le_bytes());
                body.extend(rank.wrapping_sub(1).to_le_bytes());
                c.mass_invite(CMSG_CALENDAR_GUILD_FILTER, body);
            });
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarMassInviteArenaTeam",
        lua.create_function(|lua, index: Value| {
            let index = number_arg(lua, index, "Usage: CalendarNewArenaTeamEvent(index)")?;
            act(lua, |c| {
                let team = c
                    .model
                    .wrath_arena_teams
                    .slots
                    .get(slot(index))
                    .and_then(|team| team.as_ref())
                    .map(|team| team.team_id);
                if let Some(team) = team {
                    c.mass_invite(CMSG_CALENDAR_ARENA_TEAM, team.to_le_bytes().to_vec());
                }
            });
            Ok(())
        })?,
    )
}

fn install_context(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    g.set(
        "CalendarContextSelectEvent",
        lua.create_function(|lua, (offset, day, index): (Value, Value, Value)| {
            let usage = "Usage: CalendarContextSelectEvent([-1.0.1], monthDay, index)";
            let offset = i64::from(number_arg(lua, offset, usage)?);
            let day = i64::from(number_arg(lua, day, usage)?) - 1;
            let index = i64::from(number_arg(lua, index, usage)?) - 1;
            act(lua, |c| {
                let target = c.target_at(offset, day, index);
                c.store.context = match &target {
                    Some(target) if target.part.is_some() => NO_EVENT,
                    Some(target) => target.row.event_id,
                    None => 0,
                };
                c.days.context = target.and_then(|target| {
                    let part = target.part?;
                    Some((part.identity, target.row.time))
                });
            });
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarContextDeselectEvent",
        lua.create_function(|lua, ()| {
            act(lua, |c| c.store.context = 0);
            Ok(())
        })?,
    )?;
    g.set(
        "CalendarContextGetEventIndex",
        lua.create_function(|lua, ()| {
            Ok(
                act(lua, |c| c.context_place()).map_or((0, 0, 0), |(offset, day, index)| {
                    (offset, day + 1, index + 1)
                }),
            )
        })?,
    )?;

    // What a row is to the player.
    g.set(
        "CalendarContextInviteIsPending",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextInviteIsPending([-1.0.1], monthDay, index)";
            Ok(context_target(lua, &args, usage)?.is_some_and(|t| t.facts.pending))
        })?,
    )?;
    g.set(
        "CalendarContextInviteModeratorStatus",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextInviteModeratorStatus([-1.0.1], monthDay, index)";
            Ok(context_target(lua, &args, usage)?.and_then(|t| {
                if t.facts.creator {
                    Some("CREATOR")
                } else {
                    t.facts.moderator.then_some("MODERATOR")
                }
            }))
        })?,
    )?;
    g.set(
        "CalendarContextInviteStatus",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextInviteStatus([-1.0.1], monthDay, index)";
            let target = context_target(lua, &args, usage)?;
            Ok(target.map_or(0, |t| i64::from(t.facts.status) + 1))
        })?,
    )?;
    g.set(
        "CalendarContextInviteType",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextInviteType([-1.0.1], monthDay, index)";
            Ok(context_target(lua, &args, usage)?.map_or(0, |t| {
                if t.row.flags & GUILD_EVENT != 0 && t.facts.signup {
                    2
                } else {
                    1
                }
            }))
        })?,
    )?;
    g.set(
        "CalendarContextEventCanEdit",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextEventCanEdit([-1.0.1], monthDay, index)";
            let target = context_target(lua, &args, usage)?;
            Ok(target.is_some_and(|t| act(lua, |c| c.can_edit_row(&t))))
        })?,
    )?;
    g.set(
        "CalendarContextEventGetCalendarType",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextEventGetCalendarType([-1.0.1], monthDay, index)";
            let target = context_target(lua, &args, usage)?;
            Ok(target.map(|t| calendar_type_string(t.row.flags)))
        })?,
    )?;
    g.set(
        "CalendarContextEventCanComplain",
        lua.create_function(|lua, args: MultiValue| {
            let usage = "Usage: CalendarContextEventCanComplain([-1.0.1], monthDay, index)";
            let target = context_target(lua, &args, usage)?;
            Ok(target.is_some_and(|t| act(lua, |c| !c.store.pending && c.can_complain(&t))))
        })?,
    )?;

    // What the menu does to a row.
    type Verb = fn(&mut Calendar<'_>, &Target);
    let verbs: [(&str, &'static str, Verb); 8] = [
        (
            "CalendarContextInviteAvailable",
            "Usage: CalendarContextInviteAvailable([-1.0.1], monthDay, index)",
            |c, t| c.answer_row(t, ACCEPTED),
        ),
        (
            "CalendarContextInviteDecline",
            "Usage: CalendarContextInviteDecline([-1.0.1], monthDay, index)",
            |c, t| c.answer_row(t, DECLINED),
        ),
        (
            "CalendarContextInviteTentative",
            "Usage: Script_CalendarContextInviteTentative([-1.0.1], monthDay, index)",
            |c, t| {
                if t.row.flags & GUILD_EVENT != 0 && t.facts.signup {
                    c.sign_up_row(t, true);
                } else {
                    c.answer_row(t, TENTATIVE);
                }
            },
        ),
        (
            "CalendarContextInviteRemove",
            "Usage: CalendarContextInviteRemove([-1.0.1], monthDay, index)",
            |c, t| {
                if t.row.flags & (0x1 | GUILD_EVENT) != 0 {
                    c.leave_row(t);
                }
            },
        ),
        (
            "CalendarContextEventSignUp",
            "Usage: CalendarContextEventSignUp([-1.0.1], monthDay, index)",
            |c, t| {
                if t.row.flags & GUILD_EVENT != 0 {
                    c.sign_up_row(t, false);
                }
            },
        ),
        (
            "CalendarContextEventRemove",
            "Usage: Script_CalendarContextEventRemove([-1.0.1], monthDay, index)",
            |c, t| c.remove_row(t),
        ),
        (
            "CalendarContextEventCopy",
            "Usage: Script_CalendarContextEventCopy([-1.0.1], monthDay, index)",
            |c, t| c.copy_row(t),
        ),
        (
            "CalendarContextEventComplain",
            "Usage: CalendarContextEventComplain([-1.0.1], monthDay, index)",
            |c, t| c.complain(t),
        ),
    ];
    for (name, usage, verb) in verbs {
        g.set(
            name,
            lua.create_function(move |lua, args: MultiValue| {
                if let Some(target) = context_target(lua, &args, usage)? {
                    act(lua, |c| verb(c, &target));
                }
                Ok(())
            })?,
        )?;
    }
    g.set(
        "CalendarContextEventClipboard",
        lua.create_function(|lua, ()| Ok(act(lua, |c| c.store.clipboard.is_some())))?,
    )?;
    g.set(
        "CalendarContextEventPaste",
        lua.create_function(|lua, (offset, day): (Value, Value)| {
            let usage = "Usage: Script_CalendarContextEventPaste([-1.0.1], monthDay)";
            let offset = i64::from(number_arg(lua, offset, usage)?);
            let day = i64::from(number_arg(lua, day, usage)?) - 1;
            act(lua, |c| c.paste(offset, day));
            Ok(())
        })?,
    )
}

impl UiScript {
    /// Replace the calendar with a decoded `SMSG_CALENDAR_SEND_CALENDAR` snapshot. `revision`
    /// advances once per reply, so a second fetch replaces the first without appending rows.
    pub fn set_calendar(
        &mut self,
        server_time: u32,
        zone_time: u32,
        pending_invites: usize,
        revision: u64,
    ) {
        // The feed re-pushes the same snapshot every frame; a reply is its revision, so an
        // unchanged one must not wipe the rows the grid was filled with.
        if self
            .model_ref()
            .calendar
            .as_ref()
            .is_some_and(|calendar| calendar.revision == revision)
        {
            return;
        }
        act(&self.lua, |c| {
            // A later snapshot replaces the rows but keeps where the grid was scrolled, as the
            // reference's `m_absMonth` survives a list update.
            let abs_month = c.model.calendar.as_ref().and_then(|held| held.abs_month);
            c.model.calendar = Some(CalendarState {
                server_time,
                zone_time,
                pending_invites,
                revision,
                events: Vec::new(),
                invites: Vec::new(),
                abs_month,
                selected: None,
            });
            c.model.calendar_pending = None;
            c.store.clock = minutes(zone_time).map(|at| (at, c.model.now));
            c.set_pending(false);
        });
    }

    /// Fill the snapshot's event and invite rows, which the month grid reads. The snapshot itself
    /// must have arrived first; without one there is no date to place them against and the rows
    /// are dropped.
    pub fn set_calendar_rows(
        &mut self,
        events: Vec<CalendarEventRow>,
        invites: Vec<CalendarInviteRow>,
    ) {
        act(&self.lua, |c| {
            if let Some(calendar) = c.model.calendar.as_mut() {
                calendar.events = events;
                calendar.invites = invites;
                c.recount();
                c.want_names();
                c.fire("CALENDAR_UPDATE_EVENT_LIST", Vec::new());
                c.fire("CALENDAR_UPDATE_PENDING_INVITES", Vec::new());
            }
        });
    }

    /// Drop the calendar before the first reply and on a scope change.
    pub fn clear_calendar(&mut self) {
        self.model_mut().calendar = None;
    }

    /// Store the server's pending-invite count while the grid that would count them is not loaded.
    pub fn set_calendar_pending(&mut self, pending: u32) {
        self.model_mut().calendar_pending = Some(pending);
    }

    /// Take one server message and answer the events it signals, in order.
    pub fn calendar_notice(
        &mut self,
        notice: CalendarNotice,
    ) -> Vec<(&'static str, Vec<ScriptValue>)> {
        run(&self.lua, |c| c.notice(notice)).1
    }

    /// The players the calendar shows without a name, for the app to look up.
    pub fn calendar_unnamed(&self) -> Vec<u64> {
        self.lua
            .app_data_ref::<CalendarStore>()
            .map_or_else(Vec::new, |store| store.unnamed.clone())
    }

    /// Name players the calendar shows: guid, name, class and whether female. Answers the events
    /// for the lists they are in.
    pub fn name_calendar_players(
        &mut self,
        players: Vec<(u64, String, u8, bool)>,
    ) -> Vec<(&'static str, Vec<ScriptValue>)> {
        if players.is_empty() {
            return Vec::new();
        }
        run(&self.lua, |c| {
            let named: HashSet<u64> = players.iter().map(|(guid, ..)| *guid).collect();
            for (guid, name, class, female) in players {
                let identity = Identity {
                    name,
                    class,
                    female,
                };
                c.store.identities.insert(guid, identity);
            }
            c.store.unnamed.retain(|guid| !named.contains(guid));
            let invitees = &c.model.calendar_event.invitees;
            if invitees.iter().any(|i| named.contains(&i.guid)) {
                c.sort();
                c.fire("CALENDAR_UPDATE_INVITE_LIST", Vec::new());
            }
            if c.store.exists && !c.store.is_new && named.contains(&c.store.creator) {
                c.fire("CALENDAR_UPDATE_EVENT", Vec::new());
            }
            if c.model.calendar.is_some() {
                c.fire("CALENDAR_UPDATE_EVENT_LIST", Vec::new());
            }
        })
        .1
    }

    /// Forget the calendar's own state with the world it was about.
    pub(super) fn clear_calendar_store(&mut self) {
        self.lua.set_app_data(CalendarStore::default());
    }
}
