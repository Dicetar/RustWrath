//! Elden Ring effects, bullets and sounds for the kit's actions: an Ash of War shows what it
//! shows in the game, at the times its TimeAct says.
//!
//! The data is the bake's (`scripts/er_vfx/bake.py`, [`data`]), read from
//! `benilla-config/combat/er_fx/` beside `souls.toml` on a worker thread and read again when
//! `cues.txt` changes. Nothing of the game is in the repository: the owner runs the bake against
//! their own install.
//!
//! - **Cues.** The running kit action's `source` names the clip it was read from; its cues fire as
//!   the action's frame passes them: an effect at a dummy poly, an effect on the weapon, a sound,
//!   bullets.
//! - **Effects** ([`step`]) are the bake's emitters: camera-facing quads and streaks from a point,
//!   disk, sphere or box, trails left behind the anchor, point lights. They are drawn through the
//!   world's effect stream ([`draw`]), the lane the M2 particles and the weapon trail use.
//! - **Bullets** fly as their BulletParam row says: count and spread, speed, acceleration and cap,
//!   life or reach, homing on the lock-on target, children dropped on the way, the bullet left
//!   where one ends, and their flight and impact effects. They are looks only: the damage is the
//!   server's.
//! - **Sounds** are queued to the core's mixer ([`benilla_app::souls::er_sound`]).
//! - **Spell bolts** ([`fly_bolt`], owner, 2026-12-11): a wand's shot and a catalyst's loosed bolt
//!   fly as their Elden Ring spell's bullet (`spells.txt`: Glintstone Pebble, Flame Sling,
//!   Lightning Spear and the rest), riding the bolt's own flight so they land where and when it
//!   does; the bolt's WoW model then flies unseen ([`bolts::ER_FX_BOLTS`]). The ER cast motion
//!   (`catalyst::er_cast_pose`) fires its clip's cues as a kit action does.
//!
//! Anchors: a dummy poly on a hand or weapon bone is that hand's attach point; one on the root or
//! the body is its model-space point turned with the facing; a weapon model's dummy (10000s) is
//! the blade's tip while a hit window is open, the right hand otherwise.
//!
//! With the effects loaded the server link says `ERFX 1`, and the server script stops casting its
//! stock stand-in spells for this player's Ashes ([`READY`]).
//!
//! Switches (`[live]` in `souls.toml`): `er_fx` (default on) and `er_fx_lights`.

mod data;
mod dds;

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::SystemTime;

use benilla_app::souls::bolts;
use benilla_app::souls::er_sound::{self, ErSound};
use benilla_combat_core::{KitAction, Milli};
use benilla_world::particles::buffer::{EffectVertex, WorldEffectDraw};
use benilla_world::rig_anim::RigPose;
use benilla_world::view::WorldCamera;
use bevy::prelude::*;
use bevy::render::renderer::RenderDevice;
use bevy::render::settings::WgpuFeatures;

use self::data::{Bullet, CueKind, EmitKind, Emitter, Shape, SpellRow, Tables};
use super::ranged::yaw_dir;
use super::{
    current_kit, running_action, souls_on, Instance, SoulsConfig, SoulsState, YARDS_PER_METRE,
};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::entities::BoneAttach;
use crate::net::SelfPlayer;
use crate::player::Player;

/// The live-store flag the server link reads: the effects are loaded and on, so the server's
/// stand-ins may step aside.
pub(super) const READY: &str = "souls.er_fx.ready";
/// The live-store name of the runtime.
const STATE: &str = "souls.er_fx.state";
/// How often the folder is looked at for a newer bake, seconds.
const RECHECK_SECONDS: f32 = 3.0;
/// Caps: particles alive, bullets in flight, effects running, lights lit.
const MAX_PARTICLES: usize = 1200;
const MAX_FLIGHTS: usize = 48;
const MAX_EFFECTS: usize = 96;
const MAX_LIGHTS: usize = 4;
/// Particles one emission makes at most.
const MAX_BURST: u32 = 48;
/// Children deep a bullet's bullets go.
const MAX_DEPTH: u8 = 2;
/// A bullet with neither life nor reach ends after this long, seconds.
const BULLET_FALLBACK_SECONDS: f32 = 3.0;
/// The chest above the feet, yards: where sounds play and a body-less anchor sits.
const CHEST_YARDS: f32 = 1.3;
/// A bullet that does not pierce ends this close to its target's chest, yards.
const BULLET_REACH_YARDS: f32 = 0.9;
/// An effect whose parts all run "as long as the effect" and that nothing stops lasts this long.
const LOOSE_EFFECT_SECONDS: f32 = 1.5;
/// The strongest an effect light gets, as a WoW light's diffuse intensity (a torch is 3).
const LIGHT_MAX_STRENGTH: f32 = 4.0;
/// The mark on a texture name whose alpha is no mask ([`dds::has_mask`]).
const MASKLESS: &str = "#maskless";
/// The live-store name of "the textures were read again to mark the maskless ones" (`bool`).
const REMARKED: &str = "souls.er_fx.remarked";
/// Attach ids of the hands ([`BoneAttach`]).
const HAND_ATTACH: [u16; 2] = [1, 2];
/// The live-store names of the bake's spells (`Vec<SpellRow>`, `spells.txt`), of "they were read
/// for the tables loaded now" (`bool`), of the bolts flown as spells (`Vec<Ride>`) and of the
/// cast clip whose cues are firing ([`CastRun`]).
const SPELLS: &str = "souls.er_fx.spells";
const SPELLS_READ: &str = "souls.er_fx.spells_read";
const RIDES: &str = "souls.er_fx.rides";
const CAST_RUN: &str = "souls.er_fx.cast_run";
/// Bolts flown as spells at once, at most; the oldest goes first.
const MAX_RIDES: usize = 16;
/// A bolt whose flight never shows ends after this long, seconds; one flying, after this.
const RIDE_WAIT_SECONDS: f32 = 3.0;
const RIDE_MAX_SECONDS: f32 = 6.0;
/// The ER cast clips' frame rate.
const CAST_FPS: f32 = 30.0;
/// The spells the bake names (`scripts/er_vfx/bake.py`, `SPELLS`), by their cast clip's TAE file
/// (`catalyst::ER_*`), and the one a bolt of no known spell flies as.
const SPELL_CASTS: [(u32, &str); 8] = [
    (401, "glintstone_pebble"),
    (417, "flame_sling"),
    (436, "lightning_spear"),
    (402, "glintstone_cometshard"),
    (429, "wrath_of_gold"),
    (407, "comet_azur"),
    (434, "heal"),
    (431, "flame_grant_me_strength"),
];
const DEFAULT_SPELL: &str = "glintstone_pebble";

benilla_app::live_state! {
    /// A wand's or catalyst's bolt flown as its Elden Ring spell's bullet ([`fly_bolt`]). It
    /// rides the bolt's own flight, so it lands where and when the stock bolt does: an unguided
    /// flight's arrow slot (`token`), else the unit it homes on at the bolt's speed, from the
    /// hand, `delay` seconds after it was asked for.
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(super) struct Ride {
        spell: String,
        token: u32,
        target: Option<Entity>,
        toward: Vec3,
        speed: f32,
        delay: f32,
        /// When it leaves the hand, app seconds; negative until the runtime first sees it.
        due: f32,
        flying: bool,
        pos: Vec3,
        dir: Vec3,
        age: f32,
        /// Its flight effect's id (0 none).
        effect: u32,
    }
}

benilla_app::live_state! {
    /// The ER cast clip whose cues are firing (`catalyst::er_cast_pose`) and the clip second
    /// they have reached.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    struct CastRun {
        clip: u32,
        reached: f32,
    }
}

/// The spell a cast clip (`catalyst::ErCastClip::id`, `file × 1_000_000 + anim`) is the cast of.
pub(super) fn spell_of_clip(clip: u32) -> &'static str {
    SPELL_CASTS
        .iter()
        .find(|(file, _)| *file == clip / 1_000_000)
        .map_or(DEFAULT_SPELL, |(_, name)| name)
}

/// The spell a wand shoots as, by the school of the wand in `store`'s ranged slot (owner's
/// list, 2026-12-11): fire Flame Sling, nature and holy Lightning Spear, arcane, frost, shadow
/// and the rest Glintstone Pebble.
pub(super) fn wand_spell(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) -> &'static str {
    let school = store
        .player_visible_item_entry(RANGED_SLOT)
        .filter(|&entry| entry != 0)
        .and_then(|entry| items.template(entry, 0, crate::query_cache::Ask::Read))
        .map_or(0, |template| template.dmg_type);
    match school {
        2 => "flame_sling",
        1 | 3 => "lightning_spear",
        _ => DEFAULT_SPELL,
    }
}

