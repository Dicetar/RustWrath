//! The link to the Souls server script (`integrations/ale/rustwrath_souls.lua`).
//!
//! The channel is an addon whisper to oneself under the prefix [`PREFIX`]: the script swallows it
//! and answers with addon whispers from the player to the player, whose text the chat handler
//! hands to [`tap_addon`] instead of the addon log. Fields are tab-separated; guids are decimal.
//!
//! - **Mode.** While Souls combat is on and the `server` switch is on, `HELLO` and `MODE 1` go out,
//!   and `MODE 1` again every [`KEEPALIVE_SECONDS`] (a script reload forgets every player). The
//!   server's `HELLO`/`MODE 1` answer raises [`SoulsLink::up`]. Turning either off sends `MODE 0`,
//!   which hands the server's creatures back to stock melee and restores the run speed.
//! - **Hits.** With the link up, [`super::targets`] reports each hit window's struck units as
//!   `HIT <motion value %> <guid,...> <hands> [off]` (nearest first; hands 2 when a one-handed
//!   weapon is held in both; `off` for a dual wielder's off-hand hit, [`swing_hand`]) instead of
//!   starting stock melee; the server applies the cleave and the
//!   Elden Ring damage: the weapon's roll times the motion value, the two-hand bonus, the counter
//!   bonus and the defense curve. The action's start goes out as `SWING <action>`, which the
//!   server relays to other Souls players, who play it on our body.
//! - **Sprint and crouch.** `SPRINT 1|0` and `CROUCH 1|0` follow them; the server raises or
//!   lowers the run speed, and shows the crouch to other players as the stealth pose. A roll
//!   moves at its own pace on this side ([`super::drive`]); the server's speed is left alone.
//! - **Enemy strikes.** `STRIKE` telegraphs a creature's blow: a bar over it fills for the windup.
//!   A strike on us is judged at the end of the windup, from the creature's rendered facing (which
//!   the server locked) and our own state: out of reach or the cone a miss, inside a parry window
//!   a parry, inside a dodge's i-frames a dodge, behind a raised guard a guard, else a hit. The
//!   verdict goes back as `VERDICT`; the server applies the damage, which the playback's hit path
//!   then charges to the guard, poise or the running action. A parried creature opens a riposte
//!   window ([`SoulsLink::riposte`]): the next hit on it deals the riposte damage.
//! - **Enemy projectiles.** A creature's bolt, arrow or throw that reaches us (the core reports
//!   it in [`IncomingBolts`]: a straight one only "near" when it landed on our body) is judged the
//!   tolerance after its moment: off our body a miss, inside the i-frames a dodge, on a raised
//!   guard facing its caster a guard, else a hit. The verdict goes back as
//!   `BOLT <caster> <spell> <verdict>`; the server held the stock hit for it. `BOLTS <steer>
//!   <ids>` sets how fast straight bolts steer and which spells home.
//! - **Stance.** The server counts each creature's stance down with our hits; at zero it sends
//!   `BROKEN`: the creature staggers (its stun stance) and the same riposte window opens.
//! - **Crouch stealth.** Crouched out of combat, the server hides us and works each creature's
//!   suspicion; `EYE <mode> <suspicion> <guid>` feeds the HUD's eye meter ([`SoulsLink::eye`]) and
//!   `SNEAK <guid>` flashes it for a sneak attack ([`SoulsLink::sneak`]).
//! - **Alchemy.** `AURA <regen|guard|poise> <percent> <ms>` sets a brew's modifier of our stamina
//!   regen, guarded-hit stamina cost or full poise for a while ([`SoulsLink::aura`]); the input
//!   system applies them.
//! - **Mount.** `MOUNT <health> <max>`: the ridden mount's own health, for the HUD
//!   ([`super::riding::mount_health`]).
//! - **Equip load.** `LOAD <score> <percent> <tier>` ([`LoadTier`], [`equip_load`]): the score
//!   picks the roll's rows and distance (`combat_kit::roll_load`), the tier its pace
//!   ([`ROLL_SPEED`]), the stamina regen's share and, overloaded, refuses the roll and the
//!   sprint. The predicted bar follows the server's pool ([`follow_server_stamina`]).
//!
//! Everything resets the frame the mode or the switch is off.

use bevy::prelude::*;

use super::input::{in_iframes, in_parry_window, PARRY_WINDOW_SHARE};
use super::targets::off_facing;
use super::{current_kit, running_action, souls_on, Instance, SoulsConfig, SoulsState};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::{play_clip, CombatPlaybackState};
use crate::combat_profiles::CombatProfiles;
use crate::creature_anim::{ActionAnim, PlaySeq};
use crate::names::NameCache;
use crate::net::{ChatKind, ClientCommand, Guid, NetCommands, ObjectStore, SelfGuid, SelfPlayer};
use crate::player::Player;
use crate::query_cache::Ask;
use benilla_app::souls::bolts::{
    BoltArrival, BoltDefence, IncomingBolts, BOLT_DEFENCE, DEFAULT_LEAD_CAP_YARDS,
    DEFAULT_LEAD_SHARE, LEAD_CAP, LEAD_VELOCITY,
};
use benilla_app::souls::server::{drain_inbox, PREFIX};
pub(crate) use benilla_app::souls::SwingMute;
use benilla_combat_core::ActionKind;

/// Live-store name of [`LeadTrack`].
const LEAD_TRACK: &str = "souls.bolt_lead_track";
/// Our ground velocity is smoothed over about this long, so one frame's jitter or the first
/// step of a turn does not swing a bolt's lead.
const LEAD_SMOOTH_SECONDS: f32 = 0.15;
/// A frame that moved us faster than this was a teleport, not a run: no velocity is read.
const LEAD_JUMP_YARDS_PER_SECOND: f32 = 40.0;

benilla_app::live_state! {
    /// Where we stood last frame and the ground velocity read from our steps.
    #[derive(Clone, Default)]
    struct LeadTrack {
        at: Option<Vec3>,
        velocity: Vec3,
    }
}

/// The smoothed ground velocity after a frame that moved us by `moved` in `dt` seconds. Height
/// is left out: a jump does not pull a bolt up.
fn lead_velocity(previous: Vec3, moved: Vec3, dt: f32) -> Vec3 {
    if dt <= 0.0 {
        return previous;
    }
    let raw = Vec3::new(moved.x, 0.0, moved.z) / dt;
    if !raw.is_finite() || raw.length() > LEAD_JUMP_YARDS_PER_SECOND {
        return Vec3::ZERO;
    }
    previous + (raw - previous) * (1.0 - (-dt / LEAD_SMOOTH_SECONDS).exp())
}

/// Publish how far ahead of us a creature's straight bolt is aimed: our ground velocity times
/// the lead share ([`LEAD_VELOCITY`]) and the cap ([`LEAD_CAP`]), which the missile launch
/// reads (`benilla_app::souls::bolts::lead_point`). Zero with the mode off. The share and the
/// cap are the `[live]` settings `bolt_lead` and `bolt_lead_cap` of `souls.toml`.
pub(super) fn bolt_lead(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    me: Query<&GlobalTransform, With<SelfPlayer>>,
) {
    let dt = time.delta_secs();
    let here = me
        .single()
        .ok()
        .filter(|_| souls_on(&view))
        .map(GlobalTransform::translation);
    let velocity = benilla_app::live::with_var::<LeadTrack, _>(LEAD_TRACK, |track| {
        track.velocity = match (track.at, here) {
            (Some(was), Some(now)) => lead_velocity(track.velocity, now - was, dt),
            _ => Vec3::ZERO,
        };
        track.at = here;
        track.velocity
    });
    let share = config
        .live_number("bolt_lead", DEFAULT_LEAD_SHARE)
        .clamp(0.0, 1.0);
    let cap = config
        .live_number("bolt_lead_cap", DEFAULT_LEAD_CAP_YARDS)
        .max(0.0);
    benilla_app::live::set_var(LEAD_VELOCITY, velocity * share);
    benilla_app::live::set_var(LEAD_CAP, cap);
}

/// `MODE 1` (and `HELLO` until answered) goes out again this often.
const KEEPALIVE_SECONDS: f32 = 10.0;
/// Reach slack for the rendered position's lag, yards. The server's reach is centre to centre
/// (`Unit::GetMeleeRange`), so neither body's size is added again here.
const STRIKE_SLACK_YARDS: f32 = 0.25;
/// A dodge's i-frames count when they ran within this long of a strike's moment, either side:
/// a frame or two of input and render lag, and a creature clip whose contact key is estimated.
/// The strike is judged this long after its moment, so a roll pressed just late is seen.
const DODGE_TOLERANCE_SECONDS: f32 = 0.1;
/// How long before a strike lands a roll pressed still covers it: the kit rolls' i-frames run
/// about 0.4 s from the press, and the judge allows [`DODGE_TOLERANCE_SECONDS`] either side. The
/// strike bar marks this stretch as its dodge zone.
pub(crate) const DODGE_LEAD_SECONDS: f32 = 0.45;
/// A strike whose `RESOLVE` never comes is dropped this long past its windup.
const STRIKE_FORGET_SECONDS: f32 = 2.0;
/// The eye meter flashes this long for a sneak attack.
const SNEAK_FLASH_SECONDS: f32 = 0.6;
/// A remote body's network swing stays muted this long after its last relayed `SWING`.
const REMOTE_MUTE_SECONDS: f32 = 3.0;
/// At most this many strikes are tracked at once.
const MAX_STRIKES: usize = 8;
/// A raised guard takes a projectile whose caster is within this of our facing, either side: a
/// 120 degree front. ESTIMATE. The flight's look uses the same (`bolts::guard_covers`).
const BOLT_GUARD_HALF_ANGLE: f32 = benilla_app::souls::bolts::BOLT_GUARD_HALF_ANGLE;
/// At most this many projectile arrivals wait for judgement at once.
const MAX_BOLTS: usize = 16;
/// `AnimationData` stand-ins for a relayed action on another player's body.
const ANIM_ATTACK_1H: u16 = 17;
const ANIM_PARRY_1H: u16 = 21;
const ANIM_DODGE: u16 = 30;

