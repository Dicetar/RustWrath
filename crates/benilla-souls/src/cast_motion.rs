//! Elden Ring's cast motions: the table of clips and times, the loops that fill a wait, and the
//! share of a spell that leaves early (design
//! `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`). Data and arithmetic only;
//! [`super::cast_action`] runs a cast through them.
//!
//! A cast is never paused and never slowed to fill time (owner, 2026-12-12): it plays its start,
//! loops for as long as it waits, then plays its release at the clip's own speed.
//!
//! All times are in frames, 30 a second. `scripts/er-skill-arts.py` bakes the clips, as
//! `a<file>_<anim>`; [`baked`] says what shows while a bake lacks one.

use super::catalyst::Kind;
use benilla_app::souls::bolts::SpellCastShape;

/// Frames a second of every clip here.
pub(super) const FPS: f32 = 30.0;
/// The least and the most of a spell a tap gives.
const TAP_SHARE: (f32, f32) = (0.35, 0.80);
/// Two times this close are the same one: `elapsed_secs` is an `f32`, a millisecond coarse after
/// some hours.
pub(super) const SLACK: f32 = 0.002;

/// One way the spell leaves the hand.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Beat {
    pub(super) anim: u32,
    /// The frame the spell leaves on.
    pub(super) release: f32,
    /// The frame the next cast may begin on.
    pub(super) next: f32,
    pub(super) total: f32,
}

/// What the body does while the cast waits.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) enum Loop {
    /// Elden Ring's own hold clip, round and round.
    Clip { anim: u32, frames: f32 },
    /// A stretch of a clip where the raised catalyst hovers, there and back.
    Sway { anim: u32, from: f32, to: f32 },
}

/// A spell's cast motion. `file` is the spell's own clip file.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Motion {
    pub(super) file: u32,
    /// The clip from the idle to the raised catalyst, and its length.
    pub(super) start: (u32, f32),
    pub(super) hold: Loop,
    /// The quick casts of a chain, in order.
    pub(super) quick: &'static [Beat],
    pub(super) charged: Option<Beat>,
}

const fn beat(anim: u32, release: f32, next: f32, total: f32) -> Beat {
    Beat {
        anim,
        release,
        next,
        total,
    }
}

const fn sway(anim: u32, from: f32, to: f32) -> Loop {
    Loop::Sway { anim, from, to }
}

/// Glintstone Pebble: frost, arcane, shadow and physical at one foe.
pub(super) const PEBBLE: Motion = Motion {
    file: 401,
    start: (45000, 25.0),
    hold: sway(45000, 25.0, 13.0),
    quick: &[
        beat(45010, 12.0, 22.0, 45.0),
        beat(45020, 17.0, 27.0, 55.0),
        beat(45030, 17.0, 27.0, 50.0),
    ],
    charged: None,
};
/// Flame Sling: fire at one foe.
pub(super) const FLAME_SLING: Motion = Motion {
    file: 417,
    start: (45000, 33.0),
    hold: sway(45010, 0.0, 16.0),
    quick: &[beat(45011, 18.0, 35.0, 62.0)],
    charged: Some(beat(45010, 46.0, 63.0, 92.0)),
};
/// Lightning Spear: nature and holy at one foe.
pub(super) const LIGHTNING_SPEAR: Motion = Motion {
    file: 436,
    start: (45000, 25.0),
    hold: sway(45010, 0.0, 10.0),
    quick: &[beat(45011, 15.0, 37.0, 56.0)],
    charged: Some(beat(45010, 44.0, 68.0, 85.0)),
};
/// Glintstone Cometshard: a spell put on the ground.
pub(super) const COMETSHARD: Motion = Motion {
    file: 402,
    start: (45000, 35.0),
    hold: sway(45010, 0.0, 16.0),
    quick: &[
        beat(45011, 15.0, 27.0, 48.0),
        beat(45021, 12.0, 24.0, 50.0),
        beat(45031, 12.0, 24.0, 45.0),
    ],
    charged: Some(beat(45010, 37.0, 52.0, 70.0)),
};
/// Wrath of Gold: an area around the caster.
pub(super) const WRATH_OF_GOLD: Motion = Motion {
    file: 429,
    start: (45000, 25.0),
    hold: sway(45010, 0.0, 16.0),
    quick: &[beat(45011, 3.0, 33.0, 58.0)],
    charged: Some(beat(45010, 31.0, 65.0, 80.0)),
};
/// Flame, Grant Me Strength: any other helpful or untargeted spell.
pub(super) const BLESSING: Motion = Motion {
    file: 431,
    start: (45000, 55.0),
    hold: sway(45000, 55.0, 35.0),
    quick: &[beat(45010, 15.0, 32.0, 60.0)],
    charged: None,
};
/// Heal: a heal.
pub(super) const HEAL: Motion = Motion {
    file: 434,
    start: (45000, 35.0),
    hold: Loop::Clip {
        anim: 45012,
        frames: 75.0,
    },
    quick: &[beat(45011, 20.0, 62.0, 100.0)],
    charged: None,
};
/// Comet Azur: a channel. Its quick beat is the clip that ends it.
pub(super) const COMET_AZUR: Motion = Motion {
    file: 407,
    start: (45010, 35.0),
    hold: Loop::Clip {
        anim: 45012,
        frames: 70.0,
    },
    quick: &[beat(45011, 0.0, 25.0, 37.0)],
    charged: None,
};

