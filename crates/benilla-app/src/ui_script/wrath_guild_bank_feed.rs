use std::collections::BTreeSet;

use benilla_ui::script::{CursorPayload, ScriptValue, UiScript, UiTarget, VaultHold};
use bevy::prelude::*;

use super::VmMemo;
use crate::items::Items;
use crate::names::NameCache;
use crate::net::NetCommands;
use crate::query_cache::Ask;
use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;
use crate::wrath_guild_bank::Revisions;

#[derive(Default)]
pub(crate) struct Memo {
    revisions: Revisions,
    banker: Option<u64>,
    cache_epoch: u64,
    ready: BTreeSet<u32>,
    /// The item and name cache generations the last log repaint ran under: a landing fills a
    /// row's link or actor, and the reference re-signals `GUILDBANKLOG_UPDATE` for it.
    log_epoch: u64,
    name_generation: u64,
    /// `m_pendingEventLogNames`: the event-log players the last reply still waits on; the
    /// reference signals `GUILD_EVENT_LOG_UPDATE` once none is left (`GuildInfo.cpp:118`).
    event_names: BTreeSet<u64>,
}

#[allow(clippy::type_complexity)]
pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, Items>>,
        Option<Res<'static, NetCommands>>,
        Option<Res<'static, NameCache>>,
    )>,
    mut memo: Local<VmMemo<Memo>>,
) {
    vm.feed(|script, (world, items, net, names), fires| {
        let Some(script) = script.filter(|s| s.target() == UiTarget::Wrath335) else {
            return;
        };
        let Some(world) = world else { return };
        // A roster's ranks go to the guild control window, over what it had written.
        let rosters = crate::wrath_guild_bank::rank_rosters();
        if script.rank_bank_revision() != rosters {
            script.set_rank_bank_rights(rosters, crate::wrath_guild_bank::rank_rights());
        }
        let (seen, fresh) = memo.get_reset(script);
        let bank = &world.guild_bank;
        let rev = bank.revisions;
        let prev = seen.revisions;
        let banker = bank.snapshot.banker;
        let changed_frame = fresh || rev.frame != prev.frame;
        if banker.is_some() {
            script.set_wrath_scope(world.session_epoch, world.world_generation);
        }
        if fresh || rev != prev {
            script.set_guild_bank(bank.snapshot.clone());
            drop_lost_hold(script, bank);
        }
        let epoch = items.as_deref().map_or(0, Items::template_epoch);
        let name_generation = names.as_deref().map_or(0, NameCache::generation);
        let mut slot_change = rev.slots != prev.slots;
        if changed_frame || slot_change || epoch != seen.cache_epoch {
            let mut ready = BTreeSet::new();
            if let (Some(items), Some(net)) = (items.as_deref(), net.as_deref()) {
                for item in bank.slots.iter().flat_map(|tab| tab.values()) {
                    if items.template(item.item_id, 0, Ask::New(net)).is_some() {
                        ready.insert(item.item_id);
                    }
                }
            }
            slot_change |= ready != seen.ready;
            seen.ready = ready;
            seen.cache_epoch = epoch;
        }
        if changed_frame && seen.banker.is_some() {
            fires.post("GUILDBANKFRAME_CLOSED", vec![]);
        }
        if banker.is_some() && changed_frame {
            fires.post("GUILDBANKFRAME_OPENED", vec![]);
        }
        if rev.permissions != prev.permissions {
            fires.post("GUILD_ROSTER_UPDATE", vec![]);
        }
        // The guild event log is the guild frame's, so it signals with or without a vault.
        let event_reply = rev.events != prev.events;
        if fresh || event_reply || rev.event_resets != prev.event_resets {
            script.set_guild_event_log(&bank.events);
        }
        if rev.event_resets != prev.event_resets {
            seen.event_names.clear();
        }
        if event_reply && !fresh {
            // `Packet_MSG_GUILD_EVENT_LOG_QUERY` asks every row's players with a callback and
            // signals at once only when none is missing.
            seen.event_names.clear();
            if let (Some(names), Some(net)) = (names.as_deref(), net.as_deref()) {
                let players = bank.events.iter().flat_map(|row| [row.player, row.other]);
                for guid in players.filter(|&guid| guid != 0) {
                    if names.resolve_player(guid, Ask::Event(net)).is_none() {
                        seen.event_names.insert(guid);
                    }
                }
            }
            if seen.event_names.is_empty() {
                fires.post("GUILD_EVENT_LOG_UPDATE", vec![]);
            }
        } else if !seen.event_names.is_empty() {
            // `GuildEventLogNameCallback`: a name answered, known or not, settles its player. A
            // refusal moves no name generation, so every pending player is re-read each run.
            if let Some(names) = names.as_deref() {
                seen.event_names.retain(|&guid| {
                    names.resolve_player(guid, Ask::Read).is_none()
                        && !names.player_answered_unknown(guid)
                });
            }
            if seen.event_names.is_empty() {
                fires.post("GUILD_EVENT_LOG_UPDATE", vec![]);
            }
        }
        if banker.is_some()
            && (rev.logs != prev.logs
                || epoch != seen.log_epoch
                || name_generation != seen.name_generation)
        {
            fires.post("GUILDBANKLOG_UPDATE", vec![]);
        }
        let changed_text = [
            rev.text[0] != prev.text[0],
            rev.text[1] != prev.text[1],
            rev.text[2] != prev.text[2],
            rev.text[3] != prev.text[3],
            rev.text[4] != prev.text[4],
            rev.text[5] != prev.text[5],
        ];
        if banker.is_some() {
            for (tab, changed) in changed_text.into_iter().enumerate() {
                if changed {
                    fires.post(
                        "GUILDBANK_UPDATE_TEXT",
                        vec![ScriptValue::Int(tab as i64 + 1)],
                    );
                }
            }
        }
        if banker.is_some() {
            for (changed, event) in [
                (rev.tabs != prev.tabs, "GUILDBANK_UPDATE_TABS"),
                // The stock slot repaint also updates the bank balance in the money frame.
                (
                    (slot_change || rev.money != prev.money) && !changed_frame,
                    "GUILDBANKBAGSLOTS_CHANGED",
                ),
                (rev.money != prev.money, "GUILDBANK_UPDATE_MONEY"),
                (
                    rev.allowance != prev.allowance,
                    "GUILDBANK_UPDATE_WITHDRAWMONEY",
                ),
            ] {
                if changed {
                    fires.post(event, vec![]);
                }
            }
        }
        seen.banker = banker;
        seen.revisions = rev;
        seen.log_epoch = epoch;
        seen.name_generation = name_generation;
    });
}

