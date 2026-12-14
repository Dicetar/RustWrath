//! Creature projectiles aimed at us while Souls combat judges them (the `enemy_projectiles`
//! switch, `docs/architecture/souls-projectile-defence.md`).
//!
//! The server script holds each such hit when it lands and waits for our verdict. `benilla-souls`
//! raises [`IncomingBolts::judging`] while its link is up, and fills the tuning the server sends
//! (`BOLTS`). The core then flies a *straight* bolt at a spot a little ahead of where we stood
//! at launch ([`lead_point`]: part of the way to where our run carries us in its flight time),
//! drifting toward us no faster than [`IncomingBolts::steer`] (`crate::entities::missile`), and reports
//! every arrival on us here as a [`BoltArrival`]. A *homing* bolt (an arcane spell, a listed
//! one) flies as stock and always reaches us; a spell with no projectile arrives at its GO
//! ([`note_instant_bolts`]). `benilla-souls` drains [`IncomingBolts::arrivals`] and judges them.

use std::collections::HashSet;

use bevy::prelude::*;

use crate::creature_anim::{CastHold, SpellGoTargets};
use crate::net::{Guid, SelfPlayer};

/// A straight bolt's aim drifts toward us at most this fast (yards a second) until the server
/// sends its own. ESTIMATE: a sidestep beats a slow bolt, not a fast arrow. Halved from 1.5
/// (owner, 2026-12-06: the seeking was a bit much); the lead below took its place.
pub const DEFAULT_STEER_YARDS_PER_SECOND: f32 = 0.75;
/// Live-store name of the lead velocity (`Vec3`, yards a second, level): our ground velocity
/// times the lead share. `benilla-souls` publishes it each frame; the missile launch reads it.
pub const LEAD_VELOCITY: &str = "souls.bolt_lead_velocity";
/// Live-store name of the cap on a bolt's lead, yards (`f32`).
pub const LEAD_CAP: &str = "souls.bolt_lead_cap";
/// ESTIMATE: a straight bolt is aimed this share of the way to where our run will have carried
/// us when it arrives. Half: running on in a line still outruns a long shot, a short one
/// catches a runner, and a turn or a stop after the launch beats both. `[live]` `bolt_lead`.
pub const DEFAULT_LEAD_SHARE: f32 = 0.5;
/// ESTIMATE: a bolt leads by no more than this, yards, however long its flight. `[live]`
/// `bolt_lead_cap`.
pub const DEFAULT_LEAD_CAP_YARDS: f32 = 3.0;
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

/// Where a straight bolt is launched at: `aim` (our body at launch) moved by `lead_velocity`
/// over the bolt's flight, by no more than `cap_yards`.
pub fn lead_point(aim: Vec3, lead_velocity: Vec3, flight_seconds: f32, cap_yards: f32) -> Vec3 {
    let lead = lead_velocity * flight_seconds.max(0.0);
    if !lead.is_finite() {
        return aim;
    }
    aim + lead.clamp_length_max(cap_yards.max(0.0))
}

/// The arrow shown on the string when no ammunition is selected: Rough Arrow's display.
pub const DEFAULT_ARROW_DISPLAY: u32 = 5996;

/// Nock an arrow on `entity`'s bow for a draw the Souls mode drives. The stock nock comes off a
/// ranged spell's `SMSG_SPELL_START` (`spell::net`), which the Souls shot has none of: its
/// spell is cast by the server at the release. The arrow shows, and the string bends to the
/// hand, from the Load clip's `$BWP` key on, as for a stock shot (`drive_nock_latch`).
pub fn nock(
    commands: &mut Commands,
    entity: Entity,
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) {
    let display_id = arrow_display(store, items);
    commands
        .entity(entity)
        .try_insert(crate::creature_anim::NockedAmmo { display_id });
}

/// Take the arrow off the string again: a draw given up, or the bow put away.
pub fn unnock(commands: &mut Commands, entity: Entity) {
    commands.entity(entity).remove::<(
        crate::creature_anim::NockedAmmo,
        crate::creature_anim::NockLatch,
    )>();
}

/// Show (`on`) or take off the arrow nocked on `entity`'s bow, and the string bent to its hand,
/// where the Elden Ring draw's own hands have it: the stock keys ([`nock`]) come off a clip that
/// plays unseen, and a flinch or a step in its place loses them. Nothing without a nocked arrow.
pub fn latch_nock(commands: &mut Commands, entity: Entity, on: bool) {
    commands.queue(move |world: &mut World| {
        let Ok(mut unit) = world.get_entity_mut(entity) else {
            return;
        };
        let latched = unit.contains::<crate::creature_anim::NockLatch>();
        if on && !latched && unit.contains::<crate::creature_anim::NockedAmmo>() {
            unit.insert(crate::creature_anim::NockLatch);
        } else if !on && latched {
            unit.remove::<crate::creature_anim::NockLatch>();
        }
    });
}

/// Live-store name of whether our own body stays on its aim while it strafes (`bool`,
/// `benilla-souls` writes it, `player::gait` reads it): it side steps, and turns no more than the
/// eighth of a diagonal, where the stock strafe turns it a quarter.
pub const SQUARE_BODY: &str = "souls.square_body";

/// Live-store name of the unit whose draw clips the Souls mode paces (`u64`, an entity's bits; 0
/// for none): [`pace_draw`] writes it, the animation driver reads it.
pub const DRAW_UNIT: &str = "souls.draw_unit";
/// Live-store name of the rate that unit's draw clips play at (`f32`, 1 the authored speed).
pub const DRAW_RATE: &str = "souls.draw_rate";

/// Whether `anim` is one of a ranged draw's stock clips: Load (105 bow, 106 rifle, 112 thrown),
/// Hold (109, 110, 111) or the fire clip (46, 49, 107).
pub fn is_draw_clip(anim: u16) -> bool {
    matches!(anim, 46 | 49 | 105..=107 | 109..=112)
}

/// Name `unit` as the one whose draw clips the Souls mode paces, at `rate` times their authored
/// speed (owner, 2026-12-06: attack speed shortens the whole cycle); `None` hands every unit's
/// clips back to the stock driver. While a unit is named, its draw clips also ride a start of
/// movement: the driver lifts one playing whole-body onto the torso where it stands in the clip,
/// as it does a cast or a swing, so a step neither cuts the draw nor the recovery short. The
/// driver takes no Souls parameters, so both come through the live store.
pub fn pace_draw(unit: Option<Entity>, rate: f32) {
    let bits = unit.map_or(0, Entity::to_bits);
    if crate::live::var(DRAW_UNIT, 0_u64) != bits {
        crate::live::set_var(DRAW_UNIT, bits);
    }
    if crate::live::var(DRAW_RATE, 1.0_f32) != rate {
        crate::live::set_var(DRAW_RATE, rate);
    }
}

/// Whether `anim` on `entity` is a draw clip the Souls mode paces ([`pace_draw`]).
pub(crate) fn paces(entity: Entity, anim: u16) -> bool {
    is_shot_clip(anim) && crate::live::var(DRAW_UNIT, 0_u64) == entity.to_bits()
}

/// Whether a step leaves the arrow on `entity`'s string: a Souls draw walks, where a stock
/// shooter's step takes the arrow off (`0x60e480`).
pub(crate) fn walks_nocked(entity: Entity) -> bool {
    crate::live::var(DRAW_UNIT, 0_u64) == entity.to_bits()
}

/// The rate `anim` plays at on `entity`: [`pace_draw`]'s for its unit's draw clips, held inside
/// a quarter and four times the authored speed; 1 for everything else.
pub(crate) fn draw_rate(entity: Entity, anim: u16) -> f32 {
    if !paces(entity, anim) {
        return 1.0;
    }
    let rate = crate::live::var(DRAW_RATE, 1.0_f32);
    if rate.is_finite() {
        rate.clamp(0.25, 4.0)
    } else {
        1.0
    }
}

/// Hold `anim_id` (a Hold clip: HoldBow 109, HoldRifle 110, HoldThrown 111) on `entity` while a
/// Souls draw lasts, in the animation driver's cast-hold slot: full-body while the unit stands,
/// looped on the torso over the gait while it moves, and carried across starting and stopping
/// (owner, 2026-12-06: "moving while drawing loses the pose"). A one-shot (the Load, the fire
/// clip) plays over it and the hold comes back when it ends. A real cast's hold is left alone;
/// call again while the draw lasts, as a cast that began and ended meanwhile took the slot.
pub fn hold_draw(commands: &mut Commands, entity: Entity, anim_id: u16) {
    commands.queue(move |world: &mut World| {
        let Ok(mut unit) = world.get_entity_mut(entity) else {
            return;
        };
        let held = unit.get::<CastHold>().copied();
        if held.is_some_and(|hold| hold.spell_id != 0 || hold.anim_id == anim_id) {
            return;
        }
        unit.insert(CastHold {
            anim_id,
            // No spell: the mark [`release_draw`] knows its own hold by.
            spell_id: 0,
            // No sheath is forced: the stance's key alone draws and stows, and a hold that
            // outlived the stance by a frame must not draw the bow again.
            ranged: false,
        });
    });
}

/// End [`hold_draw`]'s hold: the draw loosed or given up. A real cast's hold stays.
pub fn release_draw(commands: &mut Commands, entity: Entity) {
    commands.queue(move |world: &mut World| {
        let Ok(mut unit) = world.get_entity_mut(entity) else {
            return;
        };
        if unit
            .get::<CastHold>()
            .is_some_and(|hold| hold.spell_id == 0)
        {
            unit.remove::<CastHold>();
        }
    });
}

