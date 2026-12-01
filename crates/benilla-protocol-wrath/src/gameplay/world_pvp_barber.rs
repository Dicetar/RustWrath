//! 12340 World PvP / Battlefield Manager (`0x4DE`–`0x4E8`, Wintergrasp), Barber Shop
//! (`0x426`–`0x428`), and Gem Socketing (`0x347`) wire decoders and encoders.
//!
//! Layouts match AzerothCore 3.3.5a build 12340 (`BattlefieldHandler.cpp`, `MiscHandler.cpp`,
//! `ItemHandler.cpp`, `Opcodes.h`). Pure framing; owns no game state.

use anyhow::Result;

use super::Reader;

/// `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE` (`0x4DE`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrEntryInvite {
    pub battle_id: u32,
    pub zone_id: u32,
    pub accept_time: u32,
}

/// `SMSG_BATTLEFIELD_MGR_ENTERED` (`0x4E0`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrEntered {
    pub battle_id: u32,
    pub unk1: bool,
    pub unk2: bool,
    pub clear_afk: bool,
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE` (`0x4E1`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrQueueInvite {
    pub battle_id: u32,
    pub warmup: bool,
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` (`0x4E4`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrQueueRequestResponse {
    pub battle_id: u32,
    pub zone_id: u32,
    pub accepted: bool,
    pub logging_in: bool,
    pub warmup: bool,
}

/// `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (`0x4E5`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrEjectPending {
    pub battle_id: u32,
    pub remove: bool,
}

/// `SMSG_BATTLEFIELD_MGR_EJECTED` (`0x4E6`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrEjected {
    pub battle_id: u32,
    pub reason: u8,
    pub battle_status: u8,
    pub relocated: bool,
}

/// `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` (`0x4E8`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct BattlefieldMgrStateChange {
    pub battle_id: u32,
    pub state: u32,
}

/// Decode `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE` (`0x4DE`).
pub fn read_bf_mgr_entry_invite(body: &[u8]) -> Result<BattlefieldMgrEntryInvite> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let zone_id = r.u32()?;
    let accept_time = r.u32()?;
    r.finish()?;
    Ok(BattlefieldMgrEntryInvite {
        battle_id,
        zone_id,
        accept_time,
    })
}

/// Decode `SMSG_BATTLEFIELD_MGR_ENTERED` (`0x4E0`).
pub fn read_bf_mgr_entered(body: &[u8]) -> Result<BattlefieldMgrEntered> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let unk1 = r.u8()? != 0;
    let unk2 = r.u8()? != 0;
    let clear_afk = r.u8()? != 0;
    r.finish()?;
    Ok(BattlefieldMgrEntered {
        battle_id,
        unk1,
        unk2,
        clear_afk,
    })
}

/// Decode `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE` (`0x4E1`).
pub fn read_bf_mgr_queue_invite(body: &[u8]) -> Result<BattlefieldMgrQueueInvite> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let warmup = r.u8()? != 0;
    r.finish()?;
    Ok(BattlefieldMgrQueueInvite { battle_id, warmup })
}

/// Decode `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` (`0x4E4`).
pub fn read_bf_mgr_queue_request_response(
    body: &[u8],
) -> Result<BattlefieldMgrQueueRequestResponse> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let zone_id = r.u32()?;
    let accepted = r.u8()? != 0;
    let logging_in = r.u8()? != 0;
    let warmup = r.u8()? != 0;
    r.finish()?;
    Ok(BattlefieldMgrQueueRequestResponse {
        battle_id,
        zone_id,
        accepted,
        logging_in,
        warmup,
    })
}

/// Decode `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (`0x4E5`).
pub fn read_bf_mgr_eject_pending(body: &[u8]) -> Result<BattlefieldMgrEjectPending> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let remove = r.u8()? != 0;
    r.finish()?;
    Ok(BattlefieldMgrEjectPending { battle_id, remove })
}

/// Decode `SMSG_BATTLEFIELD_MGR_EJECTED` (`0x4E6`).
pub fn read_bf_mgr_ejected(body: &[u8]) -> Result<BattlefieldMgrEjected> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let reason = r.u8()?;
    let battle_status = r.u8()?;
    let relocated = r.u8()? != 0;
    r.finish()?;
    Ok(BattlefieldMgrEjected {
        battle_id,
        reason,
        battle_status,
        relocated,
    })
}

/// Decode `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` (`0x4E8`).
pub fn read_bf_mgr_state_change(body: &[u8]) -> Result<BattlefieldMgrStateChange> {
    let mut r = Reader::new(body);
    let battle_id = r.u32()?;
    let state = r.u32()?;
    r.finish()?;
    Ok(BattlefieldMgrStateChange { battle_id, state })
}

/// Encode `CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE` (`0x4DF`).
pub fn encode_bf_mgr_entry_invite_response(battle_id: u32, accepted: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(5);
    out.extend_from_slice(&battle_id.to_le_bytes());
    out.push(u8::from(accepted));
    out
}

/// Encode `CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE` (`0x4E2`).
pub fn encode_bf_mgr_queue_invite_response(battle_id: u32, accepted: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(5);
    out.extend_from_slice(&battle_id.to_le_bytes());
    out.push(u8::from(accepted));
    out
}

