//! The ranged stance, Elden Ring style: the ranged key draws the ranged-slot weapon (a bow, gun,
//! crossbow, thrown weapon or wand) and puts it away again; while it is drawn, light shoots it.
//!
//! - **Drawing** is the stock sheath order (`CMSG_SETSHEATHED` 2 ranged, 1 back to melee), so the
//!   weapon shows in hand for everyone and the stock draw clip plays.
//! - **A shot** goes to the server script as `SHOT <target>` while its link is up: the script
//!   rolls the ranged damage and casts its own shot spell, which flies, checks line of sight and
//!   may be cast on the move, so the shooter walks, strafes and rolls between shots (the stock
//!   Shoot and Auto Shot stop when the shooter moves). Shots come no faster than
//!   [`SHOT_PACE`] of the weapon's attack time. A wand, or a server without the script, casts
//!   the stock ranged spell instead: Wand Shoot (5019), Throw (2764), Auto Shot (75) for a
//!   hunter's bow, gun or crossbow, Shoot (3018) for anyone else's.
//! - **Aiming** (owner, 2026-12-06: "add aiming mode for bow on rmb hold"): with the stance
//!   up and no lock, holding the guard bind (the right mouse button) aims. The body turns to
//!   the camera's line and the movement keys strafe, the camera moves over the shoulder
//!   ([`super::drive`]), and [`crosshair`] draws a reticle at the screen's centre, red on a
//!   unit the shot would take. Let go, the body runs freely again with the bow in hand.
//!   [`AIMING`] carries the state to the drive and the input. The `aim_hold` `[live]` switch
//!   off, the stance always aims, as it did before.
//! - **The target** is the lock-on target; aiming, it is the unit the crosshair is on
//!   ([`crosshair_pick`]): the screen's centre, with a little aim assist. Not aiming (or with
//!   the cursor out), it is the WoW target, else the nearest attackable unit in front of the
//!   camera ([`AIM_DEGREES`] either side, [`RANGE_YARDS`] out).
//! - **Stamina**: each shot costs [`SHOT_POINTS`] kit points, as an Elden Ring bow draw does; with
//!   too little the shot is refused and the bar flashes.
//!
//! Mounted, or with the ranged weapon gone, the stance drops. The melee presses are off while it is
//! up (the dodge still rolls); [`super::input`] reads [`SoulsState::ranged`].

use benilla_world::view::WorldCamera;
use bevy::prelude::*;

use super::input::KeyRead;
use super::server::SoulsLink;
use super::targets::{attackable, off_facing, Units};
use super::{current_kit, souls_on, ErControls, SoulsConfig, SoulsState};
use crate::combat_kit::{PlayerKit, STAMINA_SCALE};
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::creature_anim::Wielded;
use crate::net::{ClientCommand, NetCommands, ObjectStore, SelfPlayer};
use crate::player::camera::FlyCam;
use crate::player::Player;
use crate::target::{RelationWorld, Selection};
use crate::ui_script::UiKeyboardCapture;

