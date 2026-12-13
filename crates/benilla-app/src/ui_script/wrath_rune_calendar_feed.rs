//! Project the scoped Wrath rune/calendar view into the Wrath VM's model. The view is the only
//! owner of the decoded wire facts; this feed copies them into the VM once per frame and drains
//! `OpenCalendar()` into the shared command tap. Nothing here predicts a rune or invents a date.

use benilla_protocol_wrath::gameplay::item_refund::ItemRefundResult;
use benilla_protocol_wrath::gameplay::wrath_systems::LfgPlayerReward;
use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    BankAction, CalendarEventRow, CalendarEventState, CalendarInviteRow, CalendarInviteeState,
    CalendarNotice, ScriptValue, UiTarget, WrathCalendarRequest, WrathItemRefundData,
    WrathLfgBootProposalState, WrathLfgCompletionReward, WrathLfgRewardItem,
    WrathLfgRoleCheckMemberState, WrathLfgRoleCheckState, WrathTotemSlot, WrathWorldPvpQueueSlot,
};
use bevy::prelude::*;

use crate::area::AreaTableRes;
use crate::chr_classes::ChrClassTable;

use crate::items::Items;
use crate::names::NameCache;
use crate::net::{ClientCommand, NetCommands};
use crate::query_cache::Ask;
use crate::script_calls::VmWith;
use crate::ui_action::Spells;
use crate::ui_chat::{ChatEvent, ChatEventKind, ChatLog};
use crate::ui_party::GroupState;
use crate::ui_script::UiClock;
use crate::wrath::{
    WrathBattlefieldMgrEvent, WrathCalendarUpdate, WrathVehicleSeats, WrathWorldView,
    WRATH_LFG_EVENT_CAPACITY,
};

/// The last serial this feed signalled for one LFG event family, keyed by scope.
#[derive(Default)]
pub(crate) struct ScopedSerial {
    scope: (u64, u64),
    serial: u64,
}

/// Packets of one family not yet signalled, after a scope change resets the bookkeeping.
fn scoped_pending(serial: u64, delivered: &mut ScopedSerial, scope: (u64, u64)) -> u64 {
    if delivered.scope != scope || serial < delivered.serial {
        delivered.scope = scope;
        delivered.serial = 0;
    }
    serial.saturating_sub(delivered.serial)
}

/// `SMSG_LFG_PLAYER_REWARD` as the VM's completion-reward row.
fn completion_reward(reward: &LfgPlayerReward) -> WrathLfgCompletionReward {
    WrathLfgCompletionReward {
        random_slot: reward.random_slot,
        actual_slot: reward.actual_slot,
        first: reward.first,
        strangers: reward.strangers,
        base_money: reward.base_money,
        base_xp: reward.base_xp,
        variable_money: reward.variable_money,
        variable_xp: reward.variable_xp,
        items: reward
            .items
            .iter()
            .map(|item| WrathLfgRewardItem {
                item_id: item.item_id,
                display_id: item.display_id,
                quantity: item.quantity,
            })
            .collect(),
    }
}

/// A message key's text in the VM's `GlobalStrings`, its first `%s` filled with `name`. The key
/// itself when the VM has no such string, so the line still names the fact.
fn message_text(script: &benilla_ui::script::UiScript, key: &str, name: Option<&str>) -> String {
    let template: String = script
        .lua()
        .globals()
        .get(key)
        .unwrap_or_else(|_| key.to_string());
    match name {
        Some(name) => template.replacen("%s", name, 1),
        None => template,
    }
}

/// One calendar message as the VM's calendar takes it. A guid's name is whatever the name cache
/// holds now; the VM lists those it still lacks ([`UiScript::calendar_unnamed`]).
fn calendar_notice(
    update: &WrathCalendarUpdate,
    name: impl Fn(u64) -> Option<String>,
) -> CalendarNotice {
    match update {
        WrathCalendarUpdate::Event(event) => CalendarNotice::Event {
            kind: event.send_type,
            creator: event.creator,
            guild_id: event.guild_id,
            lockout: event.zone_time,
            event: Box::new(CalendarEventState {
                event_id: event.event_id,
                title: event.title.clone(),
                description: event.description.clone(),
                creator_name: name(event.creator).unwrap_or_default(),
                event_type: event.event_type,
                repeat: event.repeat,
                max_invites: event.max_invites,
                dungeon_id: event.dungeon_id,
                flags: event.flags,
                time: event.time,
                invitees: event
                    .invitees
                    .iter()
                    .map(|invitee| CalendarInviteeState {
                        guid: invitee.guid,
                        name: name(invitee.guid).unwrap_or_default(),
                        level: invitee.level,
                        status: invitee.status,
                        rank: invitee.rank,
                        guild_member: invitee.guild_member,
                        invite_id: invitee.invite_id,
                        status_time: invitee.status_time,
                        text: invitee.text.clone(),
                    })
                    .collect(),
                ..CalendarEventState::default()
            }),
        },
        // The byte before the answer time, which is there only when it is set, is the invite type.
        WrathCalendarUpdate::Invite(invite) => CalendarNotice::Invite {
            event_id: invite.event_id,
            invitee: CalendarInviteeState {
                guid: invite.invitee,
                name: name(invite.invitee).unwrap_or_default(),
                level: invite.level,
                status: invite.status,
                guild_member: invite.status_time.is_some(),
                invite_id: invite.invite_id,
                status_time: invite.status_time.unwrap_or(0),
                ..CalendarInviteeState::default()
            },
            clear: invite.invited,
        },
        WrathCalendarUpdate::InviteRemoved(removed) => CalendarNotice::InviteRemoved {
            event_id: removed.event_id,
            guid: removed.invitee,
            flags: removed.flags,
            clear: removed.unknown != 0,
        },
        WrathCalendarUpdate::Status(status) => CalendarNotice::Status {
            event_id: status.event_id,
            guid: status.invitee,
            status: status.status,
            status_time: status.status_time,
            clear: status.rank != 0,
        },
        WrathCalendarUpdate::InviteAlert(alert) => CalendarNotice::InviteAlert {
            event: CalendarEventRow {
                event_id: alert.event_id,
                title: alert.title.clone(),
                event_type: alert.event_type,
                time: alert.time,
                flags: alert.flags,
                dungeon_id: alert.dungeon_id,
                creator: alert.creator,
                creator_name: name(alert.creator).unwrap_or_default(),
            },
            invite: CalendarInviteRow {
                event_id: alert.event_id,
                invite_id: alert.invite_id,
                status: alert.status,
                rank: alert.rank,
                invite_type: 0,
                inviter: alert.sender,
            },
        },
        WrathCalendarUpdate::InviteRemovedAlert(alert) => CalendarNotice::InviteRemovedAlert {
            event_id: alert.event_id,
        },
        WrathCalendarUpdate::RemovedAlert(alert) => CalendarNotice::Removed {
            event_id: alert.event_id,
            clear: alert.unknown != 0,
        },
        WrathCalendarUpdate::UpdatedAlert(alert) => CalendarNotice::Updated {
            event: Box::new(CalendarEventState {
                event_id: alert.event_id,
                title: alert.title.clone(),
                description: alert.description.clone(),
                event_type: alert.event_type,
                repeat: alert.repeat,
                max_invites: alert.max_invites,
                dungeon_id: alert.dungeon_id,
                flags: alert.flags,
                time: alert.time,
                ..CalendarEventState::default()
            }),
            lockout: alert.unknown2,
            clear: alert.unknown != 0,
        },
        WrathCalendarUpdate::ModeratorStatusAlert(alert) => CalendarNotice::Moderator {
            event_id: alert.event_id,
            guid: alert.invitee,
            rank: alert.rank,
            clear: alert.unknown != 0,
        },
        WrathCalendarUpdate::NumPending(pending) => CalendarNotice::NumPending(*pending),
        WrathCalendarUpdate::MassInvite(found) => CalendarNotice::MassInvite(found.clone()),
        WrathCalendarUpdate::ClearPending => CalendarNotice::ClearPending,
        WrathCalendarUpdate::Refused { error, param } => CalendarNotice::Refused {
            error: *error,
            param: param.clone(),
        },
    }
}

/// A guid's name as the client's name cache answers it, the lookup the LFG handlers do with no
/// callback (`g_nameDBCache.GetRecord(guid, ..., false)`): the held record, never an ask. A party
/// member the cache has not answered for reads the roster's name.
fn roster_name(names: Option<&NameCache>, group: Option<&GroupState>, guid: u64) -> Option<String> {
    names
        .and_then(|names| names.resolve_player(guid, Ask::Read))
        .map(ToString::to_string)
        .or_else(|| {
            group?
                .members
                .iter()
                .find(|member| member.guid == guid)
                .map(|member| member.name.clone())
        })
}

