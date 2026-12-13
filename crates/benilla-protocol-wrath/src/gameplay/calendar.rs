//! 12340 calendar event messages: one event's detail, invite changes and the alerts the server
//! pushes while the calendar is closed. The calendar list and command result are in
//! [`super::wrath_systems`].
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`), `src/server/game/Calendar/CalendarMgr.cpp`
//! unless noted:
//!
//! * `SMSG_CALENDAR_EVENT_INVITE`: `SendCalendarEventInvite`, `:503-535`
//! * `SMSG_CALENDAR_EVENT_UPDATED_ALERT`: `SendCalendarEventUpdateAlert`, `:537-555`
//! * `SMSG_CALENDAR_EVENT_STATUS`: `SendCalendarEventStatus`, `:557-569`
//! * `SMSG_CALENDAR_EVENT_REMOVED_ALERT`: `SendCalendarEventRemovedAlert`, `:571-579`
//! * `SMSG_CALENDAR_EVENT_INVITE_REMOVED`: `SendCalendarEventInviteRemove`, `:581-590`
//! * `SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT`: `SendCalendarEventModeratorStatusAlert`, `:592-601`
//! * `SMSG_CALENDAR_EVENT_INVITE_ALERT`: `SendCalendarEventInviteAlert`, `:603-625`
//! * `SMSG_CALENDAR_SEND_EVENT`: `SendCalendarEvent`, `:627-671`
//! * `SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT`: `SendCalendarEventInviteRemoveAlert`, `:673-685`
//! * `SMSG_CALENDAR_SEND_NUM_PENDING`: `HandleCalendarGetNumPending`,
//!   `src/server/game/Handlers/CalendarHandler.cpp:765-774`
//!
//! Every time is one packed `u32` (`ByteBuffer::AppendPackedTime`) and stays packed here, as in
//! [`super::wrath_systems::CalendarEvent`]. AzerothCore never writes
//! `SMSG_CALENDAR_EVENT_INVITE_STATUS_ALERT`, so it has no decoder. This module owns no state.

use super::{bounded_count, DecodeError, Reader};
use anyhow::Result;

/// Safety ceiling for one event's invitee list. `CALENDAR_MAX_INVITES` (`CalendarMgr.h:130`) caps
/// what a creator can invite, but guild-event sign-ups are not counted against it, so the list
/// can be longer; this is far above any real guild.
pub const MAX_CALENDAR_EVENT_INVITEES: usize = 1024;

/// One invitee row of [`CalendarSendEvent`]: `packed guid, u8 level, u8 status, u8 rank,
/// u8 guild_member, u64 invite_id, u32 status_time, cstring text`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventInvitee {
    pub guid: u64,
    pub level: u8,
    /// `CalendarInviteStatus` (`CalendarMgr.h`).
    pub status: u8,
    /// `CalendarModerationRank`.
    pub rank: u8,
    /// A guild event and the invitee is in that guild.
    pub guild_member: bool,
    pub invite_id: u64,
    pub status_time: u32,
    pub text: String,
}

/// `SMSG_CALENDAR_SEND_EVENT` (`0x437`): `u8 send_type, packed guid creator, u64 event_id,
/// cstring title, cstring description, u8 event_type, u8 repeat, u32 max_invites,
/// i32 dungeon_id, u32 flags, u32 time, u32 zone_time, u32 guild_id, u32 invitee_count`, then
/// one [`CalendarEventInvitee`] per invitee.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CalendarSendEvent {
    /// `CalendarSendEventType`: 0 for a fetched event, 1 for one just added.
    pub send_type: u8,
    pub creator: u64,
    pub event_id: u64,
    pub title: String,
    pub description: String,
    pub event_type: u8,
    pub repeat: u8,
    pub max_invites: u32,
    pub dungeon_id: i32,
    pub flags: u32,
    pub time: u32,
    pub zone_time: u32,
    pub guild_id: u32,
    pub invitees: Vec<CalendarEventInvitee>,
}

pub fn read_send_event(body: &[u8]) -> Result<CalendarSendEvent> {
    let mut r = Reader::new(body);
    let send_type = r.u8()?;
    let creator = r.packed_guid()?;
    let event_id = r.u64()?;
    let title = r.cstring()?;
    let description = r.cstring()?;
    let event_type = r.u8()?;
    let repeat = r.u8()?;
    let max_invites = r.u32()?;
    let dungeon_id = r.i32()?;
    let flags = r.u32()?;
    let time = r.u32()?;
    let zone_time = r.u32()?;
    let guild_id = r.u32()?;
    let count = bounded_count(
        r.u32()? as usize,
        MAX_CALENDAR_EVENT_INVITEES,
        "calendar event invitee count",
    )?;
    let mut invitees = Vec::with_capacity(count);
    for _ in 0..count {
        invitees.push(CalendarEventInvitee {
            guid: r.packed_guid()?,
            level: r.u8()?,
            status: r.u8()?,
            rank: r.u8()?,
            guild_member: r.u8()? != 0,
            invite_id: r.u64()?,
            status_time: r.u32()?,
            text: r.cstring()?,
        });
    }
    r.finish()?;
    Ok(CalendarSendEvent {
        send_type,
        creator,
        event_id,
        title,
        description,
        event_type,
        repeat,
        max_invites,
        dungeon_id,
        flags,
        time,
        zone_time,
        guild_id,
        invitees,
    })
}

