//! 12340 achievement packets: the earned list and criteria progress the server sends at login
//! (`SMSG_ALL_ACHIEVEMENT_DATA`) or for an inspected character (`SMSG_RESPOND_INSPECT_ACHIEVEMENTS`),
//! one earned achievement (`SMSG_ACHIEVEMENT_EARNED`), one criteria counter
//! (`SMSG_CRITERIA_UPDATE`) and the two deletes. This module owns no game state.
//!
//! Source anchors (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`):
//! `AchievementMgr::BuildAllDataPacket` (`AchievementMgr.cpp:2404-2437`),
//! `SendAchievementEarned` (`:762-767`), `SendCriteriaUpdate` (`:770-789`), `Reset` (`:494-509`),
//! and `ByteBuffer::AppendPackedTime` (`ByteBuffer.cpp:137-141`).

use super::Reader;
use anyhow::Result;

/// The list terminator `BuildAllDataPacket` writes after each half (`int32(-1)`).
const END_OF_LIST: u32 = 0xFFFF_FFFF;

/// A packed calendar date, `AppendPackedTime`: the year since 2000 in bits 24..29, the month
/// (0-based) in bits 20..24, the day (0-based) in bits 14..20, then weekday, hour and minute.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PackedDate(pub u32);

impl PackedDate {
    /// `(month, day, year)`, each zero-based or since 2000 as the wire holds it.
    pub fn month_day_year(self) -> (i32, i32, i32) {
        let w = self.0;
        (
            ((w >> 20) & 0xF) as i32,
            ((w >> 14) & 0x3F) as i32,
            ((w >> 24) & 0x1F) as i32,
        )
    }
}

/// One criteria row: its counter (written as a packed guid), the date it last moved, and the
/// timed-criteria flag (`1` keeps the client's counter at 0 while a timer runs).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CriteriaProgress {
    pub criteria_id: u32,
    pub counter: u64,
    pub flags: u32,
    pub date: PackedDate,
}

/// `SMSG_ALL_ACHIEVEMENT_DATA` and `SMSG_RESPOND_INSPECT_ACHIEVEMENTS`: `inspected` is the
/// inspected character for the latter, `None` for our own list.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AchievementData {
    pub inspected: Option<u64>,
    /// Earned achievements in the server's order, hidden ones already left out by the server.
    pub earned: Vec<(u32, PackedDate)>,
    pub criteria: Vec<CriteriaProgress>,
}

/// `SMSG_ACHIEVEMENT_EARNED`, sent to everyone in say range of `guid`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AchievementEarned {
    pub guid: u64,
    pub achievement_id: u32,
    pub date: PackedDate,
}

/// The body both all-data packets share, after the inspect packet's guid.
fn read_lists(r: &mut Reader, inspected: Option<u64>) -> Result<AchievementData> {
    let mut earned = Vec::new();
    loop {
        let id = r.u32()?;
        if id == END_OF_LIST {
            break;
        }
        earned.push((id, PackedDate(r.u32()?)));
    }
    let mut criteria = Vec::new();
    loop {
        let criteria_id = r.u32()?;
        if criteria_id == END_OF_LIST {
            break;
        }
        let counter = r.packed_guid()?;
        let _player = r.packed_guid()?;
        let flags = r.u32()?;
        let date = PackedDate(r.u32()?);
        let _elapsed = r.u32()?;
        let _since_creation_or_elapsed = r.u32()?;
        criteria.push(CriteriaProgress {
            criteria_id,
            counter,
            flags,
            date,
        });
    }
    Ok(AchievementData {
        inspected,
        earned,
        criteria,
    })
}

/// `SMSG_ALL_ACHIEVEMENT_DATA`.
pub fn read_all_achievement_data(body: &[u8]) -> Result<AchievementData> {
    read_lists(&mut Reader::new(body), None)
}

/// `SMSG_RESPOND_INSPECT_ACHIEVEMENTS`: the inspected character's packed guid, then the lists.
pub fn read_inspect_achievements(body: &[u8]) -> Result<AchievementData> {
    let mut r = Reader::new(body);
    let guid = r.packed_guid()?;
    read_lists(&mut r, Some(guid))
}

