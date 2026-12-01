//! 3.3.5a Interactive Calendar (`Blizzard_Calendar`) UI state and Lua bindings.
//!
//! Pure UI VM layer: depends only on `Model`, projects decoded `SMSG_CALENDAR_SEND_CALENDAR` /
//! `SMSG_CALENDAR_SEND_EVENT` / alert / pending-invite snapshots, and queues outbound
//! `WrathScopedCommand::Calendar*` commands for `wrath_rune_calendar_feed` to drain.

use mlua::{Lua, MultiValue, Value};

use super::model::{Model, WrathScopedCommand};
use super::UiScript;

/// Unpack a 3.3.5a `WowTime` `u32` into `(year, month_1_12, day_1_31, hour_0_23, minute_0_59, weekday_1_7)`.
pub fn unpack_wow_time(packed: u32) -> (u32, u32, u32, u32, u32, u32) {
    let minute = packed & 0x3F;
    let hour = (packed >> 6) & 0x1F;
    let weekday = ((packed >> 11) & 0x07) + 1;
    let day = ((packed >> 14) & 0x3F) + 1;
    let month = ((packed >> 20) & 0x0F) + 1;
    let year = 2000 + ((packed >> 24) & 0x3F);
    (year, month, day, hour, minute, weekday)
}

/// Pack `(year, month_1_12, day_1_31, hour_0_23, minute_0_59)` into a 3.3.5a `WowTime` `u32`.
pub fn pack_wow_time(year: u32, month: u32, day: u32, hour: u32, minute: u32) -> u32 {
    let min = minute.min(59) & 0x3F;
    let hr = hour.min(23) & 0x1F;
    let d0 = day.saturating_sub(1).min(30) & 0x3F;
    let m0 = month.saturating_sub(1).min(11) & 0x0F;
    let y0 = year.saturating_sub(2000).min(63) & 0x3F;
    min | (hr << 6) | (d0 << 14) | (m0 << 20) | (y0 << 24)
}

/// Days in a Gregorian month (`month` is 1..=12).
fn days_in_month(year: u32, month: u32) -> u32 {
    match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 {
                29
            } else {
                28
            }
        }
        _ => 30,
    }
}

/// Day-of-week (`1 = Sunday .. 7 = Saturday`) for Gregorian `(year, month, day)` via Sakamoto's algorithm.
fn weekday_1_7(year: u32, month: u32, day: u32) -> u32 {
    const T: [u32; 12] = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4];
    let y = if month < 3 { year.saturating_sub(1) } else { year };
    let m_idx = (month.clamp(1, 12) - 1) as usize;
    ((y + y / 4 - y / 100 + y / 400 + T[m_idx] + day) % 7) + 1
}

/// One calendar event summary row for `CalendarGetNumDayEvents` / `CalendarGetDayEvent`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarEventSummaryView {
    pub event_id: u64,
    pub invite_id: u64,
    pub title: String,
    /// `0=Raid, 1=Dungeon, 2=PvP, 3=Meeting, 4=Other`.
    pub event_type: u32,
    pub event_time: u32,
    pub flags: u32,
    pub dungeon_id: i32,
    pub creator_guid: u64,
    pub creator_name: String,
    /// `"PLAYER"`, `"GUILD_EVENT"`, `"GUILD_ANNOUNCEMENT"`, `"HOLIDAY"`, `"RAID_LOCKOUT"`, `"RAID_RESET"`.
    pub calendar_type: String,
    pub invite_status: u8,
    pub mod_status: u8,
    pub invite_type: u8,
}

/// One invitee row inside the currently open calendar event (`SMSG_CALENDAR_SEND_EVENT`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarInviteView {
    pub invite_id: u64,
    pub invitee_guid: u64,
    pub name: String,
    pub level: u8,
    pub class_name: String,
    pub class_file: String,
    pub invite_status: u8,
    pub mod_status: u8,
    pub guild_member: bool,
    pub status_time: u32,
    pub text: String,
}

/// Active open or newly drafted calendar event (`CalendarGetEventInfo`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarOpenEventView {
    pub event_id: u64,
    pub self_invite_id: u64,
    pub is_new: bool,
    pub creator_guid: u64,
    pub creator_name: String,
    pub title: String,
    pub description: String,
    pub event_type: u8,
    pub repeatable: u8,
    pub max_size: u32,
    pub dungeon_id: i32,
    pub flags: u32,
    pub event_time: u32,
    pub lockout_time: u32,
    pub guild_id: u32,
    pub dirty: bool,
    pub invites: Vec<WrathCalendarInviteView>,
}