/// `ITEM_CLASS_WEAPON`.
const ITEM_CLASS_WEAPON: u8 = 2;
/// Weapon subclasses (`ItemSubClassWeapon`): bow, gun, thrown, crossbow, wand.
const BOW: u8 = 2;
const GUN: u8 = 3;
const THROWN: u8 = 16;
const CROSSBOW: u8 = 18;
const WAND: u8 = 19;
/// `CLASS_HUNTER`.
const CLASS_HUNTER: u8 = 3;
/// The stock ranged spells (3.3.5a `Spell.dbc`).
const SPELL_AUTO_SHOT: u32 = 75;
const SPELL_SHOOT: u32 = 3018;
const SPELL_THROW: u32 = 2764;
const SPELL_WAND_SHOOT: u32 = 5019;
/// `CMSG_SETSHEATHED` states.
const SHEATH_MELEE: u32 = 1;
const SHEATH_RANGED: u32 = 2;
/// The aim picks a unit this far out at most (the stock ranged spells reach 30 to 35 yards).
const RANGE_YARDS: f32 = 175.0;
/// ...and this many degrees either side of the camera's line.
const AIM_DEGREES: f32 = 25.0;
/// A shot's stamina, kit points (authored; ER's short bow draws cost about this).
const SHOT_POINTS: u32 = 10;
/// The bar flashes red this long after a shot refused for stamina.
const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// One shot per this long at most: a held or bounced key does not spam the server.
const SHOT_INTERVAL_SECONDS: f32 = 0.35;
/// ESTIMATE: a Souls shot per this share of the weapon's attack time (the script holds the same
/// pace, `K.SHOT_PACE`): a 2.8 s bow looses every 1.7 s. `[live]` `shot_pace`.
const SHOT_PACE: f32 = 0.6;
/// ...and never faster than this, seconds.
const SHOT_PACE_FLOOR_SECONDS: f32 = 0.5;
/// The crosshair takes a unit whose body the camera's line passes within this of, yards (its
/// bounding radius when that is wider)...
const AIM_BODY_YARDS: f32 = 0.8;
/// ...plus this many degrees of assist, so a far target is not a pixel hunt.
const AIM_ASSIST_DEGREES: f32 = 1.5;
/// A body's centre is this far above its feet, yards (its bounding radius when that is more).
const AIM_CENTRE_YARDS: f32 = 1.0;
/// The reticle is drawn this far in front of the camera, yards: nearer than anything the camera
/// keeps clear of, so nothing hides it.
const RETICLE_YARDS: f32 = 1.0;
/// The reticle's ticks: the gap from the centre and their length, degrees of view.
const RETICLE_GAP_DEGREES: f32 = 0.35;
const RETICLE_TICK_DEGREES: f32 = 0.55;

/// Seconds between Souls shots for a weapon that attacks every `attack_ms`.
fn shot_pace(attack_ms: Option<u32>, share: f32) -> f32 {
    let attack = attack_ms.filter(|&ms| ms > 0).unwrap_or(2000) as f32 / 1000.0;
    (attack * share.max(0.0)).max(SHOT_PACE_FLOOR_SECONDS)
}

/// The unit the crosshair is on: of `bodies` (guid, feet, bounding radius), the one the line
/// from `origin` along `dir` (unit length) passes nearest by angle, among those it passes within
/// a body's width plus the aim assist of. None behind the camera.
fn crosshair_pick(
    origin: Vec3,
    dir: Vec3,
    bodies: impl Iterator<Item = (u64, Vec3, f32)>,
) -> Option<u64> {
    let assist = AIM_ASSIST_DEGREES.to_radians().tan();
    bodies
        .filter_map(|(guid, feet, radius)| {
            let centre = feet + Vec3::Y * radius.max(AIM_CENTRE_YARDS);
            let to = centre - origin;
            let along = to.dot(dir);
            if along <= 0.0 {
                return None;
            }
            let off = (to - dir * along).length();
            (off <= radius.max(AIM_BODY_YARDS) + along * assist).then_some((off / along, guid))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))
        .map(|(_, guid)| guid)
}

/// Live-store name of whether the bow is being aimed (`bool`): written by [`ranged_stance`]
/// each frame, read by the drive (the body on the camera's line, the shoulder camera), the input
/// (a roll goes where the keys point) and the reticle. Not a [`SoulsState`] field, which would be
/// a new layout for a value already held.
pub(super) const AIMING: &str = "souls.aiming";

/// Whether the stance may aim at all: up with no lock, under the free camera with the cursor
/// hidden (with the cursor out there is no screen centre to aim with).
fn may_aim(souls: &SoulsState, er: &ErControls) -> bool {
    souls.ranged && souls.lock.is_none() && er.active() && er.free_camera && er.hides_cursor()
}

/// Whether the crosshair aims the shot: [`may_aim`], and the aim is held ([`AIMING`]).
fn crosshair_aims(souls: &SoulsState, er: &ErControls) -> bool {
    may_aim(souls, er) && benilla_app::live::var(AIMING, false)
}

