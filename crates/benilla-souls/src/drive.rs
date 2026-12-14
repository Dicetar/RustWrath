//! What the Souls mode asks of the player controller each frame ([`SoulsDrive`]):
//!
//! - **Root motion.** The running kit action's root motion (`motion_at`, cumulative left/forward
//!   metres) is followed as a debt: each frame adds the action's own displacement since the last
//!   frame and subtracts what the body actually moved along the facing. The controller is then
//!   driven by the sign of the debt on each axis, at the debt's own pace
//!   ([`SoulsDrive::speed`]): the frame covers what the clip moved, which keeps the predicted
//!   body where the animation puts it without a teleport, so the server sees ordinary movement.
//!   An attack's step is no faster than a run ([`step_pace`]); a roll's is, so it carries its
//!   whole distance while it plays. Until the action's movement cancel, with no debt, the axes
//!   are held at zero: the body does not walk out of an attack. Held movement past the cancel
//!   releases the action. Airborne frames owe nothing: the jump arc, not the action, moves the
//!   body there.
//! - **Unit collision** (`unit_collision`, ER controls on). WoW has no unit-to-unit collision, so
//!   an attack's forward root motion would carry the body through the enemy it hits. The
//!   attackable units near the body are handed to the controller, which slides the mover round
//!   them ([`crate::player::bodies`]), and an attack's forward debt stops at contact with the
//!   nearest one ahead ([`body_gap`]), so it is dropped rather than run against the body: a
//!   string of swings stays at arm's length. A roll's debt is not cut; the mover still stops it.
//! - **Turn lock.** Inside the kit's no-turn windows the facing is held where it was.
//! - **Turn rate.** Inside the kit's turn-rate windows the controller caps the frame's turn at the
//!   window's degrees a second, so an attack tracks a target only so fast.
//! - **Lock-on.** With a lock, the facing follows the target's bearing and the turn keys strafe;
//!   under the free camera the camera swings round behind the body toward the target too. A
//!   sprint and a roll are not held to that: the body turns to the direction the keys name and
//!   runs or rolls that way, the camera staying on the target (owner, 2026-12-06: "roll and
//!   sprint must be always in the pressed movement direction"). The same under the ranged
//!   stance's aim.
//! - **Riding** ([`super::riding`]). A swing, a shot or a cast in the saddle asks nothing of the
//!   mount: no root motion, no turn lock and no turn to the aim or the lock. It goes where the
//!   movement keys point, and the rider's chest turns instead ([`super::retarget`]).
//! - **Free camera** ([`super::ErControls`]). The camera orbits on its own and movement is
//!   camera-relative: the held keys name a bearing off the camera, the body turns toward it (fast,
//!   not instantly) and runs forward. An action's first frames snap the facing to that bearing, so
//!   a roll or a swing goes where the stick points; after them the kit's turn-rate windows (else
//!   [`FREE_TRACK_DEGREES`]) let it track.
//!
//! Off (or with no kit table), the drive is the default: the controller runs its stock path.

use benilla_combat_core::{ActionKind, KitAction, Milli};
use bevy::prelude::*;

use super::{
    current_kit, in_window, running_action, souls_on, ErControls, SoulsConfig, SoulsState,
    YARDS_PER_METRE,
};
use crate::bindings::{BindingsState, Input};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::player::camera::FlyCam;
use crate::player::{Player, SoulsDrive};
use crate::target::RelationWorld;
pub(super) use benilla_app::souls::DriveTrack;

