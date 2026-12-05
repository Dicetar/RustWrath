//! The pose dump: the `pose_dump` key (`F9`) writes the local player's posed rig to
//! `benilla-config/combat/pose-dump.txt`, so a pose can be checked from its numbers by someone
//! who cannot look at the screen: where each bone, attachment point and held item is, which
//! bones the retarget drives, and the Elden Ring pose it was driving them from.
//!
//! Everything is in the model frame (`+X` right, `+Y` up, `−Z` forward) and in model units
//! (yards), composed from the locals the retarget just wrote; the `er` lines are the bake's own
//! metres. The file is overwritten on every press.

use std::fmt::Write as _;

use bevy::prelude::*;

use super::{model_parent, model_rotation, Drive, Retarget, RigMap, J, JOINT_NAMES};
use crate::combat_kit::PlayerKit;
use crate::creature_anim::Wielded;
use crate::entities::equipment::ATTACH_SLOT_NAMES;
use crate::entities::{BoneAttach, HeldAttached};
use crate::input::KeyRead;
use crate::net::SelfPlayer;
use crate::ui_script::UiKeyboardCapture;
use crate::{ErControls, SoulsConfig, SoulsState};
use benilla_world::rig_anim::RigPose;
use benilla_world::rig_rider::RigRider;

/// The file, beside `souls.toml`.
const DUMP_FILE: &str = "pose-dump.txt";

fn vec(v: Vec3) -> String {
    format!("{:.4} {:.4} {:.4}", v.x, v.y, v.z)
}

fn quat(q: Quat) -> String {
    format!("{:.4} {:.4} {:.4} {:.4}", q.x, q.y, q.z, q.w)
}

/// A bone's own model-space frame: its ancestors' transforms over its local.
fn model_frame(parents: &[i16], locals: &[Transform], bone: usize) -> GlobalTransform {
    model_parent(parents, locals, bone) * GlobalTransform::from(locals[bone])
}

fn drive_name(drive: Drive) -> &'static str {
    match drive {
        Drive::Aim { .. } => "aim",
        Drive::Torso { .. } => "torso",
        Drive::Head => "head",
        Drive::Hand { shield: true, .. } => "frame (the shield's forearm)",
        Drive::Hand { .. } => "frame",
        Drive::Grip { .. } => "grip",
    }
}

/// The map's roles, then every driven bone.
fn write_map(out: &mut String, map: &RigMap) {
    let _ = writeln!(
        out,
        "map scale {:.4} pelvis {} head {:?}",
        map.scale,
        map.pelvis,
        map.head_bone()
    );
    for (side, arm) in ["right", "left"].iter().zip(map.arms) {
        match arm {
            Some([shoulder, elbow, wrist]) => {
                let _ = writeln!(
                    out,
                    "arm {side} shoulder {shoulder} elbow {elbow} wrist {wrist}"
                );
            }
            None => {
                let _ = writeln!(out, "arm {side} none");
            }
        }
    }
    for leg in &map.legs {
        let _ = writeln!(
            out,
            "leg hip {} knee {} foot {}",
            leg.bones[0], leg.bones[1], leg.bones[2]
        );
    }
    for &(bone, drive) in &map.driven {
        let _ = writeln!(out, "drive {bone} {}", drive_name(drive));
    }
}

