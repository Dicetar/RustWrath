//! `SMSG_UPDATE_LFG_LIST` (`0x360`): the 12340 raid browser ("Looking for Raid") list.
//!
//! Layout is the pinned AzerothCore writer (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`), `src/server/game/DungeonFinding/LFGMgr.cpp`:
//! the empty reply `SendRaidBrowserCachedList` (`:1050-1068`), the rows `RBPacketAppendGroup` /
//! `RBPacketAppendPlayer` (`:1325-1393`), and the two list shapes `RBPacketBuildDifference` /
//! `RBPacketBuildFull` (`:1395-1433`). Flag bits are `LfgUpdateFlag` (`LFGMgr.h:133-144`); the
//! `Opcodes.h:894` comment documents the same layout.
//!
//! `u32 lfg_type, u32 dungeon_id, u8 is_update`; an update then carries `u32 removed_count` and
//! that many `u64` guids. Both shapes continue with `u32 group_count, u32 unknown`, the group
//! rows, `u32 player_count, u32 unknown` and the player rows. Each row is `u64 guid, u32 flags`
//! and the fields its flags select, in bit order. This module owns no state.

use super::{bounded_count, DecodeError, Reader};
use anyhow::Result;

/// Safety ceiling for each list. The server lists every searcher of one faction for one raid and
/// declares no bound.
pub const MAX_RAID_BROWSER_ROWS: usize = 1024;

const FLAG_CHARACTERINFO: u32 = 0x01;
const FLAG_COMMENT: u32 = 0x02;
const FLAG_GROUPLEADER: u32 = 0x04;
const FLAG_GROUPGUID: u32 = 0x08;
const FLAG_ROLES: u32 = 0x10;
const FLAG_AREA: u32 = 0x20;
const FLAG_STATUS: u32 = 0x40;
const FLAG_BINDED: u32 = 0x80;

/// The bits a group row may carry. The writer sends only these, and the group row's layout for
/// any other bit is unknown, so a row with another bit is rejected instead of misread.
const GROUP_FLAGS: u32 = FLAG_COMMENT | FLAG_ROLES | FLAG_BINDED;
const PLAYER_FLAGS: u32 = 0xFF;

/// An instance save a row is bound to: `u64 instance, u32 encounter_mask`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RaidBrowserBind {
    pub instance: u64,
    pub encounter_mask: u32,
}

/// One group row: `u64 group`, `u32 flags`, then `cstring comment` (0x02), three role bytes
/// (0x10) and a [`RaidBrowserBind`] (0x80).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RaidBrowserGroup {
    pub guid: u64,
    pub flags: u32,
    pub comment: Option<String>,
    /// The needed tank, healer and damage counts; AzerothCore always sends zeros.
    pub roles: Option<[u8; 3]>,
    pub bind: Option<RaidBrowserBind>,
}

/// A player row's character sheet (flag 0x01), in wire order. AzerothCore fills only level,
/// class, race, talents, online and item level; the rest are zero.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RaidBrowserCharacter {
    pub level: u8,
    pub class: u8,
    pub race: u8,
    /// Points spent in each talent tree.
    pub talents: [u8; 3],
    pub armor: u32,
    pub spell_damage: u32,
    pub spell_heal: u32,
    pub crit_rating_melee: u32,
    pub crit_rating_ranged: u32,
    pub crit_rating_spell: u32,
    pub mp5: f32,
    pub mp5_combat: f32,
    pub attack_power: u32,
    pub agility: u32,
    pub health: u32,
    pub mana: u32,
    /// The client's talent-points word, which AzerothCore uses as 1 online / 0 offline.
    pub online: u32,
    pub average_item_level: f32,
    pub defense_skill: u32,
    pub dodge_rating: u32,
    pub block_rating: u32,
    pub parry_rating: u32,
    pub haste_rating: u32,
    pub expertise_rating: u32,
}