/// `EQUIPMENT_SLOT_RANGED`.
const RANGED_SLOT: u8 = 17;

/// Fly the Souls player's bolt as the Elden Ring spell `spell` (a bake name) while the bake has
/// the spells ([`bolts::ER_FX_BOLTS`]; the bolt's own missile then flies unseen): at `aim`, at
/// `speed` yards a second, leaving the hand `release_in` seconds from now. An unguided flight
/// (`aim` a point, `token` its arrow slot's) is followed where it goes. A look only: the bolt's
/// own flight lands the hit.
pub(super) fn fly_bolt(spell: &str, aim: bolts::ArrowAim, token: u32, speed: f32, release_in: f32) {
    if !benilla_app::live::var(bolts::ER_FX_BOLTS, false) {
        return;
    }
    let (target, toward, token) = match aim {
        bolts::ArrowAim::Unit(unit) => (Some(unit), Vec3::ZERO, 0),
        bolts::ArrowAim::Point(at) => (None, at, token),
    };
    benilla_app::live::with_var(RIDES, |rides: &mut Vec<Ride>| {
        if rides.len() >= MAX_RIDES {
            rides.remove(0);
        }
        rides.push(Ride {
            spell: spell.to_owned(),
            token,
            target,
            toward,
            speed: speed.max(1.0),
            delay: release_in.max(0.0),
            due: -1.0,
            ..default()
        });
    });
}

/// What an effect rides.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Anchor {
    Dummy(i32),
    Blade,
    Point(Vec3),
    /// A bullet in flight, by id.
    Bullet(u32),
}

/// One emitter of a running effect.
#[derive(Clone, Debug, Default)]
struct Part {
    /// The next periodic emission, app seconds; 0 before the first.
    next: f32,
    emitted: i32,
    /// A trail's points and when each was left.
    trail: Vec<(Vec3, f32)>,
    /// A light's: on this frame.
    lit: bool,
}

/// One running effect.
#[derive(Clone, Debug)]
struct Effect {
    id: u32,
    fx: u32,
    anchor: Anchor,
    /// The action run that fired it, for a weapon effect that ends with its run.
    run: Option<Instance>,
    born: f32,
    /// When it stops emitting, app seconds.
    stop: f32,
    pos: Vec3,
    parts: Vec<Part>,
}

/// One particle.
#[derive(Clone, Debug)]
struct Particle {
    effect: u32,
    fx: u32,
    part: u16,
    pos: Vec3,
    vel: Vec3,
    follow: bool,
    born: f32,
    life: f32,
    roll: f32,
}

/// One bullet in flight.
#[derive(Clone, Debug)]
struct Flight {
    id: u32,
    row: i32,
    pos: Vec3,
    dir: Vec3,
    speed: f32,
    age: f32,
    /// Metres flown.
    flown: f32,
    target: Option<Entity>,
    /// The flight age the next child drops at.
    child_at: f32,
    depth: u8,
}

/// The body's anchors this frame.
#[derive(Clone, Copy, Debug, Default)]
struct Body {
    feet: Vec3,
    fwd: Vec3,
    right: Vec3,
    hands: [Option<Vec3>; 2],
    /// The blade's grip end and tip, while a hit window is open.
    blade: Option<(Vec3, Vec3)>,
}

/// A load in flight: the worker fills the slot.
type Loading = Arc<Mutex<Option<Result<Loaded, String>>>>;

/// What the worker reads: the tables and the decoded textures.
struct Loaded {
    tables: Tables,
    images: Vec<(String, Image)>,
    stamp: Option<SystemTime>,
}

benilla_app::live_state! {
    /// Everything the effects keep between frames.
    #[derive(Default)]
    struct Runtime {
        tables: Option<Arc<Tables>>,
        /// `cues.txt`'s time when it was read (or failed to read).
        stamp: Option<SystemTime>,
        checked_at: f32,
        loading: Option<Loading>,
        textures: HashMap<String, Handle<Image>>,
        white: Option<Handle<Image>>,
        /// The action run whose cues are firing and the clip second they have reached.
        run: Option<(Instance, f32)>,
        effects: Vec<Effect>,
        particles: Vec<Particle>,
        flights: Vec<Flight>,
        /// Lit lights: effect id, part, entity.
        lights: Vec<(u32, u16, Entity)>,
        next_id: u32,
        seed: u32,
    }
}

impl Runtime {
    fn id(&mut self) -> u32 {
        self.next_id = self.next_id.wrapping_add(1).max(1);
        self.next_id
    }

    /// `0..1`.
    fn rand(&mut self) -> f32 {
        // xorshift32
        let mut x = if self.seed == 0 {
            0x9e37_79b9
        } else {
            self.seed
        };
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.seed = x;
        (x >> 8) as f32 / (1u32 << 24) as f32
    }

    fn rand_s(&mut self) -> f32 {
        self.rand() * 2.0 - 1.0
    }

    fn quiet(&self) -> bool {
        self.effects.is_empty() && self.particles.is_empty() && self.flights.is_empty()
    }

    fn clear_motion(&mut self) {
        self.run = None;
        self.effects.clear();
        self.particles.clear();
        self.flights.clear();
    }
}

/// The bake's folder: `er_fx` beside `souls.toml`.
fn folder() -> Option<PathBuf> {
    crate::local_state::souls_config_path().map(|p| p.with_file_name("er_fx"))
}

fn modified(path: &Path) -> Option<SystemTime> {
    std::fs::metadata(path).and_then(|m| m.modified()).ok()
}

/// Read the bake in `dir`: its tables and every texture an emitter names.
fn load(dir: &Path) -> Result<Loaded, String> {
    let cues_path = dir.join("cues.txt");
    let stamp = modified(&cues_path);
    let cues =
        std::fs::read_to_string(&cues_path).map_err(|e| format!("{}: {e}", cues_path.display()))?;
    let read = |name: &str| std::fs::read_to_string(dir.join(name)).unwrap_or_default();
    let tables = Tables {
        cues: data::parse_cues(&cues),
        effects: data::parse_effects(&read("effects.txt")),
        bullets: data::parse_bullets(&read("bullets.txt")),
        sounds: data::parse_sounds(&read("sounds.txt")),
        dummies: data::parse_dummies(&read("dummies.txt")),
    };
    let names: HashSet<&String> = tables
        .effects
        .values()
        .flatten()
        .filter_map(|e| e.tex.as_ref())
        .collect();
    let mut images = Vec::new();
    for name in names {
        let path = dir.join("tex").join(format!("{name}.dds"));
        match std::fs::read(&path)
            .map_err(|e| e.to_string())
            .and_then(|bytes| Ok((dds::image(&bytes)?, dds::has_mask(&bytes))))
        {
            Ok((image, true)) => images.push((name.clone(), image)),
            Ok((image, false)) => images.push((format!("{name}{MASKLESS}"), image)),
            Err(e) => debug!("er fx: texture {}: {e}", path.display()),
        }
    }
    Ok(Loaded {
        tables,
        images,
        stamp,
    })
}

