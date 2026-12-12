//! What the weapon skill's key does for an archer and a caster (owner, 2026-12-12: "polish them
//! more and bring new features"), and the two things their shots and casts share: the perfect
//! release and the quick start out of a roll.
//!
//! - **Mighty Shot** ([`MIGHTY`]): a slow bow's, a crossbow's and a gun's. The key draws, and one
//!   heavy, flat, fast shot leaves once the draw is full; held on, the key holds it.
//! - **Barrage** ([`BARRAGE`]): a fast bow's. The key looses a run of quick arrows.
//! - **Flurry** ([`FLURRY`]): a thrown weapon's. The key throws three, one right after another.
//! - **Terra Magica** ([`SIGIL`]): a catalyst's whose weapon has no skill of its own (and a drawn
//!   wand's). A sigil under the caster strengthens the spells cast from on it.
//!
//! [`super::ranged`] draws and looses the Arts, [`super::catalyst`] lays the sigil. Each is paid for
//! at the server (`RUSTWRATH_SOULS.ARTS`, `C.lay_sigil`), which answers as it does a weapon skill
//! (`SKILL <id> OK|NO`), so the skill chip shows them.
//!
//! - **The perfect release**: a bow loosed within [`PERFECT_SECONDS`] of its full draw, or a spell
//!   let go so that it leaves as close behind its cast time, is worth more. The reticle's ticks turn
//!   green for that moment.
//! - **Out of a roll** a draw and a cast's start run [`ROLL_BOOST`] times as fast.

use super::bow_motion::bow_set;
use super::ranged::{BOW, CROSSBOW, GUN, ITEM_CLASS_WEAPON, THROWN};
use benilla_app::live::{set_var, var};

/// The ids the server answers these by, clear of the weapon skills' own.
pub(super) const MIGHTY: u32 = 9001;
pub(super) const BARRAGE: u32 = 9002;
pub(super) const SIGIL: u32 = 9003;
pub(super) const FLURRY: u32 = 9004;
/// The shots of a Barrage and a Flurry (the server's `ARTS.barrage.shots`, `ARTS.flurry.shots`).
const BARRAGE_SHOTS: u32 = 5;
const FLURRY_SHOTS: u32 = 3;
/// One of their draws takes this long, and the next begins this long after a shot leaves, seconds:
/// past the server's pace for them between the two (`pace_ms`).
const BARRAGE_DRAW_SECONDS: f32 = 0.22;
const FLURRY_DRAW_SECONDS: f32 = 0.25;
pub(super) const VOLLEY_GAP_SECONDS: f32 = 0.06;
/// Mighty Shot's arrow leaves this many times as fast, and falls this share as much.
pub(super) const MIGHTY_FLIGHT: (f32, f32) = (1.35, 0.35);
/// How long past its full draw, or its cast time, a release is a perfect one.
pub(super) const PERFECT_SECONDS: f32 = 0.25;
/// A draw or a cast begun this soon after a roll lets the body go starts this much faster.
const ROLL_BOOST: f32 = 1.5;
const ROLL_SECONDS: f32 = 0.35;
/// The draw's clips play no faster than this many times their speed.
const BOOST_MAX: f32 = 5.0;

benilla_app::live_state! {
    /// The Art whose shots are being loosed: `id` 0 for none, `left` its shots still to come, and
    /// whether the server refused it.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub(super) struct Art {
        pub(super) id: u32,
        pub(super) left: u32,
        pub(super) refused: bool,
    }
}

const ART: &str = "souls.bow_art";
/// Live-store name of whether the press that the next draw answers was the skill key's (`bool`).
const ASKED: &str = "souls.bow_art.asked";
/// Live-store name of the Art of the ranged weapon drawn (`u32`), 0 for none.
const OFFERED: &str = "souls.bow_art.offered";
/// Live-store name of how much faster the running draw plays (`f32`).
const BOOST: &str = "souls.bow_art.boost";
/// Live-store name of when a dodge last held the body (`f32`, seconds).
const DODGED: &str = "souls.dodged_at";
/// Live-store name of when a release was last a perfect one (`f32`, seconds).
const PERFECT_AT: &str = "souls.perfect_at";