/// Authored telegraph shapes. Reach in STRIKE is the base melee reach; both peers add the
/// thrust's two yards. Missing/unknown kinds retain the legacy 60-degree half-cone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum StrikeKind {
    Legacy,
    Sweep,
    Thrust,
    Slam,
}

impl StrikeKind {
    fn parse(value: Option<&str>) -> Self {
        match value {
            Some("sweep") => Self::Sweep,
            Some("thrust") => Self::Thrust,
            Some("slam") => Self::Slam,
            _ => Self::Legacy,
        }
    }

    fn reach(self, base: f32) -> f32 {
        base + if self == Self::Thrust { 1.0 } else { 0.0 }
    }

    fn contains_angle(self, angle: f32) -> bool {
        let degrees: f32 = match self {
            Self::Legacy => 60.0,
            Self::Sweep => 90.0,
            Self::Thrust => 20.0,
            Self::Slam => return true,
        };
        angle.abs() <= degrees.to_radians()
    }
}

/// A server message.
#[derive(Clone, Debug, PartialEq)]
enum Inbound {
    Hello,
    Mode(bool),
    Peer {
        player: u64,
        sprint: bool,
    },
    Strike {
        id: u32,
        creature: u64,
        windup_ms: u32,
        reach: f32,
        mine: bool,
        kind: StrikeKind,
    },
    Resolve {
        id: u32,
        outcome: String,
    },
    Parried {
        creature: u64,
        riposte_ms: u32,
    },
    /// A creature's stance broke (ER's stance break): it staggers and the riposte window opens.
    Broken {
        creature: u64,
        riposte_ms: u32,
    },
    Swing {
        player: u64,
        action: String,
    },
    /// Our equipment load score, for the roll tier.
    Load(u8),
    /// The crouch stealth's eye meter.
    Eye(Eye),
    /// A sneak attack landed on this creature.
    Sneak(u64),
    /// A creature's stance (ER poise), `current` of `max`.
    Poise {
        creature: u64,
        current: u32,
        max: u32,
    },
    /// An alchemy modifier of ours: `name` at `percent` of normal for `ms`.
    Aura {
        name: String,
        percent: u32,
        ms: u32,
    },
    /// The projectile tuning: a straight bolt's steer (yards a second) and the spells that home.
    Bolts {
        steer: f32,
        homing: Vec<u32>,
    },
    /// The server refused a roll or a hit (`REFUSED <reason>`): the stamina bar flashes red.
    Refused(String),
    /// The server's poise buffer broke (`POISEBREAK`): the poise reading drops to zero.
    PoiseBreak,
    /// The answer to a `SKILL_START` (`SKILL <id> OK <cd ms>` or `SKILL <id> NO <reason>`).
    Skill {
        id: u32,
        reply: SkillReply,
    },
}

/// The server's answer to a weapon skill's start.
#[derive(Clone, Debug, PartialEq)]
enum SkillReply {
    /// Started; its cooldown runs this many milliseconds.
    Ok(u32),
    /// Refused: `mana`, `cooldown`, `weapon` or `busy`.
    No(String),
}

/// Alchemy's Souls modifiers as the server last sent them (`AURA <name> <percent> <ms>`): each a
/// factor of normal and when it ends (app seconds). Unknown names are ignored; 100 % or 0 ms ends
/// one.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(crate) struct AuraMods {
    /// Stamina regeneration (Vigor).
    regen: Option<(f32, f32)>,
    /// A guarded hit's stamina cost (Grit).
    guard: Option<(f32, f32)>,
    /// Full poise (Weight).
    poise: Option<(f32, f32)>,
}

impl AuraMods {
    fn set(&mut self, name: &str, percent: u32, ms: u32, t: f32) {
        let slot = match name {
            "regen" => &mut self.regen,
            "guard" => &mut self.guard,
            "poise" => &mut self.poise,
            _ => return,
        };
        *slot = if percent != 100 && ms > 0 {
            Some((percent.min(1_000) as f32 / 100.0, t + ms as f32 / 1000.0))
        } else {
            None
        };
    }

    fn factor(slot: Option<(f32, f32)>, t: f32) -> f32 {
        slot.filter(|(_, until)| t < *until)
            .map_or(1.0, |(factor, _)| factor)
    }

    /// Stamina regeneration, times normal.
    pub(crate) fn regen(&self, t: f32) -> f32 {
        Self::factor(self.regen, t)
    }

    /// A guarded hit's stamina cost, times normal.
    pub(crate) fn guard(&self, t: f32) -> f32 {
        Self::factor(self.guard, t)
    }

    /// Full poise, times normal.
    pub(crate) fn poise(&self, t: f32) -> f32 {
        Self::factor(self.poise, t)
    }
}

/// A creature's stance as the server last sent it, for the bar over its plate.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct PoiseMeter {
    pub(crate) creature: u64,
    pub(crate) current: u32,
    pub(crate) max: u32,
    /// App seconds when this reading arrived.
    pub(crate) at: f32,
}

impl PoiseMeter {
    pub(crate) fn ratio(self) -> f32 {
        if self.max == 0 {
            0.0
        } else {
            (self.current as f32 / self.max as f32).clamp(0.0, 1.0)
        }
    }
}

/// The crouch stealth as the server last sent it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Eye {
    pub(crate) mode: EyeMode,
    /// The highest suspicion of a creature around us, 0-100 (100: spotted).
    pub(crate) suspicion: u8,
    /// The creature holding it; 0 for none.
    pub(crate) creature: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum EyeMode {
    /// Not crouched.
    Standing,
    /// Crouched and hidden.
    Hidden,
    /// Crouched but seen: the stealth broke and its cooldown runs, or we are in combat.
    Seen,
}

impl Eye {
    /// Suspicion at which a creature stops and looks, then walks over to investigate (the script's
    /// NOTICE and INVESTIGATE).
    pub(crate) const NOTICE: u8 = 30;
    pub(crate) const INVESTIGATE: u8 = 65;

    fn parse(mode: &str, suspicion: &str, creature: &str) -> Option<Self> {
        Some(Self {
            mode: match mode {
                "0" => EyeMode::Standing,
                "1" => EyeMode::Hidden,
                "2" => EyeMode::Seen,
                _ => return None,
            },
            suspicion: suspicion.parse::<u32>().ok()?.min(100) as u8,
            creature: creature.parse().ok()?,
        })
    }
}

/// The live-store names of the equip load the server's `LOAD` carries after the roll score
/// (`LOAD <score> <percent> <tier>`): the share of capacity carried, percent (`u32`), and the
/// tier ([`LoadTier`] as `u32`). The store, not [`Inbound::Load`] or a [`SoulsLink`] field, so
/// both stay in the shape the running client holds. Read through [`equip_load`].
const LOAD_PERCENT: &str = "souls.load.percent";
const LOAD_TIER: &str = "souls.load.tier";

/// The equip load tier (owner 2026-12-10, Elden Ring's): the share of the capacity carried sets
/// the roll and the stamina regen. Light under 30 %: the fast, long roll, regen +50 %. Medium to
/// 70 %: the roll as before. Heavy to 100 %: the slow, short fat roll, regen -20 %. Overloaded
/// past it: no roll and a slow walk (the server slows the run), regen -20 %.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum LoadTier {
    Light = 1,
    Medium = 2,
    Heavy = 3,
    Overloaded = 4,
}

impl LoadTier {
    fn parse(name: &str) -> Option<Self> {
        Some(match name {
            "light" => Self::Light,
            "medium" => Self::Medium,
            "heavy" => Self::Heavy,
            "overloaded" => Self::Overloaded,
            _ => return None,
        })
    }

    fn from_code(code: u32) -> Option<Self> {
        Some(match code {
            1 => Self::Light,
            2 => Self::Medium,
            3 => Self::Heavy,
            4 => Self::Overloaded,
            _ => return None,
        })
    }

    /// The tier an older server's bare roll score falls in (its bands: 0-6 light, 7-26 medium,
    /// 27 and up heavy; it has no overloaded).
    fn of_score(score: u8) -> Self {
        match score {
            0..=6 => Self::Light,
            7..=26 => Self::Medium,
            _ => Self::Heavy,
        }
    }

    pub(crate) fn name(self) -> &'static str {
        match self {
            Self::Light => "Light",
            Self::Medium => "Medium",
            Self::Heavy => "Heavy",
            Self::Overloaded => "Overloaded",
        }
    }

    /// The stamina regen, times normal, as the server tunes it for this tier.
    pub(crate) fn regen(self) -> f32 {
        match self {
            Self::Light => 1.5,
            Self::Medium => 1.0,
            Self::Heavy | Self::Overloaded => 0.8,
        }
    }

    /// The roll's playback speed, per-mille of the authored (`combat_playback` reads it as
    /// `souls.roll_speed` while a dodge runs). The heavy fat roll plays slower, so it is slow as
    /// well as short (`combat_kit::roll_load`'s distance). The light roll keeps the authored
    /// pace: its speed is its distance (twice ER's in the same time), and a quicker clock would
    /// shorten its i-frames, which are meant to be the longest.
    pub(crate) fn roll_speed(self) -> u32 {
        match self {
            Self::Light | Self::Medium | Self::Overloaded => 1000,
            Self::Heavy => 800,
        }
    }
}

