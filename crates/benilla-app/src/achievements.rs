//! The achievement catalog behind the Wrath achievement getters: `Achievement.dbc`,
//! `Achievement_Criteria.dbc` and `Achievement_Category.dbc` projected into the UI script's
//! tables once per client.
//!
//! The earned set and criteria counters are the server's: [`AchievementProgress`] holds what the
//! 12340 session reported (`SMSG_ALL_ACHIEVEMENT_DATA` at login, `SMSG_ACHIEVEMENT_EARNED`,
//! `SMSG_CRITERIA_UPDATE` and the deletes) and [`feed_progress`] copies it into the VM with the
//! events `AchievementInfo.cpp`'s packet handlers signal. The tracker is the VM's own.

use std::sync::Arc;

use bevy::prelude::*;

use benilla_formats::{
    Achievement as FormatsAchievement, AchievementCatalog as FormatsCatalog,
    AchievementCategory as FormatsCategory, AchievementCriteria as FormatsCriteria,
};
use benilla_ui::script::{
    AchievementCatalog, AchievementCategoryView, AchievementCriteriaView, AchievementView,
};

use benilla_assets::{AssetSet, LockRecover, WorldAssets};

/// Project the DBC catalog into the UI script's read views. The formats rows carry more columns
/// than any getter reads; the projection keeps what `GetAchievementInfo` and its neighbours
/// answer and drops the rest.
pub(crate) fn project(catalog: &FormatsCatalog) -> AchievementCatalog {
    let categories = catalog
        .categories()
        .map(|(id, row)| (id, category_view(row)))
        .collect();
    let achievements = catalog
        .achievements()
        .map(|(id, row)| (id, achievement_view(row)))
        .collect();
    let criteria = catalog.criteria_rows().map(criteria_view).collect();
    AchievementCatalog::from_parts(categories, achievements, criteria)
}

fn category_view(row: &FormatsCategory) -> AchievementCategoryView {
    AchievementCategoryView {
        id: row.id,
        parent: row.parent,
        name: row.name.clone(),
        ui_order: row.ui_order,
    }
}

fn achievement_view(row: &FormatsAchievement) -> AchievementView {
    AchievementView {
        id: row.id,
        faction: row.faction,
        supercedes: row.supercedes,
        category: row.category,
        points: row.points,
        flags: row.flags,
        title: row.title.clone(),
        description: row.description.clone(),
        icon: row.icon.clone(),
        reward: row.reward.clone(),
        minimum_criteria: row.minimum_criteria,
        shares_criteria: row.shares_criteria,
    }
}

fn criteria_view(row: &FormatsCriteria) -> AchievementCriteriaView {
    AchievementCriteriaView {
        id: row.id,
        achievement_id: row.achievement_id,
        kind: row.kind,
        asset_id: row.asset_id,
        quantity: row.quantity,
        description: row.description.clone(),
        flags: row.flags,
    }
}

/// The shared projected catalog; absent, the achievement getters answer empty.
#[derive(Resource)]
pub(crate) struct AchievementRes(pub(crate) Arc<AchievementCatalog>);

fn load_achievements(mut commands: Commands, assets: Option<Res<WorldAssets>>) {
    let Some(assets) = assets else { return };
    let loaded = {
        let mut chain = assets.chain.lock_recover();
        benilla_formats::load_achievement_catalog(&mut chain)
    };
    match loaded {
        Ok(catalog) => {
            info!("achievements: {} rows in Achievement.dbc", catalog.len());
            commands.insert_resource(AchievementRes(Arc::new(project(&catalog))));
        }
        Err(e) => warn!("achievements: the DBCs failed - no achievement catalog: {e:#}"),
    }
}

/// Seat the catalog into a new VM once. `CanShowAchievementUI` and every getter read it from
/// there; a VM that predates the load keeps its empty answer until the next session.
fn feed_achievements(
    mut vm: crate::script_calls::VmWith<Option<Res<'static, AchievementRes>>>,
    mut seated: Local<crate::ui_script::VmMemo<bool>>,
) {
    let catalog = vm.own().as_ref().map(|res| res.0.clone());
    let Some(catalog) = catalog else { return };
    vm.run(|script| {
        let Some(script) = script else { return };
        if !std::mem::replace(seated.get(script), true) {
            script.set_achievement_catalog(catalog);
        }
    });
}