/// The Art of the ranged weapon `ranged` (its `(class, subclass)`) that attacks every `delay_ms`;
/// 0 for none.
pub(super) fn art_of(ranged: Option<(u8, u8)>, delay_ms: Option<u32>) -> u32 {
    match ranged {
        Some((ITEM_CLASS_WEAPON, BOW)) if bow_set(delay_ms.unwrap_or(u32::MAX)).quick() => BARRAGE,
        Some((ITEM_CLASS_WEAPON, BOW | GUN | CROSSBOW)) => MIGHTY,
        Some((ITEM_CLASS_WEAPON, THROWN)) => FLURRY,
        _ => 0,
    }
}

/// Whether the Art `id` looses its shots by itself, one after another.
pub(super) fn volley(id: u32) -> bool {
    matches!(id, BARRAGE | FLURRY)
}

/// What the skill key does in place of the held weapon's own skill: `Some(0)` for nothing, `None`
/// where that skill stands. `ranged`: the ranged weapon is drawn, offering the Art `offered`;
/// `catalyst`: a staff or a drawn wand is in hand; `own`: the melee weapon has a skill.
fn instead(ranged: bool, offered: u32, catalyst: bool, own: bool) -> Option<u32> {
    match (ranged, catalyst) {
        (true, false) => Some(offered),
        (true, true) => Some(SIGIL),
        (false, true) if !own => Some(SIGIL),
        _ => None,
    }
}

/// [`instead`] now.
pub(super) fn stand_in(ranged: bool, own: bool) -> Option<u32> {
    instead(ranged, var(OFFERED, 0_u32), super::catalyst::wielded(), own)
}

/// The drawn weapon's Art, for the key and the chip.
pub(super) fn offer(id: u32) {
    if var(OFFERED, 0_u32) != id {
        set_var(OFFERED, id);
    }
}

/// The name the server knows the Art `id` by.
pub(super) fn name(id: u32) -> &'static str {
    match id {
        MIGHTY => "mighty",
        BARRAGE => "barrage",
        FLURRY => "flurry",
        _ => "end",
    }
}

pub(super) fn current() -> Art {
    var(ART, Art::default())
}

pub(super) fn ask(art: bool) {
    set_var(ASKED, art);
}

/// Begins the Art `offered` when the skill key asked for it, else an ordinary shot.
pub(super) fn begin(offered: u32) -> Art {
    let id = if var(ASKED, false) { offered } else { 0 };
    let art = Art {
        id,
        left: match id {
            0 => 0,
            BARRAGE => BARRAGE_SHOTS,
            FLURRY => FLURRY_SHOTS,
            _ => 1,
        },
        refused: false,
    };
    set_var(ASKED, false);
    set_var(ART, art);
    art
}

pub(super) fn clear() {
    if current() != Art::default() {
        set_var(ART, Art::default());
    }
}

/// The server refused the skill `id`: an Art of that id is given up.
pub(super) fn refuse(id: u32) {
    let art = current();
    if art.id == id && id != 0 {
        set_var(
            ART,
            Art {
                refused: true,
                ..art
            },
        );
    }
}

/// One of the Art's shots was loosed: how many are still to come.
pub(super) fn take() -> u32 {
    let mut art = current();
    art.left = art.left.saturating_sub(1);
    if art.left == 0 {
        art = Art::default();
    }
    set_var(ART, art);
    art.left
}

/// How much faster than the weapon's own rate `rate` a draw plays: a load clip of `load_secs` fits
/// a volley's draw; another runs quicker out of a roll.
fn boost(id: u32, load_secs: f32, rate: f32, rolled: bool) -> f32 {
    let boost = match id {
        BARRAGE => load_secs / (BARRAGE_DRAW_SECONDS * rate.max(0.1)),
        FLURRY => load_secs / (FLURRY_DRAW_SECONDS * rate.max(0.1)),
        _ if rolled => ROLL_BOOST,
        _ => 1.0,
    };
    boost.clamp(1.0, BOOST_MAX)
}