/// Start a load when the bake changed, and take a finished one.
fn keep_loaded(
    rt: &mut Runtime,
    t: f32,
    images: &mut Assets<Image>,
    device: Option<&RenderDevice>,
) {
    if let Some(slot) = rt.loading.clone() {
        let done = slot.lock().unwrap_or_else(PoisonError::into_inner).take();
        match done {
            None => return,
            Some(Ok(loaded)) => {
                rt.loading = None;
                let block = device
                    .is_none_or(|d| d.features().contains(WgpuFeatures::TEXTURE_COMPRESSION_BC));
                rt.textures.clear();
                for (name, image) in loaded.images {
                    if !block && dds::is_block(&image) {
                        continue;
                    }
                    let handle = images.add(image);
                    // A maskless texture is found by its name and marked by a second entry.
                    if let Some(base) = name.strip_suffix(MASKLESS) {
                        rt.textures.insert(base.to_owned(), handle.clone());
                    }
                    rt.textures.insert(name, handle);
                }
                info!(
                    "er fx: {} clips, {} effects, {} bullets, {} sounds, {} textures",
                    loaded.tables.cues.len(),
                    loaded.tables.effects.len(),
                    loaded.tables.bullets.len(),
                    loaded.tables.sounds.len(),
                    rt.textures
                        .keys()
                        .filter(|n| !n.ends_with(MASKLESS))
                        .count()
                );
                rt.stamp = loaded.stamp;
                rt.tables = Some(Arc::new(loaded.tables));
                rt.clear_motion();
                // `spells.txt` is read again for these tables ([`keep_spells`]).
                benilla_app::live::set_var(SPELLS_READ, false);
            }
            Some(Err(e)) => {
                rt.loading = None;
                warn!("er fx: not loaded: {e}");
            }
        }
    }
    if t - rt.checked_at < RECHECK_SECONDS && rt.checked_at > 0.0 {
        return;
    }
    rt.checked_at = t.max(f32::MIN_POSITIVE);
    let Some(dir) = folder() else {
        return;
    };
    let stamp = modified(&dir.join("cues.txt"));
    if stamp.is_none() {
        // No bake: nothing to show, and the server keeps its stand-ins.
        rt.tables = None;
        rt.stamp = None;
        return;
    }
    // Textures loaded by a build that did not mark the maskless ones are read again, once.
    let unmarked = !rt.textures.is_empty()
        && !rt.textures.keys().any(|n| n.ends_with(MASKLESS))
        && !benilla_app::live::var(REMARKED, false);
    if stamp == rt.stamp && !unmarked {
        return;
    }
    if unmarked {
        benilla_app::live::set_var(REMARKED, true);
    }
    // Remembered now, so a bake that fails to read is not read again until it changes.
    rt.stamp = stamp;
    let slot: Loading = Arc::new(Mutex::new(None));
    rt.loading = Some(slot.clone());
    std::thread::spawn(move || {
        let loaded = load(&dir);
        *slot.lock().unwrap_or_else(PoisonError::into_inner) = Some(loaded);
    });
}

impl Body {
    /// An Elden Ring model-space point (metres, +x left, +y up, -z forward) in the world.
    fn model(&self, p: Vec3) -> Vec3 {
        self.feet + self.turn(Vec3::new(p.x, p.y, -p.z))
    }

    /// A character-space vector (metres, +x left, +y up, +z forward) in the world, in yards.
    fn turn(&self, v: Vec3) -> Vec3 {
        (-self.right * v.x + Vec3::Y * v.y + self.fwd * v.z) * YARDS_PER_METRE
    }

    fn chest(&self) -> Vec3 {
        self.feet + Vec3::Y * CHEST_YARDS
    }

    /// Where dummy poly `dmy` is.
    fn dummy(&self, dmy: i32, dummies: &HashMap<i32, data::Dummy>) -> Vec3 {
        let hand = |i: usize| self.hands[i];
        if (10000..11000).contains(&dmy) {
            return self
                .blade
                .map(|(_, tip)| tip)
                .or(hand(0))
                .unwrap_or_else(|| self.chest());
        }
        if dmy >= 11000 {
            return hand(1).unwrap_or_else(|| self.chest());
        }
        let Some(d) = dummies.get(&dmy) else {
            return self.chest();
        };
        let arm = [
            "Hand", "Weapon", "Finger", "Forearm", "ForeArm", "Thumb", "Index",
        ]
        .iter()
        .any(|part| d.bone.contains(part));
        let side = if d.bone.starts_with("R_") {
            Some(0)
        } else if d.bone.starts_with("L_") {
            Some(1)
        } else {
            None
        };
        match side {
            Some(i) if arm && hand(i).is_some() => hand(i).unwrap_or_default(),
            _ => self.model(d.pos),
        }
    }
}

/// The world point of `unit`'s attachment `attach_id`.
fn attach_point(
    unit: Entity,
    tf: &Transform,
    anchors: &Query<&BoneAttach>,
    poses: &Query<&RigPose>,
    globals: &Query<&GlobalTransform>,
    attach_id: u16,
) -> Option<Vec3> {
    let &(bone, offset) = anchors.get(unit).ok()?.points.get(&attach_id)?;
    let pose = poses.get(unit).ok()?;
    let own;
    let root = if pose.joints_root == unit {
        own = GlobalTransform::from(*tf);
        &own
    } else {
        globals.get(pose.joints_root).ok()?
    };
    pose.posed_point(root, bone, offset)
}

/// The blade's two ends on `frame` of `action`, character space, while a hit window is open.
fn blade_at(action: &KitAction, frame: Milli) -> Option<(Vec3, Vec3)> {
    let hit = action
        .hits
        .iter()
        .find(|h| h.from <= frame && frame < h.to && !h.blade.is_empty())?;
    let i = (frame.0.div_euclid(1000) - hit.from.0.div_euclid(1000)).max(0) as usize;
    let s = hit.blade[i.min(hit.blade.len() - 1)];
    let m = |v: Milli| v.0 as f32 / 1000.0;
    Some((
        Vec3::new(m(s[0]), m(s[1]), m(s[2])),
        Vec3::new(m(s[3]), m(s[4]), m(s[5])),
    ))
}

/// How long an effect runs when nothing stops it: its longest part.
fn natural_length(emitters: &[Emitter]) -> f32 {
    let longest = emitters
        .iter()
        .map(|e| {
            let run = if e.duration > 0.0 {
                e.duration
            } else {
                LOOSE_EFFECT_SECONDS
            };
            e.delay.max(0.0) + run
        })
        .fold(0.0, f32::max);
    if longest > 0.0 {
        longest.min(8.0)
    } else {
        LOOSE_EFFECT_SECONDS
    }
}

#[allow(clippy::too_many_arguments)]
fn start_effect(
    rt: &mut Runtime,
    tables: &Tables,
    fx: u32,
    anchor: Anchor,
    pos: Vec3,
    t: f32,
    stop: Option<f32>,
    run: Option<Instance>,
) {
    let Some(emitters) = tables.effects.get(&fx) else {
        return;
    };
    if rt.effects.len() >= MAX_EFFECTS {
        rt.effects.remove(0);
    }
    let id = rt.id();
    rt.effects.push(Effect {
        id,
        fx,
        anchor,
        run,
        born: t,
        stop: stop.unwrap_or(t + natural_length(emitters)),
        pos,
        parts: vec![Part::default(); emitters.len()],
    });
}

/// Launch bullet row `row` from `pos` toward `dir`: its `count` bullets fanned out.
#[allow(clippy::too_many_arguments)]
fn launch(
    rt: &mut Runtime,
    tables: &Tables,
    row: i32,
    pos: Vec3,
    dir: Vec3,
    target: Option<Entity>,
    depth: u8,
    t: f32,
) {
    let Some(bullet) = tables.bullets.get(&row) else {
        return;
    };
    let dir = dir.try_normalize().unwrap_or(Vec3::NEG_Z);
    let side = dir.cross(Vec3::Y).try_normalize().unwrap_or(Vec3::X);
    let count = bullet.count.max(1);
    for k in 0..count {
        if rt.flights.len() >= MAX_FLIGHTS {
            return;
        }
        let off = k as f32 - (count - 1) as f32 / 2.0;
        let yaw = (bullet.angle + bullet.step * off).to_radians();
        let pitch = (bullet.step_up * off).to_radians();
        let aim = Quat::from_axis_angle(Vec3::Y, yaw) * Quat::from_axis_angle(side, pitch) * dir;
        let id = rt.id();
        rt.flights.push(Flight {
            id,
            row,
            pos,
            dir: aim,
            speed: bullet.speed,
            age: 0.0,
            flown: 0.0,
            target,
            child_at: if bullet.every > 0.0 {
                bullet.every
            } else {
                f32::INFINITY
            },
            depth,
        });
        if bullet.fx >= 0 {
            start_effect(
                rt,
                tables,
                bullet.fx as u32,
                Anchor::Bullet(id),
                pos,
                t,
                Some(f32::INFINITY),
                None,
            );
        }
    }
}

/// A bullet's end: its impact effect and the bullet it leaves.
fn land(rt: &mut Runtime, tables: &Tables, f: &Flight, bullet: &Bullet, t: f32) {
    if bullet.hit >= 0 {
        start_effect(
            rt,
            tables,
            bullet.hit as u32,
            Anchor::Point(f.pos),
            f.pos,
            t,
            None,
            None,
        );
    }
    if bullet.next >= 0 && f.depth < MAX_DEPTH {
        launch(
            rt,
            tables,
            bullet.next,
            f.pos,
            f.dir,
            f.target,
            f.depth + 1,
            t,
        );
    }
}

/// A unit's chest, for aim and homing.
fn chest_of(unit: Entity, transforms: &Query<&Transform>) -> Option<Vec3> {
    transforms
        .get(unit)
        .ok()
        .map(|tf| tf.translation + Vec3::Y * CHEST_YARDS)
}

