//! 12340 Looking For Raid / LFG Browser (`0x35E`–`0x360`), Wintergrasp Hearth & Resurrect
//! (`0x49C`), and Vendor Item Refund (`0x4B2`–`0x4B5`) wire codecs.
//!
//! Layouts match AzerothCore 3.3.5a build 12340 (`LFGPackets.cpp`, `LFGHandler.cpp`,
//! `ItemHandler.cpp`, `Player.cpp`, `BattlefieldHandler.cpp`) and the pinned 12340 client
//! decomp (`Packet_SMSG_LFG_LFR_LIST`, `Packet_SMSG_ITEM_REFUND_INFO_RESPONSE`,
//! `Packet_SMSG_ITEM_REFUND_RESULT`). Pure framing; owns no game state.

use anyhow::Result;

use super::{DecodeError, Reader};

/// Conservative cap on group rows in a single `SMSG_LFG_LFR_LIST` packet.
pub const MAX_LFR_GROUPS: u32 = 512;

/// Conservative cap on player rows in a single `SMSG_LFG_LFR_LIST` packet.
pub const MAX_LFR_PLAYERS: u32 = 2048;

/// Number of extended-cost item slots in `SMSG_ITEM_REFUND_INFO_RESPONSE`
/// (`MAX_ITEM_EXTENDED_COST_REQUIREMENTS = 5`).
pub const MAX_REFUND_EXTENDED_COST_ITEMS: usize = 5;

/// `LfgUpdateFlag` bit `0x01` on a group entry: carries a `cstring` comment.
pub const LFR_GROUP_FLAG_COMMENT: u32 = 0x01;
/// `LfgUpdateFlag` bit `0x02` on a group entry: carries 3 role bytes `(tanks, healers, dps)`.
pub const LFR_GROUP_FLAG_ROLES: u32 = 0x02;

/// `LfgUpdateFlag` bit `0x01` on a player entry: carries the 20-field character stat block.
pub const LFR_PLAYER_FLAG_CHAR_INFO: u32 = 0x01;
/// `LfgUpdateFlag` bit `0x02` on a player entry: carries a `cstring` comment.
pub const LFR_PLAYER_FLAG_COMMENT: u32 = 0x02;
/// `LfgUpdateFlag` bit `0x04` on a player entry: carries `u8 is_leader`.
pub const LFR_PLAYER_FLAG_GROUP_LEADER: u32 = 0x04;
/// `LfgUpdateFlag` bit `0x08` on a player entry: carries `u64 group_guid`.
pub const LFR_PLAYER_FLAG_GROUP_GUID: u32 = 0x08;
/// `LfgUpdateFlag` bit `0x10` on a player entry: carries `u8 roles`.
pub const LFR_PLAYER_FLAG_ROLES: u32 = 0x10;
/// `LfgUpdateFlag` bit `0x20` on a player entry: carries `u32 area_id`.
pub const LFR_PLAYER_FLAG_AREA: u32 = 0x20;
/// `LfgUpdateFlag` bit `0x40` on a player entry: carries `u8 status`.
pub const LFR_PLAYER_FLAG_STATUS: u32 = 0x40;
/// `LfgUpdateFlag` bit `0x80` on a player entry: carries `u64 instance_guid, u32 encounter_mask`
/// (in 12340 `Packet_SMSG_LFG_LFR_LIST`, `0x80` gates the binding info when not always present).
pub const LFR_PLAYER_FLAG_BIND: u32 = 0x80;

/// One group entry inside `SMSG_LFG_LFR_LIST` (`0x360`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LfrGroupEntry {
    pub guid: u64,
    pub flags: u32,
    pub comment: Option<String>,
    /// `[tanks_needed, healers_needed, dps_needed]` when `flags & LFR_GROUP_FLAG_ROLES != 0`.
    pub roles_needed: Option<[u8; 3]>,
    pub instance_guid: u64,
    pub encounter_mask: u32,
}

