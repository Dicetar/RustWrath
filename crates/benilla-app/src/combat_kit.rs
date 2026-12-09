//! The local player's Souls kit: the Elden Ring moveset's timings, read from a local file and
//! compiled into the prediction engine's table in place of the stock-clip profiles (work plan
//! step E, loaded; `docs/architecture/souls-combat-client-authority.md`).
//!
//! **The file.** `benilla-config/combat/player.kit` ([`crate::local_state::player_kit_path`]), in
//! the `rustwrath-kit 1` format ([`Kit`]). The owner makes it with `import_kit` from data they
//! generated from their own copy of the game; it is never committed. It is read at startup and
//! again on an equipped main-hand subclass change or Experimental request (`F10`), so a new kit takes effect without a
//! restart. No file, or one that does not read or compile, leaves the stock-clip profiles in
//! place, and the reason is logged.
//!
//! **The weapon.** The weapon fought with ([`fighting_weapon`]: the main hand, else the ranged
//! slot, else the fists) picks `kits/{name}.kit` from `scripts/combat-kits.csv`, which maps every
//! WoW weapon subclass to an Elden Ring moveset. An item the server gave a moveset
//! ([`crate::weapon_traits`], `RWROW weapon_traits`) swings `kits/moveset-{key}-{one|two}.kit`
//! instead, with the moves picked by its Moveset Stone swapped in; without that file the subclass
//! kit stands in. An orb in the off hand swings the Torch's left-hand chain.
//!
//! **The grip** ([`PlayerKit::switch_grip`], the Souls grip chords). As in Elden Ring any weapon
//! is held in one hand or in both. A one-handed weapon in both hands swings its
//! `kits/{name}-twohand.kit`, the same weapon's two-handed moveset, with the server's two-hand
//! damage bonus; a two-handed weapon in one hand swings its `kits/{name}-onehand.kit`. The
//! left-hand weapon can be the one held in both hands: its kit is the moveset, every swing is the
//! off hand's, and the right-hand weapon is put away ([`PlayerKit::grip_stow`]).
//!
//! **Dual wielding** ([`PlayerKit::dual_wielding`]): a weapon in each hand, each held in
//! one hand. Two weapon types swing the off weapon's own left-hand chain, its kit's `LeftLight…`
//! rows merged into the main kit ([`with_left_hand`]); the same type is power stance, the main
//! kit's own `PairedLight…` rows first ([`PlayerKit::power_stance`]).
//!
//! **Presses** ([`resolve_press`]). A light press continues the running action's chain (its
//! `next_light`: the next light, or a roll's or backstep's attack) and otherwise opens with
//! `Light1`. A dodge press rolls in the held direction, forward and back before a strafe, and
//! backsteps with no direction held, as the donor does without lock-on.
//!
//! **Stamina** ([`engine_stamina`]). The engine counts whole points per tick. The kit's costs and
//! bar are scaled by [`STAMINA_SCALE`] so the reference's regeneration, 45 points a second, is a
//! whole number per tick at the compile rate. Nothing displays the bar, so the scale is not
//! visible.
//!
//! **Not driven yet.** The clips are the WoW rig's own Dodge and swing until the retarget (step
//! F) plays each action's `source`. Root motion, turn locks, hits after the first, per-hit
//! stamina timing, the charge window, heavy presses and guard are carried in the kit and not
//! used.

use std::collections::HashMap;

use benilla_combat_core::{
    ActionId, ActionKind, ActionRevision, ActionTable, Kit, KitAction, KitError, Milli,
    StaminaConfig, TickRate,
};
use bevy::prelude::*;

use crate::creature_anim::{move_flags, ITEM_CLASS_WEAPON};

/// Kit stamina points become this many engine points: 45 points a second at 100 Hz is 9 a tick.
pub const STAMINA_SCALE: i32 = 20;
/// Regeneration in kit points a second. The Elden Ring reference's own estimate (its
/// `STAMINA_REGEN`, marked ESTIMATE there), taken as project policy, not extracted data.
const REGEN_PER_SECOND: u64 = 45;
/// The action a light press opens a chain with.
const LIGHT_OPENER: &str = "Light1";

/// The local player's kit as last read; `None` when there is no usable file.
#[derive(Resource, Debug, Default)]
pub struct PlayerKit {
    pub kit: Option<Kit>,
    /// Bumped whenever a read changes [`Self::kit`], so the profile build compiles the new one.
    pub(crate) generation: u32,
    /// The weapon fought with: `(class, subclass)` ([`fighting_weapon`]).
    selected_main: Option<(u8, u8)>,
    selected_weapon: u64,
    /// The right-hand weapon's chosen grip: both hands (`true`) or one. `None` is the grip the
    /// weapon is made for.
    right_grip: Option<bool>,
    /// The left-hand weapon is the one held in both hands.
    left_both: bool,
    /// What the off hand holds, `(class, subclass)`: a weapon, a shield (armour) or a held item.
    selected_off: Option<(u8, u8)>,
}

/// The hand whose weapon a grip chord switches ([`PlayerKit::switch_grip`]).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum GripHand {
    Right,
    Left,
}

impl PlayerKit {
    /// Read the file again; a changed result bumps the generation. Dual wielding two weapon types
    /// takes the off-hand weapon's left-hand chain ([`with_left_hand`]).
    pub(crate) fn reload(&mut self) {
        let (weapon, both) = self.wielded();
        let (main_guid, off_guid) = crate::weapon_traits::wielded();
        let guid = if self.off_in_both_hands() {
            off_guid
        } else {
            main_guid
        };
        let mut kit = read_kit(weapon, both, guid);
        if self.dual_wielding() && !self.power_stance() {
            if let Some(off) = read_off_kit(self.off_weapon(), off_guid) {
                kit = kit.map(|main| with_left_hand(main, &off));
            }
        }
        if kit != self.kit {
            self.kit = kit;
            self.generation = self.generation.wrapping_add(1);
        }
    }

    /// The weapon whose kit is swung, and whether it is in both hands.
    fn wielded(&self) -> (Option<(u8, u8)>, bool) {
        if self.off_in_both_hands() {
            (self.off_armament(), true)
        } else {
            (self.selected_main, self.main_in_both_hands())
        }
    }