/// The display of the item `entry`, once its template is known.
fn item_display(entry: Option<u32>, items: &crate::items::Items) -> Option<u32> {
    entry
        .filter(|&entry| entry != 0)
        .and_then(|entry| items.template(entry, 0, crate::query_cache::Ask::Read))
        .map(|template| template.display_info_id)
        .filter(|&display| display != 0)
}

/// The display of the ammunition `store`'s player has chosen, if any: what a gun's shot flies.
pub fn ammo_display(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) -> Option<u32> {
    item_display(store.player_ammo_id(), items)
}

/// `ITEM_CLASS_PROJECTILE` and its arrow and bullet subclasses.
const ITEM_CLASS_PROJECTILE: u32 = 6;
const PROJECTILE_ARROW: u32 = 2;
const PROJECTILE_BULLET: u32 = 3;
/// The bullet shown when no bullets are selected: Light Shot's display.
pub const DEFAULT_BULLET_DISPLAY: u32 = 5998;

/// The display of the ammunition `store`'s player has chosen when it is of `subclass`.
fn ammo_of(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
    subclass: u32,
) -> Option<u32> {
    store
        .player_ammo_id()
        .filter(|&entry| entry != 0)
        .and_then(|entry| items.template(entry, 0, crate::query_cache::Ask::Read))
        .filter(|t| t.class == ITEM_CLASS_PROJECTILE && t.subclass == subclass)
        .map(|template| template.display_info_id)
        .filter(|&display| display != 0)
}

/// The display an arrow of `store`'s player flies and is nocked with (a bow's and a
/// crossbow's: the game has no bolt): the chosen arrows', else Rough Arrow's
/// ([`DEFAULT_ARROW_DISPLAY`]). Bullets chosen as ammunition never fly from a bow (owner,
/// 2026-12-08: "give arrows to bows, bolts to crossbows, bullets to guns").
pub fn arrow_display(store: &benilla_protocol::ObjectFields, items: &crate::items::Items) -> u32 {
    ammo_of(store, items, PROJECTILE_ARROW).unwrap_or(DEFAULT_ARROW_DISPLAY)
}

/// The display a gun's shot flies: the chosen bullets', else Light Shot's
/// ([`DEFAULT_BULLET_DISPLAY`]); arrows chosen as ammunition never fly from a gun.
pub fn bullet_display(store: &benilla_protocol::ObjectFields, items: &crate::items::Items) -> u32 {
    ammo_of(store, items, PROJECTILE_BULLET).unwrap_or(DEFAULT_BULLET_DISPLAY)
}

/// The display of the weapon in `store`'s player's ranged slot: a thrown weapon flies itself.
pub fn thrown_display(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) -> Option<u32> {
    item_display(store.player_visible_item_entry(RANGED_SLOT), items)
}

/// `EQUIPMENT_SLOT_RANGED`.
const RANGED_SLOT: u8 = 17;

/// What an arrow the Souls mode looses flies at.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ArrowAim {
    /// A unit: the arrow follows it, and the unit flinches as it lands.
    Unit(Entity),
    /// A point: the scenery in its way, or the end of its reach.
    Point(Vec3),
}

crate::live_state! {
    /// One unguided arrow in flight (owner, 2026-12-06: manual aim looses the shot along the
    /// reticle's line, with a launch speed and a gravity of its own). The Souls mode flies it
    /// (`benilla-souls`, `ranged::arrow_flight`): it steps the arrow under gravity and resolves what
    /// it strikes. The missile mover only shows it: it tells the flight where the bow let the
    /// arrow go (`arrow_place` writes `launched`), then puts the model where the flight says.
    /// Neither side takes the other's parameters, so the arrow lives in the live store, in one of
    /// [`ARROW_SLOTS`] slots ([`arrow_key`]), found by its `token`.
    #[derive(Clone, Default, PartialEq, Debug)]
    pub struct Arrow {
        /// The flight's token, [`fly_arrow`]'s; 0 for a free slot.
        pub token: u32,
        /// When it was loosed, seconds.
        pub born: f32,
        /// The point the reticle was on: the arrow leaves the bow toward it.
        pub toward: Vec3,
        /// Its launch speed, yards a second, and its gravity, yards a second squared.
        pub speed: f32,
        pub gravity: f32,
        /// How far it may still fly, yards.
        pub reach: f32,
        /// Where the bow let it go, once the mover has launched it.
        pub launched: Option<Vec3>,
        /// In flight: where it is and how fast it goes.
        pub flying: bool,
        pub at: Vec3,
        pub velocity: Vec3,
        /// It struck something or ran out of reach at `at`, at this time.
        pub landed: Option<f32>,
        /// The unit it struck, if it struck one: the mover plays the hit on it (its flinch,
        /// and the impact of `impact`, a spell id, when that is not 0: a wand's bolt).
        pub struck: Option<Entity>,
        pub impact: u32,
        /// It is an arrow or a bolt, which stays where it strikes ([`StuckArrow`]), and it
        /// did strike something (a body or the scenery) and did not just run out of reach.
        pub sticks: bool,
        pub hit: bool,
    }
}

/// How many unguided arrows may be in the air at once.
pub const ARROW_SLOTS: u32 = 8;
/// A flight's token is this, a count, and its slot in the low bits: far from any spell id.
pub const ARROW_TOKEN_BASE: u32 = 0xF100_0000;

/// The live-store name of arrow slot `slot`.
pub fn arrow_key(slot: u32) -> String {
    format!("souls.arrow.{}", slot % ARROW_SLOTS)
}

/// The token of the `count`-th flight in `slot`.
pub fn arrow_token(slot: u32, count: u32) -> u32 {
    ARROW_TOKEN_BASE | ((count & 0xFFFF) * ARROW_SLOTS) | (slot % ARROW_SLOTS)
}

/// What the mover does with a missile this frame, for an unguided arrow ([`arrow_place`]).
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum ArrowPlace {
    /// Let go, and not flying yet: it stays where it is.
    Hold,
    /// In flight: here, heading this way.
    At(Vec3, Vec3),
    /// Landed here. On a unit, the unit and the spell whose impact plays there (0 for the
    /// flinch alone). The flag: it stays where it struck ([`StuckArrow`]); else it goes.
    Landed(Vec3, Option<(Entity, u32)>, bool),
}

/// The missile mover's side of an unguided arrow: `token` is the missile's spell id and `here`
/// where it is. The first call tells the flight where the bow let the arrow go. `None` for a
/// missile that is no such arrow (or whose slot has gone to another), which flies as stock.
pub(crate) fn arrow_place(token: u32, here: Vec3) -> Option<ArrowPlace> {
    if token & 0xFF00_0000 != ARROW_TOKEN_BASE {
        return None;
    }
    let key = arrow_key(token);
    let mut arrow = crate::live::var(&key, Arrow::default());
    if arrow.token != token {
        return None;
    }
    if arrow.landed.is_some() {
        return Some(ArrowPlace::Landed(
            arrow.at,
            arrow.struck.map(|unit| (unit, arrow.impact)),
            arrow.sticks && arrow.hit,
        ));
    }
    if arrow.flying {
        return Some(ArrowPlace::At(arrow.at, arrow.velocity));
    }
    if arrow.launched.is_none() {
        arrow.launched = Some(here);
        crate::live::set_var(&key, arrow);
    }
    Some(ArrowPlace::Hold)
}

/// An arrow left where it struck (owner, 2026-12-06): the missile's own entity, its model
/// still on it, with the flight taken off. In scenery it stays put. In a unit it rides the bone
/// it struck: the Souls mode's follower (`benilla-souls`, `ranged::stuck_arrows`) picks the
/// bone on its first pass, keeps the arrow's place and angle in that bone's frame, and puts it
/// back there every frame, so it moves with the model through its clips and its death. The
/// follower also ends it: with its host, after its time, far from the player, or as the oldest
/// past the cap.
#[derive(Component, Clone, Debug)]
pub struct StuckArrow {
    /// When it struck, seconds.
    pub born: f32,
    /// The unit it is in; `None` in scenery.
    pub host: Option<Entity>,
    /// The bone it rides, once picked; a host without a rig is ridden whole.
    pub bone: Option<u16>,
    /// Its place in that bone's (or the host's) frame, once picked. For an arrow in scenery,
    /// only the mark that it has been sunk in.
    pub local: Option<bevy::math::Affine3A>,
}

impl StuckArrow {
    /// An arrow that struck `host` (or scenery) at `born`, its place not yet picked.
    pub fn new(born: f32, host: Option<Entity>) -> Self {
        Self {
            born,
            host,
            bone: None,
            local: None,
        }
    }
}

/// Live-store name of whether the Souls mode's last shot was one that stays where it strikes
/// (`bool`: an arrow or a bolt, not a bullet, a thrown weapon or a wand's bolt). Read at the
/// arrival of a shot that homed on its unit ([`arrow_sticks`]); an unguided flight carries its
/// own flag ([`Arrow::sticks`]).
pub const ARROW_STICKS: &str = "souls.arrow_sticks";