/// Clear a vault item off the cursor once its seat no longer holds it, moved by another member or
/// by our own send, and anything of the vault's once it shuts (12340's list reply clears the
/// cursor when it names the held seat).
fn drop_lost_hold(script: &mut UiScript, bank: &crate::wrath_guild_bank::GuildBank) {
    let Some(CursorPayload::Merchant(held)) = script.cursor_payload() else {
        return;
    };
    let lost = match held.vault() {
        None => false,
        Some(_) if bank.snapshot.banker.is_none() => true,
        Some(VaultHold::Coins(_)) => false,
        Some(VaultHold::Item { tab, slot, .. }) => {
            bank.slots
                .get(usize::from(tab))
                .and_then(|seats| seats.get(&slot))
                .map(|item| item.item_id)
                != Some(held.item_id)
        }
    };
    if lost {
        script.clear_cursor_payload();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::wrath_guild_bank::BankPacket;
    use benilla_ui::script::BankAction;

    #[test]
    fn list_opens_once_and_close_fires_once() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
            events = {}
            local f = CreateFrame("Frame")
            f:RegisterEvent("GUILDBANKFRAME_OPENED")
            f:RegisterEvent("GUILDBANKFRAME_CLOSED")
            f:SetScript("OnEvent", function(_, e) table.insert(events, e) end)
        "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        world.insert_resource(WrathWorldView::default());
        let system = world.register_system(feed);
        world.run_system(system).unwrap();
        {
            let mut view = world.resource_mut::<WrathWorldView>();
            view.guild_bank.request(BankAction::Activate(17));
            view.guild_bank.apply(BankPacket::List(Default::default()));
        }
        world.run_system(system).unwrap();
        world.run_system(system).unwrap();
        world.resource_mut::<WrathWorldView>().guild_bank.clear();
        world.run_system(system).unwrap();
        world.run_system(system).unwrap();
        assert_eq!(
            world
                .non_send_resource::<UiScript>()
                .eval::<String>("return table.concat(events, ',')")
                .unwrap(),
            "GUILDBANKFRAME_OPENED,GUILDBANKFRAME_CLOSED"
        );
    }

    /// A vault item leaves the cursor when its seat is emptied, not when another seat changes, and
    /// the vault's coins when it shuts. A roster's bank rights reach the guild control window.
    #[test]
    fn the_vaults_hold_goes_with_its_seat_and_its_window() {
        use benilla_protocol_wrath::gameplay::{guild_bank as wire, social::GuildRankWire};
        use benilla_ui::script::{BankItemReading, CallHost, CallTail, ScriptCall};

        struct Seats;
        impl CallHost for Seats {
            fn apply(&mut self, _: &mut UiScript, _: ScriptCall) -> Option<CallTail> {
                None
            }
            fn guild_bank_item(&mut self, _: u8, _: u8) -> Option<BankItemReading> {
                Some(BankItemReading {
                    icon: None,
                    count: 1,
                    link: "|cffffffff|Hitem:41:0:0:0:0:0:0:0:80|h[Thing]|h|r".into(),
                })
            }
        }
        let list = |items: &[(u8, u32)]| {
            BankPacket::List(Box::new(wire::GuildBankList {
                money: 500,
                full_update: true,
                items: items
                    .iter()
                    .map(|&(slot, item_id)| wire::GuildBankItem {
                        slot,
                        item_id,
                        detail: Some(Default::default()),
                    })
                    .collect(),
                ..Default::default()
            }))
        };
        let mut world = World::new();
        world.insert_non_send_resource(UiScript::with_target(UiTarget::Wrath335).unwrap());
        world.insert_resource(WrathWorldView::default());
        let system = world.register_system(feed);
        let reply = |world: &mut World, packet: BankPacket| {
            let mut view = world.resource_mut::<WrathWorldView>();
            view.guild_bank.apply(packet);
            world.run_system(system).unwrap();
        };
        let held = |world: &World| {
            let script = world.non_send_resource::<UiScript>();
            script.cursor_payload().and_then(|held| held.vault())
        };
        let run = |world: &mut World, lua: &str| {
            let mut script = world.non_send_resource_mut::<UiScript>();
            script.hosted(&mut Seats, |s| s.run(lua).unwrap());
        };
        world
            .resource_mut::<WrathWorldView>()
            .guild_bank
            .request(BankAction::Activate(17));
        reply(&mut world, list(&[(0, 41), (1, 41)]));
        run(&mut world, "PickupGuildBankItem(1, 1)");
        reply(&mut world, list(&[(0, 41)]));
        assert!(held(&world).is_some(), "another seat's change leaves it");
        reply(&mut world, list(&[(1, 41)]));
        assert_eq!(held(&world), None);

        run(&mut world, "PickupGuildBankMoney(500)");
        reply(&mut world, list(&[]));
        assert_eq!(held(&world), Some(VaultHold::Coins(500)));
        world.resource_mut::<WrathWorldView>().guild_bank.clear();
        world.run_system(system).unwrap();
        assert_eq!(held(&world), None);

        crate::wrath_guild_bank::note_rank_rights(&[GuildRankWire {
            rights: 0,
            gold_limit_per_day: 20_000,
            bank_tab_flags: [3; 6],
            bank_tab_withdraw_limits: [9; 6],
        }]);
        world.run_system(system).unwrap();
        run(
            &mut world,
            "GuildControlSetRank(1) local a, b, c, n = GetGuildBankTabPermissions(6) \
             assert(a == 1 and b == 1 and c == nil and n == 9) \
             assert(GetGuildBankWithdrawLimit() == 2)",
        );
    }

    /// Each event-log reply signals `GUILD_EVENT_LOG_UPDATE` with no vault open, and its rows
    /// reach the natives; a session reset clears the rows without signalling.
    #[test]
    fn each_event_log_reply_signals_once_and_a_reset_is_silent() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
            events = 0
            local f = CreateFrame("Frame")
            f:RegisterEvent("GUILD_EVENT_LOG_UPDATE")
            f:SetScript("OnEvent", function() events = events + 1 end)
        "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        world.insert_resource(WrathWorldView::default());
        let system = world.register_system(feed);
        world.run_system(system).unwrap();
        let reply = || {
            BankPacket::EventLog(vec![
                benilla_protocol_wrath::gameplay::guild_bank::GuildEventLogEntry {
                    kind: 2,
                    player: 7,
                    ..Default::default()
                },
            ])
        };
        for _ in 0..2 {
            world
                .resource_mut::<WrathWorldView>()
                .guild_bank
                .apply(reply());
            world.run_system(system).unwrap();
            world.run_system(system).unwrap();
        }
        let read = |world: &World| {
            world
                .non_send_resource::<UiScript>()
                .eval::<(i64, i64)>("return events, GetNumGuildEvents()")
                .unwrap()
        };
        assert_eq!(read(&world), (2, 1), "a repeat reply still signals");
        world.resource_mut::<WrathWorldView>().guild_bank.clear();
        world.run_system(system).unwrap();
        assert_eq!(read(&world), (2, 0));
    }
}