/// `SMSG_ACHIEVEMENT_EARNED`: packed guid, id, packed date, then a zero.
pub fn read_achievement_earned(body: &[u8]) -> Result<AchievementEarned> {
    let mut r = Reader::new(body);
    Ok(AchievementEarned {
        guid: r.packed_guid()?,
        achievement_id: r.u32()?,
        date: PackedDate(r.u32()?),
    })
}

/// `SMSG_CRITERIA_UPDATE`: id, the counter as a packed guid, our packed guid, the timed flag,
/// the packed date, then two elapsed-time words.
pub fn read_criteria_update(body: &[u8]) -> Result<CriteriaProgress> {
    let mut r = Reader::new(body);
    let criteria_id = r.u32()?;
    let counter = r.packed_guid()?;
    let _player = r.packed_guid()?;
    let flags = r.u32()?;
    let date = PackedDate(r.u32()?);
    Ok(CriteriaProgress {
        criteria_id,
        counter,
        flags,
        date,
    })
}

/// `SMSG_ACHIEVEMENT_DELETED` or `SMSG_CRITERIA_DELETED`: one id.
pub fn read_deleted(body: &[u8]) -> Result<u32> {
    Reader::new(body).u32()
}

/// `SMSG_SERVER_FIRST_ACHIEVEMENT` (`0x498`), the realm-first broadcast
/// (`AchievementMgr::CompletedAchievement`, `AchievementMgr.cpp:723-751`): `cstring name,
/// u64 player, u32 achievement_id, u32 linked`.
///
/// `name` is the guild's for a realm-first kill by a guild member, else the player's. `linked` is
/// 1 when the receiver may show the name as a clickable player link (the earner's own faction)
/// and 0 for plain text (the guild form and the other faction).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServerFirstAchievement {
    pub name: String,
    pub player: u64,
    pub achievement_id: u32,
    pub linked: bool,
}

pub fn read_server_first_achievement(body: &[u8]) -> Result<ServerFirstAchievement> {
    let mut r = Reader::new(body);
    let first = ServerFirstAchievement {
        name: r.cstring()?,
        player: r.u64()?,
        achievement_id: r.u32()?,
        linked: r.u32()? != 0,
    };
    r.finish()?;
    Ok(first)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn date(year: u32, month: u32, day: u32) -> u32 {
        (year << 24) | (month << 20) | (day << 14) | (3 << 11) | (14 << 6) | 30
    }

    /// The login list: earned rows to the first terminator, criteria rows (counter and player as
    /// packed guids) to the second, and the date's fields as the wire packs them.
    #[test]
    fn the_login_list_reads_both_halves_and_the_packed_dates() {
        let mut b = Vec::new();
        b.extend(6u32.to_le_bytes());
        b.extend(date(26, 10, 28).to_le_bytes());
        b.extend(END_OF_LIST.to_le_bytes());
        b.extend(111u32.to_le_bytes());
        b.extend([0x01, 0x05]); // counter 5
        b.extend([0x01, 0x22]); // player 0x22
        b.extend(0u32.to_le_bytes());
        b.extend(date(26, 10, 27).to_le_bytes());
        b.extend(60u32.to_le_bytes());
        b.extend(60u32.to_le_bytes());
        b.extend(END_OF_LIST.to_le_bytes());
        let data = read_all_achievement_data(&b).unwrap();
        assert_eq!(data.inspected, None);
        assert_eq!(data.earned.len(), 1);
        assert_eq!(data.earned[0].0, 6);
        assert_eq!(data.earned[0].1.month_day_year(), (10, 28, 26));
        assert_eq!(
            data.criteria,
            vec![CriteriaProgress {
                criteria_id: 111,
                counter: 5,
                flags: 0,
                date: PackedDate(date(26, 10, 27)),
            }]
        );
        assert!(read_all_achievement_data(&b[..b.len() - 1]).is_err());
    }
}