/// The lines `CGPlayer_C::OnItemRefundResult` shows (`Player_C.cpp:14160-14270`): a full bag or
/// currency on the red surface, `UNABLE_TO_REFUND_ITEM` for any other error code, else
/// `ITEM_REFUND_MSG` followed by each returned coin, currency amount and item stack.
fn refund_lines(
    script: &benilla_ui::script::UiScript,
    result: &ItemRefundResult,
    items: Option<&Items>,
) -> Vec<(bool, String)> {
    let get = |key: &str| -> String {
        script
            .lua()
            .globals()
            .get::<String>(key)
            .unwrap_or_else(|_| key.to_string())
    };
    if result.error != 0 {
        return vec![match result.error {
            10 => (true, get("ERR_INV_FULL")),
            11 => (true, get("ERR_CURRENCY_FULL")),
            _ => (false, get("UNABLE_TO_REFUND_ITEM")),
        }];
    }
    let mut lines = vec![(false, get("ITEM_REFUND_MSG"))];
    let Some(cost) = result.refunded else {
        return lines;
    };
    if cost.money > 0 {
        lines.push((
            false,
            benilla_ui::strings::currency_text(cost.money, ", ", &get),
        ));
    }
    let amount_format = get("CURRENCY_AMOUNT_REFUND_FORMAT");
    for (amount, word) in [(cost.honor, "HONOR_POINTS"), (cost.arena, "ARENA_POINTS")] {
        if amount == 0 {
            continue;
        }
        let word = get(word);
        lines.push((
            false,
            benilla_ui::strings::fill(
                &amount_format,
                &[
                    benilla_ui::strings::Arg::D(i64::from(amount)),
                    benilla_ui::strings::Arg::S(&word),
                ],
            ),
        ));
    }
    for (item_id, count) in cost.items {
        if count == 0 {
            continue;
        }
        // The reference names the stack from the item template; an unknown one drops the line.
        let Some(row) = items.and_then(|items| items.template(item_id, 0, Ask::Read)) else {
            continue;
        };
        lines.push((
            false,
            benilla_ui::strings::fill(
                &amount_format,
                &[
                    benilla_ui::strings::Arg::D(i64::from(count)),
                    benilla_ui::strings::Arg::S(&row.name),
                ],
            ),
        ));
    }
    lines
}

