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
//! A spell that does damage or healing over a cast time is tapped or held (owner, 2026-12-12; design
//! `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`): a tap leaves at Elden Ring's
//! pace with a share of the spell, a hold builds to all of it over the cast time, and held a second
//! longer it leaves charged. The body's cast ([`super::cast_action`]) says when the spell leaves and
//! with what share. It is then this client's to loose ([`route`]): its cost and cooldown come off the
//! client's spell data and go to the server (`FREE <spell> <token> <cost> <power> <cooldown ms>
//! <share> <hold>`), which charges them, and what it reaches is named (`HIT <token> <guid> <flight ms>`,
//! `LAND <token> <x> <y> <z>`), where the server casts it so that it lands as the missile does, its
//! GO flying no second missile here (`bolts::take_spell_bolt_go`).
//!
//! From a catalyst every spell reaches [`REACH_FACTOR`] times its range (owner, 2026-12-12), and a
//! lock-on with it. A stock cast says `REACH <spell>` first, as the server range-checks it.
//!
//! Where it goes is read as it leaves, not at the press (owner, 2026-12-12): the aim may move while it
//! is held ([`follow_aim`]).
//!
//! A harmful one homes on its unit (the lock, whom the reticle is on, a hostile target). With nobody
//! to take it as it leaves, it flies along the aim as an unguided arrow, as a
//! wand's bolt does (owner, 2026-12-10; `ranged::arrow_flight`), and the first enemy body it strikes
//! takes it. A helpful one reaches its friend or the caster at once, a ground one its spot.
//!
//! Every spell the player casts by hand in Souls mode, from the bar too, plays an Elden Ring cast
//! motion (owner, 2026-12-10: "use ER animations for casting by default"), and its missiles leave
//! from the right hand, where the catalyst is (`bolts::cast_from_right_hand`).
//!
//! The press reaches here through the live store, set by [`super::input::souls_input`] (it runs
//! first in the dispatcher) when [`wants_cast`] says the heavy is a cast.

use benilla_world::view::WorldCamera;
use bevy::prelude::*;

use super::cast_action::{self, Cast, Mode, Stage, Step};
use super::cast_motion::{motion_for, BLESSING, PEBBLE};
use super::input::KeyRead;
use super::server::SoulsLink;
use super::targets::{attackable, Units};
use super::{souls_on, ErControls, SoulsConfig, SoulsState};
use crate::combat_mode::CombatModeView;
use crate::creature_anim::{CastEvent, CastEventKind, Casting, Wielded};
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
/// The cast this client looses itself ([`BoltCast`]; spell 0 for none).
const BOLT_CAST: &str = "souls.cast.bolt_cast";
/// The spell bolts in the air (`Vec<SpellBolt>`).
const BOLTS: &str = "souls.cast.bolts";
/// The bolts that struck an enemy, to be named to the server (`Vec<BoltHit>`).
const HITS: &str = "souls.cast.hits";
/// When each spell loosed here is off its cooldown again (`Vec<Ready>`).
const READY: &str = "souls.cast.ready";
/// Whether the wand's shot is held at the ready (`bool`).
const WAND_HELD: &str = "souls.cast.wand_held";

/// The most slots a character can have (Memory Stones).
const MAX_SLOTS: u8 = 10;
/// A ground spell with no unit chosen lands where the camera's line meets the scenery, within
/// this many yards of the camera.
const GROUND_REACH_YARDS: f32 = 135.0;
/// Whether the heavy is held this frame ([`super::input`] writes it).
pub(super) const HEAVY_HELD: &str = "souls.cast.heavy_held";
/// Live-store name of the press of the cast whose button came up (`f32`): pressed again before it
/// leaves, the button is the next cast's.
const LET_GO: &str = "souls.cast.let_go";
/// Live-store name of a press of the skill key for the sigil ([`super::bow_art::SIGIL`], `bool`).
const SIGIL_PRESS: &str = "souls.cast.sigil_press";
/// Live-store name of whether the running cast has a unit to home on (`bool`), for the reticle.
const HOMES: &str = "souls.cast.homes";
/// Live-store name of when the cycle key went down (`Option<f32>`, seconds), until it is let go or
/// held long enough.
const CYCLE_HELD: &str = "souls.cast.cycle_held";
/// The cycle key held this long selects the first filled slot, as Elden Ring's does, seconds.
const CYCLE_HOLD_SECONDS: f32 = 0.45;
/// A cast's start plays this many times its clip's speed (`[live]` `cast_start_speed`): at the
/// clip's own a first tap left 1.2 to 2.3 s after the press.
const START_SPEED: f32 = 1.35;
/// The counter of the tokens of bolts aimed at a unit (no arrow flight of their own).
const AIMED_COUNT: &str = "souls.cast.aimed_count";
/// The tokens of bolts aimed at a unit, clear of the arrow tokens (`bolts::ARROW_TOKEN_BASE`).
const AIMED_TOKEN_BASE: u32 = 0xF200_0000;
/// A stock cast the server has not begun this long after the press is refused, seconds.
const STOCK_START_SECONDS: f32 = 1.0;
/// A cast with nobody or nowhere to take it flashes the stamina bar this long, as a refused press.
const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// A spell bolt with no missile speed of its own flies this fast, yards a second.
const BOLT_SPEED_YARDS: f32 = 30.0;
/// Every spell cast from a catalyst reaches this many times its own range (owner, 2026-12-12); the
/// server lends the same (`rustwrath_souls_catalysts.lua`, `REACH_PERCENT`).
pub(super) const REACH_FACTOR: f32 = 3.0;
/// A spell with no range of its own counts as this long, yards; none reaches further than the
/// longest.
const BOLT_REACH_YARDS: f32 = 30.0;
const BOLT_REACH_MAX_YARDS: f32 = 135.0;
/// A struck bolt's landing cast is waited for this long, seconds, before its note is dropped.
const BOLT_GO_WAIT_SECONDS: f32 = 3.0;
/// The bolt goes from the chest, this high above the feet, yards, when the hand has not let it go.
const CHEST_YARDS: f32 = 1.3;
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

benilla_app::live_state! {
    /// A spell this client looses as it leaves the hand: at the unit `guid` (0 for none), or at
    /// `spot` on the ground.
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(super) struct BoltCast {
        pub(super) spell: u32,
        pub(super) kind: Kind,
        pub(super) guid: u64,
        pub(super) spot: Vec3,
        pub(super) cost: u32,
        pub(super) power_type: u8,
        pub(super) cooldown_ms: u32,
        pub(super) speed: f32,
        pub(super) reach: f32,
    }
}