/// An attack's step moves at its clip's pace too ([`step_pace`]): the frame covers exactly what
/// is owed, so nothing overshoots and the deadband only keeps float noise from moving the body.
/// Chased at the run speed past a quarter-yard deadband, as it was, the body stood still while
/// the debt built and then covered it in a frame or two at seven yards a second: every stepping
/// swing moved in jolts, and the camera with it.
const STEP_DEADBAND_YARDS: f32 = 0.01;
/// An attack's step is no faster than this, yards a second: the stock run speed, so the wire
/// shows nothing a run would not. A debt past it is carried over the next frames.
const STEP_SPEED_CAP: f32 = 7.0;
/// Live-store name of how far the camera has moved over the shoulder for the bow's aim, 0 to 1
/// (`f32`).
const AIM_BLEND: &str = "souls.aim_blend";
/// The shoulder camera eases in and out over this long.
const AIM_BLEND_SECONDS: f32 = 0.18;
/// ESTIMATE: aiming, the camera's orbit centre sits this far to the right of the body and this
/// far up, yards.
const AIM_SHOULDER_YARDS: f32 = 0.7;
const AIM_RISE_YARDS: f32 = 0.2;
/// Live-store name of the yaw a roll begun under a lock or an aim is held to (`Option<f32>`): the
/// direction its keys named when it began. Not a [`DriveTrack`] field, which would be a new
/// layout for a value already held.
const ROLL_YAW: &str = "souls.roll_yaw";
/// A roll moves at its own pace, so it chases its debt this close without overshooting it.
const ROLL_DEADBAND_YARDS: f32 = 0.03;
/// A roll's speed never exceeds this, yards a second (a blocked roll's debt does not fling it).
const ROLL_SPEED_CAP: f32 = 40.0;
/// The shortest frame a roll's pace divides by, seconds.
const MIN_FRAME_SECONDS: f32 = 0.001;
/// A frame's displacement above this is a teleport or a correction, not movement to count.
const TELEPORT_YARDS: f32 = 5.0;
/// A body blocks the lunge only inside this arc off the facing, radians either side.
const BODY_ARC: f32 = std::f32::consts::FRAC_PI_3;
/// Under the free camera the body turns toward the run's bearing this fast, degrees a second.
const FREE_TURN_DEGREES: f32 = 720.0;
/// An action's facing snaps to the held bearing through its first frames (kit milli-frames).
const FREE_SNAP_FRAMES: Milli = Milli(3000);
/// An action with no turn-rate window of its own tracks the held bearing this fast.
const FREE_TRACK_DEGREES: f32 = 240.0;

/// The facing's forward and left in Bevy axes for yaw `yaw`.
fn basis(yaw: f32) -> (Vec3, Vec3) {
    let forward = Vec3::new(-yaw.sin(), 0.0, -yaw.cos());
    let left = Vec3::new(-yaw.cos(), 0.0, yaw.sin());
    (forward, left)
}

/// The Bevy yaw that faces along `direction`.
pub(super) fn yaw_toward(direction: Vec3) -> f32 {
    f32::atan2(-direction.x, -direction.z)
}

/// The controller axes (forward, strafe right) and speed, yards a second, that cover an attack's
/// `debt` (left, forward yards) in a frame of `dt` seconds: the step moves at the pace its clip
/// moves, no faster than [`STEP_SPEED_CAP`]. With both axes owed, the frame runs the diagonal as
/// far as the smaller debt, so neither axis overshoots and the larger one finishes alone.
fn step_pace(debt: Vec2, dt: f32) -> ((i32, i32), f32) {
    let forward = chase_within(debt.y, STEP_DEADBAND_YARDS);
    let left = chase_within(debt.x, STEP_DEADBAND_YARDS);
    let owed = match (forward != 0, left != 0) {
        (true, true) => debt.x.abs().min(debt.y.abs()) * std::f32::consts::SQRT_2,
        (true, false) => debt.y.abs(),
        (false, true) => debt.x.abs(),
        (false, false) => 0.0,
    };
    // Right is positive on the controller's strafe axis; the debt's x is left.
    ((forward, -left), (owed / dt).min(STEP_SPEED_CAP))
}

/// The axis toward a debt outside `deadband`.
fn chase_within(debt: f32, deadband: f32) -> i32 {
    if debt > deadband {
        1
    } else if debt < -deadband {
        -1
    } else {
        0
    }
}

