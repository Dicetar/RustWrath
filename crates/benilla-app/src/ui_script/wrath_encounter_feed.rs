//! Fires the stock encounter-frame event from the live 12340 boss-unit list.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::UiTarget;
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;

pub(crate) fn feed(
    mut vm: VmWith<Option<Res<'static, WrathWorldView>>>,
    mut seen: Local<Option<(u64, u64, u64)>>,
) {
    vm.feed(|script, world, fires| {
        let Some(script) = script.filter(|script| script.target() == UiTarget::Wrath335) else {
            return;
        };
        let Some(world) = world else {
            *seen = None;
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            *seen = None;
            return;
        }

        let revision = (
            world.session_epoch,
            world.world_generation,
            world.encounter_revision,
        );
        if world.encounter_revision == 0 || seen == &Some(revision) {
            return;
        }
        *seen = Some(revision);
        fires.post("INSTANCE_ENCOUNTER_ENGAGE_UNIT", Vec::new());
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::instance::EncounterFrameUpdate;
    use benilla_protocol_wrath::session::Phase;
    use benilla_ui::script::UiScript;

    #[test]
    fn encounter_event_fires_once_per_revision() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = 0
                local f = CreateFrame("Frame")
                f:RegisterEvent("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
                f:SetScript("OnEvent", function() events = events + 1 end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        let mut view = WrathWorldView::default();
        view.phase = Some(Phase::InWorld);
        view.player_guid = 1;
        view.session_epoch = 2;
        view.world_generation = 3;
        view.apply_encounter_frame(&EncounterFrameUpdate::Engage {
            unit: 0xF130_0000_0000_0001,
            priority: 1,
        });
        world.insert_resource(view);

        let feed = world.register_system(feed);
        world.run_system(feed).unwrap();
        world.run_system(feed).unwrap();
        assert_eq!(
            world
                .non_send_resource::<UiScript>()
                .eval::<i64>("return events")
                .unwrap(),
            1
        );

        world
            .resource_mut::<WrathWorldView>()
            .apply_encounter_frame(&EncounterFrameUpdate::RefreshFrames);
        world.run_system(feed).unwrap();
        assert_eq!(
            world
                .non_send_resource::<UiScript>()
                .eval::<i64>("return events")
                .unwrap(),
            2
        );
    }
}
