//! The threat warning gate and the presentation side effects of the active player's threat: the
//! two sounds, the world-text warning over the mob and the threat tutorial. The owner
//! ([`crate::wrath_threat::WrathThreat`]) queues each as a [`ThreatCue`] where the client runs it
//! inline; this module applies the cue's gates and plays it.
//!
//! Reference (`wowdecomp-reference`, pin `e67b6ffef2`):
//!
//! * `CGGameUI::UpdateThreatWarningEnabled` (`GameUI.cpp`, `0x519df0`): `threatWarning` 0 is off,
//!   1 is on inside a dungeon or raid map (`Map.dbc` `InstanceType` 1 or 2), 2 is on while the
//!   player has a party or raid member, anything else is on. It runs on the CVar's change
//!   (`CVarHandler_threatWarning`), on world entry (`GameUI.cpp:3808`) and on every group list
//!   (`Player_C.cpp:11740`), and signals both threat events with no unit each time.
//! * `Script_IsThreatWarningEnabled` (`GameUI_Scripts.cpp`, `0x517d30`) answers the gate.
//! * `CGUnit_C::AddWorldThreatUpdateText` (`Unit_C.cpp`, `0x719220`): gated by the warning and
//!   `threatWorldText`; silent for 2 to 1 and 3 to 4; otherwise the GlobalStrings text
//!   `COMBAT_THREAT_<INCREASE|DECREASE>_<new>` replaces the mob's standing threat text
//!   (`WT_THREAT`).
//! * `SI2::PlayUISound` 15262 and 15263 under `threatPlaySounds` (`UpdateThreatEntry`,
//!   `UpdateThreatStatus`).
//! * `CGGameUI::ThreatMapAdd` (`0x52b370`): tutorial 53 when the active player lands on a list
//!   while the warning is enabled and the player is level 14 or above.
//!
//! Not modelled: the gate is recomputed when its inputs change (the setting, the map, the world
//! scope, whether the player is grouped), not on every group list, so a group list that changes
//! nothing signals no threat events. `PlayerNameCreateText`'s first-person-camera and player-type
//! skips never apply to a mob seen in normal play and are left out.

use bevy::prelude::*;

use crate::combat_text::{CombatTextSpawn, TextBody, CATEGORY_THREAT};
use crate::sound::UiSoundKit;
use crate::wrath::WrathWorldView;
use crate::wrath_threat::ThreatCue;

/// The threat tutorial (`ThreatMapAdd`, `0x52b370`).
const TUTORIAL_THREAT: u32 = 53;
/// The level `ThreatMapAdd` requires for the tutorial (`>= 14`).
const TUTORIAL_MIN_LEVEL: u32 = 14;

/// `CGGameUI::m_threatWarningEnabled`, with the inputs it was last computed from.
#[derive(Resource, Default, Debug)]
pub(crate) struct ThreatWarning {
    enabled: bool,
    inputs: Option<WarningInputs>,
    /// Raised at each recompute: the threat feed signals both events with no unit per raise.
    revision: u64,
}

impl ThreatWarning {
    /// `Script_IsThreatWarningEnabled` (`0x517d30`).
    pub(crate) fn enabled(&self) -> bool {
        self.enabled
    }

    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct WarningInputs {
    setting: i32,
    map_id: u32,
    world_generation: u64,
    grouped: bool,
}

/// `UpdateThreatWarningEnabled` (`0x519df0`) over its inputs: the `threatWarning` setting, the
/// current map's `InstanceType` (`None` for a map with no row) and whether the player has any
/// party or raid member.
pub(crate) fn warning_enabled(setting: i32, instance_type: Option<u32>, grouped: bool) -> bool {
    match setting {
        0 => false,
        1 => matches!(instance_type, Some(1 | 2)),
        2 => grouped,
        _ => true,
    }
}

/// `AddWorldThreatUpdateText`'s (`0x719220`) GlobalStrings key for a status change, or `None` for
/// the two changes it never shows (2 to 1, and 3 to 4) and a status past 4.
pub(crate) fn world_text_key(old: u8, new: u8) -> Option<&'static str> {
    const INCREASE: [&str; 5] = [
        "COMBAT_THREAT_INCREASE_0",
        "COMBAT_THREAT_INCREASE_1",
        "COMBAT_THREAT_INCREASE_2",
        "COMBAT_THREAT_INCREASE_3",
        "COMBAT_THREAT_INCREASE_4",
    ];
    const DECREASE: [&str; 5] = [
        "COMBAT_THREAT_DECREASE_0",
        "COMBAT_THREAT_DECREASE_1",
        "COMBAT_THREAT_DECREASE_2",
        "COMBAT_THREAT_DECREASE_3",
        "COMBAT_THREAT_DECREASE_4",
    ];
    if (old == 2 && new == 1) || (old == 3 && new == 4) {
        return None;
    }
    let keys = if new > old { &INCREASE } else { &DECREASE };
    keys.get(usize::from(new)).copied()
}