/// `SMSG_CALENDAR_EVENT_INVITE` (`0x43A`): `packed guid invitee, u64 event_id, u64 invite_id,
/// u8 level, u8 status, u8 has_status_time`, `u32 status_time` only when that byte is set, then
/// `u8 invited`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventInviteAdded {
    pub invitee: u64,
    /// 0 for an invite to an event not created yet.
    pub event_id: u64,
    pub invite_id: u64,
    pub level: u8,
    pub status: u8,
    pub status_time: Option<u32>,
    /// False only when the invitee signed up themselves.
    pub invited: bool,
}

pub fn read_event_invite(body: &[u8]) -> Result<CalendarEventInviteAdded> {
    let mut r = Reader::new(body);
    let invitee = r.packed_guid()?;
    let event_id = r.u64()?;
    let invite_id = r.u64()?;
    let level = r.u8()?;
    let status = r.u8()?;
    let status_time = match r.u8()? {
        0 => None,
        1 => Some(r.u32()?),
        other => {
            return Err(
                DecodeError::invalid_value("calendar invite status-time flag")
                    .with_value(u32::from(other))
                    .into(),
            )
        }
    };
    let invited = r.u8()? != 0;
    r.finish()?;
    Ok(CalendarEventInviteAdded {
        invitee,
        event_id,
        invite_id,
        level,
        status,
        status_time,
        invited,
    })
}

/// `SMSG_CALENDAR_EVENT_INVITE_REMOVED` (`0x43B`): `packed guid invitee, u64 event_id, u32 flags,
/// u8 unknown` (always 1).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventInviteRemoved {
    pub invitee: u64,
    pub event_id: u64,
    pub flags: u32,
    pub unknown: u8,
}

pub fn read_event_invite_removed(body: &[u8]) -> Result<CalendarEventInviteRemoved> {
    let mut r = Reader::new(body);
    let removed = CalendarEventInviteRemoved {
        invitee: r.packed_guid()?,
        event_id: r.u64()?,
        flags: r.u32()?,
        unknown: r.u8()?,
    };
    r.finish()?;
    Ok(removed)
}

/// `SMSG_CALENDAR_EVENT_STATUS` (`0x43C`): `packed guid invitee, u64 event_id, u32 time,
/// u32 flags, u8 status, u8 rank, u32 status_time`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventStatus {
    pub invitee: u64,
    pub event_id: u64,
    pub time: u32,
    pub flags: u32,
    pub status: u8,
    pub rank: u8,
    pub status_time: u32,
}

pub fn read_event_status(body: &[u8]) -> Result<CalendarEventStatus> {
    let mut r = Reader::new(body);
    let status = CalendarEventStatus {
        invitee: r.packed_guid()?,
        event_id: r.u64()?,
        time: r.u32()?,
        flags: r.u32()?,
        status: r.u8()?,
        rank: r.u8()?,
        status_time: r.u32()?,
    };
    r.finish()?;
    Ok(status)
}

/// `SMSG_CALENDAR_EVENT_INVITE_ALERT` (`0x440`): `u64 event_id, cstring title, u32 time,
/// u32 flags, u32 event_type, i32 dungeon_id, u64 invite_id, u8 status, u8 rank,
/// packed guid creator, packed guid sender`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventInviteAlert {
    pub event_id: u64,
    pub title: String,
    pub time: u32,
    pub flags: u32,
    pub event_type: u32,
    pub dungeon_id: i32,
    pub invite_id: u64,
    pub status: u8,
    pub rank: u8,
    pub creator: u64,
    pub sender: u64,
}

pub fn read_event_invite_alert(body: &[u8]) -> Result<CalendarEventInviteAlert> {
    let mut r = Reader::new(body);
    let alert = CalendarEventInviteAlert {
        event_id: r.u64()?,
        title: r.cstring()?,
        time: r.u32()?,
        flags: r.u32()?,
        event_type: r.u32()?,
        dungeon_id: r.i32()?,
        invite_id: r.u64()?,
        status: r.u8()?,
        rank: r.u8()?,
        creator: r.packed_guid()?,
        sender: r.packed_guid()?,
    };
    r.finish()?;
    Ok(alert)
}

