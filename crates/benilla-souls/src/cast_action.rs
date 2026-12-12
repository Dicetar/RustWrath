//! A cast as an action: start, loop, release, recovery (design
//! `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`; the clips and their times are
//! [`super::cast_motion`]'s).
//!
//! A tap goes from the start into the quick cast; a held button loops, and the quick cast plays
//! when it is let go, or the charged one a second past the cast time. A cast that ends by itself
//! leaves its loop early enough for the release to land on the cast's end. Every stage begins at
//! its own time, not at the frame that noticed it, so a hitch loses nothing and the spell leaves
//! once.
//!
//! The body's action engine runs a row of the kit beside it ([`cast_rows`]): `CastHold` until the
//! release, then the release's own (`Cast401Quick2`), whose cancel frames say when a swing, a roll
//! or a step may take over. The row and the cast end together: what takes the row from a cast that
//! has not released breaks it.

use benilla_combat_core::{cast_name, ActionId};
use bevy::prelude::*;

use super::{current_kit, souls_on};
use crate::combat_kit::{PlayerKit, STAMINA_SCALE};
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;

use super::cast_motion::{
    clip_id, held_part, loop_frame, motion_of, share_at, tap_share, Beat, Loop, Motion, FPS,
    PEBBLE, SLACK,
};

/// How a cast waits and ends.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum Mode {
    /// The catalyst's heavy: tapped, held or charged.
    #[default]
    Tap,
    /// It takes its whole cast time, whatever the button does.
    Whole,
    /// It leaves at once.
    Instant,
    /// It loops for as long as it is held (`held`: the channel runs).
    Channel,
    /// A wand's shot: the start in its wind-up, ready while held, the release at double speed.
    Wand,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum Stage {
    #[default]
    Idle,
    Start,
    Loop,
    Quick,
    Charged,
}

/// What one [`Cast::step`] did.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Step {
    Wait,
    Enter(Stage),
    /// The spell leaves the hand: its share of the whole spell, and how far past a tap it was
    /// held, both in thousandths.
    Leave {
        share: u16,
        hold: u16,
    },
    Done,
}

/// How long past the cast time a held spell leaves charged, seconds.
pub(super) const CHARGE_SECONDS: f32 = 1.0;
/// The charged spell's share.
const CHARGED_SHARE: f32 = 1.5;
/// The share of one let go so that it leaves right as it is whole ([`super::bow_art::perfect`]).
pub(super) const PERFECT_SHARE: f32 = 1.25;
/// A tap must leave at least this long before the cast time for the timing to be the player's.
const PERFECT_FROM_TAP: f32 = 0.1;
/// An instant shows its quick cast from this many frames before the release.
const INSTANT_LEAD: f32 = 6.0;
/// The crossfade from one clip of a cast to the next, seconds.
pub(super) const CROSS_SECONDS: f32 = 0.15;
/// The fade of the whole motion in and out, seconds.
pub(super) const FADE_SECONDS: f32 = 0.18;

/// What a held cast is worth if it is let go now, for the reticle.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Fill {
    Building,
    Perfect,
    Whole,
    Charged,
}

/// A clip on the body: which, since when, how fast, and its last frame.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(super) struct Shown {
    clip: u32,
    stage: Stage,
    since: f32,
    /// Frames a second.
    pace: f32,
    last: f32,
}

impl Shown {
    fn frame(&self, now: f32) -> f32 {
        let secs = (now - self.since).max(0.0);
        if self.stage == Stage::Loop {
            motion_of(self.clip / 1_000_000).map_or(0.0, |motion| loop_frame(&motion.hold, secs))
        } else {
            (secs * self.pace).min(self.last)
        }
    }
}

/// One clip to lay over the body, in order: each over what is under it, with its weight.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Layer {
    pub(super) clip: u32,
    pub(super) frame: f32,
    pub(super) weight: f32,
    /// It is the cast's loop ([`super::cast_motion::baked`] asks).
    pub(super) looping: bool,
}

