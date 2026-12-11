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
//! A harmful spell with nobody to take it (no lock, no hostile target, nothing in the hip's
//! zone) is a projectile shot, as a wand's (owner, 2026-12-10): after the spell's cast time, its
//! own missile is loosed along the aim and flown as an unguided arrow (`ranged::arrow_flight`).
//! The cast's cost and cooldowns come off the client's spell data and go to the server with the
//! bolt (`FREE <spell> <token> <cost> <power> <cooldown ms>`), which charges them; the first
//! enemy body the bolt strikes is named back (`HIT <token> <guid>`), and the server casts the
//! spell on it, its GO flying no second missile here (`bolts::take_spell_bolt_go`).
//!
//! A harmful spell with a cast time aimed at a unit (the lock, a hostile target, the hip's pick)
//! is cast the same way, the bolt homing on that unit, so it can be charged: as in Elden Ring
//! (owner, 2026-12-10), the heavy held through the cast time holds the motion at its release and
//! charges for [`CHARGE_SECONDS`]; the full charge looses it charged (`FREE ... 1`), and the
//! server makes its hits harder. Let go before that, it looses uncharged.
//!
//! Every spell the player casts by hand in Souls mode, from the bar too, plays an Elden Ring cast
//! motion (owner, 2026-12-10: "use ER animations for casting by default"), and its missiles leave
//! from the right hand, where the catalyst is (`bolts::cast_from_right_hand`).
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
/// The bolt cast running ([`BoltCast`]; spell 0 for none).
const BOLT_CAST: &str = "souls.cast.bolt_cast";
/// The spell bolts in the air (`Vec<SpellBolt>`).
const BOLTS: &str = "souls.cast.bolts";
/// The bolts that struck an enemy, to be named to the server (`Vec<BoltHit>`).
const HITS: &str = "souls.cast.hits";
/// When each bolt-cast spell is off its cooldown again (`Vec<Ready>`), and the global cooldown
/// (`f32`, seconds).
const READY: &str = "souls.cast.ready";
const GCD_UNTIL: &str = "souls.cast.gcd_until";

/// The most slots a character can have (Memory Stones).
const MAX_SLOTS: u8 = 10;
/// A ground spell with no unit chosen lands where the camera's line meets the scenery, within
/// this many yards of the camera.
const GROUND_REACH_YARDS: f32 = 45.0;
/// Whether the heavy is held this frame ([`super::input`] writes it).
pub(super) const HEAVY_HELD: &str = "souls.cast.heavy_held";
/// The running bolt cast's charge and the unit it is aimed at ([`Charge`]).
const CHARGE: &str = "souls.cast.charge";
/// Struck spell bolts aimed at a unit, named to the server when their missile arrives.
const DUE_HITS: &str = "souls.cast.due_hits";
/// The counter of the tokens of bolts aimed at a unit (no arrow flight of their own).
const AIMED_COUNT: &str = "souls.cast.aimed_count";
/// The tokens of bolts aimed at a unit, clear of the arrow tokens (`bolts::ARROW_TOKEN_BASE`).
const AIMED_TOKEN_BASE: u32 = 0xF200_0000;
/// How long the heavy, held past the cast time, charges the spell before it looses charged,
/// seconds.
pub(super) const CHARGE_SECONDS: f32 = 1.0;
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
    /// A spell cast as a bolt with no unit to take it: it looses at `release_at` (seconds).
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(super) struct BoltCast {
        pub(super) spell: u32,
        pub(super) release_at: f32,
        pub(super) cost: u32,
        pub(super) power_type: u8,
        pub(super) cooldown_ms: u32,
        pub(super) speed: f32,
        pub(super) reach: f32,
    }
}

/// An Elden Ring cast motion: the spell's own TAE file (`a4xx`, one per spell, in pack
/// `c0000_a9x`), its right-hand cast (`045010`; `145xxx` are the left hand's), and its frames
/// (30 a second): where the spell leaves the hand (the first event 64) and where the
/// follow-through may be cancelled (the first cancel window after it). `id` is the baked clip
/// `a{file}_{anim}` as one number, `file × 1_000_000 + anim` (`retarget` names it back).
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct ErCastClip {
    pub(super) id: u32,
    pub(super) release: f32,
    pub(super) end: f32,
}

const fn er_clip(file: u32, anim: u32, release: f32, end: f32) -> ErCastClip {
    ErCastClip {
        id: file * 1_000_000 + anim,
        release,
        end,
    }
}

