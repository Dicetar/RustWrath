//! A bow's shot in Elden Ring's clips: the draw, the hold that loops while the string is held,
//! and the release (design `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`).
//!
//! [`super::ranged`] runs the shot and says when each part begins; WoW's own Load, Hold and fire
//! clips play on unseen and drive the string, the nocked arrow and the key the arrow leaves on.
//! [`super::retarget`] lays [`BowMotion::layers`] over the body. Without these clips in the bake,
//! or with `[live]` `er_bow` off, the bow is WoW's as before.

use super::cast_action::{blended, ease, Layer, CROSS_SECONDS, FADE_SECONDS};
use super::cast_motion::{clip_id, FPS};
use super::ranged::{BOW, CROSSBOW, GUN, ITEM_CLASS_WEAPON};

/// One bow's clips: its clip file, the draw's and the release's length, and the frames of the
/// release the next draw and a dodge may begin on.
#[derive(Debug, PartialEq)]
pub(super) struct BowSet {
    pub(super) file: u32,
    draw: f32,
    release: f32,
    light: f32,
    dodge: f32,
}

const LONGBOW: BowSet = BowSet {
    file: 44,
    draw: 30.0,
    release: 50.0,
    light: 20.0,
    dodge: 26.0,
};
const SHORTBOW: BowSet = BowSet {
    file: 51,
    draw: 22.0,
    release: 35.0,
    light: 13.0,
    dodge: 21.0,
};

/// The draw from the stance, the one out of a release, the held string's loop and its frames, and
/// the release, whose arrow leaves on its first frame.
const DRAW: u32 = 36010;
const CHAIN_DRAW: u32 = 36011;
const HOLD: u32 = 36020;
const HOLD_FRAMES: f32 = 60.0;
const RELEASE: u32 = 36000;

/// A bow at least this quick, milliseconds between its own shots, is a shortbow.
const SHORTBOW_DELAY_MS: u32 = 2400;

/// The clips of a bow that attacks every `delay_ms`.
pub(super) fn bow_set(delay_ms: u32) -> &'static BowSet {
    if delay_ms <= SHORTBOW_DELAY_MS {
        &SHORTBOW
    } else {
        &LONGBOW
    }
}

/// The stance bank a drawn ranged weapon (its `(class, subclass)`) stands and walks in; 0 the
/// common one.
pub(super) fn ranged_bank(ranged: Option<(u8, u8)>) -> u8 {
    match ranged {
        Some((ITEM_CLASS_WEAPON, BOW)) => 14,
        Some((ITEM_CLASS_WEAPON, GUN | CROSSBOW)) => 16,
        _ => 0,
    }
}

impl BowSet {
    /// A shortbow's.
    pub(super) fn quick(&self) -> bool {
        self.file == SHORTBOW.file
    }

    /// When the next draw and a dodge may begin after an arrow that leaves at `leaves`, the clips
    /// `rate` times their own speed.
    pub(super) fn recovery(&self, leaves: f32, rate: f32) -> (f32, f32) {
        let at = |frame: f32| leaves + frame / (FPS * rate);
        (at(self.light), at(self.dodge))
    }
}

benilla_app::live_state! {
    /// The shot the body shows: `file` is the bow's clip file, 0 while WoW's own clips show.
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(super) struct BowMotion {
        pub(super) file: u32,
        /// The release this draw came out of: when it began, and its rate.
        before: Option<(f32, f32)>,
        drawn_at: Option<f32>,
        /// When the string is all the way back.
        ready_at: f32,
        loosed_at: Option<f32>,
        rate: f32,
        /// When it has faded out.
        ends: f32,
    }
}

/// Live-store name of the [`BowMotion`].
const MOTION: &str = "souls.bow.motion";
/// Live-store name of the clip files of the bows the bake holds every clip of (`Vec<u32>`).
const BAKED: &str = "souls.bow.baked";

/// The shot the body shows now.
pub(super) fn current() -> BowMotion {
    benilla_app::live::var(MOTION, BowMotion::default())
}

/// Changes the running motion.
pub(super) fn with(change: impl FnOnce(&mut BowMotion)) {
    benilla_app::live::with_var::<BowMotion, _>(MOTION, change);
}

/// Says which bows the loaded bake, which `has` some clips, can show.
pub(super) fn set_baked(has: impl Fn(u32) -> bool) {
    let whole = |file: &u32| {
        [DRAW, CHAIN_DRAW, HOLD, RELEASE]
            .into_iter()
            .all(|anim| has(clip_id(*file, anim)))
    };
    let files: Vec<u32> = [LONGBOW.file, SHORTBOW.file]
        .into_iter()
        .filter(whole)
        .collect();
    benilla_app::live::set_var(BAKED, files);
}

/// Whether the bake holds `set`'s clips.
pub(super) fn baked(set: &BowSet) -> bool {
    benilla_app::live::var(BAKED, Vec::<u32>::new()).contains(&set.file)
}

impl BowMotion {
    /// The bow in hand: `set`'s clips from now on, WoW's own for `None`.
    pub(super) fn arm(&mut self, set: Option<&BowSet>) {
        let file = set.map_or(0, |set| set.file);
        if self.file != file {
            *self = Self {
                file,
                ..Self::default()
            };
        }
    }

