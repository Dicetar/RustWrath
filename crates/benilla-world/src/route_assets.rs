//! The sampled Northshire route's required profile inputs and their boot-time provenance.
//!
//! The list is the 2026-10-26 checkpoint's exact archive paths. The boot report names the archive
//! that wins each path in the selected profile and leaves a missing input visible instead of
//! silently streaming an empty world; the same report backs the data-gated route pin test.

use bevy::log::{info, warn};

/// The central ADT/WDT, the abbey and gate WMOs, the route environment M2s, the human male model,
/// the DBCs that resolve them and the reward icon. All are exact archive paths.
pub const ROUTE_INPUTS: &[&str] = &[
    "World\\Maps\\Azeroth\\Azeroth_32_48.adt",
    "World\\Maps\\Azeroth\\Azeroth.wdt",
    "WORLD\\WMO\\AZEROTH\\BUILDINGS\\NSABBEY\\NSABBEY.WMO",
    "WORLD\\WMO\\AZEROTH\\BUILDINGS\\NSABBEY\\NSABBEY_000.WMO",
    "WORLD\\WMO\\AZEROTH\\BUILDINGS\\NSABBEY\\NSABBEY_013.WMO",
    "WORLD\\WMO\\AZEROTH\\COLLIDABLE DOODADS\\ELWYNN\\ABBEYGATE02\\ABBEYGATE02.WMO",
    "WORLD\\WMO\\AZEROTH\\COLLIDABLE DOODADS\\ELWYNN\\ABBEYGATE\\ABBEYGATE01.WMO",
    "WORLD\\WMO\\AZEROTH\\COLLIDABLE DOODADS\\ELWYNN\\WIDEBRIDGE\\ELWYNNWIDEBRIDGE.WMO",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\TREES\\ELWYNNTREE01\\ELWYNNPINE01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\TREES\\ELWYNNTREEMID01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\TREES\\ELWYNNTREECANOPY01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\CLIFFROCKS\\ELWYNNCLIFFROCK01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\ELWYNNFENCES\\ELWYNNSTONEFENCE.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\ELWYNNFENCES\\ELWYNNWOODFENCE01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\LAMPPOST\\LAMPPOST.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\DETAIL\\ELWYNNVINEYARD\\ELWYNNVINEYARD01.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\WATERBASIN\\WATERBASIN.M2",
    "WORLD\\AZEROTH\\ELWYNN\\PASSIVEDOODADS\\WATERFALL\\ELWYNNTALLWATERFALL01.M2",
    "WORLD\\GENERIC\\BUILDINGS\\HUMANTENTLARGE\\HUMANTENTLARGE.M2",
    "Character\\Human\\Male\\HumanMale.m2",
    "DBFilesClient\\Map.dbc",
    "DBFilesClient\\CreatureModelData.dbc",
    "DBFilesClient\\SpellVisual.dbc",
    "DBFilesClient\\ItemDisplayInfo.dbc",
    "Interface\\Icons\\INV_Misc_Head_Human_01.blp",
];

/// One required route input and the archive that serves it, or `None` when the profile cannot.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RequiredInput {
    pub path: &'static str,
    pub archive: Option<String>,
}

/// Resolve every required input through `resolve`; a missing input stays in the report as `None`.
pub fn required_inputs(
    paths: &'static [&'static str],
    mut resolve: impl FnMut(&str) -> Option<String>,
) -> Vec<RequiredInput> {
    paths
        .iter()
        .map(|&path| RequiredInput {
            path,
            archive: resolve(path),
        })
        .collect()
}

/// Log one line per required input and a resolved/missing summary for the selected profile.
pub fn log_required_inputs(profile: &str, inputs: &[RequiredInput]) {
    let missing = inputs
        .iter()
        .filter(|input| input.archive.is_none())
        .count();
    for input in inputs {
        match &input.archive {
            Some(archive) => info!("route input {} <- {archive}", input.path),
            None => warn!("route input {} MISSING", input.path),
        }
    }
    if missing == 0 {
        info!(
            "route inputs: {} resolved in profile {profile}",
            inputs.len()
        );
    } else {
        warn!(
            "route inputs: {missing}/{} missing in profile {profile}",
            inputs.len()
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TWO: &[&str] = &["World\\A", "World\\B"];

    #[test]
    fn the_report_names_the_winning_archive_and_keeps_missing_inputs() {
        let report = required_inputs(TWO, |path| {
            (path == TWO[0]).then(|| "common-2.mpq".to_owned())
        });
        assert_eq!(report.len(), 2);
        assert_eq!(report[0].path, TWO[0]);
        assert_eq!(report[0].archive.as_deref(), Some("common-2.mpq"));
        assert_eq!(report[1].path, TWO[1]);
        assert_eq!(
            report[1].archive, None,
            "a missing input is kept, not dropped"
        );
    }
}