/// Holiday row projected from `SMSG_CALENDAR_SEND_CALENDAR`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarHolidayView {
    pub id: u32,
    pub name: String,
    pub description: String,
    pub texture: String,
    pub start_time: u32,
}

/// Raid lockout row projected from `SMSG_CALENDAR_SEND_CALENDAR`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarRaidLockoutView {
    pub map_id: u32,
    pub difficulty: u32,
    pub reset_time_secs: u32,
    pub instance_id: u64,
    pub name: String,
}

/// Full VM-side interactive Calendar state on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathCalendarUiState {
    pub server_time: u32,
    pub view_year: u32,
    pub view_month: u32,
    pub pending_invites: u32,
    pub events: Vec<WrathCalendarEventSummaryView>,
    pub holidays: Vec<WrathCalendarHolidayView>,
    pub raid_lockouts: Vec<WrathCalendarRaidLockoutView>,
    pub open_event: Option<WrathCalendarOpenEventView>,
    pub selected_invite: usize,
    pub list_revision: u64,
    pub open_event_revision: u64,
    pub invite_list_revision: u64,
    pub pending_revision: u64,
}

impl WrathCalendarUiState {
    fn ensure_view_month(&mut self) {
        if self.view_year == 0 || !(1..=12).contains(&self.view_month) {
            if self.server_time != 0 {
                let (y, m, _, _, _, _) = unpack_wow_time(self.server_time);
                self.view_year = y;
                self.view_month = m;
            } else {
                self.view_year = 2009;
                self.view_month = 1;
            }
        }
    }

    fn offset_month(&self, offset: i64) -> (u32, u32) {
        let base_year = if self.view_year == 0 { 2009 } else { self.view_year };
        let base_month = if (1..=12).contains(&self.view_month) {
            self.view_month
        } else {
            1
        };
        let total = i64::from(base_year) * 12 + i64::from(base_month - 1) + offset;
        let y = (total.div_euclid(12)).clamp(2000, 2063) as u32;
        let m = (total.rem_euclid(12) + 1) as u32;
        (y, m)
    }

    fn day_events(&self, month_offset: i64, day: u32) -> Vec<&WrathCalendarEventSummaryView> {
        let (target_y, target_m) = self.offset_month(month_offset);
        self.events
            .iter()
            .filter(|ev| {
                let (y, m, d, _, _, _) = unpack_wow_time(ev.event_time);
                y == target_y && m == target_m && d == day
            })
            .collect()
    }
}

fn mod_status_label(rank: u8) -> &'static str {
    match rank {
        2 => "CREATOR",
        1 => "MODERATOR",
        _ => "",
    }
}