/// The live-store name of the roll's playback speed, per-mille (`u32`), read by
/// `combat_playback::advance_playback` while a dodge is the running action.
pub(crate) const ROLL_SPEED: &str = "souls.roll_speed";

/// The live-store name of the `ERFX` value last sent (`u8`, 2 before any): a change goes out at
/// once, not at the next keepalive.
const ER_FX_SENT: &str = "souls.er_fx.sent";

/// Records a `LOAD` line's percent and tier (absent from an older server's: the tier is then the
/// score's band).
fn record_load(score: u8, percent: Option<u32>, tier: Option<LoadTier>) {
    let tier = tier.unwrap_or(LoadTier::of_score(score));
    benilla_app::live::set_var(LOAD_PERCENT, percent);
    benilla_app::live::set_var(LOAD_TIER, tier as u32);
    benilla_app::live::set_var(ROLL_SPEED, tier.roll_speed());
}

/// Our equip load as the server last sent it, `(tier, percent)`; `None` before a `LOAD` (or once
/// the link reset).
pub(crate) fn equip_load(link: &SoulsLink) -> Option<(LoadTier, Option<u32>)> {
    let score = link.load?;
    let tier = LoadTier::from_code(benilla_app::live::var(LOAD_TIER, 0_u32))
        .unwrap_or(LoadTier::of_score(score));
    Some((tier, benilla_app::live::var(LOAD_PERCENT, None::<u32>)))
}

/// Whether we are overloaded: no roll, no sprint.
pub(crate) fn overloaded(link: &SoulsLink) -> bool {
    equip_load(link).is_some_and(|(tier, _)| tier == LoadTier::Overloaded)
}

fn parse(body: &str) -> Option<Inbound> {
    let mut fields = body.split('\t');
    let verb = fields.next()?;
    let mut next = || fields.next();
    Some(match verb {
        "HELLO" => Inbound::Hello,
        "MODE" => Inbound::Mode(next()? == "1"),
        "PEER" => Inbound::Peer {
            player: next()?.parse().ok()?,
            sprint: next()? == "1",
        },
        "STRIKE" => Inbound::Strike {
            id: next()?.parse().ok()?,
            creature: next()?.parse().ok()?,
            windup_ms: next()?.parse().ok()?,
            reach: next()?.parse().ok()?,
            mine: next()? == "1",
            kind: StrikeKind::parse(next()),
        },
        "RESOLVE" => Inbound::Resolve {
            id: next()?.parse().ok()?,
            outcome: next()?.to_owned(),
        },
        "PARRIED" => Inbound::Parried {
            creature: next()?.parse().ok()?,
            riposte_ms: next()?.parse().ok()?,
        },
        "BROKEN" => Inbound::Broken {
            creature: next()?.parse().ok()?,
            riposte_ms: next()?.parse().ok()?,
        },
        "SWING" => Inbound::Swing {
            player: next()?.parse().ok()?,
            action: next()?.to_owned(),
        },
        "LOAD" => {
            let score = next()?.parse::<u32>().ok()?.min(255) as u8;
            let percent = next().and_then(|percent| percent.parse::<u32>().ok());
            let tier = next().and_then(LoadTier::parse);
            record_load(score, percent, tier);
            Inbound::Load(score)
        }
        "EYE" => Inbound::Eye(Eye::parse(next()?, next()?, next()?)?),
        "SNEAK" => Inbound::Sneak(next()?.parse().ok()?),
        "POISE" => Inbound::Poise {
            creature: next()?.parse().ok()?,
            current: next()?.parse().ok()?,
            max: next()?.parse().ok()?,
        },
        "AURA" => Inbound::Aura {
            name: next()?.to_owned(),
            percent: next()?.parse().ok()?,
            ms: next()?.parse().ok()?,
        },
        "REFUSED" => Inbound::Refused(next().unwrap_or("").to_owned()),
        "POISEBREAK" => Inbound::PoiseBreak,
        "MOUNT" => {
            // Kept in the live store for the HUD, not an event of the link's.
            super::riding::set_mount(next()?.parse().ok()?, next()?.parse().ok()?);
            return None;
        }
        "SKILL" => Inbound::Skill {
            id: next()?.parse().ok()?,
            reply: match next()? {
                "OK" => SkillReply::Ok(next()?.parse().ok()?),
                "NO" => SkillReply::No(next().unwrap_or("").to_owned()),
                _ => return None,
            },
        },
        "BOLTS" => Inbound::Bolts {
            steer: next()?.parse().ok()?,
            homing: next()
                .unwrap_or("")
                .split(',')
                .filter_map(|id| id.trim().parse().ok())
                .collect(),
        },
        _ => return None,
    })
}

/// A telegraphed enemy strike.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Strike {
    id: u32,
    creature: u64,
    /// App seconds: when the windup ends.
    deadline: f32,
    windup: f32,
    reach: f32,
    kind: StrikeKind,
    /// We judge it (we are its victim).
    mine: bool,
    /// The verdict we sent, once judged.
    verdict: Option<&'static str>,
}

/// A strike as the HUD draws it this frame.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct StrikeShown {
    /// The striking unit, whose overhead anchor seats the bar.
    pub(crate) unit: Entity,
    /// How far through the windup, `0..=1`.
    pub(crate) progress: f32,
    /// Where the dodge window opens, as a fraction of the windup: a roll pressed from here to the
    /// end covers the strike ([`DODGE_LEAD_SECONDS`]).
    pub(crate) dodge_from: f32,
    /// Where the parry window opens, the same row cut to [`PARRY_WINDOW_SHARE`]: a parry pressed
    /// from here to the end is a parry.
    pub(crate) parry_from: f32,
    pub(crate) mine: bool,
    pub(crate) kind: StrikeKind,
}

/// The link's state. [`Default`] is "not announced, nothing pending".
#[derive(Resource, Default, Debug)]
pub(crate) struct SoulsLink {
    /// The server script answered.
    pub(crate) up: bool,
    /// When `MODE 1` last went out (app seconds); `None` while not announced.
    announced_at: Option<f32>,
    /// The sprint state the server was last told.
    sprint_sent: bool,
    /// The crouch state the server was last told.
    crouch_sent: bool,
    /// The action run last reported as `SWING`.
    swing_sent: Option<Instance>,
    /// Messages waiting to go out this frame.
    outbox: Vec<String>,
    strikes: Vec<Strike>,
    /// The strikes the HUD draws this frame.
    pub(crate) shown: Vec<StrikeShown>,
    /// A parried creature's guid and the end of its riposte window (app seconds).
    pub(crate) riposte: Option<(u64, f32)>,
    pub(super) broken: Option<(u64, f32)>,
    /// Other Souls players' bodies and when their last relayed `SWING` arrived.
    remote_swings: Vec<(Entity, f32)>,
    /// Creatures striking us and when their mute ends: the strike's own clip is the swing, so the
    /// damage report's stock swing (and its hit-key-delayed feedback) must not replay over it.
    striking: Vec<(Entity, f32)>,
    /// Our equipment load score as the server last sent it.
    pub(crate) load: Option<u8>,
    /// The crouch stealth's eye meter as the server last sent it.
    pub(crate) eye: Option<Eye>,
    /// The last sneak attack's creature and the end of its flash (app seconds).
    pub(crate) sneak: Option<(u64, f32)>,
    /// The latest dodge's i-frames (app seconds, first and last frame inside), kept after they
    /// end so a strike is judged against the window rather than the one frame of its deadline.
    iframes_span: Option<(f32, f32)>,
    /// The latest parry's active window, kept the same way as the i-frames.
    parry_span: Option<(f32, f32)>,
    /// The last stance reading, for the poise bar over that creature's plate.
    pub(crate) poise: Option<PoiseMeter>,
    /// Alchemy's modifiers of our stamina regen, guard cost and poise.
    pub(crate) aura: AuraMods,
    /// The stamina bar after last frame's Vigor bonus, to see this frame's regeneration.
    pub(crate) regen_seen: Option<u32>,
    /// Fractional stamina owed by the Vigor bonus.
    pub(crate) regen_owed: f32,
    /// Creature projectiles that reached the end of their flight at us, with when (app seconds):
    /// judged [`DODGE_TOLERANCE_SECONDS`] later, so a roll pressed just late is seen.
    bolts_due: Vec<(BoltArrival, f32)>,
}

/// The hand a hit was dealt with: the server rolls that weapon's damage and the hub gives the hit
/// to that weapon's enchants.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Hand {
    Main,
    Off,
}

/// The hand of hit `index` (from 0) of the kit action `action`. Dual wielding, the left-hand chain
/// is the off hand, and power stance's paired attacks alternate, the main hand first (an
/// approximation: the kit does not say which blade each hit is). Otherwise every hit is the main
/// hand, the left-hand chain of the main weapon's own kit included.
pub(crate) fn swing_hand(action: &str, index: usize, dual_wielding: bool) -> Hand {
    if dual_wielding
        && (action.starts_with("Left") || (action.starts_with("Paired") && index % 2 == 1))
    {
        Hand::Off
    } else {
        Hand::Main
    }
}

