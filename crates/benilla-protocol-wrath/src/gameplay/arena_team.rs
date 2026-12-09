//! 12340 arena team messages: the team query, roster, stats, invite, events and command results.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`):
//!
//! * `SMSG_ARENA_TEAM_ROSTER`: `ArenaTeam::Roster`, `src/server/game/Battlegrounds/ArenaTeam.cpp:441-480`
//! * `SMSG_ARENA_TEAM_QUERY_RESPONSE`: `ArenaTeam::Query`, `ArenaTeam.cpp:482-495`
//! * `SMSG_ARENA_TEAM_STATS`: `ArenaTeam::SendStats`, `ArenaTeam.cpp:497-508`
//! * `SMSG_ARENA_TEAM_EVENT`: `ArenaTeam::BroadcastEvent`, `ArenaTeam.cpp:576-605`
//! * `SMSG_ARENA_TEAM_INVITE`: `HandleArenaTeamInviteOpcode`,
//!   `src/server/game/Handlers/ArenaTeamHandler.cpp:160-163`
//! * `SMSG_ARENA_TEAM_COMMAND_RESULT`: `SendArenaTeamCommandResult`, `ArenaTeamHandler.cpp:406-414`
//!
//! Enum values (`ArenaTeamCommandTypes`, `ArenaTeamCommandErrors`, `ArenaTeamEvents`) are in
//! `ArenaTeam.h:30-69`; they stay raw numbers here. This module owns no state.

use super::{bounded_count, DecodeError, Reader};
use anyhow::Result;

/// The most members a team can hold: `ArenaTeam::AddMember` refuses past twice the team type,
/// and 5v5 is the largest type (`ArenaTeam.h:93-98`).
pub const MAX_ARENA_TEAM_MEMBERS: usize = 10;

/// `BroadcastEvent` writes zero to three strings and logs anything else as unhandled.
pub const MAX_ARENA_TEAM_EVENT_STRINGS: usize = 3;

/// `SMSG_ARENA_TEAM_QUERY_RESPONSE` (`0x34C`): `u32 team_id, cstring name, u32 team_type`, then
/// five `u32` emblem words.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArenaTeamQueryResponse {
    pub team_id: u32,
    pub name: String,
    /// 2, 3 or 5 (`ArenaTeamTypes`).
    pub team_type: u32,
    pub background_color: u32,
    pub emblem_style: u32,
    pub emblem_color: u32,
    pub border_style: u32,
    pub border_color: u32,
}

pub fn read_arena_team_query_response(body: &[u8]) -> Result<ArenaTeamQueryResponse> {
    let mut r = Reader::new(body);
    let response = ArenaTeamQueryResponse {
        team_id: r.u32()?,
        name: r.cstring()?,
        team_type: r.u32()?,
        background_color: r.u32()?,
        emblem_style: r.u32()?,
        emblem_color: r.u32()?,
        border_style: r.u32()?,
        border_color: r.u32()?,
    };
    r.finish()?;
    Ok(response)
}

/// One roster row: `u64 guid, u8 online, cstring name, u32 rank, u8 level, u8 class`, five `u32`
/// counters, and two `f32` words only when the roster's extended byte is set.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ArenaTeamMember {
    pub guid: u64,
    pub online: bool,
    pub name: String,
    /// The writer sends 0 for the captain and 1 for everyone else.
    pub captain: bool,
    /// The member's level, or 0 while offline.
    pub level: u8,
    pub class: u8,
    pub week_games: u32,
    pub week_wins: u32,
    pub season_games: u32,
    pub season_wins: u32,
    pub personal_rating: u32,
    /// The two unnamed floats the writer adds when the extended byte is set. AzerothCore always
    /// sends that byte as 0, so this is `None` on the stock server.
    pub extended: Option<[f32; 2]>,
}

/// `SMSG_ARENA_TEAM_ROSTER` (`0x34E`): `u32 team_id, u8 extended, u32 member_count,
/// u32 team_type`, then one [`ArenaTeamMember`] per member.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ArenaTeamRoster {
    pub team_id: u32,
    pub team_type: u32,
    pub members: Vec<ArenaTeamMember>,
}