/// Optional character stats block inside [`LfrPlayerEntry`] (`flags & LFR_PLAYER_FLAG_CHAR_INFO != 0`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LfrPlayerCharInfo {
    pub level: u8,
    pub class_id: u8,
    pub race_id: u8,
    pub talents: [u8; 3],
    pub armor: u32,
    pub spell_damage: u32,
    pub spell_heal: u32,
    pub crit_melee: u32,
    pub crit_ranged: u32,
    pub crit_spell: u32,
    pub mp5: f32,
    pub mp5_combat: f32,
    pub attack_power: u32,
    pub agility: u32,
    pub max_health: u32,
    pub max_power: u32,
    pub free_talent_points: u32,
    pub avg_item_level: f32,
    pub defense_rating: u32,
    pub dodge_rating: u32,
    pub block_rating: u32,
    pub parry_rating: u32,
    pub haste_rating: u32,
    pub expertise_rating: f32,
}

/// One player entry inside `SMSG_LFG_LFR_LIST` (`0x360`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LfrPlayerEntry {
    pub guid: u64,
    pub flags: u32,
    pub char_info: Option<LfrPlayerCharInfo>,
    pub comment: Option<String>,
    pub is_leader: Option<bool>,
    pub group_guid: Option<u64>,
    pub roles: Option<u8>,
    pub area_id: Option<u32>,
    pub status: Option<u8>,
    pub instance_guid: u64,
    pub encounter_mask: u32,
}

/// Decoded `SMSG_LFG_LFR_LIST` (`0x360`, `Packet_SMSG_LFG_LFR_LIST`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LfgLfrList {
    pub lfg_type: u32,
    pub dungeon_id: u32,
    pub updated: bool,
    pub groups: Vec<LfrGroupEntry>,
    pub players: Vec<LfrPlayerEntry>,
}

/// One extended-cost item requirement in `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemRefundExtendedItem {
    pub item_id: u32,
    pub count: u32,
}

/// Decoded `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`, `Player::SendRefundInfo`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemRefundInfoResponse {
    pub item_guid: u64,
    pub money_cost: u32,
    pub honor_point_cost: u32,
    pub arena_point_cost: u32,
    pub extended_items: [ItemRefundExtendedItem; MAX_REFUND_EXTENDED_COST_ITEMS],
    pub unk_word: u32,
    pub time_left_secs: u32,
}

/// Decoded `SMSG_ITEM_REFUND_RESULT` (`0x4B5`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemRefundResult {
    pub item_guid: u64,
    /// `0` on success; non-zero `ItemRefundResult` error code on failure.
    pub error_code: u8,
}

