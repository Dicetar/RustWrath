//! Creature projectiles aimed at us while Souls combat judges them (the `enemy_projectiles`
//! switch, `docs/architecture/souls-projectile-defence.md`).
//!
//! The server script holds each such hit when it lands and waits for our verdict. `benilla-souls`
//! raises [`IncomingBolts::judging`] while its link is up, and fills the tuning the server sends
//! (`BOLTS`). The core then flies a *straight* bolt at the spot we stood on at launch, drifting
//! toward us no faster than [`IncomingBolts::steer`] (`crate::entities::missile`), and reports
//! every arrival on us here as a [`BoltArrival`]. A *homing* bolt (an arcane spell, a listed
//! one) flies as stock and always reaches us; a spell with no projectile arrives at its GO
//! ([`note_instant_bolts`]). `benilla-souls` drains [`IncomingBolts::arrivals`] and judges them.

use std::collections::HashSet;

use bevy::prelude::*;

use crate::creature_anim::SpellGoTargets;
use crate::net::{Guid, SelfPlayer};

/// A straight bolt's aim drifts toward us at most this fast (yards a second) until the server
/// sends its own. ESTIMATE: a sidestep beats a slow bolt, not a fast arrow.
pub const DEFAULT_STEER_YARDS_PER_SECOND: f32 = 1.5;
/// A straight bolt landing farther than this from our body (its centre, at the attachment it
/// aims at) misses, yards. ESTIMATE.
pub const BOLT_HIT_RADIUS_YARDS: f32 = 1.0;
/// `Spell.dbc` School index of arcane: arcane spells home.
const SCHOOL_ARCANE: u32 = 6;

/// One creature projectile reaching the end of its flight at us.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BoltArrival {
    /// The caster's guid.
    pub caster: u64,
    pub spell_id: u32,
    /// It flew straight (a homing bolt or a spell with no projectile is `false`).
    pub straight: bool,
    /// It reached us: always for a homing one; a straight one when it landed within
    /// [`BOLT_HIT_RADIUS_YARDS`] of our body.
    pub near: bool,
}

/// The bridge between the core's flight and the Souls judge.
#[derive(Resource, Debug)]
pub struct IncomingBolts {
    /// Souls combat is on, its server link is up and `enemy_projectiles` is on: creature bolts at
    /// us are ours to judge.
    pub judging: bool,
    /// How fast a straight bolt's aim drifts toward us, yards a second.
    pub steer: f32,
    /// Spells that home whatever their school (the server's `BOLTS` list).
    pub homing: HashSet<u32>,
    /// Arrivals not yet judged.
    pub arrivals: Vec<BoltArrival>,
}

impl Default for IncomingBolts {
    fn default() -> Self {
        Self {
            judging: false,
            steer: DEFAULT_STEER_YARDS_PER_SECOND,
            homing: HashSet::new(),
            arrivals: Vec::new(),
        }
    }
}

impl IncomingBolts {
    /// Whether a projectile of this spell flies straight: it has one (Speed above 0), it is not
    /// arcane and it is not on the server's homing list.
    pub fn straight(&self, spell_id: u32, school: u32, speed: f32) -> bool {
        speed > 0.0 && school != SCHOOL_ARCANE && !self.homing.contains(&spell_id)
    }

    /// Back to "not judging", keeping the server's tuning.
    pub fn stop(&mut self) {
        self.judging = false;
        self.arrivals.clear();
    }
}

/// A creature's or a vehicle's guid (`HighGuid` 0xF130, 0xF150): the casters whose bolts the
/// server holds. Players, pets and objects stay stock.
pub fn is_creature_guid(guid: u64) -> bool {
    matches!(guid >> 48, 0xF130 | 0xF150)
}

/// A creature's harmful spell with no projectile that landed on us arrives at its GO: a homing
/// arrival, judged on the roll's timing alone. Ground-aimed and multi-target GOs are area spells,
/// which stay stock.
pub(crate) fn note_instant_bolts(
    mut gos: MessageReader<SpellGoTargets>,
    spells: Option<Res<crate::ui_action::Spells>>,
    guids: Query<&Guid>,
    me: Query<(), With<SelfPlayer>>,
    bolts: Option<ResMut<IncomingBolts>>,
) {
    let Some(mut bolts) = bolts else {
        gos.clear();
        return;
    };
    let judging = bolts.judging;
    for go in gos.read() {
        if !judging || go.dest.is_some() || go.hits.len() != 1 || !me.contains(go.hits[0]) {
            continue;
        }
        let Some(caster) = go.caster.and_then(|c| guids.get(c).ok()) else {
            continue;
        };
        if !is_creature_guid(caster.0) {
            continue;
        }
        let Some(display) = spells.as_deref().and_then(|s| s.catalog.get(go.spell_id)) else {
            continue;
        };
        if display.speed > 0.0 || !display.is_harmful() {
            continue;
        }
        bolts.arrivals.push(BoltArrival {
            caster: caster.0,
            spell_id: go.spell_id,
            straight: false,
            near: true,
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn arcane_listed_and_instant_spells_home_the_rest_fly_straight() {
        let mut bolts = IncomingBolts::default();
        assert!(bolts.straight(116, 4, 28.0), "a frostbolt flies straight");
        assert!(!bolts.straight(5143, SCHOOL_ARCANE, 20.0), "arcane homes");
        assert!(!bolts.straight(589, 5, 0.0), "no projectile is homing");
        bolts.homing.insert(116);
        assert!(!bolts.straight(116, 4, 28.0), "a listed spell homes");
    }

    #[test]
    fn only_creature_and_vehicle_guids_are_held() {
        assert!(is_creature_guid(0xF130_0000_0000_0001));
        assert!(is_creature_guid(0xF150_0000_0000_0001));
        assert!(!is_creature_guid(0x0000_0000_0000_0001), "a player");
        assert!(!is_creature_guid(0xF140_0000_0000_0001), "a pet");
    }
}
