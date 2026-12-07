//! The soft bones of the reshaped female bodies, swung.
//!
//! `benilla_assets::body_shape` gives a playable female model the shape of her race's bake
//! and appends a bone in each buttock and breast, with the skin that moved most hanging partly
//! on it. This pass writes those bones' locals every frame, after the evaluator and the
//! retarget: each bone hangs on a damped spring from where the body carries it, in world
//! space, so the region lags a start, a stop, a landing and a turn, and settles.
//!
//! `[live]` settings of `souls.toml`, read each frame: `soft_body = false` puts the bones back
//! at rest; `soft_jiggle` scales the swing (0 is none); `body_rear` is the strength of the
//! bake's rear part (1 is the bake, 0 the stock body), which a model takes when it next loads.
//! It is no part of the Souls mode: it runs for every rig that has the bones.

use std::collections::HashMap;
use std::sync::Arc;

use benilla_assets::body_shape::{set_strength, soft_rig, SoftKind, SoftRig};
use benilla_world::rig_anim::{AnimParked, RigPose};
use bevy::math::Affine3A;
use bevy::prelude::*;

use super::SoulsConfig;

/// The playable races, as `benilla_assets::body_shape` names them.
const RACES: [&str; 10] = [
    "human", "orc", "dwarf", "nightelf", "scourge", "tauren", "gnome", "troll", "bloodelf",
    "draenei",
];
/// ESTIMATE: each spring's frequency (Hz) and damping ratio, `[rear, chest]`. The heavier
/// region swings slower; both settle in about three swings.
const HZ: [f32; 2] = [2.6, 3.2];
const DAMPING: [f32; 2] = [0.24, 0.2];
/// ESTIMATE: the furthest a region swings from where it is carried, in its radii.
const REACH: f32 = 0.35;
/// A body carried further than this many radii in one frame was moved, not swung: the spring
/// starts again where it is.
const TELEPORT: f32 = 6.0;
/// The longest step a spring is integrated over, seconds; a longer frame is cut into several.
const STEP: f32 = 1.0 / 120.0;
/// The longest frame the springs follow; past it they would be thrown, not swung.
const LONGEST_FRAME: f32 = 0.1;

/// One bone's spring. The region's point is `off` from where the body carries it, in world
/// axes, moving at `rel` against the carrier: kept relative, because a world position is too
/// coarse a number (a millimetre, 10 000 yards out) to integrate a small swing in.
#[derive(Clone, Copy, Default)]
struct Spring {
    off: Vec3,
    rel: Vec3,
    /// Where the body carried the point last frame, and how fast.
    carried: Vec3,
    carrier: Vec3,
    /// Frames seen since it started, to 2: one gives `carried`, two give `carrier`.
    seen: u8,
}

/// One rig's soft bones and springs.
pub(super) struct SoftBody {
    /// The rig's bone count when its soft bones were looked up.
    bones: usize,
    rig: Option<Arc<SoftRig>>,
    springs: Vec<Spring>,
}

/// Carry a spring from `spring.carried` to `carried` over `dt` seconds. It is pulled to the
/// carried point and damped against the carrier, and what swings it is the carrier's change of
/// velocity alone, so a steady run leaves no lag. It stays within `reach`.
fn swing(spring: &mut Spring, carried: Vec3, dt: f32, hz: f32, damping: f32, reach: f32) {
    if spring.seen == 0 || dt <= 0.0 || !spring.off.is_finite() || !spring.rel.is_finite() {
        *spring = Spring {
            carried,
            seen: 1,
            ..Spring::default()
        };
        return;
    }
    let carrier = (carried - spring.carried) / dt;
    // The first velocity has none before it to have changed from.
    let push = if spring.seen == 1 {
        Vec3::ZERO
    } else {
        (carrier - spring.carrier) / dt
    };
    let omega = std::f32::consts::TAU * hz;
    let steps = (dt / STEP).ceil().max(1.0);
    let h = dt / steps;
    for _ in 0..steps as u32 {
        let pull = -spring.off * (omega * omega) - spring.rel * (2.0 * damping * omega) - push;
        spring.rel += pull * h;
        spring.off += spring.rel * h;
    }
    if spring.off.length() > reach {
        // Against the stop: held at the reach, keeping only the motion along the stop.
        let out = spring.off.normalize();
        spring.off = out * reach;
        spring.rel -= out * spring.rel.dot(out).max(0.0);
    }
    spring.carried = carried;
    spring.carrier = carrier;
    spring.seen = 2;
}