/// `SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT` (`0x441`): `u64 event_id, u32 time, u32 flags,
/// u8 status`. Unlike `SMSG_CALENDAR_EVENT_INVITE_REMOVED` it names no invitee: it goes to the
/// removed player alone.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventInviteRemovedAlert {
    pub event_id: u64,
    pub time: u32,
    pub flags: u32,
    pub status: u8,
}

pub fn read_event_invite_removed_alert(body: &[u8]) -> Result<CalendarEventInviteRemovedAlert> {
    let mut r = Reader::new(body);
    let alert = CalendarEventInviteRemovedAlert {
        event_id: r.u64()?,
        time: r.u32()?,
        flags: r.u32()?,
        status: r.u8()?,
    };
    r.finish()?;
    Ok(alert)
}

/// `SMSG_CALENDAR_EVENT_REMOVED_ALERT` (`0x443`): `u8 unknown` (always 1), `u64 event_id,
/// u32 time`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventRemovedAlert {
    pub unknown: u8,
    pub event_id: u64,
    pub time: u32,
}

pub fn read_event_removed_alert(body: &[u8]) -> Result<CalendarEventRemovedAlert> {
    let mut r = Reader::new(body);
    let alert = CalendarEventRemovedAlert {
        unknown: r.u8()?,
        event_id: r.u64()?,
        time: r.u32()?,
    };
    r.finish()?;
    Ok(alert)
}

/// `SMSG_CALENDAR_EVENT_UPDATED_ALERT` (`0x444`): `u8 unknown, u64 event_id, u32 old_time,
/// u32 flags, u32 time, u8 event_type, i32 dungeon_id, cstring title, cstring description,
/// u8 repeat, u32 max_invites, u32 unknown2`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventUpdatedAlert {
    pub unknown: u8,
    pub event_id: u64,
    pub old_time: u32,
    pub flags: u32,
    pub time: u32,
    pub event_type: u8,
    pub dungeon_id: i32,
    pub title: String,
    pub description: String,
    pub repeat: u8,
    pub max_invites: u32,
    pub unknown2: u32,
}

pub fn read_event_updated_alert(body: &[u8]) -> Result<CalendarEventUpdatedAlert> {
    let mut r = Reader::new(body);
    let alert = CalendarEventUpdatedAlert {
        unknown: r.u8()?,
        event_id: r.u64()?,
        old_time: r.u32()?,
        flags: r.u32()?,
        time: r.u32()?,
        event_type: r.u8()?,
        dungeon_id: r.i32()?,
        title: r.cstring()?,
        description: r.cstring()?,
        repeat: r.u8()?,
        max_invites: r.u32()?,
        unknown2: r.u32()?,
    };
    r.finish()?;
    Ok(alert)
}

/// `SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT` (`0x445`): `packed guid invitee, u64 event_id,
/// u8 rank, u8 unknown` (always 1).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CalendarEventModeratorStatusAlert {
    pub invitee: u64,
    pub event_id: u64,
    pub rank: u8,
    pub unknown: u8,
}

pub fn read_event_moderator_status_alert(body: &[u8]) -> Result<CalendarEventModeratorStatusAlert> {
    let mut r = Reader::new(body);
    let alert = CalendarEventModeratorStatusAlert {
        invitee: r.packed_guid()?,
        event_id: r.u64()?,
        rank: r.u8()?,
        unknown: r.u8()?,
    };
    r.finish()?;
    Ok(alert)
}

/// `SMSG_CALENDAR_SEND_NUM_PENDING` (`0x448`): one `u32`, the player's pending invites.
pub fn read_send_num_pending(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let pending = r.u32()?;
    r.finish()?;
    Ok(pending)
}

/// `SMSG_CALENDAR_FILTER_GUILD` (`0x438`, `Guild::MassInviteToEvent`) and
/// `SMSG_CALENDAR_ARENA_TEAM` (`0x439`, `ArenaTeam::MassInviteToEvent`): `u32 count`, then
/// `packed guid, u8 level` for each player found.
pub fn read_mass_invite(body: &[u8]) -> Result<Vec<(u64, u8)>> {
    let mut r = Reader::new(body);
    let count = bounded_count(
        r.u32()? as usize,
        MAX_CALENDAR_EVENT_INVITEES,
        "calendar mass invite",
    )?;
    let mut found = Vec::with_capacity(count);
    for _ in 0..count {
        found.push((r.packed_guid()?, r.u8()?));
    }
    r.finish()?;
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_mass_invite_lists_packed_guids_and_levels() {
        let body = [2, 0, 0, 0, 0x01, 0x10, 80, 0x03, 0x20, 0x01, 74];
        assert_eq!(read_mass_invite(&body).unwrap(), [(0x10, 80), (0x120, 74)]);
        assert!(read_mass_invite(&body[..9]).is_err());
        assert!(read_mass_invite(&u32::MAX.to_le_bytes()).is_err());
    }
}
