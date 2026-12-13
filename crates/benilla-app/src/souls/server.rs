//! The Souls server link's inbox and the muted swings: the half of `benilla-souls`'s `server`
//! the core's chat handler ([`tap_addon`]) and animation driver ([`SwingMute`]) reach.

use std::collections::VecDeque;
use std::sync::Mutex;

use bevy::prelude::*;

/// The addon prefix of every message on the link.
pub const PREFIX: &str = "RWSOULS";
/// The inbox keeps at most this many unread messages.
const INBOX_CAP: usize = 256;

/// Inbound message bodies (the text after `RWSOULS\t`), filled by the chat handler.
#[cfg_attr(windows, link_section = ".data$live")]
static INBOX: Mutex<VecDeque<String>> = Mutex::new(VecDeque::new());

/// The addon prefix of the server-described effects (`benilla-souls`'s `sfx`).
pub const SFX_PREFIX: &str = "RWSFX";
/// The live-store name of the unread effect lines: a `Vec<String>` of the text after
/// `RWSFX\t`, filled here and emptied by `sfx::receive`. In the live store, not a static of its
/// own, so a live patch can add it and every later patch reads the same one.
pub const SFX_INBOX: &str = "souls.sfx.inbox";

/// Discard unread effects from the old world and clear the renderer before any new effects.
pub(crate) fn clear_world_effects() {
    crate::live::with_var::<Vec<String>, _>(SFX_INBOX, |inbox| {
        inbox.clear();
        inbox.push("CLEAR".to_owned());
    });
}

/// The addon prefix of the catalysts' lines (`rustwrath_souls_catalysts.lua`: spell slots).
pub const CAST_PREFIX: &str = "RWCAST";
/// The live-store name of the unread catalyst lines: a `Vec<String>` of the text after
/// `RWCAST\t`, filled here and emptied by `benilla-souls`'s `catalyst::cast_slots`.
pub const CAST_INBOX: &str = "souls.cast.inbox";
/// The live-store name of the Souls cast's walk: `true` while the player's own cast or channel
/// runs on a server that holds a walking cast (`catalyst::cast_slots` writes it every frame). The
/// player's gait is walk for as long as it is set (`player::walk`).
pub const FORCE_WALK: &str = "souls.cast.force_walk";
/// The same for a stance Ash held (Square Off, Unsheathe): written by the Souls drive every frame.
pub const STANCE_WALK: &str = "souls.skill.stance_walk";

/// Take an inbound addon text if it is the link's or an effect line: `true` when it was (the
/// chat log skips it). A catalyst line is copied for the cast module and passed on (`false`):
/// the UI layer's slot widget reads it as `CHAT_MSG_ADDON`.
pub fn tap_addon(text: &str) -> bool {
    if let Some(line) = text
        .strip_prefix(CAST_PREFIX)
        .and_then(|rest| rest.strip_prefix('\t'))
    {
        crate::live::with_var::<Vec<String>, _>(CAST_INBOX, |inbox| {
            if inbox.len() >= INBOX_CAP {
                inbox.remove(0);
            }
            inbox.push(line.to_owned());
        });
        return false;
    }
    if let Some(line) = text
        .strip_prefix(SFX_PREFIX)
        .and_then(|rest| rest.strip_prefix('\t'))
    {
        crate::live::with_var::<Vec<String>, _>(SFX_INBOX, |inbox| {
            if inbox.len() >= INBOX_CAP {
                // A world reset must reach the renderer even if the new world fills the inbox.
                let first_effect = usize::from(inbox.first().is_some_and(|line| line == "CLEAR"));
                inbox.remove(first_effect);
            }
            inbox.push(line.to_owned());
        });
        return true;
    }
    let Some(body) = text
        .strip_prefix(PREFIX)
        .and_then(|rest| rest.strip_prefix('\t'))
    else {
        return false;
    };
    if let Ok(mut inbox) = INBOX.lock() {
        if inbox.len() >= INBOX_CAP {
            inbox.pop_front();
        }
        inbox.push_back(body.to_owned());
    }
    true
}

/// Every unread message body, oldest first, taken out of the inbox.
pub fn drain_inbox() -> Vec<String> {
    INBOX
        .lock()
        .map(|mut inbox| inbox.drain(..).collect())
        .unwrap_or_default()
}

/// The bodies whose network swing animation is muted: ours while Souls combat is on (its swings
/// are the kit's clips, and the server's damage report would replay a stock swing over them), and
/// other Souls players' while their relayed actions play. Read by the animation driver.
#[derive(Resource, Default, Debug)]
pub struct SwingMute(pub Vec<Entity>);

impl SwingMute {
    pub fn muted(&self, entity: Entity) -> bool {
        self.0.contains(&entity)
    }
}