/// Every motion: the bake must hold all their clips.
pub(super) const MOTIONS: [&Motion; 8] = [
    &PEBBLE,
    &FLAME_SLING,
    &LIGHTNING_SPEAR,
    &COMETSHARD,
    &WRATH_OF_GOLD,
    &BLESSING,
    &HEAL,
    &COMET_AZUR,
];

/// The motion of clip file `file`.
pub(super) fn motion_of(file: u32) -> Option<&'static Motion> {
    MOTIONS.into_iter().find(|motion| motion.file == file)
}

/// The cast motion for a `kind` spell of `shape`.
pub(super) fn motion_for(kind: Kind, shape: SpellCastShape) -> &'static Motion {
    match kind {
        Kind::Ground => &COMETSHARD,
        Kind::Help if shape.heals => &HEAL,
        Kind::Help => &BLESSING,
        _ if shape.channel => &COMET_AZUR,
        _ if shape.around_caster => &WRATH_OF_GOLD,
        Kind::NoTarget if shape.heals => &HEAL,
        Kind::NoTarget => &BLESSING,
        Kind::Harm => match shape.school {
            2 => &FLAME_SLING,
            1 | 3 => &LIGHTNING_SPEAR,
            _ => &PEBBLE,
        },
    }
}

/// The frame of the loop `secs` after it began. A sway turns with an ease, begins at `from` and
/// is never faster than the clip itself.
pub(super) fn loop_frame(hold: &Loop, secs: f32) -> f32 {
    let secs = secs.max(0.0);
    match *hold {
        Loop::Clip { frames, .. } => (secs * FPS) % frames,
        Loop::Sway { from, to, .. } => {
            let span = (to - from).abs();
            let period = std::f32::consts::PI * span / FPS;
            from + (to - from) * 0.5 * (1.0 - (std::f32::consts::TAU * secs / period).cos())
        }
    }
}

/// The share of a spell of `cast` seconds a tap gives: the time between two spells in a chain of
/// taps, over the cast time.
pub(super) fn tap_share(motion: &Motion, cast: f32) -> f32 {
    // Round a whole chain the releases cancel out, so the mean gap is the mean next-cast frame.
    let frames: f32 = motion.quick.iter().map(|beat| beat.next).sum();
    let cycle = frames / motion.quick.len() as f32 / FPS;
    (cycle / cast.max(0.01)).clamp(TAP_SHARE.0, TAP_SHARE.1)
}

