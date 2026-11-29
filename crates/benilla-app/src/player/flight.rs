//! Flight: a mover the server lets fly (`SMSG_MOVE_SET_CAN_FLY`, a flying mount or form) takes
//! off into free 3D movement, the swim mover without its water. 12340's rules:
//!
//! - Space with `CAN_FLY` starts flight wherever the body is, ground included, instead of jumping
//!   (`Script_JumpOrAscendStart` `0x005FBF80` calls `OnFlightLocal(1)`); `StartFlight`
//!   (`0x00989890`) refuses only a pending root.
//! - A fall more than 1.5 yd above the ground, not still rising from a jump, turns into flight
//!   (`CGUnit_C::UpdateFlightStatus` `0x0073A890`).
//! - A flyer under 1.5 yd for 2 s after the last take-off lands (the same function), and so does
//!   one that enters swimmable water (`StartSwim` clears `FLYING`) or loses `CAN_FLY`
//!   (`MOVEEVENT_UNSET_CAN_FLY`, `Movement.cpp:5099`), each through `StopFlying` (`0x0098C240`),
//!   which drops the climb and the pitch and starts a fall.
//! - Space held climbs and X held descends at 45° (`PlotAscendDescend` `0x00987700`); the
//!   Wrath bindings route those keys to the pitch bits ([`crate::bindings`]), which flight reads
//!   as the climb (`CGInputControl::AscendDescendPlayer` `0x005FACE0`) instead of pitching.
//!
//! Take-off and landing send `CMSG_MOVE_SET_FLY`, the climb `MSG_MOVE_START_ASCEND`,
//! `START_DESCEND` and `STOP_ASCEND` ([`super::movement_net`]). Deviation: the 2 s landing grace
//! runs from every take-off; the reference stamps it only for its automatic ones, so a Space
//! take-off held low would land at once.

use avian3d::prelude::*;
use bevy::prelude::*;

use super::{Player, CAPSULE_HEIGHT, SKIN_WIDTH};

/// The stock flight speed (yd/s), AzerothCore `baseMoveSpeed[MOVE_FLIGHT]`, until the server's
/// speeds arrive.
pub(super) const FLIGHT_SPEED: f32 = 7.0;
/// The stock backward flight speed (yd/s), `baseMoveSpeed[MOVE_FLIGHT_BACK]`.
pub(super) const FLIGHT_BACK_SPEED: f32 = 4.5;

/// The height above the ground (yd) between flying and walking (`UpdateFlightStatus`'s 1.5).
const FLIGHT_HEIGHT: f32 = 1.5;
/// How long a fresh flight is kept before a low flyer lands (s): `UpdateFlightStatus`'s 2000 ms.
pub(super) const LANDING_GRACE: f32 = 2.0;

/// Whether no ground lies within [`FLIGHT_HEIGHT`] under the feet at `feet`: the capsule swept
/// that far down hits nothing.
pub(super) fn high_above_ground(
    world: &benilla_world::collision::WorldCollision<'_, '_>,
    capsule: &Collider,
    feet: Vec3,
) -> bool {
    let center = feet + Vec3::Y * (CAPSULE_HEIGHT * 0.5);
    world
        .cast_body(capsule, center, Vec3::NEG_Y * FLIGHT_HEIGHT, SKIN_WIDTH)
        .is_none()
}

/// The keys flight reads this frame: Space held (ascend) and X held (descend).
#[derive(Clone, Copy, Default)]
pub(super) struct ClimbKeys {
    pub ascend: bool,
    pub descend: bool,
}

/// One frame of the flight status, before the mover: take-off (consuming the Space press it
/// answers), landing, and the climb. `high` sweeps for ground under the feet, run only when a rule
/// needs it. `swimming` is this frame's swim latch; `now` is `Time::elapsed_secs`.
pub(super) fn update(
    player: &mut Player,
    want_jump: &mut bool,
    swimming: bool,
    keys: ClimbKeys,
    high: impl Fn() -> bool,
    now: f32,
) {
    if player.flying {
        // Water takes the body, and a revoked grant drops it: neither sends `SET_FLY`, as
        // `START_SWIM` and the can-fly ack carry the change.
        if swimming || !player.modes.can_fly {
            land(player, false);
            return;
        }
        if now - player.flight_since > LANDING_GRACE && !high() {
            land(player, true);
            return;
        }
        player.climb = i8::from(keys.ascend) - i8::from(keys.descend);
        // Flying, Space climbs; it never jumps.
        *want_jump = false;
        return;
    }
    if !player.modes.can_fly || swimming || player.modes.rooted {
        return;
    }
    let rising = player.airborne_since.is_some() && player.vel_y > 0.0;
    let falling_high = player.airborne_since.is_some() && !rising && high();
    if *want_jump || falling_high {
        *want_jump = false;
        take_off(player, now);
        player.climb = i8::from(keys.ascend) - i8::from(keys.descend);
    }
}