/// The attackable units within the shot's range of `me` (guid, feet, bounding radius), for
/// [`crosshair_pick`].
fn aim_bodies(units: &Units, relations: &RelationWorld, me: Vec3) -> Vec<(u64, Vec3, f32)> {
    units
        .iter()
        .filter_map(|(_, guid, store, at)| {
            let feet = at.translation();
            (attackable(relations, guid.0, store) && (feet - me).xz().length() <= RANGE_YARDS)
                .then(|| (guid.0, feet, store.0.unit_bounding_radius()))
        })
        .collect()
}

/// The reticle at the screen's centre while the crosshair aims: four ticks and a dot, white, red
/// on a unit the shot would take. Gizmo lines just in front of the camera (the `crosshair`
/// `[live]` switch turns it off).
#[allow(clippy::too_many_arguments)]
pub(super) fn crosshair(
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    er: Res<ErControls>,
    souls: Res<SoulsState>,
    player: Res<Player>,
    camera: Query<&GlobalTransform, With<WorldCamera>>,
    aim: (Units, RelationWorld),
    mut gizmos: Gizmos,
) {
    if !souls_on(&view)
        || !config.features.ranged
        || !crosshair_aims(&souls, &er)
        || !config.live_flag("crosshair", true)
    {
        return;
    }
    let Ok(cam) = camera.single() else {
        return;
    };
    let (units, relations) = aim;
    let (origin, dir) = (cam.translation(), *cam.forward());
    let on_target = crosshair_pick(
        origin,
        dir,
        aim_bodies(&units, &relations, player.pos).into_iter(),
    );
    let colour = if on_target.is_some() {
        Color::srgb(1.0, 0.25, 0.2)
    } else {
        Color::srgba(1.0, 1.0, 1.0, 0.85)
    };
    let centre = origin + dir * RETICLE_YARDS;
    let gap = RETICLE_YARDS * RETICLE_GAP_DEGREES.to_radians().tan();
    let tick = RETICLE_YARDS * RETICLE_TICK_DEGREES.to_radians().tan();
    for axis in [*cam.right(), *cam.up()] {
        for side in [1.0, -1.0] {
            let from = centre + axis * (side * gap);
            gizmos.line(from, from + axis * (side * tick), colour);
        }
        // The dot: a short stroke each way through the centre.
        gizmos.line(
            centre - axis * (gap * 0.12),
            centre + axis * (gap * 0.12),
            colour,
        );
    }
}

/// The spell that shoots `ranged` (its `(class, subclass)`) for a character of `class`, or `None`
/// for anything that is not a ranged weapon.
pub(super) fn shot_spell(ranged: Option<(u8, u8)>, class: Option<u8>) -> Option<u32> {
    let (item_class, subclass) = ranged?;
    if item_class != ITEM_CLASS_WEAPON {
        return None;
    }
    match subclass {
        WAND => Some(SPELL_WAND_SHOOT),
        THROWN => Some(SPELL_THROW),
        BOW | GUN | CROSSBOW if class == Some(CLASS_HUNTER) => Some(SPELL_AUTO_SHOT),
        BOW | GUN | CROSSBOW => Some(SPELL_SHOOT),
        _ => None,
    }
}

