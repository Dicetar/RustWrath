//! Project live 3.3.5a Guild Bank and Guild Event Log state from [`WrathWorldView`] into the
//! Wrath UI VM, firing `GUILDBANKFRAME_OPENED`, `GUILDBANKFRAME_CLOSED`, `GUILDBANK_UPDATE_TABS`,
//! `GUILDBANKBAGSLOTS_CHANGED`, `GUILDBANK_UPDATE_MONEY`, `GUILDBANK_UPDATE_WITHDRAWMONEY`,
//! `GUILDBANKLOG_UPDATE`, `GUILDBANK_UPDATE_TEXT`, and `GUILD_EVENT_LOG_UPDATE`.
//!
//! Outbound `WrathScopedCommand::GuildBank*` and `QueryGuildEventLog` commands are drained by
//! `wrath_rune_calendar_feed` so a single feed owns the VM's scoped command queue.

use std::collections::HashMap;

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    split_elapsed_ymd_hours, UiTarget, WrathGuildBankLogEntryView,
    WrathGuildBankMoneyLogEntryView, WrathGuildBankSlotView, WrathGuildBankTabPermView,
    WrathGuildBankTabView, WrathGuildEventLogEntryView,
};
use bevy::prelude::*;

use crate::names::NameCache;
use crate::query_cache::Ask;
use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, NameCache>>,
    )>,
) {
    vm.turn(|script, (world, names)| {
        let Some(script) = script else {
            return;
        };
        if script.target() != UiTarget::Wrath335 {
            return;
        }
        let Some(world) = world.as_deref() else {
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            return;
        }

        let gb = &world.guild_bank;
        if gb.list_revision == 0
            && gb.tabs_revision == 0
            && gb.money_revision == 0
            && gb.withdraw_revision == 0
            && gb.log_revision == 0
            && gb.text_revision == 0
            && gb.event_log_revision == 0
        {
            return;
        }

        let resolve_name = |guid: u64| -> String {
            if guid == 0 {
                return String::new();
            }
            names
                .as_deref()
                .and_then(|c| c.resolve_player(guid, Ask::Read))
                .unwrap_or("")
                .to_owned()
        };

        let mut tab_permissions = [WrathGuildBankTabPermView::default(); 6];
        if let Some(perms) = gb.permissions.as_ref() {
            for (dst, src) in tab_permissions.iter_mut().zip(perms.tabs.iter()) {
                *dst = WrathGuildBankTabPermView {
                    can_view: src.rights & 0x01 != 0,
                    can_deposit: src.rights & 0x02 != 0,
                    can_update_text: src.rights & 0x04 != 0,
                    slots_per_day: src.slots_per_day,
                };
            }
        }

        let tabs: Vec<WrathGuildBankTabView> = gb
            .tabs
            .iter()
            .enumerate()
            .map(|(idx, t)| {
                let perm = tab_permissions.get(idx).copied().unwrap_or_default();
                let slots = t
                    .slots
                    .iter()
                    .map(|(&slot_id, item)| {
                        (
                            slot_id,
                            WrathGuildBankSlotView {
                                item_id: item.item_entry,
                                name: format!("Item #{}", item.item_entry),
                                texture: String::new(),
                                count: item.stack_count,
                                locked: false,
                                quality: 1,
                                random_property_id: item.random_property_id,
                                suffix_factor: item.item_suffix_factor,
                            },
                        )
                    })
                    .collect();
                WrathGuildBankTabView {
                    name: t.name.clone(),
                    icon: t.icon.clone(),
                    can_view: perm.can_view || !t.slots.is_empty() || !t.name.is_empty(),
                    can_deposit: perm.can_deposit,
                    num_withdrawals: perm.slots_per_day,
                    remaining_withdrawals: t.remaining_withdrawals,
                    text: t.text.clone(),
                    slots,
                }
            })
            .collect();

        let mut item_logs: HashMap<u8, Vec<WrathGuildBankLogEntryView>> = HashMap::new();
        for (&tab_id, rows) in &gb.item_logs {
            let mapped = rows
                .iter()
                .map(|r| {
                    let tx_type = match r.event_type {
                        1 => "deposit",
                        2 => "withdraw",
                        3 | 7 => "move",
                        _ => "deposit",
                    }
                    .to_owned();
                    let (years, months, days, hours) =
                        split_elapsed_ymd_hours(r.timestamp_secs_ago);
                    WrathGuildBankLogEntryView {
                        tx_type,
                        name: resolve_name(r.player_guid),
                        item_link: format!(
                            "|cffffffff|Hitem:{}::::::::80:::::|h[Item #{}]|h|r",
                            r.item_or_money, r.item_or_money
                        ),
                        count: r.stack_count,
                        tab1: u32::from(tab_id) + 1,
                        tab2: r.dest_tab.map_or(0, |d| u32::from(d) + 1),
                        years,
                        months,
                        days,
                        hours,
                    }
                })
                .collect();
            item_logs.insert(tab_id, mapped);
        }

        let money_log: Vec<WrathGuildBankMoneyLogEntryView> = gb
            .money_log
            .iter()
            .map(|r| {
                let tx_type = match r.event_type {
                    4 => "deposit",
                    5 => "withdraw",
                    6 => "repair",
                    8 => "withdrawForTab",
                    9 => "buyTab",
                    _ => "deposit",
                }
                .to_owned();
                let (years, months, days, hours) = split_elapsed_ymd_hours(r.timestamp_secs_ago);
                WrathGuildBankMoneyLogEntryView {
                    tx_type,
                    name: resolve_name(r.player_guid),
                    amount: r.item_or_money,
                    years,
                    months,
                    days,
                    hours,
                }
            })
            .collect();

        let guild_events: Vec<WrathGuildEventLogEntryView> = gb
            .guild_events
            .iter()
            .map(|ev| {
                let event_type = match ev.event_type {
                    1 => "invite",
                    2 => "join",
                    3 => "promote",
                    4 => "demote",
                    5 => "remove",
                    6 => "quit",
                    _ => "unknown",
                }
                .to_owned();
                let (years, months, days, hours) = split_elapsed_ymd_hours(ev.timestamp_secs_ago);
                WrathGuildEventLogEntryView {
                    event_type,
                    player1: resolve_name(ev.player_guid1),
                    player2: resolve_name(ev.player_guid2),
                    rank: ev
                        .new_rank
                        .map_or_else(String::new, |r| format!("Rank {r}")),
                    years,
                    months,
                    days,
                    hours,
                }
            })
            .collect();

        let withdraw_limit_gold = gb
            .permissions
            .as_ref()
            .map_or(0, |p| p.gold_limit_per_day);
        let can_withdraw_money = withdraw_limit_gold != 0 || gb.withdraw_money_remaining > 0;
        let can_edit_tab_info = tab_permissions.iter().any(|p| p.can_update_text);

        let events = script.set_wrath_guild_bank_state(
            gb.open,
            gb.banker_guid,
            gb.money,
            gb.withdraw_money_remaining,
            withdraw_limit_gold,
            can_withdraw_money,
            can_edit_tab_info,
            tabs,
            tab_permissions,
            item_logs,
            money_log,
            guild_events,
            gb.list_revision,
            gb.tabs_revision,
            gb.money_revision,
            gb.withdraw_revision,
            gb.log_revision,
            gb.text_revision,
            gb.event_log_revision,
        );
        for ev in events {
            script.fire_event(ev, Vec::new());
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::guild_bank::{
        GuildBankList, GuildBankSlotItem, GuildBankTabHeader, GuildBankText, GuildEventLogEntry,
    };
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn guild_bank_feed_projects_tabs_items_text_and_events() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("GUILDBANKFRAME_OPENED")
                f:RegisterEvent("GUILDBANK_UPDATE_TABS")
                f:RegisterEvent("GUILDBANKBAGSLOTS_CHANGED")
                f:RegisterEvent("GUILDBANK_UPDATE_TEXT")
                f:RegisterEvent("GUILD_EVENT_LOG_UPDATE")
                f:SetScript("OnEvent", function(_, ev) events[#events + 1] = ev end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);

        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid: 0x101,
            ..WrathWorldView::default()
        };
        view.guild_bank.apply_bank_list(GuildBankList {
            money: 99_000,
            tab_id: 0,
            remaining_withdrawals: 5,
            full_update: true,
            tabs: Some(vec![GuildBankTabHeader {
                name: "Vault".into(),
                icon: "INV_Box_01".into(),
            }]),
            slots: vec![GuildBankSlotItem {
                slot_id: 0,
                item_entry: 40085,
                stack_count: 12,
                ..Default::default()
            }],
        });
        view.guild_bank.apply_bank_text(GuildBankText {
            tab_id: 0,
            text: "Officers only".into(),
        });
        view.guild_bank.apply_event_log(vec![GuildEventLogEntry {
            event_type: 2,
            player_guid1: 0x101,
            player_guid2: 0,
            new_rank: None,
            timestamp_secs_ago: 7200,
        }]);
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return GetNumGuildBankTabs()").unwrap(), 1);
        assert_eq!(script.eval::<i64>("return GetGuildBankMoney()").unwrap(), 99_000);
        assert_eq!(
            script.eval::<String>("return GetGuildBankText(1)").unwrap(),
            "Officers only"
        );
        assert_eq!(script.eval::<i64>("return GetNumGuildEvents()").unwrap(), 1);
        assert!(script.eval::<i64>("return #events").unwrap() >= 5);
    }
}