/// How the body casts a spell of `cast_ms` milliseconds: a `tappable` one may leave early.
pub(super) fn mode_of(tappable: bool, cast_ms: u32, channel: bool) -> Mode {
    if channel {
        Mode::Channel
    } else if cast_ms == 0 {
        Mode::Instant
    } else if tappable {
        Mode::Tap
    } else {
        Mode::Whole
    }
}

/// How the heavy casts a `kind` spell when this client looses it, `nobody` there to take a harmful
/// one; `None` for a stock cast, sent at the press: what the server refuses as a `FREE` (no
/// target), a helpful or ground spell with no tap, and an instant or a channel at a unit.
pub(super) fn route(
    kind: Kind,
    tappable: bool,
    channel: bool,
    cast_ms: u32,
    nobody: bool,
) -> Option<Mode> {
    let mode = mode_of(tappable, cast_ms, channel);
    match kind {
        Kind::NoTarget => None,
        Kind::Harm if nobody && mode == Mode::Channel => Some(Mode::Instant),
        Kind::Harm if nobody => Some(mode),
        Kind::Harm => Some(mode).filter(|mode| matches!(mode, Mode::Tap | Mode::Whole)),
        Kind::Help | Kind::Ground => Some(mode).filter(|&mode| mode == Mode::Tap),
    }
}

/// Where a spell goes as it leaves the hand.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Goes {
    /// A bolt homing on its unit.
    Unit,
    /// A bolt along the aim.
    Aim,
    /// Its friend, or the caster, at once.
    Friend,
    /// Its spot on the ground.
    Spot,
}

/// Whether a unit of `health` (unknown: yes) still takes the spell: a corpse takes none, and the
/// server would drop it after the mana was paid.
fn takes_it(health: Option<u32>) -> bool {
    health != Some(0)
}

/// Where a `kind` spell goes, its unit still `there` or not.
pub(super) fn goes(kind: Kind, there: bool) -> Goes {
    match kind {
        Kind::Harm if there => Goes::Unit,
        Kind::Harm => Goes::Aim,
        Kind::Ground => Goes::Spot,
        Kind::Help | Kind::NoTarget => Goes::Friend,
    }
}

/// Whether a cast ends now: the `catalyst` out of the hand, a mount, death, its engine row taken
/// from it (`broken`), or a roll.
pub(super) fn cast_ends(
    catalyst: bool,
    mounted: bool,
    alive: bool,
    broken: bool,
    rolled: bool,
) -> bool {
    !catalyst || mounted || !alive || broken || rolled
}

/// The line that names a loosed spell to the server: what it costs, and the `share` of it and how
/// far it was held past a tap (`hold`), both in thousandths.
pub(super) fn free_line(cast: &BoltCast, token: u32, share: u16, hold: u16) -> String {
    format!(
        "FREE\t{}\t{token}\t{}\t{}\t{}\t{share}\t{hold}",
        cast.spell, cast.cost, cast.power_type, cast.cooldown_ms
    )
}

/// The wand shot's wind-up, as a bow's draw (owner, 2026-12-10: "wind up and shoot on release"):
/// Pebble's motion raises the wand over `windup` seconds and holds it there, moving, while the light
/// is held; [`wand_loose`] plays the release.
pub(super) fn wand_windup(now: f32, windup: f32) {
    let before = cast_action::current();
    let cast = cast_action::begin(
        &PEBBLE,
        Mode::Wand,
        bolts::SPELL_WAND_SHOOT,
        windup,
        1.0,
        Some(&before),
        now,
    );
    benilla_app::live::set_var(WAND_HELD, true);
    benilla_app::live::set_var(cast_action::CAST, cast);
}

/// The live-store name of the spell whose precast glows at the wand (`u32`, 0 none).
const WAND_GLOW: &str = "souls.cast.wand_glow";

/// Show the precast of `bolt`, the spell whose bolt the wand will shoot, at the hand while the shot
/// winds up, as a catalyst's cast shows its spell's. [`wand_unglow`] ends it.
pub(super) fn wand_glow(commands: &mut Commands, entity: Entity, bolt: u32) {
    wand_unglow(commands, entity, false);
    benilla_app::live::set_var(WAND_GLOW, bolt);
    bolts::spell_bolt_edge(commands, entity, bolt, bolts::SpellBoltEdge::Start);
}

/// End the wind-up's glow, if one shows: the shot was `loosed`, or given up.
pub(super) fn wand_unglow(commands: &mut Commands, entity: Entity, loosed: bool) {
    let bolt = benilla_app::live::var(WAND_GLOW, 0_u32);
    if bolt == 0 {
        return;
    }
    benilla_app::live::set_var(WAND_GLOW, 0_u32);
    let edge = if loosed {
        bolts::SpellBoltEdge::Release
    } else {
        bolts::SpellBoltEdge::Cancel
    };
    bolts::spell_bolt_edge(commands, entity, bolt, edge);
}

/// Whether the wand's shot is begun and not yet loosed, nor dropped by a roll.
pub(super) fn wand_winding() -> bool {
    let cast = cast_action::current();
    cast.mode == Mode::Wand && cast.winding()
}

/// The wand is let go at `now`: how long from here its bolt leaves the hand, and the next shot may
/// begin, seconds. `None` with no shot wound up.
pub(super) fn wand_loose(now: f32) -> Option<(f32, f32)> {
    let mut cast = cast_action::current();
    if cast.mode != Mode::Wand || !cast.winding() {
        return None;
    }
    benilla_app::live::set_var(WAND_HELD, false);
    cast.step(false, now);
    benilla_app::live::set_var(cast_action::CAST, cast);
    Some((cast.release_secs(), cast.next_secs()))
}

/// The wand's wind-up given up: it fades out.
pub(super) fn wand_drop(now: f32) {
    if wand_winding() {
        let mut cast = cast_action::current();
        cast.finish(now);
        benilla_app::live::set_var(cast_action::CAST, cast);
    }
}

/// The server's START (else its GO) of `cast`'s spell, a stock cast of `cast_ms`: the motion runs
/// to the server's time from here. `false` when the edge is another cast's.
fn follow_edge(cast: &mut Cast, start: bool, cast_ms: u32, now: f32) -> bool {
    if start {
        if cast.mode == Mode::Whole && cast.winding() {
            cast.seen = true;
            cast.cast = now - cast.pressed + cast_ms as f32 / 1000.0;
        }
        return cast.winding();
    }
    if cast.landed {
        return false;
    }
    cast.landed = true;
    if cast.mode == Mode::Whole && cast.winding() {
        cast.cast = cast.cast.min(now - cast.pressed + cast.release_secs());
    }
    true
}