/// The stance key, the stance's upkeep and the shots.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn ranged_stance(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<ErControls>,
    ),
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    player: Res<Player>,
    cams: (Query<&FlyCam>, Query<&GlobalTransform, With<WorldCamera>>),
    me: Query<(&Wielded, &ObjectStore), With<SelfPlayer>>,
    aim: (Units, RelationWorld, Res<Selection>),
    net: Option<Res<NetCommands>>,
    mut link: ResMut<SoulsLink>,
    mut playback: ResMut<CombatPlaybackState>,
    mut souls: ResMut<SoulsState>,
    mut last_shot: Local<f32>,
) {
    let (keys, mouse, capture, er) = raw;
    let (cams, world_camera) = cams;
    let send = |command: ClientCommand| {
        if let Some(net) = net.as_deref() {
            if net.0.send(command).is_err() {
                warn!("souls ranged: the network thread is gone");
            }
        }
    };
    let Ok((wielded, store)) = me.single() else {
        return;
    };
    let spell = shot_spell(wielded.ranged, store.0.unit_class());
    let mounted = store.0.unit_mount_display_id() != 0;
    let usable = souls_on(&view) && config.features.ranged && spell.is_some() && !mounted;
    if !usable {
        benilla_app::live::set_var(AIMING, false);
        if souls.ranged {
            souls.ranged = false;
            info!("souls ranged: stance dropped");
            if souls_on(&view) {
                send(ClientCommand::SetSheathed {
                    state: SHEATH_MELEE,
                });
            }
        }
        return;
    }
    let input = KeyRead::new(&keys, &mouse, &capture, &er).without_chords(&config);
    if input.just_pressed(config.binds.ranged) {
        souls.ranged = !souls.ranged;
        let state = if souls.ranged {
            SHEATH_RANGED
        } else {
            SHEATH_MELEE
        };
        info!(
            "souls ranged: {}",
            if souls.ranged { "drawn" } else { "put away" }
        );
        send(ClientCommand::SetSheathed { state });
        return;
    }
    // The aim: the guard bind held (the guard itself is off in the stance), or always with the
    // `aim_hold` switch off.
    let aiming = may_aim(&souls, &er)
        && (input.down(config.binds.guard) || !config.live_flag("aim_hold", true));
    benilla_app::live::set_var(AIMING, aiming);
    let Some(spell) = spell.filter(|_| souls.ranged) else {
        return;
    };
    let t = time.elapsed_secs();
    // The script's shot for everything but a wand, while its link is up; else the stock spell.
    let scripted = link.reporting() && wielded.ranged.is_some_and(|(_, sub)| sub != WAND);
    let pace = if scripted {
        shot_pace(
            store.0.unit_ranged_attack_time(),
            config.live_number("shot_pace", SHOT_PACE),
        )
    } else {
        SHOT_INTERVAL_SECONDS
    };
    if !input.just_pressed(config.binds.light) || t - *last_shot < pace {
        return;
    }
    let (units, relations, selection) = aim;
    let in_range = |at: Vec3| (at - player.pos).xz().length() <= RANGE_YARDS;
    let locked = souls.lock.and_then(|entity| units.get(entity).ok());
    // The crosshair aims alone: the WoW target and the cone are for the cursor's camera.
    let by_crosshair = crosshair_aims(&souls, &er);
    let selected = selection
        .target
        .filter(|_| !by_crosshair)
        .and_then(|entity| units.get(entity).ok());
    let target = locked
        .or(selected)
        .filter(|(_, guid, store, at)| {
            attackable(&relations, guid.0, store) && in_range(at.translation())
        })
        .map(|(_, guid, ..)| guid.0)
        .or_else(|| {
            if by_crosshair {
                let cam = world_camera.single().ok()?;
                return crosshair_pick(
                    cam.translation(),
                    *cam.forward(),
                    aim_bodies(&units, &relations, player.pos).into_iter(),
                );
            }
            let line = match cams.single() {
                Ok(cam) if er.free_camera => cam.yaw(),
                _ => player.facing(),
            };
            let cone = AIM_DEGREES.to_radians();
            units
                .iter()
                .filter_map(|(_, guid, store, at)| {
                    let to = at.translation() - player.pos;
                    (attackable(&relations, guid.0, store)
                        && in_range(at.translation())
                        && off_facing(line, to).abs() <= cone)
                        .then_some((to.xz().length(), guid.0))
                })
                .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))
                .map(|(_, guid)| guid)
        });
    let Some(target) = target else {
        info!(
            "souls ranged: nothing {}",
            if by_crosshair {
                "under the crosshair"
            } else {
                "to shoot in front"
            }
        );
        return;
    };
    // The draw's stamina, scaled like the kit's own costs.
    let scale = if current_kit(&kit, &profiles).is_some() {
        STAMINA_SCALE.unsigned_abs()
    } else {
        1
    };
    let cost = SHOT_POINTS.saturating_mul(scale);
    let now = playback.ticks_at();
    if let Some(engine) = playback.engine.as_mut() {
        let stamina = engine.stamina();
        if stamina < cost {
            souls.refused_until = t + REFUSAL_FLASH_SECONDS;
            return;
        }
        engine.set_stamina(stamina - cost, now);
    }
    *last_shot = t;
    if scripted {
        info!("souls ranged: shot at {target:#x}");
        link.shot(target);
        return;
    }
    info!("souls ranged: shot {spell} at {target:#x}");
    send(ClientCommand::CastSpell {
        spell_id: spell,
        target: Some(target),
        trace: None,
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The crosshair takes the unit its line passes nearest by angle, within a body's width and
    /// a little assist; nothing off the line, and nothing behind the camera.
    #[test]
    fn the_crosshair_picks_the_unit_on_its_line() {
        let origin = Vec3::new(0.0, 1.0, 0.0);
        let dir = Vec3::NEG_Z;
        let near = (1_u64, Vec3::new(0.3, 0.0, -10.0), 0.5);
        let far_dead_on = (2_u64, Vec3::new(0.0, 0.0, -30.0), 0.5);
        let wide = (3_u64, Vec3::new(6.0, 0.0, -20.0), 0.5);
        let behind = (4_u64, Vec3::new(0.0, 0.0, 12.0), 0.5);
        let pick =
            |bodies: &[(u64, Vec3, f32)]| crosshair_pick(origin, dir, bodies.iter().copied());
        assert_eq!(pick(&[near]), Some(1), "within a body's width");
        assert_eq!(
            pick(&[near, far_dead_on]),
            Some(2),
            "the better aligned one"
        );
        assert_eq!(pick(&[wide]), None, "six yards off the line");
        assert_eq!(pick(&[behind]), None, "behind the camera");
        assert_eq!(pick(&[]), None);
        // A big body is a big target: eight yards wide, three off the line.
        assert_eq!(pick(&[(5, Vec3::new(3.0, 0.0, -20.0), 4.0)]), Some(5));
    }

    /// Shots come at a share of the weapon's attack time, never faster than the floor; an
    /// unknown attack time reads as two seconds.
    #[test]
    fn the_shot_pace_follows_the_weapons_speed() {
        assert!((shot_pace(Some(2800), 0.6) - 1.68).abs() < 1e-4);
        assert_eq!(shot_pace(Some(500), 0.6), SHOT_PACE_FLOOR_SECONDS);
        assert!((shot_pace(None, 0.6) - 1.2).abs() < 1e-4);
        assert!((shot_pace(Some(0), 0.6) - 1.2).abs() < 1e-4);
    }

    /// Each ranged weapon shoots with its own stock spell; a hunter's bow, gun or crossbow is Auto
    /// Shot, and a melee weapon or an empty slot shoots nothing.
    #[test]
    fn each_ranged_weapon_picks_its_stock_shot() {
        let warrior = Some(1);
        let hunter = Some(CLASS_HUNTER);
        assert_eq!(shot_spell(Some((2, WAND)), Some(8)), Some(SPELL_WAND_SHOOT));
        assert_eq!(shot_spell(Some((2, THROWN)), warrior), Some(SPELL_THROW));
        for bow in [BOW, GUN, CROSSBOW] {
            assert_eq!(shot_spell(Some((2, bow)), warrior), Some(SPELL_SHOOT));
            assert_eq!(shot_spell(Some((2, bow)), hunter), Some(SPELL_AUTO_SHOT));
        }
        assert_eq!(shot_spell(Some((2, 7)), warrior), None, "a sword");
        assert_eq!(shot_spell(Some((4, 1)), warrior), None, "armour");
        assert_eq!(shot_spell(None, hunter), None);
    }
}