/// Whether `caster`'s missile of `spell_id`, arriving on its unit, stays in it: a basic shot
/// (Shoot, Auto Shot, or none: what [`fly_arrow`] flies a homing Souls arrow as) of the paced
/// unit ([`pace_draw`]), of a kind that sticks.
pub(crate) fn arrow_sticks(caster: Entity, spell_id: u32) -> bool {
    matches!(spell_id, 0 | SPELL_AUTO_SHOT | SPELL_SHOOT)
        && crate::live::var(DRAW_UNIT, 0_u64) == caster.to_bits()
        && crate::live::var(ARROW_STICKS, false)
}

/// Live-store names of the unit whose wand bolts the Souls mode paces (`u64`, an entity's bits;
/// 0 for none) and of the speed they fly at (`f32`, 1 the spell's own): [`pace_wand`] writes
/// them, the missile launch reads them.
pub const WAND_UNIT: &str = "souls.wand_unit";
pub const WAND_SPEED: &str = "souls.wand_speed";
/// Live-store name of the unit whose spell missiles leave from its right hand (`u64`, an
/// entity's bits; 0 for none): the Souls player, whose catalyst is in the right hand (owner,
/// 2026-12-10: the projectiles came from the left). [`cast_from_right_hand`] writes it, the
/// missile launch reads it.
pub const RIGHT_HAND_CASTER: &str = "souls.right_hand_caster";

/// Have `unit`'s spell missiles leave from its right hand (`None`: nobody's).
pub fn cast_from_right_hand(unit: Option<Entity>) {
    let bits = unit.map_or(0, Entity::to_bits);
    if crate::live::var(RIGHT_HAND_CASTER, 0_u64) != bits {
        crate::live::set_var(RIGHT_HAND_CASTER, bits);
    }
}

/// Whether `caster`'s spell missiles leave from its right hand.
pub(crate) fn launches_right_handed(caster: Entity) -> bool {
    crate::live::var(RIGHT_HAND_CASTER, 0_u64) == caster.to_bits()
}

/// The stock basic shots of a bow, gun or crossbow.
const SPELL_AUTO_SHOT: u32 = 75;
const SPELL_SHOOT: u32 = 3018;
/// Wand Shoot, the stock wand spell.
pub const SPELL_WAND_SHOOT: u32 = 5019;
/// Live-store name of "the Elden Ring effects fly the Souls player's wand bolts" (`bool`;
/// off unless `[live]` `er_wand_bolts` is on): `benilla-souls`' `er_fx` sets it while its bake has
/// the spells' bullets, and flies each bolt as its Elden Ring spell along the flight here.
/// [`fly_wand_bolt`] then flies its missile unseen: it still lands, hands off and sounds as
/// before. Off, a wand flies its school's own bolt ([`wand_bolt`]; owner, 2026-12-13). A
/// catalyst's spell ([`fly_spell_bolt`]) keeps its own missile (owner, 2026-12-12).
pub const ER_FX_BOLTS: &str = "souls.er_fx.bolts";
/// Live-store name of the bolts flown unseen for the Elden Ring effects (`Vec<QuietImpact>`):
/// their arrival plays the flinch and rings the impact's sound, and the Elden Ring bullet's own
/// hit is the look (owner, 2026-12-11: the stock "bullet impact" star is "stupid").
const QUIET_IMPACTS: &str = "souls.er_fx.quiet_impacts";
/// At most this many wait; a bolt noted this long ago, seconds, no longer quiets anything.
const QUIET_IMPACT_KEEP: usize = 16;
const QUIET_IMPACT_SECONDS: f32 = 10.0;

crate::live_state! {
    /// A bolt flown unseen: its caster's bits, its missile's spell id (a flight's token), when
    /// it was flown and the sound its stock impact kit rings (0 none).
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    struct QuietImpact {
        caster: u64,
        id: u32,
        at: f32,
        sound: u32,
    }
}

/// Note `caster`'s missile `id`, flown unseen at `now`, whose impact kit rings `sound`.
fn note_quiet_impact(caster: Entity, id: u32, now: f32, sound: Option<u32>) {
    crate::live::with_var(QUIET_IMPACTS, |list: &mut Vec<QuietImpact>| {
        list.retain(|q| now - q.at < QUIET_IMPACT_SECONDS);
        if list.len() >= QUIET_IMPACT_KEEP {
            list.remove(0);
        }
        list.push(QuietImpact {
            caster: caster.to_bits(),
            id,
            at: now,
            sound: sound.unwrap_or(0),
        });
    });
}

/// Whether `caster`'s missile `id`, arriving at `at` at `now`, is a bolt the Elden Ring effects
/// draw: its stock impact look is then not played (the caller plays the flinch alone), and its
/// impact kit's sound rings there instead.
pub(crate) fn quiet_impact(
    commands: &mut Commands,
    caster: Entity,
    id: u32,
    at: Vec3,
    now: f32,
) -> bool {
    let bits = caster.to_bits();
    let taken = crate::live::with_var(QUIET_IMPACTS, |list: &mut Vec<QuietImpact>| {
        let i = list
            .iter()
            .position(|q| q.caster == bits && q.id == id && now - q.at < QUIET_IMPACT_SECONDS)?;
        Some(list.remove(i))
    });
    let Some(quiet) = taken else {
        return false;
    };
    if quiet.sound != 0 && at.is_finite() {
        let kit_sound = quiet.sound;
        commands.queue(move |world: &mut World| {
            world.write_message(crate::creature_anim::SpellKitSound::PlayAt { pos: at, kit_sound });
        });
    }
    true
}
/// Live-store name of the clip the Souls mode's last wand bolt was cast with (`u16`, an
/// `AnimationData.dbc` id; 0 for none): [`fly_wand_bolt`] writes it, and the clip is paced and
/// watched as a draw's fire clip is ([`is_shot_clip`]).
pub const WAND_CAST_ANIM: &str = "souls.wand_cast_anim";

crate::live_state! {
    /// A wand bolt cast and not yet let go (owner, 2026-12-10: it left at the beginning of the
    /// cast clip). [`fly_wand_bolt`] parks it, and [`fly_loose_bolts`] sends it at `due`
    /// (`Time::elapsed_secs`). The missile then leaves the hand at once rather than at the
    /// clip's own release keys, which sit in AttackThrown's wind-up.
    #[derive(Clone, Default)]
    pub(crate) struct WandRelease {
        pub due: f32,
        pub spawn: Option<crate::creature_anim::MissileSpawn>,
    }
}
/// Live-store name of the [`WandRelease`] waiting to be let go.
const WAND_RELEASE: &str = "souls.wand_release";

/// Let go the parked wand bolt once its time `now` has come.
fn release_wand_bolt(commands: &mut Commands, now: f32) {
    let parked = crate::live::var(WAND_RELEASE, WandRelease::default());
    if parked.spawn.is_none() || now < parked.due {
        return;
    }
    crate::live::set_var(WAND_RELEASE, WandRelease::default());
    if let Some(spawn) = parked.spawn {
        commands.queue(move |world: &mut World| {
            if world.get_entity(spawn.caster).is_ok() {
                world.write_message(spawn);
            }
        });
    }
}

/// Whether `anim` is a clip of the Souls mode's shot: a draw clip ([`is_draw_clip`]), or the
/// clip its wand was last cast with.
pub fn is_shot_clip(anim: u16) -> bool {
    is_draw_clip(anim) || (anim != 0 && anim == crate::live::var(WAND_CAST_ANIM, 0_u16))
}

/// Name `unit` as the one whose wand bolts fly at `scale` times the spell's own speed (owner,
/// 2026-12-06: a little faster or slower with Intelligence); `None` gives the stock speed back.
/// Only the flight shown here changes: the server lands the damage on the spell's own clock.
pub fn pace_wand(unit: Option<Entity>, scale: f32) {
    let bits = unit.map_or(0, Entity::to_bits);
    if crate::live::var(WAND_UNIT, 0_u64) != bits {
        crate::live::set_var(WAND_UNIT, bits);
    }
    if crate::live::var(WAND_SPEED, 1.0_f32) != scale {
        crate::live::set_var(WAND_SPEED, scale);
    }
}

/// The share of its own speed `caster`'s missile of `spell_id` flies at: [`pace_wand`]'s for
/// its unit's wand bolts, held inside a half and twice the spell's speed; 1 for all else.
pub(crate) fn missile_speed(caster: Entity, spell_id: u32) -> f32 {
    if spell_id != SPELL_WAND_SHOOT || crate::live::var(WAND_UNIT, 0_u64) != caster.to_bits() {
        return 1.0;
    }
    let scale = crate::live::var(WAND_SPEED, 1.0_f32);
    if scale.is_finite() {
        scale.clamp(0.5, 2.0)
    } else {
        1.0
    }
}

