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
//! * `SMSG_RAID_INSTANCE_MESSAGE`: `Player::SendRaidInstanceMessage`,
//!   `src/server/game/Entities/Player/Player.cpp:11884-11894`
//!
//! This module owns no state.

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

/// `SMSG_RAID_INSTANCE_MESSAGE` (`0x2FA`): `u32 kind, u32 map_id, u32 difficulty, u32 seconds`,
/// then for the welcome (kind 4) only `u8 locked, u8 extended`. The client reads the two bytes
/// in its kind-4 arm alone (`CGChat::OnRaidInstanceMessage`, `ChatFrame.cpp:2349`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RaidInstanceMessage {
    /// 1 hours left, 2 minutes left, 3 minutes left (soon), 4 welcome, 5 expired.
    pub kind: u32,
    pub map_id: u32,
    /// The bind's 0-based difficulty, which the client folds into the map's name.
    pub difficulty: u32,
    /// Seconds until the lockout resets.
    pub seconds: u32,
    /// Welcome only: whether the player holds a permanent bind here.
    pub locked: bool,
    /// Welcome only: whether that bind is extended.
    pub extended: bool,
}

/// One `SMSG_RAID_INSTANCE_INFO` (`0x2CC`) row: `u32 map_id, u32 difficulty, u64 instance_id,
/// u8 locked, u8 extended, u32 reset` (`CGChat::OnRaidInstanceInfo`, `ChatFrame.cpp:5070`;
/// AzerothCore `Player::SendRaidInfo`, `PlayerStorage.cpp:6641-6646`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SavedInstance {
    pub map_id: u32,
    /// The bind's 0-based difficulty.
    pub difficulty: u32,
    pub instance_id: u64,
    /// AzerothCore always sends 1.
    pub locked: bool,
    pub extended: bool,
    /// Seconds until the lockout resets (the extended reset for an extended bind).
    pub reset: u32,
}

/// `SMSG_RAID_INSTANCE_INFO`: a `u32` count, then that many [`SavedInstance`] rows.
pub fn read_raid_instance_info(body: &[u8]) -> Result<Vec<SavedInstance>> {
    let mut r = Reader::new(body);
    let count = r.u32()?;
    // Each row is 22 bytes, so the body bounds the count before anything is allocated.
    let mut rows = Vec::with_capacity((count as usize).min(body.len() / 22));
    for _ in 0..count {
        rows.push(SavedInstance {
            map_id: r.u32()?,
            difficulty: r.u32()?,
            instance_id: r.u64()?,
            locked: r.u8()? != 0,
            extended: r.u8()? != 0,
            reset: r.u32()?,
        });
    }
    r.finish()?;
    Ok(rows)
}

/// [`RaidInstanceMessage::kind`] for the welcome, the one kind with a tail.
pub const RAID_INSTANCE_WELCOME: u32 = 4;

pub fn read_raid_instance_message(body: &[u8]) -> Result<RaidInstanceMessage> {
    let mut r = Reader::new(body);
    let mut message = RaidInstanceMessage {
        kind: r.u32()?,
        map_id: r.u32()?,
        difficulty: r.u32()?,
        seconds: r.u32()?,
        locked: false,
        extended: false,
    };
    if message.kind == RAID_INSTANCE_WELCOME {
        message.locked = r.u8()? != 0;
        message.extended = r.u8()? != 0;
    }
    r.finish()?;
    Ok(message)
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

    /// A 12340 saved-raid row is 22 bytes, its instance id a full 64-bit word; the count is exact.
    #[test]
    fn the_saved_raid_list_reads_22_byte_rows() {
        let mut body = 2u32.to_le_bytes().to_vec();
        for (map, difficulty, id, extended, reset) in [
            (533u32, 1u32, 0x1_0000_0007u64, 0u8, 3_600u32),
            (603, 0, 9, 1, 0),
        ] {
            body.extend(map.to_le_bytes());
            body.extend(difficulty.to_le_bytes());
            body.extend(id.to_le_bytes());
            body.extend([1, extended]);
            body.extend(reset.to_le_bytes());
        }
        let rows = read_raid_instance_info(&body).unwrap();
        assert_eq!(
            rows[0],
            SavedInstance {
                map_id: 533,
                difficulty: 1,
                instance_id: 0x1_0000_0007,
                locked: true,
                extended: false,
                reset: 3_600,
            }
        );
        assert!(rows[1].extended && rows[1].reset == 0);
        assert!(read_raid_instance_info(&body[..body.len() - 1]).is_err());
        assert_eq!(
            read_raid_instance_info(&0u32.to_le_bytes()).unwrap(),
            vec![]
        );
    }

    /// The 12340 body carries a difficulty word before the seconds, and only the welcome has the
    /// two lock bytes; the 1.12 reader took the difficulty for the seconds.
    #[test]
    fn the_raid_instance_message_reads_difficulty_and_the_welcome_tail() {
        let words = |w: [u32; 4]| w.iter().flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>();
        assert_eq!(
            read_raid_instance_message(&words([1, 533, 1, 7_200])).unwrap(),
            RaidInstanceMessage {
                kind: 1,
                map_id: 533,
                difficulty: 1,
                seconds: 7_200,
                locked: false,
                extended: false,
            }
        );
        let mut welcome = words([4, 603, 0, 90_000]);
        welcome.extend([1, 0]);
        let read = read_raid_instance_message(&welcome).unwrap();
        assert_eq!(
            (read.seconds, read.locked, read.extended),
            (90_000, true, false)
        );
        // A countdown has no tail, and the welcome needs its two bytes.
        let mut long = words([2, 533, 0, 600]);
        long.push(0);
        assert!(read_raid_instance_message(&long).is_err());
        assert!(read_raid_instance_message(&words([4, 603, 0, 90_000])).is_err());
    }
}
