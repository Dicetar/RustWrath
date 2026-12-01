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
//!   `HIT <motion value %> <guid,...> <hands>` (nearest first; hands 2 when a one-handed weapon
//!   is held in both) instead of starting stock melee; the server applies the cleave and the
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
//! - **Stance.** The server counts each creature's stance down with our hits; at zero it sends
//!   `BROKEN`: the creature staggers (its stun stance) and the same riposte window opens.
//! - **Crouch stealth.** Crouched out of combat, the server hides us and works each creature's
//!   suspicion; `EYE <mode> <suspicion> <guid>` feeds the HUD's eye meter ([`SoulsLink::eye`]) and
//!   `SNEAK <guid>` flashes it for a sneak attack ([`SoulsLink::sneak`]).
//!
//! - **Adaptations.** Repeated defensive habits trigger creature adaptations
//!   (`ADAPT <guid> <variant>`), surfaced as an overhead countdown bar ([`SoulsLink::adapt`]), a
//!   floating callout, and (for `guard_break`) an unparryable strike-bar warning on the next blow.
//!
//! Everything resets the frame the mode or the switch is off.

use bevy::prelude::*;

use super::input::{in_iframes, in_parry_window, PARRY_WINDOW_SHARE};
use super::targets::off_facing;
use super::{current_kit, running_action, souls_on, Instance, SoulsConfig, SoulsState};
use crate::camera_shake::CameraShakes;
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::{play_clip, CombatPlaybackState};
use crate::combat_profiles::CombatProfiles;
use crate::combat_text::{CombatTextSpawn, TextBody};
use crate::creature_anim::{ActionAnim, PlaySeq};
use crate::names::NameCache;
use crate::net::{ChatKind, ClientCommand, Guid, NetCommands, ObjectStore, SelfGuid, SelfPlayer};
use crate::player::Player;
use crate::query_cache::Ask;
use benilla_app::souls::server::{drain_inbox, PREFIX};
pub(crate) use benilla_app::souls::SwingMute;
use benilla_combat_core::ActionKind;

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
/// `AnimationData` stand-ins for a relayed action on another player's body.
const ANIM_ATTACK_1H: u16 = 17;
const ANIM_PARRY_1H: u16 = 21;
const ANIM_DODGE: u16 = 30;
/// Camera impact shake durations (seconds) for server-confirmed combat breaks.
const PARRY_SHAKE_SECONDS: f32 = 0.08;
const BROKEN_SHAKE_SECONDS: f32 = 0.12;
/// `combat_text` crit-pop category: pops large, settles, fades cleanly.
const TEXT_POP: u8 = 2;
const TEXT_PARRY_ARGB: u32 = 0xFFFF_D240;
const TEXT_BROKEN_ARGB: u32 = 0xFFFF_E050;
const TEXT_SNEAK_ARGB: u32 = 0xFFE8_F4FF;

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
    /// A creature adapted to our combat pattern (`ADAPT <guid> <variant>`).
    Adapt {
        creature: u64,
        variant: Adaptation,
    },
}

/// All creature adaptations sent by `integrations/ale/rustwrath_souls.lua`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Adaptation {
    Feint,
    Flurry,
    Enrage,
    GuardBreak,
    PoiseGuard,
    Swift,
    Heavy,
    Ward,
    Lunge,
    Mend,
}

