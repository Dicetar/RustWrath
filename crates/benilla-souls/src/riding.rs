//! Fighting from the saddle (docs/superpowers/specs/2026-12-14-mounted-combat-design.md).
//!
//! The kit carries each weapon type's Elden Ring horseback swings as `Ride…` rows
//! (`benilla_combat_core::ride_name`): the light chain and a heavy down the right side, the same
//! down the left, all with the right-hand weapon. [`super::input`] asks for them while [`riding`],
//! [`super::drive`] leaves the mount to the movement keys, [`super::targets`] reaches for the side
//! the swing goes down ([`struck`]) and [`super::retarget`] lays the upper body over the saddle.

use benilla_combat_core::{ActionId, Kit};

/// Live-store name of riding a ground mount, or a flyer that stands on the ground (`bool`).
const RIDING: &str = "souls.riding";
/// Live-store names of the mount's health and its most as the server last sent them (`u32`; 0 most:
/// no mount).
const MOUNT_HEALTH: &str = "souls.mount.health";
const MOUNT_MAX: &str = "souls.mount.max";
/// ESTIMATE: how far the rider leans out past the blade's own reach, yards (`[live]` `ride_reach`).
pub(super) const REACH_YARDS: f32 = 1.5;
/// A unit this close is under the mount: the swing meets it whichever side it counts as.
const UNDER_YARDS: f32 = 0.5;
/// ESTIMATE: a swing's arc, degrees off the nose: from a little past it on the far side round to
/// behind the rider on its own.
const FAR_DEGREES: f32 = 25.0;
const NEAR_DEGREES: f32 = 135.0;
/// ESTIMATE: the waist turns no further than this to an aim, degrees.
const CHEST_DEGREES: f32 = 110.0;
/// ESTIMATE: how fast it turns, radians a second.
const CHEST_RATE: f32 = 9.0;

/// Whether the player fights from the saddle now (this frame's reading once
/// [`super::input::souls_input`] has run, last frame's before).
pub(super) fn riding() -> bool {
    benilla_app::live::var(RIDING, false)
}

pub(super) fn set_riding(now: bool) {
    if riding() != now {
        benilla_app::live::set_var(RIDING, now);
    }
}

/// The server's `MOUNT <health> <max>`.
pub(super) fn set_mount(health: u32, max: u32) {
    benilla_app::live::set_var(MOUNT_HEALTH, health.min(max));
    benilla_app::live::set_var(MOUNT_MAX, max);
}

/// The share of the mount's health that is left, while there is one to lose and it can be lost.
pub(super) fn mount_health() -> Option<f32> {
    let max = benilla_app::live::var(MOUNT_MAX, 0_u32);
    (max > 0 && riding()).then(|| benilla_app::live::var(MOUNT_HEALTH, 0_u32) as f32 / max as f32)
}

/// What a press asks of a rider.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Press {
    Light,
    /// The light chain down the left side.
    Left,
    /// The heavy, down the `right` side or the left.
    Heavy {
        right: bool,
    },
}

/// The kit row `press` starts, or the running chain's next one. `None` in a kit imported before the
/// horseback swings. The fists have no light one in Elden Ring: theirs is the quick heavy.
pub(super) fn swing(kit: &Kit, running: Option<ActionId>, press: Press) -> Option<ActionId> {
    let named = |name: &str| kit.action_named(name).map(|action| action.id);
    let chain = |prefix: &str| {
        running
            .and_then(|id| kit.action(id))
            .filter(|action| action.name.starts_with(prefix))
            .and_then(|action| action.next_light)
            .or_else(|| named(&format!("{prefix}1")))
    };
    let heavy = |name: &str| named(&format!("{name}Charge")).or_else(|| named(name));
    match press {
        Press::Light => chain("RideLight").or_else(|| named("RideHeavy")),
        Press::Left => chain("RideLeft").or_else(|| named("RideLeftHeavy")),
        Press::Heavy { right: true } => heavy("RideHeavy"),
        Press::Heavy { right: false } => heavy("RideLeftHeavy"),
    }
}

