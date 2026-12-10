//! The weapon skill's client state (design
//! `docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md`): the skill in flight,
//! the cooldowns and the last refusal, all in the live store ([`benilla_app::live`]) so a patch
//! keeps them.
//!
//! The press ([`super::input`]) sends `SKILL_START` with its clip's striking windows and sets
//! [`ActiveSkill`]; each of the skill's hit windows that strikes something ([`super::targets`])
//! sends `SKILL_HIT` in place of `HIT`, one per window;
//! the server's `SKILL` reply ([`super::server`]) sets the cooldown or the refusal; the HUD chip
//! ([`super::hud`]) shows them.

use benilla_app::live;

use super::Instance;
use crate::net::ObjectStore;

/// Live-store name of the skill in flight (`Option<ActiveSkill>`).
pub(super) const ACTIVE: &str = "souls.skill.active";
/// Live-store name of the cooldowns (`Vec<SkillCooldown>`): the skill id and the app second it
/// ends.
pub(super) const COOLDOWN: &str = "souls.skill.cooldown";
/// Live-store name of when the last skill press was refused (`f32`, app seconds).
pub(super) const REFUSED_AT: &str = "souls.skill.refused_at";
/// The chip shows a refusal red this long.
pub(super) const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// The skill's action must be running this soon after its press, or the skill is over: the frame
/// it starts may not show it running yet.
const START_GRACE_SECONDS: f32 = 0.25;
/// The server takes a `SKILL_HIT` this long after its `SKILL_START` at most, plus
/// [`EXTRA_HIT_SECONDS`] for each striking window past the first; a later window of the skill
/// reports nothing.
const HIT_SECONDS: f32 = 3.0;
const EXTRA_HIT_SECONDS: f32 = 1.0;
/// The server takes at most this many hits per skill (`W.MAX_SKILL_HITS`).
pub(super) const MAX_HITS: u32 = 8;

/// How long after its press a skill of `hits` striking windows may still report one.
fn hit_seconds(hits: u32) -> f32 {
    HIT_SECONDS + hits.clamp(1, MAX_HITS).saturating_sub(1) as f32 * EXTRA_HIT_SECONDS
}

benilla_app::live_state! {
    /// A skill pressed and sent (`SKILL_START`): its catalog id, the kit action playing it, when
    /// it was pressed (app seconds), and whether all its hits were reported (or it needs none: a
    /// pose, or a skill the server refused). `hits` is how many striking windows its clip has
    /// (sent with `SKILL_START`), `hits_left` how many of them may still report one; every
    /// striking window reports its own `SKILL_HIT`. `instance_started` is the running instance's
    /// start tick ([`Instance::started`]), latched the first frame the action runs: a later
    /// instance of the same action (a heavy pressed during a skill that fell back to `Heavy1`) is
    /// not the skill.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(crate) struct ActiveSkill {
        pub(crate) skill_id: u32,
        pub(crate) action_id: u32,
        pub(crate) instance_started: Option<u64>,
        pub(crate) started_at: f32,
        pub(crate) reported: bool,
        pub(crate) hits: u32,
        pub(crate) hits_left: u32,
    }
}

benilla_app::live_state! {
    /// One skill's cooldown: when it ends and how long it is in all, seconds (the server's
    /// length once its `SKILL OK` came, the catalog's before).
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(crate) struct SkillCooldown {
        pub(crate) skill_id: u32,
        pub(crate) ends_at: f32,
        pub(crate) total: f32,
    }
}

/// What a striking hit window of the running action reports.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum SkillReport {
    /// One of the skill's striking windows, while it has hits left: `SKILL_HIT`.
    Skill,
    /// A window of the skill with no hit left (past its windows, a pose, a refused skill, a
    /// window past [`HIT_SECONDS`]): the server lands the skill alone.
    Nothing,
    /// Not the skill: a plain `HIT`.
    Plain,
}

/// What a window of `running` struck at `now` reports, with `active` the skill in flight
/// (latched to its instance by [`tracked`]).
pub(crate) fn skill_report(
    active: Option<&ActiveSkill>,
    running: Instance,
    now: f32,
) -> SkillReport {
    let Some(skill) = active else {
        return SkillReport::Plain;
    };
    if skill.action_id != running.id.0 || skill.instance_started != Some(running.started) {
        return SkillReport::Plain;
    }
    if skill.reported || skill.hits_left == 0 || now - skill.started_at > hit_seconds(skill.hits) {
        SkillReport::Nothing
    } else {
        SkillReport::Skill
    }
}