/// Fly an arrow from `shooter` at `aim`, `speed` yards a second, with the model of
/// `display_id` (owner, 2026-12-06: "there is no arrows visible after the shoot"); with no
/// display it flies unseen. It is for show alone: the Souls shot's damage is the server
/// script's, and the script's spell has no visual row for the stock launcher to fly.
/// The arrow leaves at the fire clip's release key, as a stock shot's does, or when that clip
/// ends without one (`crate::entities::missile`). `token` is 0 for an arrow that flies as a
/// stock missile does, at its unit or its point; an unguided flight's token ([`arrow_token`],
/// its [`Arrow`] already in its slot) has the mover follow that flight instead.
///
/// It sounds as a stock shot does: the weapon's own visual row gives the flight loop
/// (ArrowLoop) and, through `shot_spell` (the stock basic shot of this weapon, which borrows
/// that row), the impact on the unit it reaches (its flinch and ArrowThrowHit).
pub fn fly_arrow(
    commands: &mut Commands,
    shooter: Entity,
    display_id: Option<u32>,
    aim: ArrowAim,
    speed: f32,
    token: u32,
    shot_spell: u32,
) {
    use crate::creature_anim::MissileSpawn;
    commands.queue(move |world: &mut World| {
        let look = crate::creature_anim::spell_visual::ranged_look(world, shooter);
        let (targets, grounds) = aim_lists(aim);
        world.write_message(MissileSpawn {
            caster: shooter,
            // The stock shot's id resolves the impact kit through the weapon's visual. An
            // unguided flight's token rides here instead, where the mover finds it, and the
            // flight names the impact.
            spell_id: if token == 0 { shot_spell } else { token },
            path: None,
            ammo_display_id: display_id,
            dest_tag: look.as_ref().and_then(|look| look.dest_tag),
            speed,
            school: 0,
            harmful: true,
            targets,
            grounds,
            weapon_visual: look.as_ref().map(|look| look.visual),
            missile_sound: look.as_ref().and_then(|look| look.sound),
            awaits_release: true,
        });
    });
}

/// The carriers [`spell_impact_at`] planted its impacts on, oldest first.
const IMPACT_CARRIERS: &str = "souls.shot_puff_carriers";
/// The carriers kept at once: an impact is short, so the oldest has ended by the time a new
/// one pushes it out.
const IMPACT_CARRIERS_KEEP: usize = 6;

/// A moment of a Souls shot that the weapon's own visual row has a sound for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShotSound {
    /// The draw begins: the precast kit's (a bow's pull, a gun's cock).
    Draw,
    /// The release: the cast kit's (the bowstring, the gunshot, a thrown weapon's whoosh).
    Loose,
}

/// Ring `shooter`'s ranged weapon's own sound for `moment` on it (owner, 2026-12-07:
/// "appropriate sound effects"). The stock client rings these from the shot spell's kits;
/// the Souls shot is no spell packet, so nothing rang them. A weapon whose row has no such
/// sound is silent.
pub fn shot_sound(commands: &mut Commands, shooter: Entity, moment: ShotSound) {
    use crate::creature_anim::SpellKitSound;
    commands.queue(move |world: &mut World| {
        let look = crate::creature_anim::spell_visual::ranged_look(world, shooter);
        let kit_sound = look.and_then(|look| match moment {
            ShotSound::Draw => look.precast_sound,
            ShotSound::Loose => look.cast_sound,
        });
        if let Some(kit_sound) = kit_sound {
            world.write_message(SpellKitSound::Play {
                entity: shooter,
                spell_id: 0,
                kit_sound,
            });
        }
    });
}

/// Ring `shooter`'s ranged weapon's impact sound at the point `at`: an unguided arrow that
/// struck scenery (one that strikes a unit rings it there, with the unit's flinch).
pub fn impact_sound_at(commands: &mut Commands, shooter: Entity, at: Vec3) {
    use crate::creature_anim::SpellKitSound;
    commands.queue(move |world: &mut World| {
        let look = crate::creature_anim::spell_visual::ranged_look(world, shooter);
        if let Some(kit_sound) = look.and_then(|look| look.impact_sound) {
            world.write_message(SpellKitSound::PlayAt { pos: at, kit_sound });
        }
    });
}

/// The missile lists that fly one projectile at `aim`.
fn aim_lists(
    aim: ArrowAim,
) -> (
    Vec<crate::creature_anim::spell_visual::MissileTarget>,
    Vec<crate::creature_anim::spell_visual::GroundShot>,
) {
    use crate::creature_anim::spell_visual::{GroundShot, MissileTarget};
    match aim {
        ArrowAim::Unit(unit) => (
            vec![MissileTarget {
                unit,
                miss: None,
                reflect: 0,
            }],
            Vec::new(),
        ),
        ArrowAim::Point(at) => (
            Vec::new(),
            vec![GroundShot {
                at,
                list: crate::creature_anim::GroundList::Hits(Vec::new()),
            }],
        ),
    }
}

/// What a catalyst spell cast with no unit to take it needs (owner, 2026-12-10: such a cast is a
/// projectile shot, as a wand's): its cost in its power (raw, as the server counts it), its cast
/// time, cooldowns and missile speed, and how far it reaches, off the client's spell data with
/// the player's own modifiers.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct SpellBoltNumbers {
    pub cost: u32,
    pub power_type: u8,
    pub cast_ms: u32,
    /// The spell's own (or its category's) cooldown, ms.
    pub cooldown_ms: u32,
    /// Yards a second; 0 for a spell with no missile.
    pub speed: f32,
    /// The spell's longest range, yards.
    pub range: f32,
}

/// Reads [`SpellBoltNumbers`] (the inputs the UI's spell queries read).
#[derive(bevy::ecs::system::SystemParam)]
pub struct SpellBoltData<'w> {
    spells: Option<Res<'w, crate::ui_action::Spells>>,
    modifiers: Res<'w, crate::spell::SpellModifiers>,
    lines: Option<Res<'w, crate::ui_spellbook::SkillLines>>,
    items: Res<'w, crate::items::Items>,
}

/// What a spell is, as far as choosing the body's cast motion goes.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct SpellCastShape {
    /// `School`: 0 physical, 1 holy, 2 fire, 3 nature, 4 frost, 5 shadow, 6 arcane.
    pub school: u32,
    /// An effect heals (`SPELL_EFFECT_HEAL` 10, `HEAL_MAX_HEALTH` 67, `HEAL_PCT` 136).
    pub heals: bool,
    /// An effect's target starts at the caster (`TARGET_SRC_CASTER` 22): an area around it.
    pub around_caster: bool,
    /// A channel (`AttributesEx` `0x4` or `0x40`).
    pub channel: bool,
}

impl SpellCastShape {
    /// The shape of the `Spell.dbc` row `def`.
    pub fn of(def: &benilla_formats::SpellDisplay) -> Self {
        Self {
            school: def.school,
            heals: def.effects.iter().any(|e| matches!(e, 10 | 67 | 136)),
            around_caster: def.effect_implicit_target_a.contains(&22),
            channel: def.attributes_ex & 0x44 != 0,
        }
    }
}

/// Whether a spell may leave the hand early with a share of itself (a tap, owner 2026-12-12): it
/// does damage or healing, at once or over time, takes no control of its target (a slow is no
/// control) and is no channel.
pub fn tappable(def: &benilla_formats::SpellDisplay) -> bool {
    let mut does = false;
    for (effect, aura) in def.effects.into_iter().zip(def.effect_apply_aura) {
        match effect {
            // SCHOOL_DAMAGE, HEALTH_LEECH, HEAL, HEAL_MAX_HEALTH, HEAL_PCT.
            2 | 9 | 10 | 67 | 136 => does = true,
            // APPLY_AURA, PERSISTENT_AREA_AURA, APPLY_AREA_AURA_PARTY.
            6 | 27 | 35 => match aura {
                // PERIODIC_DAMAGE, PERIODIC_HEAL, PERIODIC_LEECH, PERIODIC_DAMAGE_PERCENT.
                3 | 8 | 53 | 89 => does = true,
                // MOD_POSSESS, CONFUSE, CHARM, FEAR, STUN, PACIFY, ROOT, SILENCE, PACIFY_SILENCE.
                2 | 5 | 6 | 7 | 12 | 25 | 26 | 27 | 60 => return false,
                _ => {}
            },
            _ => {}
        }
    }
    does && !SpellCastShape::of(def).channel
}

/// Live-store name of how far the server pushed our cast back since the last frame, ms (`u32`):
/// `spell::net` adds to it, the Souls cast takes it.
pub const PUSHBACK_MS: &str = "spell.pushback_ms";

impl SpellBoltData<'_> {
    /// [`tappable`], of `spell_id`; `false` with no spell data.
    pub fn tappable(&self, spell_id: u32) -> bool {
        self.spells
            .as_deref()
            .and_then(|spells| spells.catalog.get(spell_id))
            .is_some_and(tappable)
    }

    /// Whether `spell_id` is cast by hand, so the body plays an Elden Ring cast motion for it
    /// (owner, 2026-12-10: "use ER animations for casting by default"): a magic school spell, not
    /// passive, not an ability (`Attributes` `0x10`), a trade spell (`0x20`), a next-swing
    /// strike (`0x4`, `0x400`) or an auto-repeat shot (`AttributesEx2` `0x20`).
    pub fn casts_by_hand(&self, spell_id: u32) -> bool {
        let Some(def) = self
            .spells
            .as_deref()
            .and_then(|spells| spells.catalog.get(spell_id))
        else {
            return false;
        };
        def.school != 0
            && !def.passive
            && def.attributes & (0x4 | 0x10 | 0x20 | 0x400) == 0
            && def.attributes_ex2 & 0x20 == 0
    }

    /// `spell_id`'s shape; `None` with no spell data.
    pub fn shape(&self, spell_id: u32) -> Option<SpellCastShape> {
        let spells = self.spells.as_deref()?;
        Some(SpellCastShape::of(spells.catalog.get(spell_id)?))
    }

    /// `spell_id`'s numbers for the player whose fields are `me`; `None` with no spell data.
    pub fn numbers(&self, me: &crate::net::ObjectStore, spell_id: u32) -> Option<SpellBoltNumbers> {
        let spells = self.spells.as_deref()?;
        let def = spells.catalog.get(spell_id)?;
        let skills = crate::spell::PlayerSkills {
            lines: self.lines.as_deref().map(|lines| &lines.catalog),
            spells: Some(&spells.catalog),
            items: Some(&self.items),
        };
        let cost = crate::spell::usable::power_cost(
            def,
            me,
            skills,
            &self.modifiers,
            &mut crate::spell::Unrecorded,
        );
        let level = crate::spell::SpellLevel::Player {
            me: Some(me),
            skills,
        };
        let cast_ms = spells.cast_time_ms(def, Some(&me.0), level, &self.modifiers);
        Some(SpellBoltNumbers {
            cost: cost.max(0) as u32,
            power_type: def.power_type as u8,
            cast_ms,
            cooldown_ms: def.recovery_ms.max(def.category_recovery_ms),
            speed: def.speed.max(0.0),
            range: spells
                .ranges
                .get(def.range_index)
                .map_or(0.0, |range| range.max),
        })
    }
}

