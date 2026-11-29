//! `SMSG_LFG_PARTY_INFO` must reach the app's gameplay event with the member lock rows.

use benilla_protocol_wrath::gameplay::{decode_server, ServerEvent};
use benilla_protocol_wrath::opcode::{
    SMSG_LFG_PARTY_INFO, SMSG_LFG_PLAYER_INFO, SMSG_LFG_PLAYER_REWARD,
};

#[test]
fn smsg_lfg_party_info_reaches_the_app_event() {
    let mut body = vec![1u8];
    body.extend_from_slice(&0x0102_0304_0506_0708u64.to_le_bytes());
    body.extend_from_slice(&1u32.to_le_bytes());
    body.extend_from_slice(&0xF0u32.to_le_bytes());
    body.extend_from_slice(&2u32.to_le_bytes());

    let event = decode_server(SMSG_LFG_PARTY_INFO, &body)
        .expect("the packet decodes")
        .expect("the opcode has an event");
    let ServerEvent::LfgPartyInfo(party) = event else {
        panic!("unexpected event: {event:?}");
    };
    assert_eq!(party.len(), 1);
    assert_eq!(party[0].guid, 0x0102_0304_0506_0708);
    assert_eq!(party[0].locks, vec![(0xF0, 2)]);
}

#[test]
fn smsg_lfg_player_info_reaches_the_app_event() {
    let mut body = vec![1u8]; // one dungeon
    body.extend_from_slice(&0xF0u32.to_le_bytes());
    body.push(1); // reward done
    body.extend_from_slice(&1000u32.to_le_bytes()); // base money
    body.extend_from_slice(&2000u32.to_le_bytes()); // base xp
    body.extend_from_slice(&300u32.to_le_bytes()); // variable money
    body.extend_from_slice(&400u32.to_le_bytes()); // variable xp
    body.push(1); // one item
    body.extend_from_slice(&1234u32.to_le_bytes());
    body.extend_from_slice(&5678u32.to_le_bytes());
    body.extend_from_slice(&2u32.to_le_bytes()); // quantity
    body.extend_from_slice(&1u32.to_le_bytes()); // one player lock
    body.extend_from_slice(&0xF0u32.to_le_bytes());
    body.extend_from_slice(&6u32.to_le_bytes());

    let event = decode_server(SMSG_LFG_PLAYER_INFO, &body)
        .expect("the packet decodes")
        .expect("the opcode has an event");
    let ServerEvent::LfgPlayerInfo(info) = event else {
        panic!("unexpected event: {event:?}");
    };
    assert_eq!(info.dungeons.len(), 1);
    assert_eq!(info.dungeons[0].slot, 0xF0);
    assert_eq!(info.dungeons[0].base_money, 1000);
    assert_eq!(info.dungeons[0].items.len(), 1);
    assert_eq!(info.dungeons[0].items[0].item_id, 1234);
    assert_eq!(info.locks, vec![(0xF0, 6)]);
}

#[test]
fn smsg_lfg_player_reward_reaches_the_app_event() {
    let mut body = Vec::new();
    body.extend_from_slice(&0x0100_00F0u32.to_le_bytes()); // random slot
    body.extend_from_slice(&0x0200_00F1u32.to_le_bytes()); // actual slot
    body.push(1); // first
    body.extend_from_slice(&3u32.to_le_bytes()); // strangers
    body.extend_from_slice(&1000u32.to_le_bytes()); // base money
    body.extend_from_slice(&2000u32.to_le_bytes()); // base xp
    body.extend_from_slice(&300u32.to_le_bytes()); // variable money
    body.extend_from_slice(&400u32.to_le_bytes()); // variable xp
    body.push(1); // one reward item
    body.extend_from_slice(&1234u32.to_le_bytes());
    body.extend_from_slice(&5678u32.to_le_bytes());
    body.extend_from_slice(&2u32.to_le_bytes()); // quantity

    let event = decode_server(SMSG_LFG_PLAYER_REWARD, &body)
        .expect("the packet decodes")
        .expect("the opcode has an event");
    let ServerEvent::LfgPlayerReward(reward) = event else {
        panic!("unexpected event: {event:?}");
    };
    assert_eq!(reward.random_slot, 0x0100_00F0);
    assert_eq!(reward.actual_slot, 0x0200_00F1);
    assert!(reward.first);
    assert_eq!(reward.strangers, 3);
    assert_eq!((reward.base_money, reward.variable_money), (1000, 300));
    assert_eq!((reward.base_xp, reward.variable_xp), (2000, 400));
    assert_eq!(reward.items.len(), 1);
    assert_eq!(reward.items[0].item_id, 1234);
    assert_eq!(reward.items[0].quantity, 2);
}
