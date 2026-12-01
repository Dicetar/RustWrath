//! Project live 3.3.5a World PvP / Battlefield Manager (Wintergrasp) and Barber Shop state from
//! [`WrathWorldView`] into the Wrath UI VM, firing `BATTLEFIELD_MGR_*` and `BARBER_SHOP_*` events.
//!
//! Outbound commands (`BattlefieldMgr*`, `AlterAppearance`, `SocketGems`) are drained exclusively
//! by `wrath_rune_calendar_feed`.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{ScriptValue, UiTarget, WrathBattlefieldMgrUiState};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::{WrathBattlefieldMgrEventKind, WrathWorldView};

pub(crate) fn feed(mut vm: VmWith<Option<Res<'static, WrathWorldView>>>) {
    vm.turn(|script, world| {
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

        let bf = &world.battlefield_mgr;
        if bf.revision != 0 {
            let map_name = match bf.zone_id {
                4197 => "Wintergrasp".to_owned(),
                0 => String::new(),
                other => format!("Zone {other}"),
            };
            let ui_state = WrathBattlefieldMgrUiState {
                battle_id: bf.battle_id,
                zone_id: bf.zone_id,
                map_name: map_name.clone(),
                status: bf.status.clone(),
                warmup: bf.warmup,
                in_battle: bf.in_battle,
                accept_time: bf.accept_time,
                eject_pending: bf.eject_pending,
                state: bf.state,
                wintergrasp_wait_time: bf.wintergrasp_wait_time,
                can_queue_wintergrasp: bf.can_queue_wintergrasp,
                revision: bf.revision,
            };
            if script.set_wrath_battlefield_mgr_state(ui_state) {
                match bf.last_event {
                    Some(WrathBattlefieldMgrEventKind::EntryInvite) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_ENTRY_INVITE",
                            vec![
                                ScriptValue::Int(i64::from(bf.battle_id)),
                                ScriptValue::Str(map_name),
                                ScriptValue::Int(i64::from(bf.accept_time)),
                            ],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::Entered) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_ENTERED",
                            vec![ScriptValue::Int(i64::from(bf.battle_id))],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::QueueInvite) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_QUEUE_INVITE",
                            vec![
                                ScriptValue::Int(i64::from(bf.battle_id)),
                                ScriptValue::Str(map_name),
                            ],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::QueueRequestResponse { accepted }) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE",
                            vec![
                                ScriptValue::Int(i64::from(bf.battle_id)),
                                ScriptValue::Str(map_name),
                                ScriptValue::Bool(accepted),
                            ],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::EjectPending { remove }) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_EJECT_PENDING",
                            vec![
                                ScriptValue::Int(i64::from(bf.battle_id)),
                                ScriptValue::Bool(remove),
                            ],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::Ejected) => {
                        script.fire_event(
                            "BATTLEFIELD_MGR_EJECTED",
                            vec![
                                ScriptValue::Int(i64::from(bf.battle_id)),
                                ScriptValue::Str(map_name),
                            ],
                        );
                    }
                    Some(WrathBattlefieldMgrEventKind::StateChange) => {
                        script.fire_event("BATTLEFIELD_MGR_STATE_CHANGE", Vec::new());
                    }
                    None => {}
                }
            }
        }

        let barber = &world.barber_shop;
        if barber.open_revision != 0 || barber.result_revision != 0 {
            let events = script.set_wrath_barber_shop_state(
                barber.open,
                barber.can_alter_skin,
                barber.last_result,
                barber.open_revision,
                barber.result_revision,
            );
            for ev in events {
                script.fire_event(ev, Vec::new());
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::world_pvp_barber::{
        BattlefieldMgrEntryInvite, BattlefieldMgrQueueRequestResponse,
    };
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn world_pvp_and_barber_feed_projects_state_and_fires_events() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE")
                f:RegisterEvent("BATTLEFIELD_MGR_ENTRY_INVITE")
                f:RegisterEvent("BARBER_SHOP_OPEN")
                f:RegisterEvent("BARBER_SHOP_SUCCESS")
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
        view.battlefield_mgr
            .apply_queue_response(BattlefieldMgrQueueRequestResponse {
                battle_id: 1,
                zone_id: 4197,
                accepted: true,
                logging_in: false,
                warmup: true,
            });
        view.barber_shop.apply_open();
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        {
            let script = world.non_send_resource::<UiScript>();
            let (status, map, qid): (String, Option<String>, Option<i64>) =
                script.eval("return GetWorldPVPQueueStatus(1)").unwrap();
            assert_eq!(status, "queued");
            assert_eq!(map.as_deref(), Some("Wintergrasp"));
            assert_eq!(qid, Some(1));
        }

        {
            let mut view = world.resource_mut::<WrathWorldView>();
            view.battlefield_mgr
                .apply_entry_invite(BattlefieldMgrEntryInvite {
                    battle_id: 1,
                    zone_id: 4197,
                    accept_time: 120,
                });
            view.barber_shop.apply_result(0);
        }
        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        assert_eq!(script.eval::<i64>("return #events").unwrap(), 4);
    }
}