crate::live_state! {
    /// A spell bolt that struck a unit and waits for the server's cast that lands it: that
    /// cast's GO flies no second missile ([`take_spell_bolt_go`]).
    #[derive(Clone, Copy, Default, PartialEq, Debug)]
    pub struct SpellBoltGo {
        /// The caster entity's bits.
        pub caster: u64,
        pub spell: u32,
        /// When it struck, seconds.
        pub at: f32,
    }
}

/// Live-store name of the [`SpellBoltGo`] notes (`Vec<SpellBoltGo>`).
pub const SPELL_BOLT_GOS: &str = "souls.spell_bolt_gos";
/// How many struck spell bolts may wait for their GO at once; the oldest goes first.
const SPELL_BOLT_GOS_MAX: usize = 8;

/// Note that `caster`'s bolt of `spell_id` struck at `at` (seconds): its landing cast flies
/// nothing more.
pub fn await_spell_bolt_go(caster: Entity, spell_id: u32, at: f32) {
    crate::live::with_var::<Vec<SpellBoltGo>, _>(SPELL_BOLT_GOS, |list| {
        list.push(SpellBoltGo {
            caster: caster.to_bits(),
            spell: spell_id,
            at,
        });
        while list.len() > SPELL_BOLT_GOS_MAX {
            list.remove(0);
        }
    });
}

/// Drop the struck bolts noted before `before` (seconds): a landing cast the server refused.
pub fn forget_spell_bolt_gos(before: f32) {
    crate::live::with_var::<Vec<SpellBoltGo>, _>(SPELL_BOLT_GOS, |list| {
        list.retain(|note| note.at >= before);
    });
}

/// Whether `caster`'s GO of `spell_id` lands a spell bolt that already flew; the note is used up.
pub(crate) fn take_spell_bolt_go(caster: Entity, spell_id: u32) -> bool {
    crate::live::with_var::<Vec<SpellBoltGo>, _>(SPELL_BOLT_GOS, |list| {
        let at = list
            .iter()
            .position(|note| note.caster == caster.to_bits() && note.spell == spell_id);
        at.map(|at| list.remove(at)).is_some()
    })
}

/// An edge of a Souls spell bolt's cast, which no server packet marks (the server hears of the
/// bolt only once it is loosed).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SpellBoltEdge {
    /// The cast time begins: the spell's precast kit (its hold clip, sound loop and hand
    /// effects) plays on the caster, as a stock `SMSG_SPELL_START` plays it.
    Start,
    /// The bolt is loosed: the precast ends; [`fly_spell_bolt`] plays the cast kit.
    Release,
    /// A roll or the catalyst put away ended the cast: the precast ends with nothing loosed.
    Cancel,
}

/// Play `caster`'s spell bolt cast edge `edge` for `spell_id` (owner, 2026-12-10: the cast time
/// needs its animation and sound).
pub fn spell_bolt_edge(
    commands: &mut Commands,
    caster: Entity,
    spell_id: u32,
    edge: SpellBoltEdge,
) {
    use crate::creature_anim::{CastEvent, CastEventKind, PlaySeq};
    commands.queue(move |world: &mut World| {
        let seq = world
            .get_resource_mut::<PlaySeq>()
            .map_or(0, |mut seq| seq.next());
        world.write_message(CastEvent {
            entity: caster,
            spell_id,
            kind: match edge {
                SpellBoltEdge::Start => CastEventKind::Start,
                SpellBoltEdge::Release => CastEventKind::Reap,
                SpellBoltEdge::Cancel => CastEventKind::Fail,
            },
            cast_flags: CastEvent::DRAWN_HERE,
            item_cast: false,
            seq,
        });
    });
}

/// Play spell `spell_id`'s impact (its impact kit: effect and sound) at the point `at`, where its
/// bolt struck scenery (owner, 2026-12-10). It plays on a bare carrier there,
/// the carriers freed in turn.
pub fn spell_impact_at(commands: &mut Commands, at: Vec3, spell_id: u32) {
    use crate::creature_anim::{CastEvent, CastEventKind, PlaySeq};
    if spell_id == 0 || !at.is_finite() {
        return;
    }
    commands.queue(move |world: &mut World| {
        let carrier = world
            .spawn((
                Transform::from_translation(at),
                GlobalTransform::from_translation(at),
            ))
            .id();
        let mut carriers = crate::live::var(IMPACT_CARRIERS, Vec::<Entity>::new());
        carriers.push(carrier);
        while carriers.len() > IMPACT_CARRIERS_KEEP {
            let old = carriers.remove(0);
            if let Ok(entity) = world.get_entity_mut(old) {
                entity.despawn();
            }
        }
        crate::live::set_var(IMPACT_CARRIERS, carriers);
        let seq = world
            .get_resource_mut::<PlaySeq>()
            .map_or(0, |mut seq| seq.next());
        world.write_message(CastEvent {
            entity: carrier,
            spell_id,
            kind: CastEventKind::Impact {
                weapon_visual: None,
                wound: false,
            },
            cast_flags: 0,
            item_cast: false,
            seq,
        });
    });
}

/// Fly `shooter`'s spell `spell_id` as a bolt with no unit to home on (owner, 2026-12-10): the
/// spell's own cast clip and launch sound play, and its own missile flies at `aim`, `speed`
/// yards a second, as [`fly_wand_bolt`] flies a wand's, with the flight's `token`. A spell with
/// no visual row flies nothing seen (the flight is still judged).
pub fn fly_spell_bolt(
    commands: &mut Commands,
    shooter: Entity,
    spell_id: u32,
    aim: ArrowAim,
    speed: f32,
    token: u32,
) {
    use crate::creature_anim::{ActionAnim, MissileSpawn, PlaySeq};
    commands.queue(move |world: &mut World| {
        let Some(look) = spell_bolt_look(world, spell_id) else {
            return;
        };
        if let Some(kit_sound) = look.cast_sound {
            world.write_message(crate::creature_anim::SpellKitSound::Play {
                entity: shooter,
                spell_id: 0,
                kit_sound,
            });
        }
        if let Some(anim_id) = look.cast_anim {
            let seq = world
                .get_resource_mut::<PlaySeq>()
                .map_or(0, |mut seq| seq.next());
            world.write_message(ActionAnim {
                entity: shooter,
                contact_in: None,
                anim_id,
                seq,
            });
        }
        let (targets, grounds) = aim_lists(aim);
        world.write_message(MissileSpawn {
            caster: shooter,
            // The flight's token: the flight names the impact (the spell's own).
            spell_id: token,
            path: look.path,
            ammo_display_id: None,
            dest_tag: look.dest_tag,
            speed,
            school: look.school,
            harmful: look.harmful,
            targets,
            grounds,
            weapon_visual: None,
            missile_sound: look.sound,
            // It is asked for as the cast motion lets it go: it waits for no clip.
            awaits_release: false,
        });
    });
}

/// What a bolt of `spell_id` looks like in flight: its own missile, or its school's default when
/// it has none (Smite, Mind Blast). `None` with no client data or no visual row.
fn spell_bolt_look(
    world: &World,
    spell_id: u32,
) -> Option<crate::creature_anim::spell_visual::SpellMissileLook> {
    use crate::creature_anim::spell_visual::spell_missile_look;
    let mut look = spell_missile_look(world, spell_id)?;
    if look.path.is_none() {
        let stand_in = default_missile_spells(look.school)
            .iter()
            .find_map(|&other| {
                spell_missile_look(world, other).filter(|other| other.path.is_some())
            });
        if let Some(other) = stand_in {
            look.path = other.path;
            look.dest_tag = other.dest_tag;
            look.sound = look.sound.or(other.sound);
        }
    }
    Some(look)
}

/// Why the Souls mode refused a spell cast on the client, before the server heard of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CastRefusal {
    /// On its cooldown or the global cooldown.
    NotReady,
    /// Short of the spell's power, by its power type.
    NoPower(u32),
    /// The aimed unit is past the spell's reach.
    OutOfRange,
    /// A ground spell with no place on the ground in sight.
    NoGround,
    /// One of the server's own casts, which it takes from nobody in the saddle.
    Mounted,
}

