//! 12340 world PvP battlefield manager messages (Wintergrasp is the only 3.3.5a battlefield).
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`),
//! `src/server/game/Battlefield/BattlefieldHandler.cpp`:
//!
//! * `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE` (`0x4DE`): `SendBfInvitePlayerToWar`, `:31-38`
//! * `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE` (`0x4E1`): `SendBfInvitePlayerToQueue`, `:42-48`
//! * `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` (`0x4E4`): `SendBfQueueInviteResponse`, `:55-64`
//! * `SMSG_BATTLEFIELD_MGR_ENTERED` (`0x4E0`): `SendBfEntered`, `:68-76`
//! * `SMSG_BATTLEFIELD_MGR_EJECTED` (`0x4E6`): `SendBfLeaveMessage`, `:78-86`
//!
//! The writers disagree with the `Opcodes.h` comments for `ENTERED` (three bytes, not two) and
//! `EJECTED` (three bytes, not `u32, u8`); the writers are what the server sends. AzerothCore
//! never writes `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` or `_STATE_CHANGE`. This module owns no
//! state.

use super::Reader;
use anyhow::Result;

/// `CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE` (`BattlefieldInfo.cpp:1698`, the reference's
/// `CMSG_BF_MGR_ENTRY_INVITE_RESPONSE`): `u32 battle_id, u8 accept`.
pub fn encode_entry_invite_response(battle_id: u32, accept: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(5);
    p.extend_from_slice(&battle_id.to_le_bytes());
    p.push(u8::from(accept));
    p
}

/// `CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE` (`BattlefieldInfo.cpp:1727`): `u32 battle_id,
/// u8 accept`.
pub fn encode_queue_invite_response(battle_id: u32, accept: bool) -> Vec<u8> {
    encode_entry_invite_response(battle_id, accept)
}

/// `CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST` (`BattlefieldInfo.cpp:1713`): `u32 battle_id`.
pub fn encode_queue_request(battle_id: u32) -> Vec<u8> {
    battle_id.to_le_bytes().to_vec()
}

/// `CMSG_BATTLEFIELD_MGR_EXIT_REQUEST` (`BattlefieldInfo.cpp:1742`): `u32 battle_id`.
pub fn encode_exit_request(battle_id: u32) -> Vec<u8> {
    battle_id.to_le_bytes().to_vec()
}

/// `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE`: `u32 battle_id, u32 zone_id, u32 accept_by`, the last an
/// absolute server time in seconds.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldEntryInvite {
    pub battle_id: u32,
    pub zone_id: u32,
    pub accept_by: u32,
}

pub fn read_entry_invite(body: &[u8]) -> Result<BattlefieldEntryInvite> {
    let mut r = Reader::new(body);
    let invite = BattlefieldEntryInvite {
        battle_id: r.u32()?,
        zone_id: r.u32()?,
        accept_by: r.u32()?,
    };
    r.finish()?;
    Ok(invite)
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE`: `u32 battle_id, u8 warmup` (always 1).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldQueueInvite {
    pub battle_id: u32,
    pub warmup: bool,
}

pub fn read_queue_invite(body: &[u8]) -> Result<BattlefieldQueueInvite> {
    let mut r = Reader::new(body);
    let invite = BattlefieldQueueInvite {
        battle_id: r.u32()?,
        warmup: r.u8()? != 0,
    };
    r.finish()?;
    Ok(invite)
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE`: `u32 battle_id, u32 zone_id, u8 accepted,
/// u8 has_room, u8 warmup` (always 1).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldQueueResponse {
    pub battle_id: u32,
    pub zone_id: u32,
    /// The player was queued; false when they cannot queue.
    pub accepted: bool,
    /// The battle is not full; false is "Wintergrasp is full".
    pub has_room: bool,
    pub warmup: bool,
}

pub fn read_queue_request_response(body: &[u8]) -> Result<BattlefieldQueueResponse> {
    let mut r = Reader::new(body);
    let response = BattlefieldQueueResponse {
        battle_id: r.u32()?,
        zone_id: r.u32()?,
        accepted: r.u8()? != 0,
        has_room: r.u8()? != 0,
        warmup: r.u8()? != 0,
    };
    r.finish()?;
    Ok(response)
}

/// `SMSG_BATTLEFIELD_MGR_ENTERED`: `u32 battle_id, u8 unknown1, u8 unknown2, u8 clear_afk`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldEntered {
    pub battle_id: u32,
    pub unknown1: u8,
    pub unknown2: u8,
    /// The player was AFK, so the client clears that flag.
    pub clear_afk: bool,
}

pub fn read_entered(body: &[u8]) -> Result<BattlefieldEntered> {
    let mut r = Reader::new(body);
    let entered = BattlefieldEntered {
        battle_id: r.u32()?,
        unknown1: r.u8()?,
        unknown2: r.u8()?,
        clear_afk: r.u8()? != 0,
    };
    r.finish()?;
    Ok(entered)
}

/// `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (`BattlefieldInfo.cpp:1123`): `u32 battle_id, u8 remove`.
/// No AzerothCore writer sends it; the client's handler signals `(queueID, remove != 0)`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldEjectPending {
    pub battle_id: u32,
    pub remove: bool,
}

pub fn read_eject_pending(body: &[u8]) -> Result<BattlefieldEjectPending> {
    let mut r = Reader::new(body);
    let pending = BattlefieldEjectPending {
        battle_id: r.u32()?,
        remove: r.u8()? != 0,
    };
    r.finish()?;
    Ok(pending)
}

/// `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` (`BattlefieldInfo.cpp:1145`): `u32 old_state, u32
/// new_state`. No AzerothCore writer sends it; the client's handler signals the pair.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldStateChange {
    pub old_state: u32,
    pub new_state: u32,
}

pub fn read_state_change(body: &[u8]) -> Result<BattlefieldStateChange> {
    let mut r = Reader::new(body);
    let change = BattlefieldStateChange {
        old_state: r.u32()?,
        new_state: r.u32()?,
    };
    r.finish()?;
    Ok(change)
}

/// `SMSG_BATTLEFIELD_MGR_EJECTED`: `u32 battle_id, u8 reason, u8 battle_status, u8 relocated`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldEjected {
    pub battle_id: u32,
    /// `BFLeaveReason` (`Battlefield.h`).
    pub reason: u8,
    /// Always 2 from AzerothCore.
    pub battle_status: u8,
    pub relocated: bool,
}

pub fn read_ejected(body: &[u8]) -> Result<BattlefieldEjected> {
    let mut r = Reader::new(body);
    let ejected = BattlefieldEjected {
        battle_id: r.u32()?,
        reason: r.u8()?,
        battle_status: r.u8()?,
        relocated: r.u8()? != 0,
    };
    r.finish()?;
    Ok(ejected)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The two messages no AzerothCore writer sends still read their handlers' layouts
    /// (`BattlefieldInfo.cpp:1123`, `:1145`).
    #[test]
    fn the_unwritten_messages_read_their_client_layouts() {
        let mut body = 9u32.to_le_bytes().to_vec();
        body.push(1);
        assert_eq!(
            read_eject_pending(&body).unwrap(),
            BattlefieldEjectPending {
                battle_id: 9,
                remove: true
            }
        );
        let mut body = 3u32.to_le_bytes().to_vec();
        body.extend_from_slice(&4u32.to_le_bytes());
        assert_eq!(
            read_state_change(&body).unwrap(),
            BattlefieldStateChange {
                old_state: 3,
                new_state: 4
            }
        );
    }
}