/// Whether the server never began `cast`, a stock one; `holds`: it holds it now.
fn unanswered(cast: &mut Cast, holds: bool, now: f32) -> bool {
    cast.seen |= holds;
    cast.stock
        && cast.winding()
        && !cast.seen
        && (cast.mode == Mode::Channel || !cast.landed)
        && now - cast.pressed > STOCK_START_SECONDS
}

benilla_app::live_state! {
    /// A spell bolt in the air: its flight's token and its spell.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct SpellBolt {
        pub(super) token: u32,
        pub(super) spell: u32,
    }
}

benilla_app::live_state! {
    /// A spell bolt that struck the enemy `guid`.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct BoltHit {
        pub(super) token: u32,
        pub(super) guid: u64,
    }
}

benilla_app::live_state! {
    /// When `spell` is off its cooldown again, seconds.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct Ready {
        pub(super) spell: u32,
        pub(super) at: f32,
    }
}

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

/// The first filled slot.
fn first_filled(slots: &Slots) -> Option<u8> {
    let index = slots.spells.iter().position(|&(id, _)| id != 0)?;
    Some(index as u8 + 1)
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

/// The target of a `kind` spell: a harmful one takes the lock, else the hip assist's pick (whom the
/// reticle is on), else a hostile WoW target; a helpful one a friendly WoW target, else the caster.
/// `target` is the WoW target and whether we may attack it. The reticle comes before it: the last
/// enemy struck is selected by itself ([`super::targets::target_struck`]), and with that first every
/// spell went on to the same one wherever the reticle was (owner, 2026-12-12).
pub(super) fn cast_target(
    kind: Kind,
    lock: Option<u64>,
    target: Option<(u64, bool)>,
    hip: Option<u64>,
) -> Target {
    match kind {
        Kind::Harm => lock
            .or(hip)
            .or_else(|| target.filter(|&(_, hostile)| hostile).map(|(guid, _)| guid))
            .map_or(Target::None, Target::Unit),
        Kind::Help => target
            .filter(|&(_, hostile)| !hostile)
            .map_or(Target::SelfCast, |(guid, _)| Target::Unit(guid)),
        Kind::Ground => Target::Ground,
        Kind::NoTarget => Target::SelfCast,
    }
}

/// Takes a spell not yet loosed to what the aim is on now: `choice`, at `place`, the caster at `from`.
/// A unit out of its reach takes none: it goes along the aim, or to the caster. A ground spell with
/// no spot in reach keeps the last one that was, and a helpful one its friend until another is
/// targeted: an enemy a damage tick selects meanwhile does not turn it on the caster.
fn follow_aim(cast: &mut BoltCast, choice: Target, place: Option<Vec3>, from: Vec3) {
    let near = place.filter(|place| place.distance(from) <= cast.reach);
    match choice {
        Target::Unit(guid) => cast.guid = near.map_or(0, |_| guid),
        Target::Ground => cast.spot = near.unwrap_or(cast.spot),
        Target::None => cast.guid = 0,
        Target::SelfCast => {}
    }
}

/// Whether the player's own cast holds the body: a cast with a cast time, or a channel.
pub(super) fn hold(cast: Option<u32>, channel: u32) -> bool {
    cast.is_some_and(|spell| spell != 0) || channel != 0
}

/// Why a cast of `numbers` this client looses may not start at `now` (seconds) with `power` of its
/// power and its spell off cooldown at `ready_at`; `None` when it may. The global cooldown has no
/// say: the motion is the pace.
pub(super) fn bolt_refusal(
    numbers: &bolts::SpellBoltNumbers,
    power: u32,
    now: f32,
    ready_at: f32,
) -> Option<&'static str> {
    if now < ready_at {
        Some("on cooldown")
    } else if power < numbers.cost {
        Some("not enough power")
    } else {
        None
    }
}

/// How far a spell whose own range is `range` yards reaches from a catalyst.
pub(super) fn bolt_reach(range: f32) -> f32 {
    let own = if range > 0.0 { range } else { BOLT_REACH_YARDS };
    (own * REACH_FACTOR).min(BOLT_REACH_MAX_YARDS)
}

/// The line that names `guid` to the server as the spell `token` leaves for it: it lands `flight`
/// seconds from now, as the missile arrives.
pub(super) fn hit_line(token: u32, guid: u64, flight: f32) -> String {
    format!("HIT\t{token}\t{guid}\t{:.0}", flight.max(0.0) * 1000.0)
}

/// How many times further than a swordsman's a lock-on reaches: the catalyst's, and the same for
/// a bow, gun or wand in the `ranged` stance.
pub(super) fn lock_factor(ranged: bool) -> f32 {
    if ranged || benilla_app::live::var(IN_HAND, false) {
        REACH_FACTOR
    } else {
        1.0
    }
}

/// How fast a bolt of a spell whose missile speed is `speed` flies.
pub(super) fn bolt_speed(speed: f32) -> f32 {
    if speed > 0.0 {
        speed
    } else {
        BOLT_SPEED_YARDS
    }
}

/// The spell of the bolt whose flight is `token`, if it is a spell bolt.
pub(super) fn spell_bolt(token: u32) -> Option<u32> {
    if token == 0 {
        return None;
    }
    benilla_app::live::var(BOLTS, Vec::<SpellBolt>::new())
        .iter()
        .find(|bolt| bolt.token == token)
        .map(|bolt| bolt.spell)
}

/// The spell bolt `token` struck the enemy `guid`: named to the server on the next pass.
pub(super) fn bolt_struck(token: u32, guid: u64) {
    benilla_app::live::with_var::<Vec<BoltHit>, _>(HITS, |hits| {
        hits.push(BoltHit { token, guid });
    });
}

/// Whether a heavy press now is a cast (last frame's catalyst and slots).
pub(super) fn wants_cast() -> bool {
    let slots = benilla_app::live::var(SLOTS, Slots::default());
    wants(&slots, benilla_app::live::var(IN_HAND, false))
}

/// Whether a catalyst is in hand (last frame's).
pub(super) fn wielded() -> bool {
    benilla_app::live::var(IN_HAND, false)
}

/// The skill key asks for the sigil.
pub(super) fn ask_sigil() {
    benilla_app::live::set_var(SIGIL_PRESS, true);
}

/// The running cast for the reticle: how full it is, what it is worth let go now, and whether it
/// has a unit to home on.
pub(super) fn charge(now: f32) -> Option<(f32, cast_action::Fill, bool)> {
    let (part, fill) = cast_action::current().charge(now)?;
    Some((part, fill, benilla_app::live::var(HOMES, false)))
}

