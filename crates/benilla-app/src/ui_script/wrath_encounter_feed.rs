//! Project live 3.3.5a Boss Encounter unit-frame state (`SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT`
//! `0x214`), Instance Lockout warnings (`SMSG_INSTANCE_LOCK_WARNING_QUERY` `0x147`), and
//! Server-First Achievement broadcasts (`SMSG_SERVER_FIRST_ACHIEVEMENT` `0x498`) from
//! [`WrathWorldView`] into the Wrath UI VM.
//!
//! Outbound `WrathScopedCommand::RespondInstanceLock` and `WrathScopedCommand::RemoveGlyph`
//! commands are drained by `wrath_rune_calendar_feed` so a single feed owns the VM's scoped
//! command queue.

use benilla_protocol_wrath::session::Phase;
use benilla_ui::script::{
    ScriptValue, UiTarget, WrathEncounterObjectiveView, WrathInstanceLockView,
};
use bevy::prelude::*;

use crate::script_calls::VmWith;
use crate::ui_script::UiClock;
use crate::wrath::WrathWorldView;

#[derive(Default)]
pub(crate) struct EncounterFeedMemo {
    scope: (u64, u64),
    server_first_revision: u64,
    server_first_delivered: usize,
}

pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, UiClock>>,
    )>,
    mut memo: Local<EncounterFeedMemo>,
) {
    vm.turn(|script, (world, clock)| {
        let Some(script) = script else {
            return;
        };
        if script.target() != UiTarget::Wrath335 {
            *memo = EncounterFeedMemo::default();
            return;
        }
        let Some(world) = world.as_deref() else {
            *memo = EncounterFeedMemo::default();
            return;
        };
        if world.phase != Some(Phase::InWorld) || world.player_guid == 0 {
            *memo = EncounterFeedMemo::default();
            return;
        }

        let scope = (world.session_epoch, world.world_generation);
        if memo.scope != scope {
            *memo = EncounterFeedMemo {
                scope,
                server_first_revision: 0,
                server_first_delivered: 0,
            };
        }

        let ui_now = clock.as_deref().map_or(0.0, |c| c.ui_now);
        let enc = &world.encounter;

        if enc.revision != 0 {
            let objectives: Vec<WrathEncounterObjectiveView> = enc
                .objectives
                .iter()
                .map(|&(objective_id, value)| WrathEncounterObjectiveView {
                    objective_id,
                    value,
                })
                .collect();
            if script.set_wrath_encounter_state(
                enc.boss_guids,
                objectives,
                enc.active_timers.clone(),
                enc.revision,
            ) {
                script.fire_event("INSTANCE_ENCOUNTER_ENGAGE_UNIT", Vec::new());
            }
        }

        let lock = &enc.instance_lock;
        if lock.revision != 0 {
            let anchor = if lock.received_at > 0.0 {
                lock.received_at
            } else {
                ui_now
            };
            let expires_at = anchor + f64::from(lock.time_ms) / 1000.0;
            let view = WrathInstanceLockView {
                active: lock.active,
                expires_at,
                completed_encounter_mask: lock.completed_encounter_mask,
                locked: lock.locked,
                revision: lock.revision,
            };
            match script.set_wrath_instance_lock(view) {
                Some(true) => {
                    script.fire_event("INSTANCE_LOCK_START", Vec::new());
                }
                Some(false) => {
                    script.fire_event("INSTANCE_LOCK_STOP", Vec::new());
                }
                None => {}
            }
        }

        if enc.server_first_revision != memo.server_first_revision {
            let start = if enc.server_first_achievements.len() >= memo.server_first_delivered {
                memo.server_first_delivered
            } else {
                0
            };
            for ach in &enc.server_first_achievements[start..] {
                let text = if ach.link_flags != 0 {
                    format!(
                        "|cffffff00[{}]|r has earned the achievement |cffffff00|Hachievement:{}:{:X}:1:0:0:-1:0:0:0:0|h[Achievement #{}]|h|r!",
                        ach.player_name, ach.achievement_id, ach.player_guid, ach.achievement_id
                    )
                } else {
                    format!(
                        "{} has earned the server-first achievement #{}!",
                        ach.player_name, ach.achievement_id
                    )
                };
                script.fire_event(
                    "CHAT_MSG_ACHIEVEMENT",
                    vec![
                        ScriptValue::Str(text),
                        ScriptValue::Str(ach.player_name.clone()),
                        ScriptValue::Str(String::new()),
                        ScriptValue::Str(String::new()),
                        ScriptValue::Str(ach.player_name.clone()),
                        ScriptValue::Str(String::new()),
                        ScriptValue::Int(0),
                        ScriptValue::Int(0),
                        ScriptValue::Str(String::new()),
                        ScriptValue::Int(0),
                        ScriptValue::Int(0),
                        ScriptValue::Str(format!("0x{:016X}", ach.player_guid)),
                    ],
                );
            }
            memo.server_first_revision = enc.server_first_revision;
            memo.server_first_delivered = enc.server_first_achievements.len();
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_protocol_wrath::gameplay::instance_encounter::{
        EncounterFrameUpdate, InstanceLockWarningQuery, ServerFirstAchievement,
    };
    use benilla_ui::script::UiScript;
    use bevy::ecs::system::RunSystemOnce;

    #[test]
    fn wrath_encounter_feed_projects_bosses_lockout_and_server_first() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
                events = {}
                local f = CreateFrame("Frame")
                f:RegisterEvent("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
                f:RegisterEvent("INSTANCE_LOCK_START")
                f:RegisterEvent("INSTANCE_LOCK_STOP")
                f:RegisterEvent("CHAT_MSG_ACHIEVEMENT")
                f:SetScript("OnEvent", function(_, ev, a1, a2)
                    events[#events + 1] = ev .. ":" .. tostring(a2 or a1 or "")
                end)
                "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        world.insert_resource(UiClock { ui_now: 10.0 });

        let boss = 0xF130_008F_6300_0001u64;
        let mut view = WrathWorldView {
            phase: Some(Phase::InWorld),
            player_guid: 0x101,
            session_epoch: 1,
            world_generation: 1,
            ..WrathWorldView::default()
        };
        view.encounter.apply_frame_update(EncounterFrameUpdate::Engage {
            unit_guid: boss,
            priority: 1,
        });
        view.encounter.apply_instance_lock_warning(
            InstanceLockWarningQuery {
                time_ms: 60_000,
                completed_encounter_mask: 0b0101,
                locked: false,
            },
            10.0,
        );
        view.encounter
            .apply_server_first_achievement(ServerFirstAchievement {
                player_name: "Firna".into(),
                player_guid: 0x101,
                achievement_id: 4576,
                link_flags: 1,
            });
        world.insert_resource(view);

        world.run_system_once(feed).unwrap();
        {
            let script = world.non_send_resource::<UiScript>();
            assert!(script.eval::<bool>("return IsEncounterInProgress()").unwrap());
            let (_rem, total, done): (f64, i64, i64) = script
                .eval("return GetInstanceLockTimeRemaining()")
                .unwrap();
            assert_eq!((total, done), (3, 2));
            let log: String = script.eval("return table.concat(events, '|')").unwrap();
            assert!(log.contains("INSTANCE_ENCOUNTER_ENGAGE_UNIT:"));
            assert!(log.contains("INSTANCE_LOCK_START:"));
            assert!(log.contains("CHAT_MSG_ACHIEVEMENT:Firna"));
        }

        // Clearing the lock warning fires INSTANCE_LOCK_STOP.
        world
            .resource_mut::<WrathWorldView>()
            .encounter
            .apply_instance_lock_warning(
                InstanceLockWarningQuery {
                    time_ms: 0,
                    completed_encounter_mask: 0,
                    locked: false,
                },
                20.0,
            );
        world.run_system_once(feed).unwrap();
        let script = world.non_send_resource::<UiScript>();
        let log: String = script.eval("return table.concat(events, '|')").unwrap();
        assert!(log.contains("INSTANCE_LOCK_STOP:"));
    }
}
