//! The weapon-skill and attunement catalog from the server
//! (`integrations/ale/`, design `docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md`).
//!
//! `RWROW weapon_skill <id> name= clip= cd= desc= kind= pose=` rows name a skill (`cd` in ms,
//! `pose` "1" when the skill holds a pose), and `RWROW weapon_attunement <id> name= desc=` rows
//! name an attunement. A weapon's `weapon_traits` row carries its `skill` and `attunement` ids
//! ([`crate::weapon_traits::WeaponTraits::fields`]); this module resolves them for the tooltips
//! and for the Souls combat code.
//!
//! Statics, not resources, like [`crate::weapon_traits`], so a hot patch keeps them.

use std::collections::BTreeMap;
use std::sync::Mutex;

/// One weapon skill from its catalog row.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SkillInfo {
    pub id: u32,
    pub name: String,
    /// The animation clip the skill plays.
    pub clip: String,
    /// The cooldown in milliseconds.
    pub cd_ms: u32,
    pub desc: String,
    /// Whether the skill holds a pose (a missing `pose` field is false).
    pub pose: bool,
}

static SKILLS: Mutex<BTreeMap<u32, SkillInfo>> = Mutex::new(BTreeMap::new());
/// Attunement id to `(name, desc)`.
static ATTUNEMENTS: Mutex<BTreeMap<u32, (String, String)>> = Mutex::new(BTreeMap::new());

/// Store a skill row's fields; the id is the row id.
pub(crate) fn set_skill<'a>(id: u32, fields: impl IntoIterator<Item = (&'a str, &'a str)>) {
    let mut info = SkillInfo {
        id,
        ..Default::default()
    };
    for (key, value) in fields {
        match key {
            "name" => info.name = value.to_string(),
            "clip" => info.clip = value.to_string(),
            "cd" => info.cd_ms = value.trim().parse().unwrap_or(0),
            "desc" => info.desc = value.to_string(),
            "pose" => info.pose = value.trim() == "1",
            _ => {}
        }
    }
    SKILLS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(id, info);
}

/// Store an attunement row; the id is the row id.
pub(crate) fn set_attunement(id: u32, name: &str, desc: &str) {
    ATTUNEMENTS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(id, (name.to_string(), desc.to_string()));
}

/// The skill with this id, when its row has arrived.
pub fn skill(id: u32) -> Option<SkillInfo> {
    SKILLS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&id)
        .cloned()
}

/// The attunement's name, when its row has arrived.
pub fn attunement_name(id: u32) -> Option<String> {
    ATTUNEMENTS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&id)
        .map(|(name, _)| name.clone())
}

/// A positive id from a traits field; 0, empty or malformed is none.
fn field_id(guid: u64, key: &str) -> Option<u32> {
    let traits = crate::weapon_traits::traits(guid)?;
    traits
        .fields
        .get(key)?
        .trim()
        .parse::<u32>()
        .ok()
        .filter(|id| *id != 0)
}

/// The skill of the item `guid`, from its traits row.
pub(crate) fn skill_of(guid: u64) -> Option<SkillInfo> {
    skill(field_id(guid, "skill")?)
}

/// The skill of the wielded main hand (`hand_off` false) or off hand weapon.
pub fn held_skill(hand_off: bool) -> Option<SkillInfo> {
    let (main, off) = crate::weapon_traits::wielded();
    skill_of(if hand_off { off } else { main })
}

/// Tooltip lines of an item: `Skill: Flame Slash`, `Attunement: Fire`. An id whose catalog row
/// is unknown shows no line.
pub(crate) fn tooltip_lines(guid: u64) -> Vec<String> {
    let mut lines = Vec::new();
    if let Some(info) = skill_of(guid) {
        lines.push(format!("Skill: {}", info.name));
    }
    if let Some(name) = field_id(guid, "attunement").and_then(attunement_name) {
        lines.push(format!("Attunement: {name}"));
    }
    lines
}

/// The mana a skill costs: 8% of the pool (floored), 1, and 1 per 5 levels. The server's Lua
/// uses the same formula.
pub fn skill_cost(max_mana: u32, level: u32) -> u32 {
    (max_mana as f64 * 0.08).floor() as u32 + 1 + level / 5
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::weapon_traits::{set_traits, WeaponTraits};

    #[test]
    fn a_skill_row_stores_name_clip_and_cooldown() {
        set_skill(
            7001,
            [
                ("name", "Flame Slash"),
                ("clip", "a_fire"),
                ("cd", "8000"),
                ("desc", "A burning cut."),
                ("kind", "melee"),
                ("pose", "1"),
            ],
        );
        let info = skill(7001).expect("stored");
        assert_eq!(info.name, "Flame Slash");
        assert_eq!(info.clip, "a_fire");
        assert_eq!(info.cd_ms, 8000);
        assert_eq!(info.desc, "A burning cut.");
        assert!(info.pose);
        set_skill(7002, [("name", "Plain"), ("cd", "1000")]);
        assert!(!skill(7002).unwrap().pose, "a missing pose is false");
    }

    #[test]
    fn tooltip_lines_name_the_skill_and_attunement() {
        set_skill(6, [("name", "Flame Slash"), ("cd", "5000")]);
        set_attunement(6, "Fire", "Burns.");
        set_traits(
            7010,
            WeaponTraits::from_fields([("moveset", ""), ("skill", "6"), ("attunement", "6")]),
        );
        assert_eq!(
            tooltip_lines(7010),
            vec![
                "Skill: Flame Slash".to_string(),
                "Attunement: Fire".to_string()
            ]
        );
    }

    #[test]
    fn an_unknown_id_shows_no_line() {
        set_traits(
            7011,
            WeaponTraits::from_fields([("skill", "987654"), ("attunement", "987654")]),
        );
        assert!(tooltip_lines(7011).is_empty());
        set_traits(7012, WeaponTraits::from_fields([("skill", "0")]));
        assert!(tooltip_lines(7012).is_empty(), "0 is none");
        assert!(tooltip_lines(7013).is_empty(), "no traits row");
    }

    #[test]
    fn the_cost_follows_the_servers_formula() {
        assert_eq!(skill_cost(900, 80), 89);
        assert_eq!(skill_cost(0, 1), 1);
    }
}