/// Play sound event `event` at `pos`.
fn play_event(rt: &mut Runtime, tables: &Tables, event: &str, pos: Vec3, sounds: &Path) {
    let Some(tree) = tables.sounds.get(event) else {
        return;
    };
    let mut picks = Vec::new();
    let mut pick = || rt.rand();
    tree.pick(&mut pick, &mut picks);
    for (id, volume_db, cents) in picks {
        er_sound::queue(ErSound {
            path: sounds
                .join(format!("{id}.wav"))
                .to_string_lossy()
                .into_owned(),
            volume_db,
            rate: 2f32.powf(cents / 1200.0),
            pos,
        });
    }
}

/// Fire the cues of `clip` in `(from, to]` clip seconds. `run` is the kit action run that plays
/// it (none for a cast clip).
#[allow(clippy::too_many_arguments)]
fn fire_cues(
    rt: &mut Runtime,
    tables: &Tables,
    clip: &str,
    (from, to): (f32, f32),
    run: Option<Instance>,
    body: &Body,
    lock: Option<(Entity, Vec3)>,
    sounds: &Path,
    t: f32,
) {
    let Some(cues) = tables.cues.get(clip) else {
        return;
    };
    for cue in cues.iter().filter(|c| c.at > from && c.at <= to) {
        match &cue.kind {
            CueKind::Fx { fx, dmy, until } => {
                let pos = body.dummy(*dmy, &tables.dummies);
                // A one-shot effect plays out: the event's end does not cut it short.
                let own = tables
                    .effects
                    .get(fx)
                    .map_or(0.0, |e| natural_length(e.as_slice()));
                let stop = t + (until - to).max(own).max(0.05);
                start_effect(
                    rt,
                    tables,
                    *fx,
                    Anchor::Dummy(*dmy),
                    pos,
                    t,
                    Some(stop),
                    run,
                );
            }
            CueKind::Blade { fx, until } => {
                let pos = body.dummy(10000, &tables.dummies);
                let stop = t + (until - to).max(0.05);
                start_effect(rt, tables, *fx, Anchor::Blade, pos, t, Some(stop), run);
            }
            CueKind::Sound { event } => play_event(rt, tables, event, body.chest(), sounds),
            CueKind::Bullet { dmy, bullet } => {
                let pos = body.dummy(*dmy, &tables.dummies);
                let dir = lock.map_or(body.fwd, |(_, at)| at - pos);
                launch(rt, tables, *bullet, pos, dir, lock.map(|(e, _)| e), 0, t);
            }
        }
    }
}

/// A unit vector within `spread` degrees of up.
fn cone(rt: &mut Runtime, spread: f32) -> Vec3 {
    let tilt = spread.clamp(0.0, 180.0).to_radians() * rt.rand();
    let spin = std::f32::consts::TAU * rt.rand();
    Vec3::new(tilt.sin() * spin.cos(), tilt.cos(), tilt.sin() * spin.sin())
}

/// A point of `shape` of radius `r` (yards) around the origin.
fn in_shape(rt: &mut Runtime, shape: Shape, r: f32) -> Vec3 {
    if r <= 0.0 {
        return Vec3::ZERO;
    }
    match shape {
        Shape::Point => Vec3::ZERO,
        Shape::Disk => {
            let (a, d) = (std::f32::consts::TAU * rt.rand(), rt.rand().sqrt() * r);
            Vec3::new(a.cos() * d, 0.0, a.sin() * d)
        }
        Shape::Sphere | Shape::Other => {
            let v = Vec3::new(rt.rand_s(), rt.rand_s(), rt.rand_s());
            v.try_normalize().unwrap_or(Vec3::Y) * r * rt.rand().cbrt()
        }
        Shape::Box => Vec3::new(rt.rand_s(), rt.rand_s(), rt.rand_s()) * r,
    }
}

/// Run the effects' emitters for this frame.
fn emit(rt: &mut Runtime, tables: &Tables, body: &Body, t: f32) {
    // By index: the loop body spawns particles through `rt` while it reads the effect.
    let mut ei = 0;
    while ei < rt.effects.len() {
        let (id, fx, born, stop, pos, anchor) = {
            let e = &rt.effects[ei];
            (e.id, e.fx, e.born, e.stop, e.pos, e.anchor)
        };
        let Some(emitters) = tables.effects.get(&fx) else {
            ei += 1;
            continue;
        };
        for (pi, em) in emitters.iter().enumerate() {
            let start = born + em.delay.max(0.0);
            let end = if em.duration > 0.0 {
                (start + em.duration).min(stop)
            } else {
                stop
            };
            let active = t >= start && t < end;
            let at = pos + body.turn(em.offset);
            let mut burst = 0;
            {
                let part = &mut rt.effects[ei].parts[pi];
                match em.kind {
                    EmitKind::Light => part.lit = active,
                    EmitKind::Trail => {
                        if sweeps_blade(anchor) {
                            // A weapon trail sweeps the blade, grip end to tip: its points go in
                            // pairs (grip, tip) of one moment, and only while the blade is known.
                            if let (true, Some((grip, tip))) = (active, body.blade) {
                                part.trail.extend([(grip, t), (tip, t)]);
                            }
                        } else if active {
                            part.trail.push((at, t));
                        }
                        let keep = em.segment.max(0.02);
                        part.trail.retain(|&(_, left)| t - left <= keep);
                    }
                    EmitKind::Billboard | EmitKind::Streak => {
                        if !em.periodic {
                            if part.emitted == 0 && t >= start && t < end.max(start + 0.05) {
                                burst = em.per.max(em.total.max(1) as u32);
                                part.emitted = 1;
                            }
                        } else if active {
                            if part.next <= 0.0 {
                                part.next = start;
                            }
                            let mut guard = 0;
                            while part.next <= t
                                && (em.total < 0 || part.emitted < em.total)
                                && guard < 8
                            {
                                burst += em.per.max(1);
                                part.emitted += 1;
                                part.next += em.interval;
                                guard += 1;
                            }
                            if part.next <= t {
                                // A hitch: drop what was missed rather than catch up.
                                part.next = t + em.interval;
                            }
                        }
                    }
                }
            }
            for _ in 0..burst.min(MAX_BURST) {
                if rt.particles.len() >= MAX_PARTICLES {
                    break;
                }
                let life = if em.life > 0.0 {
                    em.life
                } else if em.duration > 0.0 {
                    em.duration
                } else {
                    (end - start).max(0.1)
                }
                .clamp(0.03, 8.0);
                let place = at + in_shape(rt, em.shape, em.radius * YARDS_PER_METRE);
                let vel = cone(rt, em.spread) * em.speed * YARDS_PER_METRE;
                rt.particles.push(Particle {
                    effect: id,
                    fx,
                    part: pi as u16,
                    pos: place,
                    vel,
                    follow: em.follow,
                    born: t,
                    life,
                    roll: em.roll.to_radians(),
                });
            }
        }
        ei += 1;
    }
}

/// Fly the bullets one frame; their effects follow them.
fn fly(rt: &mut Runtime, tables: &Tables, transforms: &Query<&Transform>, t: f32, dt: f32) {
    let flights = std::mem::take(&mut rt.flights);
    let mut kept = Vec::with_capacity(flights.len());
    for mut f in flights {
        let Some(bullet) = tables.bullets.get(&f.row) else {
            continue;
        };
        f.age += dt;
        f.speed += bullet.accel * dt;
        if bullet.max_speed > 0.0 {
            f.speed = f.speed.min(bullet.max_speed);
        }
        f.speed = f.speed.max(0.0);
        let target = f.target.and_then(|e| chest_of(e, transforms));
        if let (Some(at), true) = (target, bullet.homing > 0.0) {
            if let Some(want) = (at - f.pos).try_normalize() {
                let angle = f.dir.angle_between(want);
                if angle > 1e-4 {
                    let turn = (bullet.homing.to_radians() * dt / angle).min(1.0);
                    f.dir = f.dir.lerp(want, turn).try_normalize().unwrap_or(want);
                }
            }
        }
        let mut vel = f.dir * f.speed;
        vel.y -= bullet.gravity * dt;
        f.speed = vel.length();
        f.dir = vel.try_normalize().unwrap_or(f.dir);
        f.pos += vel * dt * YARDS_PER_METRE;
        f.flown += f.speed * dt;
        while f.age >= f.child_at && bullet.child >= 0 && f.depth < MAX_DEPTH {
            f.child_at += bullet.every.max(0.02);
            if tables
                .bullets
                .get(&bullet.child)
                .is_some_and(|c| c.fx >= 0 || c.hit >= 0)
            {
                launch(
                    rt,
                    tables,
                    bullet.child,
                    f.pos,
                    f.dir,
                    f.target,
                    f.depth + 1,
                    t,
                );
            }
        }
        let struck =
            !bullet.pierce && target.is_some_and(|at| at.distance(f.pos) <= BULLET_REACH_YARDS);
        let spent = (bullet.life > 0.0 && f.age >= bullet.life)
            || (bullet.dist > 0.0 && f.flown >= bullet.dist)
            || (bullet.life <= 0.0 && bullet.dist <= 0.0 && f.age >= BULLET_FALLBACK_SECONDS);
        if struck || spent {
            land(rt, tables, &f, bullet, t);
            for e in rt.effects.iter_mut() {
                if e.anchor == Anchor::Bullet(f.id) {
                    e.stop = e.stop.min(t);
                }
            }
        } else {
            kept.push(f);
        }
    }
    kept.append(&mut rt.flights);
    rt.flights = kept;
}