benilla_app::live_state! {
    /// A cast running: `spell` 0 and [`Stage::Idle`] for none.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct Cast {
        pub(super) spell: u32,
        pub(super) file: u32,
        pub(super) mode: Mode,
        pub(super) stage: Stage,
        /// From the action bar or a macro: it has no row and costs no stamina.
        pub(super) bar: bool,
        /// The server runs it: a stock cast or channel, not one this client looses itself.
        pub(super) stock: bool,
        /// A stock cast: the server was seen holding it; and its GO has come.
        pub(super) seen: bool,
        pub(super) landed: bool,
        /// When the cast began, and its cast time from then, seconds.
        pub(super) pressed: f32,
        pub(super) cast: f32,
        /// How long its start takes, seconds; 0 for none.
        start_secs: f32,
        /// The quick cast it plays, an index.
        beat: u32,
        /// When this stage began, and when the body began to turn to it.
        since: f32,
        turned: f32,
        /// The spell left.
        left: bool,
        /// Ended early ([`Cast::finish`]): it only fades.
        cut: bool,
        /// When the motion has faded out.
        ends: f32,
        /// When the motion began to fade in, and from what weight.
        born: f32,
        born_weight: f32,
        shown: Shown,
        old: Option<Shown>,
    }
}

/// The live-store name of whether the movement keys are held (`bool`, [`super::drive`] writes it):
/// the legs walk under a cast then, and only then do they leave its own step.
pub(super) const KEYS_MOVE: &str = "souls.cast.keys_move";
/// The store's name for the running cast.
pub(super) const CAST: &str = "souls.cast.motion";

