//! Catalysts and spell slots (owner, 2026-12-09/10; design
//! `docs/superpowers/specs/2026-12-09-souls-catalysts-spellcasting-design.md`).
//!
//! A staff in the main hand, or a wand while the ranged stance is drawn, is a catalyst: the heavy
//! press casts the selected spell slot as the stock `CMSG_CAST_SPELL`, so the server keeps the
//! spell's own cast time, cost, cooldown and effect. The slots are the server's
//! (`rustwrath_souls_catalysts.lua`, prefix `RWCAST`): it sends `SLOTS <count> <selected>
//! <catalyst> <id:kind,...>` and `WALKCAST <0|1>`, and stores the selection the cycle key
//! (`[live] spell_cycle_key`, `T`) sends as `SELECT <n>`. The UI layer draws the slot
//! (`SpellSlots.xml`) from the same lines.
//!
//! Souls rules on top of the cast: a roll cancels it ([`super::input`] raises
//! [`ROLLED`]), no light swing or sprint starts during it, and moving is held still
//! ([`super::drive`]) until the server holds a walking cast (`WALKCAST 1`, the S03-01 build); then
//! the gait is walk for as long as the cast runs (`player::walk`, [`FORCE_WALK`]).
//!
//! The press reaches here through the live store, set by [`super::input::souls_input`] (it runs
//! first in the dispatcher) when [`wants_cast`] says the heavy is a cast.

use benilla_world::view::WorldCamera;
use bevy::prelude::*;

use super::input::KeyRead;
use super::server::SoulsLink;
use super::targets::{attackable, Units};
use super::{souls_on, ErControls, SoulsConfig, SoulsState};
use crate::combat_mode::CombatModeView;
use crate::creature_anim::{Casting, Wielded};
use crate::names::NameCache;
use crate::net::{ChatKind, ClientCommand, NetCommands, ObjectStore, SelfGuid, SelfPlayer};
use crate::player::Player;
use crate::query_cache::Ask;
use crate::target::{RelationWorld, Selection};
use crate::ui_script::UiKeyboardCapture;
use benilla_app::souls::bolts;
use benilla_app::souls::server::{CAST_INBOX, CAST_PREFIX, FORCE_WALK};

/// The live-store names this module and its neighbours share.
pub(super) const SLOTS: &str = "souls.cast.slots";
/// `true` for one frame: the heavy press is a cast ([`super::input`] sets it).
pub(super) const PRESS: &str = "souls.cast.press";
/// `true` for one frame: a roll was accepted ([`super::input`] sets it); a running cast ends.
pub(super) const ROLLED: &str = "souls.cast.rolled";
const CASTING: &str = "souls.cast.casting";
/// `true` for the frame after a cast press: the cast is sent then, after the stop (or the walk)
/// the held press brings on has gone out, as a stock server refuses a cast begun while running.
const PENDING: &str = "souls.cast.pending";
const WALKCAST: &str = "souls.cast.walkcast";
const IN_HAND: &str = "souls.cast.in_hand";
/// The self guid the `HELLO` went out for, so a relog says it again.
const HELLO_FOR: &str = "souls.cast.hello_for";

/// The most slots a character can have (Memory Stones).
const MAX_SLOTS: u8 = 10;
/// A ground spell with no unit chosen lands where the camera's line meets the scenery, within
/// this many yards of the camera.
const GROUND_REACH_YARDS: f32 = 45.0;
/// A cast with nobody or nowhere to take it flashes the stamina bar this long, as a refused press.
const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// `ItemClass` weapon, subclasses staff and wand.
const WEAPON: u8 = 2;
const STAFF: u8 = 10;
const WAND: u8 = 19;

/// Where a slotted spell goes (the server's `kind` letter).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum Kind {
    /// `h`: a harmful unit.
    Harm,
    /// `f`: a friendly unit, else the caster.
    Help,
    /// `g`: a point on the ground.
    Ground,
    /// `s` or `-`: no target (the caster, an area around it, or an empty slot).
    #[default]
    NoTarget,
}

impl Kind {
    fn parse(letter: &str) -> Option<Self> {
        Some(match letter {
            "h" => Kind::Harm,
            "f" => Kind::Help,
            "g" => Kind::Ground,
            "s" | "-" => Kind::NoTarget,
            _ => return None,
        })
    }
}