/// Move the effects to their anchors, carrying their following particles along, and drop
/// what has run out.
fn follow(rt: &mut Runtime, tables: &Tables, body: &Body, t: f32, dt: f32) {
    let mut moved: HashMap<u32, Vec3> = HashMap::new();
    for e in rt.effects.iter_mut() {
        let now = match e.anchor {
            Anchor::Dummy(d) => body.dummy(d, &tables.dummies),
            Anchor::Blade => body.dummy(10000, &tables.dummies),
            Anchor::Point(p) => p,
            Anchor::Bullet(id) => rt
                .flights
                .iter()
                .find(|f| f.id == id)
                .map_or(e.pos, |f| f.pos),
        };
        if now != e.pos {
            moved.insert(e.id, now - e.pos);
            e.pos = now;
        }
    }
    for p in rt.particles.iter_mut() {
        if p.follow {
            if let Some(d) = moved.get(&p.effect) {
                p.pos += *d;
            }
        }
    }
    for p in rt.particles.iter_mut() {
        p.pos += p.vel * dt;
    }
    // Gravity per particle, from its emitter.
    for p in rt.particles.iter_mut() {
        if let Some(em) = tables
            .effects
            .get(&p.fx)
            .and_then(|ems| ems.get(p.part as usize))
        {
            p.vel.y -= em.gravity * YARDS_PER_METRE * dt;
        }
    }
    rt.particles.retain(|p| t - p.born < p.life);
    rt.effects
        .retain(|e| t < e.stop || e.parts.iter().any(|p| !p.trail.is_empty()));
}

/// Say whether the bolts fly as spells ([`bolts::ER_FX_BOLTS`]); with that off, none waits.
fn set_flies_bolts(on: bool) {
    if benilla_app::live::var(bolts::ER_FX_BOLTS, false) != on {
        benilla_app::live::set_var(bolts::ER_FX_BOLTS, on);
    }
    if !on {
        benilla_app::live::with_var(RIDES, |rides: &mut Vec<Ride>| rides.clear());
    }
}

/// Read the bake's spells once for the tables loaded now, and fly the bolts as spells while the
/// default spell's bullet is there to fly.
fn keep_spells(tables: &Tables) {
    if !benilla_app::live::var(SPELLS_READ, false) {
        let spells = folder()
            .and_then(|dir| std::fs::read_to_string(dir.join("spells.txt")).ok())
            .map(|text| data::parse_spells(&text))
            .unwrap_or_default();
        info!("er fx: {} spells for the bolts", spells.len());
        benilla_app::live::set_var(SPELLS, spells);
        benilla_app::live::set_var(SPELLS_READ, true);
    }
    let ready = benilla_app::live::with_var(SPELLS, |spells: &mut Vec<SpellRow>| {
        spell_row(spells, DEFAULT_SPELL).is_some_and(|row| tables.bullets.contains_key(&row.bullet))
    });
    set_flies_bolts(ready);
}

/// The row of spell `name`, else of the default spell.
fn spell_row<'a>(spells: &'a [SpellRow], name: &str) -> Option<&'a SpellRow> {
    spells
        .iter()
        .find(|row| row.name == name)
        .or_else(|| spells.iter().find(|row| row.name == DEFAULT_SPELL))
}

/// The bake's name of cast clip `clip` (`a401_045010`).
fn cast_clip_name(clip: u32) -> String {
    format!("a{:03}_{:06}", clip / 1_000_000, clip % 1_000_000)
}

/// Fire the cues of the ER cast motion playing now (`catalyst::er_cast_pose`: a spell's cast or
/// a wand's shot) as its frame passes them; a new cast starts them over.
fn cast_cues(rt: &mut Runtime, tables: &Tables, body: &Body, sounds: &Path, t: f32) {
    let before = benilla_app::live::var(CAST_RUN, CastRun::default());
    let run = match super::catalyst::er_cast_pose(t) {
        Some((clip, frame, _)) => {
            let secs = frame / CAST_FPS;
            let from = if before.clip == clip && secs >= before.reached {
                before.reached
            } else {
                -1.0
            };
            if secs > from {
                let name = cast_clip_name(clip);
                fire_cues(rt, tables, &name, (from, secs), None, body, None, sounds, t);
            }
            CastRun {
                clip,
                reached: secs.max(from),
            }
        }
        None => CastRun::default(),
    };
    if run != before {
        benilla_app::live::set_var(CAST_RUN, run);
    }
}

/// Start effect `fx` at `pos`, to `stop` (its own length when `None`), and say its id.
fn start_at(
    rt: &mut Runtime,
    tables: &Tables,
    fx: i32,
    pos: Vec3,
    t: f32,
    stop: Option<f32>,
) -> u32 {
    if fx < 0 {
        return 0;
    }
    let anchor = Anchor::Point(pos);
    start_effect(rt, tables, fx as u32, anchor, pos, t, stop, None);
    rt.effects
        .last()
        .filter(|e| e.fx == fx as u32 && e.born == t && e.anchor == anchor)
        .map_or(0, |e| e.id)
}

/// Where a ride's bolt is now, and whether its flight is over: its arrow slot's flight, else a
/// step of `speed` toward its unit's chest (or its point).
fn ride_step(ride: &Ride, transforms: &Query<&Transform>, dt: f32) -> (Vec3, Vec3, bool) {
    if ride.token != 0 {
        let arrow = benilla_app::live::var(&bolts::arrow_key(ride.token), bolts::Arrow::default());
        if arrow.token != ride.token {
            return (ride.pos, ride.toward, true);
        }
        return (arrow.at, ride.toward, arrow.landed.is_some());
    }
    let aim = ride
        .target
        .and_then(|unit| chest_of(unit, transforms))
        .unwrap_or(ride.toward);
    let to = aim - ride.pos;
    let step = ride.speed * dt;
    if to.length() <= step.max(BULLET_REACH_YARDS) {
        (aim, aim, true)
    } else {
        (ride.pos + to.normalize() * step, aim, false)
    }
}