/// Glintstone Pebble: frost, arcane, shadow and physical at one foe.
pub(super) const ER_PEBBLE: ErCastClip = er_clip(401, 45010, 12.0, 22.0);
/// Flame Sling: fire at one foe.
pub(super) const ER_FLAME_SLING: ErCastClip = er_clip(417, 45010, 46.0, 63.0);
/// Lightning Spear: nature and holy at one foe.
pub(super) const ER_LIGHTNING_SPEAR: ErCastClip = er_clip(436, 45010, 44.0, 68.0);
/// Glintstone Cometshard: a spell put on the ground.
pub(super) const ER_COMETSHARD: ErCastClip = er_clip(402, 45010, 37.0, 52.0);
/// Wrath of Gold: an area around the caster.
pub(super) const ER_WRATH_OF_GOLD: ErCastClip = er_clip(429, 45010, 31.0, 65.0);
/// Comet Azur: a channel, held at its release while the channel lasts.
pub(super) const ER_COMET_AZUR: ErCastClip = er_clip(407, 45010, 20.0, 35.0);
/// Heal: a heal.
pub(super) const ER_HEAL: ErCastClip = er_clip(434, 45011, 20.0, 62.0);
/// Flame, Grant Me Strength: any other helpful or untargeted spell.
pub(super) const ER_BLESSING: ErCastClip = er_clip(431, 45010, 15.0, 32.0);

/// Every cast clip: the bake (`scripts/er-skill-arts.py` `CAST_CLIPS`) must hold them all.
#[cfg(test)]
const ER_CAST_CLIPS: [ErCastClip; 8] = [
    ER_PEBBLE,
    ER_FLAME_SLING,
    ER_LIGHTNING_SPEAR,
    ER_COMETSHARD,
    ER_WRATH_OF_GOLD,
    ER_COMET_AZUR,
    ER_HEAL,
    ER_BLESSING,
];

/// The ER cast motion for a `kind` spell of `shape`.
pub(super) fn er_cast_clip(kind: Kind, shape: bolts::SpellCastShape) -> ErCastClip {
    match kind {
        Kind::Ground => ER_COMETSHARD,
        Kind::Help if shape.heals => ER_HEAL,
        Kind::Help => ER_BLESSING,
        _ if shape.channel => ER_COMET_AZUR,
        _ if shape.around_caster => ER_WRATH_OF_GOLD,
        Kind::NoTarget if shape.heals => ER_HEAL,
        Kind::NoTarget => ER_BLESSING,
        Kind::Harm => match shape.school {
            2 => ER_FLAME_SLING,
            1 | 3 => ER_LIGHTNING_SPEAR,
            _ => ER_PEBBLE,
        },
    }
}

/// The shortest wind-up an ER cast motion is squeezed into (an instant spell's), seconds.
const ER_MIN_WINDUP_SECONDS: f32 = 0.45;
/// The fade into and out of an ER cast motion, seconds.
const ER_FADE_SECONDS: f32 = 0.18;
/// A stock cast the server never started within this long (seconds) plays no motion.
const ER_STOCK_START_SECONDS: f32 = 1.0;

benilla_app::live_state! {
    /// The ER cast motion the body plays (spell 0: none). The wind-up runs up to the clip's
    /// release over the spell's cast time and holds there until `released` (seconds; negative
    /// while held); then the follow-through plays and fades.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct ErCast {
        pub(super) spell: u32,
        pub(super) clip: u32,
        pub(super) release_frame: f32,
        pub(super) end_frame: f32,
        pub(super) started: f32,
        /// The spell's cast time, seconds (0 for an instant or a channel).
        pub(super) windup: f32,
        pub(super) released: f32,
        /// The wind-up's end releases it: an instant stock cast.
        pub(super) auto: bool,
        /// A stock cast: the server's cast or channel was seen holding the body.
        pub(super) stock: bool,
        pub(super) seen: bool,
    }
}

const ER_CAST: &str = "souls.cast.er_cast";

impl ErCast {
    fn new(spell: u32, clip: ErCastClip, now: f32, cast_ms: u32) -> Self {
        Self {
            spell,
            clip: clip.id,
            release_frame: clip.release,
            end_frame: clip.end,
            started: now,
            windup: cast_ms as f32 / 1000.0,
            released: -1.0,
            auto: false,
            stock: false,
            seen: false,
        }
    }

    fn windup_secs(&self) -> f32 {
        self.windup.max(ER_MIN_WINDUP_SECONDS)
    }

    /// When the spell left the hand, if it has.
    fn released_at(&self) -> Option<f32> {
        if self.released >= 0.0 {
            Some(self.released)
        } else if self.auto {
            Some(self.started + self.windup_secs())
        } else {
            None
        }
    }