/// One player row: `u64 player`, `u32 flags`, then in bit order the character sheet (0x01),
/// `cstring comment` (0x02), `u8 is_lfm` (0x04), `u64 group` (0x08), `u8 roles` (0x10),
/// `u32 area` (0x20), `u8 status` (0x40) and a [`RaidBrowserBind`] (0x80).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RaidBrowserPlayer {
    pub guid: u64,
    pub flags: u32,
    pub character: Option<RaidBrowserCharacter>,
    pub comment: Option<String>,
    /// Set for a group leader looking for more.
    pub is_lfm: Option<bool>,
    pub group: Option<u64>,
    /// `PLAYER_ROLE_*` bits.
    pub roles: Option<u8>,
    pub area: Option<u32>,
    pub status: Option<u8>,
    pub bind: Option<RaidBrowserBind>,
}

/// The whole message.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RaidBrowserList {
    /// `LFG_TYPE_RAID` (2) from AzerothCore.
    pub lfg_type: u32,
    pub dungeon_id: u32,
    /// Total groups reported by the server, before rows are paged into this update.
    pub total_groups: u32,
    /// Total players reported by the server, before rows are paged into this update.
    pub total_players: u32,
    /// A difference against the previous list rather than a full one.
    pub is_update: bool,
    /// Player guids that left the list; only an update carries them.
    pub removed: Vec<u64>,
    pub groups: Vec<RaidBrowserGroup>,
    pub players: Vec<RaidBrowserPlayer>,
}

fn row_flags(r: &mut Reader<'_>, allowed: u32, detail: &'static str) -> Result<u32> {
    let flags = r.u32()?;
    if flags & !allowed != 0 {
        return Err(DecodeError::invalid_value(detail).with_value(flags).into());
    }
    Ok(flags)
}

fn read_bind(r: &mut Reader<'_>, flags: u32) -> Result<Option<RaidBrowserBind>> {
    if flags & FLAG_BINDED == 0 {
        return Ok(None);
    }
    Ok(Some(RaidBrowserBind {
        instance: r.u64()?,
        encounter_mask: r.u32()?,
    }))
}

fn read_group(r: &mut Reader<'_>) -> Result<RaidBrowserGroup> {
    let guid = r.u64()?;
    let flags = row_flags(r, GROUP_FLAGS, "raid browser group flags")?;
    let comment = if flags & FLAG_COMMENT != 0 {
        Some(r.cstring()?)
    } else {
        None
    };
    let roles = if flags & FLAG_ROLES != 0 {
        Some([r.u8()?, r.u8()?, r.u8()?])
    } else {
        None
    };
    let bind = read_bind(r, flags)?;
    Ok(RaidBrowserGroup {
        guid,
        flags,
        comment,
        roles,
        bind,
    })
}

fn read_character(r: &mut Reader<'_>) -> Result<RaidBrowserCharacter> {
    Ok(RaidBrowserCharacter {
        level: r.u8()?,
        class: r.u8()?,
        race: r.u8()?,
        talents: [r.u8()?, r.u8()?, r.u8()?],
        armor: r.u32()?,
        spell_damage: r.u32()?,
        spell_heal: r.u32()?,
        crit_rating_melee: r.u32()?,
        crit_rating_ranged: r.u32()?,
        crit_rating_spell: r.u32()?,
        mp5: r.f32()?,
        mp5_combat: r.f32()?,
        attack_power: r.u32()?,
        agility: r.u32()?,
        health: r.u32()?,
        mana: r.u32()?,
        online: r.u32()?,
        average_item_level: r.f32()?,
        defense_skill: r.u32()?,
        dodge_rating: r.u32()?,
        block_rating: r.u32()?,
        parry_rating: r.u32()?,
        haste_rating: r.u32()?,
        expertise_rating: r.u32()?,
    })
}

fn read_player(r: &mut Reader<'_>) -> Result<RaidBrowserPlayer> {
    let guid = r.u64()?;
    let flags = row_flags(r, PLAYER_FLAGS, "raid browser player flags")?;
    let character = if flags & FLAG_CHARACTERINFO != 0 {
        Some(read_character(r)?)
    } else {
        None
    };
    let comment = if flags & FLAG_COMMENT != 0 {
        Some(r.cstring()?)
    } else {
        None
    };
    let is_lfm = if flags & FLAG_GROUPLEADER != 0 {
        Some(r.u8()? != 0)
    } else {
        None
    };
    let group = if flags & FLAG_GROUPGUID != 0 {
        Some(r.u64()?)
    } else {
        None
    };
    let roles = if flags & FLAG_ROLES != 0 {
        Some(r.u8()?)
    } else {
        None
    };
    let area = if flags & FLAG_AREA != 0 {
        Some(r.u32()?)
    } else {
        None
    };
    let status = if flags & FLAG_STATUS != 0 {
        Some(r.u8()?)
    } else {
        None
    };
    let bind = read_bind(r, flags)?;
    Ok(RaidBrowserPlayer {
        guid,
        flags,
        character,
        comment,
        is_lfm,
        group,
        roles,
        area,
        status,
        bind,
    })
}