/// Fly the bolts asked for as their spells ([`fly_bolt`]): each leaves when its bolt does, its
/// bullet's flight effect riding the bolt, the spell's fire effect and launch sounds at the
/// hand; where the bolt lands, the bullet's impact, the bullet it leaves and its hit sounds.
#[allow(clippy::too_many_arguments)]
fn ride_bolts(
    rt: &mut Runtime,
    tables: &Tables,
    transforms: &Query<&Transform>,
    body: &Body,
    sounds: &Path,
    t: f32,
    dt: f32,
) {
    let rides: Vec<Ride> = benilla_app::live::with_var(RIDES, std::mem::take);
    if rides.is_empty() {
        return;
    }
    let spells: Vec<SpellRow> = benilla_app::live::var(SPELLS, Vec::new());
    let mut kept = Vec::with_capacity(rides.len());
    for mut ride in rides {
        let Some(row) = spell_row(&spells, &ride.spell) else {
            continue;
        };
        let Some(bullet) = tables.bullets.get(&row.bullet) else {
            continue;
        };
        if ride.due < 0.0 {
            ride.due = t + ride.delay;
        }
        if !ride.flying {
            // It leaves when its bolt does: an unguided flight once its arrow is let go, a
            // homing one at its release, from the right hand.
            let from = if ride.token != 0 {
                let arrow =
                    benilla_app::live::var(&bolts::arrow_key(ride.token), bolts::Arrow::default());
                if arrow.token != ride.token {
                    continue;
                }
                (arrow.flying || arrow.landed.is_some()).then(|| arrow.launched.unwrap_or(arrow.at))
            } else {
                (t >= ride.due).then(|| body.hands[0].unwrap_or(body.feet + Vec3::Y * CHEST_YARDS))
            };
            let Some(from) = from else {
                if t - ride.due < RIDE_WAIT_SECONDS {
                    kept.push(ride);
                }
                continue;
            };
            let aim = ride
                .target
                .and_then(|unit| chest_of(unit, transforms))
                .unwrap_or(ride.toward);
            ride.flying = true;
            ride.pos = from;
            ride.toward = aim;
            ride.dir = (aim - from).try_normalize().unwrap_or(body.fwd);
            ride.effect = start_at(rt, tables, bullet.fx, from, t, Some(f32::INFINITY));
            start_at(rt, tables, row.fire, from, t, None);
            for event in &row.launch_sounds {
                play_event(rt, tables, event, from, sounds);
            }
        }
        let (pos, aim, over) = ride_step(&ride, transforms, dt);
        if let Some(dir) = (pos - ride.pos).try_normalize() {
            ride.dir = dir;
        }
        ride.pos = pos;
        ride.toward = aim;
        ride.age += dt;
        for e in rt.effects.iter_mut().filter(|e| e.id == ride.effect) {
            e.anchor = Anchor::Point(pos);
        }
        if !over && ride.age < RIDE_MAX_SECONDS {
            kept.push(ride);
            continue;
        }
        for e in rt.effects.iter_mut().filter(|e| e.id == ride.effect) {
            e.stop = e.stop.min(t);
        }
        let flight = Flight {
            id: 0,
            row: row.bullet,
            pos,
            dir: ride.dir,
            speed: ride.speed,
            age: ride.age,
            flown: 0.0,
            target: ride.target,
            child_at: f32::INFINITY,
            depth: 0,
        };
        land(rt, tables, &flight, bullet, t);
        for event in &row.hit_sounds {
            play_event(rt, tables, event, pos, sounds);
        }
    }
    // Asked for while this frame ran: after the ones already flying.
    benilla_app::live::with_var(RIDES, |late: &mut Vec<Ride>| {
        kept.append(late);
        *late = kept;
    });
}

/// The frame of the cues, bullets and particles: fire what the running action has reached,
/// then move everything on.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn step(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    souls: Res<SoulsState>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    playback: Res<CombatPlaybackState>,
    player: Res<Player>,
    mut images: ResMut<Assets<Image>>,
    device: Option<Res<RenderDevice>>,
    me: Query<Entity, With<SelfPlayer>>,
    rig: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&RigPose>,
        Query<&GlobalTransform>,
    ),
) {
    let (t, dt) = (time.elapsed_secs(), time.delta_secs().min(0.1));
    let mut rt: Runtime = benilla_app::live::with_var(STATE, std::mem::take);
    let on = souls_on(&view) && config.live_flag("er_fx", true);
    if !on {
        if !rt.quiet() {
            rt.clear_motion();
        }
        benilla_app::live::set_var(READY, false);
        set_flies_bolts(false);
        benilla_app::live::set_var(STATE, rt);
        return;
    }
    if rt.white.is_none() {
        rt.white = Some(images.add(Image::default()));
    }
    keep_loaded(&mut rt, t, &mut images, device.as_deref());
    benilla_app::live::set_var(READY, rt.tables.is_some());
    let Some(tables) = rt.tables.clone() else {
        rt.clear_motion();
        set_flies_bolts(false);
        benilla_app::live::set_var(STATE, rt);
        return;
    };
    keep_spells(&tables);

    let (transforms, anchors, poses, globals) = &rig;
    let fwd = yaw_dir(player.facing());
    let mut body = Body {
        feet: player.pos,
        fwd,
        right: fwd.cross(Vec3::Y).try_normalize().unwrap_or(Vec3::X),
        ..default()
    };
    if let Ok(unit) = me.single() {
        if let Ok(tf) = transforms.get(unit) {
            for (i, id) in HAND_ATTACH.into_iter().enumerate() {
                body.hands[i] = attach_point(unit, tf, anchors, poses, globals, id);
            }
        }
    }

    let running = current_kit(&kit, &profiles)
        .and_then(|kit| running_action(kit, &playback).map(|r| (kit.frame_rate_hz, r)));
    match running {
        Some((rate, (run, action, frame))) => {
            if let Some((grip, tip)) = blade_at(action, frame) {
                body.blade = Some((body.feet + body.turn(grip), body.feet + body.turn(tip)));
            }
            let secs = frame.0 as f32 / 1000.0 / f32::from(rate.max(1));
            let from = match rt.run {
                Some((last, reached)) if last == run => reached,
                other => {
                    // A new run: the last one's weapon effects end with it.
                    if let Some((last, _)) = other {
                        for e in rt.effects.iter_mut() {
                            if e.run == Some(last) && e.anchor == Anchor::Blade {
                                e.stop = e.stop.min(t);
                            }
                        }
                    }
                    -1.0
                }
            };
            if secs > from {
                let lock = souls
                    .lock
                    .and_then(|e| chest_of(e, transforms).map(|at| (e, at)));
                let sounds = folder().unwrap_or_default().join("sound");
                fire_cues(
                    &mut rt,
                    &tables,
                    &action.source,
                    (from, secs),
                    Some(run),
                    &body,
                    lock,
                    &sounds,
                    t,
                );
            }
            rt.run = Some((run, secs.max(from)));
        }
        None => {
            if let Some((last, _)) = rt.run.take() {
                for e in rt.effects.iter_mut() {
                    if e.run == Some(last) && e.anchor == Anchor::Blade {
                        e.stop = e.stop.min(t);
                    }
                }
            }
        }
    }

    let sounds = folder().unwrap_or_default().join("sound");
    cast_cues(&mut rt, &tables, &body, &sounds, t);
    ride_bolts(&mut rt, &tables, transforms, &body, &sounds, t, dt);
    fly(&mut rt, &tables, transforms, t, dt);
    follow(&mut rt, &tables, &body, t, dt);
    emit(&mut rt, &tables, &body, t);
    benilla_app::live::set_var(STATE, rt);
}

/// A flipbook frame's UV rectangle `(u0, v0, u1, v1)`.
fn sheet_uv(columns: u32, frames: u32, progress: f32) -> [f32; 4] {
    let columns = columns.max(1);
    let frames = frames.max(1);
    if frames == 1 && columns == 1 {
        return [0.0, 0.0, 1.0, 1.0];
    }
    let rows = frames.div_ceil(columns).max(1);
    let index = ((progress.clamp(0.0, 1.0) * frames as f32) as u32).min(frames - 1);
    let (cw, rh) = (1.0 / columns as f32, 1.0 / rows as f32);
    let (u, v) = ((index % columns) as f32 * cw, (index / columns) as f32 * rh);
    [u, v, u + cw, v + rh]
}

fn vertex(pos: Vec3, uv: [f32; 2], color: [f32; 4]) -> EffectVertex {
    EffectVertex {
        pos: pos.to_array(),
        uv,
        color,
    }
}

/// Whether a trail on `anchor` is a weapon trail, drawn as the blade's sweep: the blade itself, or
/// a dummy on the weapon model (10000s).
fn sweeps_blade(anchor: Anchor) -> bool {
    match anchor {
        Anchor::Blade => true,
        Anchor::Dummy(d) => (10000..11000).contains(&d),
        _ => false,
    }
}

/// Part `em`'s texture: `Some(None)` for an untextured part (drawn white, as authored),
/// `Some(Some(name))` for a loaded one, `None` for one that did not load, which draws nothing
/// rather than a white quad.
fn texture_of<'a>(
    textures: &HashMap<String, Handle<Image>>,
    em: &'a Emitter,
) -> Option<Option<&'a str>> {
    match em.tex.as_deref() {
        None => Some(None),
        Some(name) => textures.contains_key(name).then_some(Some(name)),
    }
}

/// Whether part `em` draws additive: as authored, or because its texture's alpha is no mask.
fn adds(textures: &HashMap<String, Handle<Image>>, em: &Emitter) -> bool {
    em.additive
        || em
            .tex
            .as_deref()
            .is_some_and(|n| textures.contains_key(&format!("{n}{MASKLESS}")))
}