benilla_app::live_state! {
    /// The slots as the server last sent them (with the selection moved at once by the cycle key).
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(super) struct Slots {
        pub(super) count: u8,
        /// 1-based; 0 before the first `SLOTS`.
        pub(super) selected: u8,
        /// The server's own catalyst flag (Souls mode and a staff or wand worn).
        pub(super) catalyst: bool,
        /// `count` entries; an empty slot is spell 0.
        pub(super) spells: Vec<(u32, Kind)>,
    }
}

impl benilla_app::live::LiveValue for Kind {}

/// One line of the `RWCAST` channel.
#[derive(Clone, Debug, PartialEq)]
pub(super) enum Inbound {
    Slots(Slots),
    WalkCast(bool),
}

/// A `RWCAST` body (the text after the prefix); `None` for anything malformed, so the state the
/// last good line gave stays.
pub(super) fn parse(body: &str) -> Option<Inbound> {
    let mut fields = body.split('\t');
    match fields.next()? {
        "SLOTS" => {
            let count: u8 = fields.next()?.parse().ok()?;
            let selected: u8 = fields.next()?.parse().ok()?;
            let catalyst = match fields.next()? {
                "1" => true,
                "0" => false,
                _ => return None,
            };
            if count == 0 || count > MAX_SLOTS || selected == 0 || selected > count {
                return None;
            }
            let list = fields.next().unwrap_or("");
            let mut spells = Vec::with_capacity(usize::from(count));
            for entry in list.split(',').filter(|entry| !entry.is_empty()) {
                let (id, kind) = entry.split_once(':')?;
                spells.push((id.parse().ok()?, Kind::parse(kind)?));
            }
            if spells.len() != usize::from(count) || fields.next().is_some() {
                return None;
            }
            Some(Inbound::Slots(Slots {
                count,
                selected,
                catalyst,
                spells,
            }))
        }
        "WALKCAST" => Some(Inbound::WalkCast(fields.next()? == "1")),
        _ => None,
    }
}

impl Slots {
    /// The selected slot's spell, when it holds one.
    fn selected_spell(&self) -> Option<(u32, Kind)> {
        let index = usize::from(self.selected.checked_sub(1)?);
        self.spells.get(index).copied().filter(|&(id, _)| id != 0)
    }
}

/// The next filled slot after the selected one, wrapping round; `None` when every slot is empty.
pub(super) fn next_filled(slots: &Slots) -> Option<u8> {
    let count = slots.spells.len();
    if count == 0 {
        return None;
    }
    let from = usize::from(slots.selected.max(1)) - 1;
    (1..=count)
        .map(|step| (from + step) % count)
        .find(|&index| slots.spells[index].0 != 0)
        .map(|index| index as u8 + 1)
}

/// Whether a heavy press casts: a catalyst in hand and a spell in the selected slot.
pub(super) fn wants(slots: &Slots, in_hand: bool) -> bool {
    in_hand && slots.selected_spell().is_some()
}

/// Where a cast goes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) enum Target {
    Unit(u64),
    Ground,
    SelfCast,
    /// A harmful spell with nobody to take it: nothing is sent.
    None,
}

/// The target of a `kind` spell: a harmful one takes the lock, else a hostile WoW target, else the
/// hip assist's pick; a helpful one a friendly WoW target, else the caster. `target` is the WoW
/// target and whether we may attack it.
pub(super) fn cast_target(
    kind: Kind,
    lock: Option<u64>,
    target: Option<(u64, bool)>,
    hip: Option<u64>,
) -> Target {
    match kind {
        Kind::Harm => lock
            .or_else(|| target.filter(|&(_, hostile)| hostile).map(|(guid, _)| guid))
            .or(hip)
            .map_or(Target::None, Target::Unit),
        Kind::Help => target
            .filter(|&(_, hostile)| !hostile)
            .map_or(Target::SelfCast, |(guid, _)| Target::Unit(guid)),
        Kind::Ground => Target::Ground,
        Kind::NoTarget => Target::SelfCast,
    }
}