pub fn read_update_lfg_list(body: &[u8]) -> Result<RaidBrowserList> {
    let mut r = Reader::new(body);
    let lfg_type = r.u32()?;
    let dungeon_id = r.u32()?;
    let is_update = r.u8()? != 0;
    let mut removed = Vec::new();
    if is_update {
        let count = bounded_count(
            r.u32()? as usize,
            MAX_RAID_BROWSER_ROWS,
            "raid browser removed count",
        )?;
        removed.reserve(count);
        for _ in 0..count {
            removed.push(r.u64()?);
        }
    }
    let group_count = bounded_count(
        r.u32()? as usize,
        MAX_RAID_BROWSER_ROWS,
        "raid browser group count",
    )?;
    let total_groups = r.u32()?;
    let mut groups = Vec::with_capacity(group_count);
    for _ in 0..group_count {
        groups.push(read_group(&mut r)?);
    }
    let player_count = bounded_count(
        r.u32()? as usize,
        MAX_RAID_BROWSER_ROWS,
        "raid browser player count",
    )?;
    let total_players = r.u32()?;
    let mut players = Vec::with_capacity(player_count);
    for _ in 0..player_count {
        players.push(read_player(&mut r)?);
    }
    r.finish()?;
    Ok(RaidBrowserList {
        lfg_type,
        dungeon_id,
        total_groups,
        total_players,
        is_update,
        removed,
        groups,
        players,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_solo_searcher_row_reads_its_flagged_fields_in_bit_order() {
        let mut body = Vec::new();
        body.extend_from_slice(&2u32.to_le_bytes()); // LFG_TYPE_RAID
        body.extend_from_slice(&249u32.to_le_bytes());
        body.push(0); // full list
        body.extend_from_slice(&0u32.to_le_bytes()); // no groups
        body.extend_from_slice(&0u32.to_le_bytes());
        body.extend_from_slice(&1u32.to_le_bytes()); // one player
        body.extend_from_slice(&0u32.to_le_bytes());
        body.extend_from_slice(&9u64.to_le_bytes());
        // Solo and not a leader: character, comment, roles, area and bind.
        let flags = FLAG_CHARACTERINFO | FLAG_COMMENT | FLAG_ROLES | FLAG_AREA | FLAG_BINDED;
        body.extend_from_slice(&flags.to_le_bytes());
        body.extend_from_slice(&[80, 1, 1, 0, 51, 20]);
        body.extend_from_slice(&[0; 4 * 6]);
        body.extend_from_slice(&[0; 4 * 2]); // mp5 pair
        body.extend_from_slice(&[0; 4 * 4]);
        body.extend_from_slice(&1u32.to_le_bytes()); // online
        body.extend_from_slice(&200f32.to_le_bytes());
        body.extend_from_slice(&[0; 4 * 6]);
        body.extend_from_slice(b"lf tank\0");
        body.push(2); // roles
        body.extend_from_slice(&4197u32.to_le_bytes());
        body.extend_from_slice(&0u64.to_le_bytes());
        body.extend_from_slice(&0u32.to_le_bytes());

        let list = read_update_lfg_list(&body).unwrap();
        let player = &list.players[0];
        let character = player.character.as_ref().unwrap();
        assert_eq!((character.level, character.talents), (80, [0, 51, 20]));
        assert_eq!(character.online, 1);
        assert_eq!(player.comment.as_deref(), Some("lf tank"));
        assert_eq!((player.is_lfm, player.group), (None, None));
        assert_eq!((player.roles, player.area), (Some(2), Some(4197)));
        assert!(player.bind.is_some());
    }
}