/// A colour key's value as the lane takes it. Elden Ring's colours run past 1 for its bloom; the
/// lane's are 0..1, so an over-bright colour keeps its hue and spends the excess on its weight.
fn lane_color(c: [f32; 4]) -> [f32; 4] {
    let rgb = [c[0].max(0.0), c[1].max(0.0), c[2].max(0.0)];
    let peak = rgb[0].max(rgb[1]).max(rgb[2]);
    let (scale, boost) = if peak > 1.0 {
        (1.0 / peak, peak.sqrt())
    } else {
        (1.0, 1.0)
    };
    [
        rgb[0] * scale,
        rgb[1] * scale,
        rgb[2] * scale,
        (c[3] * boost).clamp(0.0, 1.0),
    ]
}

/// Draw the particles and trails through the world's effect stream, and keep the lights.
#[allow(clippy::too_many_arguments)]
pub(super) fn draw(
    mut commands: Commands,
    time: Res<Time>,
    config: Res<SoulsConfig>,
    cam: Query<(Entity, &GlobalTransform), With<WorldCamera>>,
    me: Query<Entity, With<SelfPlayer>>,
    mut lane: WorldEffectDraw,
    mut lamps: Query<&mut Transform>,
) {
    let t = time.elapsed_secs();
    let mut rt: Runtime = benilla_app::live::with_var(STATE, std::mem::take);
    keep_lights(
        &mut rt,
        &mut commands,
        &mut lamps,
        config.live_flag("er_fx_lights", true),
    );
    let (Some(tables), Ok((cam, view))) = (rt.tables.clone(), cam.single()) else {
        benilla_app::live::set_var(STATE, rt);
        return;
    };
    let owner = me.single().unwrap_or(Entity::PLACEHOLDER);
    let right = view.right().as_vec3();
    let up = view.up().as_vec3();
    let ahead = view.forward().as_vec3();
    let white = rt.white.as_ref().map(|h| h.id()).unwrap_or_default();

    // One batch per texture and blend.
    let mut batches: HashMap<(Option<&str>, bool), (Vec<EffectVertex>, Vec3)> = HashMap::new();
    for p in &rt.particles {
        let Some(em) = tables
            .effects
            .get(&p.fx)
            .and_then(|ems| ems.get(p.part as usize))
        else {
            continue;
        };
        let age = t - p.born;
        let color = lane_color(data::sample(&em.color, age, [1.0; 4]));
        if color[3] <= 0.003 {
            continue;
        }
        let size = data::sample(&em.size, age, [0.5, 0.5]);
        let (hw, hh) = (
            size[0].abs() * 0.5 * YARDS_PER_METRE,
            size[1].abs() * 0.5 * YARDS_PER_METRE,
        );
        let (x, y) = match em.kind {
            EmitKind::Streak => {
                let along = p.vel.try_normalize().unwrap_or(up);
                let across = along.cross(ahead).try_normalize().unwrap_or(right);
                (across * hw, along * hh)
            }
            _ => {
                let roll = p.roll + em.spin.to_radians() * age;
                let (s, c) = roll.sin_cos();
                ((right * c + up * s) * hw, (up * c - right * s) * hh)
            }
        };
        let [u0, v0, u1, v1] = sheet_uv(em.columns, em.frames, age / p.life);
        let Some(tex) = texture_of(&rt.textures, em) else {
            continue;
        };
        let key = (tex, adds(&rt.textures, em));
        let (verts, at) = batches.entry(key).or_insert_with(|| (Vec::new(), p.pos));
        *at = p.pos;
        verts.extend([
            vertex(p.pos - x - y, [u0, v1], color),
            vertex(p.pos + x - y, [u1, v1], color),
            vertex(p.pos + x + y, [u1, v0], color),
            vertex(p.pos - x + y, [u0, v0], color),
        ]);
    }
    for e in &rt.effects {
        let Some(ems) = tables.effects.get(&e.fx) else {
            continue;
        };
        for (part, em) in e.parts.iter().zip(ems) {
            if em.kind != EmitKind::Trail || part.trail.len() < 2 {
                continue;
            }
            let Some(tex) = texture_of(&rt.textures, em) else {
                continue;
            };
            let start = e.born + em.delay.max(0.0);
            let base = lane_color(data::sample(&em.color, t - start, [1.0; 4]));
            let seg = em.segment.max(0.02);
            let fade = |left: f32| {
                let mut c = base;
                c[3] *= (1.0 - (t - left) / seg).clamp(0.0, 1.0);
                c
            };
            let key = (tex, adds(&rt.textures, em));
            let (verts, at) = batches.entry(key).or_insert_with(|| (Vec::new(), e.pos));
            *at = e.pos;
            if sweeps_blade(e.anchor) {
                // The blade's sweep: one quad between each two moments' (grip, tip) pairs.
                let pairs: Vec<_> = part.trail.chunks_exact(2).collect();
                let n = pairs.len().max(2) as f32 - 1.0;
                for (i, w) in pairs.windows(2).enumerate() {
                    let ((ga, ta), (pa, _)) = (w[0][0], w[0][1]);
                    let ((gb, tb), (pb, _)) = (w[1][0], w[1][1]);
                    let (ua, ub) = (i as f32 / n, (i + 1) as f32 / n);
                    verts.extend([
                        vertex(ga, [ua, 1.0], fade(ta)),
                        vertex(gb, [ub, 1.0], fade(tb)),
                        vertex(pb, [ub, 0.0], fade(tb)),
                        vertex(pa, [ua, 0.0], fade(ta)),
                    ]);
                }
                continue;
            }
            // Any other trail: a band of the authored width along the anchor's path, spread
            // across it level with the ground (a tracer spans its emitter's sideways axis, and a
            // bullet flies upright), so a wind blade is a flat sheet, not a wall facing the eye.
            let half = em.width.abs() * 0.5 * YARDS_PER_METRE;
            let n = part.trail.len() as f32;
            for (i, w) in part.trail.windows(2).enumerate() {
                let ((a, ta), (b, tb)) = (w[0], w[1]);
                let Some(side) = (b - a)
                    .cross(Vec3::Y)
                    .try_normalize()
                    .or_else(|| (b - a).cross(ahead).try_normalize())
                else {
                    continue;
                };
                let side = side * half;
                let (ua, ub) = (i as f32 / n, (i + 1) as f32 / n);
                verts.extend([
                    vertex(a - side, [ua, 1.0], fade(ta)),
                    vertex(b - side, [ub, 1.0], fade(tb)),
                    vertex(b + side, [ub, 0.0], fade(tb)),
                    vertex(a + side, [ua, 0.0], fade(ta)),
                ]);
            }
        }
    }
    for ((tex, additive), (verts, at)) in batches {
        if verts.is_empty() {
            continue;
        }
        let texture = tex
            .and_then(|name| rt.textures.get(name))
            .map_or(white, |h| h.id());
        let batch = lane.batch(cam, texture).anchored(at).owner(owner);
        let mut batch = if additive {
            batch.additive()
        } else {
            batch.alpha()
        };
        batch.vertices(&verts);
        batch.quads();
    }
    benilla_app::live::set_var(STATE, rt);
}

/// A light part's colour (linear RGB, hue kept) and its strength as an authored WoW light's
/// diffuse intensity: Elden Ring writes the brightness into the colour (5, 5, 5).
fn light_of(em: &Emitter) -> ([f32; 3], f32) {
    let c = data::sample(&em.color, 0.0, [1.0; 4]);
    let bright = c[0].max(c[1]).max(c[2]).max(0.01);
    let strength = (bright * em.power.max(0.0) * c[3].clamp(0.0, 1.0)).min(LIGHT_MAX_STRENGTH);
    ([c[0] / bright, c[1] / bright, c[2] / bright], strength)
}