impl SoulsLink {
    /// Whether hits go to the server instead of the stock melee fallback.
    pub(crate) fn reporting(&self) -> bool {
        self.up && self.announced_at.is_some()
    }

    /// Queue a hit window's struck units (nearest first) at `motion_value` thousandths, with the
    /// grip it was swung in ([`PlayerKit::two_handing`]) and, for an off-hand hit, `off` last.
    pub(crate) fn report_hit(
        &mut self,
        motion_value: i32,
        guids: &[u64],
        two_handing: bool,
        hand: Hand,
    ) {
        if guids.is_empty() {
            return;
        }
        let list: Vec<String> = guids.iter().map(u64::to_string).collect();
        self.outbox.push(format!(
            "HIT\t{}\t{}\t{}{}",
            (motion_value.max(0) + 5) / 10,
            list.join(","),
            if two_handing { 2 } else { 1 },
            if hand == Hand::Off { "\toff" } else { "" }
        ));
    }

    /// Queue one shot of the ranged-slot weapon at `guid` (`SHOT`), loosed now: the server
    /// lands its damage when the arrow would arrive. `draw` is how far the shot was drawn, 0 (a
    /// snap shot) to 1 (a full draw), sent in thousandths; `head`, that the crosshair was on
    /// the target's head; `aimed`, that it was manually aimed (the longer reach). `speed` is the
    /// arrow's, yards a second, and `release` how long after this the fire clip lets it go,
    /// seconds (`None`: the server's own guess), so the hit lands as the arrow shown arrives.
    pub(super) fn shot(
        &mut self,
        guid: u64,
        draw: f32,
        head: bool,
        aimed: bool,
        speed: f32,
        release: Option<f32>,
        perfect: bool,
    ) {
        let release = release
            .filter(|seconds| seconds.is_finite())
            .map(|seconds| format!("\t{}", (seconds.clamp(0.0, 5.0) * 1000.0).round() as u32))
            // Its place is kept for the field after it: the server skips an empty one.
            .unwrap_or_else(|| if perfect { "\t-" } else { "" }.to_owned());
        let perfect = if perfect { "\t1" } else { "" };
        self.outbox.push(format!(
            "SHOT\t{guid}\t{}\t{}\t{}\t{}{release}{perfect}",
            (draw.clamp(0.0, 1.0) * 1000.0).round() as u32,
            u8::from(head),
            u8::from(aimed),
            speed.round().clamp(1.0, 9999.0) as u32
        ));
    }

    /// An unguided shot was loosed (`LOOSE`), drawn `draw` (0 to 1, sent in thousandths): the
    /// server counts the shot against the weapon's pace and expects at most one [`Self::arrow`]
    /// for it, naming the same `id` (the flight's token). `perfect`: right at the full draw.
    pub(super) fn loose(&mut self, draw: f32, id: u32, perfect: bool) {
        self.outbox.push(format!(
            "LOOSE\t{}\t{id}{}",
            (draw.clamp(0.0, 1.0) * 1000.0).round() as u32,
            if perfect { "\t1" } else { "" }
        ));
    }

    /// The next shots are the Art `name`'s (`ART`, [`super::bow_art`]), or no longer ("end").
    pub(super) fn art(&mut self, name: &str) {
        self.outbox.push(format!("ART\t{name}"));
    }

    /// The unguided arrow `id` struck `guid` (`ARROW`), in the head or not: the server lands
    /// that loosed shot's damage on it now. The id pairs the arrow with its own shot: without
    /// it the server took the oldest shot kept, which after a miss was the missed arrow's, at
    /// that one's draw.
    pub(super) fn arrow(&mut self, guid: u64, head: bool, id: u32) {
        self.outbox
            .push(format!("ARROW\t{guid}\t{}\t{id}", u8::from(head)));
    }

    /// `count` stuck arrows were walked over and picked up (`PICKUP`): the script gives some of
    /// the ammunition the player's shots spent back.
    pub(super) fn pickup(&mut self, count: u32) {
        self.outbox.push(format!("PICKUP\t{count}"));
    }

    /// Queue weapon skill `id`'s start (`SKILL_START`), swung with the `hand` weapon's skill: the
    /// server spends its mana and starts its cooldown, and answers `SKILL`. `windows` is how many
    /// striking windows the skill's clip has: the server takes that many `SKILL_HIT`s, each with
    /// its share of the skill's motion value.
    pub(crate) fn report_skill_start(&mut self, id: u32, hand: Hand, windows: u32) {
        let hand = match hand {
            Hand::Main => "main",
            Hand::Off => "off",
        };
        let windows = windows.max(1);
        self.outbox
            .push(format!("SKILL_START\t{id}\t{hand}\t{windows}"));
    }

    /// Queue a stance Ash's strike out of its stance: `SKILL_START` with the strike's kind
    /// (`light` on release, `heavy` on the heavy key). The stance itself sends nothing, so the
    /// cost, cooldown and hit window start at the strike.
    pub(crate) fn report_stance_strike(&mut self, id: u32, hand: Hand, windows: u32, heavy: bool) {
        let hand = match hand {
            Hand::Main => "main",
            Hand::Off => "off",
        };
        let windows = windows.max(1);
        let kind = if heavy { "heavy" } else { "light" };
        self.outbox
            .push(format!("SKILL_START\t{id}\t{hand}\t{windows}\t{kind}"));
    }

    /// Queue weapon skill `id`'s follow-up (`SKILL_FOLLOW`), a second strike of `windows`
    /// striking windows pressed during the skill: the server opens a new set of its windows and
    /// answers `SKILL`.
    pub(crate) fn report_skill_follow(&mut self, id: u32, windows: u32) {
        let windows = windows.max(1);
        self.outbox.push(format!("SKILL_FOLLOW\t{id}\t{windows}"));
    }

    /// Queue that weapon skill `id` went on to another of its clips this frame (`SKILL_FOLLOW` with
    /// the clip's name: `follow`, `tap`, `tap2` or `end`), one of `windows` striking windows.
    pub(crate) fn report_skill_piece(&mut self, id: u32, windows: u32, piece: &str) {
        let windows = windows.max(1);
        self.outbox
            .push(format!("SKILL_FOLLOW\t{id}\t{windows}\t{piece}"));
    }

    /// Queue weapon skill `id`'s hit on `guids` (nearest first, `SKILL_HIT`), in place of the
    /// window's `HIT`, with the grip it was swung in. The server lands the skill and answers
    /// nothing.
    pub(crate) fn report_skill_hit(&mut self, id: u32, guids: &[u64], two_handing: bool) {
        if guids.is_empty() {
            return;
        }
        let list: Vec<String> = guids.iter().map(u64::to_string).collect();
        self.outbox.push(format!(
            "SKILL_HIT\t{id}\t{}\t{}",
            list.join(","),
            if two_handing { 2 } else { 1 }
        ));
    }

    pub(super) fn critical(&mut self, guid: u64, back: bool) {
        let suffix = if back { "\tback" } else { "" };
        self.outbox.push(format!("CRIT\t{guid}{suffix}"));
    }

    fn is_reset(&self) -> bool {
        !self.up
            && self.announced_at.is_none()
            && !self.sprint_sent
            && !self.crouch_sent
            && self.swing_sent.is_none()
            && self.outbox.is_empty()
            && self.strikes.is_empty()
            && self.shown.is_empty()
            && self.riposte.is_none()
            && self.broken.is_none()
            && self.remote_swings.is_empty()
            && self.striking.is_empty()
            && self.load.is_none()
            && self.eye.is_none()
            && self.sneak.is_none()
            && self.poise.is_none()
            && self.aura == AuraMods::default()
            && self.regen_seen.is_none()
            && self.bolts_due.is_empty()
    }
}

/// What a strike on us comes to, from where it lands and our state.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Defence {
    parrying: bool,
    dodging: bool,
    guarding: bool,
}