pub(super) fn ease(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// The clip `new`, `cross` of the way in from `old`, the pair laid over the body with `weight`.
/// In that order the two blend into each other and fade as one over what is under them.
pub(super) fn blended(
    old: Option<Layer>,
    new: Layer,
    weight: f32,
    cross: f32,
) -> [Option<Layer>; 2] {
    if weight <= 0.0 {
        return [None, None];
    }
    let old = old.filter(|_| cross < 1.0);
    // The new one weighs `cross` of the pair.
    let top = if old.is_some() {
        weight * cross
    } else {
        weight
    };
    let old = old.map(|old| Layer {
        weight: (weight - top) / (1.0 - top),
        ..old
    });
    [old, Some(Layer { weight: top, ..new })]
}

fn per_mille(part: f32) -> u16 {
    (part * 1000.0).round().clamp(0.0, 65_535.0) as u16
}

/// Begins a cast of `cast` seconds at `now`, its start played at `start_rate` times its speed.
/// `after` is the cast before it: one of the same motion, its next-cast frame reached, chains into
/// the next quick cast without a start. For a wand, `cast` is the wind-up.
pub(super) fn begin(
    motion: &'static Motion,
    mode: Mode,
    spell: u32,
    cast: f32,
    start_rate: f32,
    after: Option<&Cast>,
    now: f32,
) -> Cast {
    let after = after.filter(|after| after.stage != Stage::Idle && now < after.ends);
    let chained = after.filter(|after| after.file == motion.file && after.left && after.open(now));
    let beat = chained.map_or(0, Cast::next_beat);
    let release = motion.quick[beat as usize].release / FPS;
    let start = motion.start.1 / (start_rate.max(0.1) * FPS);
    let start_secs = match mode {
        _ if chained.is_some() => 0.0,
        Mode::Instant => 0.0,
        Mode::Wand => cast.max(0.0),
        Mode::Channel => start,
        // A cast shorter than a tap speeds the start up, so the release lands on its end.
        Mode::Tap | Mode::Whole => start.min((cast - release).max(0.0)),
    };
    Cast {
        spell,
        file: motion.file,
        mode,
        stage: Stage::Start,
        bar: false,
        stock: false,
        seen: false,
        landed: false,
        pressed: now,
        cast,
        start_secs,
        beat,
        since: now,
        turned: now,
        left: false,
        cut: false,
        ends: f32::MAX,
        born: now,
        born_weight: after.map_or(0.0, |after| after.weight(now)),
        shown: Shown {
            clip: clip_id(motion.file, motion.start.0),
            stage: Stage::Start,
            since: now,
            pace: motion.start.1 / start_secs.max(0.001),
            last: motion.start.1,
        },
        old: after.map(|after| after.shown),
    }
}

impl Cast {
    /// Its motion (a cast that never began has Pebble's, and shows nothing).
    pub(super) fn motion(&self) -> &'static Motion {
        motion_of(self.file).unwrap_or(&PEBBLE)
    }

    /// How much faster than the clip its release plays.
    fn rate(&self) -> f32 {
        if self.mode == Mode::Wand {
            2.0
        } else {
            1.0
        }
    }

    /// The quick or charged cast it ends with, as far as is known now.
    fn beat(&self) -> Beat {
        let motion = self.motion();
        match motion.charged {
            Some(charged) if self.stage == Stage::Charged => charged,
            _ => motion.quick[self.beat as usize % motion.quick.len()],
        }
    }

    /// The clip step of the release that plays, as `kit_import::cast_name` counts them: 1 to 3 the
    /// quick casts, 10 the charged one. `None` before it.
    pub(super) fn release_step(&self) -> Option<u32> {
        match self.stage {
            Stage::Charged if self.motion().charged.is_some() => Some(10),
            Stage::Quick | Stage::Charged => Some(self.beat + 1),
            Stage::Idle | Stage::Start | Stage::Loop => None,
        }
    }

    /// The quick cast after this one, round the chain. A charged cast of its own took no place.
    fn next_beat(&self) -> u32 {
        if self.stage == Stage::Charged && self.motion().charged.is_some() {
            self.beat
        } else {
            (self.beat + 1) % self.motion().quick.len() as u32
        }
    }

    /// How long after its release clip begins the spell leaves, seconds.
    pub(super) fn release_secs(&self) -> f32 {
        self.beat().release / (FPS * self.rate())
    }

    /// How long after its release clip begins the next cast may begin, seconds.
    pub(super) fn next_secs(&self) -> f32 {
        self.beat().next / (FPS * self.rate())
    }

    /// When a cast that takes its whole time must leave its loop.
    fn whole_at(&self) -> f32 {
        self.pressed + self.cast - self.release_secs()
    }

    /// Takes the cast one stage on: at most one change a call, so call it until it waits or is
    /// done. `held` is the button (or that the channel runs).
    pub(super) fn step(&mut self, held: bool, now: f32) -> Step {
        if self.cut {
            return self.fade(now);
        }
        match self.stage {
            Stage::Idle => Step::Done,
            Stage::Start => {
                let end = self.since + self.start_secs;
                if now < end - SLACK {
                    return Step::Wait;
                }
                let released = match self.mode {
                    Mode::Instant => true,
                    Mode::Whole => end >= self.whole_at() - SLACK,
                    Mode::Tap | Mode::Channel | Mode::Wand => !held,
                };
                if self.mode == Mode::Instant {
                    let lead = (self.beat().release - INSTANT_LEAD).max(0.0);
                    self.enter(Stage::Quick, end - lead / FPS, end)
                } else if released {
                    self.enter(Stage::Quick, end, end)
                } else {
                    self.enter(Stage::Loop, end, end)
                }
            }
            Stage::Loop => {
                if self.mode == Mode::Whole {
                    let at = self.whole_at();
                    if now < at - SLACK {
                        return Step::Wait;
                    }
                    let at = at.max(self.since);
                    return self.enter(Stage::Quick, at, at);
                }
                if !held {
                    return self.enter(Stage::Quick, now, now);
                }
                if self.mode == Mode::Tap {
                    let motion = self.motion();
                    let release = motion.charged.unwrap_or(motion.quick[0]).release / FPS;
                    let at = self.pressed + self.cast + CHARGE_SECONDS - release;
                    if now >= at - SLACK {
                        let at = at.max(self.since);
                        return self.enter(Stage::Charged, at, at);
                    }
                }
                Step::Wait
            }
            Stage::Quick | Stage::Charged if !self.left => {
                // Pushed back after its release began: it waits on.
                if self.mode == Mode::Whole && now < self.whole_at() - SLACK {
                    return self.enter(Stage::Loop, now, now);
                }
                let out = if self.mode == Mode::Instant {
                    self.turned
                } else {
                    self.since + self.release_secs()
                };
                if now < out - SLACK {
                    return Step::Wait;
                }
                self.left = true;
                let (share, hold) = self.share(out - self.pressed);
                Step::Leave {
                    share: per_mille(share),
                    hold: per_mille(hold),
                }
            }
            Stage::Quick | Stage::Charged => self.fade(now),
        }
    }

    /// Whether a spell that leaves `leaves` seconds after the press is let go right as it is whole.
    fn perfect(&self, leaves: f32) -> bool {
        let tap_at = self.start_secs + self.release_secs();
        self.mode == Mode::Tap
            && self.stage != Stage::Charged
            && tap_at < self.cast - PERFECT_FROM_TAP
            && super::bow_art::perfect(leaves, self.cast)
    }

    /// How much of its cast time the spell would have, let go at `now` (0 to 1), and what that is
    /// worth. `None` with nothing building: no cast, an instant, a channel, a wand's shot.
    pub(super) fn charge(&self, now: f32) -> Option<(f32, Fill)> {
        if !self.winding() || self.bar || self.cast <= 0.0 {
            return None;
        }
        let part = |secs: f32| (secs / self.cast).clamp(0.0, 1.0);
        if self.mode == Mode::Whole {
            return Some((part(now - self.pressed), Fill::Building));
        }
        if self.mode != Mode::Tap {
            return None;
        }
        let release = self.release_secs();
        let leaves = match self.stage {
            Stage::Start => (self.since + self.start_secs).max(now) + release,
            Stage::Loop => now + release,
            _ => self.since + release,
        } - self.pressed;
        let fill = if self.stage == Stage::Charged {
            Fill::Charged
        } else if self.perfect(leaves) {
            Fill::Perfect
        } else if leaves >= self.cast - SLACK {
            Fill::Whole
        } else {
            Fill::Building
        };
        // In the start the spell comes no sooner: the ticks close toward what a tap gives.
        let begun = if self.stage == Stage::Start && self.start_secs > 0.0 {
            ((now - self.since) / self.start_secs).clamp(0.0, 1.0)
        } else {
            1.0
        };
        Some((part(leaves) * begun, fill))
    }

    /// The share of the spell that leaves `leaves` seconds after the press, and how far it was
    /// held, 0 to 1.
    fn share(&self, leaves: f32) -> (f32, f32) {
        match self.mode {
            Mode::Tap if self.stage == Stage::Charged => (CHARGED_SHARE, 1.0),
            Mode::Tap if self.perfect(leaves) => (PERFECT_SHARE, 1.0),
            Mode::Tap => {
                let tap_at = self.start_secs + self.release_secs();
                let tap = tap_share(self.motion(), self.cast);
                (
                    share_at(leaves, tap_at, self.cast, tap),
                    held_part(leaves, tap_at, self.cast),
                )
            }
            Mode::Whole => (1.0, 1.0),
            Mode::Instant | Mode::Channel | Mode::Wand => (1.0, 0.0),
        }
    }

    /// The motion's end: idle once it has faded out.
    fn fade(&mut self, now: f32) -> Step {
        if now < self.ends {
            return Step::Wait;
        }
        self.stage = Stage::Idle;
        Step::Done
    }

    /// Enters `stage`, its clip running since `since` and the body turning to it at `turned`.
    fn enter(&mut self, stage: Stage, since: f32, turned: f32) -> Step {
        // The body leaves the clip it mostly shows. A cast with no start shows none: what it
        // fades from stays what came before it.
        let no_start = self.stage == Stage::Start && self.start_secs <= 0.0;
        if !no_start && (self.old.is_none() || self.cross(turned) >= 0.5) {
            self.old = Some(self.shown);
        }
        let motion = self.motion();
        if stage == Stage::Charged && motion.charged.is_none() {
            self.beat = 0;
        }
        self.stage = stage;
        self.since = since;
        self.turned = turned;
        let beat = self.beat();
        let pace = FPS * self.rate();
        let (anim, last) = if stage == Stage::Loop {
            self.ends = f32::MAX;
            match motion.hold {
                Loop::Clip { anim, frames } => (anim, frames),
                Loop::Sway { anim, from, to } => (anim, from.max(to)),
            }
        } else {
            self.ends = since + beat.total / pace;
            (beat.anim, beat.total)
        };
        self.shown = Shown {
            clip: clip_id(self.file, anim),
            stage,
            since,
            pace,
            last,
        };
        Step::Enter(stage)
    }

    /// The server pushed the cast back by `secs`.
    pub(super) fn push_back(&mut self, secs: f32) {
        self.cast += secs;
    }

    /// Ends the cast now: it fades out and nothing leaves any more.
    pub(super) fn finish(&mut self, now: f32) {
        self.cut = true;
        self.ends = self.ends.min(now + FADE_SECONDS);
    }

    /// Begun, and the spell has not left.
    pub(super) fn winding(&self) -> bool {
        self.stage != Stage::Idle && !self.left && !self.cut
    }

    /// The spell left and the next cast may begin.
    pub(super) fn open(&self, now: f32) -> bool {
        self.cut || (self.left && now >= self.since + self.next_secs() - SLACK)
    }

    /// Nothing holds the next cast back: there is none, or it is [`Self::open`].
    pub(super) fn free(&self, now: f32) -> bool {
        self.stage == Stage::Idle || self.open(now)
    }

    /// Its engine row ended before this cast put another in its place. `true` when that breaks the
    /// cast (a stagger: the spell had not left); one whose spell left only fades into what took
    /// the row, or into the walk.
    fn row_gone(&mut self, now: f32) -> bool {
        if self.winding() {
            return true;
        }
        if self.stage != Stage::Idle {
            self.finish(now);
        }
        false
    }

    /// The motion's weight over the body, its fades in and out.
    fn weight(&self, now: f32) -> f32 {
        if self.stage == Stage::Idle {
            return 0.0;
        }
        let fade_in = ease((now - self.born) / FADE_SECONDS);
        let weight = self.born_weight + (1.0 - self.born_weight) * fade_in;
        weight * ease((self.ends - now) / FADE_SECONDS)
    }

    /// How far the body has turned from the clip before to this one.
    fn cross(&self, now: f32) -> f32 {
        ease((now - self.turned) / CROSS_SECONDS)
    }

    /// The clips the body shows: the one fading out, then the current one.
    pub(super) fn layers(&self, now: f32) -> [Option<Layer>; 2] {
        let layer = |shown: &Shown| Layer {
            clip: shown.clip,
            frame: shown.frame(now),
            weight: 1.0,
            looping: shown.stage == Stage::Loop,
        };
        let old = self.old.as_ref().map(layer);
        blended(old, layer(&self.shown), self.weight(now), self.cross(now))
    }

    /// [`Self::cue`] for the Elden Ring effects and sounds: a wand's shot alone. A spell shows and
    /// sounds as itself (owner, 2026-12-12: a Shadow Bolt is not a Glintstone Pebble).
    pub(super) fn er_cue(&self, now: f32) -> Option<(u32, f32)> {
        self.cue(now).filter(|_| self.mode == Mode::Wand)
    }

    /// The clip and frame the effects and sounds follow; none while it loops or fades out early.
    pub(super) fn cue(&self, now: f32) -> Option<(u32, f32)> {
        let plays = !self.cut && !matches!(self.stage, Stage::Idle | Stage::Loop);
        plays.then(|| (self.shown.clip, self.shown.frame(now)))
    }
}

