//! The weapon skill's client state (design
//! `docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md`): the skill in flight,
//! the cooldowns and the last refusal, all in the live store ([`benilla_app::live`]) so a patch
//! keeps them.
//!
//! The press ([`super::input`]) sends `SKILL_START` and sets [`ActiveSkill`]; the skill's first
//! hit window that strikes something ([`super::targets`]) sends `SKILL_HIT` in place of `HIT`;
//! the server's `SKILL` reply ([`super::server`]) sets the cooldown or the refusal; the HUD chip
//! ([`super::hud`]) shows them.

use benilla_app::live;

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

benilla_app::live_state! {
    /// A skill pressed and sent (`SKILL_START`): its catalog id, the kit action playing it, when
    /// it was pressed (app seconds), and whether its hit was reported (or needs none: a pose, or
    /// a skill the server refused).
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(crate) struct ActiveSkill {
        pub(crate) skill_id: u32,
        pub(crate) action_id: u32,
        pub(crate) started_at: f32,
        pub(crate) reported: bool,
    }
}

benilla_app::live_state! {
    /// One skill's cooldown: when it ends, app seconds.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(crate) struct SkillCooldown {
        pub(crate) skill_id: u32,
        pub(crate) ends_at: f32,
    }
}

/// Why a skill press is refused on the client.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Refusal {
    Cooldown,
    Mana,
}

/// Whether a skill may be pressed at `now`: not before its cooldown ends, and not short of mana.
/// A max mana of 0 (none, or unknown) makes the skill free.
pub(crate) fn skill_ready(
    now: f32,
    cooldown_end: Option<f32>,
    mana: u32,
    max: u32,
    cost: u32,
) -> Result<(), Refusal> {
    if cooldown_end.is_some_and(|end| now < end) {
        return Err(Refusal::Cooldown);
    }
    if max > 0 && mana < cost {
        return Err(Refusal::Mana);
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

/// The skill in flight is over unless `running` (the running kit action's id) is its action, once
/// its start grace at `now` is past.
pub(super) fn end_unless_running(running: Option<u32>, now: f32) {
    if let Some(skill) = active() {
        if running != Some(skill.action_id) && now - skill.started_at > START_GRACE_SECONDS {
            set_active(None);
        }
    }
}

/// The skill in flight is spent: its hit was reported, or the server refused it.
pub(super) fn spend(skill_id: u32) {
    if let Some(mut skill) = active().filter(|skill| skill.skill_id == skill_id) {
        skill.reported = true;
        set_active(Some(skill));
    }
}

/// When skill `id`'s cooldown ends, if it has one.
pub(super) fn cooldown_end(id: u32) -> Option<f32> {
    live::with_var(COOLDOWN, |list: &mut Vec<SkillCooldown>| {
        list.iter()
            .find(|cooldown| cooldown.skill_id == id)
            .map(|cooldown| cooldown.ends_at)
    })
}

/// Skill `id`'s cooldown ends at `ends_at` (app seconds).
pub(super) fn set_cooldown(id: u32, ends_at: f32) {
    live::with_var(COOLDOWN, |list: &mut Vec<SkillCooldown>| {
        list.retain(|cooldown| cooldown.skill_id != id);
        list.push(SkillCooldown {
            skill_id: id,
            ends_at,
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

    /// A press waits out its cooldown and needs the mana; with no mana pool it is free.
    #[test]
    fn a_skill_is_ready_off_cooldown_with_the_mana() {
        assert_eq!(
            skill_ready(10.0, Some(12.0), 500, 1_000, 81),
            Err(Refusal::Cooldown)
        );
        assert_eq!(
            skill_ready(10.0, None, 80, 1_000, 81),
            Err(Refusal::Mana),
            "short of mana"
        );
        assert_eq!(skill_ready(10.0, None, 0, 0, 81), Ok(()), "no pool");
        assert_eq!(skill_ready(12.0, Some(12.0), 81, 1_000, 81), Ok(()));
        assert_eq!(skill_ready(10.0, None, 500, 1_000, 81), Ok(()));
    }
}