impl Adaptation {
    fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "feint" => Self::Feint,
            "flurry" => Self::Flurry,
            "enrage" => Self::Enrage,
            "guard_break" => Self::GuardBreak,
            "poise_guard" => Self::PoiseGuard,
            "swift" => Self::Swift,
            "heavy" => Self::Heavy,
            "ward" => Self::Ward,
            "lunge" => Self::Lunge,
            "mend" => Self::Mend,
            _ => return None,
        })
    }

    pub(crate) fn label(self) -> &'static str {
        match self {
            Self::Feint => "FEINT",
            Self::Flurry => "FLURRY",
            Self::Enrage => "ENRAGE",
            Self::GuardBreak => "UNPARRYABLE",
            Self::PoiseGuard => "IRON POISE",
            Self::Swift => "SWIFT",
            Self::Heavy => "HEAVY SLAM",
            Self::Ward => "WARDED",
            Self::Lunge => "LUNGE",
            Self::Mend => "MEND",
        }
    }

    /// How long the overhead adaptation countdown bar stays visible, seconds.
    pub(crate) fn duration_secs(self) -> f32 {
        match self {
            Self::Enrage | Self::PoiseGuard | Self::Swift | Self::Ward => 6.0,
            Self::Flurry | Self::Heavy | Self::Lunge => 5.0,
            Self::Feint | Self::GuardBreak => 4.0,
            Self::Mend => 2.5,
        }
    }

    pub(crate) fn color(self) -> Color {
        match self {
            Self::Feint => Color::srgb(0.95, 0.72, 0.2),
            Self::Flurry => Color::srgb(1.0, 0.55, 0.15),
            Self::Enrage => Color::srgb(0.95, 0.2, 0.15),
            Self::GuardBreak => Color::srgb(1.0, 0.12, 0.12),
            Self::PoiseGuard => Color::srgb(0.35, 0.72, 1.0),
            Self::Swift => Color::srgb(0.2, 0.9, 0.85),
            Self::Heavy => Color::srgb(0.85, 0.25, 0.95),
            Self::Ward => Color::srgb(0.6, 0.45, 0.95),
            Self::Lunge => Color::srgb(0.25, 0.65, 1.0),
            Self::Mend => Color::srgb(0.25, 0.9, 0.4),
        }
    }

    pub(crate) fn argb(self) -> u32 {
        match self {
            Self::Feint => 0xFFFF_B833,
            Self::Flurry => 0xFFFF_8C26,
            Self::Enrage => 0xFFFF_3326,
            Self::GuardBreak => 0xFFFF_2020,
            Self::PoiseGuard => 0xFF59_B8FF,
            Self::Swift => 0xFF33_E6D9,
            Self::Heavy => 0xFFD9_40F2,
            Self::Ward => 0xFF99_73F2,
            Self::Lunge => 0xFF40_A6FF,
            Self::Mend => 0xFF40_E666,
        }
    }
}

/// An active creature adaptation shown on the HUD.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct AdaptNotice {
    pub(crate) creature: u64,
    pub(crate) variant: Adaptation,
    pub(crate) started: f32,
    pub(crate) until: f32,
}