    /// The right-hand weapon (or the fists) is in both hands: by choice, else as it is made.
    fn main_in_both_hands(&self) -> bool {
        !self.off_in_both_hands()
            && weapon_row(self.selected_main).is_some_and(|row| self.right_grip.unwrap_or(row.two))
    }

    /// The left-hand weapon or shield is in both hands and swings: every hit is the off hand's
    /// ([`Self::grip_stow`] puts the right-hand weapon away).
    pub fn off_in_both_hands(&self) -> bool {
        self.left_both && self.off_armament().is_some()
    }

    /// A shield is what is held in both hands: it bashes, and stays on its forearm.
    pub fn shield_in_both_hands(&self) -> bool {
        self.off_in_both_hands() && self.off_weapon().is_none()
    }

    /// What the left hand can take in both hands, as Elden Ring's can: a weapon or a shield (its
    /// bashes are the reference's Shield moveset). A held item (an orb) is not taken in both.
    fn off_armament(&self) -> Option<(u8, u8)> {
        self.selected_off
            .filter(|&off| off != HELD_ITEM && weapon_row(Some(off)).is_some())
    }

    /// A one-handed weapon held in both hands. A two-handed weapon held as it is made is not
    /// counted: the server's two-hand bonus is for the switch, as Elden Ring's is.
    pub fn two_handing(&self) -> bool {
        let (weapon, both) = self.wielded();
        both && weapon_row(weapon).is_some_and(|row| !row.two)
    }

    /// A weapon is in both hands: the right-hand one or the left-hand one.
    pub fn held_in_both_hands(&self) -> bool {
        self.wielded().1
    }

    /// A weapon in each hand, each held in one hand: the guard bind attacks with the left hand
    /// instead of guarding, as Elden Ring's left-hand button does.
    pub fn dual_wielding(&self) -> bool {
        self.off_weapon().is_some() && self.selected_main.is_some() && !self.held_in_both_hands()
    }

    /// Where the grip leaves the held items ([`crate::entities::GripStow`]): with a weapon in
    /// both hands the other hand's item is put away, and a left-hand weapon so held moves to the
    /// right hand, where the two-handed clips hold a weapon. A shield so held stays strapped to
    /// its forearm.
    pub fn grip_stow(&self) -> crate::entities::GripStow {
        let off_both = self.off_in_both_hands();
        crate::entities::GripStow {
            main: off_both,
            off: self.main_in_both_hands() && self.selected_main.is_some(),
            off_right: off_both
                && self
                    .selected_off
                    .is_some_and(|(class, _)| class == ITEM_CLASS_WEAPON),
        }
    }

    /// The off hand's weapon, or a held item (an orb, swung as the Torch); a shield or nothing is
    /// `None`.
    fn off_weapon(&self) -> Option<(u8, u8)> {
        self.selected_off.filter(|&(class, subclass)| {
            class == ITEM_CLASS_WEAPON || (class, subclass) == HELD_ITEM
        })
    }

    /// Power stance: the same weapon type in both hands, and the same moveset when the server
    /// gave them one. The left hand then swings both weapons (`PairedLight…` before `LeftLight…`).
    pub fn power_stance(&self) -> bool {
        let (main, off) = crate::weapon_traits::wielded();
        let moveset = |guid| crate::weapon_traits::moveset_of(guid).map(|t| t.moveset);
        self.dual_wielding()
            && self.off_weapon() == self.selected_main
            && moveset(main) == moveset(off)
    }

    /// The left hand has attacks of its own: a weapon or a held item (the Torch) in it (dual
    /// wielding), or both hands bare (the fists). A shield or an empty left hand beside a weapon
    /// has none, as in Elden Ring; the main kit's own left-hand rows are that weapon in the left
    /// hand.
    pub fn left_hand_attacks(&self) -> bool {
        self.dual_wielding() || (self.selected_main.is_none() && self.selected_off.is_none())
    }

    /// A grip chord, as Elden Ring's: `Right` switches the right-hand weapon between one hand and
    /// both; `Left` takes the left-hand weapon or shield in both hands, or lets it go. Taking one
    /// in both hands lets go of the other. `false` when that hand has nothing to switch (a held
    /// item or nothing in the left hand).
    pub fn switch_grip(&mut self, hand: GripHand) -> bool {
        if !self.set_grip(hand) {
            return false;
        }
        self.reload();
        let (weapon, both) = self.wielded();
        info!(
            "souls: {} held {}",
            weapon_row(weapon).map_or("weapon", |row| row.weapon),
            match (both, self.off_in_both_hands()) {
                (true, true) => "in both hands (the left-hand weapon)",
                (true, false) => "in both hands",
                (false, _) => "in one hand",
            }
        );
        true
    }

    /// [`Self::switch_grip`]'s choice, without the kit read.
    fn set_grip(&mut self, hand: GripHand) -> bool {
        match hand {
            GripHand::Right => {
                if weapon_row(self.selected_main).is_none() {
                    return false;
                }
                // From the left-hand weapon in both hands, straight to the right-hand one.
                let both = self.left_both || !self.main_in_both_hands();
                self.left_both = false;
                self.right_grip = Some(both);
            }
            GripHand::Left => {
                if self.off_armament().is_none() {
                    return false;
                }
                self.left_both = !self.left_both;
                // Either way the right-hand weapon goes back to the grip it is made for.
                self.right_grip = None;
            }
        }
        true
    }
}

/// The startup read.
pub(crate) fn load_player_kit(mut kit: ResMut<PlayerKit>) {
    kit.reload();
}

/// One mapping for the client and import-kits.ps1: every WoW weapon subclass, by `Item.dbc`
/// number, to a moveset of the reference WEAPONS table. WoW has movesets Elden Ring does not, so
/// those take the nearest one: staff the Twinblade, bow the Curved Sword's sweeping limb, gun
/// the Great Hammer's butt, crossbow the Club's stock, wand the Torch, fishing pole the Whip,
/// thrown weapons the Dagger, miscellaneous tools the Club. [`UNARMED`] is the empty hand.
const WEAPON_KITS: &str = include_str!("../../../scripts/combat-kits.csv");

