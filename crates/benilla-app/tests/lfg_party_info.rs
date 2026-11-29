//! `SMSG_LFG_PARTY_INFO` must reach the app's gameplay event with the member lock rows.

use benilla_protocol_wrath::gameplay::{decode_server, ServerEvent};
use benilla_protocol_wrath::opcode::SMSG_LFG_PARTY_INFO;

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