/// The share of a spell of `cast` seconds that left at `leaves` (seconds after the press), when
/// a tap's leaves at `tap_at` with the share `tap`: a straight line between the two.
pub(super) fn share_at(leaves: f32, tap_at: f32, cast: f32, tap: f32) -> f32 {
    tap + (1.0 - tap) * held_part(leaves, tap_at, cast)
}

/// How far `leaves` lies between a tap's time and the cast time, 0 to 1.
pub(super) fn held_part(leaves: f32, tap_at: f32, cast: f32) -> f32 {
    if leaves >= cast - SLACK {
        1.0
    } else if leaves <= tap_at + SLACK {
        0.0
    } else {
        // Between the two, so `cast` is past `tap_at`.
        ((leaves - tap_at) / (cast - tap_at)).clamp(0.0, 1.0)
    }
}

/// The id of a clip: `retarget` names it back.
pub(super) const fn clip_id(file: u32, anim: u32) -> u32 {
    file * 1_000_000 + anim
}

/// The frames of a file's first cast that stand in for a start or a hold the bake lacks.
const STAND_IN: f32 = 10.0;

/// The clip and frame that show for `frame` of `clip` (`looping`: in the cast's loop) in a bake
/// that `has` some clips: itself, or what comes nearest and keeps moving. `None` when the file's
/// first cast is missing too.
pub(super) fn baked(
    clip: u32,
    frame: f32,
    looping: bool,
    has: impl Fn(u32) -> bool,
) -> Option<(u32, f32)> {
    if has(clip) {
        return Some((clip, frame));
    }
    let motion = motion_of(clip / 1_000_000)?;
    let anim = clip % 1_000_000;
    let first = if motion.file == HEAL.file {
        45011
    } else {
        45010
    };
    let shown = |frame: f32| {
        let clip = clip_id(motion.file, first);
        has(clip).then_some((clip, frame))
    };
    match motion.hold {
        // There and back twice a round, from where the start ended.
        Loop::Clip { anim: hold, frames } if hold == anim => {
            let top = if motion.start.0 == first {
                motion.start.1
            } else {
                STAND_IN
            };
            let turn = (std::f32::consts::TAU * 2.0 * frame / frames).cos();
            return shown(top - STAND_IN * 0.5 * (1.0 - turn));
        }
        Loop::Sway {
            anim: hold,
            from,
            to,
        } if looping && hold == anim && hold == motion.start.0 => {
            return shown(STAND_IN * (frame - to) / (from - to));
        }
        _ => {}
    }
    if anim == motion.start.0 {
        return shown(STAND_IN * frame / motion.start.1);
    }
    let index = motion.quick.iter().position(|beat| beat.anim == anim)?;
    let quick = motion.quick[index];
    if index > 0 {
        // A repeat: the file's first quick cast, itself shown as whatever it has.
        let one = motion.quick[0];
        let frame = same_release(frame, quick.release, one.release);
        return baked(clip_id(motion.file, one.anim), frame, false, has);
    }
    match motion.charged {
        Some(charged) => shown(same_release(frame, quick.release, charged.release)),
        // Comet Azur's end: the tail of its start.
        None => shown(motion.start.1 - 15.0 * (1.0 - frame / quick.total)),
    }
}