/// The table's row for no weapon at all: the Fist.
const UNARMED: u8 = 255;
/// The table's row for a shield, which is armour in `Item.dbc` ([`SHIELD_ITEM`]): the reference's
/// Shield moveset, swung when the shield is held in both hands.
const SHIELD: u8 = 254;
/// `Item.dbc`: armour class, its shield subclass.
const SHIELD_ITEM: (u8, u8) = (4, 6);
/// The table's row for an item held in the off hand (an orb): the reference's Torch, its
/// left-hand chain swung beside a weapon.
const HELD: u8 = 253;
/// `Item.dbc`: armour class, miscellaneous subclass, which off-hand held items are.
const HELD_ITEM: (u8, u8) = (4, 0);
/// The two-handed kit of a one-handed row is `{name}{TWO_HAND_SUFFIX}.kit`.
const TWO_HAND_SUFFIX: &str = "-twohand";
/// The one-handed kit of a two-handed row is `{name}{ONE_HAND_SUFFIX}.kit`.
const ONE_HAND_SUFFIX: &str = "-onehand";

/// A row of [`WEAPON_KITS`].
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
struct WeaponRow {
    name: &'static str,
    /// The reference moveset.
    weapon: &'static str,
    /// The weapon is two-handed in WoW, so it is always held in both hands.
    two: bool,
}

/// The row for the weapon fought with; `None` (no weapon) is [`UNARMED`], a shield is
/// [`SHIELD`].
fn weapon_row(weapon: Option<(u8, u8)>) -> Option<WeaponRow> {
    let subclass = match weapon {
        Some((ITEM_CLASS_WEAPON, subclass)) => subclass,
        Some(SHIELD_ITEM) => SHIELD,
        Some(HELD_ITEM) => HELD,
        Some(_) => return None,
        None => UNARMED,
    };
    WEAPON_KITS.lines().skip(1).find_map(|row| {
        let mut fields = row.split(',');
        let id = fields.next()?.parse::<u8>().ok()?;
        let name = fields.next()?;
        let weapon = fields.next()?;
        let two = fields.next()? == "two";
        (id == subclass).then_some(WeaponRow { name, weapon, two })
    })
}

#[cfg(test)]
fn weapon_kit(main: Option<(u8, u8)>) -> Option<&'static str> {
    weapon_row(main).map(|row| row.name)
}

/// What the player fights with: the main hand's weapon; with the main hand empty, the ranged
/// slot's (a bow or gun swung as a club); with neither, nothing (the fists).
fn fighting_weapon(wielded: &crate::creature_anim::Wielded) -> Option<(u8, u8)> {
    let weapon = |item: Option<(u8, u8)>| item.filter(|(class, _)| *class == ITEM_CLASS_WEAPON);
    weapon(wielded.main).or_else(|| weapon(wielded.ranged))
}

/// Equipment changes use the same reload as F10; disarming does not change the equipped kit.
#[allow(clippy::type_complexity)]
pub(crate) fn select_player_kit(
    me: Query<
        (&crate::creature_anim::Wielded, &crate::net::ObjectStore),
        With<crate::net::SelfPlayer>,
    >,
    inventory: Option<Res<crate::wrath_inventory::WrathInventory>>,
    mut kit: ResMut<PlayerKit>,
) {
    let body = me.single().ok();
    let main = body.and_then(|(wielded, _)| fighting_weapon(wielded));
    let off = body.and_then(|(wielded, _)| wielded.off);
    let (weapon, off_guid) = body.map_or((0, 0), |(_, store)| {
        let held = crate::wrath_inventory::PlayerInventory::new(
            &store.0,
            inventory.as_deref(),
            crate::wrath::selected_from_env(),
        );
        (
            held.equipment(crate::items::EQUIPMENT_SLOT_MAINHAND),
            held.equipment(crate::items::EQUIPMENT_SLOT_OFFHAND),
        )
    });
    // A weapon-traits row (the item's moveset) may land after the item is equipped.
    let traits_changed =
        crate::weapon_traits::set_wielded(weapon, off_guid) | crate::weapon_traits::take_changed();
    if traits_changed
        || main != kit.selected_main
        || weapon != kit.selected_weapon
        || off != kit.selected_off
    {
        // Another item in the left hand is not the one that was held in both.
        if off != kit.selected_off {
            kit.left_both = false;
        }
        kit.selected_main = main;
        kit.selected_weapon = weapon;
        kit.selected_off = off;
        kit.reload();
    }
}

/// The off-hand weapon's one-handed kit, for its left-hand chain: its moveset's (item `guid`'s
/// server row), else its subclass's.
fn read_off_kit(off: Option<(u8, u8)>, guid: u64) -> Option<Kit> {
    let row = weapon_row(off).filter(|_| off.is_some())?;
    let kits = crate::local_state::player_kit_path()?
        .parent()?
        .join("kits");
    read_moveset_kit(&kits, guid, false)
        .or_else(|| read_kit_file(&kits.join(format!("{}.kit", row.name)), true))
}

/// The item `guid`'s moveset kit for the grip, its move picks applied; `None` when the item has
/// no moveset or the file is missing (the subclass kit then stands in).
fn read_moveset_kit(kits: &std::path::Path, guid: u64, both: bool) -> Option<Kit> {
    let traits = crate::weapon_traits::moveset_of(guid)?;
    let path = kits.join(crate::weapon_traits::moveset_kit_name(
        &traits.moveset,
        both,
    ));
    let kit = read_kit_file(&path, false)?;
    Some(crate::weapon_traits::apply_picks(kit, &traits.moves))
}

/// The prefix of the left-hand chain's rows.
const LEFT_CHAIN: &str = "LeftLight";
/// The prefix of the power-stance rows, which only a matching pair swings.
const PAIRED: &str = "Paired";

