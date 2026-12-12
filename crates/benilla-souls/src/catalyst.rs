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
//! <share> <hold>`), which charges them, and what it reached is named after (`HIT <token> <guid>`,
//! `LAND <token> <x> <y> <z>`), where the server casts it, its GO flying no second missile here
//! (`bolts::take_spell_bolt_go`).
//!
//! A harmful one homes on its unit (the lock, a hostile target, the hip's pick). With nobody to take
//! it, or the unit gone by the time it leaves, it flies along the aim as an unguided arrow, as a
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
use super::cast_motion::{clip_id, motion_for, PEBBLE};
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
const GROUND_REACH_YARDS: f32 = 45.0;
/// Whether the heavy is held this frame ([`super::input`] writes it).
pub(super) const HEAVY_HELD: &str = "souls.cast.heavy_held";
/// Struck spell bolts aimed at a unit, named to the server when their missile arrives.
const DUE_HITS: &str = "souls.cast.due_hits";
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
/// A spell bolt with no range of its own reaches this far, yards; none reaches further than the
/// longest.
const BOLT_REACH_YARDS: f32 = 30.0;
const BOLT_REACH_MAX_YARDS: f32 = 45.0;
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
    /// A bolt aimed at a unit: its HIT goes to the server at `due` (seconds), as its missile lands.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct DueHit {
        pub(super) token: u32,
        pub(super) spell: u32,
        pub(super) guid: u64,
        pub(super) due: f32,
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

/// How far a bolt of a spell whose range is `range` yards reaches.
pub(super) fn bolt_reach(range: f32) -> f32 {
    if range > 0.0 {
        range.min(BOLT_REACH_MAX_YARDS)
    } else {
        BOLT_REACH_YARDS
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
        .filter(|event| {
            matches!(
                event.kind,
                CastEventKind::Fail | CastEventKind::Start | CastEventKind::Go
            )
        })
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
        store.0.unit_mount_display_id() != 0 && !cast.bar,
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
    // An aimed bolt lands when its missile arrives; its landing cast flies nothing more here.
    let due: Vec<DueHit> = with_var::<Vec<DueHit>, _>(DUE_HITS, |list| {
        let (due, later): (Vec<DueHit>, Vec<DueHit>) =
            list.drain(..).partition(|hit| now >= hit.due);
        *list = later;
        due
    });
    for hit in due {
        bolts::await_spell_bolt_go(entity, hit.spell, now);
        say(format!("HIT\t{}\t{}", hit.token, hit.guid));
    }
    let (units, relations, selection) = aim;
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

    let cam = camera.single().ok();
    'press: {
        let slots = var(SLOTS, Slots::default());
        let Some((spell_id, kind)) = slots.selected_spell().filter(|_| press) else {
            break 'press;
        };
        let unit_of = |entity: Entity| units.get(entity).ok();
        let guid_of = |entity: Entity| unit_of(entity).map(|(_, guid, ..)| guid.0);
        let feet_of = |entity: Entity| unit_of(entity).map(|(.., at)| at.translation());
        let lock = souls.lock.and_then(guid_of);
        let target = selection.target.and_then(|entity| {
            let (_, guid, store, _) = units.get(entity).ok()?;
            Some((guid.0, attackable(&relations, guid.0, store)))
        });
        // From the hip: the assist zone at the screen's centre, as a bow's shot from the hip.
        let hip =
            (kind == Kind::Harm && lock.is_none() && target.is_none_or(|(_, hostile)| !hostile))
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
        let choice = cast_target(kind, lock, target, hip);
        let numbers = bolt_data.numbers(store, spell_id);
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
        // A ground spell's spot: the lock's feet, else the WoW target's, else where the camera's
        // line meets the scenery.
        let spot = if choice == Target::Ground {
            souls
                .lock
                .and_then(feet_of)
                .or_else(|| selection.target.and_then(feet_of))
                .or_else(|| {
                    let cam = cam?;
                    let from = cam.translation();
                    scenery.struck(from, from + *cam.forward() * GROUND_REACH_YARDS)
                })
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
            let at = match choice {
                Target::Unit(guid) => units
                    .iter()
                    .find(|(_, unit_guid, ..)| unit_guid.0 == guid)
                    .map(|(.., at)| at.translation()),
                Target::Ground => Some(spot),
                Target::SelfCast | Target::None => Some(player.pos),
            };
            let far = at.is_none_or(|at| at.distance(player.pos) > bolt_reach(numbers.range));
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
            config.live_number("cast_start_speed", 1.0),
            Some(&cast),
            now,
        );
        cast.stock = loosed.is_none();
    }

    // The body's cast goes on, and says when the spell leaves.
    let held = match cast.mode {
        Mode::Tap => var(HEAVY_HELD, false),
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
            // The Elden Ring spell it flies as: the one whose motion plays.
            let er_spell = super::er_fx::spell_of_clip(clip_id(cast.file, 0));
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
                super::er_fx::fly_bolt(er_spell, aim, token, bolt_cast.speed, 0.0);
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
                    // Its Elden Ring spell's bullet rides the bolt, whose own model then flies
                    // unseen; the hit is named as it arrives.
                    let aim = bolts::ArrowAim::Unit(unit);
                    super::er_fx::fly_bolt(er_spell, aim, 0, bolt_cast.speed, 0.0);
                    bolts::fly_spell_bolt(
                        &mut commands,
                        entity,
                        spell,
                        aim,
                        bolt_cast.speed,
                        spell,
                    );
                    let flight = feet.distance(player.pos) / bolt_cast.speed.max(1.0);
                    with_var::<Vec<DueHit>, _>(DUE_HITS, |list| {
                        list.push(DueHit {
                            token,
                            spell,
                            guid: bolt_cast.guid,
                            due: now + flight,
                        });
                        while list.len() > bolts::ARROW_SLOTS as usize {
                            list.remove(0);
                        }
                    });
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
            info!("souls cast: spell {spell} left: {to:?}, share {share}, held {hold}");
        }
        bolt_cast = BoltCast::default();
    }
    set_var(BOLT_CAST, bolt_cast);
    set_var(cast_action::CAST, cast);
    set_var(
        FORCE_WALK,
        (holding || pressed || winds(&cast)) && walkcast(),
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
        assert_eq!(bolt_reach(0.0), BOLT_REACH_YARDS);
        assert_eq!(bolt_reach(36.0), 36.0);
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