/// Recompute the warning gate when one of its inputs changed, in the world only.
pub(crate) fn update_threat_warning(
    world: Option<Res<WrathWorldView>>,
    cvars: Option<Res<crate::cvars::Cvars>>,
    maps: Option<Res<benilla_assets::MapCatalogRes>>,
    group: Option<Res<crate::ui_party::GroupState>>,
    mut warning: ResMut<ThreatWarning>,
) {
    let Some(world) =
        world.filter(|world| world.phase == Some(benilla_protocol_wrath::session::Phase::InWorld))
    else {
        return;
    };
    let inputs = WarningInputs {
        // The registered default is "3" (`GameUI_CVar.cpp:642`).
        setting: cvars
            .as_deref()
            .and_then(|cvars| cvars.get("threatWarning"))
            .map_or(3, benilla_ui::script::s_str_to_int),
        map_id: world.map_id,
        world_generation: world.world_generation,
        grouped: group.is_some_and(|group| !group.members.is_empty()),
    };
    if warning.inputs == Some(inputs) {
        return;
    }
    let instance_type = maps
        .as_deref()
        .and_then(|maps| maps.0.instance_type(inputs.map_id));
    warning.enabled = warning_enabled(inputs.setting, instance_type, inputs.grouped);
    warning.inputs = Some(inputs);
    warning.revision += 1;
}

/// Play every cue the owner queued since the last frame, through its gates.
#[allow(clippy::too_many_arguments)] // one Bevy system's full input set
fn present_threat_cues(
    world: Option<Res<WrathWorldView>>,
    warning: Res<ThreatWarning>,
    cvars: Option<Res<crate::cvars::Cvars>>,
    index: Option<Res<crate::net::GuidIndex>>,
    tutorials: Option<Res<crate::tutorial::Tutorials>>,
    mut texts: MessageWriter<CombatTextSpawn>,
    mut sounds: MessageWriter<UiSoundKit>,
    mut seen: Local<Option<u64>>,
) {
    let Some(world) = world else {
        return;
    };
    let threat = &world.threat;
    let now = threat.counter();
    // The first read plays nothing older than itself.
    let since = seen.replace(now).unwrap_or(now);
    if since == now {
        return;
    }
    // Both CVars are registered with "1" (`GameUI_CVar.cpp:643`, `:645`).
    let cvar_on = |name: &str| {
        cvars
            .as_deref()
            .and_then(|cvars| cvars.flag(name))
            .unwrap_or(true)
    };
    for cue in threat.cues_since(since) {
        match cue {
            ThreatCue::PlayerListed => {
                let level = world
                    .entities
                    .get(&world.player_guid)
                    .and_then(|player| player.level)
                    .unwrap_or(0);
                if warning.enabled() && level >= TUTORIAL_MIN_LEVEL {
                    if let Some(tutorials) = tutorials.as_deref() {
                        tutorials.trigger_now(TUTORIAL_THREAT);
                    }
                }
            }
            ThreatCue::Sound(kit) => {
                if cvar_on("threatPlaySounds") {
                    sounds.write(UiSoundKit { kit });
                }
            }
            ThreatCue::WorldText { unit, old, new } => {
                if !warning.enabled() || !cvar_on("threatWorldText") {
                    continue;
                }
                let Some(key) = world_text_key(old, new) else {
                    continue;
                };
                // The text hangs on the mob's name; a mob with no entity has none.
                let Some(&anchor) = index.as_deref().and_then(|index| index.0.get(&unit)) else {
                    continue;
                };
                texts.write(CombatTextSpawn {
                    anchor,
                    text: TextBody::Word(key),
                    category: CATEGORY_THREAT,
                    color: None,
                });
            }
        }
    }
}

pub(crate) struct WrathThreatPresentationPlugin;

impl Plugin for WrathThreatPresentationPlugin {
    fn build(&self, app: &mut App) {
        // Both messages are registered by their readers' plugins too; registering is idempotent.
        app.init_resource::<ThreatWarning>()
            .add_message::<CombatTextSpawn>()
            .add_message::<UiSoundKit>()
            .add_systems(
                Update,
                (update_threat_warning, present_threat_cues)
                    .chain()
                    .after(benilla_world::schedule::WorldStage::Net),
            );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_warning_gate_follows_the_setting_the_map_and_the_group() {
        // 0: never.
        assert!(!warning_enabled(0, Some(1), true));
        // 1: dungeon (1) and raid (2) maps only; a map with no row is not one.
        assert!(warning_enabled(1, Some(1), false));
        assert!(warning_enabled(1, Some(2), false));
        assert!(!warning_enabled(1, Some(0), true));
        assert!(!warning_enabled(1, Some(3), true));
        assert!(!warning_enabled(1, None, true));
        // 2: while grouped.
        assert!(warning_enabled(2, Some(0), true));
        assert!(!warning_enabled(2, Some(1), false));
        // 3 and anything else: always.
        assert!(warning_enabled(3, None, false));
        assert!(warning_enabled(-1, None, false));
        assert!(warning_enabled(7, None, false));
    }

    #[test]
    fn the_world_text_skips_the_two_quiet_changes_and_names_the_new_status() {
        assert_eq!(world_text_key(2, 1), None);
        assert_eq!(world_text_key(3, 4), None);
        assert_eq!(world_text_key(1, 2), Some("COMBAT_THREAT_INCREASE_2"));
        assert_eq!(world_text_key(2, 3), Some("COMBAT_THREAT_INCREASE_3"));
        assert_eq!(world_text_key(1, 3), Some("COMBAT_THREAT_INCREASE_3"));
        assert_eq!(world_text_key(4, 3), Some("COMBAT_THREAT_DECREASE_3"));
        assert_eq!(world_text_key(3, 2), Some("COMBAT_THREAT_DECREASE_2"));
        assert_eq!(world_text_key(4, 1), Some("COMBAT_THREAT_DECREASE_1"));
        assert_eq!(world_text_key(1, 9), None);
    }
}