/// The Souls strike spells: a swing's main-hand and off-hand blows land as these, not as a melee
/// swing (`integrations/ale/rustwrath_souls.lua`, `strike_spell`).
pub const STRIKE_SPELL: u32 = 857602;
/// The off hand's strike spell.
pub const OFF_STRIKE_SPELL: u32 = 857603;
/// Live-store name of the strikes landed since the last [`strike_impacts`]
/// (`Vec<StrikeLanding>`).
pub const STRIKE_LANDINGS: &str = "souls.strike_landings";
/// No more notes than this wait; the oldest go first.
const STRIKE_LANDINGS_CAP: usize = 32;

/// `SMSG_SPELLNONMELEEDAMAGELOG`'s crit bit.
const SPELL_HIT_CRIT: u32 = 0x2;
/// The melee swing's `HitInfo` bits a strike's impact carries.
const HITINFO_AFFECTS_VICTIM: u32 = 0x2;
const HITINFO_LEFTSWING: u32 = 0x4;
const HITINFO_ABSORB: u32 = 0x20;
const HITINFO_CRITICAL: u32 = 0x80;
/// The swing's `VictimState` for a plain hit.
const VICTIM_HIT: u32 = 1;

crate::live_state! {
    /// A Souls strike's damage, as the server logged it (owner, 2026-12-07: "ER strikes produce
    /// no hit sound effects"). A swing used to land as a white melee hit, whose impact played
    /// the weapon's hit sound, the wound vocal and the blood; since the strike spell
    /// (2026-12-05) it lands as a spell, which plays none of that. The combat log notes each
    /// strike ([`note_strike_landing`]) and [`strike_impacts`] fires the melee impact for it,
    /// as the muted white hit still does.
    #[derive(Clone, Copy, Default, PartialEq, Debug)]
    pub struct StrikeLanding {
        pub attacker: u64,
        pub target: u64,
        pub damage: u32,
        /// The impact's melee `HitInfo`.
        pub hit_info: u32,
    }
}

/// The melee impact a strike spell's damage log stands for, or `None` for any other spell.
pub(crate) fn strike_landing(
    spell_id: u32,
    attacker: u64,
    target: u64,
    damage: u32,
    absorb: u32,
    spell_hit_info: u32,
    periodic: bool,
) -> Option<StrikeLanding> {
    if periodic || !matches!(spell_id, STRIKE_SPELL | OFF_STRIKE_SPELL) {
        return None;
    }
    let mut hit_info = HITINFO_AFFECTS_VICTIM;
    if spell_id == OFF_STRIKE_SPELL {
        hit_info |= HITINFO_LEFTSWING;
    }
    if spell_hit_info & SPELL_HIT_CRIT != 0 {
        hit_info |= HITINFO_CRITICAL;
    }
    if absorb > 0 && damage == 0 {
        hit_info |= HITINFO_ABSORB;
    }
    Some(StrikeLanding {
        attacker,
        target,
        damage,
        hit_info,
    })
}

/// Note a strike for [`strike_impacts`].
pub(crate) fn note_strike_landing(landing: StrikeLanding) {
    crate::live::with_var::<Vec<StrikeLanding>, _>(STRIKE_LANDINGS, |list| {
        if list.len() >= STRIKE_LANDINGS_CAP {
            list.remove(0);
        }
        list.push(landing);
    });
}

/// Live-store name of the units the player struck since the last
/// `benilla-souls` `targets::target_struck` (`Vec<u64>`): the guids of the player's own damage
/// logs (strikes, Ashes, catalyst spells, arrows and wand bolts the server landed) and of the
/// Souls melee hit test's struck units. With no lock-on, the nearest becomes the WoW target
/// (owner, 2026-12-11).
pub const SELF_STRUCK: &str = "souls.self_struck";
/// No more struck guids than this wait; the oldest go first.
const SELF_STRUCK_CAP: usize = 16;

/// Note that the player struck `target`, for the struck-unit selection ([`SELF_STRUCK`]).
pub fn note_self_struck(target: u64) {
    crate::live::with_var::<Vec<u64>, _>(SELF_STRUCK, |list| {
        if list.contains(&target) {
            return;
        }
        if list.len() >= SELF_STRUCK_CAP {
            list.remove(0);
        }
        list.push(target);
    });
}

/// Take the units noted since the last call ([`note_self_struck`]).
pub fn take_self_struck() -> Vec<u64> {
    if crate::live::var(SELF_STRUCK, Vec::<u64>::new()).is_empty() {
        return Vec::new();
    }
    crate::live::with_var::<Vec<u64>, _>(SELF_STRUCK, std::mem::take)
}

