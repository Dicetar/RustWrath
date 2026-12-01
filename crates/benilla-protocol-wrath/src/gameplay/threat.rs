//! 12340 threat-list messages: the per-unit lists the threat meter and the target-of-target
//! threat glow read.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`), `src/server/game/Combat/ThreatManager.cpp`:
//!
//! * `SMSG_THREAT_CLEAR` (`:861-866`): `packed guid unit`
//! * `SMSG_THREAT_REMOVE` (`:868-874`): `packed guid unit, packed guid victim`
//! * `SMSG_HIGHEST_THREAT_UPDATE` / `SMSG_THREAT_UPDATE` (`:876-895`): `packed guid unit`, then
//!   for the highest-threat form only `packed guid new_top`, then `u32 count` and `count` rows of
//!   `packed guid victim, u32 threat`. The threat word is the server's float threat times 100.
//!
//! The server broadcasts these for every unit in range with a threat list, not only the player's
//! target. This module owns no state.

use super::{bounded_count, Reader};
use anyhow::Result;

/// Safety ceiling for one unit's threat list. The writer sends every available reference and
/// declares no bound; a 40-player raid with pets, guardians and totems stays far below it.
pub const MAX_THREAT_ENTRIES: usize = 1024;

/// One row of a threat list.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ThreatEntry {
    pub victim: u64,
    /// `ThreatReference::GetThreat() * 100`, truncated to a `u32`.
    pub threat: u32,
}

/// `SMSG_HIGHEST_THREAT_UPDATE` and `SMSG_THREAT_UPDATE`: `unit`'s whole sorted threat list.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ThreatList {
    pub unit: u64,
    /// The unit's new current victim; only the highest-threat form carries it.
    pub new_top: Option<u64>,
    pub entries: Vec<ThreatEntry>,
}

/// `SMSG_THREAT_REMOVE`: `victim` left `unit`'s threat list.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ThreatRemove {
    pub unit: u64,
    pub victim: u64,
}

fn read_threat_list(body: &[u8], highest: bool) -> Result<ThreatList> {
    let mut r = Reader::new(body);
    let unit = r.packed_guid()?;
    let new_top = if highest {
        Some(r.packed_guid()?)
    } else {
        None
    };
    let count = bounded_count(r.u32()? as usize, MAX_THREAT_ENTRIES, "threat list count")?;
    let mut entries = Vec::with_capacity(count);
    for _ in 0..count {
        entries.push(ThreatEntry {
            victim: r.packed_guid()?,
            threat: r.u32()?,
        });
    }
    r.finish()?;
    Ok(ThreatList {
        unit,
        new_top,
        entries,
    })
}

/// `SMSG_HIGHEST_THREAT_UPDATE` (`0x482`).
pub fn read_highest_threat_update(body: &[u8]) -> Result<ThreatList> {
    read_threat_list(body, true)
}

/// `SMSG_THREAT_UPDATE` (`0x483`).
pub fn read_threat_update(body: &[u8]) -> Result<ThreatList> {
    read_threat_list(body, false)
}

/// `SMSG_THREAT_REMOVE` (`0x484`).
pub fn read_threat_remove(body: &[u8]) -> Result<ThreatRemove> {
    let mut r = Reader::new(body);
    let remove = ThreatRemove {
        unit: r.packed_guid()?,
        victim: r.packed_guid()?,
    };
    r.finish()?;
    Ok(remove)
}

/// `SMSG_THREAT_CLEAR` (`0x485`): the unit whose list was emptied.
pub fn read_threat_clear(body: &[u8]) -> Result<u64> {
    let mut r = Reader::new(body);
    let unit = r.packed_guid()?;
    r.finish()?;
    Ok(unit)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_highest_form_carries_the_new_top_before_the_list() {
        // unit 0x10 packed, top 0x20 packed, one row: victim 0x20 at 150.00 threat.
        let body = [
            0x01, 0x10, 0x01, 0x20, 1, 0, 0, 0, 0x01, 0x20, 0x98, 0x3A, 0, 0,
        ];
        let list = read_highest_threat_update(&body).unwrap();
        assert_eq!(list.unit, 0x10);
        assert_eq!(list.new_top, Some(0x20));
        assert_eq!(
            list.entries,
            vec![ThreatEntry {
                victim: 0x20,
                threat: 15000
            }]
        );
        // The plain form has no top guid, so the same bytes misalign and are rejected.
        assert!(read_threat_update(&body).is_err());
    }
}