/// How many recently moved criteria `GetLatestUpdatedStats` can name.
const RECENT_CRITERIA: usize = 5;

/// One change the session reported since the feed last ran, for the event it owes.
#[derive(Clone, Copy, Debug, PartialEq)]
enum ProgressOp {
    /// The whole list arrived: `CRITERIA_UPDATE`, then `RECEIVED_ACHIEVEMENT_LIST`.
    List,
    Earned(u32, (i32, i32, i32)),
    Criteria(u32, u32),
    Deleted(u32),
    CriteriaDeleted(u32),
    /// An inspected character's list arrived: `INSPECT_ACHIEVEMENT_READY`.
    Inspected,
}

/// Our achievement progress as the session reported it: the earned rows in the server's order,
/// the criteria counters, the recently moved criteria (newest first), and the changes the VM has
/// not been told about. A VM that comes up later (a UI reload) is filled from the rows whole.
#[derive(Resource, Default)]
pub(crate) struct AchievementProgress {
    earned: Vec<(u32, (i32, i32, i32))>,
    criteria: std::collections::BTreeMap<u32, u32>,
    recent: Vec<u32>,
    /// The last inspected character's earned rows and criteria, for the comparison tab.
    inspected: Option<InspectedProgress>,
    ops: Vec<ProgressOp>,
}

/// One `SMSG_RESPOND_INSPECT_ACHIEVEMENTS`'s rows.
struct InspectedProgress {
    earned: Vec<(u32, (i32, i32, i32))>,
    criteria: Vec<(u32, u32)>,
}

impl AchievementProgress {
    fn apply(&mut self, ev: &benilla_protocol::SessionEvent, self_guid: Option<u64>) {
        use benilla_protocol::SessionEvent as E;
        match ev {
            // An inspected character's list fills the comparison surface only.
            E::AchievementList {
                inspected: Some(_),
                earned,
                criteria,
            } => {
                self.inspected = Some(InspectedProgress {
                    earned: earned.clone(),
                    criteria: criteria
                        .iter()
                        .map(|&(id, counter)| (id, clamp_counter(counter)))
                        .collect(),
                });
                self.ops.push(ProgressOp::Inspected);
            }
            E::AchievementList {
                inspected: None,
                earned,
                criteria,
            } => {
                self.earned.clone_from(earned);
                self.criteria = criteria
                    .iter()
                    .map(|&(id, counter)| (id, clamp_counter(counter)))
                    .collect();
                self.recent.clear();
                self.ops.push(ProgressOp::List);
            }
            // Anyone in say range is announced; only ours is recorded (`0x5B3020`).
            E::AchievementEarned { guid, id, date } if Some(*guid) == self_guid => {
                if !self.earned.iter().any(|(held, _)| held == id) {
                    self.earned.push((*id, *date));
                }
                self.ops.push(ProgressOp::Earned(*id, *date));
            }
            E::CriteriaUpdate { id, counter } => {
                let counter = clamp_counter(*counter);
                self.criteria.insert(*id, counter);
                self.recent.retain(|held| held != id);
                self.recent.insert(0, *id);
                self.recent.truncate(RECENT_CRITERIA);
                self.ops.push(ProgressOp::Criteria(*id, counter));
            }
            E::AchievementDeleted {
                id,
                criteria: false,
            } => {
                self.earned.retain(|(held, _)| held != id);
                self.ops.push(ProgressOp::Deleted(*id));
            }
            E::AchievementDeleted { id, criteria: true } => {
                self.criteria.remove(id);
                self.recent.retain(|held| held != id);
                self.ops.push(ProgressOp::CriteriaDeleted(*id));
            }
            _ => {}
        }
    }
}

/// The wire counter is a 64-bit packed value; the getters answer a 32-bit count.
fn clamp_counter(counter: u64) -> u32 {
    u32::try_from(counter).unwrap_or(u32::MAX)
}