fn truthy(v: &Value) -> bool {
    !matches!(v, Value::Nil | Value::Boolean(false))
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // ── Month & Date Navigation ──
    g.set(
        "CalendarGetMonth",
        lua.create_function(|lua, offset: Option<Value>| -> mlua::Result<MultiValue> {
            let off = offset
                .and_then(|v| lua.coerce_integer(v).ok().flatten())
                .unwrap_or(0);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_calendar_detail.ensure_view_month();
            let (year, month) = model.wrath_calendar_detail.offset_month(off);
            let num_days = days_in_month(year, month);
            let first_weekday = weekday_1_7(year, month, 1);
            Ok(MultiValue::from_vec(vec![
                Value::Integer(i64::from(month)),
                Value::Integer(i64::from(year)),
                Value::Integer(i64::from(num_days)),
                Value::Integer(i64::from(first_weekday)),
            ]))
        })?,
    )?;

    g.set(
        "CalendarGetAbsMonth",
        lua.create_function(|lua, (month, year): (Value, Value)| -> mlua::Result<MultiValue> {
            let (Some(m), Some(y)) = (lua.coerce_integer(month)?, lua.coerce_integer(year)?) else {
                return Ok(MultiValue::new());
            };
            let y = y.clamp(2000, 2063) as u32;
            let m = m.clamp(1, 12) as u32;
            Ok(MultiValue::from_vec(vec![
                Value::Integer(i64::from(m)),
                Value::Integer(i64::from(y)),
                Value::Integer(i64::from(days_in_month(y, m))),
                Value::Integer(i64::from(weekday_1_7(y, m, 1))),
            ]))
        })?,
    )?;

    g.set(
        "CalendarSetAbsMonth",
        lua.create_function(|lua, (month, year): (Value, Option<Value>)| {
            let Some(m) = lua.coerce_integer(month)? else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_calendar_detail.ensure_view_month();
            if let Some(y) = year.and_then(|v| lua.coerce_integer(v).ok().flatten()) {
                model.wrath_calendar_detail.view_year = y.clamp(2000, 2063) as u32;
            }
            model.wrath_calendar_detail.view_month = m.clamp(1, 12) as u32;
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarSetMonth",
        lua.create_function(|lua, offset: Value| {
            let Some(off) = lua.coerce_integer(offset)? else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_calendar_detail.ensure_view_month();
            let (y, m) = model.wrath_calendar_detail.offset_month(off);
            model.wrath_calendar_detail.view_year = y;
            model.wrath_calendar_detail.view_month = m;
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarGetMinDate",
        lua.create_function(|_, ()| Ok((5i64, 11i64, 23i64, 2004i64)))?,
    )?;

    g.set(
        "CalendarGetMaxDate",
        lua.create_function(|_, ()| Ok((5i64, 12i64, 31i64, 2030i64)))?,
    )?;

    // ── Day Event Listings ──
    g.set(
        "CalendarGetNumDayEvents",
        lua.create_function(|lua, (month_offset, day): (Value, Value)| {
            let (Some(off), Some(d)) =
                (lua.coerce_integer(month_offset)?, lua.coerce_integer(day)?)
            else {
                return Ok(0i64);
            };
            if !(1..=31).contains(&d) {
                return Ok(0i64);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_calendar_detail.day_events(off, d as u32).len() as i64)
        })?,
    )?;

    g.set(
        "CalendarGetDayEvent",
        lua.create_function(
            |lua, (month_offset, day, index): (Value, Value, Value)| -> mlua::Result<MultiValue> {
                let (Some(off), Some(d), Some(idx)) = (
                    lua.coerce_integer(month_offset)?,
                    lua.coerce_integer(day)?,
                    lua.coerce_integer(index)?,
                ) else {
                    return Ok(MultiValue::new());
                };
                if !(1..=31).contains(&d) || idx < 1 {
                    return Ok(MultiValue::new());
                }
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let rows = model.wrath_calendar_detail.day_events(off, d as u32);
                let Some(ev) = rows.get((idx - 1) as usize) else {
                    return Ok(MultiValue::new());
                };
                let (_, _, _, hour, minute, _) = unpack_wow_time(ev.event_time);
                Ok(MultiValue::from_vec(vec![
                    Value::String(lua.create_string(&ev.title)?),
                    Value::Integer(i64::from(hour)),
                    Value::Integer(i64::from(minute)),
                    Value::String(lua.create_string(&ev.calendar_type)?),
                    Value::String(lua.create_string("")?), // sequenceType
                    Value::Integer(i64::from(ev.event_type) + 1), // 1-based Lua CALENDAR_EVENTTYPE_*
                    Value::Integer(i64::from(ev.dungeon_id)),
                    Value::String(lua.create_string(mod_status_label(ev.mod_status))?),
                    Value::Integer(i64::from(ev.invite_status) + 1), // 1-based Lua CALENDAR_INVITESTATUS_*
                    Value::String(lua.create_string(&ev.creator_name)?),
                    Value::Integer(i64::from(ev.invite_type) + 1),
                    Value::Integer(0), // difficulty
                ]))
            },
        )?,
    )?;

    g.set(
        "CalendarGetFirstPendingInvite",
        lua.create_function(|lua, (month_offset, day): (Value, Value)| {
            let (Some(off), Some(d)) =
                (lua.coerce_integer(month_offset)?, lua.coerce_integer(day)?)
            else {
                return Ok(Value::Nil);
            };
            if !(1..=31).contains(&d) {
                return Ok(Value::Nil);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let rows = model.wrath_calendar_detail.day_events(off, d as u32);
            // Status 0 = CALENDAR_STATUS_INVITED (pending)
            for (i, ev) in rows.iter().enumerate() {
                if ev.invite_status == 0 {
                    return Ok(Value::Integer((i + 1) as i64));
                }
            }
            Ok(Value::Nil)
        })?,
    )?;

    g.set(
        "CalendarGetHolidayInfo",
        lua.create_function(|lua, (_off, _day, index): (Value, Value, Value)| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(h) = model.wrath_calendar_detail.holidays.get((idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&h.name)?),
                Value::String(lua.create_string(&h.description)?),
                Value::String(lua.create_string(&h.texture)?),
            ]))
        })?,
    )?;

    g.set(
        "CalendarGetRaidInfo",
        lua.create_function(|lua, (_off, _day, index): (Value, Value, Value)| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(r) = model
                .wrath_calendar_detail
                .raid_lockouts
                .get((idx - 1) as usize)
            else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&r.name)?),
                Value::String(lua.create_string("RAID_LOCKOUT")?),
                Value::Integer(i64::from(r.instance_id as u32)),
                Value::Integer(i64::from(r.difficulty)),
            ]))
        })?,
    )?;

    // ── Event Open / Close / Info ──
    g.set(
        "CalendarOpenEvent",
        lua.create_function(|lua, (month_offset, day, index): (Value, Value, Value)| {
            let (Some(off), Some(d), Some(idx)) = (
                lua.coerce_integer(month_offset)?,
                lua.coerce_integer(day)?,
                lua.coerce_integer(index)?,
            ) else {
                return Ok(());
            };
            if !(1..=31).contains(&d) || idx < 1 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let event_id = model
                .wrath_calendar_detail
                .day_events(off, d as u32)
                .get((idx - 1) as usize)
                .map(|ev| ev.event_id);
            if let (Some(event_id), Some((session_epoch, world_generation))) =
                (event_id, model.wrath_scope)
            {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarGetEvent {
                        event_id,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarCloseEvent",
        lua.create_function(|lua, ()| {
            let had = {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                model.wrath_calendar_detail.selected_invite = 0;
                model.wrath_calendar_detail.open_event.take().is_some()
            };
            if had {
                super::event::fire_global(lua, "CALENDAR_CLOSE_EVENT", &[]);
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarGetEventInfo",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                return Ok(MultiValue::new());
            };
            let (y, m, d, h, min, wd) = unpack_wow_time(ev.event_time);
            let (ly, lm, ld, lh, lmin, lwd) = unpack_wow_time(ev.lockout_time);
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&ev.title)?),
                Value::String(lua.create_string(&ev.description)?),
                Value::String(lua.create_string(&ev.creator_name)?),
                Value::Integer(i64::from(ev.event_type) + 1),
                Value::Integer(i64::from(ev.repeatable)),
                Value::Integer(i64::from(ev.max_size)),
                Value::Integer(i64::from(ev.dungeon_id)),
                Value::Integer(i64::from(wd)),
                Value::Integer(i64::from(m)),
                Value::Integer(i64::from(d)),
                Value::Integer(i64::from(y)),
                Value::Integer(i64::from(h)),
                Value::Integer(i64::from(min)),
                Value::Integer(i64::from(lwd)),
                Value::Integer(i64::from(lm)),
                Value::Integer(i64::from(ld)),
                Value::Integer(i64::from(ly)),
                Value::Integer(i64::from(lh)),
                Value::Integer(i64::from(lmin)),
                Value::Boolean(ev.flags & 0x04 != 0), // locked
                Value::Boolean(ev.flags & 0x08 != 0), // autoApprove
                Value::Boolean(false),                 // pendingInvite
                Value::Integer(1),                     // inviteStatus
                Value::Integer(1),                     // inviteType
                Value::String(lua.create_string(if ev.guild_id != 0 {
                    "GUILD_EVENT"
                } else {
                    "PLAYER"
                })?),
            ]))
        })?,
    )?;

    // ── Event Invite Roster & Management ──
    g.set(
        "CalendarEventGetNumInvites",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let count = model
                .wrath_calendar_detail
                .open_event
                .as_ref()
                .map_or(0, |e| e.invites.len());
            Ok(count as i64)
        })?,
    )?;

    g.set(
        "CalendarEventGetInvite",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(inv) = model
                .wrath_calendar_detail
                .open_event
                .as_ref()
                .and_then(|e| e.invites.get((idx - 1) as usize))
            else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&inv.name)?),
                Value::Integer(i64::from(inv.level)),
                Value::String(lua.create_string(&inv.class_name)?),
                Value::String(lua.create_string(&inv.class_file)?),
                Value::Integer(i64::from(inv.invite_status) + 1),
                Value::String(lua.create_string(mod_status_label(inv.mod_status))?),
                Value::Boolean(inv.guild_member),
            ]))
        })?,
    )?;

    g.set(
        "CalendarEventSelectInvite",
        lua.create_function(|lua, index: Value| {
            if let Some(idx) = lua.coerce_integer(index)? {
                lua.app_data_mut::<Model>()
                    .expect("model app_data")
                    .wrath_calendar_detail
                    .selected_invite = idx.max(0) as usize;
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventGetSelectedInvite",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let sel = model.wrath_calendar_detail.selected_invite;
            if sel == 0 {
                Ok(Value::Nil)
            } else {
                Ok(Value::Integer(sel as i64))
            }
        })?,
    )?;

    g.set(
        "CalendarEventCanEdit",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let can = model
                .wrath_calendar_detail
                .open_event
                .as_ref()
                .is_some_and(|e| e.is_new || e.creator_guid == model.unit_guids.player);
            Ok(can)
        })?,
    )?;

    g.set(
        "CalendarEventCanSendInvite",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_calendar_detail.open_event.is_some())
        })?,
    )?;

    g.set(
        "CalendarEventHaveSettingsChanged",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model
                .wrath_calendar_detail
                .open_event
                .as_ref()
                .is_some_and(|e| e.dirty))
        })?,
    )?;

    g.set(
        "CalendarEventInvite",
        lua.create_function(|lua, name: Value| {
            let name_s = match name {
                Value::String(s) => s.to_string_lossy(),
                _ => return Ok(()),
            };
            if name_s.is_empty() {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                return Ok(());
            };
            let (event_id, invite_id, is_pre_invite, is_guild_event) =
                (ev.event_id, ev.self_invite_id, ev.is_new, ev.guild_id != 0);
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarEventInvite {
                        event_id,
                        invite_id,
                        name: name_s,
                        is_pre_invite,
                        is_guild_event,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventRemoveInvite",
        lua.create_function(|lua, index: Value| {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(());
            };
            if idx < 1 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                return Ok(());
            };
            let Some(inv) = ev.invites.get((idx - 1) as usize) else {
                return Ok(());
            };
            let (invitee_guid, invite_id, sender_invite_id, event_id) =
                (inv.invitee_guid, inv.invite_id, ev.self_invite_id, ev.event_id);
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model.wrath_scoped_commands.push_back(
                    WrathScopedCommand::CalendarEventRemoveInvite {
                        invitee_guid,
                        invite_id,
                        sender_invite_id,
                        event_id,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetStatus",
        lua.create_function(|lua, (index, status): (Value, Value)| {
            let (Some(idx), Some(st)) =
                (lua.coerce_integer(index)?, lua.coerce_integer(status)?)
            else {
                return Ok(());
            };
            if idx < 1 || st < 1 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                return Ok(());
            };
            let Some(inv) = ev.invites.get((idx - 1) as usize) else {
                return Ok(());
            };
            let (invitee_guid, event_id, invite_id, sender_invite_id) =
                (inv.invitee_guid, ev.event_id, inv.invite_id, ev.self_invite_id);
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarEventStatus {
                        invitee_guid,
                        event_id,
                        invite_id,
                        sender_invite_id,
                        status: (st - 1) as u32,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    for (fn_name, rank_val) in [
        ("CalendarEventSetModerator", 1u32),
        ("CalendarEventClearModerator", 0u32),
    ] {
        g.set(
            fn_name,
            lua.create_function(move |lua, index: Value| {
                let Some(idx) = lua.coerce_integer(index)? else {
                    return Ok(());
                };
                if idx < 1 {
                    return Ok(());
                }
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                    return Ok(());
                };
                let Some(inv) = ev.invites.get((idx - 1) as usize) else {
                    return Ok(());
                };
                let (invitee_guid, event_id, invite_id, sender_invite_id) =
                    (inv.invitee_guid, ev.event_id, inv.invite_id, ev.self_invite_id);
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    model.wrath_scoped_commands.push_back(
                        WrathScopedCommand::CalendarEventModeratorStatus {
                            invitee_guid,
                            event_id,
                            invite_id,
                            sender_invite_id,
                            rank: rank_val,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
                Ok(())
            })?,
        )?;
    }

    // ── RSVP & Sign-up ──
    for (fn_name, rsvp_status) in [
        ("CalendarEventAvailable", 1u32),   // CALENDAR_STATUS_ACCEPTED
        ("CalendarEventDecline", 2u32),     // CALENDAR_STATUS_DECLINED
        ("CalendarEventTentative", 8u32),   // CALENDAR_STATUS_TENTATIVE
    ] {
        g.set(
            fn_name,
            lua.create_function(move |lua, ()| {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                    return Ok(());
                };
                let (event_id, invite_id) = (ev.event_id, ev.self_invite_id);
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::CalendarEventRsvp {
                            event_id,
                            invite_id,
                            status: rsvp_status,
                            session_epoch,
                            world_generation,
                        });
                }
                Ok(())
            })?,
        )?;
    }

    for (fn_name, rsvp_status) in [
        ("CalendarContextInviteAvailable", 1u32),
        ("CalendarContextInviteDecline", 2u32),
        ("CalendarContextInviteTentative", 8u32),
    ] {
        g.set(
            fn_name,
            lua.create_function(move |lua, (off, day, index): (Value, Value, Value)| {
                let (Some(off), Some(d), Some(idx)) = (
                    lua.coerce_integer(off)?,
                    lua.coerce_integer(day)?,
                    lua.coerce_integer(index)?,
                ) else {
                    return Ok(());
                };
                if !(1..=31).contains(&d) || idx < 1 {
                    return Ok(());
                }
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let found = model
                    .wrath_calendar_detail
                    .day_events(off, d as u32)
                    .get((idx - 1) as usize)
                    .map(|e| (e.event_id, e.invite_id));
                if let (Some((event_id, invite_id)), Some((session_epoch, world_generation))) =
                    (found, model.wrath_scope)
                {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::CalendarEventRsvp {
                            event_id,
                            invite_id,
                            status: rsvp_status,
                            session_epoch,
                            world_generation,
                        });
                }
                Ok(())
            })?,
        )?;
    }

    g.set(
        "CalendarEventSignUp",
        lua.create_function(|lua, tentative: Option<Value>| {
            let tent = tentative.map(|v| truthy(&v)).unwrap_or(false);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(event_id) = model
                .wrath_calendar_detail
                .open_event
                .as_ref()
                .map(|e| e.event_id)
            else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarEventSignUp {
                        event_id,
                        tentative: tent,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarContextEventSignUp",
        lua.create_function(|lua, (off, day, index): (Value, Value, Value)| {
            let (Some(off), Some(d), Some(idx)) = (
                lua.coerce_integer(off)?,
                lua.coerce_integer(day)?,
                lua.coerce_integer(index)?,
            ) else {
                return Ok(());
            };
            if !(1..=31).contains(&d) || idx < 1 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let event_id = model
                .wrath_calendar_detail
                .day_events(off, d as u32)
                .get((idx - 1) as usize)
                .map(|e| e.event_id);
            if let (Some(event_id), Some((session_epoch, world_generation))) =
                (event_id, model.wrath_scope)
            {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarEventSignUp {
                        event_id,
                        tentative: false,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    // ── Create / Edit / Delete Event ──
    g.set(
        "CalendarNewEvent",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_calendar_detail.ensure_view_month();
            let y = model.wrath_calendar_detail.view_year;
            let m = model.wrath_calendar_detail.view_month;
            model.wrath_calendar_detail.open_event = Some(WrathCalendarOpenEventView {
                is_new: true,
                creator_guid: model.unit_guids.player,
                max_size: 100,
                dungeon_id: -1,
                event_time: pack_wow_time(y, m, 1, 20, 0),
                dirty: true,
                ..Default::default()
            });
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetTitle",
        lua.create_function(|lua, title: Value| {
            let s = match title {
                Value::String(s) => s.to_string_lossy(),
                _ => String::new(),
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                ev.title = s;
                ev.dirty = true;
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetDescription",
        lua.create_function(|lua, desc: Value| {
            let s = match desc {
                Value::String(s) => s.to_string_lossy(),
                _ => String::new(),
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                ev.description = s;
                ev.dirty = true;
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetType",
        lua.create_function(|lua, event_type: Value| {
            if let Some(et) = lua.coerce_integer(event_type)? {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                    ev.event_type = et.saturating_sub(1).clamp(0, 4) as u8;
                    ev.dirty = true;
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetTextureID",
        lua.create_function(|lua, tex_id: Value| {
            if let Some(id) = lua.coerce_integer(tex_id)? {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                    ev.dungeon_id = id as i32;
                    ev.dirty = true;
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetDate",
        lua.create_function(|lua, (month, day, year): (Value, Value, Value)| {
            let (Some(m), Some(d), Some(y)) = (
                lua.coerce_integer(month)?,
                lua.coerce_integer(day)?,
                lua.coerce_integer(year)?,
            ) else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                let (_, _, _, h, min, _) = unpack_wow_time(ev.event_time);
                ev.event_time = pack_wow_time(y.max(2000) as u32, m.clamp(1, 12) as u32, d.clamp(1, 31) as u32, h, min);
                ev.dirty = true;
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarEventSetTime",
        lua.create_function(|lua, (hour, minute): (Value, Value)| {
            let (Some(h), Some(min)) =
                (lua.coerce_integer(hour)?, lua.coerce_integer(minute)?)
            else {
                return Ok(());
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(ev) = model.wrath_calendar_detail.open_event.as_mut() {
                let (y, m, d, _, _, _) = unpack_wow_time(ev.event_time);
                ev.event_time = pack_wow_time(y, m, d, h.clamp(0, 23) as u32, min.clamp(0, 59) as u32);
                ev.dirty = true;
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarAddEvent",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.clone() else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                let invites = ev
                    .invites
                    .iter()
                    .map(|i| (i.invitee_guid, i.invite_status, i.mod_status))
                    .collect();
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarAddEvent {
                        title: ev.title,
                        description: ev.description,
                        event_type: ev.event_type,
                        repeatable: ev.repeatable,
                        max_invites: ev.max_size,
                        dungeon_id: ev.dungeon_id,
                        event_time: ev.event_time,
                        timezone_time: ev.lockout_time,
                        flags: ev.flags,
                        invites,
                        session_epoch,
                        world_generation,
                    });
                if let Some(open) = model.wrath_calendar_detail.open_event.as_mut() {
                    open.dirty = false;
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarUpdateEvent",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.clone() else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarUpdateEvent {
                        event_id: ev.event_id,
                        invite_id: ev.self_invite_id,
                        title: ev.title,
                        description: ev.description,
                        event_type: ev.event_type,
                        repeatable: ev.repeatable,
                        max_invites: ev.max_size,
                        dungeon_id: ev.dungeon_id,
                        event_time: ev.event_time,
                        timezone_time: ev.lockout_time,
                        flags: ev.flags,
                        session_epoch,
                        world_generation,
                    });
                if let Some(open) = model.wrath_calendar_detail.open_event.as_mut() {
                    open.dirty = false;
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarRemoveEvent",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_calendar_detail.open_event.as_ref() else {
                return Ok(());
            };
            let (event_id, invite_id, flags) = (ev.event_id, ev.self_invite_id, ev.flags);
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarRemoveEvent {
                        event_id,
                        invite_id,
                        flags,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarContextEventCopy",
        lua.create_function(|lua, (off, day, index): (Value, Value, Value)| {
            let (Some(off), Some(d), Some(idx)) = (
                lua.coerce_integer(off)?,
                lua.coerce_integer(day)?,
                lua.coerce_integer(index)?,
            ) else {
                return Ok(());
            };
            if !(1..=31).contains(&d) || idx < 1 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let found = model
                .wrath_calendar_detail
                .day_events(off, d as u32)
                .get((idx - 1) as usize)
                .map(|e| (e.event_id, e.invite_id, e.event_time));
            if let (Some((event_id, invite_id, event_time)), Some((session_epoch, world_generation))) =
                (found, model.wrath_scope)
            {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarCopyEvent {
                        event_id,
                        invite_id,
                        new_event_time: event_time,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "CalendarUpdateNumPending",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::CalendarGetNumPending {
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Synchronize projected interactive Calendar snapshot into the VM. Keeps
    /// `model.calendar.pending_invites` in sync for `CalendarGetNumPendingInvites()`.
    #[allow(clippy::too_many_arguments)]
    pub fn set_wrath_calendar_detail(
        &mut self,
        server_time: u32,
        pending_invites: u32,
        events: Vec<WrathCalendarEventSummaryView>,
        holidays: Vec<WrathCalendarHolidayView>,
        raid_lockouts: Vec<WrathCalendarRaidLockoutView>,
        open_event: Option<WrathCalendarOpenEventView>,
        list_revision: u64,
        open_event_revision: u64,
        invite_list_revision: u64,
        pending_revision: u64,
    ) -> Vec<&'static str> {
        let mut model = self.model_mut();
        let mut fired = Vec::new();
        if let Some(cal) = model.calendar.as_mut() {
            cal.pending_invites = pending_invites as usize;
        }
        let c = &mut model.wrath_calendar_detail;
        if server_time != 0 {
            c.server_time = server_time;
            if c.view_year == 0 {
                let (y, m, _, _, _, _) = unpack_wow_time(server_time);
                c.view_year = y;
                c.view_month = m;
            }
        }
        c.pending_invites = pending_invites;
        c.events = events;
        c.holidays = holidays;
        c.raid_lockouts = raid_lockouts;

        if c.list_revision != list_revision && list_revision != 0 {
            c.list_revision = list_revision;
            fired.push("CALENDAR_UPDATE_EVENT_LIST");
        }
        if c.open_event_revision != open_event_revision && open_event_revision != 0 {
            c.open_event_revision = open_event_revision;
            let was_open = c.open_event.is_some();
            c.open_event = open_event;
            if c.open_event.is_some() {
                fired.push(if was_open {
                    "CALENDAR_UPDATE_EVENT"
                } else {
                    "CALENDAR_OPEN_EVENT"
                });
            } else if was_open {
                fired.push("CALENDAR_CLOSE_EVENT");
            }
        }
        if c.invite_list_revision != invite_list_revision && invite_list_revision != 0 {
            c.invite_list_revision = invite_list_revision;
            fired.push("CALENDAR_UPDATE_INVITE_LIST");
        }
        if c.pending_revision != pending_revision && pending_revision != 0 {
            c.pending_revision = pending_revision;
            fired.push("CALENDAR_UPDATE_PENDING_INVITES");
        }
        fired
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::UiTarget;

    #[test]
    fn wrath_calendar_navigation_events_and_commands_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(5, 6);

        let event_time = pack_wow_time(2026, 11, 29, 20, 30);
        let evs = s.set_wrath_calendar_detail(
            event_time,
            2,
            vec![WrathCalendarEventSummaryView {
                event_id: 77,
                invite_id: 88,
                title: "ICC 25".into(),
                event_type: 0,
                event_time,
                flags: 1,
                dungeon_id: 280,
                creator_guid: 0x101,
                creator_name: "Firna".into(),
                calendar_type: "PLAYER".into(),
                invite_status: 0,
                mod_status: 2,
                invite_type: 0,
            }],
            vec![],
            vec![],
            Some(WrathCalendarOpenEventView {
                event_id: 77,
                self_invite_id: 88,
                title: "ICC 25".into(),
                description: "Bring flasks".into(),
                event_time,
                invites: vec![WrathCalendarInviteView {
                    invite_id: 88,
                    invitee_guid: 0x101,
                    name: "Firna".into(),
                    level: 80,
                    class_name: "Paladin".into(),
                    class_file: "PALADIN".into(),
                    invite_status: 1,
                    mod_status: 2,
                    guild_member: true,
                    ..Default::default()
                }],
                ..Default::default()
            }),
            1,
            1,
            1,
            1,
        );
        assert!(evs.contains(&"CALENDAR_UPDATE_EVENT_LIST"));
        assert!(evs.contains(&"CALENDAR_OPEN_EVENT"));
        assert!(evs.contains(&"CALENDAR_UPDATE_PENDING_INVITES"));

        let (m, y, days, _wd): (i64, i64, i64, i64) =
            s.eval("return CalendarGetMonth(0)").unwrap();
        assert_eq!((m, y, days), (11, 2026, 30));
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumDayEvents(0, 29)").unwrap(),
            1
        );
        let (title, hr, min): (String, i64, i64) =
            s.eval("return CalendarGetDayEvent(0, 29, 1)").unwrap();
        assert_eq!((title.as_str(), hr, min), ("ICC 25", 20, 30));
        assert_eq!(
            s.eval::<i64>("return CalendarGetFirstPendingInvite(0, 29)")
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return CalendarEventGetNumInvites()").unwrap(),
            1
        );

        s.run("CalendarOpenEvent(0, 29, 1); CalendarEventInvite('Arthas'); CalendarEventAvailable(); CalendarEventSignUp(false); CalendarNewEvent(); CalendarEventSetTitle('Ulduar'); CalendarAddEvent(); CalendarUpdateNumPending()").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 6);
    }
}