/// `main` with `off`'s left-hand chain in place of its own: `main`'s `LeftLight…` and
/// `Paired…` rows go, `off`'s `LeftLight…` rows come in under fresh ids. A link of an incoming row
/// follows its target by name: to another incoming row, else to `main`'s row of that name, else
/// nowhere. A kit at another frame rate, or one without a left-hand chain, leaves `main` as it is.
fn with_left_hand(main: Kit, off: &Kit) -> Kit {
    let incoming: Vec<&KitAction> = off
        .actions
        .iter()
        .filter(|action| action.name.starts_with(LEFT_CHAIN))
        .collect();
    if incoming.is_empty() || off.frame_rate_hz != main.frame_rate_hz {
        info!(
            "souls kit: {} gives no left-hand chain to {}",
            off.label, main.label
        );
        return main;
    }
    let mut merged = main.clone();
    let next_id = merged
        .actions
        .iter()
        .map(|action| action.id.0)
        .max()
        .unwrap_or(0)
        + 1;
    let dropped: Vec<KitAction> = merged
        .actions
        .iter()
        .filter(|action| action.name.starts_with(LEFT_CHAIN) || action.name.starts_with(PAIRED))
        .cloned()
        .collect();
    merged.actions.retain(|action| !dropped.contains(action));
    let new_ids: HashMap<ActionId, ActionId> = incoming
        .iter()
        .zip(next_id..)
        .map(|(action, id)| (action.id, ActionId(id)))
        .collect();
    // Where a link to the row named `name` goes in the merged kit.
    let target = |name: &str| -> Option<ActionId> {
        if name.starts_with(LEFT_CHAIN) {
            off.action_named(name)
                .and_then(|row| new_ids.get(&row.id).copied())
        } else {
            merged_ids(&merged.actions, name)
        }
    };
    let off_link = |link: Option<ActionId>| target(&off.action(link?)?.name);
    let mut added = Vec::with_capacity(incoming.len());
    for action in &incoming {
        let mut row = (*action).clone();
        row.id = new_ids[&action.id];
        row.next_light = off_link(action.next_light);
        row.next_heavy = off_link(action.next_heavy);
        added.push(row);
    }
    // `main`'s own rows keep their links, except into a dropped row, which follow its name.
    let main_link = |link: Option<ActionId>| match dropped.iter().find(|row| Some(row.id) == link) {
        Some(row) => target(&row.name),
        None => link,
    };
    let main_links: Vec<(Option<ActionId>, Option<ActionId>)> = merged
        .actions
        .iter()
        .map(|action| (main_link(action.next_light), main_link(action.next_heavy)))
        .collect();
    for (action, (light, heavy)) in merged.actions.iter_mut().zip(main_links) {
        action.next_light = light;
        action.next_heavy = heavy;
    }
    merged.actions.extend(added);
    merged.label = format!("{} + {} left hand", main.label, off.label);
    match merged.validate() {
        Ok(()) => {
            info!("souls kit: {}", merged.label);
            merged
        }
        Err(error) => {
            warn!(
                "souls kit: {}'s left hand does not fit {}: {error}",
                off.label, main.label
            );
            main
        }
    }
}

/// The id of the row named `name` among `actions`.
fn merged_ids(actions: &[KitAction], name: &str) -> Option<ActionId> {
    actions
        .iter()
        .find(|action| action.name == name)
        .map(|action| action.id)
}

/// The item `guid`'s moveset kit for the grip (its server row, [`crate::weapon_traits`]), then
/// the weapon subclass's kit for the grip (`both` hands or one), then the kit of the grip the
/// weapon is made for, then player.kit, then the stock profiles.
fn read_kit(weapon: Option<(u8, u8)>, both: bool, guid: u64) -> Option<Kit> {
    let fallback = crate::local_state::player_kit_path()?;
    if weapon_row(weapon).is_some() {
        if let Some(kit) = fallback
            .parent()
            .and_then(|parent| read_moveset_kit(&parent.join("kits"), guid, both))
        {
            return Some(kit);
        }
    }
    read_kit_at(weapon, both, &fallback)
}

fn read_kit_at(weapon: Option<(u8, u8)>, both: bool, fallback: &std::path::Path) -> Option<Kit> {
    let kits = fallback.parent().map(|parent| parent.join("kits"));
    let mut paths = Vec::new();
    if let (Some(row), Some(kits)) = (weapon_row(weapon), kits) {
        // The other grip's moveset is its own file beside the weapon's.
        match (row.two, both) {
            (false, true) => paths.push(kits.join(format!("{}{TWO_HAND_SUFFIX}.kit", row.name))),
            (true, false) => paths.push(kits.join(format!("{}{ONE_HAND_SUFFIX}.kit", row.name))),
            _ => {}
        }
        paths.push(kits.join(format!("{}.kit", row.name)));
    }
    paths.push(fallback.to_path_buf());
    let last = paths.len() - 1;
    paths
        .iter()
        .enumerate()
        .find_map(|(index, path)| read_kit_file(path, index == last))
}

/// Read one kit file; a missing one is only logged when nothing is left to fall back on.
fn read_kit_file(path: &std::path::Path, last: bool) -> Option<Kit> {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            if last {
                info!(
                    "souls kit: none at {}; the stock-clip profiles stay",
                    path.display()
                );
            } else {
                info!("souls kit: none at {}; falling back", path.display());
            }
            return None;
        }
        Err(error) => {
            warn!("souls kit: {} could not be read: {error}", path.display());
            return None;
        }
    };
    match Kit::parse(&text) {
        Ok(kit) => {
            info!(
                "souls kit: {} — {} ({} actions)",
                path.display(),
                kit.label,
                kit.actions.len()
            );
            Some(kit)
        }
        Err(error) => {
            warn!("souls kit: {} is not a usable kit: {error}", path.display());
            None
        }
    }
}

/// A Souls press, before the kit names the action it starts.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Press {
    Light,
    Dodge,
}