/// Write the frame's [`SoulsDrive`] for the controller.
#[allow(clippy::too_many_arguments)]
pub(super) fn drive_controller(
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    mut playback: ResMut<CombatPlaybackState>,
    bindings: Res<BindingsState>,
    er: Res<ErControls>,
    link: Res<super::server::SoulsLink>,
    time: Res<Time>,
    cams: Query<&FlyCam>,
    targets: Query<&GlobalTransform>,
    relations: RelationWorld,
    units: super::targets::Units,
    mut souls: ResMut<SoulsState>,
    mut player: ResMut<Player>,
    framing: Res<super::controls::CameraFraming>,
) {
    if !souls_on(&view) {
        benilla_app::live::set_var(benilla_app::souls::bolts::SQUARE_BODY, false);
        benilla_app::live::set_var(benilla_app::souls::server::STANCE_WALK, false);
        if player.souls != SoulsDrive::default() {
            player.souls = SoulsDrive::default();
        }
        if !player.unit_bodies.is_empty() {
            player.unit_bodies.clear();
        }
        return;
    }
    let features = config.features;
    let riding = super::riding::riding();
    // Unit collision, with the ER controls only: the attackable bodies near us, for the mover
    // and for the lunge's stop below.
    let collide = features.unit_collision && er.active();
    let bodies: Vec<(Vec3, f32)> = if collide {
        let me = player.pos;
        units
            .iter()
            .filter(|(_, _, _, at)| {
                (at.translation() - me).xz().length() < crate::player::bodies::GATHER_YARDS
            })
            .filter(|(_, guid, store, _)| super::targets::attackable(&relations, guid.0, store))
            .map(|(_, _, store, at)| (at.translation(), store.0.unit_bounding_radius()))
            .collect()
    } else {
        Vec::new()
    };
    if player.unit_bodies != bodies {
        player.unit_bodies = bodies;
    }
    let mut drive = SoulsDrive {
        active: true,
        free_camera: er.active() && er.free_camera,
        orbit: er.hides_cursor(),
        // The ground mount's double jump ([`super::input`] decides `mount_moves`).
        air_jump: souls.mount_moves,
        // The framing keys' offset, under the ER layout only.
        cam_offset: if er.active() {
            framing.offset
        } else {
            Vec2::ZERO
        },
        ..SoulsDrive::default()
    };

    // Lock-on: face the target, the turn keys strafe.
    // In the ranged stance the lock only names the enemy the shots go to (owner, 2026-12-06:
    // the player keeps the camera, and the lock holds while the body turns and the camera
    // looks away): the camera is not turned to it, and the body runs freely until a draw is
    // held, which turns it to the target so the arrow leaves the way it faces. The
    // `ranged_lock_steers` `[live]` switch gives the melee lock's hold back.
    let drawing = souls.ranged && super::ranged::drawing();
    let lock_steers = !souls.ranged || config.live_flag("ranged_lock_steers", false);
    let mut locked_on = false;
    // The line the held keys are read off while the body is held on a target or an aim: the
    // camera's under the free camera (what the screen shows), else the line to the target.
    let mut stance_line: Option<f32> = None;
    if features.lock_on && (lock_steers || drawing) {
        if let Some(target) = souls.lock.and_then(|entity| targets.get(entity).ok()) {
            let to = target.translation() - player.pos;
            if to.x * to.x + to.z * to.z > 0.01 {
                let bearing = yaw_toward(to);
                // Riding, the lock holds the camera alone.
                if !riding {
                    drive.face = Some(bearing);
                }
                if drive.free_camera && lock_steers {
                    drive.cam_yaw = Some(bearing);
                }
            }
            if !riding {
                drive.turn_keys_strafe = true;
                locked_on = true;
                stance_line = match cams.single() {
                    Ok(cam) if drive.free_camera => Some(cam.yaw()),
                    _ => drive.face,
                };
            }
        }
    }
    // The ranged stance's aim (the guard bind held, `ranged::AIMING`): without a lock the body
    // faces the camera's line and the movement keys strafe, as an Elden Ring bow's aim does.
    // Not aiming, the body runs freely with the bow in hand.
    let aiming = souls.ranged && benilla_app::live::var(super::ranged::AIMING, false);
    // The camera moves over the shoulder while aiming, eased both ways, so the body is not in
    // front of the reticle. `[live]` `aim_shoulder` and `aim_rise`, yards.
    let aim_blend = benilla_app::live::with_var::<f32, _>(AIM_BLEND, |blend| {
        let step = time.delta_secs() / AIM_BLEND_SECONDS;
        *blend = if aiming {
            (*blend + step).min(1.0)
        } else {
            (*blend - step).max(0.0)
        };
        *blend
    });
    if er.active() && aim_blend > 0.0 {
        drive.cam_offset += Vec2::new(
            config.live_number("aim_shoulder", AIM_SHOULDER_YARDS),
            config.live_number("aim_rise", AIM_RISE_YARDS),
        ) * aim_blend;
    }
    // A draw from the hip turns the body to the camera's line as well: the assist zone is at
    // the screen's centre, and the arrow leaves the way the body faces.
    // So does a spell thrown ahead: it leaves along that line too.
    let casts = super::cast_action::aims(time.elapsed_secs());
    if (aiming || drawing || casts) && !riding && !locked_on && drive.free_camera {
        if let Ok(cam) = cams.single() {
            drive.face = Some(cam.yaw());
            drive.turn_keys_strafe = true;
            locked_on = true;
            stance_line = Some(cam.yaw());
        }
    }
    // Aiming, and while a shot or a cast shows, the body stays on its line and side steps, where a
    // strafe otherwise turns it a quarter and the arms follow only half the way back. Only the
    // Elden Ring gaits have side steps to walk with.
    let secs = time.elapsed_secs();
    let posed = aiming
        || drawing
        || super::bow_motion::current().shows(secs)
        || super::cast_action::current()
            .layers(secs)
            .iter()
            .any(Option::is_some);
    let gaits = features.retarget && features.retarget_locomotion;
    benilla_app::live::set_var(
        benilla_app::souls::bolts::SQUARE_BODY,
        gaits && posed && !riding,
    );
    // Where the held keys point off that line: a sprint runs there and a roll goes there.
    let stance_bearing = stance_line.and_then(|line| run_bearing(&bindings, line));

    // The free camera's run: the bearing the held keys name off the camera, without a lock.
    let free_bearing = cams
        .single()
        .ok()
        .filter(|_| drive.free_camera && !locked_on)
        .and_then(|cam| run_bearing(&bindings, cam.yaw()));
    let free_turn = FREE_TURN_DEGREES.to_radians();

    let running = current_kit(&kit, &profiles).and_then(|kit| running_action(kit, &playback));
    // Under the free camera, and on a held line (a lock, an aim, a draw), the turn keys move as
    // well: without the line's bearing a side step with A or D counted as standing, and the body
    // slid on a cast's planted legs.
    let movement_held = [
        Input::MoveForward,
        Input::MoveBackward,
        Input::StrafeLeft,
        Input::StrafeRight,
    ]
    .into_iter()
    .any(|input| bindings.pressed(input))
        || free_bearing.is_some()
        || stance_bearing.is_some();
    benilla_app::live::set_var(super::cast_action::KEYS_MOVE, movement_held);
    let stance_held = running.is_some_and(|(_, action, _)| super::skill::holds(action.id.0));
    benilla_app::live::set_var(benilla_app::souls::server::STANCE_WALK, stance_held);
    let released = movement_held
        && !stance_held
        && !riding
        && running.is_some_and(|(_, action, frame)| {
            action.cancel.movement.is_some_and(|from| frame >= from)
        });
    if released {
        // Elden Ring: moving in the movement cancel ends the recovery outright, so locomotion
        // plays at once instead of the rest of the swing sliding along the ground.
        let now = playback.ticks_at();
        if let Some(engine) = playback.engine.as_mut() {
            if let Err(error) = engine.release(now) {
                warn!("souls drive: the movement cancel did not end the action: {error}");
            }
        }
    }
    // The player's own cast or channel plants the feet, unless the server holds a walking cast
    // (`WALKCAST 1`, S03-01): then the keys move at a walk (`player::walk`).
    let planted = super::catalyst::plants(riding) && !super::catalyst::walkcast();
    // A cast never holds the legs: with the keys held its row asks nothing of the body, which
    // walks as it would with no action (owner: casting while walking stays). Standing, the clip's
    // own step moves it, below. Nor does a stance Ash held: its key keeps the stance, the movement
    // keys walk.
    // Nor does anything done in the saddle hold the mount.
    let walks = riding
        || (movement_held
            && (stance_held
                || running.is_some_and(|(_, action, _)| {
                    super::cast_action::is_cast_row(&action.name)
                })));
    let Some((instance, action, frame)) = running.filter(|_| !walks) else {
        souls.drive = DriveTrack::default();
        if let Some(bearing) = free_bearing {
            free_run(&mut drive, bearing, free_turn);
        } else if let (true, Some(bearing)) = (souls.sprinting, stance_bearing) {
            // A sprint under a lock or an aim leaves the strafe: the body runs where the keys
            // point, and the lock keeps the camera (`cam_yaw` above is untouched).
            free_run(&mut drive, bearing, free_turn);
        }
        if walks && planted {
            drive.axes = Some((0, 0));
        }
        write_drive(&mut player, drive);
        return;
    };
    // A roll carries as far as the equipment load lets it.
    let roll = action.kind == ActionKind::Dodge && action.name.contains("Roll");
    let mut track = souls.drive;
    if track.instance != Some(instance) {
        // A roll begun under a lock or an aim is held to the direction its keys named.
        benilla_app::live::set_var(ROLL_YAW, stance_bearing.filter(|_| roll));
        track = DriveTrack {
            instance: Some(instance),
            // A cast or a stance walked through owes none of the step its clip took meanwhile.
            last_motion: action.motion_at(
                if stance_held || super::cast_action::is_cast_row(&action.name) {
                    frame
                } else {
                    Milli::ZERO
                },
            ),
            debt: Vec2::ZERO,
            last_pos: player.pos,
            held_yaw: None,
        };
    }

    // Root motion: owed displacement minus what the body moved along the facing.
    let (forward, left) = basis(player.facing());
    let moved = player.pos - track.last_pos;
    if moved.length() < TELEPORT_YARDS {
        track.debt -= Vec2::new(moved.dot(left), moved.dot(forward));
    }
    let motion = action.motion_at(frame);
    let reach = if roll {
        crate::combat_kit::roll_load(link.load).distance
    } else {
        1.0
    };
    let step = |axis: usize| {
        (motion[axis].0 - track.last_motion[axis].0) as f32 / 1000.0 * YARDS_PER_METRE * reach
    };
    track.debt += Vec2::new(step(0), step(2));
    track.last_motion = motion;
    track.last_pos = player.pos;
    if player.airborne() {
        // In the air the jump's arc carries the body and the controller cannot steer it. Its
        // momentum is not the action's root motion: counted against the debt, a jump attack
        // owed yards backward and walked the body back after touchdown. The clip's own motion
        // over the arc is forfeit too, so the landing starts square.
        track.debt = Vec2::ZERO;
    }
    if features.root_motion && !released && roll {
        // A roll moves at the pace its clip moves, from the first frame: this frame's whole debt,
        // so the distance is covered inside the roll (fast out of the tuck, easing into the
        // recovery) and nothing is left to chase after it.
        let dt = time.delta_secs().max(MIN_FRAME_SECONDS);
        drive.axes = Some((
            chase_within(track.debt.y, ROLL_DEADBAND_YARDS),
            -chase_within(track.debt.x, ROLL_DEADBAND_YARDS),
        ));
        drive.speed = Some((track.debt.length() / dt).min(ROLL_SPEED_CAP));
    } else if features.root_motion && !released {
        // Body block: the forward debt goes no further than contact with a body ahead, and what
        // is cut is dropped, so the swing does not spring forward when the body moves off.
        if track.debt.y > 0.0 {
            let bodies = player.unit_bodies.iter().copied();
            if let Some(gap) = body_gap(player.pos, player.facing(), bodies) {
                track.debt.y = track.debt.y.min(gap.max(0.0));
            }
        }
        // The step moves at the pace its clip moves, as a roll does.
        let dt = time.delta_secs().max(MIN_FRAME_SECONDS);
        let (axes, speed) = step_pace(track.debt, dt);
        drive.axes = Some(axes);
        drive.speed = Some(speed);
    } else {
        track.debt = Vec2::ZERO;
    }

    // Turn lock: the facing holds through a no-turn window (over the lock-on bearing too).
    let locked = !released
        && action
            .no_turn
            .iter()
            .any(|&window| in_window(frame, window));
    if features.turn_lock && locked {
        let held = *track.held_yaw.get_or_insert(player.facing());
        drive.face = Some(held);
    } else {
        track.held_yaw = None;
    }
    // Turn rate: inside a turn-rate window the whole turn (lock-on tracking included) is capped.
    if features.turn_rate && !released {
        drive.turn_rate = turn_rate_at(action, frame);
    }
    // A roll under a lock or an aim: the body turns to the direction the keys named at once and
    // keeps it to the end, over the lock-on bearing and the turn lock (which would hold the
    // facing it started with, toward the target). The lock takes the facing back after it.
    if roll && !released {
        if let Some(yaw) = benilla_app::live::var::<Option<f32>>(ROLL_YAW, None) {
            drive.face = Some(yaw);
            drive.turn_rate = None;
        }
    }
    // The free camera: released, the body runs off the camera again; inside the action its
    // first frames snap to the held bearing and the rest track it (never through a no-turn
    // window, which the turn lock above already holds).
    if let Some(bearing) = free_bearing {
        if released {
            free_run(&mut drive, bearing, free_turn);
        } else if !(features.turn_lock && locked) {
            drive.face = Some(bearing);
            drive.turn_rate = if frame < FREE_SNAP_FRAMES {
                None
            } else {
                drive.turn_rate.or(Some(FREE_TRACK_DEGREES.to_radians()))
            };
        }
    }
    souls.drive = track;
    if planted {
        drive.axes = Some((0, 0));
        // What the clip would have stepped is not made up for once the feet are free.
        souls.drive.debt = Vec2::ZERO;
    }
    write_drive(&mut player, drive);
}