/// The side the kit action `name` swings down.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Side {
    Right,
    Left,
}

/// The side of a horseback swing, `None` for any other action.
pub(super) fn side(name: &str) -> Option<Side> {
    let rest = name.strip_prefix("Ride")?;
    Some(if rest.starts_with("Left") {
        Side::Left
    } else {
        Side::Right
    })
}

/// Whether a swing down `side` meets a unit `off` the nose (radians, left positive) and `distance`
/// yards from the rider: from a little past the nose round to behind the rider on that side.
pub(super) fn struck(side: Side, off: f32, distance: f32) -> bool {
    let own = match side {
        Side::Left => off,
        Side::Right => -off,
    }
    .to_degrees();
    distance <= UNDER_YARDS || (-FAR_DEGREES..=NEAR_DEGREES).contains(&own)
}

/// Whether `source` (`a023_038100`) is a horseback clip, which poses the upper body alone.
pub(super) fn clip(source: &str) -> bool {
    source
        .rsplit_once('_')
        .and_then(|(_, id)| id.parse::<u32>().ok())
        .is_some_and(|id| benilla_combat_core::ride_name(id).is_some())
}

/// The waist's turn after `dt` more seconds, from `angle` toward `gap` (both radians off the
/// mount's line, left positive): no further than a rider can, and never in a jump, so an aim that
/// passes behind the rider swings the chest round over the mount's neck.
pub(super) fn chest(angle: f32, gap: f32, dt: f32) -> f32 {
    let limit = CHEST_DEGREES.to_radians();
    let want = gap.clamp(-limit, limit);
    angle + (want - angle).clamp(-CHEST_RATE * dt, CHEST_RATE * dt)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Each side reaches a little past the nose and well behind, and nothing on the far flank; a
    /// unit under the mount is met by both.
    #[test]
    fn a_swing_meets_its_own_side() {
        let at = |side, degrees: f32| struck(side, degrees.to_radians(), 3.0);
        assert!(at(Side::Right, 0.0) && at(Side::Left, 0.0));
        assert!(at(Side::Right, -90.0) && !at(Side::Right, 90.0));
        assert!(at(Side::Left, 90.0) && !at(Side::Left, -90.0));
        assert!(at(Side::Right, 20.0) && !at(Side::Right, 40.0));
        assert!(at(Side::Left, 130.0) && !at(Side::Left, 150.0));
        assert!(struck(Side::Right, 3.0, 0.2) && struck(Side::Left, -3.0, 0.2));
    }

    #[test]
    fn rows_and_clips_name_their_side() {
        assert_eq!(side("RideLight2"), Some(Side::Right));
        assert_eq!(side("RideHeavyCharge"), Some(Side::Right));
        assert_eq!(side("RideLeft1"), Some(Side::Left));
        assert_eq!(side("RideLeftHeavy"), Some(Side::Left));
        assert_eq!(side("Light1"), None);
        assert!(clip("a023_038100") && clip("a028_039020"));
        assert!(!clip("a023_030000") && !clip("a401_045010") && !clip("stock"));
    }

    /// The waist stops where a rider's does and takes time to get there.
    #[test]
    fn the_waist_turns_so_far_and_so_fast() {
        let limit = CHEST_DEGREES.to_radians();
        let mut angle = 0.0;
        for _ in 0..120 {
            let next = chest(angle, 3.0, 1.0 / 60.0);
            assert!((next - angle).abs() <= CHEST_RATE / 60.0 + 1e-5);
            angle = next;
        }
        assert!((angle - limit).abs() < 1e-4, "{angle}");
        assert!(
            chest(limit, -3.0, 1.0 / 60.0) > 0.0,
            "no jump to the other side"
        );
    }
}
