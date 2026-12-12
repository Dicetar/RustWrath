//! Per-item weapon traits from the server (`integrations/ale/rustwrath_weapon_movesets.lua`,
//! design `docs/superpowers/specs/2026-12-09-weapon-movesets-design.md`).
//!
//! A `RWROW weapon_traits <guid> moveset=<key> moves=<slot>:<move>,...` row names the Souls
//! moveset type an item swings and the moves picked for its attack slots, keyed by item guid low.
//! [`crate::combat_kit`] reads `kits/moveset-{key}-{one|two}.kit` for a wielded item with a type
//! and swaps the picked moves in ([`apply_picks`]); an empty `moveset` is a row another system
//! keeps (a weapon-skills stone) and names no kit. Every other field of the row is kept as well
//! ([`WeaponTraits::fields`]) for the scripts that add their own.
//!
//! A static, not a resource, like [`crate::items`]' item data, so a hot patch keeps it.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

use benilla_combat_core::{Kit, KitAction};

use crate::live::LiveTable;

crate::live_state! {
    /// One item's server-sent traits.
    #[derive(Clone, Debug, Default, PartialEq, Eq)]
    pub(crate) struct WeaponTraits {
        /// The type key (`rapier`, `short-spear`, …); empty is "no moveset".
        pub(crate) moveset: String,
        /// `(slot, move)` picks: the slot's row swings the move's animation.
        pub(crate) moves: Vec<(String, String)>,
        /// Every field of the row, for scripts that add their own (`skill`, `attunement`); their
        /// readers come with those scripts.
        #[cfg_attr(not(test), allow(dead_code))]
        pub(crate) fields: BTreeMap<String, String>,
    }
}

impl WeaponTraits {
    /// The traits from a row's fields.
    pub(crate) fn from_fields<'a>(fields: impl IntoIterator<Item = (&'a str, &'a str)>) -> Self {
        let fields: BTreeMap<String, String> = fields
            .into_iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect();
        WeaponTraits {
            moveset: fields.get("moveset").cloned().unwrap_or_default(),
            moves: parse_moves(fields.get("moves").map_or("", String::as_str)),
            fields,
        }
    }
}

/// `Light2:Light4,Heavy1:Heavy2` as `(slot, move)` pairs; malformed parts are skipped.
pub(crate) fn parse_moves(text: &str) -> Vec<(String, String)> {
    text.split(',')
        .filter_map(|part| {
            let (slot, mv) = part.split_once(':')?;
            let (slot, mv) = (slot.trim(), mv.trim());
            (!slot.is_empty() && !mv.is_empty()).then(|| (slot.to_string(), mv.to_string()))
        })
        .collect()
}

#[cfg_attr(windows, link_section = ".data$live")]
static TRAITS: LiveTable<WeaponTraits> = LiveTable::new();
/// Set when a wielded item's row changes; the kit selection reloads on it ([`take_changed`]).
#[cfg_attr(windows, link_section = ".data$live")]
static CHANGED: AtomicBool = AtomicBool::new(false);

/// Store an item's traits (`guid` is the item guid low).
/// Flags a kit reload only when a wielded item's traits really changed: the login sweep sends a
/// row for every weapon in the bags and bank, and those need no reload. A row that comes before
/// the hands are known is picked up by [`set_wielded`]'s own change.
pub(crate) fn set_traits(guid: u32, traits: WeaponTraits) {
    let old = TRAITS.lock().insert(guid, traits.clone());
    if needs_reload(guid, wielded(), old.as_ref(), &traits) {
        CHANGED.store(true, Ordering::Release);
    }
}

/// Whether a row for `guid` changes what the hands swing: the item is wielded and its traits
/// differ from the stored ones.
fn needs_reload(
    guid: u32,
    (main, off): (u64, u64),
    old: Option<&WeaponTraits>,
    new: &WeaponTraits,
) -> bool {
    let in_hand = guid != 0 && (main as u32 == guid || off as u32 == guid);
    in_hand && old != Some(new)
}

/// The traits of the item `guid` (its low part is the key).
pub(crate) fn traits(guid: u64) -> Option<WeaponTraits> {
    if guid == 0 {
        return None;
    }
    TRAITS.lock().get(&(guid as u32)).cloned()
}

/// The item guids in the main and off hand, as the kit selection last saw them.
#[cfg_attr(windows, link_section = ".data$live")]
static WIELDED: Mutex<(u64, u64)> = Mutex::new((0, 0));

