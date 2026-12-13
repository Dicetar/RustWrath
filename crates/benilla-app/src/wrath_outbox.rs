//! The app half of the 3.3.5a natives that only send a packet or only report a fact
//! (`script::wrath_outbox` in benilla-ui): after each UI tick the packets its Lua filed go on the
//! session's outbox, and the answers the next tick reads are pushed.
//!
//! [`bridge`] runs from [`crate::live_pass::drain_pass`] and keeps what it adds in the live store,
//! so a patch reaches a running client.

use bevy::prelude::*;

use benilla_ui::script::WrathFacts;

use crate::query_cache::Ask;
use crate::wrath::{WrathInput, WrathOutbound, WrathWorldView};

/// The most a session's outbox holds before a verb's packet is dropped, as the command encoder's
/// own cap; a full outbox is a dead connection.
const OUTBOX_CAP: usize = 1024;

/// `(quest, item, count)` words of the quests whose creatures drop an item on the way.
const QUEST_DROPS: &str = "quest.item_drops";
/// The guids of the players whose mail waits.
const MAIL_SENDERS: &str = "mail.latest_senders";
/// The reset the clock last gave and the GetTime second it falls on.
const QUEST_RESET: &str = "quest.daily_reset";

/// World state 4375: Wintergrasp takes queue entries (`Script_CanQueueForWintergrasp`).
const WINTERGRASP_QUEUE: u32 = 4375;
/// `AreaTable.dbc`'s flag for a world-PvP objective (`Script_IsSubZonePVPPOI`).
const AREA_PVP_POI: u32 = 0x8000;

/// Keep a quest query's drop items.
pub(crate) fn note_quest_drops(quest: u32, drops: &[(u32, u32); 4]) {
    let rows: Vec<u32> = drops
        .iter()
        .filter(|(item, _)| *item != 0)
        .flat_map(|&(item, count)| [quest, item, count])
        .collect();
    crate::live::with_var(QUEST_DROPS, |held: &mut Vec<u32>| {
        if held.chunks_exact(3).any(|row| row[0] == quest) {
            *held = held
                .chunks_exact(3)
                .filter(|row| row[0] != quest)
                .flatten()
                .copied()
                .collect();
        }
        held.extend(rows);
    });
}

/// The items `quest`'s creatures drop, id and count.
pub(crate) fn quest_item_drops(quest: u32) -> Vec<(u32, u32)> {
    crate::live::with_var(QUEST_DROPS, |held: &mut Vec<u32>| {
        held.chunks_exact(3)
            .filter(|row| row[0] == quest)
            .map(|row| (row[1], row[2]))
            .collect()
    })
}

/// Keep `MSG_QUERY_NEXT_MAIL_TIME`'s senders: the players among the first three whose mail has
/// arrived. A shop's or a creature's mail is left out, where the reference names those too.
pub(crate) fn note_mail_senders(senders: impl Iterator<Item = (u64, f32)>) {
    let guids: Vec<u64> = senders
        .take(3)
        .filter(|&(guid, left)| guid != 0 && left <= 0.0)
        .map(|(guid, _)| guid)
        .collect();
    crate::live::set_var(MAIL_SENDERS, guids);
}

/// The GetTime second of the daily reset: the server's countdown, anchored when it came.
fn quest_reset(view: &WrathWorldView, now: f64) -> Option<f64> {
    let clock = view.server_clock?;
    let stamp = vec![f64::from(clock.unix_time), f64::from(clock.reset_in_secs)];
    Some(crate::live::with_var(QUEST_RESET, |held: &mut Vec<f64>| {
        if held.len() != 3 || held[..2] != stamp[..] {
            *held = vec![stamp[0], stamp[1], now + stamp[1]];
        }
        held[2]
    }))
}

/// Send what the tick's Lua filed and push the facts the next one reads.
#[allow(clippy::too_many_arguments)] // a Bevy system's full input set
pub(crate) fn bridge(
    script: Option<NonSendMut<benilla_ui::script::UiScript>>,
    view: Option<Res<WrathWorldView>>,
    input: Option<Res<WrathInput>>,
    clock: Option<Res<crate::ui_script::UiClock>>,
    names: Option<Res<crate::names::NameCache>>,
    net: Option<Res<crate::net::NetCommands>>,
    mail: Option<Res<crate::ui_mail::MailOpen>>,
    summon: Option<Res<crate::ui_summon::SummonState>>,
    states: Option<Res<crate::world_state::WorldStates>>,
    areas: Option<Res<crate::area::AreaTableRes>>,
    // Not `WorldPoint`, whose resources an app with no world lacks.
    point: Option<Res<benilla_world::terrain_stream::CurrentArea>>,
) {
    let (Some(mut script), Some(view)) = (script, view) else {
        return;
    };
    let packets = script.take_wrath_packets();
    if !view.entered_world {
        return;
    }
    if let Some(input) = input.filter(|_| !packets.is_empty()) {
        use benilla_assets::LockRecover;
        let mut queue = input.0.lock_recover();
        for packet in packets {
            if queue.len() >= OUTBOX_CAP {
                warn!(
                    "wrath: outbox full, native packet {:#x} dropped",
                    packet.opcode
                );
                break;
            }
            queue.push_back(WrathOutbound {
                opcode: u32::from(packet.opcode),
                payload: packet.payload,
                movement: false,
                movement_seq: None,
                enqueued_at: Some(std::time::Instant::now()),
                receipt: None,
                trace: None,
                enforce_scope: false,
                world_generation: None,
            });
        }
    }
    let latest_senders = match (names.as_deref(), net.as_deref()) {
        (Some(names), Some(net)) => crate::live::var(MAIL_SENDERS, Vec::<u64>::new())
            .into_iter()
            .filter_map(|guid| names.resolve_player(guid, Ask::New(net)))
            .map(str::to_string)
            .collect(),
        _ => Vec::new(),
    };
    let mail = mail.as_deref();
    script.set_wrath_facts(WrathFacts {
        latest_senders,
        mailbox: mail.and_then(|mail| mail.mailbox),
        mail_senders: mail.map_or_else(Vec::new, |mail| {
            mail.mails
                .iter()
                .filter_map(|letter| Some((letter.message_id, letter.sender_guid?)))
                .collect()
        }),
        summoner: summon.as_deref().and_then(|summon| summon.pending()),
        quest_reset: clock.and_then(|clock| quest_reset(&view, clock.ui_now)),
        subzone_pvp_poi: areas
            .zip(point.and_then(|point| point.0))
            .is_some_and(|(areas, area)| {
                areas
                    .0
                    .get(area)
                    .is_some_and(|row| row.flags & AREA_PVP_POI != 0)
            }),
        wintergrasp_queue: states.is_some_and(|states| states.get(WINTERGRASP_QUEUE) != 0),
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_quests_drops_replace_its_earlier_ones() {
        note_quest_drops(900_001, &[(11, 2), (0, 0), (12, 1), (0, 0)]);
        note_quest_drops(900_002, &[(13, 1), (0, 0), (0, 0), (0, 0)]);
        note_quest_drops(900_001, &[(14, 3), (0, 0), (0, 0), (0, 0)]);
        assert_eq!(quest_item_drops(900_001), [(14, 3)]);
        assert_eq!(quest_item_drops(900_002), [(13, 1)]);
        assert!(quest_item_drops(900_003).is_empty());
    }
}