/// Decode `SMSG_LFG_LFR_LIST` (`0x360`).
pub fn read_lfg_lfr_list(body: &[u8]) -> Result<LfgLfrList> {
    let mut r = Reader::new(body);
    let lfg_type = r.u32()?;
    let dungeon_id = r.u32()?;
    let updated = r.u8()? != 0;
    if !updated {
        r.finish()?;
        return Ok(LfgLfrList {
            lfg_type,
            dungeon_id,
            updated: false,
            groups: Vec::new(),
            players: Vec::new(),
        });
    }

    let group_count = r.u32()?;
    if group_count > MAX_LFR_GROUPS {
        return Err(DecodeError::invalid_count("LFR group count exceeds 512")
            .with_value(group_count)
            .into());
    }
    let mut groups = Vec::with_capacity((group_count as usize).min(r.remaining() / 12));
    for _ in 0..group_count {
        let guid = r.u64()?;
        let flags = r.u32()?;
        let comment = if flags & LFR_GROUP_FLAG_COMMENT != 0 {
            Some(r.cstring()?)
        } else {
            None
        };
        let roles_needed = if flags & LFR_GROUP_FLAG_ROLES != 0 {
            Some([r.u8()?, r.u8()?, r.u8()?])
        } else {
            None
        };
        let (instance_guid, encounter_mask) = if flags & LFR_PLAYER_FLAG_BIND != 0 || r.remaining() >= 16 {
            // In build 12340, group entries carry instance_guid (u64) + encounter_mask (u32) when
            // LFG_UPDATETYPE_BIND (0x80) is set or unconditionally in the fixed tail before player_count.
            if flags & LFR_PLAYER_FLAG_BIND != 0 {
                (r.u64()?, r.u32()?)
            } else {
                (0, 0)
            }
        } else {
            (0, 0)
        };
        groups.push(LfrGroupEntry {
            guid,
            flags,
            comment,
            roles_needed,
            instance_guid,
            encounter_mask,
        });
    }

    let player_count = r.u32()?;
    if player_count > MAX_LFR_PLAYERS {
        return Err(DecodeError::invalid_count("LFR player count exceeds 2048")
            .with_value(player_count)
            .into());
    }
    let mut players = Vec::with_capacity((player_count as usize).min(r.remaining() / 12));
    for _ in 0..player_count {
        let guid = r.u64()?;
        let flags = r.u32()?;
        let char_info = if flags & LFR_PLAYER_FLAG_CHAR_INFO != 0 {
            let level = r.u8()?;
            let class_id = r.u8()?;
            let race_id = r.u8()?;
            let talents = [r.u8()?, r.u8()?, r.u8()?];
            let armor = r.u32()?;
            let spell_damage = r.u32()?;
            let spell_heal = r.u32()?;
            let crit_melee = r.u32()?;
            let crit_ranged = r.u32()?;
            let crit_spell = r.u32()?;
            let mp5 = r.f32()?;
            let mp5_combat = r.f32()?;
            let attack_power = r.u32()?;
            let agility = r.u32()?;
            let max_health = r.u32()?;
            let max_power = r.u32()?;
            let free_talent_points = r.u32()?;
            let avg_item_level = r.f32()?;
            let defense_rating = r.u32()?;
            let dodge_rating = r.u32()?;
            let block_rating = r.u32()?;
            let parry_rating = r.u32()?;
            let haste_rating = r.u32()?;
            let expertise_rating = r.f32()?;
            Some(LfrPlayerCharInfo {
                level,
                class_id,
                race_id,
                talents,
                armor,
                spell_damage,
                spell_heal,
                crit_melee,
                crit_ranged,
                crit_spell,
                mp5,
                mp5_combat,
                attack_power,
                agility,
                max_health,
                max_power,
                free_talent_points,
                avg_item_level,
                defense_rating,
                dodge_rating,
                block_rating,
                parry_rating,
                haste_rating,
                expertise_rating,
            })
        } else {
            None
        };
        let comment = if flags & LFR_PLAYER_FLAG_COMMENT != 0 {
            Some(r.cstring()?)
        } else {
            None
        };
        let is_leader = if flags & LFR_PLAYER_FLAG_GROUP_LEADER != 0 {
            Some(r.u8()? != 0)
        } else {
            None
        };
        let group_guid = if flags & LFR_PLAYER_FLAG_GROUP_GUID != 0 {
            Some(r.u64()?)
        } else {
            None
        };
        let roles = if flags & LFR_PLAYER_FLAG_ROLES != 0 {
            Some(r.u8()?)
        } else {
            None
        };
        let area_id = if flags & LFR_PLAYER_FLAG_AREA != 0 {
            Some(r.u32()?)
        } else {
            None
        };
        let status = if flags & LFR_PLAYER_FLAG_STATUS != 0 {
            Some(r.u8()?)
        } else {
            None
        };
        let (instance_guid, encounter_mask) = if flags & LFR_PLAYER_FLAG_BIND != 0 {
            (r.u64()?, r.u32()?)
        } else {
            (0, 0)
        };
        players.push(LfrPlayerEntry {
            guid,
            flags,
            char_info,
            comment,
            is_leader,
            group_guid,
            roles,
            area_id,
            status,
            instance_guid,
            encounter_mask,
        });
    }

    r.finish()?;
    Ok(LfgLfrList {
        lfg_type,
        dungeon_id,
        updated: true,
        groups,
        players,
    })
}

/// Encode `CMSG_LFG_LFR_JOIN` (`0x35E`): `u32 dungeon_id`.
pub fn encode_lfg_lfr_join(dungeon_id: u32) -> Vec<u8> {
    dungeon_id.to_le_bytes().to_vec()
}