/// Where the dodge zone opens on a strike bar of `windup` seconds, as a fraction of it.
fn dodge_from(windup: f32) -> f32 {
    if windup > 0.0 {
        (1.0 - DODGE_LEAD_SECONDS / windup).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

/// Where the parry window opens on a strike bar of `windup` seconds, as a fraction of it: the
/// kit's i-frame row cut to [`PARRY_WINDOW_SHARE`], so its tick sits later than the dodge's.
fn parry_from(windup: f32) -> f32 {
    if windup > 0.0 {
        (1.0 - DODGE_LEAD_SECONDS * PARRY_WINDOW_SHARE / windup).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

/// How long a strike landed into the parry window, ms; `None` when it landed outside it.
fn parry_age(span: Option<(f32, f32)>, moment: f32) -> Option<i64> {
    span.filter(|(from, to)| *from <= moment && moment <= *to)
        .map(|(from, _)| ((moment - from).max(0.0) * 1000.0).round() as i64)
}

/// The latest i-frame span after this frame: extended while the i-frames run (a chained dodge
/// within the tolerance continues it), restarted by a new dodge, kept as it was otherwise.
fn track_iframes(span: Option<(f32, f32)>, active: bool, t: f32) -> Option<(f32, f32)> {
    match (active, span) {
        (false, span) => span,
        (true, Some((from, to))) if t - to <= DODGE_TOLERANCE_SECONDS => Some((from, t)),
        (true, _) => Some((t, t)),
    }
}

/// Whether the i-frames covered a strike landing at `moment`, within the tolerance either side.
fn dodged(span: Option<(f32, f32)>, moment: f32) -> bool {
    span.is_some_and(|(from, to)| {
        from - DODGE_TOLERANCE_SECONDS <= moment && moment <= to + DODGE_TOLERANCE_SECONDS
    })
}

fn verdict(in_reach: bool, in_cone: bool, defence: Defence) -> &'static str {
    if !in_reach || !in_cone {
        "miss"
    } else if defence.parrying {
        "parry"
    } else if defence.dodging {
        "dodge"
    } else if defence.guarding {
        "guard"
    } else {
        "hit"
    }
}

/// A creature projectile on us: a straight bolt that landed off our body missed; else the roll's
/// i-frames, then a raised guard facing its caster, else a hit. A projectile cannot be parried.
fn bolt_verdict(missed: bool, dodging: bool, guarding_it: bool) -> &'static str {
    if missed {
        "miss"
    } else if dodging {
        "dodge"
    } else if guarding_it {
        "guard"
    } else {
        "hit"
    }
}

/// The anim a relayed action plays on another player's body.
fn relayed_anim(kit: Option<&benilla_combat_core::Kit>, action: &str) -> u16 {
    let row = super::retarget::relayed_row(kit, action);
    if action == "Parry" || row.is_some_and(|row| row.name == "Parry") {
        return ANIM_PARRY_1H;
    }
    let dodge = match row {
        Some(row) => row.kind == ActionKind::Dodge,
        None => action.contains("Roll") || action.starts_with("Backstep"),
    };
    if dodge {
        ANIM_DODGE
    } else {
        ANIM_ATTACK_1H
    }
}

/// Pick only authored sequences before allowing the generic fallback.
fn strike_anim(mut has: impl FnMut(u16) -> bool) -> u16 {
    [17, 18, 19, 16]
        .into_iter()
        .find(|&id| has(id))
        .unwrap_or(ANIM_ATTACK_1H)
}

/// The bodies the link looks up by guid.
type Bodies<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static Guid,
        &'static ObjectStore,
        &'static GlobalTransform,
    ),
    Without<SelfPlayer>,
>;

/// Announce the mode, read the server, judge strikes, and send what is queued.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn drive_link(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    playback: Res<CombatPlaybackState>,
    mut souls: ResMut<SoulsState>,
    player: Res<Player>,
    ids: (
        Res<SelfGuid>,
        Option<Res<NameCache>>,
        Option<Res<NetCommands>>,
        Commands,
        ResMut<IncomingBolts>,
    ),
    bodies: Bodies,
    models: Query<&benilla_assets::ModelAnimations>,
    me: Query<Entity, With<SelfPlayer>>,
    mut link: ResMut<SoulsLink>,
    mut mute: ResMut<SwingMute>,
    mut play_seq: ResMut<PlaySeq>,
    mut actions: MessageWriter<ActionAnim>,
) {
    let (self_guid, names, net, mut commands, mut bolts) = ids;
    let on = souls_on(&view) && config.features.server && crate::wrath::selected_from_env();
    let t = time.elapsed_secs();
    // Whom the message goes to: ourselves, by name.
    let own_name = self_guid.0.and_then(|guid| {
        names
            .as_deref()?
            .resolve_player(guid, Ask::Read)
            .map(str::to_owned)
    });
    let send = |text: String| {
        let (Some(net), Some(name)) = (net.as_deref(), own_name.as_ref()) else {
            return;
        };
        let command = ClientCommand::Chat {
            kind: ChatKind::Whisper,
            target: Some(name.clone()),
            text: format!("{PREFIX}\t{text}"),
            language: Some(u32::MAX),
        };
        if net.0.send(command).is_err() {
            debug!("souls link: not connected; {text:?} dropped");
        }
    };

    if !on {
        // Hand the server back its creatures and our run speed once, then forget everything.
        if link.announced_at.is_some() {
            send("MODE\t0".to_owned());
            info!("souls link: mode off sent");
        }
        let _ = drain_inbox();
        if bolts.judging || !bolts.arrivals.is_empty() {
            bolts.stop();
        }
        if !link.is_reset() {
            *link = SoulsLink::default();
            // The equip load is forgotten with the link: the roll plays at its authored pace
            // until a server sends `LOAD` again.
            benilla_app::live::set_var(ROLL_SPEED, 1000_u32);
            super::riding::set_mount(0, 0);
        }
        let wanted: Vec<Entity> = Vec::new();
        if mute.0 != wanted {
            mute.0 = wanted;
        }
        return;
    }
    if own_name.is_none() {
        // Not in the world yet, or our name not cached: nothing can go out.
        let _ = drain_inbox();
        return;
    }

    // Announce, and keep announcing.
    let due = link
        .announced_at
        .is_none_or(|at| t - at >= KEEPALIVE_SECONDS);
    if due {
        if !link.up {
            send("HELLO".to_owned());
        }
        send("MODE\t1".to_owned());
        link.announced_at = Some(t);
    }
    // Whether the client draws the Ashes' own Elden Ring effects: while it does, the server casts
    // none of its stand-in spells for them ([`super::er_fx`]). With every announcement, and at
    // once when it changes (the effects finish loading just after the mode turns on).
    let er_fx = u8::from(benilla_app::live::var(super::er_fx::READY, false));
    if due || benilla_app::live::var(ER_FX_SENT, 2_u8) != er_fx {
        send(format!("ERFX\t{er_fx}"));
        benilla_app::live::set_var(ER_FX_SENT, er_fx);
    }

    let kit_now = current_kit(&kit, &profiles);
    // Read the server.
    for body in drain_inbox() {
        let Some(message) = parse(&body) else {
            debug!("souls link: unreadable {body:?}");
            continue;
        };
        match message {
            Inbound::Hello => {
                if !link.up {
                    info!("souls link: server script answered");
                }
                link.up = true;
            }
            Inbound::Mode(server_on) => {
                link.up = true;
                if !server_on {
                    // The server dropped us (a reload): announce again now.
                    link.announced_at = None;
                    super::riding::set_mount(0, 0);
                }
            }
            Inbound::Peer { player, sprint } => {
                if let Some((entity, ..)) = bodies.iter().find(|(_, guid, ..)| guid.0 == player) {
                    commands.entity(entity).insert(super::retarget::RemotePeer {
                        until: t + KEEPALIVE_SECONDS * 2.5,
                        sprint,
                    });
                }
            }
            Inbound::Strike {
                id,
                creature,
                windup_ms,
                reach,
                mine,
                kind,
            } => {
                if link.strikes.len() >= MAX_STRIKES {
                    link.strikes.remove(0);
                }
                let windup = windup_ms as f32 / 1000.0;
                if let Some((entity, ..)) = bodies.iter().find(|(_, guid, ..)| guid.0 == creature) {
                    let anim_id = strike_anim(|id| {
                        models
                            .get(entity)
                            .is_ok_and(|model| model.find(id).is_some())
                    });
                    actions.write(ActionAnim {
                        entity,
                        anim_id,
                        contact_in: Some(windup.max(0.001)),
                        seq: play_seq.next(),
                    });
                    let until = t + windup + STRIKE_FORGET_SECONDS;
                    match link.striking.iter_mut().find(|(e, _)| *e == entity) {
                        Some((_, at)) => *at = until,
                        None => link.striking.push((entity, until)),
                    }
                }
                link.strikes.push(Strike {
                    id,
                    creature,
                    deadline: t + windup,
                    windup,
                    reach,
                    kind,
                    // With the switch off we send no verdict; the server's area check decides.
                    mine: mine && config.features.enemy_strikes,
                    verdict: None,
                });
            }
            Inbound::Resolve { id, outcome } => {
                if let Some(at) = link.strikes.iter().position(|strike| strike.id == id) {
                    let strike = link.strikes.remove(at);
                    if strike.mine {
                        info!(
                            "souls: strike {id} from {:#x} resolved {outcome} (we said {:?})",
                            strike.creature, strike.verdict
                        );
                    }
                }
            }
            Inbound::Parried {
                creature,
                riposte_ms,
            } => {
                info!("souls: parried {creature:#x}; riposte open {riposte_ms} ms");
                link.riposte = Some((creature, t + riposte_ms as f32 / 1000.0));
            }
            Inbound::Broken {
                creature,
                riposte_ms,
            } => {
                if riposte_ms == 0 {
                    if link.broken.is_some_and(|(guid, _)| guid == creature) {
                        link.broken = None;
                    }
                } else {
                    link.broken = Some((creature, t + riposte_ms as f32 / 1000.0));
                }
            }
            Inbound::Poise {
                creature,
                current,
                max,
            } => {
                link.poise = Some(PoiseMeter {
                    creature,
                    current,
                    max,
                    at: t,
                });
            }
            Inbound::Swing {
                player: guid,
                action,
            } => {
                let Some((entity, ..)) = bodies.iter().find(|(_, g, ..)| g.0 == guid) else {
                    continue;
                };
                if let Some(row) = super::retarget::relayed_row(kit_now, &action) {
                    commands
                        .entity(entity)
                        .insert(super::retarget::RemoteAction {
                            source: row.source.clone(),
                            started: t,
                            duration: row.total.0 as f32
                                / 1000.0
                                / f32::from(kit_now.map_or(30, |kit| kit.frame_rate_hz).max(1)),
                        });
                } else {
                    commands
                        .entity(entity)
                        .remove::<super::retarget::RemoteAction>();
                }
                play_clip(
                    relayed_anim(kit_now, &action),
                    entity,
                    &mut play_seq,
                    &mut actions,
                );
                match link.remote_swings.iter_mut().find(|(e, _)| *e == entity) {
                    Some(entry) => entry.1 = t,
                    None => link.remote_swings.push((entity, t)),
                }
            }
            Inbound::Load(score) => {
                let changed = link.load != Some(score);
                link.load = Some(score);
                if changed {
                    info!(
                        "souls link: equip load {:?} (roll score {score}): {:?}",
                        equip_load(&link),
                        crate::combat_kit::roll_load(Some(score))
                    );
                }
            }
            Inbound::Eye(eye) => {
                if link.eye.map(|old| old.mode) != Some(eye.mode) {
                    info!("souls link: crouch stealth {:?}", eye.mode);
                }
                link.eye = Some(eye);
            }
            Inbound::Sneak(creature) => {
                link.sneak = Some((creature, t + SNEAK_FLASH_SECONDS));
            }
            Inbound::Aura { name, percent, ms } => {
                info!("souls link: alchemy {name} {percent}% for {ms} ms");
                link.aura.set(&name, percent, ms, t);
            }
            // S02-04: the server's stamina/attack window refused an action the client took:
            // flash the bar as a local refusal does, so the two authorities cannot disagree
            // silently.
            Inbound::Refused(reason) => {
                debug!("souls link: server refused {reason}");
                souls.refused_until = t + 0.4;
            }
            Inbound::PoiseBreak => {
                debug!("souls link: the server broke our poise");
                souls.poise = Some(0.0);
                souls.poise_reset_at = t + 2.0;
                souls.refused_until = t + 0.6;
            }
            // The weapon skill's start: its cooldown from the server's own; a refusal flashes the
            // chip, and the clip plays on with no hit reported (the server lands nothing).
            // The first reply after a follow-up answers it: an OK changes nothing, a NO spends
            // the skill's hits left and keeps its cooldown.
            Inbound::Skill { id, reply } if super::skill::take_follow_answer(id) => {
                if let SkillReply::No(reason) = reply {
                    info!("souls link: skill {id} follow-up refused ({reason})");
                    super::skill::refuse(t);
                    super::skill::spend(id);
                }
            }
            Inbound::Skill { id, reply } => match reply {
                SkillReply::Ok(cd_ms) => {
                    let total = cd_ms as f32 / 1000.0;
                    super::skill::set_cooldown(id, t + total, total);
                }
                SkillReply::No(reason) => {
                    info!("souls link: skill {id} refused ({reason})");
                    super::skill::refuse(t);
                    super::skill::spend(id);
                    super::bow_art::refuse(id);
                    // The press's own cooldown guess stands only when the server says it is on
                    // cooldown.
                    if reason != "cooldown" {
                        super::skill::clear_cooldown(id);
                    }
                }
            },
            Inbound::Bolts { steer, homing } => {
                info!(
                    "souls link: projectiles steer {steer} yd/s, {} homing spells",
                    homing.len()
                );
                bolts.steer = steer.max(0.0);
                bolts.homing = homing.into_iter().collect();
            }
        }
    }
    // Creature bolts at us are ours to judge while the link is up; the server holds their hits.
    let judging = link.up && config.features.enemy_projectiles;
    if bolts.judging != judging {
        bolts.judging = judging;
    }
    if !judging && !bolts.arrivals.is_empty() {
        bolts.arrivals.clear();
    }
    for arrival in std::mem::take(&mut bolts.arrivals) {
        if link.bolts_due.len() >= MAX_BOLTS {
            link.bolts_due.remove(0);
        }
        link.bolts_due.push((arrival, t));
    }
    if link.sneak.is_some_and(|(_, until)| t >= until) {
        link.sneak = None;
    }
    if link.broken.is_some_and(|(_, until)| t >= until) {
        link.broken = None;
    }
    if link.riposte.is_some_and(|(_, until)| t >= until) {
        link.riposte = None;
    }

    // Judge our strikes just after the end of their windup, and lay out the HUD's bars.
    let dodging_now = config.features.iframes && in_iframes(kit_now, &playback, &profiles);
    link.iframes_span = track_iframes(link.iframes_span, dodging_now, t);
    let iframes_span = link.iframes_span;
    let parrying_now =
        config.features.parry && kit_now.is_some_and(|kit| in_parry_window(kit, &playback));
    link.parry_span = track_iframes(link.parry_span, parrying_now, t);
    let parry_span = link.parry_span;
    let defence = Defence {
        parrying: false,
        dodging: false,
        guarding: config.features.guard && souls.guarding,
    };
    // What a creature bolt arriving now meets, for the flight's look: it passes through the roll
    // and is blocked by a raised guard, as the judge will most likely say a moment later.
    let shown_defence = if judging {
        BoltDefence {
            dodging: dodged(iframes_span, t),
            guard_yaw: defence.guarding.then(|| player.facing()),
        }
    } else {
        BoltDefence::default()
    };
    if benilla_app::live::var(BOLT_DEFENCE, BoltDefence::default()) != shown_defence {
        benilla_app::live::set_var(BOLT_DEFENCE, shown_defence);
    }
    let mut verdicts = Vec::new();
    let mut shown = Vec::new();
    link.strikes
        .retain(|strike| t < strike.deadline + STRIKE_FORGET_SECONDS);
    for strike in &mut link.strikes {
        let body = bodies.iter().find(|(_, g, ..)| g.0 == strike.creature);
        if let Some((unit, ..)) = body {
            if strike.verdict.is_none() {
                let left = (strike.deadline - t).max(0.0);
                let progress = if strike.windup > 0.0 {
                    1.0 - left / strike.windup
                } else {
                    1.0
                };
                shown.push(StrikeShown {
                    unit,
                    progress: progress.clamp(0.0, 1.0),
                    dodge_from: dodge_from(strike.windup),
                    parry_from: parry_from(strike.windup),
                    mine: strike.mine,
                    kind: strike.kind,
                });
            }
        }
        if !strike.mine || strike.verdict.is_some() || t < strike.deadline + DODGE_TOLERANCE_SECONDS
        {
            continue;
        }
        // A creature we cannot see is left to the server's area check.
        let Some((_, _, _, at)) = body else {
            strike.verdict = Some("unseen");
            continue;
        };
        let from = at.translation();
        let to_me = player.pos - from;
        let in_reach = Vec2::new(to_me.x, to_me.z).length()
            <= strike.kind.reach(strike.reach) + STRIKE_SLACK_YARDS;
        let facing = at.compute_transform().rotation.to_euler(EulerRot::YXZ).0;
        let in_cone = strike.kind.contains_angle(off_facing(facing, to_me));
        // `parry_span` is tracked through `in_parry_window`, which already cuts the kit row to
        // `PARRY_WINDOW_SHARE`; cutting it again here would halve it twice.
        let defence = Defence {
            parrying: dodged(parry_span, strike.deadline),
            dodging: dodged(iframes_span, strike.deadline),
            ..defence
        };
        let said = verdict(in_reach, in_cone, defence);
        // How long the strike sat inside the parry window: 0 at its start (the press landed just
        // before the blow). The server reads <= 120 ms as a perfect parry.
        let parry_age = parry_age(parry_span, strike.deadline);
        let around = |span: Option<(f32, f32)>| {
            span.map(|(from, to)| (from - strike.deadline, to - strike.deadline))
        };
        info!(
            "souls: strike {} judged {said}; last i-frames {:?} s, last parry {:?} s around its moment",
            strike.id,
            around(iframes_span),
            around(parry_span)
        );
        strike.verdict = Some(said);
        if said == "parry" {
            verdicts.push(format!(
                "VERDICT\t{}\tparry\t{}",
                strike.id,
                parry_age.unwrap_or(-1)
            ));
        } else {
            verdicts.push(format!("VERDICT\t{}\t{said}", strike.id));
        }
    }
    // Judge the creature bolts that reached us, the tolerance after their moment.
    let mut due = Vec::new();
    link.bolts_due.retain(|&(arrival, at)| {
        let ready = t >= at + DODGE_TOLERANCE_SECONDS;
        if ready {
            due.push((arrival, at));
        }
        !ready
    });
    for (arrival, at) in due {
        // A caster we cannot see is guarded against as if in front: the bolt came from somewhere
        // the guard was facing more often than not.
        let in_front = bodies
            .iter()
            .find(|(_, g, ..)| g.0 == arrival.caster)
            .is_none_or(|(.., body)| {
                off_facing(player.facing(), body.translation() - player.pos).abs()
                    <= BOLT_GUARD_HALF_ANGLE
            });
        let said = bolt_verdict(
            arrival.straight && !arrival.near,
            dodged(iframes_span, at),
            defence.guarding && in_front,
        );
        info!(
            "souls: bolt {} from {:#x} judged {said} ({})",
            arrival.spell_id,
            arrival.caster,
            if arrival.straight {
                "straight"
            } else {
                "homing"
            }
        );
        verdicts.push(format!(
            "BOLT\t{}\t{}\t{said}",
            arrival.caster, arrival.spell_id
        ));
        // The server deals a hit or a guard as a melee swing: the swing handler takes it as
        // this bolt's hit, not a blow (`bolts::take_bolt_landing`).
        if matches!(said, "hit" | "guard") {
            benilla_app::souls::bolts::expect_bolt_landing(arrival.caster, t);
        }
    }
    benilla_app::souls::bolts::expire_bolt_landings(t);
    link.shown = shown;
    link.outbox.extend(verdicts);

    // Our own action's start, for the other Souls players to see.
    let running = kit_now.and_then(|kit| running_action(kit, &playback));
    let instance = running.map(|(instance, ..)| instance);
    if instance != link.swing_sent {
        if let Some((_, action, _)) = running {
            link.outbox.push(format!("SWING\t{}", action.name));
        }
        link.swing_sent = instance;
    }
    // The sprint.
    let sprint = souls.sprinting && config.features.sprint;
    if sprint != link.sprint_sent {
        link.outbox.push(format!("SPRINT\t{}", u8::from(sprint)));
        link.sprint_sent = sprint;
    }
    // The crouch: slower, and the crouch pose for other players.
    let crouch = souls.crouched && config.features.crouch;
    if crouch != link.crouch_sent {
        link.outbox.push(format!("CROUCH\t{}", u8::from(crouch)));
        link.crouch_sent = crouch;
    }

    for text in std::mem::take(&mut link.outbox) {
        send(text);
    }

    // The swing mute: ours while the server deals our damage (without it the fallback's stock
    // melee is the swing we see), and the remote bodies still playing a relayed action.
    link.remote_swings
        .retain(|(_, at)| t - *at < REMOTE_MUTE_SECONDS);
    let mut wanted: Vec<Entity> = if link.reporting() {
        me.iter().collect()
    } else {
        Vec::new()
    };
    wanted.extend(link.remote_swings.iter().map(|(entity, _)| *entity));
    link.striking.retain(|(_, until)| t < *until);
    wanted.extend(link.striking.iter().map(|(entity, _)| *entity));
    if mute.0 != wanted {
        mute.0 = wanted;
    }
}