/// Write every soft bone's local: its rest place, swung.
pub(super) fn drive_soft_bodies(
    time: Res<Time>,
    config: Res<SoulsConfig>,
    mut rigs: Query<(Entity, &mut RigPose), Without<AnimParked>>,
    frames: Query<&GlobalTransform>,
    mut bodies: Local<HashMap<Entity, SoftBody>>,
    mut rear: Local<Option<f32>>,
) {
    let on = config.live_flag("soft_body", true);
    let jiggle = config.live_number("soft_jiggle", 1.0).clamp(0.0, 4.0);
    // The rear's strength goes to the loader, which reads it when a model loads.
    let wanted = config.live_number("body_rear", 1.0);
    if *rear != Some(wanted) {
        *rear = Some(wanted);
        for race in RACES {
            set_strength(race, SoftKind::Rear, wanted);
        }
    }
    let dt = time.delta_secs().min(LONGEST_FRAME);
    bodies.retain(|&entity, _| rigs.contains(entity));
    for (entity, mut rig) in &mut rigs {
        let count = rig.locals.len();
        let body = bodies.entry(entity).or_insert_with(|| SoftBody {
            bones: 0,
            rig: None,
            springs: Vec::new(),
        });
        if body.bones != count {
            body.bones = count;
            body.rig = soft_rig(&rig.parents, rig.binds());
            body.springs.clear();
        }
        let Some(soft) = body.rig.clone() else {
            continue;
        };
        body.springs.resize(soft.bones.len(), Spring::default());
        let root = frames
            .get(rig.joints_root)
            .map_or(Affine3A::IDENTITY, GlobalTransform::affine);
        for (bone, spring) in soft.bones.iter().zip(&mut body.springs) {
            let index = usize::from(bone.bone);
            let Some(parent) = usize::try_from(rig.parents[index])
                .ok()
                .filter(|&p| p < index)
            else {
                continue;
            };
            let bind = rig.binds()[index];
            let mut local = Transform::from_translation(bind);
            if on && jiggle > 0.0 {
                let kind = match bone.kind {
                    SoftKind::Rear => 0,
                    SoftKind::Chest => 1,
                };
                // In world space: last frame's model pose and placement carry the region's
                // point, which is a frame late and all a spring needs.
                let carrier = root * rig.model[parent];
                let carried = carrier.transform_point3(bind);
                let radius = carrier.transform_vector3(Vec3::X * bone.radius).length();
                if spring.seen != 0 && carried.distance(spring.carried) > TELEPORT * radius {
                    spring.seen = 0;
                }
                swing(spring, carried, dt, HZ[kind], DAMPING[kind], REACH * radius);
                let swung = carrier.inverse().transform_vector3(spring.off * jiggle);
                // At rest the bone is exactly at rest, so a still body is not posed again.
                if swung.is_finite() && swung.length() >= bone.radius * 1e-3 {
                    local.translation += swung;
                }
            } else {
                spring.seen = 0;
            }
            if rig.locals[index] != local {
                rig.locals[index] = local;
                rig.pose_dirty = true;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRAME: f32 = 1.0 / 60.0;

    fn carry(spring: &mut Spring, carried: Vec3) {
        swing(spring, carried, FRAME, 2.6, 0.24, 0.1);
    }

    #[test]
    fn a_steady_carry_leaves_no_lag() {
        let mut spring = Spring::default();
        let mut carried = Vec3::new(3.0, 1.0, 0.0);
        carry(&mut spring, carried);
        // Carried at 7 yards a second, a run, from the first frame it is seen.
        for _ in 0..120 {
            carried.x += 7.0 * FRAME;
            carry(&mut spring, carried);
            assert!(spring.off.length() < 1e-3, "lags {}", spring.off.length());
        }
    }

    #[test]
    fn a_stop_swings_it_past_within_its_reach_and_it_settles() {
        let mut spring = Spring::default();
        let mut carried = Vec3::ZERO;
        carry(&mut spring, carried);
        for _ in 0..60 {
            carried.x += 7.0 * FRAME;
            carry(&mut spring, carried);
        }
        // The body stops dead: the region carries on forward, no further than its reach.
        let mut furthest = 0.0f32;
        for _ in 0..30 {
            carry(&mut spring, carried);
            furthest = furthest.max(spring.off.x);
            assert!(spring.off.length() <= 0.1 + 1e-5);
        }
        assert!(furthest > 0.02, "swung only {furthest} past the stop");
        for _ in 0..240 {
            carry(&mut spring, carried);
        }
        assert!(spring.off.length() < 1e-3, "still swinging");
    }

    #[test]
    fn a_long_frame_is_stepped_and_stays_finite() {
        let mut spring = Spring::default();
        swing(&mut spring, Vec3::ZERO, 0.1, 3.2, 0.2, 0.1);
        swing(&mut spring, Vec3::new(0.5, 0.0, 0.0), 0.1, 3.2, 0.2, 0.1);
        swing(&mut spring, Vec3::new(0.5, 0.0, 0.0), 0.1, 3.2, 0.2, 0.1);
        assert!(spring.off.is_finite() && spring.rel.is_finite());
        assert!(spring.off.length() <= 0.1 + 1e-5);
    }
}