/// The skill in flight after a frame with `running` running at `now`: latched to the first
/// instance of its action that runs inside the start grace, and over once a different instance
/// (or nothing) runs, or nothing ran inside the grace.
pub(crate) fn tracked(
    skill: ActiveSkill,
    running: Option<Instance>,
    now: f32,
) -> Option<ActiveSkill> {
    let ours = running.filter(|instance| instance.id.0 == skill.action_id);
    match (skill.instance_started, ours) {
        (None, Some(instance)) if now - skill.started_at <= START_GRACE_SECONDS => {
            Some(ActiveSkill {
                instance_started: Some(instance.started),
                ..skill
            })
        }
        (None, _) if now - skill.started_at <= START_GRACE_SECONDS => Some(skill),
        (Some(started), Some(instance)) if instance.started == started => Some(skill),
        _ => None,
    }
}

/// Why a skill press is refused on the client.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Refusal {
    Cooldown,
}

/// Whether a skill may be pressed at `now`: not before its cooldown ends. Mana is the server's
/// call: a charm (`skill_cost`) can cut the cost below the raw one the client knows, so a press
/// short of the raw cost is still sent, and the server answers `SKILL <id> NO mana` when it is
/// really short. The chip's red for short mana ([`mana_short`]) is a hint at the raw cost only.
pub(crate) fn skill_ready(now: f32, cooldown_end: Option<f32>) -> Result<(), Refusal> {
    if cooldown_end.is_some_and(|end| now < end) {
        return Err(Refusal::Cooldown);
    }
    Ok(())
}

/// The local player's mana, max mana (power type 0) and level, 0 for what is unknown.
pub(super) fn mana_and_level(store: Option<&ObjectStore>) -> (u32, u32, u32) {
    let Some(fields) = store.map(|store| &store.0) else {
        return (0, 0, 0);
    };
    (
        fields.unit_power(0).unwrap_or(0),
        fields.unit_max_power(0).unwrap_or(0),
        fields.unit_level().unwrap_or(0),
    )
}

/// Whether the player is short of mana for skill costs at `max` mana and `level` (never with no
/// mana pool).
pub(super) fn mana_short(mana: u32, max: u32, level: u32) -> bool {
    max > 0 && mana < benilla_app::weapon_skills::skill_cost(max, level)
}

/// The skill in flight.
pub(super) fn active() -> Option<ActiveSkill> {
    live::var(ACTIVE, None::<ActiveSkill>)
}

pub(super) fn set_active(skill: Option<ActiveSkill>) {
    live::set_var(ACTIVE, skill);
}

/// Latch the skill in flight to its running instance, or end it ([`tracked`]).
pub(super) fn track(running: Option<Instance>, now: f32) {
    if let Some(skill) = active() {
        let next = tracked(skill, running, now);
        if next != Some(skill) {
            set_active(next);
        }
    }
}

/// The skill in flight is spent: the server refused it, so no window reports a hit.
pub(super) fn spend(skill_id: u32) {
    if let Some(mut skill) = active().filter(|skill| skill.skill_id == skill_id) {
        skill.reported = true;
        set_active(Some(skill));
    }
}

/// One of the skill's hits was reported; the last one spends it.
pub(super) fn report_one(skill_id: u32) {
    if let Some(skill) = active().filter(|skill| skill.skill_id == skill_id) {
        set_active(Some(after_hit(skill)));
    }
}

/// `skill` after one of its windows reported its hit.
pub(crate) fn after_hit(skill: ActiveSkill) -> ActiveSkill {
    let hits_left = skill.hits_left.saturating_sub(1);
    ActiveSkill {
        hits_left,
        reported: skill.reported || hits_left == 0,
        ..skill
    }
}

/// Skill `id`'s cooldown, if it has one.
pub(super) fn cooldown(id: u32) -> Option<SkillCooldown> {
    live::with_var(COOLDOWN, |list: &mut Vec<SkillCooldown>| {
        list.iter()
            .find(|cooldown| cooldown.skill_id == id)
            .copied()
    })
}

/// When skill `id`'s cooldown ends, if it has one.
pub(super) fn cooldown_end(id: u32) -> Option<f32> {
    cooldown(id).map(|cooldown| cooldown.ends_at)
}

/// Skill `id`'s cooldown of `total` seconds ends at `ends_at` (app seconds).
pub(super) fn set_cooldown(id: u32, ends_at: f32, total: f32) {
    live::with_var(COOLDOWN, |list: &mut Vec<SkillCooldown>| {
        list.retain(|cooldown| cooldown.skill_id != id);
        list.push(SkillCooldown {
            skill_id: id,
            ends_at,
            total,
        });
    });
}

/// Skill `id` has no cooldown.
pub(super) fn clear_cooldown(id: u32) {
    live::with_var(COOLDOWN, |list: &mut Vec<SkillCooldown>| {
        list.retain(|cooldown| cooldown.skill_id != id);
    });
}

/// When a skill press was last refused (app seconds).
pub(super) fn refused_at() -> f32 {
    live::var(REFUSED_AT, f32::NEG_INFINITY)
}