/// What a cast costs, kit points: a bow shot's, tap or hold alike (owner, 2026-12-12).
pub(super) const CAST_POINTS: u32 = 10;
/// The live-store name of a cast whose row was taken from it (`bool`); the catalyst ends it.
pub(super) const BROKEN: &str = "souls.cast.broken";
const ROW: &str = "souls.cast.row";

benilla_app::live_state! {
    /// The engine row this module put up last: its action (0 none), and the cast (by its press)
    /// and release step it stands for.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    struct Row {
        id: u32,
        pressed: f32,
        step: u32,
    }
}

/// The running cast.
pub(super) fn current() -> Cast {
    benilla_app::live::var(CAST, Cast::default())
}

/// The kit row the cast's stage calls for. None for a wand's shot, a cast from the bar, one ended
/// early, and no cast.
pub(super) fn row_name(cast: &Cast) -> Option<String> {
    if cast.bar || cast.cut || cast.mode == Mode::Wand {
        return None;
    }
    match cast.stage {
        Stage::Idle => None,
        Stage::Start | Stage::Loop => Some("CastHold".to_owned()),
        Stage::Quick | Stage::Charged => cast_name(cast.file, cast.release_step()?),
    }
}

/// Whether the engine's row for `cast`, which calls for none now, is to be ended. A cast that ran
/// its course leaves the row to run out beside it, with what the engine holds for after it; one
/// that was ended takes it down, and so does leaving the mode (`on` false): the engine outlives
/// that, and the held row would refuse every swing and roll of the next minute.
fn takes_down(on: bool, cast: &Cast) -> bool {
    let ran_out = cast.stage == Stage::Idle && cast.left && !cast.cut;
    !on || !ran_out
}