/// Whether the player's own cast holds the body: a cast with a cast time, or a channel.
pub(super) fn hold(cast: Option<u32>, channel: u32) -> bool {
    cast.is_some_and(|spell| spell != 0) || channel != 0
}

/// Whether a heavy press now is a cast (last frame's catalyst and slots).
pub(super) fn wants_cast() -> bool {
    let slots = benilla_app::live::var(SLOTS, Slots::default());
    wants(&slots, benilla_app::live::var(IN_HAND, false))
}

/// Whether the player's own cast or channel runs (last frame's reading), or a cast press waits to
/// be sent ([`PENDING`]).
pub(super) fn casting() -> bool {
    benilla_app::live::var(CASTING, false) || benilla_app::live::var(PENDING, false)
}

/// Whether the server holds a walking cast.
pub(super) fn walkcast() -> bool {
    benilla_app::live::var(WALKCAST, false)
}

/// The catalyst in hand: a staff in the main hand out of the ranged stance, or a wand in it.
fn in_hand(wielded: &Wielded, ranged_stance: bool) -> bool {
    if ranged_stance {
        wielded.ranged == Some((WEAPON, WAND))
    } else {
        wielded.armed_main() == Some((WEAPON, STAFF))
    }
}

/// The slots: read the server, cycle, cast, cancel on a roll, and hold or walk the body.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn cast_slots(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<ErControls>,
    ),
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    time: Res<Time>,
    mut souls: ResMut<SoulsState>,
    link: Res<SoulsLink>,
    player: Res<Player>,
    ids: (
        Res<SelfGuid>,
        Option<Res<NameCache>>,
        Option<Res<NetCommands>>,
    ),
    me: Query<(&Wielded, &ObjectStore, Option<&Casting>), With<SelfPlayer>>,
    aim: (Units, RelationWorld, Res<Selection>),
    camera: Query<&GlobalTransform, With<WorldCamera>>,
    scenery: bolts::Scenery,
) {
    use benilla_app::live::{set_var, var, with_var};
    let (self_guid, names, net) = ids;
    // Read the server's lines in any mode: the slots are kept for when the mode comes on.
    let lines = with_var::<Vec<String>, _>(CAST_INBOX, std::mem::take);
    for line in lines {
        match parse(&line) {
            Some(Inbound::Slots(slots)) => set_var(SLOTS, slots),
            Some(Inbound::WalkCast(on)) => set_var(WALKCAST, on),
            None => debug!("souls cast: unreadable {line:?}"),
        }
    }
    let rolled = var(ROLLED, false);
    // A press is held a frame ([`PENDING`]): the feet plant (or the walk goes on) first, and the
    // cast goes out the next frame. A roll drops it.
    let pressed = var(PRESS, false) && !rolled;
    let press = var(PENDING, false) && !rolled;
    set_var(PRESS, false);
    set_var(ROLLED, false);
    set_var(PENDING, pressed);
    let Ok((wielded, store, cast)) = me.single() else {
        // Out of the world (a relog, a loading screen): the next entry says HELLO again.
        set_var(CASTING, false);
        set_var(PENDING, false);
        set_var(FORCE_WALK, false);
        set_var(HELLO_FOR, 0u64);
        set_var(WALKCAST, false);
        return;
    };
    if !souls_on(&view) {
        set_var(CASTING, false);
        set_var(PENDING, false);
        set_var(IN_HAND, false);
        set_var(FORCE_WALK, false);
        // The mode's next start says HELLO again, and the server answers WALKCAST anew.
        set_var(HELLO_FOR, 0u64);
        set_var(WALKCAST, false);
        return;
    }
    let channel = store.0.unit_channel_spell();
    let cast_spell = cast.map(|cast| cast.spell_id);
    let holding = hold(cast_spell, channel);
    set_var(CASTING, holding);
    set_var(IN_HAND, in_hand(wielded, souls.ranged));
    set_var(FORCE_WALK, (holding || pressed) && walkcast());

    // The line to ourselves, by name, as the Souls link sends.
    let own_name = self_guid.0.and_then(|guid| {
        names
            .as_deref()?
            .resolve_player(guid, Ask::Read)
            .map(str::to_owned)
    });
    let send = |command: ClientCommand| {
        if let Some(net) = net.as_deref() {
            if net.0.send(command).is_err() {
                debug!("souls cast: not connected");
            }
        }
    };
    let say = |text: String| {
        if let Some(name) = own_name.as_ref() {
            send(ClientCommand::Chat {
                kind: ChatKind::Whisper,
                target: Some(name.clone()),
                text: format!("{CAST_PREFIX}\t{text}"),
                language: Some(u32::MAX),
            });
        }
    };
    // Once per character in the world, while the server script answers the link; a link that
    // drops (a relog, the server script reloaded) is greeted again when it comes back.
    if !link.reporting() {
        set_var(HELLO_FOR, 0u64);
    } else if own_name.is_some() {
        let guid = self_guid.0.unwrap_or(0);
        if var(HELLO_FOR, 0u64) != guid {
            say("HELLO".to_owned());
            set_var(HELLO_FOR, guid);
        }
    }

    // A roll ends the cast.
    if rolled && holding {
        if channel != 0 {
            send(ClientCommand::CancelChannelling {
                spell_id: channel,
                trace: None,
            });
        } else if let Some(spell_id) = cast_spell {
            send(ClientCommand::CancelCast {
                spell_id,
                trace: None,
            });
        }
        info!("souls cast: rolled out of the cast");
    }

    let (keys, mouse, capture, er) = raw;
    let input = KeyRead::new(&keys, &mouse, &capture, &er).without_chords(&config);
    let cycle = config.live_key("spell_cycle_key", super::config::SPELL_CYCLE_KEY);
    if input.key_just_pressed(cycle) {
        let mut slots = var(SLOTS, Slots::default());
        if let Some(next) = next_filled(&slots) {
            slots.selected = next;
            say(format!("SELECT\t{next}"));
            set_var(SLOTS, slots);
        }
    }

    if !press {
        return;
    }
    let slots = var(SLOTS, Slots::default());
    let Some((spell_id, kind)) = slots.selected_spell() else {
        return;
    };
    let (units, relations, selection) = aim;
    let guid_of = |entity: Entity| units.get(entity).ok().map(|(_, guid, _, _)| guid.0);
    let feet_of = |entity: Entity| units.get(entity).ok().map(|(.., at)| at.translation());
    let lock = souls.lock.and_then(guid_of);
    let target = selection.target.and_then(|entity| {
        let (_, guid, store, _) = units.get(entity).ok()?;
        Some((guid.0, attackable(&relations, guid.0, store)))
    });
    let cam = camera.single().ok();
    // From the hip: the assist zone at the screen's centre, as a bow's shot from the hip.
    let hip = (kind == Kind::Harm && lock.is_none() && target.is_none_or(|(_, hostile)| !hostile))
        .then(|| {
            let cam = cam?;
            let bodies = super::ranged::aim_bodies(
                &units,
                &relations,
                player.pos,
                config.live_number("shot_range", super::ranged::RANGE_YARDS),
            );
            super::ranged::hip_pick(
                cam.translation(),
                cam.rotation(),
                super::ranged::hip_zone(&config),
                bodies.into_iter(),
            )
        })
        .flatten();
    let command = match cast_target(kind, lock, target, hip) {
        Target::Unit(guid) => ClientCommand::CastSpell {
            spell_id,
            target: Some(guid),
            trace: None,
        },
        // A helpful spell names the caster outright; a spell with no target names nobody.
        Target::SelfCast => ClientCommand::CastSpell {
            spell_id,
            target: (kind == Kind::Help).then_some(self_guid.0).flatten(),
            trace: None,
        },
        Target::Ground => {
            // The lock's feet, else the WoW target's, else where the camera's line meets the
            // scenery.
            let at = souls
                .lock
                .and_then(feet_of)
                .or_else(|| selection.target.and_then(feet_of))
                .or_else(|| {
                    let cam = cam?;
                    let from = cam.translation();
                    scenery.struck(from, from + *cam.forward() * GROUND_REACH_YARDS)
                });
            let Some(at) = at else {
                info!("souls cast: spell {spell_id} needs a place on the ground in sight");
                souls.refused_until = time.elapsed_secs() + REFUSAL_FLASH_SECONDS;
                return;
            };
            ClientCommand::CastSpellAtDest {
                spell_id,
                dest: benilla_assets::coords::bevy_to_wow(at),
                trace: None,
            }
        }
        Target::None => {
            info!("souls cast: spell {spell_id} has nobody to take it");
            souls.refused_until = time.elapsed_secs() + REFUSAL_FLASH_SECONDS;
            return;
        }
    };
    info!(
        "souls cast: slot {} spell {spell_id} ({kind:?})",
        slots.selected
    );
    send(command);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn slots(selected: u8, ids: &[u32]) -> Slots {
        Slots {
            count: ids.len() as u8,
            selected,
            catalyst: true,
            spells: ids
                .iter()
                .map(|&id| (id, if id == 0 { Kind::NoTarget } else { Kind::Harm }))
                .collect(),
        }
    }

    #[test]
    fn parse_reads_slots() {
        assert_eq!(
            parse("SLOTS\t3\t2\t1\t133:h,0:-,2061:f"),
            Some(Inbound::Slots(Slots {
                count: 3,
                selected: 2,
                catalyst: true,
                spells: vec![(133, Kind::Harm), (0, Kind::NoTarget), (2061, Kind::Help)],
            }))
        );
        assert_eq!(parse("WALKCAST\t1"), Some(Inbound::WalkCast(true)));
        assert_eq!(parse("WALKCAST\t0"), Some(Inbound::WalkCast(false)));
    }

    #[test]
    fn parse_rejects_malformed_slots() {
        for bad in [
            "SLOTS\t3\t2\t1",
            "SLOTS\tx\t2\t1\t133:h,0:-,2061:f",
            "SLOTS\t2\t1\t1\t133:h,0:-,2061:f",
            "SLOTS\t11\t1\t1\t0:-,0:-,0:-,0:-,0:-,0:-,0:-,0:-,0:-,0:-,0:-",
            "SLOTS\t2\t3\t1\t133:h,0:-",
            "SLOTS\t2\t1\t1\t133:q,0:-",
            "SLOTS\t2\t1\t2\t133:h,0:-",
            "NOPE",
        ] {
            assert_eq!(parse(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn next_filled_skips_empties_and_wraps() {
        assert_eq!(next_filled(&slots(3, &[133, 0, 2061])), Some(1));
        assert_eq!(next_filled(&slots(1, &[133, 0, 2061])), Some(3));
        assert_eq!(next_filled(&slots(1, &[0, 0])), None);
        assert_eq!(next_filled(&slots(1, &[133, 0])), Some(1), "the only one");
    }

    #[test]
    fn heavy_casts_only_a_filled_slot() {
        assert!(!wants(&slots(1, &[133, 0]), false), "no catalyst");
        assert!(!wants(&slots(2, &[133, 0]), true), "an empty slot");
        assert!(!wants(&Slots::default(), true), "no slots yet");
        assert!(wants(&slots(1, &[133, 0]), true));
    }

    #[test]
    fn target_choice() {
        assert_eq!(
            cast_target(Kind::Harm, Some(1), Some((2, true)), Some(3)),
            Target::Unit(1)
        );
        assert_eq!(
            cast_target(Kind::Harm, None, Some((2, true)), Some(3)),
            Target::Unit(2)
        );
        assert_eq!(
            cast_target(Kind::Harm, None, Some((2, false)), Some(3)),
            Target::Unit(3)
        );
        assert_eq!(cast_target(Kind::Harm, None, None, None), Target::None);
        assert_eq!(
            cast_target(Kind::Help, Some(1), Some((2, false)), None),
            Target::Unit(2)
        );
        assert_eq!(
            cast_target(Kind::Help, None, Some((2, true)), None),
            Target::SelfCast
        );
        assert_eq!(
            cast_target(Kind::Ground, Some(1), None, None),
            Target::Ground
        );
        assert_eq!(
            cast_target(Kind::NoTarget, None, None, None),
            Target::SelfCast
        );
    }

    #[test]
    fn cast_hold_follows_the_cast_only() {
        assert!(hold(Some(133), 0));
        assert!(hold(None, 5143));
        assert!(!hold(None, 0));
        assert!(!hold(Some(0), 0));
    }
}
