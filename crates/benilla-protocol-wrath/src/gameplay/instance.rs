//! 12340 instance messages: bind warnings and saves, resets, the raid-group-only timer and the
//! boss encounter frame.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`):
//!
//! * `SMSG_INSTANCE_LOCK_WARNING_QUERY`: `Map::AddPlayerToMap` path, `src/server/game/Maps/Map.cpp:2031-2039`
//! * `SMSG_INSTANCE_SAVE_CREATED`: `Map.cpp:2205-2211`, `Player::BindToInstance`,
//!   `src/server/game/Entities/Player/PlayerStorage.cpp:6602-6612`
//! * `SMSG_UPDATE_INSTANCE_OWNERSHIP`, `SMSG_UPDATE_LAST_INSTANCE`: `Player::SendSavedInstances`,
//!   `PlayerStorage.cpp:6651-6690`
//! * `SMSG_RAID_GROUP_ONLY`: `Player::UpdateHomebindTime`,
//!   `src/server/game/Entities/Player/PlayerUpdates.cpp:1390-1425`
//! * `SMSG_INSTANCE_RESET`, `SMSG_INSTANCE_RESET_FAILED`:
//!   `src/server/game/Server/Packets/InstancePackets.cpp:20-33`, reason enum `Player.h:796-801`
//! * `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT`: `InstanceScript::SendEncounterUnit`,
//!   `src/server/game/Instances/InstanceScript.cpp:762-791`, kinds `InstanceScript.h:44-54`
//!
//! `SMSG_RAID_INSTANCE_MESSAGE` is not here: the app already reads it through the shared 1.12
//! decoder. This module owns no state.

use super::Reader;
use anyhow::Result;

/// `SMSG_INSTANCE_LOCK_WARNING_QUERY` (`0x147`): `u32 time_ms, u32 completed_mask, u8 extending`.
/// The server sends it on entering a raid whose save would bind the player, and binds them when
/// `time_ms` runs out unless they leave.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InstanceLockWarning {
    pub time_ms: u32,
    /// Bosses already killed in this instance (`GetCompletedEncounterMask`).
    pub completed_mask: u32,
    /// AzerothCore always sends 0.
    pub extending: bool,
}

pub fn read_instance_lock_warning_query(body: &[u8]) -> Result<InstanceLockWarning> {
    let mut r = Reader::new(body);
    let warning = InstanceLockWarning {
        time_ms: r.u32()?,
        completed_mask: r.u32()?,
        extending: r.u8()? != 0,
    };
    r.finish()?;
    Ok(warning)
}

/// `SMSG_RAID_GROUP_ONLY` (`0x286`): `u32 time_ms, u32 reason`. A non-zero reason starts the
/// "you are not in a raid group" countdown (60000 ms, reason 1); `0, 0` hides it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RaidGroupOnly {
    pub time_ms: u32,
    pub reason: u32,
}

pub fn read_raid_group_only(body: &[u8]) -> Result<RaidGroupOnly> {
    let mut r = Reader::new(body);
    let only = RaidGroupOnly {
        time_ms: r.u32()?,
        reason: r.u32()?,
    };
    r.finish()?;
    Ok(only)
}

/// A body that is one `u32` and nothing else.
fn one_u32(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let value = r.u32()?;
    r.finish()?;
    Ok(value)
}

/// `SMSG_INSTANCE_SAVE_CREATED` (`0x2CB`): one `u32`, always 0 from AzerothCore. The player was
/// just bound to the instance.
pub fn read_instance_save_created(body: &[u8]) -> Result<u32> {
    one_u32(body)
}

/// `SMSG_INSTANCE_RESET` (`0x31E`): the map id that was reset.
pub fn read_instance_reset(body: &[u8]) -> Result<u32> {
    one_u32(body)
}

/// `SMSG_UPDATE_LAST_INSTANCE` (`0x320`): a map id the player holds a permanent save for.
pub fn read_update_last_instance(body: &[u8]) -> Result<u32> {
    one_u32(body)
}

/// `SMSG_UPDATE_INSTANCE_OWNERSHIP` (`0x32B`): one `u32` boolean, whether the player holds any
/// permanent save.
pub fn read_update_instance_ownership(body: &[u8]) -> Result<bool> {
    one_u32(body).map(|owns| owns != 0)
}

/// `SMSG_INSTANCE_RESET_FAILED` (`0x31F`): `u32 reason, u32 map_id`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct InstanceResetFailed {
    /// `InstanceResetFailureReason`: 0 players inside, 1 players offline, 2 players zoning.
    pub reason: u32,
    pub map_id: u32,
}

pub fn read_instance_reset_failed(body: &[u8]) -> Result<InstanceResetFailed> {
    let mut r = Reader::new(body);
    let failed = InstanceResetFailed {
        reason: r.u32()?,
        map_id: r.u32()?,
    };
    r.finish()?;
    Ok(failed)
}

/// `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` (`0x214`): `u32 kind`, then a tail the kind selects.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EncounterFrameUpdate {
    /// Kind 0: `packed guid unit, u8 priority`. Show a boss frame for `unit`.
    Engage { unit: u64, priority: u8 },
    /// Kind 1: `packed guid unit, u8 priority`. Remove `unit`'s boss frame.
    Disengage { unit: u64, priority: u8 },
    /// Kind 2: `packed guid unit, u8 priority`.
    UpdatePriority { unit: u64, priority: u8 },
    /// Kind 3: `u8 value`.
    AddTimer { value: u8 },
    /// Kind 4: `u8 objective`.
    EnableObjective { objective: u8 },
    /// Kind 5: `u8 objective, u8 value`.
    UpdateObjective { objective: u8, value: u8 },
    /// Kind 6: `u8 objective`.
    DisableObjective { objective: u8 },
    /// Kind 7: no tail. Rebuild every boss frame.
    RefreshFrames,
    /// Any other kind: the writer's `default` arm sends no tail.
    Other(u32),
}

pub fn read_update_instance_encounter_unit(body: &[u8]) -> Result<EncounterFrameUpdate> {
    let mut r = Reader::new(body);
    let update = match r.u32()? {
        0 => EncounterFrameUpdate::Engage {
            unit: r.packed_guid()?,
            priority: r.u8()?,
        },
        1 => EncounterFrameUpdate::Disengage {
            unit: r.packed_guid()?,
            priority: r.u8()?,
        },
        2 => EncounterFrameUpdate::UpdatePriority {
            unit: r.packed_guid()?,
            priority: r.u8()?,
        },
        3 => EncounterFrameUpdate::AddTimer { value: r.u8()? },
        4 => EncounterFrameUpdate::EnableObjective { objective: r.u8()? },
        5 => EncounterFrameUpdate::UpdateObjective {
            objective: r.u8()?,
            value: r.u8()?,
        },
        6 => EncounterFrameUpdate::DisableObjective { objective: r.u8()? },
        7 => EncounterFrameUpdate::RefreshFrames,
        other => EncounterFrameUpdate::Other(other),
    };
    r.finish()?;
    Ok(update)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_encounter_kind_selects_the_tail() {
        assert_eq!(
            read_update_instance_encounter_unit(&[0, 0, 0, 0, 0x01, 0x2A, 1]).unwrap(),
            EncounterFrameUpdate::Engage {
                unit: 0x2A,
                priority: 1
            }
        );
        assert_eq!(
            read_update_instance_encounter_unit(&[7, 0, 0, 0]).unwrap(),
            EncounterFrameUpdate::RefreshFrames
        );
        // A refresh carries nothing after its kind.
        assert!(read_update_instance_encounter_unit(&[7, 0, 0, 0, 1]).is_err());
    }
}