/// Whether `name` is a cast's row.
pub(super) fn is_cast_row(name: &str) -> bool {
    name.starts_with("Cast")
}

/// The roll against a running cast row: at once while the spell has not left (it cancels the
/// cast), then from the next-cast frame. None with no row running.
pub(super) fn dodge_gate(now: f32) -> Option<bool> {
    let cast = current();
    (benilla_app::live::var(ROW, Row::default()).id != 0 && cast.stage != Stage::Idle)
        .then(|| cast.winding() || cast.open(now))
}

/// A standing cast thrown ahead holds the body to its aim until the next one may begin.
pub(super) fn aims(now: f32) -> bool {
    let cast = current();
    let thrown = matches!(cast.file, 401 | 402 | 417 | 436);
    thrown && row_name(&cast).is_some() && !cast.open(now)
}

/// Keep the engine on the row the cast's stage calls for ([`row_name`]), after
/// [`super::catalyst::cast_slots`] has stepped the cast. A new cast takes its stamina here. A kit
/// without the rows (one imported before them) runs the cast with no engine action.
pub(super) fn cast_rows(
    time: Res<Time>,
    view: Res<CombatModeView>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    mut playback: ResMut<CombatPlaybackState>,
) {
    use benilla_app::live::{set_var, var};
    let before = var(ROW, Row::default());
    let mut cast = current();
    let now = playback.ticks_at();
    let kit = current_kit(&kit, &profiles);
    let on = souls_on(&view);
    let Some(engine) = playback.engine.as_mut() else {
        if before != Row::default() {
            set_var(ROW, Row::default());
        }
        return;
    };
    let ours = before.id != 0 && engine.active() == Some(ActionId(before.id));
    let fresh = before.pressed != cast.pressed;
    if before.id != 0 && !ours && !fresh {
        // Taken: a swing, a roll or a step out of the recovery, a stagger, a new weapon's table.
        if cast.row_gone(time.elapsed_secs()) {
            info!("souls cast: the cast of spell {} was broken", cast.spell);
            set_var(BROKEN, true);
        } else {
            set_var(CAST, cast);
        }
        set_var(ROW, Row::default());
        return;
    }
    let Some(name) = row_name(&cast).filter(|_| on) else {
        if ours && takes_down(on, &cast) {
            if let Err(error) = engine.release(now) {
                warn!("souls cast: the cast's row could not be ended: {error}");
            }
        }
        if before != Row::default() {
            set_var(ROW, Row::default());
        }
        return;
    };
    let step = cast.release_step().unwrap_or(0);
    if !fresh && before.step == step {
        return;
    }
    if fresh {
        let scale = if kit.is_some() {
            STAMINA_SCALE.unsigned_abs()
        } else {
            1
        };
        let left = engine.stamina().saturating_sub(CAST_POINTS * scale);
        engine.set_stamina(left, now);
    }
    let row = kit
        .and_then(|kit| kit.action_named(&name))
        .map(|row| row.id);
    // Only its own row makes way for the next stage; a new cast begins in what ran before it.
    if engine.active().is_some() && (ours || fresh) {
        if let Err(error) = engine.release(now) {
            warn!("souls cast: the action before the cast could not be ended: {error}");
        }
    }
    // Not `submit_and_play`: a pose row's stand-in clip is the stock swing.
    let started = row.filter(|&row| {
        // The engine starts nothing on an empty bar, and this cast is paid for.
        if engine.stamina() == 0 {
            engine.add_stamina(1);
        }
        if let Err(error) = engine.submit(row, now) {
            warn!("souls cast: {name} did not start: {error}");
        }
        engine.active() == Some(row)
    });
    set_var(
        ROW,
        Row {
            id: started.map_or(0, |row| row.0),
            pressed: cast.pressed,
            step,
        },
    );
}