    fn set(&self) -> Option<&'static BowSet> {
        [&LONGBOW, &SHORTBOW]
            .into_iter()
            .find(|set| set.file == self.file)
    }

    /// A draw begins at `now` and has the string back at `ready_at`; out of a release that still
    /// shows, by the clip made for that.
    pub(super) fn draw(&mut self, now: f32, ready_at: f32, rate: f32) {
        *self = Self {
            file: self.file,
            before: self
                .loosed_at
                .filter(|_| now < self.ends)
                .map(|at| (at, self.rate)),
            drawn_at: Some(now),
            ready_at,
            loosed_at: None,
            rate,
            ends: f32::MAX,
        };
    }

    /// The arrow leaves at `at`, and the release plays `rate` times its own speed.
    pub(super) fn loose(&mut self, at: f32, rate: f32) {
        if let Some(set) = self.set() {
            self.loosed_at = Some(at);
            self.rate = rate;
            self.ends = at + set.release / (FPS * self.rate.max(0.1));
        }
    }

    /// Given up at `now`, whatever it showed: it fades.
    pub(super) fn give_up(&mut self, now: f32) {
        self.ends = self.ends.min(now + FADE_SECONDS);
    }

    /// The clips to lay over the body, in order.
    pub(super) fn layers(&self, now: f32) -> [Option<Layer>; 2] {
        let (Some(set), Some(drawn)) = (self.set(), self.drawn_at.filter(|_| now < self.ends))
        else {
            return [None, None];
        };
        let layer = |anim: u32, frame: f32| Layer {
            clip: clip_id(set.file, anim),
            frame,
            weight: 1.0,
            looping: anim == HOLD,
        };
        let release = |at: f32, rate: f32| {
            let frame = (now - at) * FPS * rate;
            layer(RELEASE, frame.clamp(0.0, set.release))
        };
        let pull = (now - drawn) / (self.ready_at - drawn).max(0.001);
        let draw = layer(
            if self.before.is_some() {
                CHAIN_DRAW
            } else {
                DRAW
            },
            set.draw * pull.clamp(0.0, 1.0),
        );
        let hold = layer(HOLD, ((now - self.ready_at) * FPS).max(0.0) % HOLD_FRAMES);
        let ready = now >= self.ready_at;
        let (turned, old, new) = match self.loosed_at.filter(|&at| now >= at) {
            Some(at) => (
                at,
                Some(if ready { hold } else { draw }),
                release(at, self.rate),
            ),
            None if ready => (self.ready_at, Some(draw), hold),
            None => (drawn, self.before.map(|(at, rate)| release(at, rate)), draw),
        };
        let born = if self.before.is_some() {
            1.0
        } else {
            ease((now - drawn) / FADE_SECONDS)
        };
        let weight = born * ease((self.ends - now) / FADE_SECONDS);
        blended(old, new, weight, ease((now - turned) / CROSS_SECONDS))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_bow_draws_holds_and_chains() {
        assert_eq!(bow_set(2400).file, 51);
        assert_eq!(bow_set(2500).file, 44);
        assert_eq!(ranged_bank(Some((ITEM_CLASS_WEAPON, BOW))), 14);
        assert_eq!(ranged_bank(Some((ITEM_CLASS_WEAPON, CROSSBOW))), 16);
        assert_eq!(ranged_bank(None), 0);

        let top = |motion: &BowMotion, now: f32| {
            let layer = motion.layers(now)[1].expect("shown");
            (layer.clip, layer.frame, layer.weight)
        };
        let near = |a: f32, b: f32| assert!((a - b).abs() < 0.02, "{a} is not {b}");

        // Drawn at 10 s, the string back at 10.8 s, whatever the clip's own length.
        let mut bow = BowMotion::default();
        bow.arm(Some(&LONGBOW));
        assert_eq!(bow.layers(10.0), [None, None]);
        bow.draw(10.0, 10.8, 1.0);
        let (clip, frame, _) = top(&bow, 10.4);
        assert_eq!(clip, 44_036_010);
        near(frame, 15.0);
        near(top(&bow, 10.7999).1, 30.0);
        // Held, it loops and never stands still.
        let (clip, frame, weight) = top(&bow, 11.8);
        assert_eq!(clip, 44_036_020);
        near(frame, 30.0);
        near(weight, 1.0);
        near(top(&bow, 13.8).1, 30.0);

        // The arrow leaves at 14 s, on the release's first frame, and the string holds until then.
        bow.loose(14.0, 1.0);
        assert_eq!(top(&bow, 13.99).0, 44_036_020);
        let (clip, frame, _) = top(&bow, 14.0);
        assert_eq!((clip, frame), (44_036_000, 0.0));
        let (next, dodge) = LONGBOW.recovery(14.0, 1.0);
        near(next, 14.667);
        near(dodge, 14.867);

        // A press in the recovery is kept, and begins the next draw when it may.
        let keep = crate::input::kept_cast;
        let (begins, wish) = keep(true, false, None, 14.2);
        assert!(!begins);
        let (begins, wish) = keep(false, next <= 14.6, wish, 14.6);
        assert!(!begins);
        assert!(keep(false, true, wish, next).0);
        bow.draw(next, next + 0.8, 1.0);
        let [old, new] = bow.layers(next + 0.03);
        assert_eq!(old.map(|layer| layer.clip), Some(44_036_000));
        assert_eq!(new.map(|layer| layer.clip), Some(44_036_011));

        // Given up, it fades; the next one starts from the stance.
        bow.give_up(15.0);
        assert_eq!(bow.layers(15.0 + FADE_SECONDS), [None, None]);
        bow.draw(16.0, 16.8, 1.0);
        assert_eq!(top(&bow, 16.2).0, 44_036_010);
    }
}
