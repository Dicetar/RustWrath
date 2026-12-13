//! The natives 3.3.5a added that only send a packet, or only report what the app pushed
//! ([`crate::script::wrath_outbox`]).

use super::common::wrath_script;
use crate::script::{
    ActionBarCall, BattlefieldScoreRow, BattlefieldScores, CallHost, CallTail, PartyMemberInfo,
    PartyRequest, PartyState, ScriptCall, UiScript, UnitGuids, UnitState, WrathFacts, WrathPacket,
};

const ME: u64 = 0x10;
const MATE: u64 = 0x20;

/// The player leading a party of two, with `Mate` the other member.
fn led_party() -> UiScript {
    let mut s = wrath_script();
    s.keep_calls();
    s.set_unit_guids(&UnitGuids {
        player: ME,
        wrath: true,
        party: [MATE, 0, 0, 0],
        ..Default::default()
    });
    s.set_unit(
        "player",
        Some(UnitState {
            guid: ME,
            name: Some("Leader".into()),
            ..Default::default()
        }),
    );
    s.set_party(PartyState {
        members: vec![PartyMemberInfo {
            name: "Mate".into(),
            guid: MATE,
        }],
        leader_guid: ME,
        own_guid: ME,
        ..Default::default()
    });
    s
}

fn packet(opcode: u16, payload: Vec<u8>) -> WrathPacket {
    WrathPacket { opcode, payload }
}