#[cfg(test)]
mod tests {
    use super::super::cast_motion::{COMET_AZUR, FLAME_SLING, HEAL};
    use super::*;

    const HZ: f32 = 120.0;

    /// Plays `cast` to its end at 120 Hz from its press: each change and when it was seen.
    fn play(cast: &mut Cast, held: impl Fn(f32) -> bool) -> Vec<(f32, Step)> {
        let mut steps = Vec::new();
        for i in 0..2400 {
            let secs = i as f32 / HZ;
            if advance(cast, held(secs), secs, &mut steps) {
                break;
            }
        }
        steps
    }

    /// One frame: every change there is. `true` when the cast is done.
    fn advance(cast: &mut Cast, held: bool, secs: f32, steps: &mut Vec<(f32, Step)>) -> bool {
        loop {
            match cast.step(held, secs) {
                Step::Wait => return false,
                Step::Done => return true,
                step => steps.push((secs, step)),
            }
        }
    }

    fn leaves(steps: &[(f32, Step)]) -> Vec<(f32, u16, u16)> {
        steps
            .iter()
            .filter_map(|&(at, step)| match step {
                Step::Leave { share, hold } => Some((at, share, hold)),
                _ => None,
            })
            .collect()
    }

    fn near(a: f32, b: f32) {
        assert!((a - b).abs() < 0.02, "{a} is not {b}");
    }