/// Whether the button of the cast pressed at `pressed` is still held: `down` is the button now,
/// `let_go` the press of the last cast it was let go on.
fn holds(down: bool, let_go: f32, pressed: f32) -> bool {
    down && let_go != pressed
}

/// Whether the heavy's cast has begun and not left the hand. A wand's shot and a cast from the bar
/// are not it.
fn winds(cast: &Cast) -> bool {
    cast.winding() && !cast.bar && cast.mode != Mode::Wand
}

/// Whether the player's own cast or channel runs (last frame's reading), a cast press waits to
/// be sent ([`PENDING`]), or the spell has not left the hand yet.
pub(super) fn casting() -> bool {
    benilla_app::live::var(CASTING, false)
        || benilla_app::live::var(PENDING, false)
        || winds(&cast_action::current())
}

/// Whether the player's own cast holds the feet: on foot any cast, `riding` only one the server
/// runs itself (a cast from the bar), which movement would break.
pub(super) fn plants(riding: bool) -> bool {
    if riding {
        benilla_app::live::var(CASTING, false)
    } else {
        casting()
    }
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

/// Whether `event` is the server's word on a cast: refused or broken off, started, or gone. The
/// edges this client draws itself are looks alone. Taken for a cast from the bar, the wand's glow
/// ([`wand_glow`]) put that cast's motion in the place of the wand's own wind-up, and no shot left
/// (owner, 2026-12-13: "wand shots is not working at all").
fn servers_edge(event: &CastEvent) -> bool {
    !event.drawn_here()
        && matches!(
            event.kind,
            CastEventKind::Fail | CastEventKind::Start | CastEventKind::Go
        )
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
    mut commands: Commands,
    bolt_data: bolts::SpellBoltData,
    ids: (
        Res<SelfGuid>,
        Option<Res<NameCache>>,
        Option<Res<NetCommands>>,
    ),
    me: Query<(Entity, &Wielded, &ObjectStore, Option<&Casting>), With<SelfPlayer>>,
    aim: (Units, RelationWorld, Res<Selection>),
    camera: Query<&GlobalTransform, With<WorldCamera>>,
    scenery: bolts::Scenery,
    mut cast_events: MessageReader<CastEvent>,
) {
    use benilla_app::live::{set_var, var, with_var};
    // The server's refusals and interruptions of our own casts, and the casts it started (read
    // every frame): (unit, spell, the edge's kind, triggered).
    let edges: Vec<(Entity, u32, CastEventKind, bool)> = cast_events
        .read()
        .filter(|event| servers_edge(event))
        .map(|event| (event.entity, event.spell_id, event.kind, event.triggered()))
        .collect();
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
    let broken = with_var::<bool, _>(cast_action::BROKEN, std::mem::take);
    let delayed = with_var::<u32, _>(bolts::PUSHBACK_MS, std::mem::take);
    let Ok((entity, wielded, store, server_cast)) = me.single() else {
        // Out of the world (a relog, a loading screen): the next entry says HELLO again.
        set_var(CASTING, false);
        set_var(BOLT_CAST, BoltCast::default());
        set_var(cast_action::CAST, Cast::default());
        set_var(PENDING, false);
        set_var(FORCE_WALK, false);
        set_var(HELLO_FOR, 0u64);
        set_var(WALKCAST, false);
        bolts::cast_from_right_hand(None);
        return;
    };
    if !souls_on(&view) {
        set_var(CASTING, false);
        let ended = var(BOLT_CAST, BoltCast::default()).spell;
        if ended != 0 {
            bolts::spell_bolt_edge(&mut commands, entity, ended, bolts::SpellBoltEdge::Cancel);
        }
        set_var(BOLT_CAST, BoltCast::default());
        set_var(cast_action::CAST, Cast::default());
        set_var(PENDING, false);
        set_var(IN_HAND, false);
        bolts::cast_from_right_hand(None);
        set_var(FORCE_WALK, false);
        // The mode's next start says HELLO again, and the server answers WALKCAST anew.
        set_var(HELLO_FOR, 0u64);
        set_var(WALKCAST, false);
        return;
    }
    bolts::cast_from_right_hand(Some(entity));
    let channel = store.0.unit_channel_spell();
    let cast_spell = server_cast.map(|cast| cast.spell_id);
    let holding = hold(cast_spell, channel);
    set_var(CASTING, holding);
    let catalyst = in_hand(wielded, souls.ranged);
    set_var(IN_HAND, catalyst);
    let now = time.elapsed_secs();

    let mut cast = cast_action::current();
    let mut bolt_cast = var(BOLT_CAST, BoltCast::default());
    // The server's edges of the casts it runs: the heavy's own ones run to its time, and one the
    // player started elsewhere by hand (the bar, a macro) gets a motion too. Triggered casts (a
    // loosed spell's landing) and the casts this client looses itself are not its to say.
    for &(unit, spell, kind, triggered) in &edges {
        let own = cast.stage != Stage::Idle && cast.spell == spell;
        if unit != entity || triggered || bolt_cast.spell != 0 || (own && !cast.stock) {
            continue;
        }
        if matches!(kind, CastEventKind::Fail) {
            // Refused or broken off: nothing follows through.
            if own && (cast.winding() || (cast.mode == Mode::Instant && !cast.landed)) {
                cast.finish(now);
            }
            continue;
        }
        let start = matches!(kind, CastEventKind::Start);
        let cast_ms = bolt_data
            .numbers(store, spell)
            .map_or(0, |numbers| numbers.cast_ms);
        if own && follow_edge(&mut cast, start, cast_ms, now) {
            continue;
        }
        let Some(shape) = bolt_data
            .shape(spell)
            .filter(|_| bolt_data.casts_by_hand(spell))
        else {
            continue;
        };
        // A cast time begins at its START, an instant and a channel at their GO.
        let mode = match (start, shape.channel) {
            (true, false) if cast_ms > 0 => Mode::Whole,
            (true, _) => continue,
            (false, true) => Mode::Channel,
            (false, false) => Mode::Instant,
        };
        let kind = if shape.heals { Kind::Help } else { Kind::Harm };
        cast = cast_action::begin(
            motion_for(kind, shape),
            mode,
            spell,
            cast_ms as f32 / 1000.0,
            1.0,
            Some(&cast),
            now,
        );
        cast.bar = true;
        cast.stock = true;
        cast.seen = start;
        cast.landed = !start;
    }
    if delayed > 0 && cast.stock && cast.winding() && cast.mode == Mode::Whole {
        cast.push_back(delayed as f32 / 1000.0);
    }
    let holds_it = cast_spell == Some(cast.spell) || channel == cast.spell;
    if unanswered(&mut cast, holds_it, now) {
        cast.finish(now);
    }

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

    // What ends the cast: it fades out, and a spell that had not left never does. A cast from the
    // bar needs no catalyst.
    let health = store.0.unit_health().unwrap_or(1);
    let ends = cast_ends(
        catalyst || cast.bar,
        // From the saddle it goes on; a flyer in the air casts nothing.
        store.0.unit_mount_display_id() != 0 && !cast.bar && !super::riding::riding(),
        health != 0 && !store.0.player_is_ghost(),
        broken,
        rolled,
    );
    let heavy_stock = cast.stock && !cast.bar && cast.winding();
    if (rolled && holding) || (ends && heavy_stock) {
        if channel != 0 {
            send(ClientCommand::CancelChannelling {
                spell_id: channel,
                trace: None,
            });
        } else {
            send(ClientCommand::CancelCast {
                spell_id: cast_spell.unwrap_or(cast.spell),
                trace: None,
            });
        }
        info!("souls cast: the server's cast was called off");
    }
    if ends && cast.stage != Stage::Idle {
        cast.finish(now);
    }
    if bolt_cast.spell != 0 && !cast.winding() {
        bolts::spell_bolt_edge(
            &mut commands,
            entity,
            bolt_cast.spell,
            bolts::SpellBoltEdge::Cancel,
        );
        info!(
            "souls cast: the cast of spell {} ended before it left",
            bolt_cast.spell
        );
        bolt_cast = BoltCast::default();
    }

    // The spell bolts in the air: the struck ones are named to the server.
    bolts::forget_spell_bolt_gos(now - BOLT_GO_WAIT_SECONDS);
    for hit in with_var::<Vec<BoltHit>, _>(HITS, std::mem::take) {
        say(format!("HIT\t{}\t{}", hit.token, hit.guid));
    }
    let (units, relations, selection) = aim;
    let (keys, mouse, capture, er) = raw;
    let input = KeyRead::new(&keys, &mouse, &capture, &er).without_chords(&config);
    let cycle = config.live_key("spell_cycle_key", super::config::SPELL_CYCLE_KEY);
    // Pressed, the next spell; held on, the first.
    let cycled = input.key_just_pressed(cycle);
    let held_from = var(CYCLE_HELD, None::<f32>).filter(|_| input.raw_down(cycle));
    let first = !cycled && held_from.is_some_and(|at| now - at >= CYCLE_HOLD_SECONDS);
    let hold = if cycled {
        Some(now)
    } else {
        held_from.filter(|_| !first)
    };
    if hold != var(CYCLE_HELD, None::<f32>) {
        set_var(CYCLE_HELD, hold);
    }
    if cycled || first {
        let mut slots = var(SLOTS, Slots::default());
        let to = if first {
            first_filled(&slots)
        } else {
            next_filled(&slots)
        };
        if let Some(to) = to.filter(|&to| to != slots.selected) {
            slots.selected = to;
            say(format!("SELECT\t{to}"));
            set_var(SLOTS, slots);
        }
    }

    // The sigil: the server lays it and takes its price; here is the motion.
    if with_var::<bool, _>(SIGIL_PRESS, std::mem::take) && catalyst && !ends {
        say("SIGIL".to_owned());
        cast = cast_action::begin(
            &BLESSING,
            Mode::Instant,
            super::bow_art::SIGIL,
            0.0,
            1.0,
            Some(&cast),
            now,
        );
        info!("souls cast: a sigil is laid");
    }

    let cam = camera.single().ok();
    // Where a `kind` spell that reaches `reach` yards goes as the aim is now, and the place of that
    // (`None`: a ground spell with no ground in sight). Read at the press, and on every frame after
    // it until the spell leaves.
    let locked = souls.lock;
    let aimed = |kind: Kind, reach: f32| -> (Target, Option<Vec3>) {
        let feet_of = |entity: Entity| units.get(entity).ok().map(|(.., at)| at.translation());
        let lock = locked.and_then(|entity| units.get(entity).ok().map(|(_, guid, ..)| guid.0));
        let target = selection.target.and_then(|entity| {
            let (_, guid, store, _) = units.get(entity).ok()?;
            Some((guid.0, attackable(&relations, guid.0, store)))
        });
        // With no lock, the reticle: a harmful spell takes whom the assist zone at the screen's
        // centre gives, as a bow's shot from the hip; a ground one the body right under it.
        let bodies = if lock.is_none() && matches!(kind, Kind::Harm | Kind::Ground) {
            super::ranged::aim_bodies(&units, &relations, player.pos, reach)
        } else {
            Vec::new()
        };
        let under = cam.and_then(|cam| {
            let (origin, bodies) = (cam.translation(), bodies.iter().copied());
            if kind == Kind::Ground {
                super::ranged::crosshair_pick(origin, *cam.forward(), 0.0, bodies)
            } else {
                let zone = super::ranged::hip_zone(&config);
                super::ranged::hip_pick(origin, cam.rotation(), zone, bodies)
            }
        });
        let choice = cast_target(kind, lock, target, under);
        let place = match choice {
            Target::Unit(guid) => units
                .iter()
                .find(|(_, unit_guid, ..)| unit_guid.0 == guid)
                .map(|(.., at)| at.translation()),
            // The lock's feet, else those of the body under the reticle, else where the camera's
            // line meets the scenery, else the WoW target's feet.
            Target::Ground => locked
                .and_then(feet_of)
                .or_else(|| {
                    let on = bodies.iter().find(|body| Some(body.0) == under);
                    on.map(|body| body.1)
                })
                .or_else(|| {
                    let cam = cam?;
                    let from = cam.translation();
                    scenery.struck(from, from + *cam.forward() * GROUND_REACH_YARDS)
                })
                .or_else(|| selection.target.and_then(feet_of)),
            Target::SelfCast | Target::None => Some(player.pos),
        };
        (choice, place)
    };
    'press: {
        let slots = var(SLOTS, Slots::default());
        let Some((spell_id, kind)) = slots.selected_spell().filter(|_| press) else {
            break 'press;
        };
        let numbers = bolt_data.numbers(store, spell_id);
        let (choice, place) = aimed(
            kind,
            bolt_reach(numbers.map_or(0.0, |numbers| numbers.range)),
        );
        let shape = bolt_data.shape(spell_id);
        let cast_ms = numbers.map_or(0, |numbers| numbers.cast_ms);
        let channel_spell = shape.is_some_and(|shape| shape.channel);
        let loosed = route(
            kind,
            bolt_data.tappable(spell_id),
            channel_spell,
            cast_ms,
            choice == Target::None,
        );
        // A spell this client does not loose goes to the server as a cast, and the server refuses a
        // mounted one: say so now, before the motion and its stamina.
        if loosed.is_none() && super::riding::riding() {
            info!("souls cast: spell {spell_id} is not cast from the saddle");
            bolts::show_cast_refusal(&mut commands, bolts::CastRefusal::Mounted);
            souls.refused_until = now + REFUSAL_FLASH_SECONDS;
            break 'press;
        }
        let spot = if choice == Target::Ground {
            place
        } else {
            Some(Vec3::ZERO)
        };
        let Some(spot) = spot else {
            info!("souls cast: spell {spell_id} needs a place on the ground in sight");
            bolts::show_cast_refusal(&mut commands, bolts::CastRefusal::NoGround);
            souls.refused_until = now + REFUSAL_FLASH_SECONDS;
            break 'press;
        };
        if loosed.is_some() {
            let Some(numbers) = numbers else {
                break 'press;
            };
            let power = store.0.unit_power(numbers.power_type).unwrap_or(0);
            let ready_at = var(READY, Vec::<Ready>::new())
                .iter()
                .find(|ready| ready.spell == spell_id)
                .map_or(0.0, |ready| ready.at);
            // It reaches as far as the spell does; a bolt at nobody flies that far.
            let far = place.is_none_or(|at| at.distance(player.pos) > bolt_reach(numbers.range));
            let why = match bolt_refusal(&numbers, power, now, ready_at) {
                Some("not enough power") => {
                    Some(bolts::CastRefusal::NoPower(u32::from(numbers.power_type)))
                }
                Some(_) => Some(bolts::CastRefusal::NotReady),
                None => far.then_some(bolts::CastRefusal::OutOfRange),
            };
            if let Some(why) = why {
                info!("souls cast: spell {spell_id} refused: {why:?}");
                bolts::show_cast_refusal(&mut commands, why);
                souls.refused_until = now + REFUSAL_FLASH_SECONDS;
                break 'press;
            }
            bolt_cast = BoltCast {
                spell: spell_id,
                kind,
                guid: match choice {
                    Target::Unit(guid) => guid,
                    _ => 0,
                },
                spot,
                cost: numbers.cost,
                power_type: numbers.power_type,
                cooldown_ms: numbers.cooldown_ms,
                speed: bolt_speed(numbers.speed),
                reach: bolt_reach(numbers.range),
            };
            // The cast time shows as a stock cast's does: the precast clip, loop and effects.
            if cast_ms > 0 {
                let edge = bolts::SpellBoltEdge::Start;
                bolts::spell_bolt_edge(&mut commands, entity, spell_id, edge);
            }
        } else {
            // The server range-checks this one itself: it lends it the catalyst's reach first.
            if kind != Kind::NoTarget {
                say(format!("REACH\t{spell_id}"));
            }
            send(match choice {
                Target::Ground => ClientCommand::CastSpellAtDest {
                    spell_id,
                    dest: benilla_assets::coords::bevy_to_wow(spot),
                    trace: None,
                },
                // A helpful spell names the caster outright; a spell with no target names nobody.
                _ => ClientCommand::CastSpell {
                    spell_id,
                    target: match choice {
                        Target::Unit(guid) => Some(guid),
                        _ => self_guid.0.filter(|_| kind == Kind::Help),
                    },
                    trace: None,
                },
            });
        }
        info!(
            "souls cast: slot {} spell {spell_id} ({kind:?}), {cast_ms} ms, {}",
            slots.selected,
            if loosed.is_some() {
                "loosed here"
            } else {
                "stock"
            }
        );
        cast = cast_action::begin(
            motion_for(kind, shape.unwrap_or_default()),
            loosed.unwrap_or_else(|| mode_of(false, cast_ms, channel_spell)),
            spell_id,
            cast_ms as f32 / 1000.0,
            config.live_number("cast_start_speed", START_SPEED) * super::bow_art::start_boost(now),
            Some(&cast),
            now,
        );
        cast.stock = loosed.is_none();
        set_var(HOMES, matches!(choice, Target::Unit(_)));
    }

    // A spell held back goes where the aim is as it leaves, not where it was at the press (owner,
    // 2026-12-12: "pick a target to cast at the release of the spell"); the reticle's dot says so.
    if bolt_cast.spell != 0 && cast.winding() {
        let (choice, place) = aimed(bolt_cast.kind, bolt_cast.reach);
        follow_aim(&mut bolt_cast, choice, place, player.pos);
        set_var(HOMES, bolt_cast.guid != 0);
    }

    // The body's cast goes on, and says when the spell leaves.
    let down = var(HEAVY_HELD, false);
    if !down && cast.mode == Mode::Tap && var(LET_GO, f32::NEG_INFINITY) != cast.pressed {
        set_var(LET_GO, cast.pressed);
    }
    let held = match cast.mode {
        Mode::Tap => holds(down, var(LET_GO, f32::NEG_INFINITY), cast.pressed),
        Mode::Wand => var(WAND_HELD, false),
        Mode::Channel => channel == cast.spell || !cast.seen,
        Mode::Whole | Mode::Instant => false,
    };
    let mut leaves = None;
    loop {
        match cast.step(held, now) {
            Step::Enter(_) => {}
            Step::Leave { share, hold } => leaves = Some((share, hold)),
            Step::Wait | Step::Done => break,
        }
    }
    if let Some((share, hold)) = leaves.filter(|_| bolt_cast.spell != 0 && !cast.stock) {
        let spell = bolt_cast.spell;
        let power = store.0.unit_power(bolt_cast.power_type).unwrap_or(0);
        if power < bolt_cast.cost {
            // Drained meanwhile: nothing leaves.
            let edge = bolts::SpellBoltEdge::Cancel;
            bolts::spell_bolt_edge(&mut commands, entity, spell, edge);
            let why = bolts::CastRefusal::NoPower(u32::from(bolt_cast.power_type));
            bolts::show_cast_refusal(&mut commands, why);
            souls.refused_until = now + REFUSAL_FLASH_SECONDS;
            info!("souls cast: spell {spell} came to nothing: not enough power");
        } else {
            let edge = bolts::SpellBoltEdge::Release;
            bolts::spell_bolt_edge(&mut commands, entity, spell, edge);
            let unit = units
                .iter()
                .find(|(_, guid, ..)| bolt_cast.guid != 0 && guid.0 == bolt_cast.guid)
                .filter(|(_, _, store, _)| takes_it(store.0.unit_health()))
                .map(|(unit, .., at)| (unit, at.translation()));
            let to = goes(bolt_cast.kind, unit.is_some());
            let token = if to == Goes::Aim {
                // Along the camera's line, from where it passes the chest, to the first scenery on
                // it or the end of the reach.
                let chest = player.pos + Vec3::Y * CHEST_YARDS;
                let (from, dir) = match cam {
                    Some(cam) => {
                        let (origin, dir) = (cam.translation(), *cam.forward());
                        (origin + dir * (chest - origin).dot(dir).max(0.0), dir)
                    }
                    None => (chest, super::ranged::yaw_dir(player.facing())),
                };
                let far = from + dir * bolt_cast.reach;
                let toward = scenery.first_hit(from, far, 0.05, 0.0).unwrap_or(far);
                let token = super::ranged::claim_arrow(bolts::Arrow {
                    born: now,
                    toward,
                    speed: bolt_cast.speed,
                    gravity: 0.0,
                    reach: bolt_cast.reach,
                    impact: spell,
                    sticks: false,
                    ..default()
                });
                let aim = bolts::ArrowAim::Point(toward);
                bolts::fly_spell_bolt(&mut commands, entity, spell, aim, bolt_cast.speed, token);
                with_var::<Vec<SpellBolt>, _>(BOLTS, |list| {
                    list.push(SpellBolt { token, spell });
                    while list.len() > bolts::ARROW_SLOTS as usize {
                        list.remove(0);
                    }
                });
                token
            } else {
                let count = var(AIMED_COUNT, 0_u32).wrapping_add(1);
                set_var(AIMED_COUNT, count);
                AIMED_TOKEN_BASE | (count & 0x00FF_FFFF)
            };
            with_var::<Vec<Ready>, _>(READY, |list| {
                list.retain(|ready| ready.spell != spell && ready.at > now);
                if bolt_cast.cooldown_ms > 0 {
                    list.push(Ready {
                        spell,
                        at: now + bolt_cast.cooldown_ms as f32 / 1000.0,
                    });
                }
            });
            say(free_line(&bolt_cast, token, share, hold));
            match (to, unit) {
                (Goes::Unit, Some((unit, feet))) => {
                    // Named to the server now, with its flight: the damage lands as the missile
                    // does, and the landing cast flies nothing more here.
                    let aim = bolts::ArrowAim::Unit(unit);
                    let speed = bolt_cast.speed;
                    bolts::fly_spell_bolt(&mut commands, entity, spell, aim, speed, spell);
                    let flight = feet.distance(player.pos) / speed.max(1.0);
                    bolts::await_spell_bolt_go(entity, spell, now + flight);
                    say(hit_line(token, bolt_cast.guid, flight));
                    super::ranged::mark_hit(now + flight);
                }
                (Goes::Friend, _) => {
                    // A friend gone meanwhile leaves it to the caster.
                    let guid = unit.map(|_| bolt_cast.guid).or(self_guid.0).unwrap_or(0);
                    say(format!("HIT\t{token}\t{guid}"));
                }
                (Goes::Spot, _) => {
                    let [x, y, z] = benilla_assets::coords::bevy_to_wow(bolt_cast.spot);
                    say(format!("LAND\t{token}\t{x:.2}\t{y:.2}\t{z:.2}"));
                }
                _ => {}
            }
            if f32::from(share) == cast_action::PERFECT_SHARE * 1000.0 {
                super::bow_art::mark_perfect(now);
            }
            info!(
                "souls cast: spell {spell} left: {to:?} {:#x}, share {share}, held {hold}",
                bolt_cast.guid
            );
        }
        bolt_cast = BoltCast::default();
    }
    set_var(BOLT_CAST, bolt_cast);
    set_var(cast_action::CAST, cast);
    set_var(
        FORCE_WALK,
        // The mount keeps its pace under a cast.
        (holding || pressed || winds(&cast)) && walkcast() && !super::riding::riding(),
    );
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

    /// The glow of a wand's wind-up is no cast of the server's: read as one, it took the wind-up's
    /// place and the wand never shot.
    #[test]
    fn the_wands_glow_is_no_cast() {
        let mut world = World::new();
        world.init_resource::<Messages<CastEvent>>();
        let me = world.spawn_empty().id();
        wand_glow(&mut world.commands(), me, 686);
        wand_unglow(&mut world.commands(), me, false);
        world.flush();
        let drawn: Vec<CastEvent> = world
            .resource_mut::<Messages<CastEvent>>()
            .drain()
            .collect();
        let kinds: Vec<CastEventKind> = drawn.iter().map(|event| event.kind).collect();
        assert_eq!(kinds, [CastEventKind::Start, CastEventKind::Fail]);
        assert!(!drawn.iter().any(servers_edge));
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
        // The key held on goes back to the first that holds a spell.
        assert_eq!(first_filled(&slots(3, &[0, 133, 2061])), Some(2));
        assert_eq!(first_filled(&slots(1, &[0, 0])), None);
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
            Target::Unit(3),
            "whom the reticle is on comes before the last one struck"
        );
        assert_eq!(
            cast_target(Kind::Harm, None, Some((2, true)), None),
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

    /// A held spell goes where the aim is as it leaves: to another unit, to nobody (along the aim),
    /// to another spot; never to a unit or a spot out of its reach.
    #[test]
    fn a_held_spell_follows_the_aim() {
        let at = |x: f32| Some(Vec3::new(x, 0.0, 0.0));
        let mut cast = BoltCast {
            guid: 1,
            reach: 90.0,
            ..BoltCast::default()
        };
        follow_aim(&mut cast, Target::Unit(2), at(30.0), Vec3::ZERO);
        assert_eq!(cast.guid, 2);
        follow_aim(&mut cast, Target::Unit(3), at(91.0), Vec3::ZERO);
        assert_eq!(cast.guid, 0, "out of reach");
        follow_aim(&mut cast, Target::Unit(2), at(30.0), Vec3::ZERO);
        follow_aim(&mut cast, Target::None, at(0.0), Vec3::ZERO);
        assert_eq!(cast.guid, 0, "nobody there");
        follow_aim(&mut cast, Target::Ground, at(20.0), Vec3::ZERO);
        assert_eq!(cast.spot.x, 20.0);
        for nowhere in [None, at(120.0)] {
            follow_aim(&mut cast, Target::Ground, nowhere, Vec3::ZERO);
            assert_eq!(cast.spot.x, 20.0, "the last spot in reach stays");
        }
        follow_aim(&mut cast, Target::Unit(7), at(10.0), Vec3::ZERO);
        follow_aim(&mut cast, Target::SelfCast, at(0.0), Vec3::ZERO);
        assert_eq!(cast.guid, 7, "a heal keeps its friend");
    }

    #[test]
    fn bolt_cast_refusals() {
        let numbers = bolts::SpellBoltNumbers {
            cost: 30,
            ..Default::default()
        };
        assert_eq!(bolt_refusal(&numbers, 30, 5.0, 0.0), None);
        assert_eq!(
            bolt_refusal(&numbers, 29, 5.0, 0.0),
            Some("not enough power")
        );
        assert_eq!(bolt_refusal(&numbers, 30, 5.0, 6.0), Some("on cooldown"));
    }

    #[test]
    fn cast_motions_follow_the_spells_kind_and_shape() {
        use super::super::cast_motion::{
            BLESSING, COMETSHARD, COMET_AZUR, FLAME_SLING, HEAL, LIGHTNING_SPEAR, WRATH_OF_GOLD,
        };
        use bolts::SpellCastShape as Shape;
        let school = |school| Shape {
            school,
            ..Shape::default()
        };
        let channel = Shape {
            channel: true,
            ..school(6)
        };
        let around = Shape {
            around_caster: true,
            ..school(4)
        };
        let heal = Shape {
            heals: true,
            ..school(1)
        };
        for (kind, shape, motion) in [
            (Kind::Harm, school(4), PEBBLE),
            (Kind::Harm, school(6), PEBBLE),
            (Kind::Harm, school(2), FLAME_SLING),
            (Kind::Harm, school(3), LIGHTNING_SPEAR),
            (Kind::Harm, school(1), LIGHTNING_SPEAR),
            (Kind::Harm, channel, COMET_AZUR),
            (Kind::NoTarget, around, WRATH_OF_GOLD),
            (Kind::Ground, school(4), COMETSHARD),
            (Kind::Help, heal, HEAL),
            (Kind::Help, school(1), BLESSING),
            (Kind::NoTarget, school(6), BLESSING),
        ] {
            assert_eq!(*motion_for(kind, shape), motion, "{kind:?} {shape:?}");
        }
    }

    #[test]
    fn a_cast_ends_or_looses() {
        // The catalyst in hand, not mounted, alive, not broken, no roll: it goes on.
        assert!(!cast_ends(true, false, true, false, false));
        assert!(cast_ends(false, false, true, false, false), "put away");
        assert!(cast_ends(true, true, true, false, false), "mounted");
        assert!(cast_ends(true, false, false, false, false), "dead");
        assert!(cast_ends(true, false, true, true, false), "staggered");
        assert!(cast_ends(true, false, true, false, true), "rolled");
        // Its target gone or dead when it leaves, a bolt flies along the aim; a heal is the
        // caster's.
        assert!(takes_it(Some(1)) && takes_it(None) && !takes_it(Some(0)));
        assert_eq!(goes(Kind::Harm, true), Goes::Unit);
        assert_eq!(goes(Kind::Harm, false), Goes::Aim);
        assert_eq!(goes(Kind::Help, false), Goes::Friend);
        assert_eq!(goes(Kind::Ground, false), Goes::Spot);
        let frostbolt = BoltCast {
            spell: 116,
            cost: 30,
            ..BoltCast::default()
        };
        assert_eq!(
            free_line(&frostbolt, 7, 350, 0),
            "FREE\t116\t7\t30\t0\t0\t350\t0"
        );
        assert_eq!(hit_line(7, 99, 1.25), "HIT\t7\t99\t1250");
        // What this client looses: taps, harmful cast times, and a harmful spell at nobody.
        let at_unit = |kind, tappable, ms| route(kind, tappable, false, ms, false);
        assert_eq!(at_unit(Kind::Harm, true, 3000), Some(Mode::Tap));
        assert_eq!(at_unit(Kind::Help, true, 1500), Some(Mode::Tap));
        assert_eq!(at_unit(Kind::Ground, true, 2000), Some(Mode::Tap));
        assert_eq!(at_unit(Kind::Harm, false, 1500), Some(Mode::Whole));
        assert_eq!(route(Kind::Harm, true, false, 0, true), Some(Mode::Instant));
        assert_eq!(route(Kind::Harm, false, true, 0, true), Some(Mode::Instant));
        // The stock casts.
        assert_eq!(at_unit(Kind::Harm, true, 0), None, "an instant at a unit");
        assert_eq!(route(Kind::Harm, false, true, 0, false), None, "a channel");
        assert_eq!(at_unit(Kind::Help, false, 10_000), None, "a resurrection");
        assert_eq!(at_unit(Kind::NoTarget, true, 3000), None);
    }

    #[test]
    fn the_bake_holds_every_er_cast_clip() {
        use super::super::cast_motion::{Loop, MOTIONS};
        let script = include_str!("../../../scripts/er-skill-arts.py");
        for motion in MOTIONS {
            let hold = match motion.hold {
                Loop::Clip { anim, .. } | Loop::Sway { anim, .. } => anim,
            };
            let releases = motion.quick.iter().chain(&motion.charged);
            for anim in [motion.start.0, hold]
                .into_iter()
                .chain(releases.map(|beat| beat.anim))
            {
                // A hold's entry, else a step's.
                let file = motion.file;
                let held = script.contains(&format!("({file}, {anim})"));
                let step = [1, 2, 3, 10]
                    .iter()
                    .any(|step| script.contains(&format!("({file}, {step}): {anim}")));
                assert!(
                    held || step,
                    "scripts/er-skill-arts.py bakes no a{file}_{anim:06}"
                );
            }
        }
    }

    #[test]
    fn bolt_reach_and_speed_have_floors() {
        assert_eq!(bolt_reach(0.0), 90.0);
        assert_eq!(bolt_reach(30.0), 90.0, "Shadow Bolt, three times its range");
        assert_eq!(bolt_reach(41.0), 123.0);
        assert_eq!(bolt_reach(100.0), BOLT_REACH_MAX_YARDS);
        assert_eq!(bolt_speed(0.0), BOLT_SPEED_YARDS);
        assert_eq!(bolt_speed(28.0), 28.0);
    }

    #[test]
    fn spell_bolts_are_known_by_token() {
        benilla_app::live::set_var(
            BOLTS,
            vec![SpellBolt {
                token: 0xF100_0011,
                spell: 116,
            }],
        );
        assert_eq!(spell_bolt(0xF100_0011), Some(116));
        assert_eq!(spell_bolt(0xF100_0012), None);
        assert_eq!(spell_bolt(0), None);
        benilla_app::live::set_var(BOLTS, Vec::<SpellBolt>::new());
    }

    #[test]
    fn cast_hold_follows_the_cast_only() {
        assert!(hold(Some(133), 0));
        assert!(hold(None, 5143));
        assert!(!hold(None, 0));
        assert!(!hold(Some(0), 0));
    }
}