fn on_progress(
    In(ev): In<benilla_protocol::SessionEvent>,
    self_guid: Res<crate::net::SelfGuid>,
    mut progress: ResMut<AchievementProgress>,
) {
    // One system serves four kinds; name each so the handler census can check the registration
    // against the body, and keep every other event out of the achievement rows.
    match &ev {
        benilla_protocol::SessionEvent::AchievementList { .. }
        | benilla_protocol::SessionEvent::AchievementEarned { .. }
        | benilla_protocol::SessionEvent::CriteriaUpdate { .. }
        | benilla_protocol::SessionEvent::AchievementDeleted { .. } => {
            progress.apply(&ev, self_guid.0);
        }
        _ => {}
    }
}

/// Copy the progress into the VM and signal what changed, as the reference's handlers do
/// (`AchievementInfo.cpp`): the list `CRITERIA_UPDATE` and `RECEIVED_ACHIEVEMENT_LIST`, an
/// earned or deleted achievement `ACHIEVEMENT_EARNED(id)`, a criteria `CRITERIA_UPDATE` and a
/// `TRACKED_ACHIEVEMENT_UPDATE(id)` for each tracked achievement it advances. A fresh VM is
/// filled whole first and is told only of what arrives after.
fn feed_progress(
    mut vm: crate::script_calls::VmWith<Option<ResMut<'static, AchievementProgress>>>,
    mut synced: Local<crate::ui_script::VmMemo<bool>>,
) {
    use benilla_ui::script::ScriptValue;
    vm.feed(|script, progress, fires| {
        let Some(mut progress) = progress else {
            return;
        };
        let ops = std::mem::take(&mut progress.ops);
        let Some(script) = script else {
            return;
        };
        let criteria: Vec<(u32, u32)> = progress.criteria.iter().map(|(&id, &n)| (id, n)).collect();
        if !std::mem::replace(synced.get(script), true) {
            script.replace_achievement_progress(&progress.earned, &criteria, &progress.recent);
        }
        for op in ops {
            match op {
                ProgressOp::List => {
                    script.replace_achievement_progress(
                        &progress.earned,
                        &criteria,
                        &progress.recent,
                    );
                    fires.post("CRITERIA_UPDATE", Vec::new());
                    fires.post("RECEIVED_ACHIEVEMENT_LIST", Vec::new());
                }
                ProgressOp::Earned(id, date) => {
                    script.set_achievement_completed(id, Some(date));
                    script.untrack_achievement(id);
                    fires.post("ACHIEVEMENT_EARNED", vec![ScriptValue::Int(i64::from(id))]);
                }
                ProgressOp::Criteria(id, counter) => {
                    script.set_achievement_criteria(id, counter);
                    script.set_achievement_recent_criteria(progress.recent.clone());
                    fires.post("CRITERIA_UPDATE", Vec::new());
                    for tracked in script.tracked_achievements_for_criteria(id) {
                        fires.post(
                            "TRACKED_ACHIEVEMENT_UPDATE",
                            vec![ScriptValue::Int(i64::from(tracked))],
                        );
                    }
                }
                ProgressOp::Deleted(id) => {
                    script.set_achievement_completed(id, None);
                    fires.post("ACHIEVEMENT_EARNED", vec![ScriptValue::Int(i64::from(id))]);
                }
                ProgressOp::CriteriaDeleted(id) => {
                    if script.remove_achievement_criteria(id) {
                        fires.post("CRITERIA_UPDATE", Vec::new());
                    }
                }
                ProgressOp::Inspected => {
                    if let Some(inspected) = progress.inspected.as_ref() {
                        script
                            .replace_achievement_inspection(&inspected.earned, &inspected.criteria);
                    }
                    fires.post("INSPECT_ACHIEVEMENT_READY", Vec::new());
                }
            }
        }
    });
}

pub(crate) struct AchievementsPlugin;