/// Encode `CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST` (`0x4E3`).
pub fn encode_bf_mgr_queue_request(battle_id: u32) -> Vec<u8> {
    battle_id.to_le_bytes().to_vec()
}

/// Encode `CMSG_BATTLEFIELD_MGR_EXIT_REQUEST` (`0x4E7`).
pub fn encode_bf_mgr_exit_request(battle_id: u32) -> Vec<u8> {
    battle_id.to_le_bytes().to_vec()
}

/// Decode `SMSG_ENABLE_BARBER_SHOP` (`0x427`): 0-byte body.
pub fn read_enable_barber_shop(body: &[u8]) -> Result<()> {
    Reader::new(body).finish()
}

/// Decode `SMSG_BARBER_SHOP_RESULT` (`0x428`): `0=OK, 1=NotEnoughMoney, 2=NotSitting, 3=NotEnoughMoney2`.
pub fn read_barber_shop_result(body: &[u8]) -> Result<u32> {
    let mut r = Reader::new(body);
    let code = r.u32()?;
    r.finish()?;
    Ok(code)
}

/// Encode `CMSG_ALTER_APPEARANCE` (`0x426`).
pub fn encode_alter_appearance(
    hair_style: u32,
    hair_color: u32,
    facial_hair: u32,
    skin_color: u32,
) -> Vec<u8> {
    let mut out = Vec::with_capacity(16);
    out.extend_from_slice(&hair_style.to_le_bytes());
    out.extend_from_slice(&hair_color.to_le_bytes());
    out.extend_from_slice(&facial_hair.to_le_bytes());
    out.extend_from_slice(&skin_color.to_le_bytes());
    out
}

/// Encode `CMSG_SOCKET_GEMS` (`0x347`): item GUID + 3 gem GUIDs (0 = unchanged socket).
pub fn encode_socket_gems(item_guid: u64, gem_guids: [u64; 3]) -> Vec<u8> {
    let mut out = Vec::with_capacity(32);
    out.extend_from_slice(&item_guid.to_le_bytes());
    for g in gem_guids {
        out.extend_from_slice(&g.to_le_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_battlefield_mgr_packets() {
        let mut entry = Vec::new();
        entry.extend_from_slice(&1u32.to_le_bytes());
        entry.extend_from_slice(&4197u32.to_le_bytes());
        entry.extend_from_slice(&1_700_000_000u32.to_le_bytes());
        let decoded = read_bf_mgr_entry_invite(&entry).unwrap();
        assert_eq!(decoded.battle_id, 1);
        assert_eq!(decoded.zone_id, 4197);
        assert_eq!(decoded.accept_time, 1_700_000_000);

        let mut entered = Vec::new();
        entered.extend_from_slice(&1u32.to_le_bytes());
        entered.extend_from_slice(&[0, 1, 1]);
        let e = read_bf_mgr_entered(&entered).unwrap();
        assert!(e.clear_afk);
        assert!(e.unk2);

        let mut qinv = Vec::new();
        qinv.extend_from_slice(&1u32.to_le_bytes());
        qinv.push(1);
        assert!(read_bf_mgr_queue_invite(&qinv).unwrap().warmup);

        let mut qresp = Vec::new();
        qresp.extend_from_slice(&1u32.to_le_bytes());
        qresp.extend_from_slice(&4197u32.to_le_bytes());
        qresp.extend_from_slice(&[1, 0, 1]);
        let qr = read_bf_mgr_queue_request_response(&qresp).unwrap();
        assert!(qr.accepted && qr.warmup && !qr.logging_in);

        let mut ep = Vec::new();
        ep.extend_from_slice(&1u32.to_le_bytes());
        ep.push(1);
        assert!(read_bf_mgr_eject_pending(&ep).unwrap().remove);

        let mut ej = Vec::new();
        ej.extend_from_slice(&1u32.to_le_bytes());
        ej.extend_from_slice(&[2, 1, 1]);
        let ej_d = read_bf_mgr_ejected(&ej).unwrap();
        assert_eq!(ej_d.reason, 2);
        assert!(ej_d.relocated);

        let mut st = Vec::new();
        st.extend_from_slice(&1u32.to_le_bytes());
        st.extend_from_slice(&3u32.to_le_bytes());
        assert_eq!(read_bf_mgr_state_change(&st).unwrap().state, 3);
    }

    #[test]
    fn decodes_barber_shop_and_encodes_world_pvp_barber_socket() {
        assert!(read_enable_barber_shop(&[]).is_ok());
        assert!(read_enable_barber_shop(&[0]).is_err());
        assert_eq!(read_barber_shop_result(&2u32.to_le_bytes()).unwrap(), 2);

        assert_eq!(encode_bf_mgr_entry_invite_response(1, true), vec![1, 0, 0, 0, 1]);
        assert_eq!(encode_bf_mgr_queue_invite_response(1, false), vec![1, 0, 0, 0, 0]);
        assert_eq!(encode_bf_mgr_queue_request(1), vec![1, 0, 0, 0]);
        assert_eq!(encode_bf_mgr_exit_request(1), vec![1, 0, 0, 0]);
        assert_eq!(encode_alter_appearance(3, 5, 2, 1).len(), 16);
        assert_eq!(encode_socket_gems(0x100, [0x200, 0, 0x300]).len(), 32);
    }
}