/// Record the wielded item guids; answers whether they changed.
pub(crate) fn set_wielded(main: u64, off: u64) -> bool {
    let mut wielded = WIELDED.lock().unwrap_or_else(|e| e.into_inner());
    let changed = *wielded != (main, off);
    *wielded = (main, off);
    changed
}

/// The main-hand and off-hand item guids ([`set_wielded`]); 0 is an empty hand.
pub(crate) fn wielded() -> (u64, u64) {
    *WIELDED.lock().unwrap_or_else(|e| e.into_inner())
}

/// Whether a wielded item's row changed since the last call.
pub(crate) fn take_changed() -> bool {
    CHANGED.swap(false, Ordering::AcqRel)
}

/// The item's moveset type, when it has one.
pub(crate) fn moveset_of(guid: u64) -> Option<WeaponTraits> {
    traits(guid).filter(|t| !t.moveset.is_empty())
}

/// The kit file of a type for a grip: `moveset-{key}-two.kit` in both hands, else `-one`.
pub(crate) fn moveset_kit_name(key: &str, both: bool) -> String {
    format!("moveset-{key}-{}.kit", if both { "two" } else { "one" })
}

/// The type's shown name: `curved-greatsword` → `Curved Greatsword`.
fn shown_name(key: &str) -> String {
    key.split('-')
        .map(|word| {
            let mut chars = word.chars();
            chars.next().map_or_else(String::new, |first| {
                first.to_uppercase().chain(chars).collect()
            })
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// The tooltip line of an item with a type: `Moveset: Rapier`, `(custom)` with picks.
pub(crate) fn tooltip_line(guid: u64) -> Option<String> {
    let t = moveset_of(guid)?;
    let custom = if t.moves.is_empty() { "" } else { " (custom)" };
    Some(format!("Moveset: {}{custom}", shown_name(&t.moveset)))
}

/// The charged form of a heavy row: `Heavy1` → `Heavy1Charge`.
const CHARGE_SUFFIX: &str = "Charge";

/// `kit` with each picked move in its slot: the slot's row keeps its id, name, kind and chain
/// links, and takes the move's animation, timing, hits, stamina, motion and turn data from the
/// kit as read. A heavy slot takes the move's charged row into its own charged row too, when both
/// have one. A pick whose slot or move the kit lacks leaves the slot as it is; a result that does
/// not validate gives the kit back unchanged.
pub(crate) fn apply_picks(kit: Kit, moves: &[(String, String)]) -> Kit {
    if moves.is_empty() {
        return kit;
    }
    let source = kit.clone();
    let mut out = kit;
    let mut swap = |slot: &str, mv: &str| {
        let Some(from) = source.action_named(mv) else {
            return false;
        };
        let Some(to) = out.actions.iter_mut().find(|a| a.name == slot) else {
            return false;
        };
        take_move(to, from);
        true
    };
    for (slot, mv) in moves {
        if slot == mv {
            continue;
        }
        if swap(slot, mv) {
            swap(
                &format!("{slot}{CHARGE_SUFFIX}"),
                &format!("{mv}{CHARGE_SUFFIX}"),
            );
        }
    }
    match out.validate() {
        Ok(()) => out,
        Err(error) => {
            bevy::log::warn!("souls kit: move picks do not fit {}: {error}", source.label);
            source
        }
    }
}

/// `to` swings `from`'s move, keeping its own place in the kit.
fn take_move(to: &mut KitAction, from: &KitAction) {
    to.source = from.source.clone();
    to.total = from.total;
    to.input_from = from.input_from;
    to.dodge_input_from = from.dodge_input_from;
    to.cancel = from.cancel;
    to.iframes = from.iframes;
    to.airborne = from.airborne;
    to.stamina = from.stamina;
    to.hits = from.hits.clone();
    to.charge = from.charge;
    to.no_turn = from.no_turn.clone();
    to.turn = from.turn.clone();
    to.motion = from.motion.clone();
}

#[cfg(test)]
mod tests {
    use super::*;

    const KIT: &str = "rustwrath-kit 1
label pick kit
frame_rate 30
action 1 light
  name Light1
  source a001
  total 30
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 10
  next_light 2
  next_heavy 3
  hit 8 11 1 1 5 0 0.2
end
action 2 light
  name Light2
  source a002
  total 40
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 12
  next_light 1
  hit 10 14 1 1 5 0 0.2
end
action 3 heavy
  name Heavy1Charge
  source a003
  total 50
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 20
  charge 3 5
  hit 20 24 1 1 5 0 0.2
end
action 4 heavy
  name Heavy1
  source a004
  total 45
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 20
  hit 18 22 1 1 5 0 0.2
end
action 5 heavy
  name Heavy2Charge
  source a005
  total 60
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 22
  charge 4 6
  hit 25 29 1 1 5 0 0.2
end
action 6 heavy
  name Heavy2
  source a006
  total 55
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 22
  hit 22 26 1 1 5 0 0.2
end
";

    fn kit() -> Kit {
        Kit::parse(KIT).expect("the pick kit reads")
    }

    fn named<'a>(kit: &'a Kit, name: &str) -> &'a KitAction {
        kit.action_named(name).expect(name)
    }

    #[test]
    fn moves_parse_from_the_row() {
        assert_eq!(
            parse_moves("Light2:Light4,Heavy1:Heavy2,bad,:x"),
            vec![
                ("Light2".to_string(), "Light4".to_string()),
                ("Heavy1".to_string(), "Heavy2".to_string())
            ]
        );
    }

    #[test]
    fn a_pick_swings_the_move_in_the_slots_place() {
        let out = apply_picks(kit(), &[("Light1".into(), "Light2".into())]);
        let slot = named(&out, "Light1");
        assert_eq!(slot.source, "a002", "the picked move's clip");
        assert_eq!(slot.total, named(&kit(), "Light2").total);
        assert_eq!(slot.hits, named(&kit(), "Light2").hits);
        assert_eq!(slot.id, named(&kit(), "Light1").id, "keeps its id");
        assert_eq!(
            slot.next_light,
            named(&kit(), "Light1").next_light,
            "keeps its chain"
        );
        assert_eq!(slot.next_heavy, named(&kit(), "Light1").next_heavy);
        assert_eq!(
            named(&out, "Light2").source,
            "a002",
            "the move's own row is untouched"
        );
    }

    #[test]
    fn a_heavy_pick_brings_its_charged_form() {
        let out = apply_picks(kit(), &[("Heavy1".into(), "Heavy2".into())]);
        assert_eq!(named(&out, "Heavy1").source, "a006");
        assert_eq!(named(&out, "Heavy1Charge").source, "a005");
        assert_eq!(
            named(&out, "Heavy1Charge").charge,
            named(&kit(), "Heavy2Charge").charge
        );
    }

    #[test]
    fn a_missing_move_or_slot_leaves_the_kit() {
        let out = apply_picks(
            kit(),
            &[
                ("Light1".into(), "CrouchAttack".into()),
                ("RunLight".into(), "Light2".into()),
            ],
        );
        assert_eq!(out, kit());
    }

    #[test]
    fn only_a_changed_wielded_row_reloads_the_kit() {
        let rapier = WeaponTraits::from_fields([("moveset", "rapier"), ("moves", "")]);
        let picked = WeaponTraits::from_fields([("moveset", "rapier"), ("moves", "Light1:Light2")]);
        let hands = (0x4000_0000_0000_0007, 9);
        assert!(
            needs_reload(7, hands, None, &rapier),
            "first row for the main hand"
        );
        assert!(
            needs_reload(9, hands, Some(&rapier), &picked),
            "off hand picks changed"
        );
        assert!(
            !needs_reload(7, hands, Some(&rapier), &rapier),
            "same row again"
        );
        assert!(
            !needs_reload(8, hands, None, &rapier),
            "a weapon in the bags"
        );
        assert!(!needs_reload(0, (0, 0), None, &rapier), "empty hands");
    }

    #[test]
    fn an_empty_moveset_names_no_kit_and_no_tooltip() {
        set_traits(
            910_001,
            WeaponTraits::from_fields([("moveset", ""), ("moves", ""), ("skill", "3")]),
        );
        assert!(moveset_of(910_001).is_none());
        assert!(tooltip_line(910_001).is_none());
        assert_eq!(traits(910_001).unwrap().fields["skill"], "3");
        set_traits(
            910_002,
            WeaponTraits::from_fields([
                ("moveset", "curved-greatsword"),
                ("moves", "Light1:Light2"),
            ]),
        );
        assert_eq!(
            tooltip_line(910_002).as_deref(),
            Some("Moveset: Curved Greatsword (custom)")
        );
        assert_eq!(moveset_kit_name("rapier", true), "moveset-rapier-two.kit");
    }
}