/// How far the body at `pos` facing `yaw` can go forward before it touches the nearest of
/// `bodies` (position, bounding radius) ahead of it, yards; negative when already inside one,
/// `None` with none ahead.
fn body_gap(pos: Vec3, yaw: f32, bodies: impl Iterator<Item = (Vec3, f32)>) -> Option<f32> {
    let (forward, _) = basis(yaw);
    bodies
        .filter_map(|(at, radius)| {
            let to = at - pos;
            let planar = Vec2::new(to.x, to.z).length();
            if to.y.abs() > crate::player::bodies::BODY_HEIGHT_YARDS
                || planar < 1e-3
                || to.dot(forward) / planar < BODY_ARC.cos()
            {
                return None;
            }
            Some(planar - crate::player::bodies::contact(radius))
        })
        .min_by(f32::total_cmp)
}

/// The bearing the held movement keys name off the camera's yaw `cam_yaw`, or `None` with none
/// held (or a cancelled pair). The turn keys count as strafes.
fn run_bearing(bindings: &BindingsState, cam_yaw: f32) -> Option<f32> {
    let held = |input: Input| i32::from(bindings.pressed(input));
    let forward = held(Input::MoveForward) - held(Input::MoveBackward);
    let right = (held(Input::StrafeRight) | held(Input::TurnRight))
        - (held(Input::StrafeLeft) | held(Input::TurnLeft));
    stick_bearing(forward, right, cam_yaw)
}