impl Plugin for AchievementsPlugin {
    fn build(&self, app: &mut App) {
        use crate::net::NetHandlerApp;
        use benilla_protocol::SessionEventKind as K;
        app.init_resource::<AchievementProgress>()
            .net_handler(K::AchievementList, on_progress)
            .net_handler(K::AchievementEarned, on_progress)
            .net_handler(K::CriteriaUpdate, on_progress)
            .net_handler(K::AchievementDeleted, on_progress)
            .add_systems(Startup, load_achievements.after(AssetSet::Open))
            .add_systems(Update, feed_achievements.after(crate::ui_script::UiInput))
            // Before the input pass, as the reference signals a packet's events ahead of
            // `OnUpdate`; the catalog seat runs after it, and nothing here needs the catalog
            // before a tracker that only a seated catalog can fill.
            .add_systems(Update, feed_progress.in_set(crate::ui_script::UiFeed));
    }
}

#[cfg(test)]
mod progress_tests {
    use super::*;
    use benilla_protocol::SessionEvent as E;

    /// Our list replaces the rows; someone else's earned packet records nothing; a criteria
    /// update lands newest first; each change leaves the op its event needs.
    #[test]
    fn progress_keeps_our_rows_and_the_ops_the_events_need() {
        let mut p = AchievementProgress::default();
        p.apply(
            &E::AchievementList {
                inspected: None,
                earned: vec![(6, (10, 27, 26))],
                criteria: vec![(111, 5), (112, u64::MAX)],
            },
            Some(0x22),
        );
        p.apply(
            &E::AchievementEarned {
                guid: 0x99,
                id: 7,
                date: (10, 28, 26),
            },
            Some(0x22),
        );
        p.apply(
            &E::AchievementEarned {
                guid: 0x22,
                id: 8,
                date: (10, 28, 26),
            },
            Some(0x22),
        );
        p.apply(
            &E::CriteriaUpdate {
                id: 113,
                counter: 1,
            },
            Some(0x22),
        );
        p.apply(
            &E::CriteriaUpdate {
                id: 111,
                counter: 6,
            },
            Some(0x22),
        );
        assert_eq!(p.earned, vec![(6, (10, 27, 26)), (8, (10, 28, 26))]);
        assert_eq!(p.criteria.get(&112), Some(&u32::MAX));
        assert_eq!(p.criteria.get(&111), Some(&6));
        assert_eq!(p.recent, vec![111, 113]);
        assert_eq!(
            p.ops,
            vec![
                ProgressOp::List,
                ProgressOp::Earned(8, (10, 28, 26)),
                ProgressOp::Criteria(113, 1),
                ProgressOp::Criteria(111, 6),
            ]
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_formats::{AchievementCatalog as FormatsCatalog, AchievementCategory};

    fn catalog() -> FormatsCatalog {
        let categories = vec![
            (
                1,
                AchievementCategory {
                    id: 1,
                    parent: -1,
                    name: "Statistics".into(),
                    ui_order: 0,
                },
            ),
            (
                92,
                AchievementCategory {
                    id: 92,
                    parent: 1,
                    name: "General".into(),
                    ui_order: 0,
                },
            ),
            (
                128,
                AchievementCategory {
                    id: 128,
                    parent: 92,
                    name: "World".into(),
                    ui_order: 1,
                },
            ),
        ];
        let achievements = vec![(
            6,
            FormatsAchievement {
                id: 6,
                category: 92,
                points: 10,
                title: "Level 10".into(),
                description: "Reach level 10.".into(),
                icon: "Interface\\Icons\\Achievement_Level_10".into(),
                ..Default::default()
            },
        )];
        FormatsCatalog::from_parts(categories, achievements, Vec::new())
    }

    #[test]
    fn the_projection_keeps_the_fields_the_getters_read() {
        let projected = project(&catalog());
        assert_eq!(projected.len(), 1);
        let row = projected.achievement(6).expect("row 6");
        assert_eq!(row.title, "Level 10");
        assert_eq!(row.points, 10);
        assert_eq!(row.category, 92);
        assert_eq!(
            projected.category(92).map(|c| c.name.as_str()),
            Some("General")
        );
    }
}