/// The kit action `press` asks for, given the running action and the mover's `MOVEMENTFLAGS`.
///
/// - Light: the running action's `next_light`, else [`LIGHT_OPENER`], else the kit's first light
///   attack.
/// - Dodge: the roll in the held direction (forward or back before a strafe), or the backstep
///   with no direction held; a kit without that one gives its first dodge.
pub fn resolve_press(
    kit: &Kit,
    running: Option<ActionId>,
    press: Press,
    flags: u32,
) -> Option<ActionId> {
    let first_of = |kind: ActionKind| {
        kit.actions
            .iter()
            .find(|action| action.kind == kind)
            .map(|action| action.id)
    };
    match press {
        Press::Light => running
            .and_then(|id| kit.action(id))
            .and_then(|action| action.next_light)
            .or_else(|| kit.action_named(LIGHT_OPENER).map(|action| action.id))
            .or_else(|| first_of(ActionKind::MeleeLight)),
        Press::Dodge => resolve_dodge(kit, flags, None),
    }
}

/// The roll an equipment load gets: the kit rows it rolls with, how far it carries and how fast.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct RollLoad {
    /// The kit rows' prefix (`LightRoll…`, `MediumRoll…`, `HeavyRoll…`); a kit without them
    /// rolls its own `Roll…`.
    prefix: &'static str,
    /// The share of the roll's root motion the body travels.
    pub distance: f32,
}

/// The highest load of the light roll, Elden Ring's fast roll.
const LIGHT_LOAD_MAX: u8 = 6;
/// The highest load of the medium roll; above it the heavy roll.
const MEDIUM_LOAD_MAX: u8 = 26;
/// The load at and above which the heavy roll is at its slowest.
const HEAVY_LOAD_FLOOR: u8 = 37;
/// Owner-tuned: the roll's distance over the ER animation's, falling with the load: the light
/// roll from twice ER's down to 1.8, the medium 1.7 down to ER's own, the heavy from 0.95 to
/// 0.7 (ER's fat roll's crawl).
const LIGHT_DISTANCE: (f32, f32) = (2.0, 1.8);
const MEDIUM_DISTANCE: (f32, f32) = (1.7, 1.0);
const HEAVY_DISTANCE: (f32, f32) = (0.95, 0.7);

/// The roll for an equipment load score (the server's `LOAD`: 0-4 an armour slot, the weapons and
/// gun on top); `None`, no score yet, rolls the kit's own roll the whole way.
pub fn roll_load(score: Option<u8>) -> RollLoad {
    let Some(score) = score else {
        return RollLoad {
            prefix: "",
            distance: 1.0,
        };
    };
    let along = |from: u8, to: u8, (start, end): (f32, f32)| {
        let share = f32::from(score.clamp(from, to) - from) / f32::from(to - from);
        start + (end - start) * share
    };
    let (prefix, distance) = if score <= LIGHT_LOAD_MAX {
        ("Light", along(0, LIGHT_LOAD_MAX, LIGHT_DISTANCE))
    } else if score <= MEDIUM_LOAD_MAX {
        (
            "Medium",
            along(LIGHT_LOAD_MAX + 1, MEDIUM_LOAD_MAX, MEDIUM_DISTANCE),
        )
    } else {
        (
            "Heavy",
            along(MEDIUM_LOAD_MAX + 1, HEAVY_LOAD_FLOOR, HEAVY_DISTANCE),
        )
    };
    RollLoad { prefix, distance }
}

/// The dodge for the held direction at `load`: the load's own roll when the kit has it, else the
/// kit's roll, else its first dodge.
pub fn resolve_dodge(kit: &Kit, flags: u32, load: Option<RollLoad>) -> Option<ActionId> {
    let name = dodge_name(flags);
    let prefix = load.map_or("", |load| load.prefix);
    let tiered = (!prefix.is_empty() && name.starts_with("Roll"))
        .then(|| kit.action_named(&format!("{prefix}{name}")))
        .flatten();
    tiered
        .or_else(|| kit.action_named(name))
        .map(|action| action.id)
        .or_else(|| {
            kit.actions
                .iter()
                .find(|action| action.kind == ActionKind::Dodge)
                .map(|action| action.id)
        })
}

/// The kit dodge for the held direction.
fn dodge_name(flags: u32) -> &'static str {
    if flags & move_flags::FORWARD != 0 {
        "RollFront"
    } else if flags & move_flags::BACKWARD != 0 {
        "RollBack"
    } else if flags & move_flags::STRAFE_LEFT != 0 {
        "RollLeft"
    } else if flags & move_flags::STRAFE_RIGHT != 0 {
        "RollRight"
    } else {
        "Backstep"
    }
}

/// Compile `kit` into an engine table at `rate`, its stamina costs scaled by [`STAMINA_SCALE`].
pub(crate) fn compile_kit(
    kit: &Kit,
    revision: ActionRevision,
    rate: TickRate,
) -> Result<ActionTable, KitError> {
    let scale = |points: Milli| Milli(points.0.saturating_mul(STAMINA_SCALE));
    let mut scaled = kit.clone();
    for action in &mut scaled.actions {
        action.stamina = scale(action.stamina);
        for hit in &mut action.hits {
            hit.stamina = scale(hit.stamina);
        }
    }
    scaled.to_table(revision, rate)
}

/// The engine's stamina for `kit` at `rate`: the kit's bar (or `fallback`'s, in kit points) and
/// [`REGEN_PER_SECOND`], both scaled by [`STAMINA_SCALE`]. The regeneration delay is
/// `fallback`'s; the donor has none and instead stops regenerating while an action runs, which
/// the engine does not model.
pub(crate) fn engine_stamina(kit: &Kit, rate: TickRate, fallback: StaminaConfig) -> StaminaConfig {
    let scale = u64::from(STAMINA_SCALE.unsigned_abs());
    let max = match kit.stamina_max {
        Some(points) => (u64::from(points.0.max(0).unsigned_abs()) * scale + 500) / 1000,
        None => u64::from(fallback.max) * scale,
    };
    let hz = u64::from(rate.hz());
    let regen = (REGEN_PER_SECOND * scale + hz / 2) / hz;
    StaminaConfig {
        max: u32::try_from(max.max(1)).unwrap_or(u32::MAX),
        regen_per_tick: u32::try_from(regen.max(1)).unwrap_or(u32::MAX),
        regen_delay_ticks: fallback.regen_delay_ticks,
    }
}