/// Note a damage log's target when the player dealt it and it landed: a direct (not periodic)
/// blow onto another unit that did some damage, or had it absorbed, blocked or resisted.
pub(crate) fn note_damage_log(
    self_guid: Option<u64>,
    attacker: u64,
    target: u64,
    landed: bool,
    periodic: bool,
) {
    if landed && !periodic && target != 0 && self_guid == Some(attacker) && attacker != target {
        note_self_struck(target);
    }
}

/// Live-store name of the bodies whose swings are Souls kit clips (`Vec<Entity>`): a
/// copy of [`SwingMute`] the combat sounds read, so a Souls swing whooshes though no melee swing
/// packet announced it ([`souls_swinger`]).
pub const SWING_BODIES: &str = "souls.swing_bodies";

/// Whether `entity`'s swings are Souls kit clips, which no melee swing packet announces.
pub(crate) fn souls_swinger(entity: Entity) -> bool {
    crate::live::var(SWING_BODIES, Vec::<Entity>::new()).contains(&entity)
}

/// Fire the melee impact of each strike noted since the last run: the attacker's weapon hit
/// sound, the victim's wound vocal, blood and flinch, as a landed white hit fires them. An
/// attacker not streamed plays from the victim. Also publish [`SWING_BODIES`]. Run in
/// `benilla-souls`'s combat pass.
pub fn strike_impacts(mute: Res<SwingMute>, mut commands: Commands) {
    let bodies = mute.0.clone();
    if crate::live::var(SWING_BODIES, Vec::<Entity>::new()) != bodies {
        crate::live::set_var(SWING_BODIES, bodies);
    }
    if crate::live::var(STRIKE_LANDINGS, Vec::<StrikeLanding>::new()).is_empty() {
        return;
    }
    let landings = crate::live::with_var::<Vec<StrikeLanding>, _>(STRIKE_LANDINGS, std::mem::take);
    commands.queue(move |world: &mut World| {
        let found: Vec<(Option<Entity>, Option<Entity>)> = {
            let Some(index) = world.get_resource::<crate::net::GuidIndex>() else {
                return;
            };
            landings
                .iter()
                .map(|l| {
                    (
                        index.0.get(&l.attacker).copied(),
                        index.0.get(&l.target).copied(),
                    )
                })
                .collect()
        };
        for (landing, (attacker, victim)) in landings.iter().zip(found) {
            let Some(attacker) = attacker.or(victim) else {
                continue;
            };
            world.write_message(crate::creature_anim::SwingImpact {
                swing: crate::creature_anim::SwingMessage {
                    attacker,
                    victim,
                    hit_info: landing.hit_info,
                    victim_state: VICTIM_HIT,
                    damage: landing.damage,
                    school: 0,
                    // The spell's own line and number are already shown.
                    displayed: false,
                    seq: 0,
                },
                text_only: false,
                natural: None,
                pos: None,
            });
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The catalysts' lines are copied for the Souls cast module and passed on, so the UI layer's
    /// `CHAT_MSG_ADDON` sees them too (`SpellSlots.xml`).
    #[test]
    fn a_cast_line_is_copied_and_passed_on() {
        crate::live::set_var::<Vec<String>>(CAST_INBOX, Vec::new());
        assert!(!tap_addon("RWCAST\tSLOTS\t2\t1\t0\t0:-,0:-"));
        let inbox = crate::live::var::<Vec<String>>(CAST_INBOX, Vec::new());
        assert_eq!(inbox, vec!["SLOTS\t2\t1\t0\t0:-,0:-".to_owned()]);
        assert!(!tap_addon("RWCASTX\tSLOTS"), "another prefix");
        assert_eq!(
            crate::live::var::<Vec<String>>(CAST_INBOX, Vec::new()).len(),
            1
        );
    }

    #[test]
    fn a_strike_logs_as_a_melee_impact() {
        let main = strike_landing(STRIKE_SPELL, 1, 2, 40, 0, 0, false).unwrap();
        assert_eq!(main.hit_info, HITINFO_AFFECTS_VICTIM);
        assert_eq!((main.attacker, main.target, main.damage), (1, 2, 40));
        let off = strike_landing(OFF_STRIKE_SPELL, 1, 2, 40, 0, SPELL_HIT_CRIT, false).unwrap();
        assert_eq!(
            off.hit_info,
            HITINFO_AFFECTS_VICTIM | HITINFO_LEFTSWING | HITINFO_CRITICAL
        );
        let soaked = strike_landing(STRIKE_SPELL, 1, 2, 0, 40, 0, false).unwrap();
        assert_ne!(soaked.hit_info & HITINFO_ABSORB, 0, "all absorbed");
        assert!(
            strike_landing(133, 1, 2, 40, 0, 0, false).is_none(),
            "any other spell"
        );
        assert!(
            strike_landing(STRIKE_SPELL, 1, 2, 40, 0, 0, true).is_none(),
            "a tick"
        );
    }
}