pub fn read_arena_team_roster(body: &[u8]) -> Result<ArenaTeamRoster> {
    let mut r = Reader::new(body);
    let team_id = r.u32()?;
    let extended = r.u8()? != 0;
    let count = bounded_count(
        r.u32()? as usize,
        MAX_ARENA_TEAM_MEMBERS,
        "arena team roster count",
    )?;
    let team_type = r.u32()?;
    let mut members = Vec::with_capacity(count);
    for _ in 0..count {
        let guid = r.u64()?;
        let online = r.u8()? != 0;
        let name = r.cstring()?;
        let captain = match r.u32()? {
            0 => true,
            1 => false,
            other => {
                return Err(DecodeError::invalid_value("arena team member rank")
                    .with_value(other)
                    .into())
            }
        };
        members.push(ArenaTeamMember {
            guid,
            online,
            name,
            captain,
            level: r.u8()?,
            class: r.u8()?,
            week_games: r.u32()?,
            week_wins: r.u32()?,
            season_games: r.u32()?,
            season_wins: r.u32()?,
            personal_rating: r.u32()?,
            extended: if extended {
                Some([r.f32()?, r.f32()?])
            } else {
                None
            },
        });
    }
    r.finish()?;
    Ok(ArenaTeamRoster {
        team_id,
        team_type,
        members,
    })
}

/// `SMSG_ARENA_TEAM_STATS` (`0x35B`): seven `u32` words.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ArenaTeamStats {
    pub team_id: u32,
    pub rating: u32,
    pub week_games: u32,
    pub week_wins: u32,
    pub season_games: u32,
    pub season_wins: u32,
    pub rank: u32,
}

pub fn read_arena_team_stats(body: &[u8]) -> Result<ArenaTeamStats> {
    let mut r = Reader::new(body);
    let stats = ArenaTeamStats {
        team_id: r.u32()?,
        rating: r.u32()?,
        week_games: r.u32()?,
        week_wins: r.u32()?,
        season_games: r.u32()?,
        season_wins: r.u32()?,
        rank: r.u32()?,
    };
    r.finish()?;
    Ok(stats)
}

/// `SMSG_ARENA_TEAM_INVITE` (`0x350`): `cstring inviter, cstring team_name`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArenaTeamInvite {
    pub inviter: String,
    pub team_name: String,
}

pub fn read_arena_team_invite(body: &[u8]) -> Result<ArenaTeamInvite> {
    let mut r = Reader::new(body);
    let invite = ArenaTeamInvite {
        inviter: r.cstring()?,
        team_name: r.cstring()?,
    };
    r.finish()?;
    Ok(invite)
}

/// `SMSG_ARENA_TEAM_EVENT` (`0x357`): `u8 event, u8 string_count`, that many strings, then a
/// `u64` guid only when the caller passed a non-empty one.
///
/// The packet has no flag for the guid: it is present exactly when eight bytes remain after the
/// strings. No stock caller passes one (every `BroadcastEvent` call uses `ObjectGuid::Empty`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArenaTeamEvent {
    /// `ArenaTeamEvents` (`ArenaTeam.h:61-69`).
    pub event: u8,
    pub strings: Vec<String>,
    pub guid: Option<u64>,
}

pub fn read_arena_team_event(body: &[u8]) -> Result<ArenaTeamEvent> {
    let mut r = Reader::new(body);
    let event = r.u8()?;
    let count = bounded_count(
        usize::from(r.u8()?),
        MAX_ARENA_TEAM_EVENT_STRINGS,
        "arena team event string count",
    )?;
    let mut strings = Vec::with_capacity(count);
    for _ in 0..count {
        strings.push(r.cstring()?);
    }
    let guid = match r.remaining() {
        0 => None,
        8 => Some(r.u64()?),
        _ => None,
    };
    r.finish()?;
    Ok(ArenaTeamEvent {
        event,
        strings,
        guid,
    })
}