/// Encode `CMSG_LFG_LFR_LEAVE` (`0x35F`): `u32 dungeon_id`.
pub fn encode_lfg_lfr_leave(dungeon_id: u32) -> Vec<u8> {
    dungeon_id.to_le_bytes().to_vec()
}

/// Encode `CMSG_HEARTH_AND_RESURRECT` (`0x49C`): empty body.
pub fn encode_hearth_and_resurrect() -> Vec<u8> {
    Vec::new()
}

/// Decode `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`, `Player::SendRefundInfo`):
/// `u64 item_guid, u32 money_cost, u32 honor_cost, u32 arena_cost, 5 * (u32 item_id, u32 count), u32 unk, u32 time_left_secs`.
pub fn read_item_refund_info_response(body: &[u8]) -> Result<ItemRefundInfoResponse> {
    let mut r = Reader::new(body);
    let item_guid = r.u64()?;
    let money_cost = r.u32()?;
    let honor_point_cost = r.u32()?;
    let arena_point_cost = r.u32()?;
    let mut extended_items = [ItemRefundExtendedItem::default(); MAX_REFUND_EXTENDED_COST_ITEMS];
    for slot in &mut extended_items {
        slot.item_id = r.u32()?;
        slot.count = r.u32()?;
    }
    let unk_word = r.u32()?;
    let time_left_secs = r.u32()?;
    r.finish()?;
    Ok(ItemRefundInfoResponse {
        item_guid,
        money_cost,
        honor_point_cost,
        arena_point_cost,
        extended_items,
        unk_word,
        time_left_secs,
    })
}

/// Encode `CMSG_ITEM_REFUND_INFO` (`0x4B3`): `u64 item_guid`.
pub fn encode_item_refund_info(item_guid: u64) -> Vec<u8> {
    item_guid.to_le_bytes().to_vec()
}

/// Encode `CMSG_ITEM_REFUND` (`0x4B4`): `u64 item_guid`.
pub fn encode_item_refund(item_guid: u64) -> Vec<u8> {
    item_guid.to_le_bytes().to_vec()
}