/// Write the dump when the key goes down.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn dump_pose(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<ErControls>,
    ),
    time: Res<Time>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    souls: Res<SoulsState>,
    retarget: Res<Retarget>,
    me: Query<
        (
            Entity,
            &RigPose,
            &Transform,
            Option<&BoneAttach>,
            Option<&HeldAttached>,
            Option<&Wielded>,
        ),
        With<SelfPlayer>,
    >,
    riders: Query<&RigRider>,
) {
    let (keys, mouse, capture, er) = raw;
    if !KeyRead::new(&keys, &mouse, &capture, &er).key_just_pressed(config.binds.pose_dump) {
        return;
    }
    let Some(path) = crate::local_state::souls_config_path().map(|p| p.with_file_name(DUMP_FILE))
    else {
        return;
    };
    let Ok((entity, rig, body, attach, held, wielded)) = me.single() else {
        info!("souls pose dump: no player body to dump");
        return;
    };
    let (parents, locals) = (&rig.parents, &rig.locals);
    let mut out = String::new();
    let _ = writeln!(out, "rustwrath-pose-dump 1");
    let _ = writeln!(
        out,
        "# model frame: +X right, +Y up, -Z forward; yards; rot is x y z w; er lines are metres"
    );
    let _ = writeln!(out, "time {:.3}", time.elapsed_secs());
    let _ = writeln!(
        out,
        "body pos {} rot {}",
        vec(body.translation),
        quat(body.rotation)
    );
    let _ = writeln!(out, "playing {:?}", retarget.playing);
    let _ = writeln!(
        out,
        "kit {:?} both_hands {} off_in_both {} shield_in_both {} dual {} two_handing {} guarding {}",
        kit.kit.as_ref().map(|kit| kit.label.as_str()),
        kit.held_in_both_hands(),
        kit.off_in_both_hands(),
        kit.shield_in_both_hands(),
        kit.dual_wielding(),
        kit.two_handing(),
        souls.guarding
    );
    let _ = writeln!(
        out,
        "wielded main {:?} off {:?}",
        wielded.and_then(|w| w.armed_main()),
        wielded.and_then(|w| w.armed_off())
    );
    match retarget.map.as_ref() {
        Some((mapped, _, Ok(map))) if *mapped == entity => write_map(&mut out, map),
        Some((_, _, Err(error))) => {
            let _ = writeln!(out, "map none: {error}");
        }
        _ => {
            let _ = writeln!(out, "map none");
        }
    }
    let binds = rig.binds();
    for bone in 0..locals.len() {
        let frame = model_frame(parents, locals, bone);
        let _ = writeln!(
            out,
            "bone {bone} parent {} pos {} rot {} bind {}",
            parents.get(bone).copied().unwrap_or(-1),
            vec(frame.translation()),
            quat(model_rotation(parents, locals, bone)),
            vec(binds.get(bone).copied().unwrap_or(Vec3::ZERO))
        );
    }
    if let Some(attach) = attach {
        let mut points: Vec<_> = attach.points.iter().collect();
        points.sort_by_key(|(id, _)| **id);
        for (id, &(bone, offset)) in points {
            let bone = usize::from(bone);
            if bone >= locals.len() {
                continue;
            }
            let at = model_frame(parents, locals, bone).transform_point(offset);
            let _ = writeln!(
                out,
                "attach {id} bone {bone} offset {} pos {}",
                vec(offset),
                vec(at)
            );
        }
    }
    if let Some(held) = held {
        for (name, root) in ATTACH_SLOT_NAMES.iter().zip(held.spawned_slots()) {
            let Some(rider) = root.and_then(|root| riders.get(root).ok()) else {
                continue;
            };
            let bone = usize::from(rider.bone);
            if bone >= locals.len() {
                continue;
            }
            let at = model_frame(parents, locals, bone).transform_point(rider.local);
            let _ = writeln!(
                out,
                "held {name} bone {bone} local {} pos {} rot {}",
                vec(rider.local),
                vec(at),
                quat(model_rotation(parents, locals, bone))
            );
        }
    }
    // The Elden Ring pose the last frame was driven from, when a clip plays.
    if let Some(pose) = retarget.sampled.filter(|_| retarget.playing.is_some()) {
        for (name, at) in JOINT_NAMES.iter().zip(pose.p) {
            let _ = writeln!(out, "er {name} {}", vec(at));
        }
        let _ = writeln!(
            out,
            "er_head up {} forward {}",
            vec(pose.head_up),
            vec(pose.head_fwd)
        );
        for (side, axes) in ["right", "left"].iter().zip(pose.weapon_axes) {
            if let Some((x, y)) = axes {
                let _ = writeln!(out, "er_weapon {side} x {} y {}", vec(x), vec(y));
            }
        }
        let _ = writeln!(
            out,
            "er_flags shield_guard {:?} both_hands {} shield_face {:?}",
            pose.shield_guard,
            pose.both_hands,
            pose.shield_face()
        );
        let _ = writeln!(
            out,
            "er_wrists left_from_right {}",
            vec(pose.at(J::LHand) - pose.at(J::RHand))
        );
    }
    match std::fs::write(&path, out) {
        Ok(()) => info!("souls pose dump: wrote {}", path.display()),
        Err(error) => warn!(
            "souls pose dump: {} could not be written: {error}",
            path.display()
        ),
    }
}