/// Show `why` as the stock client shows a refused cast: the red error line and its sound.
pub fn show_cast_refusal(commands: &mut Commands, why: CastRefusal) {
    let key = match why {
        CastRefusal::NotReady => "ERR_SPELL_COOLDOWN",
        CastRefusal::NoPower(power_type) => crate::ui_action::no_power_key(power_type),
        CastRefusal::OutOfRange => "SPELL_FAILED_OUT_OF_RANGE",
        CastRefusal::NoGround => "SPELL_FAILED_LINE_OF_SIGHT",
        CastRefusal::Mounted => "SPELL_FAILED_NOT_MOUNTED",
    };
    commands.queue(move |world: &mut World| {
        if let Some(errors) = world.get_resource::<crate::ui_action::UiErrorKeys>() {
            errors.push(crate::ui_action::UiError::key(key));
        }
    });
}

/// The spells whose missile a cast bolt borrows when its own spell has none (owner, 2026-12-10:
/// "for casting spells use default spell projectile"), by `School` index (0 physical, 1 holy,
/// 2 fire, 3 nature, 4 frost, 5 shadow, 6 arcane), first with a missile wins: the school's
/// signature bolt (Holy Shock's hit, Fireball, Wrath and Lightning Bolt, Frostbolt, Shadow Bolt,
/// Arcane Missiles' bolt and Arcane Barrage), then Shadow Bolt, Fireball and Frostbolt.
fn default_missile_spells(school: u32) -> &'static [u32] {
    match school {
        1 => &[25912, 686, 133, 116],
        2 => &[133, 686, 116],
        3 => &[5176, 403, 686, 133, 116],
        4 => &[116, 686, 133],
        6 => &[7268, 44425, 686, 133, 116],
        _ => &[686, 133, 116],
    }
}

/// The spell whose bolt a wand of damage `school` (`School` index) shoots: that school's own
/// (owner, 2026-12-13: a wand's shot is no Glintstone Pebble, and the stock Shoot's star is
/// "stupid"). A wand of no magic school shoots arcane's.
pub fn wand_bolt(school: u32) -> u32 {
    let school = if (1..=6).contains(&school) { school } else { 6 };
    default_missile_spells(school)[0]
}

/// Whether `spell_id`, the impact an unguided flight names, is a wand's bolt ([`wand_bolt`]).
pub fn is_wand_bolt(spell_id: u32) -> bool {
    (1..=6).any(|school| wand_bolt(school) == spell_id)
}

/// Cast `shooter`'s wand for the Souls shot (owner, 2026-12-06: a wand's manual aim is
/// unguided too, which the stock Shoot, a spell at a unit, cannot be): the wand's own launch
/// sound and cast clip play (the clip with `clip`; the Souls cast motion stands in for it) and
/// the missile of `bolt` ([`wand_bolt`]) flies at `aim`, `speed` yards a second, as [`fly_arrow`]
/// flies an arrow, with the same `token`, and lands with `bolt`'s impact. The clip's id goes to
/// [`WAND_CAST_ANIM`] for the cycle to watch. With no look for `bolt` the wand's own `SpellVisual`
/// row, the one the stock Shoot borrows, is flown.
/// The bolt leaves the hand `release_in` seconds after the cast (parked as a [`WandRelease`]),
/// not at the clip's own release keys; 0 lets it go as the stock queue would.
#[allow(clippy::too_many_arguments)]
pub fn fly_wand_bolt(
    commands: &mut Commands,
    shooter: Entity,
    bolt: u32,
    aim: ArrowAim,
    speed: f32,
    token: u32,
    release_in: f32,
    clip: bool,
) {
    use crate::creature_anim::{ActionAnim, MissileSpawn, PlaySeq};
    commands.queue(move |world: &mut World| {
        let look = crate::creature_anim::spell_visual::ranged_look(world, shooter);
        let cast = look
            .as_ref()
            .and_then(|look| look.cast_anim)
            .filter(|_| clip);
        crate::live::set_var(WAND_CAST_ANIM, cast.unwrap_or(0));
        // The launch, as the stock Shoot's cast kit rings it (ShootWandLaunchFire and its kin).
        if let Some(kit_sound) = look.as_ref().and_then(|look| look.cast_sound) {
            world.write_message(crate::creature_anim::SpellKitSound::Play {
                entity: shooter,
                spell_id: 0,
                kit_sound,
            });
        }
        if let Some(anim_id) = cast {
            let seq = world
                .get_resource_mut::<PlaySeq>()
                .map_or(0, |mut seq| seq.next());
            world.write_message(ActionAnim {
                entity: shooter,
                contact_in: None,
                anim_id,
                seq,
            });
        }
        let (targets, grounds) = aim_lists(aim);
        let held = release_in > 0.0;
        // The Elden Ring effects draw it: its model flies unseen, and its arrival rings the
        // impact's sound alone (their bullet's hit is the look).
        let unseen = crate::live::var(ER_FX_BOLTS, false);
        let flown = spell_bolt_look(world, bolt).filter(|flown| !unseen && flown.path.is_some());
        // The spell names the impact: the bolt's own, else Shoot's through the wand's visual. An
        // unguided flight's token rides here instead, and the flight names the impact.
        let spell_id = match (token, &flown) {
            (0, Some(_)) => bolt,
            (0, None) => SPELL_WAND_SHOOT,
            _ => token,
        };
        if unseen {
            let now = world
                .get_resource::<Time>()
                .map_or(0.0, |time| time.elapsed_secs());
            let sound = look.as_ref().and_then(|look| look.impact_sound);
            note_quiet_impact(shooter, spell_id, now, sound);
        }
        let spawn = MissileSpawn {
            caster: shooter,
            spell_id,
            path: match &flown {
                Some(flown) => flown.path.clone(),
                None => look
                    .as_ref()
                    .and_then(|look| look.model.clone())
                    .filter(|_| !unseen),
            },
            ammo_display_id: None,
            dest_tag: match &flown {
                Some(flown) => flown.dest_tag,
                None => look.as_ref().and_then(|look| look.dest_tag),
            },
            speed,
            school: flown.as_ref().map_or(0, |flown| flown.school),
            harmful: true,
            targets,
            grounds,
            // The wand's visual would stand in for the bolt's own impact.
            weapon_visual: look
                .as_ref()
                .filter(|_| flown.is_none())
                .map(|look| look.visual),
            missile_sound: match &flown {
                Some(flown) => flown.sound,
                None => look.as_ref().and_then(|look| look.sound),
            },
            // Held here, it leaves the hand when it is sent. Else the clip's keys release it;
            // with no cast clip nothing would, so it leaves at once.
            awaits_release: !held && cast.is_some(),
        };
        if !held {
            world.write_message(spawn);
            return;
        }
        let now = world
            .get_resource::<Time>()
            .map_or(0.0, |time| time.elapsed_secs());
        // A bolt still parked goes first: one cast never swallows another.
        let before = crate::live::var(WAND_RELEASE, WandRelease::default());
        if let Some(earlier) = before.spawn {
            world.write_message(earlier);
        }
        crate::live::set_var(
            WAND_RELEASE,
            WandRelease {
                due: now + release_in,
                spawn: Some(spawn),
            },
        );
    });
}

/// The scenery a shot's line can strike: terrain, building walls and static doodad hulls, the
/// set the mouse pick's occlusion trace uses (`crate::target::hover`), and the hulls of
/// server-spawned objects (doors, transports) with their WMO cargo. Units are not in it: their
/// collision is the mover's capsule, not a world collider.
#[derive(bevy::ecs::system::SystemParam)]
pub struct Scenery<'w, 's> {
    spatial: avian3d::prelude::SpatialQuery<'w, 's>,
    occluders: Query<'w, 's, (), With<benilla_world::collision::PickOccluder>>,
    /// Every other physics hull: the GameObject lane (`entities::attach`, `wmo_props`) attaches
    /// these outside the terrain streamer, on the default layer that
    /// [`benilla_world::collision::WorldCollision::body_filter`] already includes. `PickOccluder`
    /// deliberately leaves them out (they are the mouse's object trace), so the shot filter adds
    /// them here.
    objects: Query<'w, 's, (), With<avian3d::prelude::Collider>>,
}

/// A shot's line may end this far inside scenery, yards: a target that stands against a wall or
/// in a bush's hull is still hit.
const SCENERY_END_SLACK_YARDS: f32 = 1.0;
/// A hull the line starts inside (nearer than this, yards) is one the shooter stands in: it is
/// passed over, and the line is tried again without it.
const SCENERY_START_SLACK_YARDS: f32 = 0.05;

impl Scenery<'_, '_> {
    /// Where the line from `from` to `to` first strikes scenery, if it does before `to` (less
    /// `SCENERY_END_SLACK_YARDS`): a line of sight to a body.
    pub fn struck(&self, from: Vec3, to: Vec3) -> Option<Vec3> {
        self.first_hit(from, to, SCENERY_START_SLACK_YARDS, SCENERY_END_SLACK_YARDS)
    }