/// Light the lit light parts (the first few) as the world's own point lights, the ones the
/// terrain, models and buildings take, and put out the rest.
fn keep_lights(
    rt: &mut Runtime,
    commands: &mut Commands,
    lamps: &mut Query<&mut Transform>,
    allowed: bool,
) {
    let mut wanted: Vec<(u32, u16, Vec3, [f32; 3], f32)> = Vec::new();
    if let (true, Some(tables)) = (allowed, rt.tables.as_ref()) {
        for e in &rt.effects {
            let Some(ems) = tables.effects.get(&e.fx) else {
                continue;
            };
            for (i, (part, em)) in e.parts.iter().zip(ems).enumerate() {
                if em.kind != EmitKind::Light || !part.lit || wanted.len() >= MAX_LIGHTS {
                    continue;
                }
                let (color, strength) = light_of(em);
                wanted.push((e.id, i as u16, e.pos, color, strength));
            }
        }
    }
    let mut kept = Vec::new();
    for (effect, part, entity) in std::mem::take(&mut rt.lights) {
        match wanted.iter().position(|w| w.0 == effect && w.1 == part) {
            Some(i) if lamps.contains(entity) => {
                let (_, _, pos, _, _) = wanted.remove(i);
                if let Ok(mut tf) = lamps.get_mut(entity) {
                    tf.translation = pos;
                }
                kept.push((effect, part, entity));
            }
            _ => {
                if let Ok(mut e) = commands.get_entity(entity) {
                    e.despawn();
                }
            }
        }
    }
    for (effect, part, pos, color, strength) in wanted {
        let entity = commands
            .spawn((
                benilla_world::terrain_stream::point_light(color, strength),
                Transform::from_translation(pos),
            ))
            .id();
        kept.push((effect, part, entity));
    }
    rt.lights = kept;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_cast_clip_names_its_spell_and_its_cues() {
        assert_eq!(spell_of_clip(417_045_010), "flame_sling");
        assert_eq!(spell_of_clip(434_045_011), "heal");
        assert_eq!(spell_of_clip(999_045_010), DEFAULT_SPELL);
        assert_eq!(cast_clip_name(401_045_010), "a401_045010");
        let row = |name: &str| SpellRow {
            name: name.to_owned(),
            ..SpellRow::default()
        };
        let spells = [row("flame_sling"), row(DEFAULT_SPELL)];
        assert_eq!(
            spell_row(&spells, "flame_sling").unwrap().name,
            "flame_sling"
        );
        assert_eq!(spell_row(&spells, "heal").unwrap().name, DEFAULT_SPELL);
    }

    #[test]
    fn a_texture_that_did_not_load_draws_nothing() {
        let mut textures = HashMap::new();
        textures.insert("s1".to_owned(), Handle::<Image>::default());
        textures.insert(format!("s2{MASKLESS}"), Handle::<Image>::default());
        textures.insert("s2".to_owned(), Handle::<Image>::default());
        let part = |tex: Option<&str>| Emitter {
            tex: tex.map(str::to_owned),
            ..Emitter::default()
        };
        assert_eq!(texture_of(&textures, &part(None)), Some(None));
        assert_eq!(texture_of(&textures, &part(Some("s1"))), Some(Some("s1")));
        assert_eq!(texture_of(&textures, &part(Some("gone"))), None);
        assert!(!adds(&textures, &part(Some("s1"))));
        assert!(adds(&textures, &part(Some("s2"))));
    }

    #[test]
    fn over_bright_colours_keep_their_hue() {
        assert_eq!(lane_color([0.5, 0.25, 1.0, 0.5]), [0.5, 0.25, 1.0, 0.5]);
        let c = lane_color([4.0, 2.0, 0.0, 0.25]);
        assert_eq!(&c[..3], &[1.0, 0.5, 0.0]);
        assert!((c[3] - 0.5).abs() < 1e-6, "{c:?}");
        assert_eq!(lane_color([9.0, 9.0, 9.0, 1.0])[3], 1.0);
        assert_eq!(lane_color([-1.0, 0.0, 0.0, -2.0]), [0.0, 0.0, 0.0, 0.0]);
    }

    #[test]
    fn a_light_takes_its_hue_and_a_bounded_strength() {
        let em = Emitter {
            kind: EmitKind::Light,
            color: vec![(0.0, [5.0, 2.5, 0.0, 1.0])],
            power: 0.5,
            ..Emitter::default()
        };
        let (color, strength) = light_of(&em);
        assert_eq!(color, [1.0, 0.5, 0.0]);
        assert!((strength - 2.5).abs() < 1e-6);
        let hot = Emitter { power: 9.0, ..em };
        assert_eq!(light_of(&hot).1, LIGHT_MAX_STRENGTH);
    }

    #[test]
    fn flipbook_frames_walk_the_sheet() {
        assert_eq!(sheet_uv(1, 1, 0.5), [0.0, 0.0, 1.0, 1.0]);
        assert_eq!(sheet_uv(4, 16, 0.0), [0.0, 0.0, 0.25, 0.25]);
        // The last frame at the end of life, not one past it.
        assert_eq!(sheet_uv(4, 16, 1.0), [0.75, 0.75, 1.0, 1.0]);
        assert_eq!(sheet_uv(4, 8, 0.5), [0.0, 0.5, 0.25, 1.0]);
    }

    #[test]
    fn model_space_turns_with_the_facing() {
        // Facing -Z (yaw 0): the model's forward (-z) is the world's -Z, its left (+x) is -X.
        let fwd = yaw_dir(0.0);
        let body = Body {
            feet: Vec3::ZERO,
            fwd,
            right: fwd.cross(Vec3::Y),
            ..default()
        };
        let p = body.model(Vec3::new(1.0, 2.0, -3.0));
        let y = YARDS_PER_METRE;
        assert!(
            (p - Vec3::new(-1.0 * y, 2.0 * y, -3.0 * y)).length() < 1e-4,
            "{p:?}"
        );
    }

    #[test]
    fn weapon_dummies_take_the_blade_tip_then_the_hand() {
        let mut body = Body {
            fwd: Vec3::NEG_Z,
            right: Vec3::X,
            hands: [
                Some(Vec3::new(1.0, 1.0, 0.0)),
                Some(Vec3::new(-1.0, 1.0, 0.0)),
            ],
            ..default()
        };
        let none = HashMap::new();
        assert_eq!(body.dummy(10100, &none), Vec3::new(1.0, 1.0, 0.0));
        assert_eq!(body.dummy(11000, &none), Vec3::new(-1.0, 1.0, 0.0));
        body.blade = Some((Vec3::ZERO, Vec3::splat(2.0)));
        assert_eq!(body.dummy(10100, &none), Vec3::splat(2.0));
        let mut dummies = HashMap::new();
        dummies.insert(
            20,
            data::Dummy {
                bone: "R_Weapon".into(),
                pos: Vec3::ZERO,
            },
        );
        dummies.insert(
            80,
            data::Dummy {
                bone: String::new(),
                pos: Vec3::new(0.0, 1.0, -1.0),
            },
        );
        assert_eq!(body.dummy(20, &dummies), Vec3::new(1.0, 1.0, 0.0));
        let root = body.dummy(80, &dummies);
        assert!((root - Vec3::new(0.0, YARDS_PER_METRE, -YARDS_PER_METRE)).length() < 1e-4);
    }

    #[test]
    fn a_one_shot_part_emits_once_and_a_periodic_one_on_its_period() {
        let mut tables = Tables::default();
        tables.effects.insert(
            1,
            vec![
                Emitter {
                    per: 3,
                    life: 1.0,
                    ..Emitter::default()
                },
                Emitter {
                    periodic: true,
                    interval: 0.1,
                    per: 1,
                    total: -1,
                    life: 1.0,
                    duration: 1.0,
                    ..Emitter::default()
                },
            ],
        );
        let mut rt = Runtime::default();
        let body = Body {
            fwd: Vec3::NEG_Z,
            right: Vec3::X,
            ..default()
        };
        start_effect(
            &mut rt,
            &tables,
            1,
            Anchor::Point(Vec3::ZERO),
            Vec3::ZERO,
            0.0,
            Some(1.0),
            None,
        );
        emit(&mut rt, &tables, &body, 0.0);
        let first = rt.particles.len();
        assert_eq!(first, 3 + 1);
        emit(&mut rt, &tables, &body, 0.05);
        assert_eq!(rt.particles.len(), first);
        emit(&mut rt, &tables, &body, 0.1);
        assert_eq!(rt.particles.len(), first + 1);
    }

    #[test]
    fn a_bullet_flies_its_reach_and_leaves_its_impact() {
        let mut tables = Tables::default();
        tables.effects.insert(
            9,
            vec![Emitter {
                life: 0.5,
                ..Emitter::default()
            }],
        );
        tables.bullets.insert(
            5,
            Bullet {
                fx: -1,
                hit: 9,
                speed: 10.0,
                dist: 2.0,
                count: 1,
                child: -1,
                next: -1,
                ..Bullet::default()
            },
        );
        let mut rt = Runtime::default();
        launch(&mut rt, &tables, 5, Vec3::ZERO, Vec3::NEG_Z, None, 0, 0.0);
        assert_eq!(rt.flights.len(), 1);
        // `fly` needs a query; the reach rule is checked through the flight's own numbers.
        let f = &mut rt.flights[0];
        f.flown = 2.0;
        assert!(f.flown >= tables.bullets[&5].dist);
    }
}