    /// The clip frame and the layer's weight at `now`; `None` once it has faded out.
    pub(super) fn pose_at(&self, now: f32) -> Option<(f32, f32)> {
        if self.spell == 0 || self.clip == 0 {
            return None;
        }
        let fps = 30.0;
        let elapsed = (now - self.started).max(0.0);
        // Never slower than ER plays it; faster when the cast time is shorter than the wind-up.
        let rate = (self.release_frame / (self.windup_secs() * fps)).max(1.0);
        let frame = match self.released_at().filter(|&at| now >= at) {
            None => (elapsed * fps * rate).min(self.release_frame),
            Some(at) => self.release_frame + (now - at) * fps,
        };
        let fade = ER_FADE_SECONDS * fps;
        if frame >= self.end_frame + fade {
            return None;
        }
        let ease = |t: f32| {
            let t = t.clamp(0.0, 1.0);
            t * t * (3.0 - 2.0 * t)
        };
        let weight = ease(elapsed / ER_FADE_SECONDS) * ease((self.end_frame + fade - frame) / fade);
        Some((frame.min(self.end_frame), weight))
    }
}

/// The wand shot's wind-up, as a bow's draw (owner, 2026-12-10: "wind up and shoot on release"):
/// Glintstone Pebble's motion winds up over `windup` seconds and holds at its release while the
/// light is held; [`wand_loose`] plays the follow-through.
pub(super) fn wand_windup(now: f32, windup: f32) {
    benilla_app::live::set_var(
        ER_CAST,
        ErCast::new(
            bolts::SPELL_WAND_SHOOT,
            ER_PEBBLE,
            now,
            (windup.max(0.0) * 1000.0) as u32,
        ),
    );
}

/// Whether the wand's wind-up is held (begun, not yet loosed, not dropped by a roll).
pub(super) fn wand_winding() -> bool {
    let cast = benilla_app::live::var(ER_CAST, ErCast::default());
    cast.spell == bolts::SPELL_WAND_SHOOT && cast.released < 0.0
}

/// The wand's bolt leaves at `now`: the motion follows through.
pub(super) fn wand_loose(now: f32) {
    let cast = benilla_app::live::var(ER_CAST, ErCast::default());
    if cast.spell == bolts::SPELL_WAND_SHOOT && cast.released < 0.0 {
        benilla_app::live::set_var(
            ER_CAST,
            ErCast {
                released: now,
                ..cast
            },
        );
    }
}

/// The wand's wind-up given up: no motion.
pub(super) fn wand_drop() {
    if wand_winding() {
        benilla_app::live::set_var(ER_CAST, ErCast::default());
    }
}

/// The ER cast motion playing now: its clip id, frame and weight.
pub(super) fn er_cast_pose(now: f32) -> Option<(u32, f32, f32)> {
    let cast = benilla_app::live::var(ER_CAST, ErCast::default());
    let (frame, weight) = cast.pose_at(now)?;
    Some((cast.clip, frame, weight))
}

/// Follows a stock cast's ER motion: released when the server's cast or channel ends (after it
/// was seen), dropped when the server never started it.
fn follow_stock_cast(cast: &mut ErCast, holding_it: bool, now: f32) {
    if !cast.stock || cast.auto || cast.released >= 0.0 {
        return;
    }
    if holding_it {
        cast.seen = true;
    } else if cast.seen {
        cast.released = now;
    } else if now - cast.started > ER_STOCK_START_SECONDS {
        *cast = ErCast::default();
    }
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
    /// The running bolt cast's charge: whether it may charge (a cast time, no channel), whether
    /// the heavy was let go since the press, and the unit it is aimed at (`guid` 0: the aim).
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct Charge {
        pub(super) spell: u32,
        pub(super) chargeable: bool,
        pub(super) let_go: bool,
        pub(super) guid: u64,
    }
}