/// Decode `SMSG_ITEM_REFUND_RESULT` (`0x4B5`):
/// `u64 item_guid, u8 error_code` (plus optional refund cost summary when `error_code == 0`).
pub fn read_item_refund_result(body: &[u8]) -> Result<ItemRefundResult> {
    let mut r = Reader::new(body);
    let item_guid = r.u64()?;
    let error_code = r.u8()?;
    if error_code == 0 && r.remaining() == 52 {
        // When `error_code == 0`, stock servers may append the refunded cost summary
        // (`u32 money, u32 honor, u32 arena, 5 * (u32 item_id, u32 count)` = 52 bytes).
        for _ in 0..13 {
            let _ = r.u32()?;
        }
    }
    r.finish()?;
    Ok(ItemRefundResult {
        item_guid,
        error_code,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lfg_lfr_list_roundtrips_groups_and_players() {
        let mut pkt = Vec::new();
        pkt.extend_from_slice(&2u32.to_le_bytes()); // LFG_TYPE_RAID
        pkt.extend_from_slice(&279u32.to_le_bytes()); // Icecrown Citadel 10
        pkt.push(1); // updated
        // 1 group
        pkt.extend_from_slice(&1u32.to_le_bytes());
        pkt.extend_from_slice(&0x1F50_0000_0000_0001u64.to_le_bytes());
        let group_flags = LFR_GROUP_FLAG_COMMENT | LFR_GROUP_FLAG_ROLES | LFR_PLAYER_FLAG_BIND;
        pkt.extend_from_slice(&group_flags.to_le_bytes());
        pkt.extend_from_slice(b"ICC 10 fresh run\0");
        pkt.extend_from_slice(&[1, 1, 3]); // roles needed
        pkt.extend_from_slice(&0xABCDu64.to_le_bytes()); // instance_guid
        pkt.extend_from_slice(&0x03u32.to_le_bytes()); // encounter_mask

        // 1 player
        pkt.extend_from_slice(&1u32.to_le_bytes());
        pkt.extend_from_slice(&0x0000_0000_0000_0042u64.to_le_bytes());
        let player_flags = LFR_PLAYER_FLAG_COMMENT
            | LFR_PLAYER_FLAG_GROUP_LEADER
            | LFR_PLAYER_FLAG_GROUP_GUID
            | LFR_PLAYER_FLAG_ROLES
            | LFR_PLAYER_FLAG_AREA
            | LFR_PLAYER_FLAG_BIND;
        pkt.extend_from_slice(&player_flags.to_le_bytes());
        pkt.extend_from_slice(b"6.1k GS Holy Paladin\0");
        pkt.push(1); // is_leader
        pkt.extend_from_slice(&0x1F50_0000_0000_0001u64.to_le_bytes()); // group_guid
        pkt.push(0x04); // healer role
        pkt.extend_from_slice(&4395u32.to_le_bytes()); // Dalaran
        pkt.extend_from_slice(&0xABCDu64.to_le_bytes());
        pkt.extend_from_slice(&0x03u32.to_le_bytes());

        let decoded = read_lfg_lfr_list(&pkt).expect("valid SMSG_LFG_LFR_LIST");
        assert_eq!(decoded.lfg_type, 2);
        assert_eq!(decoded.dungeon_id, 279);
        assert!(decoded.updated);
        assert_eq!(decoded.groups.len(), 1);
        assert_eq!(
            decoded.groups[0].comment.as_deref(),
            Some("ICC 10 fresh run")
        );
        assert_eq!(decoded.groups[0].roles_needed, Some([1, 1, 3]));
        assert_eq!(decoded.groups[0].encounter_mask, 3);
        assert_eq!(decoded.players.len(), 1);
        assert_eq!(decoded.players[0].guid, 0x42);
        assert_eq!(decoded.players[0].roles, Some(0x04));
        assert_eq!(decoded.players[0].area_id, Some(4395));
    }

    #[test]
    fn item_refund_info_and_result_roundtrip() {
        let mut pkt = Vec::new();
        pkt.extend_from_slice(&0x4000_0000_0000_1234u64.to_le_bytes());
        pkt.extend_from_slice(&50_0000u32.to_le_bytes()); // 50g
        pkt.extend_from_slice(&1500u32.to_le_bytes()); // honor
        pkt.extend_from_slice(&0u32.to_le_bytes()); // arena
        // 5 extended items
        pkt.extend_from_slice(&49426u32.to_le_bytes()); // Emblem of Frost
        pkt.extend_from_slice(&60u32.to_le_bytes());
        for _ in 0..4 {
            pkt.extend_from_slice(&0u32.to_le_bytes());
            pkt.extend_from_slice(&0u32.to_le_bytes());
        }
        pkt.extend_from_slice(&0u32.to_le_bytes()); // unk
        pkt.extend_from_slice(&7185u32.to_le_bytes()); // 7185s left

        let info = read_item_refund_info_response(&pkt).expect("valid refund info");
        assert_eq!(info.item_guid, 0x4000_0000_0000_1234);
        assert_eq!(info.money_cost, 50_0000);
        assert_eq!(info.honor_point_cost, 1500);
        assert_eq!(info.extended_items[0].item_id, 49426);
        assert_eq!(info.extended_items[0].count, 60);
        assert_eq!(info.time_left_secs, 7185);

        let mut res_pkt = Vec::new();
        res_pkt.extend_from_slice(&0x4000_0000_0000_1234u64.to_le_bytes());
        res_pkt.push(0);
        let res = read_item_refund_result(&res_pkt).expect("valid refund result");
        assert_eq!(res.item_guid, 0x4000_0000_0000_1234);
        assert_eq!(res.error_code, 0);
    }

    #[test]
    fn encoders_match_12340_wire_sizes() {
        assert_eq!(encode_lfg_lfr_join(279), 279u32.to_le_bytes().to_vec());
        assert_eq!(encode_lfg_lfr_leave(279), 279u32.to_le_bytes().to_vec());
        assert!(encode_hearth_and_resurrect().is_empty());
        assert_eq!(encode_item_refund_info(99).len(), 8);
        assert_eq!(encode_item_refund(99).len(), 8);
    }
}
