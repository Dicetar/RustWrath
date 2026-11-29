//! Project the scoped Wrath rune/calendar view into the Wrath VM's model. The view is the only
//! owner of the decoded wire facts; this feed copies them into the VM once per frame and drains
//! `OpenCalendar()` into the shared command tap. Nothing here predicts a rune or invents a date.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{ScriptValue, UiTarget, WrathTotemSlot};
use bevy::prelude::*;

use crate::net::{ClientCommand, NetCommands};
use crate::script_calls::VmWith;
use crate::ui_action::Spells;
use crate::ui_script::UiClock;
use crate::wrath::{WrathVehicleSeats, WrathWorldView};

#[allow(clippy::type_complexity)]
pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, UiClock>>,
        Option<Res<'static, NetCommands>>,
        Option<Res<'static, WrathVehicleSeats>>,
        Option<Res<'static, Spells>>,
    )>,
) {
    vm.turn(|script, (world, clock, net, seats, spells)| {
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
        let completion_reward = world.lfg_player_reward.as_ref().map(|r| {
            benilla_ui::script::WrathLfgCompletionReward {
                random_slot: r.random_slot,
                actual_slot: r.actual_slot,
                first: r.first,
                strangers: r.strangers,
                base_money: r.base_money,
                base_xp: r.base_xp,
                variable_money: r.variable_money,
                variable_xp: r.variable_xp,
                items: r
                    .items
                    .iter()
                    .map(|i| benilla_ui::script::WrathLfgRewardItem {
                        item_id: i.item_id,
                        display_id: i.display_id,
                        quantity: i.quantity,
                    })
                    .collect(),
            }
        });
        script.set_wrath_lfg_completion_reward(completion_reward);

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
                _ => {}
            }
        }
    });
}