/// `SMSG_ARENA_TEAM_COMMAND_RESULT` (`0x349`): `u32 action, cstring team, cstring player,
/// u32 error`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArenaTeamCommandResult {
    /// `ArenaTeamCommandTypes` (`ArenaTeam.h:30-36`).
    pub action: u32,
    pub team: String,
    pub player: String,
    /// `ArenaTeamCommandErrors` (`ArenaTeam.h:38-59`); 0 is success.
    pub error: u32,
}

pub fn read_arena_team_command_result(body: &[u8]) -> Result<ArenaTeamCommandResult> {
    let mut r = Reader::new(body);
    let result = ArenaTeamCommandResult {
        action: r.u32()?,
        team: r.cstring()?,
        player: r.cstring()?,
        error: r.u32()?,
    };
    r.finish()?;
    Ok(result)
}

/// `CMSG_ARENA_TEAM_ROSTER` (`ArenaTeamHandler.cpp:64`): the team id to fetch a roster for.
pub fn arena_team_roster(team_id: u32) -> Vec<u8> {
    team_id.to_le_bytes().to_vec()
}

/// `CMSG_ARENA_TEAM_INVITE` (`ArenaTeamHandler.cpp:86`): `u32 team_id, cstring invited_name`.
pub fn arena_team_invite(team_id: u32, name: &str) -> Vec<u8> {
    let mut p = team_id.to_le_bytes().to_vec();
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p
}

/// `CMSG_ARENA_TEAM_ACCEPT` (`ArenaTeamHandler.cpp:170`): empty.
pub fn arena_team_accept() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_ARENA_TEAM_DECLINE` (`ArenaTeamHandler.cpp:203`): empty.
pub fn arena_team_decline() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_ARENA_TEAM_LEAVE` (`ArenaTeamHandler.cpp:211`): `u32 team_id`.
pub fn arena_team_leave(team_id: u32) -> Vec<u8> {
    team_id.to_le_bytes().to_vec()
}

/// `CMSG_ARENA_TEAM_REMOVE` (`ArenaTeamHandler.cpp:300`): `u32 team_id, cstring name`.
pub fn arena_team_remove(team_id: u32, name: &str) -> Vec<u8> {
    let mut p = team_id.to_le_bytes().to_vec();
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p
}

/// `CMSG_ARENA_TEAM_DISBAND` (`ArenaTeamHandler.cpp:268`): `u32 team_id`.
pub fn arena_team_disband(team_id: u32) -> Vec<u8> {
    team_id.to_le_bytes().to_vec()
}

/// `CMSG_ARENA_TEAM_LEADER` (`ArenaTeamHandler.cpp:365`): `u32 team_id, cstring name`.
pub fn arena_team_leader(team_id: u32, name: &str) -> Vec<u8> {
    let mut p = team_id.to_le_bytes().to_vec();
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn outbound_writers_put_the_team_id_then_a_null_terminated_name() {
        let mut named = 42u32.to_le_bytes().to_vec();
        named.extend_from_slice(b"Firna");
        named.push(0);
        assert_eq!(arena_team_invite(42, "Firna"), named);
        assert_eq!(arena_team_remove(42, "Firna"), named);
        assert_eq!(arena_team_leader(42, "Firna"), named);

        assert_eq!(arena_team_roster(7), 7u32.to_le_bytes().to_vec());
        assert_eq!(arena_team_leave(7), 7u32.to_le_bytes().to_vec());
        assert_eq!(arena_team_disband(7), 7u32.to_le_bytes().to_vec());
        assert!(arena_team_accept().is_empty());
        assert!(arena_team_decline().is_empty());
    }

    #[test]
    fn an_event_guid_is_present_only_as_a_trailing_eight_bytes() {
        let mut body = vec![3, 2];
        body.extend_from_slice(b"Firna\0Team\0");
        let event = read_arena_team_event(&body).unwrap();
        assert_eq!(event.event, 3);
        assert_eq!(event.strings, vec!["Firna".to_owned(), "Team".to_owned()]);
        assert_eq!(event.guid, None);

        body.extend_from_slice(&7u64.to_le_bytes());
        assert_eq!(read_arena_team_event(&body).unwrap().guid, Some(7));

        body.push(0);
        assert!(read_arena_team_event(&body).is_err());
    }
}
