//! Project live 3.3.5a Threat / Aggro tables from [`WrathWorldView`] into the Wrath UI VM,
//! firing `UNIT_THREAT_LIST_UPDATE` (for unit tokens naming the affected mob) and
//! `UNIT_THREAT_SITUATION_UPDATE` (for `"player"` and affected group members).

use std::collections::HashMap;

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{ScriptValue, UiTarget, WrathMobThreatView};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(mut vm: VmWith<(Option<Res<'static, WrathWorldView>>,)>) {
    vm.turn(|script, (world,)| {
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

        let threat = &world.threat;
        if threat.revision == 0 {
            return;
        }

        let mobs: HashMap<u64, WrathMobThreatView> = threat
            .mobs
            .iter()
            .map(|(&mob_guid, rec)| {
                (
                    mob_guid,
                    WrathMobThreatView {
                        highest_target_guid: rec.highest_target_guid,
                        entries: rec.entries.iter().map(|(&g, &t)| (g, t)).collect(),
                    },
                )
            })
            .collect();

        if !script.set_wrath_threat_state(mobs, threat.revision) {
            return;
        }

        let guids = script.unit_guids_view();
        if threat.last_updated_mob != 0 {
            for token in guids.tokens_of(threat.last_updated_mob) {
                script.fire_event("UNIT_THREAT_LIST_UPDATE", vec![ScriptValue::Str(token)]);
            }
        }
        script.fire_event(
            "UNIT_THREAT_SITUATION_UPDATE",
            vec![ScriptValue::Str("player".into())],
        );
        if let Some(rec) = threat.mobs.get(&threat.last_updated_mob) {
            for &target_guid in rec.entries.keys() {
                if target_guid == world.player_guid {
                    continue;
                }
                for token in guids.tokens_of(target_guid) {
                    script.fire_event(
                        "UNIT_THREAT_SITUATION_UPDATE",
                        vec![ScriptValue::Str(token)],
                    );
                }
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::threat::{
        HighestThreatUpdate, ThreatClear, ThreatEntry, ThreatRemove,
    };
    use benilla_ui::script::{UiScript, UnitGuids};
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn wrath_threat_feed_projects_tables_and_fires_threat_events() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let tank = 0x101u64;
        let dps = 0x202u64;
        let mob = 0xF130_0042u64;
        script.set_unit_guids(&UnitGuids {
            player: tank,
            target: mob,
            wrath: true,
            party: [dps, 0, 0, 0],
            ..UnitGuids::default()
        });
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("UNIT_THREAT_LIST_UPDATE")
                f:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE")
                f:SetScript("OnEvent", function(_, ev, unit)
                    events[#events + 1] = ev .. ":" .. tostring(unit)
                end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);

        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid: tank,
            ..WrathWorldView::default()
        };
        view.threat.apply_highest_update(HighestThreatUpdate {
            unit_guid: mob,
            highest_target_guid: tank,
            entries: vec![
                ThreatEntry {
                    target_guid: tank,
                    threat: 10_000,
                },
                ThreatEntry {
                    target_guid: dps,
                    threat: 11_000,
                },
            ],
        });
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        {
            let script = world.non_send_resource::<UiScript>();
            // Tank is insecurely tanking (status 2); party1 is over-tank threat (status 1).
            assert_eq!(
                script
                    .eval::<i64>("return UnitThreatSituation('player', 'target')")
                    .unwrap(),
                2
            );
            assert_eq!(
                script
                    .eval::<i64>("return UnitThreatSituation('party1', 'target')")
                    .unwrap(),
                1
            );
            let fired: String = script.eval("return table.concat(events, ',')").unwrap();
            assert!(fired.contains("UNIT_THREAT_LIST_UPDATE:target"));
            assert!(fired.contains("UNIT_THREAT_SITUATION_UPDATE:player"));
            assert!(fired.contains("UNIT_THREAT_SITUATION_UPDATE:party1"));
        }

        // Removing party1 promotes tank to securely tanking (status 3).
        world
            .resource_mut::<WrathWorldView>()
            .threat
            .apply_remove(ThreatRemove {
                unit_guid: mob,
                target_guid: dps,
            });
        world.run_system_once(feed).unwrap();
        assert_eq!(
            world
                .non_send_resource::<UiScript>()
                .eval::<i64>("return UnitThreatSituation('player', 'target')")
                .unwrap(),
            3
        );

        // Clearing mob threat clears UnitThreatSituation to nil.
        world
            .resource_mut::<WrathWorldView>()
            .threat
            .apply_clear(ThreatClear { unit_guid: mob });
        world.run_system_once(feed).unwrap();
        assert!(world
            .non_send_resource::<UiScript>()
            .eval::<bool>("return UnitThreatSituation('player', 'target') == nil")
            .unwrap());
    }
}
