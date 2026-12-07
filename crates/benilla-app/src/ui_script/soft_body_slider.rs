//! The chest slider on the character select screen, and the per-race chest strengths behind it.
//!
//! A female body takes its shape from her race's bake (`benilla_assets::body_shape`), the chest
//! at its own strength: 1 is the bake, 0 the stock chest. The strengths are CVars the slider's
//! script registers, one per playable race (`rwChestHuman`, `rwChestNightElf`, …), so the client
//! saves them with the rest. Two systems:
//!
//! - [`install_soft_body_slider`] runs the script (`soft_body_slider.lua`, compiled in) in each
//!   glue VM once the stock `CharacterSelect` frame exists. The script does the rest itself: it
//!   follows the selected character and shows the slider at her race's value, hidden for a male;
//! - [`copy_chest_values`] tells the model loader where the bakes are (`benilla-config/shapes`)
//!   and hands it each race's strength, which a model takes when it next loads.

use benilla_assets::body_shape::{set_shape_dir, set_strength, SoftKind};
use benilla_ui::script::VmKind;
use bevy::prelude::*;

use super::VmMemo;
use crate::cvars::Cvars;

/// The slider's script.
const SLIDER: &str = include_str!("soft_body_slider.lua");

/// The playable races: the name in the CVar (the `ChrRaces` file string, as the script spells
/// it) and the model folder's name, which the loader knows a race by.
const RACES: [(&str, &str); 10] = [
    ("Human", "human"),
    ("Orc", "orc"),
    ("Dwarf", "dwarf"),
    ("NightElf", "nightelf"),
    ("Scourge", "scourge"),
    ("Tauren", "tauren"),
    ("Gnome", "gnome"),
    ("Troll", "troll"),
    ("BloodElf", "bloodelf"),
    ("Draenei", "draenei"),
];

/// Run the slider's script in a glue VM, once, when its character select exists.
pub(crate) fn install_soft_body_slider(
    mut hosted_vm: crate::script_calls::HostedVm,
    mut tried: Local<VmMemo<bool>>,
) {
    hosted_vm.run(|script| {
        let Some(script) = script.filter(|s| s.vm_kind() == VmKind::Glue) else {
            return;
        };
        let tried = tried.get(script);
        if *tried
            || !script
                .eval::<bool>("return CharacterSelect ~= nil")
                .unwrap_or(false)
        {
            return;
        }
        *tried = true;
        if let Err(e) = script.run_chunk_named(SLIDER.as_bytes(), "=soft_body_slider.lua") {
            warn!("the chest slider's script failed: {e}");
        }
    });
}

/// Point the loader at the bakes, once, and hand it each race's chest strength when the
/// registry changes.
pub(crate) fn copy_chest_values(
    cvars: Option<Res<Cvars>>,
    mut pointed: Local<bool>,
    mut copied: Local<bool>,
) {
    if !*pointed {
        if let Some(dir) = crate::config_dir() {
            set_shape_dir(dir.join("shapes"));
            *pointed = true;
        }
    }
    let Some(cvars) = cvars.filter(|cvars| cvars.is_changed() || !*copied) else {
        return;
    };
    *copied = true;
    for (name, folder) in RACES {
        let value = cvars
            .get(&format!("rwChest{name}"))
            .map(crate::cvars::record_float)
            .filter(|strength| strength.is_finite() && *strength >= 0.0);
        if let Some(strength) = value {
            set_strength(folder, SoftKind::Chest, strength);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_ui::script::UiScript;

    /// The script names its races as this file does, and each folder is the name in lower case,
    /// as `benilla_assets::body_shape` names a model's race.
    #[test]
    fn the_script_and_the_feed_name_the_same_races() {
        for (name, folder) in RACES {
            assert!(SLIDER.contains(&format!("\"{name}\"")), "{name}");
            assert_eq!(name.to_ascii_lowercase(), folder);
        }
    }

    /// The script builds its slider in a glue VM, hidden, and shows it for a race it is told.
    #[test]
    fn the_script_shows_the_slider_for_a_race_and_hides_it_for_none() {
        let script = UiScript::new_glue().unwrap();
        script
            .run("CharacterSelect = CreateFrame('Frame', 'CharacterSelect')")
            .unwrap();
        script
            .run_chunk_named(SLIDER.as_bytes(), "=soft_body_slider.lua")
            .unwrap();
        let shown = |script: &UiScript| {
            script
                .eval::<bool>("return RustWrathChestSlider:IsShown() and true or false")
                .unwrap()
        };
        assert!(!shown(&script));
        script.run("RustWrathSoftBodyRace('Troll')").unwrap();
        assert!(shown(&script));
        let value = script
            .eval::<f64>("return RustWrathChestSlider:GetValue()")
            .unwrap();
        assert!((0.0..=1.6).contains(&value), "the slider reads {value}");
        script.run("RustWrathSoftBodyRace(nil)").unwrap();
        assert!(!shown(&script));
    }
}