pub(super) fn refuse(now: f32) {
    live::set_var(REFUSED_AT, now);
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_combat_core::ActionId;

    fn instance(id: u32, started: u64) -> Instance {
        Instance {
            id: ActionId(id),
            started,
        }
    }

    /// Skill 6 on action 116 (`Heavy1`), pressed at 10 s, its instance started at tick 500.
    fn skill() -> ActiveSkill {
        ActiveSkill {
            skill_id: 6,
            action_id: 116,
            instance_started: Some(500),
            started_at: 10.0,
            reported: false,
            hits: 1,
            hits_left: 1,
        }
    }

    /// A clip of three striking windows reports three `SKILL_HIT`s, then nothing; its window is
    /// a second longer for each window past the first.
    #[test]
    fn every_striking_window_reports_its_hit() {
        let own = instance(116, 500);
        let mut three = ActiveSkill {
            hits: 3,
            hits_left: 3,
            ..skill()
        };
        for window in 1..=3 {
            assert_eq!(
                skill_report(Some(&three), own, 10.5),
                SkillReport::Skill,
                "window {window}"
            );
            three = after_hit(three);
        }
        assert!(three.reported && three.hits_left == 0);
        assert_eq!(skill_report(Some(&three), own, 10.6), SkillReport::Nothing);
        let fresh = ActiveSkill {
            hits: 3,
            hits_left: 3,
            ..skill()
        };
        assert_eq!(
            skill_report(Some(&fresh), own, 14.5),
            SkillReport::Skill,
            "5 s for three windows"
        );
        assert_eq!(skill_report(Some(&fresh), own, 15.5), SkillReport::Nothing);
        assert_eq!(hit_seconds(0), 3.0);
        assert_eq!(hit_seconds(99), 3.0 + (MAX_HITS - 1) as f32);
    }

    /// The skill's own instance reports `SKILL_HIT` once, inside its time; everything else
    /// is a plain `HIT`.
    #[test]
    fn a_window_reports_the_skill_only_for_its_own_instance() {
        let own = instance(116, 500);
        assert_eq!(
            skill_report(None, own, 10.5),
            SkillReport::Plain,
            "plain swing"
        );
        assert_eq!(
            skill_report(Some(&skill()), instance(117, 500), 10.5),
            SkillReport::Plain,
            "another action"
        );
        assert_eq!(skill_report(Some(&skill()), own, 10.5), SkillReport::Skill);
        let reported = ActiveSkill {
            reported: true,
            ..skill()
        };
        // A later window, a pose (pressed reported) and a refused skill (spent) alike.
        assert_eq!(
            skill_report(Some(&reported), own, 10.8),
            SkillReport::Nothing
        );
        assert_eq!(
            skill_report(Some(&skill()), instance(116, 900), 10.8),
            SkillReport::Plain,
            "a new instance of the same action"
        );
        assert_eq!(
            skill_report(Some(&skill()), own, 13.5),
            SkillReport::Nothing,
            "past the server's window"
        );
    }

    /// The skill latches to its first running instance and ends when another runs.
    #[test]
    fn the_skill_latches_its_instance_and_ends_with_it() {
        let pressed = ActiveSkill {
            instance_started: None,
            ..skill()
        };
        assert_eq!(
            tracked(pressed, None, 10.1),
            Some(pressed),
            "inside the grace"
        );
        assert_eq!(tracked(pressed, None, 10.5), None, "never ran");
        assert_eq!(
            tracked(pressed, Some(instance(116, 500)), 10.1),
            Some(skill())
        );
        assert_eq!(
            tracked(skill(), Some(instance(116, 500)), 11.0),
            Some(skill())
        );
        assert_eq!(
            tracked(skill(), Some(instance(116, 900)), 11.0),
            None,
            "a buffered Heavy1 is not the skill"
        );
        assert_eq!(tracked(skill(), None, 11.0), None);
    }

    /// A press waits out its cooldown; mana is left to the server (a charm may cut the cost).
    #[test]
    fn a_skill_is_ready_off_cooldown() {
        assert_eq!(skill_ready(10.0, Some(12.0)), Err(Refusal::Cooldown));
        assert_eq!(skill_ready(12.0, Some(12.0)), Ok(()));
        assert_eq!(skill_ready(10.0, None), Ok(()));
    }

    /// The chip's short-mana hint is the raw cost; with no mana pool it never shows.
    #[test]
    fn mana_short_is_a_hint_at_the_raw_cost() {
        let cost = benilla_app::weapon_skills::skill_cost(1_000, 80);
        assert!(mana_short(cost - 1, 1_000, 80));
        assert!(!mana_short(cost, 1_000, 80));
        assert!(!mana_short(0, 0, 80), "no pool");
    }
}
