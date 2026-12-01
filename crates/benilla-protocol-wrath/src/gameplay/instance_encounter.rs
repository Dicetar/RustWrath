//! 12340 Boss Encounter unit frames, Instance Lockout Warning, Raid Instance / Reset
//! notifications, Glyph Removal, and Server-First Achievement broadcast codecs.
//!
//! Layouts match AzerothCore 3.3.5a build 12340 (`InstanceScript.cpp`, `Map.cpp`, `Player.cpp`,
//! `MiscHandler.cpp`, `SpellHandler.cpp`, `AchievementMgr.cpp`). Pure framing; owns no game state.

use anyhow::Result;

use super::Reader;

/// Decoded `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` (`0x214`, `InstanceScript::SendEncounterUnit`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EncounterFrameUpdate {
    /// `0` (`ENCOUNTER_FRAME_ENGAGE`): add or refresh a boss frame (`boss1..boss4`).
    Engage { unit_guid: u64, priority: u8 },
    /// `1` (`ENCOUNTER_FRAME_DISENGAGE`): remove a boss from the encounter unit frames.
    Disengage { unit_guid: u64 },
    /// `2` (`ENCOUNTER_FRAME_UPDATE_PRIORITY`): update display priority of an active boss unit.
    UpdatePriority { unit_guid: u64, priority: u8 },
    /// `3` (`ENCOUNTER_FRAME_ADD_TIMER`): add an encounter timer entry.
    AddTimer { timer_type: u8 },
    /// `4` (`ENCOUNTER_FRAME_ENABLE_OBJECTIVE`): enable an encounter objective index.
    EnableObjective { objective_id: u8 },
    /// `5` (`ENCOUNTER_FRAME_UPDATE_OBJECTIVE`): update an encounter objective value.
    UpdateObjective { objective_id: u8, value: u8 },
    /// `6` (`ENCOUNTER_FRAME_DISABLE_OBJECTIVE`): disable an encounter objective index.
    DisableObjective { objective_id: u8 },
    /// `7` (`ENCOUNTER_FRAME_REFRESH_FRAMES`): request a boss encounter frame refresh.
    RefreshFrames,
    /// Unrecognized `EncounterFrameType` value.
    Unknown { frame_type: u32 },
}

/// Decoded `SMSG_INSTANCE_LOCK_WARNING_QUERY` (`0x147`).
///
/// Sent when a player enters a bound instance and must accept the lockout (`time_ms > 0`) or
/// when the pending lockout prompt is cleared (`time_ms == 0`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InstanceLockWarningQuery {
    pub time_ms: u32,
    pub completed_encounter_mask: u32,
    pub locked: bool,
}

/// Decoded `SMSG_RAID_GROUP_ONLY` (`0x286`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RaidGroupOnly {
    pub delay_ms: u32,
    pub reason: u32,
}

/// Decoded 3.3.5a `SMSG_RAID_INSTANCE_MESSAGE` (`0x2FA`, `Player::SendInstanceResetWarning`).
///
/// Build 12340 carries `difficulty` between `map_id` and `reset_secs`, plus optional trailing
/// `locked` / `extended` flags on `RAID_INSTANCE_WELCOME` (`message_type == 4`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RaidInstanceMessage {
    pub message_type: u32,
    pub map_id: u32,
    pub difficulty: u32,
    pub reset_secs: u32,
    pub locked: bool,
    pub extended: bool,
}

/// Decoded `SMSG_INSTANCE_RESET_FAILED` (`0x31F`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InstanceResetFailed {
    pub reason: u32,
    pub map_id: u32,
}

/// Decoded `SMSG_SERVER_FIRST_ACHIEVEMENT` (`0x498`, `AchievementMgr::BroadcastAchievement`).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServerFirstAchievement {
    pub player_name: String,
    pub player_guid: u64,
    pub achievement_id: u32,
    pub link_flags: u32,
}

/// Decode `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` (`0x214`).
pub fn read_update_instance_encounter_unit(body: &[u8]) -> Result<EncounterFrameUpdate> {
    let mut r = Reader::new(body);
    let frame_type = r.u32()?;
    let update = match frame_type {
        0 => {
            let unit_guid = r.packed_guid()?;
            let priority = if r.remaining() > 0 { r.u8()? } else { 0 };
            r.finish()?;
            EncounterFrameUpdate::Engage {
                unit_guid,
                priority,
            }
        }
        1 => {
            let unit_guid = r.packed_guid()?;
            if r.remaining() > 0 {
                let _unused = r.u8()?;
            }
            r.finish()?;
            EncounterFrameUpdate::Disengage { unit_guid }
        }
        2 => {
            let unit_guid = r.packed_guid()?;
            let priority = r.u8()?;
            r.finish()?;
            EncounterFrameUpdate::UpdatePriority {
                unit_guid,
                priority,
            }
        }
        3 => {
            let timer_type = r.u8()?;
            r.finish()?;
            EncounterFrameUpdate::AddTimer { timer_type }
        }
        4 => {
            let objective_id = r.u8()?;
            r.finish()?;
            EncounterFrameUpdate::EnableObjective { objective_id }
        }
        5 => {
            let objective_id = r.u8()?;
            let value = r.u8()?;
            r.finish()?;
            EncounterFrameUpdate::UpdateObjective {
                objective_id,
                value,
            }
        }
        6 => {
            let objective_id = r.u8()?;
            r.finish()?;
            EncounterFrameUpdate::DisableObjective { objective_id }
        }
        7 => {
            r.finish()?;
            EncounterFrameUpdate::RefreshFrames
        }
        _ => EncounterFrameUpdate::Unknown { frame_type },
    };
    Ok(update)
}

