//! `UNIT_THREAT_SITUATION_UPDATE` and `UNIT_THREAT_LIST_UPDATE` off the threat owner
//! ([`crate::wrath_threat::WrathThreat`]). The client queues each `(guid, event)` once per frame
//! (`Script_SendUniqueSignal`, `ScriptEvents.cpp:209`) and fires it with the guid's unit tokens;
//! here the owner stamps every signal from one counter, and this feed fires the signals raised
//! since the counter it last read, in order, once for each unit token naming the guid now.

use benilla_ui::script::{ScriptValue, UiTarget};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;
use crate::wrath_threat::ThreatSignal;

pub(crate) fn feed(
    mut vm: VmWith<Option<Res<'static, WrathWorldView>>>,
    mut seen: Local<Option<u64>>,
) {
    vm.feed(|script, world, fires| {
        let Some(script) = script.filter(|script| script.target() == UiTarget::Wrath335) else {
            return;
        };
        let Some(world) = world else {
            return;
        };
        let threat = &world.threat;
        let now = threat.counter();
        // The first read fires nothing older than itself.
        let since = seen.replace(now).unwrap_or(now);
        if since == now {
            return;
        }
        for (guid, signal) in threat.signals_since(since) {
            let event = match signal {
                ThreatSignal::Situation => "UNIT_THREAT_SITUATION_UPDATE",
                ThreatSignal::List => "UNIT_THREAT_LIST_UPDATE",
            };
            for token in script.unit_tokens_of(guid) {
                fires.post(event, vec![ScriptValue::Str(token)]);
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::threat::{ThreatEntry, ThreatList};
    use benilla_protocol_wrath::session::Phase;
    use benilla_ui::script::{UiScript, UnitGuids};

    #[test]
    fn a_threat_update_fires_both_events_for_the_held_tokens_once() {
        let tank = 0x101u64;
        let mob = 0xF130_0000_0000_0042u64;
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_unit_guids(&UnitGuids {
            player: tank,
            target: mob,
            wrath: true,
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
        // Field by field: the view has a private field, so no struct-update syntax here.
        let mut view = WrathWorldView::default();
        view.phase = Some(Phase::InWorld);
        view.player_guid = tank;
        world.insert_resource(view);
        // A registered system keeps its counter memo between runs, as the scheduled one does.
        let feed = world.register_system(feed);
        // The first pass reads the counter and fires nothing.
        world.run_system(feed).unwrap();

        world
            .resource_mut::<WrathWorldView>()
            .threat
            .apply_update(&ThreatList {
                unit: mob,
                new_top: Some(tank),
                entries: vec![ThreatEntry {
                    victim: tank,
                    threat: 10_000,
                }],
            });
        world.run_system(feed).unwrap();
        // A pass with no new signal fires nothing again.
        world.run_system(feed).unwrap();

        let script = world.non_send_resource::<UiScript>();
        let fired: String = script.eval("return table.concat(events, ',')").unwrap();
        assert_eq!(
            fired,
            "UNIT_THREAT_SITUATION_UPDATE:player,UNIT_THREAT_LIST_UPDATE:target"
        );
    }
}