    /// Where the line from `from` to `to` first strikes scenery, up to `end_slack` yards short
    /// of `to`. A hull struck within `start_slack` yards of `from` is one the line began inside
    /// and is passed over. With neither slack, one step of a flight: nothing is passed over,
    /// so a wall met at a step's very start still stops the arrow.
    pub fn first_hit(
        &self,
        from: Vec3,
        to: Vec3,
        start_slack: f32,
        end_slack: f32,
    ) -> Option<Vec3> {
        let line = to - from;
        let length = line.length() - end_slack.max(0.0);
        let dir = Dir3::new(line).ok()?;
        if length <= 0.0 {
            return None;
        }
        let filter = benilla_world::collision::WorldCollision::body_filter();
        // The hulls the shooter stands in, found one try at a time.
        let mut inside: Vec<Entity> = Vec::new();
        for _ in 0..4 {
            let hit =
                self.spatial
                    .cast_ray_predicate(from, dir, length, true, &filter, &|entity| {
                        (self.occluders.contains(entity) || self.objects.contains(entity))
                            && !inside.contains(&entity)
                    })?;
            if start_slack <= 0.0 || hit.distance > start_slack {
                return Some(from + *dir * hit.distance);
            }
            inside.push(hit.entity);
        }
        None
    }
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

crate::live_state! {
    /// A held bolt's hit the server is about to deal (owner, 2026-12-07: "shadowbolt deals its
    /// damage after a delay, and the caster swings its attack animation to deal it"). The server
    /// script deals a held hit with ALE's `DealDamage`, which sends it as a melee swing
    /// (`SMSG_ATTACKERSTATEUPDATE`). `benilla-souls` notes each `hit` or `guard` verdict it sends;
    /// the swing handler takes the caster's next swing on us as that hit
    /// ([`take_bolt_landing`]): no swing clip on the caster and no second flinch on us, the
    /// numbers and the line as they come.
    #[derive(Clone, Copy, Default, PartialEq, Debug)]
    pub struct BoltLanding {
        /// The caster's guid.
        pub caster: u64,
        /// The note goes at this time, seconds: the server deals within a round trip.
        pub until: f32,
    }
}

/// Live-store name of the [`BoltLanding`]s waiting (`Vec<BoltLanding>`).
pub const BOLT_LANDINGS: &str = "souls.bolt_landings";
/// A note waits this long for its hit, seconds: a round trip and the server's tick, with room.
pub const BOLT_LANDING_SECONDS: f32 = 1.5;

/// Note that `caster`'s held hit on us is about to land (a `hit` or `guard` verdict sent at
/// `now`), and drop notes past their time.
pub fn expect_bolt_landing(caster: u64, now: f32) {
    crate::live::with_var::<Vec<BoltLanding>, _>(BOLT_LANDINGS, |list| {
        list.retain(|landing| landing.until > now);
        list.push(BoltLanding {
            caster,
            until: now + BOLT_LANDING_SECONDS,
        });
    });
}

/// Drop the notes past their time.
pub fn expire_bolt_landings(now: f32) {
    if crate::live::var(BOLT_LANDINGS, Vec::<BoltLanding>::new()).is_empty() {
        return;
    }
    crate::live::with_var::<Vec<BoltLanding>, _>(BOLT_LANDINGS, |list| {
        list.retain(|landing| landing.until > now);
    });
}

/// Whether a melee swing from `attacker` is a held bolt's hit landing: it takes the oldest note
/// for that caster.
pub(crate) fn take_bolt_landing(attacker: u64) -> bool {
    crate::live::with_var::<Vec<BoltLanding>, _>(BOLT_LANDINGS, |list| {
        match list.iter().position(|landing| landing.caster == attacker) {
            Some(at) => {
                list.remove(at);
                true
            }
            None => false,
        }
    })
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

// ── How a creature bolt at us is shown (owner, 2026-12-07: "polish mob projectiles, how they
// work and how they are shown") ──
//
// The judge's verdict reaches the server a moment after the bolt arrives, so the flight cannot
// wait for it. The mover shows what the judge will most likely say instead, from the defence
// `benilla-souls` publishes each frame ([`BoltDefence`]): a bolt that lands off our body or
// meets the roll's i-frames flies on through and lands where its line meets the scenery
// ([`LooseBolt`]); one that meets a raised guard facing its caster plays the shield block and,
// an arrow, glances off and falls; one that hits plays its impact and flinch, and an arrow stays
// in us ([`StuckArrow`]).

crate::live_state! {
    /// The defence a creature bolt arriving now meets, for the mover's look ([`bolt_look`]).
    /// `benilla-souls` writes it each frame while it judges bolts, and the default otherwise.
    #[derive(Clone, Copy, Default, PartialEq, Debug)]
    pub struct BoltDefence {
        /// The roll's i-frames cover this moment, with the judge's tolerance either side.
        pub dodging: bool,
        /// The yaw the raised guard faces (0 faces −Z, as `benilla-souls` measures facing);
        /// `None` while no guard is up.
        pub guard_yaw: Option<f32>,
    }
}

/// Live-store name of [`BoltDefence`].
pub const BOLT_DEFENCE: &str = "souls.bolt_defence";
/// A raised guard takes a bolt whose caster is within this angle of where it faces, radians.
/// The judge uses the same.
pub const BOLT_GUARD_HALF_ANGLE: f32 = std::f32::consts::FRAC_PI_3;

/// What a creature bolt's arrival on us is shown as.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum BoltLook {
    /// It strikes: its impact and the flinch.
    Hit,
    /// It goes past or through us (off our body, or into the roll): it flies on.
    Passed,
    /// A raised guard facing its caster takes it: the block, no flinch.
    Guarded,
}

/// How the bolt from `caster` (its position, if it is still seen) that reached `me` is shown.
/// One that landed off our body (`near` false) passes, whatever the defence.
pub(crate) fn bolt_look(near: bool, me: Vec3, caster: Option<Vec3>) -> BoltLook {
    if !near {
        return BoltLook::Passed;
    }
    let defence = crate::live::var(BOLT_DEFENCE, BoltDefence::default());
    look_for(defence, me, caster)
}

/// [`bolt_look`] for a bolt on our body, given the defence.
fn look_for(defence: BoltDefence, me: Vec3, caster: Option<Vec3>) -> BoltLook {
    if defence.dodging {
        return BoltLook::Passed;
    }
    match defence.guard_yaw {
        // A caster we cannot see is guarded against as if in front, as the judge does.
        Some(yaw) if caster.is_none_or(|at| guard_covers(yaw, at - me)) => BoltLook::Guarded,
        _ => BoltLook::Hit,
    }
}

/// Whether a guard facing `yaw` covers a bolt from the direction `to_caster` (level is enough).
pub fn guard_covers(yaw: f32, to_caster: Vec3) -> bool {
    let toward = f32::atan2(-to_caster.x, -to_caster.z);
    let off = (toward - yaw + std::f32::consts::PI).rem_euclid(std::f32::consts::TAU)
        - std::f32::consts::PI;
    off.abs() <= BOLT_GUARD_HALF_ANGLE
}

/// Whether a missile flying the model `path` (the missile's model key: an M2 path, or `ammo:`
/// and an item display) is an arrow or a bolt that stays where it strikes: ammunition, or a
/// spell missile whose model is an arrow. A spell's bolt of fire or frost is not.
pub(crate) fn sticks_like_arrow(path: Option<&str>) -> bool {
    path.is_some_and(|path| {
        path.starts_with("ammo:") || path.to_ascii_lowercase().contains("arrow")
    })
}

/// A creature bolt that did not stay on us, flying on: past us, through a roll, or glanced off
/// a guard. The missile's own entity and model, with the flight taken off; [`fly_loose_bolts`]
/// flies it on its line (an arrow under gravity) until it meets the scenery. There an arrow
/// stays ([`StuckArrow`]) and a spell's bolt plays its impact on the ground; one that meets
/// nothing in its time goes.
#[derive(Component, Clone, Copy, Debug)]
pub struct LooseBolt {
    /// When it came loose, seconds.
    pub born: f32,
    /// Yards a second.
    pub velocity: Vec3,
    /// The spell it flies for, whose ground impact plays where a spell's bolt lands.
    pub spell_id: u32,
    /// Its caster: a ground impact plays on it (`CastEventKind::GroundImpact`), and an arrow
    /// rings its ranged weapon's impact sound.
    pub caster: Entity,
    /// An arrow or a bolt with a model ([`sticks_like_arrow`]): it falls, and stays where it
    /// lands.
    pub sticks: bool,
}

/// ESTIMATE: a loose bolt that meets no scenery in this long goes, seconds. `[live]`
/// `loose_bolt_seconds`.
pub const LOOSE_BOLT_SECONDS: f32 = 2.0;
/// ESTIMATE: a loose arrow falls this fast, yards a second squared. `[live]`
/// `loose_arrow_gravity`.
pub const LOOSE_ARROW_GRAVITY: f32 = 9.0;
/// A glanced arrow keeps this share of its speed, turned back off the guard.
pub const GLANCE_SPEED_SHARE: f32 = 0.25;
/// And is thrown up this fast, yards a second, so it tumbles off the guard before it falls.
pub const GLANCE_LIFT: f32 = 3.0;

/// The velocity of an arrow that glanced off a guard: back the way it came at a share of its
/// speed, a little to the side, and lifted.
pub fn glance_velocity(velocity: Vec3) -> Vec3 {
    let back = -velocity * GLANCE_SPEED_SHARE;
    let side = Vec3::Y.cross(velocity).normalize_or_zero() * velocity.length() * 0.1;
    back + side + Vec3::Y * GLANCE_LIFT
}

/// Fly the [`LooseBolt`]s on, and land each where its line meets the scenery. Run by the Souls
/// mode's dispatcher (`benilla-souls`), which also places the arrows it leaves
/// (`ranged::stuck_arrows`) right after.
pub fn fly_loose_bolts(
    time: Res<Time>,
    config: Option<Res<crate::souls::SoulsConfig>>,
    mut commands: Commands,
    mut bolts: Query<(Entity, &mut Transform, &mut LooseBolt)>,
    scenery: Scenery,
    mut impacts: MessageWriter<crate::creature_anim::CastEvent>,
    mut play_seq: ResMut<crate::creature_anim::PlaySeq>,
) {
    let dt = time.delta_secs();
    let now = time.elapsed_secs();
    let number = |name: &str, default: f32| {
        config
            .as_deref()
            .map_or(default, |config| config.live_number(name, default))
    };
    release_wand_bolt(&mut commands, now);
    let life = number("loose_bolt_seconds", LOOSE_BOLT_SECONDS).clamp(0.2, 10.0);
    let gravity = number("loose_arrow_gravity", LOOSE_ARROW_GRAVITY).clamp(0.0, 40.0);
    for (entity, mut tf, mut bolt) in &mut bolts {
        if bolt.sticks {
            bolt.velocity.y -= gravity * dt;
        }
        let from = tf.translation;
        let to = from + bolt.velocity * dt;
        let Some(at) = scenery.first_hit(from, to, 0.0, 0.0) else {
            if now - bolt.born > life || !to.is_finite() {
                commands.entity(entity).despawn();
                continue;
            }
            tf.translation = to;
            if let Some(dir) = bolt.velocity.try_normalize() {
                tf.rotation = crate::entities::missile_facing(dir);
            }
            continue;
        };
        tf.translation = at;
        if bolt.sticks {
            // An arrow stays where it struck, for the Souls follower to sink and keep.
            impact_sound_at(&mut commands, bolt.caster, at);
            commands
                .entity(entity)
                .remove::<LooseBolt>()
                .insert(StuckArrow::new(now, None));
        } else {
            // A spell's bolt bursts where it struck, as one flown at a point does.
            impacts.write(crate::creature_anim::CastEvent {
                entity: bolt.caster,
                spell_id: bolt.spell_id,
                kind: crate::creature_anim::CastEventKind::GroundImpact { pos: at },
                cast_flags: 0,
                item_cast: false,
                seq: play_seq.next(),
            });
            commands.entity(entity).despawn();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Spell.dbc's own effects and auras: what may be tapped, and what takes its whole cast.
    #[test]
    fn spells_that_tap() {
        let spell = |effects: [u32; 3], auras: [u32; 3]| benilla_formats::SpellDisplay {
            effects,
            effect_apply_aura: auras,
            ..Default::default()
        };
        for (name, effects, auras) in [
            ("Frostbolt", [2, 6, 0], [0, 33, 0]),
            ("Immolate", [2, 6, 0], [0, 3, 0]),
            ("Vampiric Touch", [6, 0, 0], [3, 0, 0]),
            ("Flash Heal", [10, 0, 0], [0, 0, 0]),
            ("Flamestrike", [2, 27, 0], [0, 3, 0]),
        ] {
            assert!(tappable(&spell(effects, auras)), "{name}");
        }
        for (name, effects, auras) in [
            ("Entangling Roots", [6, 6, 0], [26, 3, 0]),
            ("Polymorph", [6, 0, 0], [5, 0, 0]),
            ("Fear", [6, 0, 0], [7, 0, 0]),
            ("Resurrection", [18, 0, 0], [0, 0, 0]),
        ] {
            assert!(!tappable(&spell(effects, auras)), "{name}");
        }
        let missiles = benilla_formats::SpellDisplay {
            attributes_ex: 0x4,
            ..spell([2, 0, 0], [0, 0, 0])
        };
        assert!(!tappable(&missiles), "a channel");
    }

    /// A wand shoots its own school's bolt: a fire wand a Fireball, a frost one a Frostbolt.
    #[test]
    fn a_wand_shoots_its_own_schools_bolt() {
        for (school, bolt) in [
            (2, 133),
            (3, 5176),
            (4, 116),
            (5, 686),
            (6, 7268),
            (0, 7268),
        ] {
            assert_eq!(wand_bolt(school), bolt, "school {school}");
            assert!(is_wand_bolt(bolt));
        }
        for shot in [SPELL_AUTO_SHOT, SPELL_SHOOT, SPELL_WAND_SHOOT, 0] {
            assert!(!is_wand_bolt(shot), "{shot}");
        }
    }

    #[test]
    fn arcane_listed_and_instant_spells_home_the_rest_fly_straight() {
        let mut bolts = IncomingBolts::default();
        assert!(bolts.straight(116, 4, 28.0), "a frostbolt flies straight");
        assert!(!bolts.straight(5143, SCHOOL_ARCANE, 20.0), "arcane homes");
        assert!(!bolts.straight(589, 5, 0.0), "no projectile is homing");
        bolts.homing.insert(116);
        assert!(!bolts.straight(116, 4, 28.0), "a listed spell homes");
    }

    /// A bolt is aimed along our run for its flight time, never farther than the cap, and at
    /// our body when we stand or the numbers are not usable.
    #[test]
    fn a_straight_bolt_leads_a_runner_up_to_the_cap() {
        let aim = Vec3::new(10.0, 1.0, -4.0);
        let run = Vec3::new(3.5, 0.0, 0.0); // half of a 7 yd/s run
        assert_eq!(
            lead_point(aim, Vec3::ZERO, 1.0, 3.0),
            aim,
            "standing: no lead"
        );
        assert_eq!(
            lead_point(aim, run, 0.5, 3.0),
            aim + Vec3::new(1.75, 0.0, 0.0)
        );
        assert!(
            lead_point(aim, run, 2.0, 3.0).abs_diff_eq(aim + Vec3::new(3.0, 0.0, 0.0), 1e-4),
            "capped"
        );
        assert_eq!(lead_point(aim, run, -1.0, 3.0), aim, "a bolt already due");
        assert_eq!(
            lead_point(aim, run, 1.0, 0.0),
            aim,
            "a zero cap turns it off"
        );
        assert_eq!(lead_point(aim, Vec3::splat(f32::NAN), 1.0, 3.0), aim);
    }

    /// A bolt on our body passes through the roll, is taken by a guard facing its caster (or
    /// an unseen one), and strikes otherwise; one off our body always passes.
    #[test]
    fn a_bolt_is_shown_as_the_judge_will_say() {
        let me = Vec3::ZERO;
        let ahead = Some(Vec3::new(0.0, 0.0, -10.0)); // yaw 0 faces −Z
        let behind = Some(Vec3::new(0.0, 0.0, 10.0));
        let open = BoltDefence::default();
        let rolling = BoltDefence {
            dodging: true,
            guard_yaw: Some(0.0),
        };
        let guard = BoltDefence {
            dodging: false,
            guard_yaw: Some(0.0),
        };
        assert_eq!(look_for(open, me, ahead), BoltLook::Hit);
        assert_eq!(
            look_for(rolling, me, ahead),
            BoltLook::Passed,
            "i-frames first"
        );
        assert_eq!(look_for(guard, me, ahead), BoltLook::Guarded);
        assert_eq!(look_for(guard, me, behind), BoltLook::Hit, "from behind");
        assert_eq!(
            look_for(guard, me, None),
            BoltLook::Guarded,
            "unseen caster"
        );
        assert_eq!(
            bolt_look(false, me, ahead),
            BoltLook::Passed,
            "off our body"
        );
        // The guard's front is 120 degrees: 50 degrees off is in, 70 is out.
        let off = |deg: f32| {
            let r = deg.to_radians();
            Vec3::new(-r.sin(), 0.0, -r.cos())
        };
        assert!(guard_covers(0.0, off(50.0)) && guard_covers(0.0, off(-50.0)));
        assert!(!guard_covers(0.0, off(70.0)));
        assert!(
            guard_covers(3.0, off(3.5_f32.to_degrees())),
            "wraps past pi"
        );
    }

    /// Ammunition and arrow models stay where they strike; spell bolts and none do not. A glanced
    /// arrow goes back the way it came, slower, and up.
    #[test]
    fn arrows_stick_and_glance() {
        assert!(sticks_like_arrow(Some("ammo:5996")));
        assert!(sticks_like_arrow(Some(
            "Spells\\Missile_Arrow_Fire.m2" // a spell missile drawn as an arrow
        )));
        assert!(!sticks_like_arrow(Some("Spells\\Frostbolt.m2")));
        assert!(!sticks_like_arrow(None));
        let v = Vec3::new(0.0, 0.0, 20.0);
        let g = glance_velocity(v);
        assert!(g.z < 0.0 && g.z.abs() < v.z, "back, slower");
        assert!(g.y > 0.0, "lifted");
    }

    /// A sent verdict notes its caster's coming hit once: the next swing from that caster is
    /// taken, a second is a blow; a note past its time is gone.
    #[test]
    fn a_held_hit_is_taken_once_and_expires() {
        let caster = 0xF130_0000_0000_BEEF;
        expect_bolt_landing(caster, 10.0);
        assert!(take_bolt_landing(caster));
        assert!(!take_bolt_landing(caster), "one note, one hit");
        expect_bolt_landing(caster, 20.0);
        expire_bolt_landings(20.0 + BOLT_LANDING_SECONDS + 0.1);
        assert!(!take_bolt_landing(caster), "too late: a blow");
    }

    #[test]
    fn only_creature_and_vehicle_guids_are_held() {
        assert!(is_creature_guid(0xF130_0000_0000_0001));
        assert!(is_creature_guid(0xF150_0000_0000_0001));
        assert!(!is_creature_guid(0x0000_0000_0000_0001), "a player");
        assert!(!is_creature_guid(0xF140_0000_0000_0001), "a pet");
    }
}