#[test]
fn the_group_verbs_take_a_token_or_a_members_name() {
    let mut s = led_party();
    s.run("InviteUnit('Someone') UninviteUnit('mate', 'afk') PromoteToLeader('party1')")
        .unwrap();
    assert_eq!(
        s.take_party_requests(),
        [
            PartyRequest::InviteName("Someone".into()),
            PartyRequest::PromoteGuid(MATE)
        ]
    );
    let mut body = MATE.to_le_bytes().to_vec();
    body.extend(b"afk\0");
    assert_eq!(s.take_wrath_packets(), [packet(0x076, body)]);

    // Nobody in the group by that name: nothing is sent.
    s.run("UninviteUnit('Stranger') PromoteToLeader('Stranger')")
        .unwrap();
    assert!(s.take_party_requests().is_empty());
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn a_party_assignment_names_its_role_its_state_and_its_member() {
    let mut s = led_party();
    s.run("SetPartyAssignment('MAINTANK', 'Mate') ClearPartyAssignment('MAINASSIST')")
        .unwrap();
    let mut set = vec![0, 1];
    set.extend(MATE.to_le_bytes());
    let mut cleared = vec![1, 0];
    cleared.extend(0u64.to_le_bytes());
    assert_eq!(
        s.take_wrath_packets(),
        [packet(0x38E, set), packet(0x38E, cleared)]
    );
}

/// A host whose `Mate` is the main tank.
struct Group;

impl CallHost for Group {
    fn apply(&mut self, _: &mut UiScript, _: ScriptCall) -> Option<CallTail> {
        None
    }

    fn party_assignments(&mut self, guid: u64) -> Option<u8> {
        Some(if guid == MATE { 2 } else { 0 })
    }
}

#[test]
fn a_party_assignment_reads_the_member_flags() {
    let mut s = led_party();
    let (tank, assist, slot): (Option<i64>, Option<i64>, i64) = s
        .hosted(&mut Group, |s| {
            s.eval(
                "return GetPartyAssignment('MAINTANK', 'Mate'), \
                 GetPartyAssignment('MAINASSIST', 'Mate'), (GetPartyAssignment('MAINTANK'))",
            )
        })
        .unwrap();
    assert_eq!((tank, assist, slot), (Some(1), None, 1));
}

#[test]
fn the_title_verb_stops_at_ten_a_minute() {
    let mut s = led_party();
    s.run("for i = 1, 12 do SetCurrentTitle(i) end").unwrap();
    let sent = s.take_wrath_packets();
    assert_eq!(sent.len(), 10);
    assert_eq!(sent[0], packet(0x374, 1i32.to_le_bytes().to_vec()));
}

#[test]
fn the_pushed_facts_answer_and_the_summon_is_declined_to_its_summoner() {
    let mut s = led_party();
    s.run("CancelSummon()").unwrap();
    assert!(s.take_wrath_packets().is_empty(), "nothing is pending");
    s.set_wrath_facts(WrathFacts {
        latest_senders: vec!["Mate".into()],
        summoner: Some(MATE),
        quest_reset: Some(90.0),
        wintergrasp_queue: true,
        ..Default::default()
    });
    s.run("CancelSummon()").unwrap();
    let mut body = MATE.to_le_bytes().to_vec();
    body.push(0);
    assert_eq!(s.take_wrath_packets(), [packet(0x2AC, body)]);
    let (sender, queue, area, reset): (String, Option<i64>, Option<i64>, i64) = s
        .eval(
            "return (GetLatestThreeSenders()), CanQueueForWintergrasp(), IsSubZonePVPPOI(), \
             GetQuestResetTime()",
        )
        .unwrap();
    assert_eq!(
        (sender.as_str(), queue, area, reset),
        ("Mate", Some(1), None, 90)
    );
}

#[test]
fn the_tutorial_window_pages_over_the_completed_ones() {
    let mut s = wrath_script();
    assert!(s.eval::<bool>("return CanResetTutorials() == nil").unwrap());
    // Tutorials 3 and 10.
    s.set_tutorial_bank(Some(vec![0b0000_0100, 0b0000_0010]));
    let (next, previous, past, flagged): (i64, i64, i64, i64) = s
        .eval(
            "return (GetNextCompleatedTutorial(3)), (GetPrevCompleatedTutorial(10)), \
             select('#', GetNextCompleatedTutorial(10)), (IsTutorialFlagged(10))",
        )
        .unwrap();
    assert_eq!((next, previous, past, flagged), (10, 3, 0, 1));
}

#[test]
fn a_score_header_sorts_and_a_second_click_flips_it() {
    let mut s = wrath_script();
    let row = |name: &str, deaths| BattlefieldScoreRow {
        name: name.into(),
        deaths,
        ..Default::default()
    };
    s.set_battlefield_scores(BattlefieldScores {
        rows: vec![row("Ann", 2), row("Bob", 5), row("Cid", 1)],
        ..Default::default()
    });
    let sorted = |click: &str| {
        s.eval::<String>(&format!(
            "SortBattlefieldScoreData('{click}') local t = {{}} \
             for i = 1, 3 do t[i] = (GetBattlefieldScore(i)) end return table.concat(t, ' ')"
        ))
        .unwrap()
    };
    assert_eq!(sorted("deaths"), "Bob Ann Cid");
    assert_eq!(sorted("deaths"), "Cid Ann Bob");
    assert_eq!(sorted("name"), "Ann Bob Cid");
}

#[test]
fn a_chat_windows_place_is_read_back_until_the_reset() {
    let s = wrath_script();
    let (none, point, x, w, reset): (i64, String, f64, f64, i64) = s
        .eval(
            "local none = select('#', GetChatWindowSavedPosition(1)) \
             SetChatWindowSavedPosition(1, 'topleft', 0.25, -0.5) \
             SetChatWindowSavedDimensions(1, 400, 120) \
             local point, x = GetChatWindowSavedPosition(1) \
             local w = GetChatWindowSavedDimensions(1) \
             ResetChatWindows() \
             return none, point, x, w, select('#', GetChatWindowSavedPosition(1))",
        )
        .unwrap();
    assert_eq!(
        (none, point.as_str(), x, w, reset),
        (0, "TOPLEFT", 0.25, 400.0, 0)
    );
}

#[test]
fn a_name_completes_from_the_group_and_never_to_itself() {
    let s = led_party();
    let (found, whole, own): (String, i64, i64) = s
        .eval(
            "return (GetAutoCompleteResults('ma', 1, 0, 5)), \
             select('#', GetAutoCompleteResults('mate', 1, 0, 5)), \
             select('#', GetAutoCompleteResults('lead', 255, 0, 5))",
        )
        .unwrap();
    assert_eq!((found.as_str(), whole, own), ("Mate", 0, 0));
}

#[test]
fn an_item_picked_up_by_id_goes_on_the_bar() {
    let mut s = wrath_script();
    s.keep_calls();
    s.run("PickupItem(6948) PlaceAction(3)").unwrap();
    let set = |call: &ScriptCall| match call {
        ScriptCall::ActionBar(ActionBarCall::Set { id, packed }) => Some((*id, *packed)),
        _ => None,
    };
    let sent: Vec<_> = s.take_script_calls().iter().filter_map(set).collect();
    assert_eq!(sent, [(3, 0x8000_1B24)], "the hearthstone, by the item tag");
    // Something that names no item leaves the cursor clear.
    s.run("PickupItem(6948) PickupItem('No Such Item') PlaceAction(4)")
        .unwrap();
    assert_eq!(s.take_script_calls().iter().filter_map(set).count(), 0);
}