/// The bolt cast's step at `now` with the heavy `held`: `None` while it winds up or charges,
/// `Some(charged)` when it looses. The cast time ends at `release_at`; a heavy held through it
/// charges for [`CHARGE_SECONDS`] and looses charged, a heavy let go looses it uncharged.
pub(super) fn charge_step(
    charge: &mut Charge,
    held: bool,
    now: f32,
    release_at: f32,
) -> Option<bool> {
    if !held {
        charge.let_go = true;
    }
    if now < release_at {
        None
    } else if !charge.chargeable || charge.let_go {
        Some(false)
    } else if now >= release_at + CHARGE_SECONDS {
        Some(true)
    } else {
        None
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

/// The ER motion for `spell`, a cast the player started outside the catalyst's heavy (the bar, a
/// macro): `start` is its `SMSG_SPELL_START` (a cast time of `cast_ms`), else its GO (an instant
/// or a channel's start).
pub(super) fn default_er_cast(
    spell: u32,
    shape: bolts::SpellCastShape,
    start: bool,
    cast_ms: u32,
    now: f32,
) -> ErCast {
    let kind = if shape.heals { Kind::Help } else { Kind::Harm };
    let mut cast = ErCast::new(
        spell,
        er_cast_clip(kind, shape),
        now,
        if start { cast_ms } else { 0 },
    );
    cast.stock = true;
    cast.auto = !start && !shape.channel;
    cast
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

/// Why a bolt cast of `numbers` may not start at `now` (seconds) with `power` of its power, its
/// spell off cooldown at `ready_at` and the global cooldown at `gcd_until`; `None` when it may.
pub(super) fn bolt_refusal(
    numbers: &bolts::SpellBoltNumbers,
    power: u32,
    now: f32,
    ready_at: f32,
    gcd_until: f32,
) -> Option<&'static str> {
    if now < ready_at {
        Some("on cooldown")
    } else if now < gcd_until {
        Some("on the global cooldown")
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

/// Whether the player's own cast or channel runs (last frame's reading), a cast press waits to
/// be sent ([`PENDING`]), or a bolt cast runs ([`BOLT_CAST`]).
pub(super) fn casting() -> bool {
    benilla_app::live::var(CASTING, false)
        || benilla_app::live::var(PENDING, false)
        || benilla_app::live::var(BOLT_CAST, BoltCast::default()).spell != 0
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
    let failed: Vec<(Entity, u32)> = edges
        .iter()
        .filter(|edge| matches!(edge.2, CastEventKind::Fail))
        .map(|edge| (edge.0, edge.1))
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
    let Ok((entity, wielded, store, cast)) = me.single() else {
        // Out of the world (a relog, a loading screen): the next entry says HELLO again.
        set_var(CASTING, false);
        set_var(BOLT_CAST, BoltCast::default());
        set_var(ER_CAST, ErCast::default());
        set_var(CHARGE, Charge::default());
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
        set_var(ER_CAST, ErCast::default());
        set_var(CHARGE, Charge::default());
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
    let cast_spell = cast.map(|cast| cast.spell_id);
    let holding = hold(cast_spell, channel);
    set_var(CASTING, holding);
    let catalyst = in_hand(wielded, souls.ranged);
    set_var(IN_HAND, catalyst);
    let bolt_cast = var(BOLT_CAST, BoltCast::default());
    let bolt_running = bolt_cast.spell != 0;
    set_var(
        FORCE_WALK,
        (holding || pressed || bolt_running) && walkcast(),
    );
    let now = time.elapsed_secs();

    // The ER cast motion follows the server's cast; a roll ends it, and a faded one is dropped.
    let mut er_cast = var(ER_CAST, ErCast::default());
    // A cast the player started by hand elsewhere (the bar, a macro) plays one too; the heavy's
    // own casts set theirs as they are sent, and triggered casts (a bolt's landing) play none.
    for &(unit, spell, kind, triggered) in &edges {
        let start = matches!(kind, CastEventKind::Start);
        if unit != entity
            || triggered
            || bolt_running
            || er_cast.spell == spell
            || !(start || matches!(kind, CastEventKind::Go))
            || !bolt_data.casts_by_hand(spell)
        {
            continue;
        }
        let Some(shape) = bolt_data.shape(spell) else {
            continue;
        };
        let cast_ms = bolt_data
            .numbers(store, spell)
            .map_or(0, |numbers| numbers.cast_ms);
        er_cast = default_er_cast(spell, shape, start, cast_ms, now);
        set_var(ER_CAST, er_cast);
    }
    if er_cast.spell != 0 {
        let holding_it = cast_spell == Some(er_cast.spell) || channel == er_cast.spell;
        // A stock cast the server refused or broke off plays no follow-through.
        let broke = failed.contains(&(entity, er_cast.spell));
        if broke && er_cast.stock && er_cast.released < 0.0 {
            er_cast = ErCast::default();
        }
        follow_stock_cast(&mut er_cast, holding_it, now);
        if rolled || er_cast.pose_at(now).is_none() {
            er_cast = ErCast::default();
        }
        set_var(ER_CAST, er_cast);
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

    // The spell bolts: the struck ones are named to the server, and a running bolt cast looses
    // when its time is up (a roll, or the catalyst put away, ends it first).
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
    // A running bolt cast's charge: it looses when the cast time is up, or past it at the full
    // charge while the heavy is held.
    let mut charge = var(CHARGE, Charge::default());
    let loose = if !bolt_running || rolled || !catalyst {
        None
    } else if charge.spell == bolt_cast.spell {
        let step = charge_step(
            &mut charge,
            var(HEAVY_HELD, false),
            now,
            bolt_cast.release_at,
        );
        set_var(CHARGE, charge);
        step
    } else {
        (now >= bolt_cast.release_at).then_some(false)
    };
    let (units, relations, selection) = aim;
    if bolt_running && (rolled || !catalyst) {
        set_var(BOLT_CAST, BoltCast::default());
        set_var(CHARGE, Charge::default());
        set_var(ER_CAST, ErCast::default());
        bolts::spell_bolt_edge(
            &mut commands,
            entity,
            bolt_cast.spell,
            bolts::SpellBoltEdge::Cancel,
        );
        info!(
            "souls cast: the bolt cast of spell {} ended",
            bolt_cast.spell
        );
    } else if let Some(charged) = loose {
        set_var(BOLT_CAST, BoltCast::default());
        set_var(CHARGE, Charge::default());
        if er_cast.spell == bolt_cast.spell && er_cast.released < 0.0 {
            set_var(
                ER_CAST,
                ErCast {
                    released: now,
                    ..er_cast
                },
            );
        }
        // The Elden Ring spell it flies as: the one whose cast motion played.
        let er_spell = super::er_fx::spell_of_clip(if er_cast.spell == bolt_cast.spell {
            er_cast.clip
        } else {
            ER_PEBBLE.id
        });
        // Aimed at a unit still there: the spell's own missile homes on it.
        let aimed = (charge.guid != 0)
            .then(|| {
                units
                    .iter()
                    .find(|(_, guid, ..)| guid.0 == charge.guid)
                    .map(|(unit, .., at)| (unit, at.translation()))
            })
            .flatten();
        if let Some((unit, feet)) = aimed {
            let count = var(AIMED_COUNT, 0_u32).wrapping_add(1);
            set_var(AIMED_COUNT, count);
            let token = AIMED_TOKEN_BASE | (count & 0x00FF_FFFF);
            bolts::spell_bolt_edge(
                &mut commands,
                entity,
                bolt_cast.spell,
                bolts::SpellBoltEdge::Release,
            );
            // Its Elden Ring spell's bullet rides the bolt, whose own model then flies unseen.
            super::er_fx::fly_bolt(
                er_spell,
                bolts::ArrowAim::Unit(unit),
                0,
                bolt_cast.speed,
                0.0,
            );
            bolts::fly_spell_bolt(
                &mut commands,
                entity,
                bolt_cast.spell,
                bolts::ArrowAim::Unit(unit),
                bolt_cast.speed,
                bolt_cast.spell,
            );
            let flight = (feet + Vec3::Y * CHEST_YARDS)
                .distance(player.pos + Vec3::Y * CHEST_YARDS)
                / bolt_cast.speed.max(1.0);
            with_var::<Vec<DueHit>, _>(DUE_HITS, |list| {
                list.push(DueHit {
                    token,
                    spell: bolt_cast.spell,
                    guid: charge.guid,
                    due: now + flight,
                });
                while list.len() > bolts::ARROW_SLOTS as usize {
                    list.remove(0);
                }
            });
            with_var::<Vec<Ready>, _>(READY, |list| {
                list.retain(|ready| ready.spell != bolt_cast.spell && ready.at > now);
                if bolt_cast.cooldown_ms > 0 {
                    list.push(Ready {
                        spell: bolt_cast.spell,
                        at: now + bolt_cast.cooldown_ms as f32 / 1000.0,
                    });
                }
            });
            say(format!(
                "FREE\t{}\t{token}\t{}\t{}\t{}\t{}",
                bolt_cast.spell,
                bolt_cast.cost,
                bolt_cast.power_type,
                bolt_cast.cooldown_ms,
                u8::from(charged)
            ));
            info!(
                "souls cast: spell {} loosed at {:#x}{}",
                bolt_cast.spell,
                charge.guid,
                if charged { ", charged" } else { "" }
            );
        } else {
            // Along the camera's line, from where it passes the chest, to the first scenery on it
            // or the end of the reach.
            let chest = player.pos + Vec3::Y * CHEST_YARDS;
            let (from, dir) = match camera.single() {
                Ok(cam) => {
                    let (origin, dir) = (cam.translation(), *cam.forward());
                    (origin + dir * (chest - origin).dot(dir).max(0.0), dir)
                }
                Err(_) => (chest, super::ranged::yaw_dir(player.facing())),
            };
            let far = from + dir * bolt_cast.reach;
            let toward = scenery.first_hit(from, far, 0.05, 0.0).unwrap_or(far);
            bolts::spell_bolt_edge(
                &mut commands,
                entity,
                bolt_cast.spell,
                bolts::SpellBoltEdge::Release,
            );
            let token = super::ranged::claim_arrow(bolts::Arrow {
                born: now,
                toward,
                speed: bolt_cast.speed,
                gravity: 0.0,
                reach: bolt_cast.reach,
                impact: bolt_cast.spell,
                sticks: false,
                ..default()
            });
            super::er_fx::fly_bolt(
                er_spell,
                bolts::ArrowAim::Point(toward),
                token,
                bolt_cast.speed,
                0.0,
            );
            bolts::fly_spell_bolt(
                &mut commands,
                entity,
                bolt_cast.spell,
                bolts::ArrowAim::Point(toward),
                bolt_cast.speed,
                token,
            );
            with_var::<Vec<SpellBolt>, _>(BOLTS, |list| {
                list.push(SpellBolt {
                    token,
                    spell: bolt_cast.spell,
                });
                while list.len() > bolts::ARROW_SLOTS as usize {
                    list.remove(0);
                }
            });
            with_var::<Vec<Ready>, _>(READY, |list| {
                list.retain(|ready| ready.spell != bolt_cast.spell && ready.at > now);
                if bolt_cast.cooldown_ms > 0 {
                    list.push(Ready {
                        spell: bolt_cast.spell,
                        at: now + bolt_cast.cooldown_ms as f32 / 1000.0,
                    });
                }
            });
            say(format!(
                "FREE\t{}\t{token}\t{}\t{}\t{}\t{}",
                bolt_cast.spell,
                bolt_cast.cost,
                bolt_cast.power_type,
                bolt_cast.cooldown_ms,
                u8::from(charged)
            ));
            info!(
                "souls cast: spell {} loosed along the aim, {:.0} yd/s{}",
                bolt_cast.spell,
                bolt_cast.speed,
                if charged { ", charged" } else { "" }
            );
        }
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
    let choice = cast_target(kind, lock, target, hip);
    // A harmful spell with a cast time at a unit is a bolt homing on it, so it can be charged.
    let aimed_at = match choice {
        Target::Unit(guid) if kind == Kind::Harm => {
            let charges = bolt_data
                .numbers(store, spell_id)
                .is_some_and(|numbers| numbers.cast_ms > 0)
                && bolt_data
                    .shape(spell_id)
                    .is_some_and(|shape| !shape.channel);
            charges.then_some(guid)
        }
        _ => None,
    };
    let command = match choice {
        Target::Unit(guid) if aimed_at.is_none() => ClientCommand::CastSpell {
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
                bolts::show_cast_refusal(&mut commands, bolts::CastRefusal::NoGround);
                souls.refused_until = time.elapsed_secs() + REFUSAL_FLASH_SECONDS;
                return;
            };
            ClientCommand::CastSpellAtDest {
                spell_id,
                dest: benilla_assets::coords::bevy_to_wow(at),
                trace: None,
            }
        }
        Target::None | Target::Unit(_) => {
            // Nobody to take it: a bolt along the aim, after the spell's cast time. Aimed at a
            // unit: a bolt homing on it, after the cast time and any charge.
            let Some(numbers) = bolt_data.numbers(store, spell_id) else {
                info!("souls cast: spell {spell_id} has no spell data for a bolt");
                souls.refused_until = now + REFUSAL_FLASH_SECONDS;
                return;
            };
            let power = store.0.unit_power(numbers.power_type).unwrap_or(0);
            let ready_at = var(READY, Vec::<Ready>::new())
                .iter()
                .find(|ready| ready.spell == spell_id)
                .map_or(0.0, |ready| ready.at);
            let gcd_until = var(GCD_UNTIL, 0.0_f32);
            if let Some(why) = bolt_refusal(&numbers, power, now, ready_at, gcd_until) {
                info!("souls cast: spell {spell_id} refused as a bolt: {why}");
                let shown = if why == "not enough power" {
                    bolts::CastRefusal::NoPower(u32::from(numbers.power_type))
                } else {
                    bolts::CastRefusal::NotReady
                };
                bolts::show_cast_refusal(&mut commands, shown);
                souls.refused_until = now + REFUSAL_FLASH_SECONDS;
                return;
            }
            // An aimed bolt reaches as far as the spell does.
            let out_of_reach = aimed_at.is_some_and(|guid| {
                units
                    .iter()
                    .find(|(_, unit_guid, ..)| unit_guid.0 == guid)
                    .is_none_or(|(.., at)| {
                        at.translation().distance(player.pos) > bolt_reach(numbers.range)
                    })
            });
            if out_of_reach {
                info!("souls cast: spell {spell_id} is out of reach");
                bolts::show_cast_refusal(&mut commands, bolts::CastRefusal::OutOfRange);
                souls.refused_until = now + REFUSAL_FLASH_SECONDS;
                return;
            }
            set_var(GCD_UNTIL, now + numbers.gcd_ms as f32 / 1000.0);
            // The cast time shows as a stock cast's does: the precast clip, loop and effects.
            bolts::spell_bolt_edge(&mut commands, entity, spell_id, bolts::SpellBoltEdge::Start);
            let shape = bolt_data.shape(spell_id).unwrap_or_default();
            set_var(
                ER_CAST,
                ErCast::new(
                    spell_id,
                    er_cast_clip(Kind::Harm, shape),
                    now,
                    numbers.cast_ms,
                ),
            );
            set_var(
                CHARGE,
                Charge {
                    spell: spell_id,
                    chargeable: numbers.cast_ms > 0 && !shape.channel,
                    let_go: false,
                    guid: aimed_at.unwrap_or(0),
                },
            );
            set_var(
                BOLT_CAST,
                BoltCast {
                    spell: spell_id,
                    release_at: now + numbers.cast_ms as f32 / 1000.0,
                    cost: numbers.cost,
                    power_type: numbers.power_type,
                    cooldown_ms: numbers.cooldown_ms,
                    speed: bolt_speed(numbers.speed),
                    reach: bolt_reach(numbers.range),
                },
            );
            info!(
                "souls cast: slot {} spell {spell_id} as a bolt, {} ms",
                slots.selected, numbers.cast_ms
            );
            return;
        }
    };
    info!(
        "souls cast: slot {} spell {spell_id} ({kind:?})",
        slots.selected
    );
    send(command);
    // The body plays the ER cast motion the spell's kind and shape call for.
    if let Some(shape) = bolt_data.shape(spell_id) {
        let cast_ms = bolt_data
            .numbers(store, spell_id)
            .map_or(0, |numbers| numbers.cast_ms);
        let mut er_cast = ErCast::new(spell_id, er_cast_clip(kind, shape), now, cast_ms);
        er_cast.stock = true;
        er_cast.auto = cast_ms == 0 && !shape.channel;
        set_var(ER_CAST, er_cast);
    }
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
        assert_eq!(bolt_refusal(&numbers, 30, 5.0, 0.0, 0.0), None);
        assert_eq!(
            bolt_refusal(&numbers, 29, 5.0, 0.0, 0.0),
            Some("not enough power")
        );
        assert_eq!(
            bolt_refusal(&numbers, 30, 5.0, 6.0, 0.0),
            Some("on cooldown")
        );
        assert_eq!(
            bolt_refusal(&numbers, 30, 5.0, 0.0, 5.5),
            Some("on the global cooldown")
        );
    }

    #[test]
    fn er_cast_clips_follow_the_spells_kind_and_shape() {
        use bolts::SpellCastShape as Shape;
        let school = |school| Shape {
            school,
            ..Shape::default()
        };
        assert_eq!(er_cast_clip(Kind::Harm, school(4)), ER_PEBBLE);
        assert_eq!(er_cast_clip(Kind::Harm, school(6)), ER_PEBBLE);
        assert_eq!(er_cast_clip(Kind::Harm, school(2)), ER_FLAME_SLING);
        assert_eq!(er_cast_clip(Kind::Harm, school(3)), ER_LIGHTNING_SPEAR);
        assert_eq!(er_cast_clip(Kind::Harm, school(1)), ER_LIGHTNING_SPEAR);
        let channel = Shape {
            channel: true,
            ..school(6)
        };
        assert_eq!(er_cast_clip(Kind::Harm, channel), ER_COMET_AZUR);
        let around = Shape {
            around_caster: true,
            ..school(4)
        };
        assert_eq!(er_cast_clip(Kind::NoTarget, around), ER_WRATH_OF_GOLD);
        assert_eq!(er_cast_clip(Kind::Ground, school(4)), ER_COMETSHARD);
        let heal = Shape {
            heals: true,
            ..school(1)
        };
        assert_eq!(er_cast_clip(Kind::Help, heal), ER_HEAL);
        assert_eq!(er_cast_clip(Kind::Help, school(1)), ER_BLESSING);
        assert_eq!(er_cast_clip(Kind::NoTarget, school(6)), ER_BLESSING);
    }

    #[test]
    fn an_er_cast_winds_up_over_the_cast_time_holds_then_follows_through() {
        // Pebble: release 12, end 22. A 2.5 s cast plays the wind-up at ER's pace and holds.
        let cast = ErCast::new(116, ER_PEBBLE, 10.0, 2500);
        let (frame, weight) = cast.pose_at(10.2).unwrap();
        assert!((frame - 6.0).abs() < 0.01 && weight > 0.99);
        assert_eq!(cast.pose_at(12.4).unwrap().0, 12.0);
        // Released at 12.5: the follow-through at ER's pace, then a fade, then nothing.
        let released = ErCast {
            released: 12.5,
            ..cast
        };
        assert!((released.pose_at(12.6).unwrap().0 - 15.0).abs() < 0.01);
        let (end, fading) = released.pose_at(12.5 + 12.0 / 30.0).unwrap();
        assert_eq!(end, 22.0);
        assert!(fading < 1.0);
        assert!(released.pose_at(15.0).is_none());
        // A 1 s cast reaches the release within it.
        let quick = ErCast::new(116, ER_PEBBLE, 0.0, 1000);
        assert_eq!(quick.pose_at(1.0).unwrap().0, 12.0);
        // An instant releases itself after the shortest wind-up.
        let instant = ErCast {
            auto: true,
            ..ErCast::new(2136, ER_FLAME_SLING, 0.0, 0)
        };
        assert_eq!(instant.pose_at(ER_MIN_WINDUP_SECONDS).unwrap().0, 46.0);
        assert!((instant.pose_at(ER_MIN_WINDUP_SECONDS + 0.5).unwrap().0 - 61.0).abs() < 0.01);
        assert!(ErCast::default().pose_at(1.0).is_none());
    }

    #[test]
    fn a_stock_er_cast_releases_when_the_servers_cast_ends() {
        let mut cast = ErCast {
            stock: true,
            ..ErCast::new(116, ER_PEBBLE, 0.0, 2500)
        };
        follow_stock_cast(&mut cast, false, 0.5);
        assert!(cast.released < 0.0 && !cast.seen);
        follow_stock_cast(&mut cast, true, 0.6);
        assert!(cast.seen);
        follow_stock_cast(&mut cast, false, 2.6);
        assert_eq!(cast.released, 2.6);
        // Never started by the server: no motion.
        let mut refused = ErCast {
            stock: true,
            ..ErCast::new(116, ER_PEBBLE, 0.0, 2500)
        };
        follow_stock_cast(&mut refused, false, ER_STOCK_START_SECONDS + 0.1);
        assert_eq!(refused, ErCast::default());
    }

    #[test]
    fn a_held_heavy_charges_past_the_cast_time_as_in_elden_ring() {
        let fresh = Charge {
            spell: 116,
            chargeable: true,
            ..Charge::default()
        };
        // Held through: winds up, charges, then looses charged at the full charge.
        let mut held = fresh;
        assert_eq!(charge_step(&mut held, true, 1.0, 2.5), None);
        assert_eq!(charge_step(&mut held, true, 2.6, 2.5), None);
        assert_eq!(
            charge_step(&mut held, true, 2.5 + CHARGE_SECONDS, 2.5),
            Some(true)
        );
        // Let go during the charge: looses uncharged at once.
        let mut short = fresh;
        assert_eq!(charge_step(&mut short, true, 2.6, 2.5), None);
        assert_eq!(charge_step(&mut short, false, 2.8, 2.5), Some(false));
        // Let go during the cast time and pressed again: no charge, it looses at the cast's end.
        let mut tapped = fresh;
        assert_eq!(charge_step(&mut tapped, false, 0.5, 2.5), None);
        assert_eq!(charge_step(&mut tapped, true, 2.5, 2.5), Some(false));
        // An instant or a channel never charges.
        let mut instant = Charge {
            chargeable: false,
            ..fresh
        };
        assert_eq!(charge_step(&mut instant, true, 0.0, 0.0), Some(false));
    }

    #[test]
    fn a_cast_from_the_bar_plays_an_er_motion() {
        let bolt = bolts::SpellCastShape {
            school: 4,
            ..Default::default()
        };
        let cast = default_er_cast(116, bolt, true, 2500, 3.0);
        assert_eq!(cast.clip, ER_PEBBLE.id);
        assert!(cast.stock && !cast.auto && cast.windup == 2.5 && cast.released < 0.0);
        // An instant's GO: it plays out on its own.
        let fire = bolts::SpellCastShape {
            school: 2,
            ..Default::default()
        };
        let instant = default_er_cast(2136, fire, false, 0, 3.0);
        assert_eq!(instant.clip, ER_FLAME_SLING.id);
        assert!(instant.stock && instant.auto && instant.windup == 0.0);
        // A heal takes the heal motion; a channel's GO waits for the channel to end.
        let heal = bolts::SpellCastShape {
            heals: true,
            ..Default::default()
        };
        assert_eq!(
            default_er_cast(2061, heal, true, 1500, 0.0).clip,
            ER_HEAL.id
        );
        let channel = bolts::SpellCastShape {
            channel: true,
            ..bolt
        };
        assert!(!default_er_cast(5143, channel, false, 0, 0.0).auto);
    }

    #[test]
    fn the_bake_holds_every_er_cast_clip() {
        let script = include_str!("../../../scripts/er-skill-arts.py");
        for clip in ER_CAST_CLIPS {
            let entry = format!("(\"a{}\", {})", clip.id / 1_000_000, clip.id % 1_000_000);
            assert!(
                script.contains(&entry),
                "scripts/er-skill-arts.py does not bake {entry}"
            );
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