/// `Parry1H`, the stand-in for the kit's authored `Parry` (every humanoid rig has it).
const ANIM_PARRY_1H: u16 = 21;

/// Each kit action bound to the rig clip that stands in for it until the retarget: the parry to
/// `Parry1H`, dodges to the rig's Dodge clip, attacks to its main-hand swing. An action whose
/// stand-in the rig lacks plays no clip; the engine still runs it.
pub(crate) fn clip_bindings(
    kit: &Kit,
    dodge_clip: Option<u16>,
    swing_clip: Option<u16>,
) -> HashMap<ActionId, u16> {
    kit.actions
        .iter()
        .filter_map(|action| {
            let clip = match action.kind {
                ActionKind::Dodge if action.name == "Parry" => Some(ANIM_PARRY_1H),
                ActionKind::Dodge => dodge_clip,
                _ => swing_clip,
            };
            clip.map(|clip| (action.id, clip))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_weapon_kit_falls_back_to_player_then_stock() {
        let temp = std::env::temp_dir().join(format!(
            "rustwrath-kits-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(temp.join("kits")).unwrap();
        let fallback = temp.join("player.kit");
        let label = |main, two| read_kit_at(main, two, &fallback).map(|kit| kit.label);
        assert!(label(Some((2, 15)), false).is_none());
        std::fs::write(&fallback, KIT).unwrap();
        assert_eq!(label(Some((2, 15)), false).as_deref(), Some("test kit"));
        let write = |name: &str| {
            std::fs::write(
                temp.join(format!("kits/{name}.kit")),
                KIT.replace("label test kit", &format!("label {name}")),
            )
            .unwrap();
        };
        write("dagger");
        assert_eq!(label(Some((2, 15)), false).as_deref(), Some("dagger"));
        // Two-handing without its own kit keeps the one-handed one; with it, takes it.
        assert_eq!(label(Some((2, 15)), true).as_deref(), Some("dagger"));
        write("dagger-twohand");
        assert_eq!(
            label(Some((2, 15)), true).as_deref(),
            Some("dagger-twohand")
        );
        assert_eq!(label(Some((2, 15)), false).as_deref(), Some("dagger"));
        // A two-handed weapon's own kit is its two-handed one; in one hand it takes its
        // one-handed kit, when there is one.
        write("sword-two");
        write("sword-two-twohand");
        assert_eq!(label(Some((2, 8)), true).as_deref(), Some("sword-two"));
        assert_eq!(label(Some((2, 8)), false).as_deref(), Some("sword-two"));
        write("sword-two-onehand");
        assert_eq!(
            label(Some((2, 8)), false).as_deref(),
            Some("sword-two-onehand")
        );
        assert_eq!(label(Some((2, 8)), true).as_deref(), Some("sword-two"));
        assert_eq!(label(Some((2, 7)), false).as_deref(), Some("test kit"));
        write("unarmed");
        assert_eq!(label(None, false).as_deref(), Some("unarmed"));
        std::fs::remove_dir_all(temp).unwrap();
    }

    #[test]
    fn weapon_subclasses_pick_the_import_table() {
        for (subclass, name) in [
            (0, "axe"),
            (1, "axe-two"),
            (2, "bow"),
            (3, "gun"),
            (4, "mace"),
            (5, "mace-two"),
            (6, "polearm"),
            (7, "sword"),
            (8, "sword-two"),
            (10, "staff"),
            (11, "exotic"),
            (12, "exotic-two"),
            (13, "fist"),
            (14, "misc"),
            (15, "dagger"),
            (16, "thrown"),
            (17, "spear"),
            (18, "crossbow"),
            (19, "wand"),
            (20, "fishing-pole"),
        ] {
            assert_eq!(weapon_kit(Some((2, subclass))), Some(name));
        }
        assert_eq!(weapon_kit(Some((2, 9))), None, "obsolete subclass");
        assert_eq!(weapon_kit(Some((4, 7))), None, "armour is no weapon");
        assert_eq!(weapon_kit(None), Some("unarmed"));
        let wielded = |main, ranged| crate::creature_anim::Wielded {
            main,
            ranged,
            ..Default::default()
        };
        assert_eq!(
            fighting_weapon(&wielded(Some((2, 7)), Some((2, 2)))),
            Some((2, 7))
        );
        assert_eq!(fighting_weapon(&wielded(None, Some((2, 3)))), Some((2, 3)));
        assert_eq!(fighting_weapon(&wielded(Some((4, 6)), None)), None);
        for row in WEAPON_KITS.lines().skip(1) {
            let fields: Vec<_> = row.split(',').collect();
            assert_eq!(fields.len(), 4);
            let subclass: u8 = fields[0].parse().unwrap();
            assert_eq!(
                fields[3] == "two",
                matches!(subclass, 1 | 2 | 3 | 5 | 6 | 8 | 10 | 12 | 17 | 18 | 20),
                "{row}"
            );
            assert!(!fields[1].ends_with(TWO_HAND_SUFFIX), "{row}");
        }
    }

    /// An authored kit: a backstep, two rolls and a two-step light chain, at 30 frames a second.
    /// No game value.
    const KIT: &str = "rustwrath-kit 1
label test kit
frame_rate 30
stamina_max 50
action 100 dodge
  name Backstep
  source a000
  total 30
  input 15 15
  cancel 20 20 20 never 20 20 never
  stamina 4
  iframes 0 6
  next_light 104
end
action 101 dodge
  name RollFront
  source a001
  total 30
  input 15 15
  cancel 20 20 20 never 20 20 never
  stamina 6
  iframes 2 10
end
action 102 dodge
  name RollLeft
  source a002
  total 30
  input 15 15
  cancel 20 20 20 never 20 20 never
  stamina 6
  iframes 2 10
end
action 103 light
  name Light1
  source a003
  total 30
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 0
  next_light 104
  hit 8 11 1 1 5 0 0.2
end
action 104 light
  name Light2
  source a004
  total 30
  input 6 6
  cancel 15 never 12 never 15 15 never
  stamina 0
  next_light 103
  hit 8 11 1 1 5 0 0.2
end
";

    fn kit() -> Kit {
        Kit::parse(KIT).expect("the authored kit reads")
    }

    /// One authored light attack row, for building kits in tests.
    fn light_row(
        id: u32,
        name: &str,
        source: &str,
        light: Option<u32>,
        heavy: Option<u32>,
    ) -> String {
        let mut row = format!(
            "action {id} light\n  name {name}\n  source {source}\n  total 30\n  input 6 6\n  \
             cancel 15 never 12 never 15 15 never\n  stamina 0\n"
        );
        if let Some(next) = light {
            row += &format!("  next_light {next}\n");
        }
        if let Some(next) = heavy {
            row += &format!("  next_heavy {next}\n");
        }
        row + "  hit 8 11 1 1 5 0 0.2\nend\n"
    }

    /// Dual wielding two types: the main kit's own left-hand and paired rows give way to the off
    /// weapon's left-hand chain under fresh ids, every link following its row by name.
    #[test]
    fn the_off_hand_weapon_brings_its_left_hand_chain() {
        let main_text = KIT.replace(
            "  next_light 103\n  hit",
            "  next_light 103\n  next_heavy 105\n  hit",
        ) + &light_row(105, "LeftLight1", "main_l1", Some(106), None)
            + &light_row(106, "LeftLight2", "main_l2", Some(105), None)
            + &light_row(107, "PairedLight1", "main_p1", None, None);
        let main = Kit::parse(&main_text).expect("main kit");
        assert_eq!(
            main.action(ActionId(104)).unwrap().next_heavy,
            Some(ActionId(105))
        );
        let off_text = "rustwrath-kit 1\nlabel off kit\nframe_rate 30\n".to_string()
            + &light_row(200, "LeftLight1", "off_l1", Some(201), None)
            + &light_row(201, "LeftLight2", "off_l2", Some(200), Some(202))
            + &light_row(202, "Light1", "off_r1", None, None);
        let off = Kit::parse(&off_text).expect("off kit");

        let merged = with_left_hand(main.clone(), &off);
        assert!(merged.validate().is_ok());
        assert!(
            merged.action_named("PairedLight1").is_none(),
            "no power stance"
        );
        let left1 = merged.action_named("LeftLight1").unwrap();
        let left2 = merged.action_named("LeftLight2").unwrap();
        assert_eq!((left1.id, left1.source.as_str()), (ActionId(108), "off_l1"));
        assert_eq!((left2.id, left2.source.as_str()), (ActionId(109), "off_l2"));
        assert_eq!(left1.next_light, Some(ActionId(109)));
        assert_eq!(left2.next_light, Some(ActionId(108)));
        assert_eq!(
            left2.next_heavy,
            Some(ActionId(103)),
            "the off kit's Light1 is the main kit's"
        );
        assert_eq!(
            merged.action(ActionId(104)).unwrap().next_heavy,
            Some(ActionId(108)),
            "a main row's link into its own left hand follows the name"
        );
        assert_eq!(merged.action_named("Light1").unwrap().source, "a003");

        let slower = Kit::parse(&off_text.replace("frame_rate 30", "frame_rate 60")).unwrap();
        assert_eq!(with_left_hand(main.clone(), &slower), main);
        assert_eq!(
            with_left_hand(main.clone(), &kit()),
            main,
            "no chain to give"
        );
    }

    #[test]
    fn dual_wielding_needs_a_one_handed_main_weapon_held_in_one_hand() {
        let sword = Some((2, 7));
        let dagger = Some((2, 15));
        let kit = |main, off, two_handing: bool| PlayerKit {
            selected_main: main,
            selected_off: off,
            right_grip: two_handing.then_some(true),
            ..Default::default()
        };
        assert!(kit(sword, dagger, false).dual_wielding());
        assert!(!kit(sword, dagger, false).power_stance());
        assert!(kit(sword, sword, false).power_stance());
        assert!(
            !kit(sword, dagger, true).dual_wielding(),
            "two-handing the main"
        );
        let shield = Some((4, 6));
        assert!(!kit(sword, shield, false).dual_wielding(), "a shield");
        assert!(!kit(sword, None, false).dual_wielding(), "nothing");
        assert!(
            !kit(Some((2, 8)), dagger, false).dual_wielding(),
            "a two-hander"
        );
        assert!(!kit(None, dagger, false).dual_wielding(), "no main weapon");
        // Left-hand attacks: a weapon in the left hand, or bare fists; not a shield beside a
        // weapon, nor a weapon alone.
        let left = |main, off| kit(main, off, false).left_hand_attacks();
        assert!(left(sword, dagger));
        assert!(!left(sword, shield), "a shield");
        assert!(!left(sword, None), "an empty left hand");
        assert!(left(None, None), "the fists");
        assert!(!left(None, shield), "a shield and a bare right hand");
    }

    /// Elden Ring's grip: either hand's weapon in one hand or both, whatever it is made for.
    #[test]
    fn the_grip_chords_take_either_weapon_in_both_hands() {
        use crate::entities::GripStow;
        let (sword, dagger, greatsword) = (Some((2, 7)), Some((2, 15)), Some((2, 8)));
        let shield = Some((4, 6));
        let held = |main, off| PlayerKit {
            selected_main: main,
            selected_off: off,
            ..Default::default()
        };
        // Sword and dagger: each in its hand.
        let mut kit = held(sword, dagger);
        assert_eq!(kit.wielded(), (sword, false));
        assert_eq!(kit.grip_stow(), GripStow::default());
        // The right chord: the sword in both hands, the dagger put away, the two-hand bonus.
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (sword, true));
        assert!(kit.two_handing() && kit.held_in_both_hands() && !kit.dual_wielding());
        assert_eq!(
            kit.grip_stow(),
            GripStow {
                main: false,
                off: true,
                off_right: false
            }
        );
        // The left chord from there: the dagger in both hands, in the right hand's place.
        assert!(kit.set_grip(GripHand::Left));
        assert_eq!(kit.wielded(), (dagger, true));
        assert!(kit.off_in_both_hands() && kit.two_handing() && !kit.dual_wielding());
        assert_eq!(
            kit.grip_stow(),
            GripStow {
                main: true,
                off: false,
                off_right: true
            }
        );
        // The right chord from there goes straight to the sword in both hands.
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (sword, true));
        assert!(!kit.off_in_both_hands());
        // And again: back to a weapon in each hand.
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (sword, false));
        assert!(kit.dual_wielding());
        // The left chord twice: taken and let go.
        assert!(kit.set_grip(GripHand::Left));
        assert!(kit.set_grip(GripHand::Left));
        assert_eq!(kit.wielded(), (sword, false));
        assert_eq!(kit.grip_stow(), GripStow::default());

        // A shield is taken in both hands too: its own moveset, the off hand's hits, and it stays
        // on its forearm while the sword is put away.
        let mut kit = held(sword, shield);
        assert!(kit.set_grip(GripHand::Left));
        assert_eq!(kit.wielded(), (shield, true));
        assert!(kit.shield_in_both_hands() && kit.two_handing() && !kit.dual_wielding());
        assert_eq!(
            kit.grip_stow(),
            GripStow {
                main: true,
                off: false,
                off_right: false
            }
        );
        assert_eq!(weapon_kit(shield), Some("shield"));
        // A held item or an empty left hand has nothing to take in both hands.
        assert!(!held(sword, Some((4, 0))).set_grip(GripHand::Left));
        assert!(!held(sword, None).set_grip(GripHand::Left));
        // A shield goes away while the sword is in both hands.
        let mut kit = held(sword, shield);
        assert!(kit.set_grip(GripHand::Right));
        assert!(kit.grip_stow().off);

        // A two-handed weapon is made for both hands, with no bonus; the chord takes it in one.
        let mut kit = held(greatsword, None);
        assert_eq!(kit.wielded(), (greatsword, true));
        assert!(!kit.two_handing());
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (greatsword, false));
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (greatsword, true));
        // The fists, as before: both hands by the chord.
        let mut kit = held(None, None);
        assert!(kit.set_grip(GripHand::Right));
        assert_eq!(kit.wielded(), (None, true));
        assert!(!kit.grip_stow().off, "nothing to put away");
    }

    /// A light press continues the running action's chain and otherwise opens it; a dodge press
    /// follows the held direction, backsteps with none, and falls back to the first dodge when
    /// the kit lacks the asked-for roll.
    #[test]
    fn presses_resolve_through_the_chain_and_the_held_direction() {
        let kit = kit();
        let light = |running| resolve_press(&kit, running, Press::Light, 0);
        assert_eq!(light(None), Some(ActionId(103)), "the opener");
        assert_eq!(light(Some(ActionId(103))), Some(ActionId(104)), "the chain");
        assert_eq!(
            light(Some(ActionId(104))),
            Some(ActionId(103)),
            "the chain wraps"
        );
        assert_eq!(
            light(Some(ActionId(100))),
            Some(ActionId(104)),
            "the backstep's attack"
        );
        assert_eq!(
            light(Some(ActionId(101))),
            Some(ActionId(103)),
            "no follow-up: the opener"
        );

        let dodge = |flags| resolve_press(&kit, None, Press::Dodge, flags);
        assert_eq!(dodge(0), Some(ActionId(100)), "no direction: backstep");
        assert_eq!(
            dodge(move_flags::FORWARD | move_flags::STRAFE_LEFT),
            Some(ActionId(101))
        );
        assert_eq!(dodge(move_flags::STRAFE_LEFT), Some(ActionId(102)));
        assert_eq!(
            dodge(move_flags::BACKWARD),
            Some(ActionId(100)),
            "no RollBack in this kit: its first dodge"
        );
    }

    /// The compiled table carries the scaled costs, and the stamina config scales the bar and
    /// makes 45 points a second a whole number per tick.
    #[test]
    fn the_kit_compiles_with_scaled_stamina() {
        let kit = kit();
        let rate = TickRate::new(100).expect("100 Hz");
        let table = compile_kit(&kit, ActionRevision(1), rate).expect("compiles");
        let roll = table.get(ActionId(101)).expect("the roll");
        assert_eq!(roll.stamina_cost, 6 * 20);
        let swing = table.get(ActionId(103)).expect("the swing");
        assert_eq!(swing.stamina_cost, 5 * 20, "an attack costs its hits");
        assert_eq!(roll.total_ticks, 100, "30 frames at 30 fps is one second");

        let fallback = StaminaConfig {
            max: 100,
            regen_per_tick: 1,
            regen_delay_ticks: 100,
        };
        let stamina = engine_stamina(&kit, rate, fallback);
        assert_eq!(stamina.max, 50 * 20);
        assert_eq!(
            stamina.regen_per_tick, 9,
            "45 points a second at 100 Hz, scaled by 20"
        );
        assert_eq!(stamina.regen_delay_ticks, 100);

        let bindings = clip_bindings(&kit, Some(30), Some(17));
        assert_eq!(bindings.get(&ActionId(100)), Some(&30));
        assert_eq!(bindings.get(&ActionId(104)), Some(&17));
        assert!(clip_bindings(&kit, None, Some(17))
            .get(&ActionId(101))
            .is_none());
    }

    /// The light roll carries twice ER's distance, and every step of load carries no further
    /// than the one below it; the speed asked keeps its headroom over the distance.
    #[test]
    fn roll_distance_falls_with_the_load_from_twice_er() {
        let light = roll_load(Some(0));
        assert_eq!((light.prefix, light.distance), ("Light", 2.0));
        assert_eq!(roll_load(Some(7)).prefix, "Medium");
        assert_eq!(roll_load(Some(27)).prefix, "Heavy");
        assert_eq!(roll_load(Some(60)).distance, roll_load(Some(37)).distance);
        let mut last = f32::INFINITY;
        for score in 0..=40 {
            let load = roll_load(Some(score));
            assert!(load.distance <= last, "load {score} rolls further");
            last = load.distance;
        }
        assert_eq!(roll_load(None).distance, 1.0);
    }
}