impl AdaptNotice {
    pub(crate) fn remaining_ratio(self, t: f32) -> f32 {
        let span = self.until - self.started;
        if span <= 0.0 {
            0.0
        } else {
            ((self.until - t) / span).clamp(0.0, 1.0)
        }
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
        "LOAD" => Inbound::Load(next()?.parse::<u32>().ok()?.min(255) as u8),
        "EYE" => Inbound::Eye(Eye::parse(next()?, next()?, next()?)?),
        "SNEAK" => Inbound::Sneak(next()?.parse().ok()?),
        "POISE" => Inbound::Poise {
            creature: next()?.parse().ok()?,
            current: next()?.parse().ok()?,
            max: next()?.parse().ok()?,
        },
        "ADAPT" => Inbound::Adapt {
            creature: next()?.parse().ok()?,
            variant: Adaptation::parse(next()?)?,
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
    /// Armed by an enemy `guard_break` adaptation: parry degrades into a heavy chip guard.
    unparryable: bool,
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
    /// True when the strike carries `guard_break` and cannot be parried cleanly.
    pub(crate) unparryable: bool,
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
    riposte_span: f32,
    pub(super) broken: Option<(u64, f32)>,
    broken_span: f32,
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
    /// The most recent active creature adaptation, for the overhead HUD bar.
    pub(crate) adapt: Option<AdaptNotice>,
    /// Creature whose next strike carries `guard_break` (consumed on its next `STRIKE`).
    armed_guard_break: Option<u64>,
}

impl SoulsLink {
    /// Whether hits go to the server instead of the stock melee fallback.
    pub(crate) fn reporting(&self) -> bool {
        self.up && self.announced_at.is_some()
    }

    /// Active stance-break or parry riposte opening `(creature_guid, remaining_ratio)` for the HUD.
    pub(crate) fn opening(&self, t: f32) -> Option<(u64, f32)> {
        if let Some((guid, until)) = self.broken {
            if t < until {
                let ratio = if self.broken_span > 0.0 {
                    ((until - t) / self.broken_span).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                return Some((guid, ratio));
            }
        }
        if let Some((guid, until)) = self.riposte {
            if t < until {
                let ratio = if self.riposte_span > 0.0 {
                    ((until - t) / self.riposte_span).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                return Some((guid, ratio));
            }
        }
        None
    }

    /// Queue a hit window's struck units (nearest first) at `motion_value` thousandths, with the
    /// grip it was swung in ([`PlayerKit::two_handing`]).
    pub(crate) fn report_hit(&mut self, motion_value: i32, guids: &[u64], two_handing: bool) {
        if guids.is_empty() {
            return;
        }
        let list: Vec<String> = guids.iter().map(u64::to_string).collect();
        self.outbox.push(format!(
            "HIT\t{}\t{}\t{}",
            (motion_value.max(0) + 5) / 10,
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
            && self.adapt.is_none()
            && self.armed_guard_break.is_none()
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

fn float_callout(
    enabled: bool,
    bodies: &Bodies,
    combat_text: &mut MessageWriter<CombatTextSpawn>,
    creature: u64,
    label: &str,
    color: u32,
) {
    if !enabled {
        return;
    }
    if let Some((entity, ..)) = bodies.iter().find(|(_, guid, ..)| guid.0 == creature) {
        combat_text.write(CombatTextSpawn {
            anchor: entity,
            text: TextBody::Literal(label.to_owned()),
            category: TEXT_POP,
            color: Some(color),
        });
    }
}

/// Announce the mode, read the server, judge strikes, and send what is queued.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn drive_link(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    playback: Res<CombatPlaybackState>,
    souls: Res<SoulsState>,
    player: Res<Player>,
    ids: (
        Res<SelfGuid>,
        Option<Res<NameCache>>,
        Option<Res<NetCommands>>,
        Commands,
    ),
    bodies: Bodies,
    models: Query<&benilla_assets::ModelAnimations>,
    me: Query<Entity, With<SelfPlayer>>,
    mut link: ResMut<SoulsLink>,
    mut mute: ResMut<SwingMute>,
    out: (
        ResMut<PlaySeq>,
        MessageWriter<ActionAnim>,
        ResMut<CameraShakes>,
        MessageWriter<CombatTextSpawn>,
    ),
) {
    let (self_guid, names, net, mut commands) = ids;
    let (mut play_seq, mut actions, mut shakes, mut combat_text) = out;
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
        if !link.is_reset() {
            *link = SoulsLink::default();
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
                let unparryable = link.armed_guard_break == Some(creature);
                if unparryable {
                    link.armed_guard_break = None;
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
                    unparryable,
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
                let span = riposte_ms as f32 / 1000.0;
                link.riposte = Some((creature, t + span));
                link.riposte_span = span;
                shakes.add_impact(player.pos, t, PARRY_SHAKE_SECONDS);
                float_callout(
                    config.features.hud,
                    &bodies,
                    &mut combat_text,
                    creature,
                    "PARRIED",
                    TEXT_PARRY_ARGB,
                );
            }
            Inbound::Broken {
                creature,
                riposte_ms,
            } => {
                if riposte_ms == 0 {
                    if link.broken.is_some_and(|(guid, _)| guid == creature) {
                        link.broken = None;
                        link.broken_span = 0.0;
                    }
                } else {
                    let span = riposte_ms as f32 / 1000.0;
                    link.broken = Some((creature, t + span));
                    link.broken_span = span;
                    shakes.add_impact(player.pos, t, BROKEN_SHAKE_SECONDS);
                    float_callout(
                        config.features.hud,
                        &bodies,
                        &mut combat_text,
                        creature,
                        "STANCE BROKEN",
                        TEXT_BROKEN_ARGB,
                    );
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
            Inbound::Adapt { creature, variant } => {
                info!("souls: creature {creature:#x} adapted: {variant:?}");
                link.adapt = Some(AdaptNotice {
                    creature,
                    variant,
                    started: t,
                    until: t + variant.duration_secs(),
                });
                if variant == Adaptation::GuardBreak {
                    link.armed_guard_break = Some(creature);
                } else if link.armed_guard_break == Some(creature) {
                    link.armed_guard_break = None;
                }
                float_callout(
                    config.features.hud,
                    &bodies,
                    &mut combat_text,
                    creature,
                    variant.label(),
                    variant.argb(),
                );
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
                if link.load != Some(score) {
                    info!(
                        "souls link: equipment load {score}: {:?}",
                        crate::combat_kit::roll_load(Some(score))
                    );
                }
                link.load = Some(score);
            }
            Inbound::Eye(eye) => {
                if link.eye.map(|old| old.mode) != Some(eye.mode) {
                    info!("souls link: crouch stealth {:?}", eye.mode);
                }
                link.eye = Some(eye);
            }
            Inbound::Sneak(creature) => {
                link.sneak = Some((creature, t + SNEAK_FLASH_SECONDS));
                float_callout(
                    config.features.hud,
                    &bodies,
                    &mut combat_text,
                    creature,
                    "SNEAK ATTACK",
                    TEXT_SNEAK_ARGB,
                );
            }
        }
    }
    if link.sneak.is_some_and(|(_, until)| t >= until) {
        link.sneak = None;
    }
    if link.broken.is_some_and(|(_, until)| t >= until) {
        link.broken = None;
        link.broken_span = 0.0;
    }
    if link.riposte.is_some_and(|(_, until)| t >= until) {
        link.riposte = None;
        link.riposte_span = 0.0;
    }
    if let Some(adapt) = link.adapt.filter(|adapt| t >= adapt.until) {
        link.adapt = None;
        if link.armed_guard_break == Some(adapt.creature) {
            link.armed_guard_break = None;
        }
    }

    // Judge our strikes just after the end of their windup, and lay out the HUD's bars.
    let dodging_now = config.features.iframes && in_iframes(&playback, &profiles);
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
                    unparryable: strike.unparryable,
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
        link.report_hit(1_250, &[42, 7], false);
        link.report_hit(1_000, &[], true);
        link.report_hit(900, &[5], true);
        assert_eq!(
            link.outbox,
            vec!["HIT\t125\t42,7\t1".to_owned(), "HIT\t90\t5\t2".to_owned()]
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

    #[test]
    fn adapt_messages_parse_all_ten_variants_and_reject_unknown() {
        let cases = [
            ("feint", Adaptation::Feint),
            ("flurry", Adaptation::Flurry),
            ("enrage", Adaptation::Enrage),
            ("guard_break", Adaptation::GuardBreak),
            ("poise_guard", Adaptation::PoiseGuard),
            ("swift", Adaptation::Swift),
            ("heavy", Adaptation::Heavy),
            ("ward", Adaptation::Ward),
            ("lunge", Adaptation::Lunge),
            ("mend", Adaptation::Mend),
        ];
        for (wire, expected) in cases {
            assert_eq!(
                parse(&format!("ADAPT\t42\t{wire}")),
                Some(Inbound::Adapt {
                    creature: 42,
                    variant: expected,
                })
            );
            assert!(!expected.label().is_empty());
            assert!(expected.duration_secs() > 0.0);
        }
        assert_eq!(parse("ADAPT\t42\tunknown"), None);
        assert_eq!(parse("ADAPT\tnot-a-guid\tfeint"), None);
        assert_eq!(parse("ADAPT\t42"), None);
    }

    #[test]
    fn adapt_notice_and_opening_remaining_ratios_clamp_across_lifetime() {
        let notice = AdaptNotice {
            creature: 7,
            variant: Adaptation::GuardBreak,
            started: 10.0,
            until: 14.0,
        };
        assert!((notice.remaining_ratio(9.0) - 1.0).abs() < 1e-6);
        assert!((notice.remaining_ratio(12.0) - 0.5).abs() < 1e-6);
        assert!((notice.remaining_ratio(15.0) - 0.0).abs() < 1e-6);

        let mut link = SoulsLink {
            broken: Some((42, 13.0)),
            broken_span: 3.0,
            riposte: Some((99, 12.0)),
            riposte_span: 2.0,
            ..Default::default()
        };
        let (guid, ratio) = link.opening(11.5).expect("broken takes priority");
        assert_eq!(guid, 42);
        assert!((ratio - 0.5).abs() < 1e-6);

        link.broken = None;
        let (guid, ratio) = link.opening(11.5).expect("falls back to riposte");
        assert_eq!(guid, 99);
        assert!((ratio - 0.25).abs() < 1e-6);
        assert_eq!(link.opening(12.0), None);
    }
}