#[allow(clippy::type_complexity)]
pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, UiClock>>,
        Option<Res<'static, NetCommands>>,
        Option<Res<'static, WrathVehicleSeats>>,
        Option<Res<'static, Spells>>,
        Option<Res<'static, GroupState>>,
        Option<Res<'static, NameCache>>,
        Option<Res<'static, AreaTableRes>>,
        Option<Res<'static, ChrClassTable>>,
        Option<Res<'static, Items>>,
        Option<Res<'static, ChatLog>>,
    )>,
    mut reward_delivered: Local<ScopedSerial>,
    mut lock_info_delivered: Local<ScopedSerial>,
    mut lfg_signal_delivered: Local<ScopedSerial>,
    mut role_check_delivered: Local<ScopedSerial>,
    mut boot_delivered: Local<ScopedSerial>,
    mut teleport_delivered: Local<ScopedSerial>,
    mut refund_delivered: Local<ScopedSerial>,
    mut refund_result_delivered: Local<ScopedSerial>,
    mut lfr_scope: Local<ScopedSerial>,
    mut battlefield_delivered: Local<ScopedSerial>,
    mut world_pvp_delivered: Local<ScopedSerial>,
    // Unused; a scheduled system keeps its parameters under a live patch.
    _calendar_event_delivered: Local<ScopedSerial>,
    mut calendar_list_delivered: Local<ScopedSerial>,
    mut calendar_notice_delivered: Local<ScopedSerial>,
) {
    vm.feed(|script, p, fires| {
        let (world, clock, net, seats, spells, group, names, areas, classes, items, chat) = p;
        let Some(script) = script else {
            return;
        };
        if script.target() != UiTarget::Wrath335 {
            script.clear_wrath_scoped_ui();
            return;
        };
        let Some(world) = world.as_deref() else {
            script.clear_wrath_scoped_ui();
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            script.clear_wrath_scoped_ui();
            return;
        }

        let ui_now = clock.as_deref().map_or(0.0, |clock| clock.ui_now);
        script.set_wrath_scope(world.session_epoch, world.world_generation);
        let vehicle = world.local_vehicle(world.player_guid);
        let flags =
            vehicle.and_then(|seat| seats.as_deref()?.0.flags(seat.vehicle_id, seat.seat_index));
        let was_vehicle_ui = script.vehicle_action_bar_active();
        script.set_wrath_vehicle_guid(vehicle.map(|seat| seat.base_guid));
        script.set_wrath_vehicle_seat_flags(flags);
        let now_vehicle_ui = script.vehicle_action_bar_active();
        if was_vehicle_ui != now_vehicle_ui {
            // MainMenuBar_UpdateArt switches on UNIT_ENTERED/EXITED_VEHICLE("player"); the
            // reference's UpdateBonusBar then signals UPDATE_BONUS_ACTIONBAR on every change and
            // ACTIONBAR_PAGE_CHANGED only when the temporary page ends (0x5A83C0).
            script.fire_event(
                if now_vehicle_ui {
                    "UNIT_ENTERING_VEHICLE"
                } else {
                    "UNIT_EXITING_VEHICLE"
                },
                vec![ScriptValue::Str("player".into())],
            );
            script.fire_event(
                if now_vehicle_ui {
                    "UNIT_ENTERED_VEHICLE"
                } else {
                    "UNIT_EXITED_VEHICLE"
                },
                vec![ScriptValue::Str("player".into())],
            );
            script.fire_event("UPDATE_BONUS_ACTIONBAR", Vec::new());
            if was_vehicle_ui {
                script.fire_event("ACTIONBAR_PAGE_CHANGED", Vec::new());
            }
        }

        if world.runes.is_empty() {
            script.clear_runes();
        } else {
            let slots: Vec<(u8, u8, f64)> = world
                .runes
                .iter()
                .map(|rune| {
                    (
                        rune.rune_type,
                        rune.cooldown,
                        // A resync decoded before the VM existed has no GetTime anchor yet;
                        // the first frame with a UI clock becomes its anchor.
                        if rune.received_at > 0.0 {
                            rune.received_at
                        } else {
                            ui_now
                        },
                    )
                })
                .collect();
            script.set_runes(&slots);
        }

        for (slot_idx, totem) in world.totems.iter().enumerate() {
            let slot = slot_idx as u8;
            let mapped = totem.map(|t| {
                let (name, icon) = spells
                    .as_deref()
                    .and_then(|catalog| catalog.catalog.get(t.spell_id))
                    .map(|spell| (spell.name.clone(), spell.icon.clone().unwrap_or_default()))
                    .unwrap_or_default();
                let start_seconds = if t.received_at > 0.0 {
                    t.received_at
                } else {
                    ui_now
                };
                WrathTotemSlot {
                    have_totem: true,
                    name,
                    icon,
                    start_time: start_seconds,
                    duration: f64::from(t.duration_ms) / 1000.0,
                    revision: t.revision,
                }
            });
            if script.set_wrath_totem(slot, mapped) {
                script.fire_event(
                    "PLAYER_TOTEM_UPDATE",
                    vec![ScriptValue::Int(i64::from(slot + 1))],
                );
            }
        }

        match &world.calendar {
            Some(calendar) => {
                // The VM counts the waiting invites again once it has the rows.
                let pending = calendar
                    .invites
                    .iter()
                    .filter(|invite| invite.inviter != 0 && invite.status == 0)
                    .count();
                script.set_calendar(
                    calendar.server_time,
                    calendar.zone_time,
                    pending,
                    world.calendar_revision,
                );
            }
            None => script.clear_calendar(),
        }

        let calendar_scope = (world.session_epoch, world.world_generation);
        // The month grid's event and invite rows, re-projected once per calendar reply (the
        // snapshot replaces them, so the revision is the whole identity).
        if scoped_pending(
            world.calendar_revision,
            &mut calendar_list_delivered,
            calendar_scope,
        ) > 0
        {
            if let Some(calendar) = &world.calendar {
                let events = calendar
                    .events
                    .iter()
                    .map(|event| CalendarEventRow {
                        event_id: event.event_id,
                        title: event.title.clone(),
                        event_type: event.event_type,
                        time: event.time,
                        flags: event.flags,
                        dungeon_id: event.dungeon_id,
                        creator: event.creator,
                        creator_name: roster_name(
                            names.as_deref(),
                            group.as_deref(),
                            event.creator,
                        )
                        .unwrap_or_default(),
                    })
                    .collect();
                let invites = calendar
                    .invites
                    .iter()
                    .map(|invite| CalendarInviteRow {
                        event_id: invite.event_id,
                        invite_id: invite.invite_id,
                        status: invite.status,
                        rank: invite.rank,
                        invite_type: invite.invite_type,
                        inviter: invite.inviter,
                    })
                    .collect();
                script.set_calendar_rows(events, invites);
            }
        }
        let detail = &world.calendar_detail;
        // Each undrained message changes the VM's calendar once, in arrival order, and posts what
        // that signals.
        if calendar_notice_delivered.scope != calendar_scope
            || calendar_notice_delivered.serial > detail.notice_serial
        {
            calendar_notice_delivered.scope = calendar_scope;
            calendar_notice_delivered.serial = 0;
        }
        let after = calendar_notice_delivered.serial;
        for notice in detail.notices.iter().filter(|notice| notice.serial > after) {
            let notice_for_vm = calendar_notice(&notice.update, |guid| {
                roster_name(names.as_deref(), group.as_deref(), guid)
            });
            for (event, args) in script.calendar_notice(notice_for_vm) {
                fires.post(event, args);
            }
            calendar_notice_delivered.serial = notice.serial;
        }
        // Until the grid is loaded and counts for itself, the count is the view's; a reloaded VM
        // has no other way to it.
        if let (None, Some(pending)) = (&world.calendar, detail.pending) {
            script.set_calendar_pending(pending);
        }
        // The players the calendar shows and cannot name yet; each is asked once.
        if let (Some(names), Some(net)) = (names.as_deref(), net.as_deref()) {
            let named = script
                .calendar_unnamed()
                .into_iter()
                .filter_map(|guid| {
                    let name = names.resolve_player(guid, Ask::New(net))?.to_string();
                    let (_, class, gender) = names.player_traits(guid).unwrap_or_default();
                    Some((guid, name, class, gender == 1))
                })
                .collect();
            for (event, args) in script.name_calendar_players(named) {
                fires.post(event, args);
            }
        }

        let (joined, queued, lfg_joined, no_partial_clear, achievements, queued_dungeons, comment) =
            // One server state in the reference, so a party queue that ended never hides the
            // player's own.
            if let Some(party) = world.lfg_update_party.as_ref().filter(|p| p.joined) {
                (
                    party.joined,
                    party.queued.unwrap_or(false),
                    party.lfg_joined.unwrap_or(party.joined),
                    party.no_partial_clear.unwrap_or(false),
                    party.achievements.unwrap_or(false),
                    party.dungeon_ids.clone(),
                    party.comment.as_deref(),
                )
            } else if let Some(player) = &world.lfg_update_player {
                (
                    player.joined,
                    player.queued.unwrap_or(false),
                    false,
                    player.no_partial_clear.unwrap_or(false),
                    player.achievements.unwrap_or(false),
                    player.dungeon_ids.clone(),
                    player.comment.as_deref(),
                )
            } else {
                (false, false, false, false, false, Vec::new(), None)
            };
        let last_join_result = world.lfg_join_result.as_ref().map(|r| (r.result, r.state));
        let queue_status =
            world
                .lfg_queue_status
                .map(|s| benilla_ui::script::WrathLfgQueueStatusState {
                    dungeon_id: s.dungeon_id,
                    wait_time_avg: s.wait_time_avg,
                    wait_time: s.wait_time,
                    wait_time_tank: s.wait_time_tank,
                    wait_time_healer: s.wait_time_healer,
                    wait_time_dps: s.wait_time_dps,
                    tanks_needed: s.tanks_needed,
                    healers_needed: s.healers_needed,
                    dps_needed: s.dps_needed,
                    queued_time: s.queued_time,
                });
        let proposal =
            world
                .lfg_proposal
                .as_ref()
                .map(|p| benilla_ui::script::WrathLfgProposalState {
                    proposal_id: p.proposal_id,
                    dungeon_id: p.dungeon_id,
                    state: p.state,
                    completed_mask: p.completed_mask,
                    silent: p.silent,
                    players: p
                        .players
                        .iter()
                        .map(|m| benilla_ui::script::WrathLfgProposalMemberState {
                            role: m.role,
                            is_local: m.is_local,
                            in_dungeon: m.in_dungeon,
                            in_same_group: m.in_same_group,
                            responded: m.responded,
                            accepted: m.accepted,
                        })
                        .collect(),
                });
        script.set_wrath_lfg_server_state(
            joined,
            queued,
            lfg_joined,
            no_partial_clear,
            achievements,
            queued_dungeons,
            comment,
            last_join_result,
            queue_status,
            proposal,
        );
        let mut lfr = world.lfr.clone();
        for player in &mut lfr.players {
            player.name = roster_name(names.as_deref(), group.as_deref(), player.guid)
                .unwrap_or_else(|| "UNKNOWN".to_string());
            player.area_name = areas
                .as_deref()
                .and_then(|areas| areas.0.name(player.area))
                .unwrap_or("UNKNOWN")
                .to_string();
            if let Some(classes) = classes.as_deref() {
                player.class_name = classes
                    .0
                    .name(u32::from(player.class))
                    .unwrap_or("UNKNOWN")
                    .to_string();
                player.class_file = classes
                    .0
                    .file(u32::from(player.class))
                    .map(ToString::to_string);
            } else {
                player.class_name = "UNKNOWN".to_string();
                player.class_file = None;
            }
        }
        script.set_wrath_lfr_state(&lfr, world.lfr_revision);
        let party_lock = world.lfg_party_lock.as_ref().map_or_else(Vec::new, |rows| {
            rows.iter()
                .map(|m| benilla_ui::script::WrathLfgPartyLock {
                    guid: m.guid,
                    locks: m.locks.clone(),
                })
                .collect()
        });
        script.set_wrath_lfg_party_lock(party_lock);
        script.set_wrath_lfg_group_slot(world.lfg_group_slot, world.lfg_group_status);
        let player_lock = world
            .lfg_player_info
            .as_ref()
            .map(|info| info.locks.clone());
        script.set_wrath_lfg_player_lock(player_lock);
        let player_dungeons = world
            .lfg_player_info
            .as_ref()
            .map_or_else(Vec::new, |info| {
                info.dungeons
                    .iter()
                    .map(|d| benilla_ui::script::WrathLfgPlayerDungeon {
                        slot: d.slot,
                        reward_done: d.reward_done,
                        base_money: d.base_money,
                        base_xp: d.base_xp,
                        variable_money: d.variable_money,
                        variable_xp: d.variable_xp,
                        items: d
                            .items
                            .iter()
                            .map(|i| benilla_ui::script::WrathLfgRewardItem {
                                item_id: i.item_id,
                                display_id: i.display_id,
                                quantity: i.quantity,
                            })
                            .collect(),
                    })
                    .collect()
            });
        script.set_wrath_lfg_player_dungeons(player_dungeons);
        script.set_wrath_lfg_completion_reward(
            world.lfg_player_reward.as_ref().map(completion_reward),
        );
        // `SMSG_LFG_ROLE_CHECK_UPDATE`: the row set is a snapshot the getters read, and the
        // reference's handler adds its signals in one fixed order (`LFGInfo.cpp:912-947`): the
        // "beginning" notice and one `LFG_ROLE_CHECK_ROLE_CHOSEN` per member who already
        // confirmed, then `LFG_ROLE_CHECK_UPDATE`, then the popup's show or hide.
        let role_check = world
            .lfg_role_check
            .as_ref()
            .map(|check| WrathLfgRoleCheckState {
                state: check.state,
                beginning: check.beginning,
                dungeons: check.dungeons.clone(),
                members: check
                    .members
                    .iter()
                    .map(|member| WrathLfgRoleCheckMemberState {
                        guid: member.guid,
                        confirmed: member.ready,
                        roles: member.roles,
                        level: member.level,
                    })
                    .collect(),
            });
        script.set_wrath_lfg_role_check(role_check);
        let scope = (world.session_epoch, world.world_generation);
        let role_pending = scoped_pending(
            world.lfg_role_check_serial,
            &mut role_check_delivered,
            scope,
        );
        if role_pending > 0 {
            if let Some(check) = world.lfg_role_check.as_ref() {
                let count = role_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
                // The reference indexes the local member's row; a set without one reads as
                // unconfirmed, so the popup still opens.
                let local_confirmed = check
                    .members
                    .iter()
                    .find(|member| member.guid == world.player_guid)
                    .is_some_and(|member| member.ready);
                for _ in 0..count {
                    if check.beginning {
                        fires.post(
                            "UI_ERROR_MESSAGE",
                            vec![ScriptValue::Str(message_text(
                                script,
                                "ERR_LFG_ROLE_CHECK_INITIATED",
                                None,
                            ))],
                        );
                        for member in &check.members {
                            if !member.ready {
                                continue;
                            }
                            let Some(name) =
                                roster_name(names.as_deref(), group.as_deref(), member.guid)
                            else {
                                continue;
                            };
                            fires.post(
                                "LFG_ROLE_CHECK_ROLE_CHOSEN",
                                vec![
                                    ScriptValue::Str(name),
                                    ScriptValue::Bool(member.roles & 0x2 != 0),
                                    ScriptValue::Bool(member.roles & 0x4 != 0),
                                    ScriptValue::Bool(member.roles & 0x8 != 0),
                                ],
                            );
                        }
                    }
                    fires.post("LFG_ROLE_CHECK_UPDATE", Vec::new());
                    if !local_confirmed && check.state == 2 {
                        fires.post("LFG_ROLE_CHECK_SHOW", Vec::new());
                    } else if check.state == 5 {
                        fires.post(
                            "UI_ERROR_MESSAGE",
                            vec![ScriptValue::Str(message_text(
                                script,
                                "ERR_LFG_ROLE_CHECK_ABORTED",
                                None,
                            ))],
                        );
                        fires.post("LFG_ROLE_CHECK_HIDE", Vec::new());
                    } else {
                        fires.post("LFG_ROLE_CHECK_HIDE", Vec::new());
                    }
                }
            }
            role_check_delivered.serial = world.lfg_role_check_serial;
        }
        // `SMSG_LFG_BOOT_PROPOSAL_UPDATE`: an ended vote reports its outcome to the group before
        // `LFG_BOOT_PROPOSAL_UPDATE` (`LFGInfo.cpp:1210-1232`), the failure line when the agree
        // count fell short of the votes needed.
        let boot_proposal =
            world
                .lfg_boot_proposal
                .as_ref()
                .map(|boot| WrathLfgBootProposalState {
                    in_progress: boot.in_progress,
                    did_vote: boot.did_vote,
                    vote: boot.agreed,
                    victim: boot.victim,
                    total_votes: boot.total_votes,
                    agree_count: boot.agree_count,
                    seconds_left: boot.seconds_left,
                    votes_needed: boot.votes_needed,
                    reason: boot.reason.clone(),
                });
        script.set_wrath_lfg_boot_proposal(boot_proposal);
        let boot_pending =
            scoped_pending(world.lfg_boot_proposal_serial, &mut boot_delivered, scope);
        if boot_pending > 0 {
            if let Some(boot) = world.lfg_boot_proposal.as_ref() {
                let count = boot_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
                for _ in 0..count {
                    if !boot.in_progress {
                        let outcome = if boot.agree_count < boot.votes_needed {
                            "ERR_PARTY_LFG_BOOT_VOTE_FAILED"
                        } else {
                            "ERR_PARTY_LFG_BOOT_VOTE_SUCCEEDED"
                        };
                        if let Some(name) =
                            roster_name(names.as_deref(), group.as_deref(), boot.victim)
                        {
                            fires.post(
                                "UI_ERROR_MESSAGE",
                                vec![ScriptValue::Str(message_text(
                                    script,
                                    outcome,
                                    Some(name.as_str()),
                                ))],
                            );
                        }
                    }
                    fires.post("LFG_BOOT_PROPOSAL_UPDATE", Vec::new());
                }
            }
            boot_delivered.serial = world.lfg_boot_proposal_serial;
        }
        // `SMSG_LFG_TELEPORT_DENIED`: `LFGInfo.cpp:701-731` maps the reason to the error lines a
        // refused teleport shows, and says nothing for the reasons the server documents as silent.
        let teleport_pending = scoped_pending(
            world.lfg_teleport_denied_serial,
            &mut teleport_delivered,
            scope,
        );
        if teleport_pending > 0 {
            if let Some(reason) = world.lfg_teleport_denied {
                let count = teleport_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
                let keys: &[&str] = match reason {
                    0 | 5 | 7 => &[],
                    1 => &["ERR_PLAYER_DEAD"],
                    2 => &["ERR_NOT_WHILE_FALLING"],
                    4 => &["ERR_NOT_WHILE_FATIGUED"],
                    6 => &["ERR_INVALID_TELEPORT_LOCATION", "ERR_CLIENT_LOCKED_OUT"],
                    _ => &["ERR_CLIENT_LOCKED_OUT"],
                };
                for _ in 0..count {
                    for key in keys {
                        fires.post(
                            "UI_ERROR_MESSAGE",
                            vec![ScriptValue::Str(message_text(script, key, None))],
                        );
                    }
                }
            }
            teleport_delivered.serial = world.lfg_teleport_denied_serial;
        }

        // The world-PvP queue row the battlefield-manager handlers write, which
        // `GetWorldPVPQueueStatus(1)` reads (`SetWorldPvPQueue`, `BattlefieldInfo.cpp:206`).
        let world_pvp_pending = scoped_pending(
            world.world_pvp_queue_serial,
            &mut world_pvp_delivered,
            scope,
        );
        if world_pvp_pending > 0 {
            let slot = world.world_pvp_queue.map(|row| WrathWorldPvpQueueSlot {
                status: match row.status {
                    1 => "queued",
                    2 => "confirm",
                    3 => "active",
                    _ => "none",
                }
                .to_string(),
                map_name: areas
                    .as_deref()
                    .and_then(|areas| areas.0.name(row.area_id))
                    .map(str::to_string),
                queue_id: Some(row.queue_id),
                expire_time: row.expire_time,
            });
            script.set_wrath_world_pvp_queue(0, slot);
            world_pvp_delivered.serial = world.world_pvp_queue_serial;
        }

        // `SMSG_BATTLEFIELD_MGR_*` (`BattlefieldInfo.cpp:1084-1277`): one signal per packet, with the
        // reference's arguments. `ENTERED` with the clear-AFK flag also prints `CLEARED_AFK`.
        let battlefield_pending = scoped_pending(
            world.battlefield_mgr_serial,
            &mut battlefield_delivered,
            scope,
        );
        if battlefield_pending > 0 {
            if let Some(event) = world.battlefield_mgr {
                let count = battlefield_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
                for _ in 0..count {
                    match event {
                        WrathBattlefieldMgrEvent::EntryInvite { battle_id, .. } => fires.post(
                            "BATTLEFIELD_MGR_ENTRY_INVITE",
                            vec![ScriptValue::Int(i64::from(battle_id))],
                        ),
                        WrathBattlefieldMgrEvent::Entered {
                            battle_id,
                            invited,
                            on_offense,
                            clear_afk,
                        } => {
                            if clear_afk {
                                if let Some(chat) = chat.as_deref() {
                                    chat.push_event(ChatEvent::text_only(
                                        ChatEventKind::System,
                                        message_text(script, "CLEARED_AFK", None),
                                    ));
                                }
                            }
                            fires.post(
                                "BATTLEFIELD_MGR_ENTERED",
                                vec![
                                    ScriptValue::Int(i64::from(battle_id)),
                                    ScriptValue::Bool(invited),
                                    ScriptValue::Bool(on_offense),
                                ],
                            );
                        }
                        WrathBattlefieldMgrEvent::QueueInvite { battle_id, warmup } => fires.post(
                            "BATTLEFIELD_MGR_QUEUE_INVITE",
                            vec![
                                ScriptValue::Int(i64::from(battle_id)),
                                ScriptValue::Bool(warmup),
                            ],
                        ),
                        WrathBattlefieldMgrEvent::QueueResponse {
                            battle_id,
                            accepted,
                            warmup,
                            logging_in,
                            ..
                        } => fires.post(
                            "BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE",
                            vec![
                                ScriptValue::Int(i64::from(battle_id)),
                                ScriptValue::Bool(accepted),
                                ScriptValue::Bool(warmup),
                                // The reference's in-area flag compares the player's current
                                // area with the packet's or its parent; no app-side area owner is
                                // reachable here, so it is false (see the note).
                                ScriptValue::Bool(false),
                                ScriptValue::Bool(logging_in),
                            ],
                        ),
                        WrathBattlefieldMgrEvent::EjectPending { battle_id, remove } => fires.post(
                            "BATTLEFIELD_MGR_EJECT_PENDING",
                            vec![
                                ScriptValue::Int(i64::from(battle_id)),
                                ScriptValue::Bool(remove),
                            ],
                        ),
                        WrathBattlefieldMgrEvent::StateChange {
                            old_state,
                            new_state,
                        } => fires.post(
                            "BATTLEFIELD_MGR_STATE_CHANGE",
                            vec![
                                ScriptValue::Int(i64::from(old_state)),
                                ScriptValue::Int(i64::from(new_state)),
                            ],
                        ),
                        WrathBattlefieldMgrEvent::Ejected {
                            battle_id,
                            reason,
                            battle_status,
                            relocated,
                        } => fires.post(
                            "BATTLEFIELD_MGR_EJECTED",
                            vec![
                                ScriptValue::Int(i64::from(battle_id)),
                                ScriptValue::Bool(reason == 8),
                                ScriptValue::Bool(relocated),
                                ScriptValue::Bool(battle_status == 2),
                                ScriptValue::Bool(reason == 10),
                            ],
                        ),
                    }
                }
            }
            battlefield_delivered.serial = world.battlefield_mgr_serial;
        }

        // `SMSG_ITEM_REFUND_INFO_RESPONSE`: the refund receipts the two purchase getters read. The
        // reference asks the item template store for every extended-cost row
        // (`g_itemDBCache.GetRecord(id, ..., true)`), and `CGPlayer_C::GetPlayedTime` advances the
        // held total while in world, so the native's countdown reads a live value.
        let live_played = world.played_time.map_or(0, |played| {
            let elapsed = if world.played_time_at > 0.0 {
                (ui_now - world.played_time_at).max(0.0)
            } else {
                0.0
            };
            played.total.saturating_add(elapsed as u32)
        });
        script.set_wrath_played_total(live_played);
        let refund_pending =
            scoped_pending(world.item_refund_revision, &mut refund_delivered, scope);
        if refund_pending > 0 {
            for row in world.item_refunds.values() {
                let info = row.info;
                if let (Some(items), Some(net)) = (items.as_deref(), net.as_deref()) {
                    for (item_id, count) in info.cost.items {
                        if item_id != 0 && count != 0 {
                            let _ = items.template(item_id, 0, Ask::New(net));
                        }
                    }
                }
                script.set_wrath_item_refund(WrathItemRefundData {
                    item_guid: info.item,
                    money: info.cost.money,
                    honor: info.cost.honor,
                    arena: info.cost.arena,
                    items: info.cost.items,
                    refund_time_left: info.played_since_purchase,
                    revision: row.revision,
                });
            }
            refund_delivered.serial = world.item_refund_revision;
        }
        // `SMSG_ITEM_REFUND_RESULT`: the outcome's lines, once per packet.
        let refund_result_pending = scoped_pending(
            world.item_refund_result_serial,
            &mut refund_result_delivered,
            scope,
        );
        if refund_result_pending > 0 {
            if let (Some(result), Some(chat)) = (world.item_refund_result.as_ref(), chat.as_deref())
            {
                let count = refund_result_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
                let lines = refund_lines(script, result, items.as_deref());
                for _ in 0..count {
                    for (error, text) in &lines {
                        if *error {
                            fires.post("UI_ERROR_MESSAGE", vec![ScriptValue::Str(text.clone())]);
                        } else {
                            chat.push_event(ChatEvent::text_only(
                                ChatEventKind::System,
                                text.clone(),
                            ));
                        }
                    }
                }
                refund_result_delivered.serial = world.item_refund_result_serial;
            }
        }

        // One stock signal per `SMSG_LFG_PLAYER_REWARD` packet. The signals run after this turn,
        // so a burst reads the latest row; the serial still preserves one signal per packet.
        let pending = scoped_pending(world.lfg_reward_serial, &mut reward_delivered, scope);
        if pending > 0 {
            let count = pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
            for _ in 0..count {
                fires.post("LFG_COMPLETION_REWARD", Vec::new());
            }
            reward_delivered.serial = world.lfg_reward_serial;
        }
        // `SMSG_LFG_PLAYER_INFO` and `SMSG_LFG_PARTY_INFO` each signal lock info and the random
        // dungeon refresh, in that order, as the reference does after parsing either packet.
        let lock_pending =
            scoped_pending(world.lfg_lock_info_serial, &mut lock_info_delivered, scope);
        if lock_pending > 0 {
            let count = lock_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
            for _ in 0..count {
                fires.post("LFG_LOCK_INFO_RECEIVED", Vec::new());
                fires.post("LFG_UPDATE_RANDOM_INFO", Vec::new());
            }
            lock_info_delivered.serial = world.lfg_lock_info_serial;
        }

        // The queue and proposal signals (`LFG_UPDATE`, `LFG_PROPOSAL_*`) in the order their
        // packets arrived; a burst past the kept window posts the newest.
        let signal_pending =
            scoped_pending(world.lfg_signal_serial, &mut lfg_signal_delivered, scope);
        if signal_pending > 0 {
            let kept = world.lfg_signals.len();
            let count = usize::try_from(signal_pending).unwrap_or(kept).min(kept);
            for event in world.lfg_signals.iter().skip(kept - count) {
                fires.post(event, Vec::new());
            }
            lfg_signal_delivered.serial = world.lfg_signal_serial;
        }

        let lfr_pending = scoped_pending(world.lfr_revision, &mut lfr_scope, scope);
        if lfr_pending > 0 {
            let count = lfr_pending.min(WRATH_LFG_EVENT_CAPACITY as u64);
            for _ in 0..count {
                fires.post("UPDATE_LFG_LIST", Vec::new());
            }
            lfr_scope.serial = world.lfr_revision;
        }

        let fetches = script.take_calendar_fetches();
        let scoped_commands = script.take_wrath_scoped_commands();
        if fetches.is_empty() && scoped_commands.is_empty() {
            return;
        }
        let Some(net) = net.as_deref() else {
            return;
        };
        for (session_epoch, world_generation) in fetches {
            // The tap enforces the same rule; refusing here keeps a stale request from even
            // entering the shared command queue.
            if session_epoch != world.session_epoch || world_generation != world.world_generation {
                continue;
            }
            let _ = net.0.send(ClientCommand::OpenCalendar {
                session_epoch,
                world_generation,
            });
        }
        for cmd in scoped_commands {
            use benilla_ui::script::WrathScopedCommand as C;
            match cmd {
                C::LfgJoin {
                    slots,
                    comment,
                    roles,
                    no_partial_clear,
                    achievements,
                    needs,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgJoin {
                        slots,
                        comment,
                        roles,
                        no_partial_clear,
                        achievements,
                        needs,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgLeave {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgLeave {
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfrJoin {
                    joined_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgLfrJoin {
                        joined_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfrLeave {
                    joined_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgLfrLeave {
                        joined_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfrSort { .. } => {}
                C::LfgProposalResult {
                    proposal_id,
                    accept,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgProposalResult {
                        proposal_id,
                        accept,
                        session_epoch,
                        world_generation,
                    });
                }
                C::SetLfgComment {
                    comment,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::SetLfgComment {
                        comment,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgSetRoles {
                    roles,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgSetRoles {
                        roles,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgSetBootVote {
                    vote,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgSetBootVote {
                        vote,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgTeleport {
                    out,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgTeleport {
                        out,
                        session_epoch,
                        world_generation,
                    });
                }
                C::BattlefieldMgr {
                    request,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::BattlefieldMgr {
                        request,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ItemRefund {
                    item_guid,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ItemRefund {
                        item_guid,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgPartyLockInfo {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgPartyLockInfo {
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBank {
                    action: BankAction::SignalText { tab },
                    scope,
                } if scope == (world.session_epoch, world.world_generation) => {
                    // A clean tab's text query answers from the cache without a packet.
                    fires.post(
                        "GUILDBANK_UPDATE_TEXT",
                        vec![ScriptValue::Int(i64::from(tab) + 1)],
                    );
                }
                C::GuildBank { action, scope }
                    if scope == (world.session_epoch, world.world_generation) =>
                {
                    let _ = net.0.send(ClientCommand::GuildBank { action, scope });
                }
                C::LfgPlayerLockInfo {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgPlayerLockInfo {
                        session_epoch,
                        world_generation,
                    });
                }
                C::VehicleExit {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::VehicleExit {
                        session_epoch,
                        world_generation,
                    });
                }
                C::VehiclePrevSeat {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::VehiclePrevSeat {
                        session_epoch,
                        world_generation,
                    });
                }
                C::VehicleNextSeat {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::VehicleNextSeat {
                        session_epoch,
                        world_generation,
                    });
                }
                C::VehicleSwitchSeat {
                    vehicle,
                    seat,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::VehicleSwitchSeat {
                        vehicle,
                        seat,
                        session_epoch,
                        world_generation,
                    });
                }
                C::DestroyTotem {
                    slot,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::DestroyTotem {
                        slot,
                        session_epoch,
                        world_generation,
                    });
                }
                C::Calendar {
                    request,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let command = match request {
                        WrathCalendarRequest::GetEvent { event_id } => {
                            ClientCommand::CalendarGetEvent {
                                event_id,
                                session_epoch,
                                world_generation,
                            }
                        }
                        WrathCalendarRequest::Rsvp {
                            event_id,
                            invite_id,
                            status,
                        } => ClientCommand::CalendarEventRsvp {
                            event_id,
                            invite_id,
                            status,
                            session_epoch,
                            world_generation,
                        },
                        WrathCalendarRequest::SignUp {
                            event_id,
                            tentative,
                        } => ClientCommand::CalendarEventSignUp {
                            event_id,
                            tentative,
                            session_epoch,
                            world_generation,
                        },
                    };
                    let _ = net.0.send(command);
                }
                C::ArenaTeamRoster {
                    team_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamRoster {
                        team_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamInviteByName {
                    team_id,
                    name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamInviteByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    });
                }
                C::AcceptArenaTeam {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::AcceptArenaTeam {
                        session_epoch,
                        world_generation,
                    });
                }
                C::DeclineArenaTeam {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::DeclineArenaTeam {
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamLeave {
                    team_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamLeave {
                        team_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamUninviteByName {
                    team_id,
                    name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamUninviteByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamDisband {
                    team_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamDisband {
                        team_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamSetLeaderByName {
                    team_id,
                    name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamSetLeaderByName {
                        team_id,
                        name,
                        session_epoch,
                        world_generation,
                    });
                }
                _ => {}
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::wrath_systems::LfgPlayerRewardItem;
    use benilla_ui::script::{LfgDungeon, UiScript};
    use bevy::prelude::{App, MinimalPlugins};

    fn dungeon(id: u32, name: &str) -> LfgDungeon {
        LfgDungeon {
            id,
            name: name.to_string(),
            texture: format!("Interface\\LFGFrame\\LFGIcon-{name}"),
            min_level: 15,
            max_level: 28,
            kind: 1,
            side: -1,
            ..Default::default()
        }
    }

    fn reward(actual_slot: u32, money: u32) -> LfgPlayerReward {
        LfgPlayerReward {
            random_slot: 0x0100_00F1,
            actual_slot,
            first: true,
            strangers: 1,
            base_money: money,
            base_xp: 10,
            variable_money: 0,
            variable_xp: 0,
            items: vec![LfgPlayerRewardItem {
                item_id: 1,
                display_id: 2,
                quantity: 3,
            }],
        }
    }

    fn script() -> UiScript {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_lfg_dungeons(vec![
            dungeon(0xF1, "Deadmines"),
            dungeon(0xF2, "Wailing Caverns"),
        ]);
        script
            .run(
                r#"
                SEEN = 0
                MONEY = {}
                local listener = CreateFrame("Frame", "WrathLfgCompletionRewardTest")
                listener:SetScript("OnEvent", function(_, event)
                    SEEN = SEEN + 1
                    MONEY[SEEN] = select(4, GetLFGCompletionReward())
                end)
                listener:RegisterEvent("LFG_COMPLETION_REWARD")
                "#,
            )
            .unwrap();
        script
    }

    fn lock_script() -> UiScript {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                LOCK_SEEN = 0
                RANDOM_SEEN = 0
                REWARD_SEEN = 0
                ORDER = ""
                local listener = CreateFrame("Frame", "WrathLfgLockInfoTest")
                listener:SetScript("OnEvent", function(_, event)
                    if event == "LFG_LOCK_INFO_RECEIVED" then
                        LOCK_SEEN = LOCK_SEEN + 1
                    elseif event == "LFG_UPDATE_RANDOM_INFO" then
                        RANDOM_SEEN = RANDOM_SEEN + 1
                    else
                        REWARD_SEEN = REWARD_SEEN + 1
                    end
                    ORDER = ORDER .. event .. ";"
                end)
                listener:RegisterEvent("LFG_LOCK_INFO_RECEIVED")
                listener:RegisterEvent("LFG_UPDATE_RANDOM_INFO")
                listener:RegisterEvent("LFG_COMPLETION_REWARD")
                "#,
            )
            .unwrap();
        script
    }

    fn role_check_script() -> UiScript {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                ERR_LFG_ROLE_CHECK_INITIATED = "You have been selected for a role check."
                ERR_LFG_ROLE_CHECK_ABORTED = "Role check aborted."
                ERR_PARTY_LFG_BOOT_VOTE_FAILED = "Kick vote failed. %s will not be removed from the group."
                ERR_INVALID_TELEPORT_LOCATION = "Invalid teleport location."
                ERR_CLIENT_LOCKED_OUT = "You can't do that right now."
                ORDER = ""
                CHOSEN = ""
                local listener = CreateFrame("Frame", "WrathLfgRoleCheckTest")
                listener:SetScript("OnEvent", function(_, event, ...)
                    if event == "UI_ERROR_MESSAGE" then
                        ORDER = ORDER .. "E:" .. select(1, ...) .. ";"
                    elseif event == "LFG_ROLE_CHECK_ROLE_CHOSEN" then
                        CHOSEN = CHOSEN .. select(1, ...) .. ";"
                        ORDER = ORDER .. "CHOSEN;"
                    else
                        ORDER = ORDER .. event .. ";"
                    end
                end)
                for _, e in ipairs({"LFG_ROLE_CHECK_UPDATE", "LFG_ROLE_CHECK_SHOW",
                    "LFG_ROLE_CHECK_HIDE", "LFG_ROLE_CHECK_ROLE_CHOSEN",
                    "LFG_BOOT_PROPOSAL_UPDATE", "UI_ERROR_MESSAGE"}) do
                    listener:RegisterEvent(e)
                end
                "#,
            )
            .unwrap();
        script
    }

    fn test_app(world: WrathWorldView, script: UiScript) -> App {
        let mut app = App::new();
        app.add_plugins(MinimalPlugins)
            .insert_resource(world)
            .insert_resource(UiClock {
                ui_now: 100.0,
                ..Default::default()
            })
            .insert_non_send_resource(script)
            .add_systems(Update, feed);
        app
    }

    /// Each completion packet signals the stock event once; a burst within one frame reads the
    /// latest row. A second frame without a new packet signals nothing.
    #[test]
    fn completion_rewards_signal_once_per_packet() {
        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        world.lfg_player_reward = Some(reward(0x0100_00F2, 222));
        world.lfg_reward_serial = 2;

        let mut app = test_app(world, script());
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(script.eval::<i64>("return SEEN").unwrap(), 2);
            assert_eq!(
                script.eval::<i64>("return MONEY[1]").unwrap(),
                222,
                "a one-frame burst still signals once per packet, reading the latest row"
            );
            assert_eq!(script.eval::<i64>("return MONEY[2]").unwrap(), 222);
        }

        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(
            script.eval::<i64>("return SEEN").unwrap(),
            2,
            "an unchanged serial is not re-signalled"
        );

        let mut world = app.world_mut().resource_mut::<WrathWorldView>();
        world.lfg_player_reward = Some(reward(0x0100_00F1, 333));
        world.lfg_reward_serial = 3;
        drop(world);
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return SEEN").unwrap(), 3);
        assert_eq!(script.eval::<i64>("return MONEY[3]").unwrap(), 333);
    }

    /// Player/party info packets signal lock info then the random-dungeon refresh, once per
    /// packet and independently of the completion-reward serial.
    #[test]
    fn lock_info_packets_signal_lock_and_random_once_per_packet() {
        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        world.lfg_player_reward = Some(reward(0x0100_00F1, 111));
        world.lfg_reward_serial = 1;
        world.lfg_lock_info_serial = 2;

        let mut app = test_app(world, lock_script());
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(script.eval::<i64>("return LOCK_SEEN").unwrap(), 2);
            assert_eq!(script.eval::<i64>("return RANDOM_SEEN").unwrap(), 2);
            assert_eq!(
                script.eval::<i64>("return REWARD_SEEN").unwrap(),
                1,
                "the two serials are independent"
            );
            assert_eq!(
                script.eval::<String>("return ORDER").unwrap(),
                concat!(
                    "LFG_COMPLETION_REWARD;",
                    "LFG_LOCK_INFO_RECEIVED;LFG_UPDATE_RANDOM_INFO;",
                    "LFG_LOCK_INFO_RECEIVED;LFG_UPDATE_RANDOM_INFO;"
                )
            );
        }

        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(script.eval::<i64>("return LOCK_SEEN").unwrap(), 2);
            assert_eq!(script.eval::<i64>("return RANDOM_SEEN").unwrap(), 2);
            assert_eq!(script.eval::<i64>("return REWARD_SEEN").unwrap(), 1);
        }

        let mut world = app.world_mut().resource_mut::<WrathWorldView>();
        world.lfg_lock_info_serial = 3;
        drop(world);
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return LOCK_SEEN").unwrap(), 3);
        assert_eq!(script.eval::<i64>("return RANDOM_SEEN").unwrap(), 3);
        assert_eq!(script.eval::<i64>("return REWARD_SEEN").unwrap(), 1);
        assert!(script
            .eval::<String>("return ORDER")
            .unwrap()
            .ends_with("LFG_LOCK_INFO_RECEIVED;LFG_UPDATE_RANDOM_INFO;"));
    }

    /// The role check's signals follow the reference's handler order (`LFGInfo.cpp:912-947`): the
    /// beginning notice and one chosen row per confirmed member, the update, then the show; a
    /// later aborting state signals the update, the aborting line and the hide. The boot vote and
    /// the refused teleport each signal once, and an unchanged serial signals nothing.
    #[test]
    fn role_check_boot_and_teleport_signal_once_per_packet() {
        use benilla_protocol::messages::GroupMemberEntry;
        use benilla_protocol_wrath::gameplay::wrath_systems::{
            LfgBootProposalUpdate, LfgRoleCheckMember, LfgRoleCheckUpdate,
        };

        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        world.lfg_role_check = Some(LfgRoleCheckUpdate {
            state: 2,
            beginning: true,
            dungeons: vec![0x0100_00F1],
            members: vec![
                LfgRoleCheckMember {
                    guid: 0x11,
                    ready: false,
                    roles: 0,
                    level: 20,
                },
                LfgRoleCheckMember {
                    guid: 0x22,
                    ready: true,
                    roles: 0x06,
                    level: 21,
                },
            ],
        });
        world.lfg_role_check_serial = 1;
        world.lfg_boot_proposal = Some(LfgBootProposalUpdate {
            in_progress: true,
            did_vote: false,
            agreed: false,
            victim: 0x22,
            total_votes: 2,
            agree_count: 1,
            seconds_left: 60,
            votes_needed: 3,
            reason: "AFK".to_string(),
        });
        world.lfg_boot_proposal_serial = 1;
        // 6 is the invalid location: two lines, in the reference's order.
        world.lfg_teleport_denied = Some(6);
        world.lfg_teleport_denied_serial = 1;

        let mut app = test_app(world, role_check_script());
        app.world_mut().insert_resource(GroupState {
            members: vec![GroupMemberEntry {
                name: "Brak".to_string(),
                guid: 0x22,
                status: 1,
                flags: 0,
            }],
            ..Default::default()
        });
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(
                script.eval::<String>("return ORDER").unwrap(),
                concat!(
                    "E:You have been selected for a role check.;",
                    "CHOSEN;",
                    "LFG_ROLE_CHECK_UPDATE;",
                    "LFG_ROLE_CHECK_SHOW;",
                    "LFG_BOOT_PROPOSAL_UPDATE;",
                    "E:Invalid teleport location.;",
                    "E:You can't do that right now.;"
                )
            );
            assert_eq!(script.eval::<String>("return CHOSEN").unwrap(), "Brak;");
        }

        let first = app
            .world()
            .non_send_resource::<UiScript>()
            .eval::<String>("return ORDER")
            .unwrap();
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(
                script.eval::<String>("return ORDER").unwrap(),
                first,
                "an unchanged serial signals nothing"
            );
        }

        // The aborting state: update, the aborting line, hide; the boot row's end reports the
        // outcome to the victim's roster name.
        let mut world = app.world_mut().resource_mut::<WrathWorldView>();
        world.lfg_role_check = Some(LfgRoleCheckUpdate {
            state: 5,
            beginning: false,
            dungeons: vec![0x0100_00F1],
            members: vec![LfgRoleCheckMember {
                guid: 0x11,
                ready: false,
                roles: 0,
                level: 20,
            }],
        });
        world.lfg_role_check_serial = 2;
        world.lfg_boot_proposal = Some(LfgBootProposalUpdate {
            in_progress: false,
            did_vote: true,
            agreed: true,
            victim: 0x22,
            total_votes: 3,
            agree_count: 2,
            seconds_left: 0,
            votes_needed: 3,
            reason: "AFK".to_string(),
        });
        world.lfg_boot_proposal_serial = 2;
        drop(world);
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert!(script
            .eval::<String>("return ORDER")
            .unwrap()
            .ends_with(concat!(
                "LFG_ROLE_CHECK_UPDATE;",
                "E:Role check aborted.;",
                "LFG_ROLE_CHECK_HIDE;",
                "E:Kick vote failed. Brak will not be removed from the group.;",
                "LFG_BOOT_PROPOSAL_UPDATE;"
            )));
    }

    /// `SMSG_ITEM_REFUND_INFO_RESPONSE` reaches the two purchase getters through the model once
    /// per packet, with the countdown reading the live played total.
    #[test]
    fn refund_receipts_reach_the_model_once_per_packet() {
        use crate::wrath::{WrathItemRefundRow, WrathPlayedTime};
        use benilla_protocol_wrath::gameplay::item_refund::{ItemRefundInfo, RefundCost};
        use benilla_ui::script::{ContainerSlot, ContainerState};

        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_container(
            0,
            Some(ContainerState {
                num_slots: 16,
                slots: [(
                    1,
                    ContainerSlot {
                        guid: 0x77,
                        item_id: 1234,
                        count: 1,
                        ..Default::default()
                    },
                )]
                .into_iter()
                .collect(),
                ..Default::default()
            }),
        );

        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        world.item_refunds.insert(
            0x77,
            WrathItemRefundRow {
                info: ItemRefundInfo {
                    item: 0x77,
                    cost: RefundCost {
                        money: 15_000,
                        ..Default::default()
                    },
                    unknown: 0,
                    played_since_purchase: 10,
                },
                revision: 1,
            },
        );
        world.item_refund_revision = 1;
        world.played_time = Some(WrathPlayedTime {
            total: 100,
            level: 1,
            trigger_script_event: false,
        });

        let mut app = test_app(world, script);
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(
                script
                    .eval::<(i64, i64, i64, i64, i64)>("return GetContainerItemPurchaseInfo(0, 1)")
                    .unwrap(),
                (15_000, 0, 0, 0, 10 + 7200 - 100),
                "the receipt and the played total reach the native"
            );
        }

        // A new packet replaces the row; the countdown follows the new played figure.
        let mut world = app.world_mut().resource_mut::<WrathWorldView>();
        let row = world.item_refunds.get_mut(&0x77).expect("the receipt");
        row.info.cost.money = 200;
        row.info.played_since_purchase = 20;
        world.item_refund_revision = 2;
        world.played_time = Some(WrathPlayedTime {
            total: 300,
            level: 1,
            trigger_script_event: false,
        });
        drop(world);
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(
            script
                .eval::<(i64, i64, i64, i64, i64)>("return GetContainerItemPurchaseInfo(0, 1)")
                .unwrap(),
            (200, 0, 0, 0, 20 + 7200 - 300)
        );
    }

    /// `CGPlayer_C::OnItemRefundResult`'s lines (`Player_C.cpp:14160-14270`): the two full-bag
    /// errors on the red surface, `UNABLE_TO_REFUND_ITEM` for any other code, and on success the
    /// refund notice followed by each returned coin and amount, an unknown item template dropping
    /// its line.
    #[test]
    fn refund_result_lines_follow_the_reference() {
        use benilla_protocol_wrath::gameplay::item_refund::{ItemRefundResult, RefundCost};

        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                ITEM_REFUND_MSG = "You have received a refund."
                UNABLE_TO_REFUND_ITEM = "Unable to refund item."
                CURRENCY_AMOUNT_REFUND_FORMAT = "%d %s"
                HONOR_POINTS = "Honor Points"
                ARENA_POINTS = "Arena Points"
                ERR_INV_FULL = "Your inventory is full."
                ERR_CURRENCY_FULL = "Your currency is full."
                GOLD_AMOUNT = "%d Gold"
                SILVER_AMOUNT = "%d Silver"
                COPPER_AMOUNT = "%d Copper"
                "#,
            )
            .unwrap();
        let error = |code: u32| ItemRefundResult {
            item: 0x77,
            error: code,
            refunded: None,
        };
        assert_eq!(
            refund_lines(&script, &error(10), None),
            vec![(true, "Your inventory is full.".to_string())]
        );
        assert_eq!(
            refund_lines(&script, &error(11), None),
            vec![(true, "Your currency is full.".to_string())]
        );
        assert_eq!(
            refund_lines(&script, &error(7), None),
            vec![(false, "Unable to refund item.".to_string())]
        );

        let refunded = RefundCost {
            money: 12_345,
            honor: 10,
            arena: 0,
            items: [(555, 5), (0, 0), (0, 0), (0, 0), (0, 0)],
        };
        assert_eq!(
            refund_lines(
                &script,
                &ItemRefundResult {
                    item: 0x77,
                    error: 0,
                    refunded: Some(refunded),
                },
                None
            ),
            vec![
                (false, "You have received a refund.".to_string()),
                (false, "1 Gold, 23 Silver, 45 Copper".to_string()),
                (false, "10 Honor Points".to_string()),
            ],
            "no template store: the item line drops, as the reference skips an unknown template"
        );
    }

    /// The five battlefield-manager packets post the reference's signals with its arguments
    /// (`BattlefieldInfo.cpp:1084-1277`), once per packet.
    #[test]
    fn battlefield_manager_signals_carry_the_reference_arguments() {
        use crate::wrath::WrathBattlefieldMgrEvent;

        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                ORDER = ""
                local listener = CreateFrame("Frame", "WrathBattlefieldMgrTest")
                listener:SetScript("OnEvent", function(_, event, a, b, c, d, e)
                    ORDER = ORDER .. event .. ":" .. tostring(a) .. "," .. tostring(b)
                        .. "," .. tostring(c) .. "," .. tostring(d) .. "," .. tostring(e) .. ";"
                end)
                for _, e in ipairs({"BATTLEFIELD_MGR_ENTRY_INVITE", "BATTLEFIELD_MGR_ENTERED",
                    "BATTLEFIELD_MGR_QUEUE_INVITE", "BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE",
                    "BATTLEFIELD_MGR_EJECTED", "BATTLEFIELD_MGR_EJECT_PENDING",
                    "BATTLEFIELD_MGR_STATE_CHANGE"}) do
                    listener:RegisterEvent(e)
                end
                "#,
            )
            .unwrap();

        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        let mut app = test_app(world, script);
        let send = |app: &mut App, event: WrathBattlefieldMgrEvent| {
            let mut world = app.world_mut().resource_mut::<WrathWorldView>();
            world.battlefield_mgr = Some(event);
            world.battlefield_mgr_serial += 1;
            drop(world);
            app.update();
        };
        send(
            &mut app,
            WrathBattlefieldMgrEvent::EntryInvite {
                battle_id: 1,
                zone_id: 4197,
                accept_by: 7,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::Entered {
                battle_id: 1,
                invited: true,
                on_offense: false,
                clear_afk: false,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::QueueInvite {
                battle_id: 1,
                warmup: true,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::QueueResponse {
                battle_id: 1,
                zone_id: 0,
                accepted: true,
                warmup: true,
                logging_in: false,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::Ejected {
                battle_id: 1,
                reason: 8,
                battle_status: 2,
                relocated: true,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::EjectPending {
                battle_id: 1,
                remove: true,
            },
        );
        send(
            &mut app,
            WrathBattlefieldMgrEvent::StateChange {
                old_state: 1,
                new_state: 2,
            },
        );
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(
            script.eval::<String>("return ORDER").unwrap(),
            concat!(
                "BATTLEFIELD_MGR_ENTRY_INVITE:1,nil,nil,nil,nil;",
                "BATTLEFIELD_MGR_ENTERED:1,true,false,nil,nil;",
                "BATTLEFIELD_MGR_QUEUE_INVITE:1,true,nil,nil,nil;",
                "BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE:1,true,true,false,false;",
                "BATTLEFIELD_MGR_EJECTED:1,true,true,true,false;",
                "BATTLEFIELD_MGR_EJECT_PENDING:1,true,nil,nil,nil;",
                "BATTLEFIELD_MGR_STATE_CHANGE:1,2,nil,nil,nil;"
            )
        );

        // An unchanged serial posts nothing.
        let before = script.eval::<String>("return ORDER").unwrap();
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(script.eval::<String>("return ORDER").unwrap(), before);
    }

    /// A packet that lands before the UI is in world waits; the first in-world frame signals it.
    #[test]
    fn completion_rewards_wait_for_the_world() {
        let mut world = WrathWorldView::default();
        world.player_guid = 0x11;
        world.lfg_player_reward = Some(reward(0x0100_00F1, 111));
        world.lfg_reward_serial = 1;

        let mut app = test_app(world, script());
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(script.eval::<i64>("return SEEN").unwrap(), 0);
        }

        let mut world = app.world_mut().resource_mut::<WrathWorldView>();
        world.phase = Some(Phase::InWorld);
        drop(world);
        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return SEEN").unwrap(), 1);
        assert_eq!(script.eval::<i64>("return MONEY[1]").unwrap(), 111);
    }

    fn calendar_script() -> UiScript {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                ORDER = ""
                local listener = CreateFrame("Frame", "WrathCalendarTest")
                listener:SetScript("OnEvent", function(_, event)
                    ORDER = ORDER .. event .. ";"
                end)
                for _, e in ipairs({"CALENDAR_OPEN_EVENT", "CALENDAR_NEW_EVENT",
                    "CALENDAR_UPDATE_EVENT_LIST", "CALENDAR_UPDATE_INVITE_LIST",
                    "CALENDAR_UPDATE_PENDING_INVITES", "CALENDAR_UPDATE_EVENT",
                    "CALENDAR_CLOSE_EVENT"}) do
                    listener:RegisterEvent(e)
                end
                "#,
            )
            .unwrap();
        script
    }

    /// Every queued calendar message changes the VM's calendar and signals its stock events once;
    /// an unchanged notice serial signals nothing.
    #[test]
    fn calendar_detail_projects_and_signals_once_per_notice() {
        use crate::wrath::{WrathCalendarNotice, WrathCalendarUpdate};
        use benilla_protocol_wrath::gameplay::calendar::{
            CalendarEventRemovedAlert, CalendarSendEvent,
        };

        let detail = |send_type: u8| CalendarSendEvent {
            send_type,
            creator: 0x202,
            event_id: 5,
            title: "Onyxia".into(),
            description: "Bring cloaks".into(),
            event_type: 1,
            repeat: 0,
            max_invites: 40,
            dungeon_id: -1,
            flags: 0x1,
            time: 0x1AA1_6B9E,
            zone_time: 0x1AA1_6B9E,
            guild_id: 0,
            invitees: Vec::new(),
        };
        let mut world = WrathWorldView::default();
        world.phase = Some(Phase::InWorld);
        world.player_guid = 0x11;
        world.session_epoch = 4;
        world.world_generation = 5;
        world.calendar_detail.pending = Some(3);
        world
            .calendar_detail
            .notices
            .push_back(WrathCalendarNotice {
                update: WrathCalendarUpdate::Event(Box::new(detail(0))),
                serial: 1,
            });
        world
            .calendar_detail
            .notices
            .push_back(WrathCalendarNotice {
                update: WrathCalendarUpdate::RemovedAlert(CalendarEventRemovedAlert {
                    unknown: 1,
                    event_id: 5,
                    time: 0,
                }),
                serial: 2,
            });
        world.calendar_detail.notice_serial = 2;

        let mut app = test_app(world, calendar_script());
        app.update();
        {
            let script = app.world().non_send_resource::<UiScript>();
            assert_eq!(
                script.eval::<String>("return ORDER").unwrap(),
                "CALENDAR_OPEN_EVENT;CALENDAR_CLOSE_EVENT;"
            );
            assert!(
                script
                    .eval::<bool>("return CalendarGetEventInfo() == nil")
                    .unwrap(),
                "the deleted event is closed"
            );
            assert_eq!(
                script
                    .eval::<i64>("return CalendarGetNumPendingInvites()")
                    .unwrap(),
                3
            );
        }

        app.update();
        let script = app.world().non_send_resource::<UiScript>();
        assert_eq!(
            script.eval::<String>("return ORDER").unwrap(),
            "CALENDAR_OPEN_EVENT;CALENDAR_CLOSE_EVENT;",
            "an unchanged notice serial signals nothing"
        );
    }
}