/// [`boost`] for the draw that begins at `now`, kept until the next one.
pub(super) fn start_draw(id: u32, load_secs: f32, rate: f32, now: f32) -> f32 {
    let boost = boost(id, load_secs, rate, out_of_roll(now));
    set_var(BOOST, boost);
    boost
}

/// The draw's hurry is over: its recovery plays at the weapon's own rate.
pub(super) fn settle() {
    set_var(BOOST, 1.0_f32);
}

pub(super) fn boost_now() -> f32 {
    var(BOOST, 1.0_f32)
}

/// A dodge holds the body at `now`.
pub(super) fn dodging(now: f32) {
    set_var(DODGED, now);
}

fn out_of_roll(now: f32) -> bool {
    (0.0..=ROLL_SECONDS).contains(&(now - var(DODGED, f32::NEG_INFINITY)))
}

/// How much faster a cast's start plays at `now`.
pub(super) fn start_boost(now: f32) -> f32 {
    if out_of_roll(now) {
        ROLL_BOOST
    } else {
        1.0
    }
}

/// Whether a release at `at` is a perfect one for what was whole at `whole`.
pub(super) fn perfect(at: f32, whole: f32) -> bool {
    (-0.002..=PERFECT_SECONDS).contains(&(at - whole))
}

/// A perfect release at `now`, for the reticle.
pub(super) fn mark_perfect(now: f32) {
    set_var(PERFECT_AT, now);
}

/// Seconds since the last perfect release.
pub(super) fn since_perfect(now: f32) -> f32 {
    now - var(PERFECT_AT, f32::NEG_INFINITY)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_skill_key_fits_the_weapon() {
        let bow = Some((ITEM_CLASS_WEAPON, BOW));
        assert_eq!(art_of(bow, Some(2000)), BARRAGE);
        assert_eq!(art_of(bow, Some(2900)), MIGHTY);
        assert_eq!(art_of(bow, None), MIGHTY);
        assert_eq!(art_of(Some((ITEM_CLASS_WEAPON, GUN)), Some(1800)), MIGHTY);
        assert_eq!(
            art_of(Some((ITEM_CLASS_WEAPON, THROWN)), Some(1800)),
            FLURRY
        );
        assert!(volley(FLURRY) && volley(BARRAGE) && !volley(MIGHTY) && !volley(0));
        assert_eq!(art_of(Some((ITEM_CLASS_WEAPON, 19)), Some(1500)), 0);
        // Never the sword's skill with a bow drawn; a staff's own skill stands.
        assert_eq!(instead(true, BARRAGE, false, true), Some(BARRAGE));
        assert_eq!(instead(true, 0, false, true), Some(0));
        assert_eq!(instead(true, 0, true, true), Some(SIGIL));
        assert_eq!(instead(false, 0, true, false), Some(SIGIL));
        assert_eq!(instead(false, 0, true, true), None);
        assert_eq!(instead(false, 0, false, false), None);
    }

    #[test]
    fn a_barrage_outruns_the_weapon_and_not_the_server() {
        // A 0.9 s load clip at the weapon's own rate.
        let quick = boost(BARRAGE, 0.9, 1.0, false);
        let draw = 0.9 / quick;
        assert!((draw - BARRAGE_DRAW_SECONDS).abs() < 1e-3, "{draw}");
        // The server takes one of its shots every 200 ms.
        assert!(draw + VOLLEY_GAP_SECONDS > 0.2);
        let throw = 0.9 / boost(FLURRY, 0.9, 1.0, false);
        assert!(throw + VOLLEY_GAP_SECONDS > 0.28, "{throw}");
        // A clip already that short is not slowed.
        assert_eq!(boost(BARRAGE, 0.2, 1.0, false), 1.0);
        assert_eq!(boost(0, 0.9, 1.0, false), 1.0);
        assert_eq!(boost(MIGHTY, 0.9, 1.0, true), ROLL_BOOST);
    }

    #[test]
    fn a_perfect_release_is_a_moment() {
        assert!(!perfect(0.9, 1.0));
        assert!(perfect(1.0, 1.0) && perfect(1.2, 1.0));
        assert!(!perfect(1.3, 1.0));
    }
}