/// Decode `SMSG_INSTANCE_LOCK_WARNING_QUERY` (`0x147`):
/// `u32 time_ms, u32 completed_encounter_mask, u8 locked`.
pub fn read_instance_lock_warning_query(body: &[u8]) -> Result<InstanceLockWarningQuery> {
    let mut r = Reader::new(body);
    let time_ms = r.u32()?;
    let completed_encounter_mask = r.u32()?;
    let locked = r.u8()? != 0;
    r.finish()?;
    Ok(InstanceLockWarningQuery {
        time_ms,
        completed_encounter_mask,
        locked,
    })
}

/// Decode `SMSG_RAID_GROUP_ONLY` (`0x286`): `u32 delay_ms, u32 reason`.
pub fn read_raid_group_only(body: &[u8]) -> Result<RaidGroupOnly> {
    let mut r = Reader::new(body);
    let delay_ms = r.u32()?;
    let reason = r.u32()?;
    r.finish()?;
    Ok(RaidGroupOnly { delay_ms, reason })
}

/// Decode `SMSG_INSTANCE_SAVE_CREATED` (`0x2CB`): `u32 flag`.
pub fn read_instance_save_created(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let flag = r.u32()?;
    r.finish()?;
    Ok(flag)
}

/// Decode `SMSG_RAID_INSTANCE_MESSAGE` (`0x2FA`):
/// `u32 type, u32 map_id, u32 difficulty, u32 reset_secs [, u8 locked, u8 extended]`.
pub fn read_raid_instance_message(body: &[u8]) -> Result<RaidInstanceMessage> {
    let mut r = Reader::new(body);
    let message_type = r.u32()?;
    let map_id = r.u32()?;
    let difficulty = r.u32()?;
    let reset_secs = r.u32()?;
    let (locked, extended) = if r.remaining() >= 2 {
        (r.u8()? != 0, r.u8()? != 0)
    } else {
        (false, false)
    };
    r.finish()?;
    Ok(RaidInstanceMessage {
        message_type,
        map_id,
        difficulty,
        reset_secs,
        locked,
        extended,
    })
}

/// Decode `SMSG_INSTANCE_RESET` (`0x31E`): `u32 map_id`.
pub fn read_instance_reset(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let map_id = r.u32()?;
    r.finish()?;
    Ok(map_id)
}

/// Decode `SMSG_INSTANCE_RESET_FAILED` (`0x31F`): `u32 reason, u32 map_id`.
pub fn read_instance_reset_failed(body: &[u8]) -> Result<InstanceResetFailed> {
    let mut r = Reader::new(body);
    let reason = r.u32()?;
    let map_id = r.u32()?;
    r.finish()?;
    Ok(InstanceResetFailed { reason, map_id })
}

/// Decode `SMSG_UPDATE_LAST_INSTANCE` (`0x320`): `u32 map_id`.
pub fn read_update_last_instance(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let map_id = r.u32()?;
    r.finish()?;
    Ok(map_id)
}

/// Decode `SMSG_UPDATE_INSTANCE_OWNERSHIP` (`0x32B`): `u32 owns`.
pub fn read_update_instance_ownership(body: &[u8]) -> Result<bool> {
    let mut r = Reader::new(body);
    let owns = r.u32()? != 0;
    r.finish()?;
    Ok(owns)
}

/// Decode `SMSG_SERVER_FIRST_ACHIEVEMENT` (`0x498`):
/// `cstring player_name, u64 player_guid, u32 achievement_id, u32 link_flags`.
pub fn read_server_first_achievement(body: &[u8]) -> Result<ServerFirstAchievement> {
    let mut r = Reader::new(body);
    let player_name = r.cstring()?;
    let player_guid = r.u64()?;
    let achievement_id = r.u32()?;
    let link_flags = r.u32()?;
    r.finish()?;
    Ok(ServerFirstAchievement {
        player_name,
        player_guid,
        achievement_id,
        link_flags,
    })
}

/// Encode `CMSG_INSTANCE_LOCK_RESPONSE` (`0x13F`): `u8 accept`.
pub fn encode_instance_lock_response(accept: bool) -> Vec<u8> {
    vec![u8::from(accept)]
}