/// `StartFlight` (`0x00989890`): `FLYING` replaces any fall, the arc ends without a landing, and
/// the take-off owes `SET_FLY`.
fn take_off(player: &mut Player, now: f32) {
    player.flying = true;
    player.flight_since = now;
    player.flight_send = true;
    player.airborne_since = None;
    player.fall_far = false;
    player.vel_y = 0.0;
}

/// `StopFlying` (`0x0098C240`): the climb and the pitch go and the walk mover falls from rest;
/// `send` owes `SET_FLY` (the landing), not on the silent stops.
pub(super) fn land(player: &mut Player, send: bool) {
    player.flying = false;
    player.climb = 0;
    player.mover_pitch = 0.0;
    player.pitch_keys = None;
    player.flight_send |= send;
}

/// The flight bits of this frame's flag word: `FLYING` in place of the swim mover's `SWIMMING`,
/// and the climb.
pub(super) fn wire_flags(player: &Player, flags: u32) -> u32 {
    use crate::creature_anim::move_flags as f;
    if !player.flying {
        return flags;
    }
    let mut out = (flags & !f::SWIMMING) | f::FLYING;
    match player.climb.signum() {
        1 => out |= f::ASCENDING,
        -1 => out |= f::DESCENDING,
        _ => {}
    }
    out
}

/// The 45° climb stroke (`PlotAscendDescend`): the level direction of travel and the vertical
/// share `0.7071` each of `speed`; `None` when not climbing.
pub(super) fn climb_stroke(player: &Player, level: Vec3, speed: f32) -> Option<Vec3> {
    if !player.flying || player.climb == 0 {
        return None;
    }
    let share = std::f32::consts::FRAC_1_SQRT_2 * speed;
    let up = f32::from(player.climb);
    Some(level.normalize_or_zero() * share + Vec3::Y * (up * share))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::creature_anim::move_flags as f;

    fn flyer() -> Player {
        Player {
            modes: super::super::state::MoveModes {
                can_fly: true,
                ..Default::default()
            },
            ..Default::default()
        }
    }

    /// Space with `CAN_FLY` takes off instead of jumping; without it, it jumps.
    #[test]
    fn space_takes_off_only_with_the_grant() {
        let mut p = flyer();
        let mut jump = true;
        update(
            &mut p,
            &mut jump,
            false,
            ClimbKeys::default(),
            || false,
            10.0,
        );
        assert!(p.flying && !jump && std::mem::take(&mut p.flight_send));

        let mut walker = Player::default();
        let mut jump = true;
        update(
            &mut walker,
            &mut jump,
            false,
            ClimbKeys::default(),
            || true,
            10.0,
        );
        assert!(!walker.flying && jump, "no grant: the press is a jump");
    }

    /// A fall high above the ground becomes flight; a jump still rising does not.
    #[test]
    fn a_high_fall_takes_off_but_a_rising_jump_does_not() {
        let mut p = flyer();
        p.airborne_since = Some(1.0);
        p.vel_y = 4.0;
        let mut jump = false;
        update(&mut p, &mut jump, false, ClimbKeys::default(), || true, 2.0);
        assert!(!p.flying, "still rising from the jump");
        p.vel_y = -3.0;
        update(
            &mut p,
            &mut jump,
            false,
            ClimbKeys::default(),
            || false,
            2.0,
        );
        assert!(!p.flying, "under 1.5 yd: a short drop lands");
        update(&mut p, &mut jump, false, ClimbKeys::default(), || true, 2.0);
        assert!(p.flying && p.airborne_since.is_none());
    }

    /// A low flyer lands after the grace, water ends flight silently, and the climb rides the
    /// wire as ASCENDING/DESCENDING with FLYING in place of SWIMMING.
    #[test]
    fn landing_climb_and_the_flag_word() {
        let mut p = flyer();
        let mut jump = true;
        let up = ClimbKeys {
            ascend: true,
            descend: false,
        };
        update(&mut p, &mut jump, false, up, || false, 10.0);
        p.flight_send = false;
        update(&mut p, &mut jump, false, up, || false, 11.0);
        assert!(p.flying, "inside the grace");
        assert_eq!(
            wire_flags(&p, f::SWIMMING | f::FORWARD | f::CAN_FLY),
            f::FORWARD | f::CAN_FLY | f::FLYING | f::ASCENDING
        );
        let stroke = climb_stroke(&p, Vec3::X, 2.0).unwrap();
        assert!((stroke.y - std::f32::consts::SQRT_2).abs() < 1e-5);
        update(
            &mut p,
            &mut jump,
            false,
            ClimbKeys::default(),
            || false,
            12.5,
        );
        assert!(
            !p.flying && p.flight_send,
            "low after the grace: lands and says so"
        );

        let mut q = flyer();
        let mut jump = true;
        update(&mut q, &mut jump, false, ClimbKeys::default(), || true, 0.0);
        q.flight_send = false;
        update(&mut q, &mut jump, true, ClimbKeys::default(), || true, 0.1);
        assert!(
            !q.flying && !q.flight_send,
            "water ends flight with no SET_FLY"
        );
    }
}