/// How far, as a share of the bar, the prediction may sit above the server's pool before it is
/// pulled down to it, and for how long, seconds (a roll the server has not counted yet is a
/// short gap).
const FOLLOW_GAP: f32 = 0.15;
const FOLLOW_AFTER_SECONDS: f32 = 0.6;
/// The live-store name of when the prediction first rose past [`FOLLOW_GAP`] over the server's
/// pool (`Option<f32>`, app seconds).
const FOLLOW_STRAYED_AT: &str = "souls.stamina.strayed_at";

/// Whether a prediction at `have` (a share of its bar) stands far enough above the server's
/// `want` to be pulled down. Only down: the server charges rolls and reported hits, but the
/// sprint, a guarded blow and each swing's own cost are the client's alone, so a prediction
/// below the server's is the client's honest count, and lifting it would hand out stamina (an
/// endless sprint).
fn pulled_down(have: f32, want: f32) -> bool {
    have - want >= FOLLOW_GAP
}

/// The predicted stamina follows the server's (S02-04's `RWROW souls` row) down: the server
/// refuses a roll or a hit its own pool cannot pay, and its pool also counts the Stamina-curve
/// max and the equip load's regen, which the kit's bar does not. The two count in different
/// points, so the shares are compared; idle, not sprinting and above the server's share by
/// [`FOLLOW_GAP`] for [`FOLLOW_AFTER_SECONDS`], the prediction takes the server's share.
/// `[live]` `stamina_follows_server` (on) turns it off.
#[allow(clippy::too_many_arguments)]
pub(super) fn follow_server_stamina(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    self_guid: Res<SelfGuid>,
    profiles: Res<CombatProfiles>,
    souls: Res<SoulsState>,
    mut playback: ResMut<CombatPlaybackState>,
    mut link: ResMut<SoulsLink>,
) {
    let t = time.elapsed_secs();
    let server = self_guid
        .0
        .and_then(crate::rw_souls::get)
        .filter(|souls| souls.max_stamina > 0);
    let max = profiles.stamina.map_or(0, |stamina| stamina.max);
    let follows = souls_on(&view) && config.live_flag("stamina_follows_server", true);
    let (Some(server), Some(engine), true, true) =
        (server, playback.engine.as_mut(), max > 0, follows)
    else {
        benilla_app::live::set_var(FOLLOW_STRAYED_AT, None::<f32>);
        return;
    };
    let want = (server.stamina as f32 / server.max_stamina as f32).clamp(0.0, 1.0);
    let have = engine.stamina() as f32 / max as f32;
    if !pulled_down(have, want) || engine.active().is_some() || souls.sprinting {
        benilla_app::live::set_var(FOLLOW_STRAYED_AT, None::<f32>);
        return;
    }
    let strayed_at = benilla_app::live::var(FOLLOW_STRAYED_AT, None::<f32>).unwrap_or(t);
    benilla_app::live::set_var(FOLLOW_STRAYED_AT, Some(strayed_at));
    if t - strayed_at < FOLLOW_AFTER_SECONDS {
        return;
    }
    let target = (want * max as f32).round() as u32;
    engine.take_stamina(engine.stamina().saturating_sub(target));
    // Not a regeneration: the regen top-up must not count it.
    link.regen_seen = Some(engine.stamina());
    benilla_app::live::set_var(FOLLOW_STRAYED_AT, None::<f32>);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strike_animation_uses_the_first_authored_attack() {
        let preference = [17, 18, 19, 16];
        for start in 0..preference.len() {
            assert_eq!(
                strike_anim(|id| preference[start..].contains(&id)),
                preference[start]
            );
        }
        assert_eq!(strike_anim(|_| false), ANIM_ATTACK_1H);
    }

    #[test]
    fn projectile_tuning_parses_with_or_without_a_homing_list() {
        assert_eq!(
            parse("BOLTS\t1.5\t116,133"),
            Some(Inbound::Bolts {
                steer: 1.5,
                homing: vec![116, 133]
            })
        );
        assert_eq!(
            parse("BOLTS\t2"),
            Some(Inbound::Bolts {
                steer: 2.0,
                homing: Vec::new()
            })
        );
        assert_eq!(parse("BOLTS"), None);
    }

    #[test]
    fn a_bolt_is_missed_then_dodged_then_guarded_else_hit() {
        assert_eq!(bolt_verdict(true, true, true), "miss");
        assert_eq!(bolt_verdict(false, true, true), "dodge");
        assert_eq!(bolt_verdict(false, false, true), "guard");
        assert_eq!(bolt_verdict(false, false, false), "hit");
    }

    #[test]
    fn server_messages_parse() {
        assert_eq!(parse("HELLO\t1"), Some(Inbound::Hello));
        assert_eq!(parse("MODE\t0"), Some(Inbound::Mode(false)));
        assert_eq!(
            parse("PEER\t42\t1"),
            Some(Inbound::Peer {
                player: 42,
                sprint: true
            })
        );
        assert_eq!(
            parse("STRIKE\t7\t17370386514018042881\t800\t5.33\t1"),
            Some(Inbound::Strike {
                id: 7,
                creature: 17_370_386_514_018_042_881,
                windup_ms: 800,
                reach: 5.33,
                mine: true,
                kind: StrikeKind::Legacy,
            })
        );
        assert_eq!(
            parse("PARRIED\t42\t3000"),
            Some(Inbound::Parried {
                creature: 42,
                riposte_ms: 3000
            })
        );
        assert_eq!(
            parse("BROKEN\t42\t3000"),
            Some(Inbound::Broken {
                creature: 42,
                riposte_ms: 3000
            })
        );
        assert_eq!(
            parse("POISE\t42\t7\t30"),
            Some(Inbound::Poise {
                creature: 42,
                current: 7,
                max: 30
            })
        );
        assert_eq!(
            parse("EYE\t1\t35\t42"),
            Some(Inbound::Eye(Eye {
                mode: EyeMode::Hidden,
                suspicion: 35,
                creature: 42
            }))
        );
        assert_eq!(parse("SNEAK\t42"), Some(Inbound::Sneak(42)));
        assert_eq!(
            parse("AURA\tregen\t145\t30000"),
            Some(Inbound::Aura {
                name: "regen".to_owned(),
                percent: 145,
                ms: 30_000
            })
        );
        assert_eq!(parse("EYE\t3\t35\t42"), None);
        assert_eq!(parse("STRIKE\t7\tnot-a-guid\t800\t5\t1"), None);
        assert_eq!(parse("WHAT\t1"), None);
    }

    /// The strike bar's dodge zone is the windup's last [`DODGE_LEAD_SECONDS`], the whole bar
    /// for a windup shorter than that.
    #[test]
    fn the_dodge_zone_is_the_windups_last_lead() {
        assert!((dodge_from(1.8) - 0.75).abs() < 1e-6);
        assert_eq!(dodge_from(0.3), 0.0);
        assert_eq!(dodge_from(0.0), 0.0);
    }

    /// A roll's i-frames count for a strike landing inside them or within the tolerance either
    /// side, even though the strike is judged after they ended; a strike well outside is a hit.
    #[test]
    fn a_roll_dodges_a_strike_its_iframes_covered() {
        let frame = 1.0 / 60.0;
        let mut span = None;
        // A 13-frame (30 fps) window from t = 1.0, then frames without i-frames.
        let mut t = 1.0;
        while t < 1.0 + 13.0 / 30.0 {
            span = track_iframes(span, true, t);
            t += frame;
        }
        for _ in 0..30 {
            span = track_iframes(span, false, t);
            t += frame;
        }
        let (from, to) = span.expect("the span is kept after the i-frames");
        assert!((from - 1.0).abs() < 1e-4 && to > 1.4 && to < 1.44);
        assert!(dodged(span, 1.2), "inside");
        assert!(dodged(span, 0.95), "pressed just late");
        assert!(dodged(span, 1.5), "just after they ended");
        assert!(!dodged(span, 0.8), "pressed far too late");
        assert!(!dodged(span, 1.7), "rolled far too early");
        assert!(!dodged(None, 1.0), "no roll");
        // The next roll starts a new span.
        assert_eq!(track_iframes(span, true, 3.0), Some((3.0, 3.0)));
    }

    #[test]
    fn verdict_order() {
        let none = Defence {
            parrying: false,
            dodging: false,
            guarding: false,
        };
        let all = Defence {
            parrying: true,
            dodging: true,
            guarding: true,
        };
        assert_eq!(verdict(false, true, all), "miss");
        assert_eq!(verdict(true, false, all), "miss");
        assert_eq!(verdict(true, true, all), "parry");
        assert_eq!(
            verdict(
                true,
                true,
                Defence {
                    parrying: false,
                    ..all
                }
            ),
            "dodge"
        );
        assert_eq!(
            verdict(
                true,
                true,
                Defence {
                    guarding: true,
                    ..none
                }
            ),
            "guard"
        );
        assert_eq!(verdict(true, true, none), "hit");
    }

    #[test]
    fn strike_shapes_parse_and_judge_their_own_geometry() {
        for (name, kind) in [
            ("sweep", StrikeKind::Sweep),
            ("thrust", StrikeKind::Thrust),
            ("slam", StrikeKind::Slam),
        ] {
            assert!(matches!(
                parse(&format!("STRIKE\t7\t42\t1200\t5\t1\t{name}")),
                Some(Inbound::Strike { kind: parsed, .. }) if parsed == kind
            ));
        }
        assert!(StrikeKind::Sweep.contains_angle(80f32.to_radians()));
        assert!(!StrikeKind::Sweep.contains_angle(100f32.to_radians()));
        assert_eq!(StrikeKind::Thrust.reach(5.0), 6.0);
        assert!(!StrikeKind::Thrust.contains_angle(30f32.to_radians()));
        assert!(StrikeKind::Slam.contains_angle(std::f32::consts::PI));
        assert_eq!(StrikeKind::Slam.reach(5.0), 5.0);
        assert_eq!(StrikeKind::parse(Some("future")), StrikeKind::Legacy);
    }

    #[test]
    fn hits_report_percent_and_guids() {
        let mut link = SoulsLink::default();
        link.report_hit(1_250, &[42, 7], false, Hand::Main);
        link.report_hit(1_000, &[], true, Hand::Main);
        link.report_hit(900, &[5], true, Hand::Main);
        link.report_hit(800, &[9], false, Hand::Off);
        assert_eq!(
            link.outbox,
            vec![
                "HIT\t125\t42,7\t1".to_owned(),
                "HIT\t90\t5\t2".to_owned(),
                "HIT\t80\t9\t1\toff".to_owned()
            ]
        );
    }

    #[test]
    fn a_skill_reports_its_start_and_its_hit() {
        let mut link = SoulsLink::default();
        link.report_skill_start(6, Hand::Main, 1);
        link.report_skill_start(6, Hand::Off, 3);
        link.report_skill_start(6, Hand::Main, 0);
        link.report_skill_hit(6, &[42, 7], true);
        link.report_skill_hit(6, &[], false);
        link.report_skill_hit(6, &[5], false);
        link.report_skill_follow(6, 2);
        link.report_skill_follow(6, 0);
        link.report_stance_strike(6, Hand::Main, 2, false);
        link.report_stance_strike(6, Hand::Off, 1, true);
        assert_eq!(
            link.outbox,
            vec![
                "SKILL_START\t6\tmain\t1".to_owned(),
                "SKILL_START\t6\toff\t3".to_owned(),
                "SKILL_START\t6\tmain\t1".to_owned(),
                "SKILL_HIT\t6\t42,7\t2".to_owned(),
                "SKILL_HIT\t6\t5\t1".to_owned(),
                "SKILL_FOLLOW\t6\t2".to_owned(),
                "SKILL_FOLLOW\t6\t1".to_owned(),
                "SKILL_START\t6\tmain\t2\tlight".to_owned(),
                "SKILL_START\t6\toff\t1\theavy".to_owned(),
            ]
        );
    }

    /// The prediction is pulled down to the server's pool, never lifted to it.
    #[test]
    fn the_prediction_is_only_pulled_down_to_the_server() {
        assert!(
            pulled_down(0.8, 0.5),
            "above the server's share by more than the gap"
        );
        assert!(!pulled_down(0.6, 0.5), "within the gap");
        assert!(
            !pulled_down(0.2, 0.9),
            "below the server's (a sprint, a guard): never lifted"
        );
    }

    /// `LOAD <score> <percent> <tier>` keeps the score for the roll and records the equip load;
    /// an older server's bare score still gives a tier, from its band.
    #[test]
    fn the_equip_load_line_carries_its_tier_and_percent() {
        let link = SoulsLink {
            load: Some(40),
            ..Default::default()
        };
        assert_eq!(parse("LOAD\t40\t103\toverloaded"), Some(Inbound::Load(40)));
        assert_eq!(equip_load(&link), Some((LoadTier::Overloaded, Some(103))));
        assert!(overloaded(&link));
        assert_eq!(benilla_app::live::var(ROLL_SPEED, 0_u32), 1000);
        assert_eq!(parse("LOAD\t30\t80\theavy"), Some(Inbound::Load(30)));
        assert_eq!(benilla_app::live::var(ROLL_SPEED, 0_u32), 800);
        assert_eq!(parse("LOAD\t11"), Some(Inbound::Load(11)));
        let link = SoulsLink {
            load: Some(11),
            ..Default::default()
        };
        assert_eq!(equip_load(&link), Some((LoadTier::Medium, None)));
        assert!(!overloaded(&link));
        assert_eq!(equip_load(&SoulsLink::default()), None, "no LOAD yet");
        assert_eq!(LoadTier::of_score(6), LoadTier::Light);
        assert_eq!(LoadTier::of_score(27), LoadTier::Heavy);
    }

    #[test]
    fn a_skill_reply_parses() {
        assert_eq!(
            parse("SKILL\t6\tOK\t12000"),
            Some(Inbound::Skill {
                id: 6,
                reply: SkillReply::Ok(12_000)
            })
        );
        assert_eq!(
            parse("SKILL\t6\tNO\tmana"),
            Some(Inbound::Skill {
                id: 6,
                reply: SkillReply::No("mana".to_owned())
            })
        );
        assert_eq!(parse("SKILL\t6\tMAYBE\t1"), None);
        assert_eq!(parse("SKILL\t6\tOK"), None, "an OK carries its cooldown");
    }

    #[test]
    fn dual_wielding_gives_the_left_chain_and_every_other_paired_hit_to_the_off_hand() {
        assert_eq!(swing_hand("LeftLight2", 0, true), Hand::Off);
        assert_eq!(
            swing_hand("LeftLight2", 0, false),
            Hand::Main,
            "no off weapon"
        );
        assert_eq!(swing_hand("Light1", 1, true), Hand::Main);
        assert_eq!(swing_hand("PairedLight1", 0, true), Hand::Main);
        assert_eq!(swing_hand("PairedLight1", 1, true), Hand::Off);
        assert_eq!(swing_hand("PairedJump", 1, false), Hand::Main);
    }

    /// A steady run reads as its ground speed within a few frames; height, a teleport and a
    /// frame with no time read as nothing new.
    #[test]
    fn the_lead_velocity_follows_a_run_on_the_ground() {
        let dt = 1.0 / 60.0;
        let step = Vec3::new(7.0 * dt, 0.4, 0.0); // 7 yd/s east, and rising (a jump)
        let mut velocity = Vec3::ZERO;
        for _ in 0..60 {
            velocity = lead_velocity(velocity, step, dt);
        }
        assert!(
            (velocity.x - 7.0).abs() < 0.05,
            "settles on the run: {velocity}"
        );
        assert_eq!(velocity.y, 0.0, "height is left out");
        let first = lead_velocity(Vec3::ZERO, step, dt);
        assert!(
            first.x > 0.0 && first.x < 1.5,
            "one frame is only a start: {first}"
        );
        assert_eq!(
            lead_velocity(velocity, Vec3::new(50.0, 0.0, 0.0), dt),
            Vec3::ZERO
        );
        assert_eq!(
            lead_velocity(velocity, step, 0.0),
            velocity,
            "no time passed"
        );
    }

    /// A parry's window is the kit's i-frame row cut to 65 %, so its tick sits later than the
    /// dodge's; a strike's age is read from the window's own start.
    #[test]
    fn the_parry_window_is_short_and_its_age_is_read_from_its_start() {
        assert!((parry_from(2.0) - 0.853_75).abs() < 1e-4, "parry_from(2.0)");
        assert!(
            parry_from(2.0) > dodge_from(2.0),
            "the parry tick sits later than the dodge tick"
        );
        assert_eq!(parry_age(Some((10.0, 10.65)), 10.0), Some(0));
        assert_eq!(parry_age(Some((10.0, 10.65)), 10.12), Some(120));
        assert_eq!(
            parry_age(Some((10.0, 10.65)), 10.7),
            None,
            "outside the window"
        );
        assert_eq!(parry_age(None, 10.0), None);
    }
}