/// Encode `CMSG_REMOVE_GLYPH` (`0x48A`): `u32 glyph_slot` (`0..=5`).
pub fn encode_remove_glyph(glyph_slot: u32) -> Vec<u8> {
    glyph_slot.to_le_bytes().to_vec()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn push_packed_guid(out: &mut Vec<u8>, guid: u64) {
        let bytes = guid.to_le_bytes();
        let mut mask = 0u8;
        let mut packed = Vec::with_capacity(8);
        for (i, &b) in bytes.iter().enumerate() {
            if b != 0 {
                mask |= 1u8 << i;
                packed.push(b);
            }
        }
        out.push(mask);
        out.extend_from_slice(&packed);
    }

    #[test]
    fn decodes_encounter_frame_engage_disengage_priority_and_objectives() {
        let boss_guid = 0xF130_008F_6300_0001u64;

        let mut engage = Vec::new();
        engage.extend_from_slice(&0u32.to_le_bytes());
        push_packed_guid(&mut engage, boss_guid);
        engage.push(2);
        assert_eq!(
            read_update_instance_encounter_unit(&engage).unwrap(),
            EncounterFrameUpdate::Engage {
                unit_guid: boss_guid,
                priority: 2,
            }
        );

        let mut disengage = Vec::new();
        disengage.extend_from_slice(&1u32.to_le_bytes());
        push_packed_guid(&mut disengage, boss_guid);
        disengage.push(0);
        assert_eq!(
            read_update_instance_encounter_unit(&disengage).unwrap(),
            EncounterFrameUpdate::Disengage {
                unit_guid: boss_guid,
            }
        );

        let mut update_obj = Vec::new();
        update_obj.extend_from_slice(&5u32.to_le_bytes());
        update_obj.push(3);
        update_obj.push(75);
        assert_eq!(
            read_update_instance_encounter_unit(&update_obj).unwrap(),
            EncounterFrameUpdate::UpdateObjective {
                objective_id: 3,
                value: 75,
            }
        );

        assert_eq!(
            read_update_instance_encounter_unit(&7u32.to_le_bytes()).unwrap(),
            EncounterFrameUpdate::RefreshFrames
        );
    }

    #[test]
    fn decodes_instance_lock_warning_and_encodes_response() {
        let mut body = Vec::new();
        body.extend_from_slice(&60_000u32.to_le_bytes());
        body.extend_from_slice(&0b1011u32.to_le_bytes());
        body.push(1);
        assert_eq!(
            read_instance_lock_warning_query(&body).unwrap(),
            InstanceLockWarningQuery {
                time_ms: 60_000,
                completed_encounter_mask: 0b1011,
                locked: true,
            }
        );
        assert_eq!(encode_instance_lock_response(true), vec![1]);
        assert_eq!(encode_instance_lock_response(false), vec![0]);
    }

    #[test]
    fn decodes_raid_instance_message_and_resets() {
        let mut welcome = Vec::new();
        welcome.extend_from_slice(&4u32.to_le_bytes());
        welcome.extend_from_slice(&631u32.to_le_bytes()); // Icecrown Citadel
        welcome.extend_from_slice(&1u32.to_le_bytes()); // 25-player normal
        welcome.extend_from_slice(&86_400u32.to_le_bytes());
        welcome.push(1);
        welcome.push(0);
        assert_eq!(
            read_raid_instance_message(&welcome).unwrap(),
            RaidInstanceMessage {
                message_type: 4,
                map_id: 631,
                difficulty: 1,
                reset_secs: 86_400,
                locked: true,
                extended: false,
            }
        );

        assert_eq!(read_instance_reset(&631u32.to_le_bytes()).unwrap(), 631);
        let mut fail = Vec::new();
        fail.extend_from_slice(&1u32.to_le_bytes());
        fail.extend_from_slice(&631u32.to_le_bytes());
        assert_eq!(
            read_instance_reset_failed(&fail).unwrap(),
            InstanceResetFailed {
                reason: 1,
                map_id: 631,
            }
        );
        assert!(read_update_instance_ownership(&1u32.to_le_bytes()).unwrap());
        assert_eq!(
            read_raid_group_only(&[0x60, 0xEA, 0, 0, 1, 0, 0, 0]).unwrap(),
            RaidGroupOnly {
                delay_ms: 60_000,
                reason: 1,
            }
        );
    }

    #[test]
    fn decodes_server_first_achievement_and_encodes_remove_glyph() {
        let mut body = Vec::new();
        body.extend_from_slice(b"Firna\0");
        body.extend_from_slice(&0x0000_0000_0000_0042u64.to_le_bytes());
        body.extend_from_slice(&4576u32.to_le_bytes());
        body.extend_from_slice(&1u32.to_le_bytes());
        assert_eq!(
            read_server_first_achievement(&body).unwrap(),
            ServerFirstAchievement {
                player_name: "Firna".into(),
                player_guid: 0x42,
                achievement_id: 4576,
                link_flags: 1,
            }
        );
        assert_eq!(encode_remove_glyph(3), 3u32.to_le_bytes().to_vec());
    }
}