    #[test]
    fn taps_chain() {
        let mut steps = Vec::new();
        let mut clips = Vec::new();
        let mut cast = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, None, 0.0);
        for i in 0..1200 {
            let now = i as f32 / HZ;
            let before = steps.len();
            advance(&mut cast, false, now, &mut steps);
            if leaves(&steps[before..]).len() == 1 {
                clips.push(cast.shown.clip);
            }
            if cast.open(now) && clips.len() < 4 {
                cast = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, Some(&cast), now);
                advance(&mut cast, false, now, &mut steps);
                // The last cast is what the body turns from, at full weight.
                let [old, _] = cast.layers(now);
                assert!(old.is_some_and(|old| old.weight > 0.99));
            }
        }
        let left = leaves(&steps);
        near(left[0].0, 37.0 / 30.0);
        near(left[1].0 - left[0].0, 27.0 / 30.0);
        near(left[2].0 - left[1].0, 27.0 / 30.0);
        assert!(left
            .iter()
            .all(|&(_, share, hold)| (share, hold) == (350, 0)));
        assert_eq!(clips, [401_045_010, 401_045_020, 401_045_030, 401_045_010]);
    }

    #[test]
    fn a_hold_loops_then_releases() {
        let frostbolt = || begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, None, 0.0);
        for (let_go, left, share) in [
            (2.0, 2.4, None),
            // Right as it is whole, and a little late.
            (2.62, 3.02, Some(1250)),
            (3.0, 3.4, Some(1000)),
        ] {
            let mut cast = frostbolt();
            let mut steps = Vec::new();
            let mut shown: Vec<Layer> = Vec::new();
            for i in 0..1200 {
                let now = i as f32 / HZ;
                if advance(&mut cast, now < let_go, now, &mut steps) {
                    break;
                }
                let [_, current] = cast.layers(now);
                shown.extend(current);
                if cast.stage == Stage::Quick {
                    let frame = cast.layers(now)[1].map(|layer| layer.frame);
                    assert!(frame.is_none_or(|f| (f - (now - let_go) * FPS).abs() < 0.3));
                }
            }
            let out = leaves(&steps);
            assert_eq!(out.len(), 1);
            near(out[0].0, left);
            match share {
                Some(share) => assert_eq!(out[0].1, share),
                None => assert!((350..1000).contains(&out[0].1), "{}", out[0].1),
            }
            assert!(steps.iter().any(|step| step.1 == Step::Enter(Stage::Loop)));
            // Never a tenth of a second without motion.
            for window in shown.windows(13) {
                let turned = window.iter().any(|layer| layer.clip != window[0].clip);
                let far = window
                    .iter()
                    .map(|layer| (layer.frame - window[0].frame).abs())
                    .fold(0.0, f32::max);
                assert!(turned || far > 0.1, "still at {:?}", window[0]);
            }
        }
        // What the reticle shows on the way.
        let mut cast = frostbolt();
        let mut fills = Vec::new();
        let mut last = 0.0;
        for i in 0..1200 {
            let now = i as f32 / HZ;
            if advance(&mut cast, true, now, &mut Vec::new()) {
                break;
            }
            if let Some((part, fill)) = cast.charge(now) {
                assert!(part >= last, "{part} after {last}");
                last = part;
                if fills.last() != Some(&fill) {
                    fills.push(fill);
                }
            }
        }
        assert_eq!(
            fills,
            [Fill::Building, Fill::Perfect, Fill::Whole, Fill::Charged]
        );
        // Held on to the full charge: letting go once it plays changes nothing.
        let mut cast = begin(&FLAME_SLING, Mode::Tap, 133, 3.5, 1.0, None, 0.0);
        let steps = play(&mut cast, |secs| secs < 4.0);
        let out = leaves(&steps);
        assert_eq!(out.len(), 1);
        near(out[0].0, 4.5);
        assert_eq!(out[0].1, 1500);
        assert!(steps
            .iter()
            .any(|step| step.1 == Step::Enter(Stage::Charged)));
    }

    #[test]
    fn a_tap_survives_one_frame_and_a_hitch() {
        // Pressed and let go within one frame: never seen held.
        let mut cast = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, None, 0.0);
        let mut steps = Vec::new();
        advance(&mut cast, false, 0.0, &mut steps);
        assert!(steps.is_empty() && cast.winding());
        // Five seconds in one frame: it goes through every stage, and the spell leaves once.
        assert!(advance(&mut cast, false, 5.0, &mut steps));
        assert_eq!(
            steps,
            [
                (5.0, Step::Enter(Stage::Quick)),
                (
                    5.0,
                    Step::Leave {
                        share: 350,
                        hold: 0
                    }
                ),
            ]
        );
        // A heal shorter than its motion's tap speeds its start up, and is whole.
        let mut heal = begin(&HEAL, Mode::Tap, 2061, 1.5, 1.0, None, 0.0);
        let out = leaves(&play(&mut heal, |_| false));
        assert_eq!(out.len(), 1);
        near(out[0].0, 1.5);
        assert_eq!(out[0].1, 1000);
    }

    #[test]
    fn a_row_cut_short_breaks_the_cast() {
        let name = |cast: &Cast| row_name(cast).unwrap_or_default();
        let broken = |mut cast: Cast, now: f32| cast.row_gone(now);
        let mut steps = Vec::new();
        // Taken before the spell leaves: broken, in the hold and in the release.
        let mut cast = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, None, 0.0);
        assert_eq!(name(&cast), "CastHold");
        assert!(broken(cast, 0.5));
        advance(&mut cast, false, 1.0, &mut steps);
        assert_eq!(name(&cast), "Cast401Quick1");
        assert!(broken(cast, 1.0));
        // Taken after it left: the spell is safe, the motion fades and the next cast may begin.
        advance(&mut cast, false, 1.3, &mut steps);
        let mut taken = cast;
        assert!(!taken.row_gone(1.3));
        assert!(taken.open(1.3));
        assert_eq!(taken.step(false, 1.5), Step::Done);
        // It ran out: nothing happens.
        let mut over = cast;
        assert!(advance(&mut over, false, 5.0, &mut steps));
        assert!(!broken(over, 5.0));
        // Its row runs out beside it; one ended early, or a mode left, takes the row down.
        assert!(!takes_down(true, &over));
        assert!(takes_down(true, &taken) && takes_down(true, &Cast::default()));
        assert!(takes_down(false, &over));
        // A chain's second beat and the charged one have rows of their own.
        let mut second = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, Some(&cast), 1.6);
        advance(&mut second, false, 1.6, &mut steps);
        assert_eq!(name(&second), "Cast401Quick2");
        let mut charged = begin(&FLAME_SLING, Mode::Tap, 133, 3.5, 1.0, None, 0.0);
        advance(&mut charged, true, 3.0, &mut steps);
        assert_eq!(name(&charged), "Cast417Charged");
        // No row for a wand, a cast from the bar, or no cast.
        let wand = begin(&PEBBLE, Mode::Wand, 5019, 0.4, 1.0, None, 0.0);
        assert!(wand.er_cue(0.1).is_some());
        let bar = Cast {
            bar: true,
            ..begin(&PEBBLE, Mode::Whole, 116, 2.5, 1.0, None, 0.0)
        };
        for none in [wand, bar, over, Cast::default()] {
            assert_eq!(row_name(&none), None);
        }
    }

    #[test]
    fn a_server_cast_loops_until_its_end() {
        let mut cast = begin(&PEBBLE, Mode::Whole, 116, 2.5, 1.0, None, 0.0);
        let mut steps = Vec::new();
        let mut pushed = false;
        for i in 0..1200 {
            let now = i as f32 / HZ;
            if now >= 2.2 && !pushed {
                assert_eq!(cast.stage, Stage::Quick);
                cast.push_back(0.5);
                pushed = true;
            }
            if advance(&mut cast, false, now, &mut steps) {
                break;
            }
            assert_eq!(cast.cue(now).is_none(), cast.stage == Stage::Loop);
            assert_eq!(cast.er_cue(now), None, "a spell has its own effects");
            if pushed && now < 2.5 {
                assert_eq!(cast.stage, Stage::Loop);
            }
        }
        let out = leaves(&steps);
        assert_eq!(out.len(), 1);
        near(out[0].0, 3.0);
        assert_eq!(out[0].1, 1000);
        // A channel loops for as long as the server holds it.
        let mut channel = begin(&COMET_AZUR, Mode::Channel, 5143, 0.0, 1.0, None, 0.0);
        let steps = play(&mut channel, |secs| secs < 5.0);
        assert_eq!(steps[0].1, Step::Enter(Stage::Loop));
        near(steps[1].0, 5.0);
        assert_eq!(steps[1].1, Step::Enter(Stage::Quick));
        // One ended early only fades: nothing leaves.
        let mut cut = begin(&PEBBLE, Mode::Tap, 116, 3.0, 1.0, None, 0.0);
        cut.finish(0.5);
        assert!(!cut.winding());
        assert!(leaves(&play(&mut cut, |_| false)).is_empty());
    }
}