/// The yaw a `forward`/`right` stick names off `cam_yaw` (left-positive, as the facing).
fn stick_bearing(forward: i32, right: i32, cam_yaw: f32) -> Option<f32> {
    if forward == 0 && right == 0 {
        return None;
    }
    Some(cam_yaw + f32::atan2(-(right as f32), forward as f32))
}

/// Run forward toward `bearing`, turning at `rate` radians a second; the turn keys move, not turn.
fn free_run(drive: &mut SoulsDrive, bearing: f32, rate: f32) {
    drive.face = Some(bearing);
    drive.axes = Some((1, 0));
    drive.turn_rate = Some(rate);
    drive.turn_keys_strafe = true;
}

/// The turn-rate cap at `frame`, radians a second: the first `turn` window holding it.
fn turn_rate_at(action: &KitAction, frame: Milli) -> Option<f32> {
    action
        .turn
        .iter()
        .find(|&&(from, to, _)| in_window(frame, (from, to)))
        .map(|&(_, _, degrees)| (degrees.0 as f32 / 1000.0).to_radians())
}

fn write_drive(player: &mut Player, drive: SoulsDrive) {
    if player.souls != drive {
        player.souls = drive;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The basis and the bearing agree with the controller's yaw convention: forward is
    /// `(-sin y, 0, -cos y)`, and the yaw toward a direction recovers it.
    #[test]
    fn basis_and_bearing_agree() {
        for yaw in [0.0_f32, 0.7, -2.0, 3.0] {
            let (forward, left) = basis(yaw);
            assert!((yaw_toward(forward) - yaw).abs() < 1e-4);
            assert!(forward.dot(left).abs() < 1e-6);
        }
        // Facing -Z, left is -X; facing -X (a quarter turn), left is +Z.
        let (forward, left) = basis(0.0);
        assert!((forward - Vec3::new(0.0, 0.0, -1.0)).length() < 1e-6);
        assert!((left - Vec3::new(-1.0, 0.0, 0.0)).length() < 1e-6);
        let (_, left) = basis(std::f32::consts::FRAC_PI_2);
        assert!((left - Vec3::new(0.0, 0.0, 1.0)).length() < 1e-6);
        assert_eq!(chase_within(0.3, 0.25), 1);
        assert_eq!(chase_within(-0.3, 0.25), -1);
        assert_eq!(chase_within(0.1, 0.25), 0);
    }

    /// An attack's step covers the frame's debt at the clip's own pace: one axis moves what it
    /// owes; two move the smaller debt on both (a diagonal), so neither overshoots; a debt past
    /// what a run covers in the frame moves at the run's speed; a debt inside the deadband holds
    /// still.
    #[test]
    fn an_attacks_step_moves_at_its_clips_pace() {
        let dt = 1.0 / 60.0;
        // A swing stepping forward at 2 yards a second owes 0.033 yards this frame.
        let (axes, speed) = step_pace(Vec2::new(0.0, 2.0 * dt), dt);
        assert_eq!(axes, (1, 0));
        assert!((speed - 2.0).abs() < 1e-4, "{speed}");
        // Left is the debt's x and negative on the strafe axis.
        let (axes, speed) = step_pace(Vec2::new(0.05, 0.0), dt);
        assert_eq!(axes, (0, -1));
        assert!((speed - 3.0).abs() < 1e-4, "{speed}");
        // Both: the diagonal covers the smaller debt on each axis and leaves the rest.
        let (axes, speed) = step_pace(Vec2::new(-0.04, 0.1), dt);
        assert_eq!(axes, (1, 1));
        let moved = speed * dt * std::f32::consts::FRAC_1_SQRT_2;
        assert!((moved - 0.04).abs() < 1e-4, "{moved}");
        // No faster than a run, and still inside the deadband.
        assert_eq!(step_pace(Vec2::new(0.0, 5.0), dt), ((1, 0), STEP_SPEED_CAP));
        assert_eq!(step_pace(Vec2::new(0.005, -0.008), dt).0, (0, 0));
    }

    /// A body ahead stops the lunge at contact; one behind, off to the side or on another floor
    /// does not, and the nearest of two ahead wins.
    #[test]
    fn body_gap_stops_at_contact_ahead() {
        let (forward, left) = basis(0.0);
        let at = |f: f32, l: f32| forward * f + left * l;
        // 3 yd ahead, radius 1: 3 - 0.4 - 1 = 1.6 to go.
        let gap = body_gap(Vec3::ZERO, 0.0, [(at(3.0, 0.0), 1.0)].into_iter()).unwrap();
        assert!((gap - 1.6).abs() < 1e-5, "{gap}");
        // Absent radius reads 0 and is held to the floor.
        let gap = body_gap(Vec3::ZERO, 0.0, [(at(1.0, 0.0), 0.0)].into_iter()).unwrap();
        assert!((gap - 0.3).abs() < 1e-5, "{gap}");
        // Behind, beside, above: none.
        for body in [at(-2.0, 0.0), at(0.5, 3.0), at(2.0, 0.0) + Vec3::Y * 5.0] {
            assert_eq!(body_gap(Vec3::ZERO, 0.0, [(body, 1.0)].into_iter()), None);
        }
        // Already inside: negative; the nearest wins.
        let gap = body_gap(
            Vec3::ZERO,
            0.0,
            [(at(5.0, 0.0), 1.0), (at(0.8, 0.1), 0.5)].into_iter(),
        )
        .unwrap();
        assert!(gap < 0.0, "{gap}");
    }

    /// The free camera's stick: forward is the camera's yaw, right turns the bearing clockwise
    /// (negative), back faces the camera.
    #[test]
    fn stick_bearing_is_camera_relative() {
        let cam = 0.5_f32;
        assert_eq!(stick_bearing(0, 0, cam), None);
        assert!((stick_bearing(1, 0, cam).unwrap() - cam).abs() < 1e-6);
        let right = stick_bearing(0, 1, cam).unwrap();
        assert!((right - (cam - std::f32::consts::FRAC_PI_2)).abs() < 1e-6);
        let back = stick_bearing(-1, 0, cam).unwrap();
        assert!(((back - cam).abs() - std::f32::consts::PI).abs() < 1e-6);
        // Moving right along the bearing is moving along the camera's right.
        let (forward, _) = basis(right);
        let (_, cam_left) = basis(cam);
        assert!((forward + cam_left).length() < 1e-5);
    }
}