/// `frame` of a clip that releases at `from`, as a frame of one that releases at `to`: both
/// release at the same moment, and what follows runs at its own speed.
fn same_release(frame: f32, from: f32, to: f32) -> f32 {
    if frame < from {
        frame * to / from
    } else {
        to + (frame - from)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn near(a: f32, b: f32) {
        assert!((a - b).abs() < 1e-3, "{a} is not {b}");
    }

    #[test]
    fn shares_follow_the_leave_time() {
        near(tap_share(&PEBBLE, 3.0), 0.35);
        near(tap_share(&HEAL, 2.5), 0.80);
        // A 3 s spell, its tap leaving at 1.2 s with 35 %.
        near(share_at(1.0, 1.2, 3.0, 0.35), 0.35);
        near(share_at(1.2, 1.2, 3.0, 0.35), 0.35);
        near(share_at(2.1, 1.2, 3.0, 0.35), 0.675);
        near(share_at(3.0, 1.2, 3.0, 0.35), 1.0);
        near(share_at(4.0, 1.2, 3.0, 0.35), 1.0);
        // A tap as long as the cast is whole.
        near(share_at(1.5, 1.5, 1.5, 0.8), 1.0);
    }

    #[test]
    fn loops_never_jump_or_outrun_the_clip() {
        for motion in MOTIONS {
            let frame = |i: i32| loop_frame(&motion.hold, i as f32 / 120.0);
            match motion.hold {
                Loop::Sway { anim, from, to } => {
                    near(frame(0), from);
                    if anim == motion.start.0 {
                        near(from, motion.start.1);
                    } else {
                        near(from, 0.0);
                    }
                    let (low, high) = (from.min(to), from.max(to));
                    for i in 0..1200 {
                        let at = frame(i);
                        assert!(at >= low - 0.01 && at <= high + 0.01, "{at}");
                        let moved = (frame(i + 1) - at).abs();
                        assert!(moved <= 0.26, "{} moved {moved}", motion.file);
                    }
                }
                Loop::Clip { frames, .. } => {
                    for i in 0..1200 {
                        let moved = (frame(i + 1) - frame(i)).rem_euclid(frames);
                        assert!((moved - 0.25).abs() < 0.01, "{} moved {moved}", motion.file);
                    }
                }
            }
        }
    }

    #[test]
    fn an_old_bake_still_moves() {
        // The eight clips baked before this table.
        const OLD: [u32; 8] = [
            401_045_010,
            417_045_010,
            436_045_010,
            402_045_010,
            429_045_010,
            407_045_010,
            434_045_011,
            431_045_010,
        ];
        let show = |motion: &Motion, anim: u32, frame: f32, looping: bool| {
            let clip = clip_id(motion.file, anim);
            baked(clip, frame, looping, |clip| OLD.contains(&clip)).expect("a stand-in")
        };
        // Every tenth of a second (12 samples) the shown frame moves.
        let moves = |what: &str, frames: Vec<f32>| {
            for (i, window) in frames.windows(13).enumerate() {
                let low = window.iter().copied().fold(f32::MAX, f32::min);
                let high = window.iter().copied().fold(f32::MIN, f32::max);
                assert!(high - low > 0.05, "{what} stands still at sample {i}");
            }
        };
        for motion in MOTIONS {
            let file = motion.file;
            let play = |anim: u32, total: f32| {
                (0..(total * 4.0) as u32)
                    .map(|i| show(motion, anim, i as f32 / 4.0, false).1)
                    .collect::<Vec<_>>()
            };
            moves(
                &format!("{file} start"),
                play(motion.start.0, motion.start.1),
            );
            let anim = match motion.hold {
                Loop::Clip { anim, .. } | Loop::Sway { anim, .. } => anim,
            };
            let hold = (0..600)
                .map(|i| {
                    show(
                        motion,
                        anim,
                        loop_frame(&motion.hold, i as f32 / 120.0),
                        true,
                    )
                    .1
                })
                .collect();
            moves(&format!("{file} loop"), hold);
            for beat in motion.quick {
                moves(
                    &format!("{file} {}", beat.anim),
                    play(beat.anim, beat.total),
                );
            }
        }
        // The spell leaves as the stand-in lets it go.
        for (motion, release) in [
            (&PEBBLE, 12.0),
            (&FLAME_SLING, 46.0),
            (&LIGHTNING_SPEAR, 44.0),
            (&COMETSHARD, 37.0),
            (&WRATH_OF_GOLD, 31.0),
            (&BLESSING, 15.0),
            (&HEAL, 20.0),
        ] {
            for beat in motion.quick {
                near(show(motion, beat.anim, beat.release, false).1, release);
            }
        }
        // Nothing to stand in: the stock cast clip plays.
        assert_eq!(baked(401_045_000, 5.0, false, |_| false), None);
    }
}
