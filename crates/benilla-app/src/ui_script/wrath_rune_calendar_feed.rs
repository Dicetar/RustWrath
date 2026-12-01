//! Project the scoped Wrath rune/calendar view into the Wrath VM's model. The view is the only
//! owner of the decoded wire facts; this feed copies them into the VM once per frame and drains
//! `OpenCalendar()` into the shared command tap. Nothing here predicts a rune or invents a date.

use benilla_protocol_wrath::gameplay::wrath_systems::LfgPlayerReward;
use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    ScriptValue, UiTarget, WrathLfgCompletionReward, WrathLfgRewardItem, WrathTotemSlot,
};
use bevy::prelude::*;

use crate::net::{ClientCommand, NetCommands};
use crate::script_calls::VmWith;
use crate::ui_action::Spells;
use crate::ui_script::UiClock;
use crate::wrath::{WrathVehicleSeats, WrathWorldView, WRATH_LFG_EVENT_CAPACITY};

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

#[allow(clippy::type_complexity)]
pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, UiClock>>,
        Option<Res<'static, NetCommands>>,
        Option<Res<'static, WrathVehicleSeats>>,
        Option<Res<'static, Spells>>,
    )>,
    mut reward_delivered: Local<ScopedSerial>,
    mut lock_info_delivered: Local<ScopedSerial>,
) {
    vm.feed(|script, (world, clock, net, seats, spells), fires| {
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
                // `CountPendingInvites` (`Calendar.cpp:293-303`) counts rows whose inviter is
                // set; the ignore-list half has no owner in this projection.
                let pending = calendar
                    .invites
                    .iter()
                    .filter(|invite| invite.inviter != 0)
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

        let (joined, queued, lfg_joined, no_partial_clear, achievements, queued_dungeons, comment) =
            if let Some(party) = &world.lfg_update_party {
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
        let party_lock = world.lfg_party_lock.as_ref().map_or_else(Vec::new, |rows| {
            rows.iter()
                .map(|m| benilla_ui::script::WrathLfgPartyLock {
                    guid: m.guid,
                    locks: m.locks.clone(),
                })
                .collect()
        });
        script.set_wrath_lfg_party_lock(party_lock);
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
        // One stock signal per `SMSG_LFG_PLAYER_REWARD` packet. The signals run after this turn,
        // so a burst reads the latest row; the serial still preserves one signal per packet.
        let scope = (world.session_epoch, world.world_generation);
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

        let role_check_view = world.lfg_role_check.as_ref().map(|rc| {
            benilla_ui::script::WrathLfgRoleCheckState {
                state: rc.state,
                is_beginning: rc.is_beginning,
                dungeons: rc.dungeons.clone(),
                members: rc
                    .members
                    .iter()
                    .map(|m| benilla_ui::script::WrathLfgRoleCheckMemberState {
                        guid: m.guid,
                        name: format!("0x{:X}", m.guid),
                        roles_selected: m.roles_selected,
                        roles: m.roles,
                        level: m.level,
                    })
                    .collect(),
                revision: world.lfg_role_check_revision,
            }
        });
        if script.set_wrath_lfg_role_check(role_check_view) {
            fires.post("LFG_ROLE_CHECK_UPDATE", Vec::new());
            if let Some(rc) = world.lfg_role_check.as_ref() {
                if rc.state == 2 || rc.state == 3 {
                    fires.post("LFG_ROLE_CHECK_SHOW", Vec::new());
                } else {
                    fires.post("LFG_ROLE_CHECK_HIDE", Vec::new());
                }
            }
        }

        let boot_view = world.lfg_boot_proposal.as_ref().map(|b| {
            benilla_ui::script::WrathLfgBootProposalState {
                in_progress: b.in_progress,
                did_vote: b.did_vote,
                my_vote: b.my_vote,
                victim_guid: b.victim_guid,
                victim_name: format!("0x{:X}", b.victim_guid),
                total_votes: b.total_Votes,
                boot_votes: b.boot_votes,
                time_left: b.time_left,
                votes_needed: b.votes_needed,
                reason: b.reason.clone(),
                revision: world.lfg_boot_proposal_revision,
            }
        });
        if script.set_wrath_lfg_boot_proposal(boot_view) {
            fires.post("LFG_BOOT_PROPOSAL_UPDATE", Vec::new());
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
                C::LfgSetBootVote {
                    agree,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgSetBootVote {
                        agree,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgTeleport {
                    teleport_out,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgTeleport {
                        teleport_out,
                        session_epoch,
                        world_generation,
                    });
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
                C::ArenaTeamInvite {
                    team_id,
                    player_name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamInvite {
                        team_id,
                        player_name,
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamAccept {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamAccept {
                        session_epoch,
                        world_generation,
                    });
                }
                C::ArenaTeamDecline {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamDecline {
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
                C::ArenaTeamRemove {
                    team_id,
                    player_name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamRemove {
                        team_id,
                        player_name,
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
                C::ArenaTeamLeader {
                    team_id,
                    player_name,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ArenaTeamLeader {
                        team_id,
                        player_name,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankQueryTab {
                    banker_guid,
                    tab_id,
                    full_update,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankQueryTab {
                        banker_guid,
                        tab_id,
                        full_update,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankBuyTab {
                    banker_guid,
                    tab_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankBuyTab {
                        banker_guid,
                        tab_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankUpdateTab {
                    banker_guid,
                    tab_id,
                    name,
                    icon,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankUpdateTab {
                        banker_guid,
                        tab_id,
                        name,
                        icon,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankDepositMoney {
                    banker_guid,
                    money,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankDepositMoney {
                        banker_guid,
                        money,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankWithdrawMoney {
                    banker_guid,
                    money,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankWithdrawMoney {
                        banker_guid,
                        money,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankSwapItemsBank {
                    banker_guid,
                    dest_tab,
                    dest_slot,
                    src_tab,
                    src_slot,
                    splited_amount,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankSwapItemsBank {
                        banker_guid,
                        dest_tab,
                        dest_slot,
                        src_tab,
                        src_slot,
                        splited_amount,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankAutoStore {
                    banker_guid,
                    tab_id,
                    slot_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankAutoStore {
                        banker_guid,
                        tab_id,
                        slot_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankLogQuery {
                    tab_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankLogQuery {
                        tab_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankQueryText {
                    tab_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankQueryText {
                        tab_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::GuildBankSetText {
                    tab_id,
                    text,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::GuildBankSetText {
                        tab_id,
                        text,
                        session_epoch,
                        world_generation,
                    });
                }
                C::QueryGuildEventLog {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::QueryGuildEventLog {
                        session_epoch,
                        world_generation,
                    });
                }
                C::BattlefieldMgrEntryInviteResponse {
                    battle_id,
                    accepted,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::BattlefieldMgrEntryInviteResponse {
                        battle_id,
                        accepted,
                        session_epoch,
                        world_generation,
                    });
                }
                C::BattlefieldMgrQueueInviteResponse {
                    battle_id,
                    accepted,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::BattlefieldMgrQueueInviteResponse {
                        battle_id,
                        accepted,
                        session_epoch,
                        world_generation,
                    });
                }
                C::BattlefieldMgrQueueRequest {
                    battle_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::BattlefieldMgrQueueRequest {
                        battle_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::BattlefieldMgrExitRequest {
                    battle_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::BattlefieldMgrExitRequest {
                        battle_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::AlterAppearance {
                    hair_style,
                    hair_color,
                    facial_style,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::AlterAppearance {
                        hair_style,
                        hair_color,
                        facial_style,
                        session_epoch,
                        world_generation,
                    });
                }
                C::SocketGems {
                    item_guid,
                    gem_guids,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::SocketGems {
                        item_guid,
                        gem_guids,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarGetEvent {
                    event_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarGetEvent {
                        event_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarAddEvent {
                    title,
                    description,
                    event_type,
                    repeatable,
                    max_size,
                    dungeon_id,
                    event_time,
                    lockout_time,
                    flags,
                    invites,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarAddEvent {
                        title,
                        description,
                        event_type,
                        repeatable,
                        max_size,
                        dungeon_id,
                        event_time,
                        lockout_time,
                        flags,
                        invites,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarUpdateEvent {
                    event_id,
                    invite_id,
                    title,
                    description,
                    event_type,
                    repeatable,
                    max_size,
                    dungeon_id,
                    event_time,
                    lockout_time,
                    flags,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarUpdateEvent {
                        event_id,
                        invite_id,
                        title,
                        description,
                        event_type,
                        repeatable,
                        max_size,
                        dungeon_id,
                        event_time,
                        lockout_time,
                        flags,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarRemoveEvent {
                    event_id,
                    invite_id,
                    flags,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarRemoveEvent {
                        event_id,
                        invite_id,
                        flags,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarCopyEvent {
                    event_id,
                    invite_id,
                    new_time,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarCopyEvent {
                        event_id,
                        invite_id,
                        new_time,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventInvite {
                    event_id,
                    invite_id,
                    name,
                    is_pre_invite,
                    is_guild_event,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventInvite {
                        event_id,
                        invite_id,
                        name,
                        is_pre_invite,
                        is_guild_event,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventRsvp {
                    event_id,
                    invite_id,
                    status,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventRsvp {
                        event_id,
                        invite_id,
                        status,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventRemoveInvite {
                    invitee_guid,
                    target_invite_id,
                    own_invite_id,
                    event_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventRemoveInvite {
                        invitee_guid,
                        target_invite_id,
                        own_invite_id,
                        event_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventStatus {
                    invitee_guid,
                    event_id,
                    invite_id,
                    own_invite_id,
                    status,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventStatus {
                        invitee_guid,
                        event_id,
                        invite_id,
                        own_invite_id,
                        status,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventModeratorStatus {
                    invitee_guid,
                    event_id,
                    invite_id,
                    own_invite_id,
                    rank,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventModeratorStatus {
                        invitee_guid,
                        event_id,
                        invite_id,
                        own_invite_id,
                        rank,
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarGetNumPending {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarGetNumPending {
                        session_epoch,
                        world_generation,
                    });
                }
                C::CalendarEventSignUp {
                    event_id,
                    tentative,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::CalendarEventSignUp {
                        event_id,
                        tentative,
                        session_epoch,
                        world_generation,
                    });
                }
                C::RespondInstanceLock {
                    accept,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::RespondInstanceLock {
                        accept,
                        session_epoch,
                        world_generation,
                    });
                }
                C::RemoveGlyph {
                    glyph_slot,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::RemoveGlyph {
                        glyph_slot,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgLfrJoin {
                    dungeon_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgLfrJoin {
                        dungeon_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::LfgLfrLeave {
                    dungeon_id,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::LfgLfrLeave {
                        dungeon_id,
                        session_epoch,
                        world_generation,
                    });
                }
                C::HearthAndResurrect {
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::HearthAndResurrect {
                        session_epoch,
                        world_generation,
                    });
                }
                C::ItemRefundInfo {
                    item_guid,
                    session_epoch,
                    world_generation,
                } if session_epoch == world.session_epoch
                    && world_generation == world.world_generation =>
                {
                    let _ = net.0.send(ClientCommand::ItemRefundInfo {
                        item_guid,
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
}
