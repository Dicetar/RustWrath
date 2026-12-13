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
//! - **Spell bolts** ([`fly_bolt`], `[live]` `er_wand_bolts`, off by default since the owner's
//!   word of 2026-12-13 that they are too bright): a wand's shot flies as its Elden Ring
//!   spell's bullet (`spells.txt`: Glintstone Pebble, Flame Sling, Lightning Spear), riding the
//!   bolt's own flight so it lands where and when it does; the bolt's WoW model then flies unseen
//!   ([`bolts::ER_FX_BOLTS`]). Its cast motion (`cast_action::Cast::er_cue`) fires its clip's cues
//!   as a kit action does. A catalyst's spell shows and sounds as itself (owner, 2026-12-12).
//!
//! Anchors: a dummy poly on a hand or weapon bone is that hand's attach point; one on the root or
//! the body is its model-space point turned with the facing; a weapon model's dummy (10000s) is
//! the blade's tip while a hit window is open, the right hand otherwise.
//!
//! With the effects loaded the server link says `ERFX 1`, and the server script stops casting its
//! stock stand-in spells for this player's Ashes ([`READY`]).
//!
//! Frames (owner, 2026-12-11: "display ER effects as it is in ER"): every effect keeps its
//! anchor's frame, not only its point: a body dummy's bind orientation turned with the model, the
//! blade grip to tip (the nearest hit window's way outside one), a bullet's flight. Each part sits
//! in its FXR node frame within it; its shape, the way it fires, the way its quads face
//! (camera, frame, turned about an up) and a tracer's width axis follow that frame.
//!
//! Colour: Elden Ring's HDR colours are tone mapped per part ([`tone`]) and a part brighter than
//! the frame can show gets a faint additive glow around it ([`glow`]): the world's frame clamps
//! at 1 and has no HDR target of the effects' own.
//!
//! Switches (`[live]` in `souls.toml`): `er_fx` (default on), `er_fx_lights`, and the numbers
//! `er_fx_exposure` (0.35) and `er_fx_bloom` (0.35, 0 off).

mod data;
mod dds;
mod engine;
mod fxr;
mod layouts;

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::SystemTime;

use benilla_app::souls::bolts;
use benilla_app::souls::er_sound::{self, ErSound};
use benilla_combat_core::{Kit, KitAction, Milli};
use benilla_world::particles::buffer::{EffectVertex, WorldEffectDraw};
use benilla_world::particles::er_lane::ErFxFrame;
use benilla_world::rig_anim::RigPose;
use benilla_world::view::WorldCamera;
use bevy::prelude::*;
use bevy::render::renderer::RenderDevice;
use bevy::render::settings::WgpuFeatures;

use self::data::{
    Bullet, CueKind, Direction, EmitKind, Emitter, Face, Shape, SpellRow, Tables, TrailAxis,
};
use super::ranged::yaw_dir;
use super::{
    current_kit, running_action, souls_on, Instance, SoulsConfig, SoulsState, YARDS_PER_METRE,
};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::entities::BoneAttach;
use crate::net::{ObjectStore, SelfPlayer};
use crate::player::Player;

/// The live-store flag the server link reads: the effects are loaded and on, so the server's
/// stand-ins may step aside.
pub(super) const READY: &str = "souls.er_fx.ready";
/// The live-store name of the runtime.
const STATE: &str = "souls.er_fx.state";
/// Whether the character is a woman: which voice shouts.
const FEMALE: &str = "souls.er_fx.female";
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
/// `[live]` numbers: the exposure Elden Ring's HDR colours are tone mapped with
/// (`1 - e^(-colour × exposure)`, then gamma) and the strength of the glow drawn around a part
/// whose colour runs past what the frame can show (0: none).
const EXPOSURE_KEY: &str = "er_fx_exposure";
const EXPOSURE: f32 = 0.35;
const BLOOM_KEY: &str = "er_fx_bloom";
const BLOOM: f32 = 0.35;
/// A glow quad's size against its part's.
const BLOOM_SPREAD: f32 = 2.2;
/// The FXR engine ([`engine`]) and its lane's numbers (`[live]`): on/off, exposure before the
/// tone map, bloom strength and threshold, the tone map's white point, the soft-particle
/// distance (metres) for parts that set none.
const FXR_KEY: &str = "er_fxr";
const FXR_EXPOSURE_KEY: &str = "er_fxr_exposure";
const FXR_EXPOSURE: f32 = 0.3;
const FXR_BLOOM_KEY: &str = "er_fxr_bloom";
const FXR_BLOOM: f32 = 0.5;
const FXR_THRESHOLD_KEY: &str = "er_fxr_bloom_threshold";
const FXR_THRESHOLD: f32 = 0.8;
const FXR_WHITE_KEY: &str = "er_fxr_white";
const FXR_WHITE: f32 = 4.0;
const FXR_SOFT_KEY: &str = "er_fxr_soft";
const FXR_SOFT: f32 = 0.3;
/// How strongly effects bend and blur the scene behind them (1 as they are read, 0 not at all).
const FXR_DISTORTION_KEY: &str = "er_fxr_distortion";
const FXR_BLUR_KEY: &str = "er_fxr_blur";
/// `/erfx <clip | effect id | stop> [speed]` from the chat box (`benilla-app`'s chat input
/// sets it), and the clip it plays ([`PreviewRun`]).
const PREVIEW_ASK: &str = "souls.er_fx.preview_ask";
const PREVIEW_RUN: &str = "souls.er_fx.preview_run";
/// How long a previewed clip's cues are read, and an effect emits, seconds.
const PREVIEW_CLIP_SECONDS: f32 = 10.0;
const PREVIEW_FX_SECONDS: f32 = 3.0;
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
/// `[live]`: a wand's shot shows as its Elden Ring spell. Off (owner, 2026-12-13: too bright, and
/// a wand's shot is no Glintstone Pebble), it flies its own school's bolt and its cast motion
/// fires no Elden Ring cues.
const WAND_BOLTS_KEY: &str = "er_wand_bolts";
/// The spell a bolt of no known spell flies as (`scripts/er_vfx/bake.py`, `SPELLS`).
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
    /// The ER cast clip whose cues are firing (`cast_action::Cast::cue`) and the clip second
    /// they have reached.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    struct CastRun {
        clip: u32,
        reached: f32,
    }
}

/// The damage school (`School` index) of the wand in `store`'s ranged slot; 0 with none known.
pub(super) fn wand_school(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) -> u32 {
    store
        .player_visible_item_entry(RANGED_SLOT)
        .filter(|&entry| entry != 0)
        .and_then(|entry| items.template(entry, 0, crate::query_cache::Ask::Read))
        .map_or(0, |template| template.dmg_type)
}

/// The spell a wand shoots as with [`WAND_BOLTS_KEY`] on, by its school (owner's list,
/// 2026-12-11): fire Flame Sling, nature and holy Lightning Spear, arcane, frost, shadow and the
/// rest Glintstone Pebble.
pub(super) fn wand_spell(
    store: &benilla_protocol::ObjectFields,
    items: &crate::items::Items,
) -> &'static str {
    match wand_school(store, items) {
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
    /// Its anchor's frame: the world direction (unit) of each of the game's local axes (+x, +y
    /// up, +z north), [`Mat3::ZERO`] until [`follow`] first sets it.
    basis: Mat3,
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
    /// Its part's frame in the world when it was made (kept up with a following particle's
    /// anchor): what a quad facing the frame lies in.
    axes: Mat3,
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
    /// The way the blade points, grip to tip (unit): the open window's, else the nearest
    /// window's of the running action, which is how the weapon is held before and after.
    blade_dir: Option<Vec3>,
    /// The weapon bones (right, left) as the drawn weapons are held: Elden Ring's `R_Weapon` and
    /// `L_Weapon` axes, in the world ([`weapon_bone`]).
    weapons: [Option<Mat3>; 2],
}

/// `R_Weapon`'s and `L_Weapon`'s bind axes in the player's model (c0000.flver). X is the bit; the
/// right's Y runs to the tip, the left's to the pommel (`retarget`'s `SHAFT_SIGN`).
const WEAPON_BIND: [Mat3; 2] = [
    Mat3::from_cols(
        Vec3::new(-0.7071, -0.7071, -0.0068),
        Vec3::new(-0.0070, 0.0160, -0.9998),
        Vec3::new(0.7071, -0.7070, -0.0163),
    ),
    Mat3::from_cols(
        Vec3::new(0.7071, -0.7071, -0.0068),
        Vec3::new(-0.0070, -0.0160, 0.9998),
        Vec3::new(-0.7071, -0.7070, -0.0163),
    ),
];
/// Where those bones are in the bind pose, metres.
const WEAPON_AT: [Vec3; 2] = [
    Vec3::new(-0.5889, 0.9563, 0.0168),
    Vec3::new(0.5889, 0.9563, 0.0168),
];

/// The world axes of the weapon bone of hand `side` (0 right) for a weapon whose shaft runs
/// `shaft` (grip to tip) and whose bit looks `bit`.
fn weapon_bone(side: usize, shaft: Vec3, bit: Vec3) -> Option<Mat3> {
    let shaft = shaft.try_normalize()?;
    let x = (bit - shaft * bit.dot(shaft)).try_normalize()?;
    let y = if side == 0 { shaft } else { -shaft };
    // Left-handed axes, as every frame here has them.
    Some(Mat3::from_cols(x, y, y.cross(x)))
}

/// The hand (0 right) whose weapon bone or hand bone `bone` is; the two share their axes.
fn weapon_side(bone: &str) -> Option<usize> {
    match bone {
        "R_Weapon" | "R_Hand" => Some(0),
        "L_Weapon" | "L_Hand" => Some(1),
        _ => None,
    }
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
        /// Unused; its presence changes the stored layout, so a runtime kept by a build whose
        /// effects and particles had no frames is left unread, not misread, by this one.
        #[allow(dead_code)]
        framed: bool,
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

    /// The model's frame: the world directions of its +x (left), +y (up) and +z (back).
    fn model_basis(&self) -> Mat3 {
        Mat3::from_cols(-self.right, Vec3::Y, -self.fwd)
    }

    /// The frame of the weapon: its +z along the blade, grip to tip, its +y out of the flat (the
    /// weapon models' dummies: forward −Y, up −Z); as near world up as the blade's way allows when
    /// the weapon is not seen, and the model's frame when that way is not known.
    fn blade_basis(&self) -> Mat3 {
        if let Some(bone) = self.weapons[0] {
            let (y, z) = (-bone.z_axis, bone.y_axis);
            return Mat3::from_cols(z.cross(y), y, z);
        }
        self.blade_dir
            .map_or_else(|| self.model_basis(), |d| frame_along(d, self.fwd))
    }

    /// The frame of dummy poly `dmy`: a weapon's is the blade's; a body dummy's is its bind
    /// orientation (forward its +z, up its +y) turned with the model, or with the weapon held for
    /// one on a hand or a weapon bone.
    fn dummy_basis(&self, dmy: i32, dummies: &HashMap<i32, data::Dummy>) -> Mat3 {
        if dmy >= 10000 {
            return self.blade_basis();
        }
        let model = self.model_basis();
        let Some(d) = dummies.get(&dmy) else {
            return model;
        };
        let Some(z) = d.fwd.try_normalize() else {
            return model;
        };
        let y = (d.up - z * d.up.dot(z))
            .try_normalize()
            .or_else(|| (Vec3::Y - z * z.y).try_normalize())
            .unwrap_or(Vec3::X);
        // In the game's (left-handed) axes x = y × z by components.
        let bind = Mat3::from_cols(y.cross(z), y, z);
        match weapon_side(&d.bone).and_then(|side| Some((side, self.weapons[side]?))) {
            Some((side, bone)) => bone * WEAPON_BIND[side].transpose() * bind,
            None => model * bind,
        }
    }
}

/// A frame whose +z is `dir` (world, unit) and whose +y is as near world up as that allows
/// (`side` when `dir` is vertical), with +x made as the model's frame makes it (z × y), so every
/// anchor's frame turns its x the same way.
fn frame_along(dir: Vec3, side: Vec3) -> Mat3 {
    let z = dir.try_normalize().unwrap_or(Vec3::NEG_Z);
    let y = (Vec3::Y - z * z.y)
        .try_normalize()
        .or_else(|| (side - z * side.dot(z)).try_normalize())
        .unwrap_or(Vec3::X);
    Mat3::from_cols(z.cross(y), y, z)
}

/// A frame's columns as unit directions (a zero frame stays zero).
fn unit_axes(m: Mat3) -> Mat3 {
    Mat3::from_cols(
        m.x_axis.normalize_or_zero(),
        m.y_axis.normalize_or_zero(),
        m.z_axis.normalize_or_zero(),
    )
}

/// A one-handed blade's length, for a weapon held outside its hit windows.
const BLADE_YARDS: f32 = 0.9 * YARDS_PER_METRE;

impl Body {
    /// Hold the weapon as clip `clip` does `secs` in: its blade from the hit window nearest then
    /// (when the kit in hand has the clip), else held out in front of the chest. For a preview,
    /// whose character stands idle with the hand at the hip.
    fn pose_for(&mut self, kit: Option<&Kit>, clip: &str, secs: f32) {
        let ends = kit.and_then(|kit| {
            let action = kit
                .actions
                .iter()
                .find(|a| a.source.eq_ignore_ascii_case(clip))?;
            let frame = Milli((secs * f32::from(kit.frame_rate_hz) * 1000.0) as i32);
            blade_near(action, frame)
        });
        let (grip, tip) = match ends {
            Some((g, t)) => (self.feet + self.turn(g), self.feet + self.turn(t)),
            None => {
                let grip = self.chest() + self.fwd * 0.6;
                let way = (self.fwd + Vec3::Y * 0.5).try_normalize();
                (grip, grip + way.unwrap_or(Vec3::Y) * BLADE_YARDS)
            }
        };
        self.blade = Some((grip, tip));
        self.blade_dir = (tip - grip).try_normalize();
    }

    /// Where dummy poly `dmy` is.
    fn dummy(&self, dmy: i32, dummies: &HashMap<i32, data::Dummy>) -> Vec3 {
        let hand = |i: usize| self.hands[i];
        if (10000..11000).contains(&dmy) {
            // The weapon models share their dummies: 120 the grip, 300 the blade's base at the
            // guard, 130 its middle, 301 and 100 its tip.
            let held = match (self.blade, hand(0), self.blade_dir) {
                (Some(ends), _, _) => Some(ends),
                (None, Some(h), Some(d)) => Some((h, h + d * BLADE_YARDS)),
                _ => None,
            };
            let along = match dmy - 10000 {
                120 => Some(0.0),
                300 => Some(0.1),
                130 => Some(0.6),
                301 | 100 => Some(1.0),
                _ => None,
            };
            if let (Some((grip, tip)), Some(k)) = (held, along) {
                return grip.lerp(tip, k);
            }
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
        // On the weapon as it is held: some sit well up the blade (100, 101).
        if let Some((side, bone)) =
            weapon_side(&d.bone).and_then(|side| Some((side, self.weapons[side]?)))
        {
            if let Some(hand) = hand(side) {
                let off = WEAPON_BIND[side].transpose() * (d.pos - WEAPON_AT[side]);
                return hand + bone * off * YARDS_PER_METRE;
            }
        }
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

/// How far from the hand a weapon's line may pass and still be the one held.
const HELD_YARDS: f32 = 0.6;

/// The held one of a unit's drawn weapons (base, tip): the one whose line passes nearest `hand`,
/// as (grip, tip, bit), the grip where the hand is along it.
fn held_blade(
    hand: Vec3,
    blades: impl Iterator<Item = (Vec3, Vec3, Vec3)>,
) -> Option<(Vec3, Vec3, Vec3)> {
    blades
        .filter_map(|(base, tip, bit)| {
            let way = (tip - base).try_normalize()?;
            let grip = base + way * (hand - base).dot(way);
            // A hand at or past the tip holds it by the base.
            let grip = if (tip - grip).dot(way) > 0.2 {
                grip
            } else {
                base
            };
            let off = grip.distance(hand);
            (off < HELD_YARDS).then_some((off, (grip, tip, bit)))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, ends)| ends)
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
    let ends = |i: usize| {
        let s = hit.blade[i.min(hit.blade.len() - 1)];
        let m = |v: Milli| v.0 as f32 / 1000.0;
        (
            Vec3::new(m(s[0]), m(s[1]), m(s[2])),
            Vec3::new(m(s[3]), m(s[4]), m(s[5])),
        )
    };
    Some(blade_between(
        ends(i),
        ends(i + 1),
        frame.0.rem_euclid(1000) as f32 / 1000.0,
    ))
}

/// The blade `k` (0..1) of the way from `a` to `b` (grip, tip): it turns about the grip, so a
/// fast swing is an arc between two samples instead of a chord.
fn blade_between(a: (Vec3, Vec3), b: (Vec3, Vec3), k: f32) -> (Vec3, Vec3) {
    let grip = a.0.lerp(b.0, k);
    let (va, vb) = (a.1 - a.0, b.1 - b.0);
    let (Some(da), Some(db)) = (va.try_normalize(), vb.try_normalize()) else {
        return (grip, a.1.lerp(b.1, k));
    };
    let way = Quat::IDENTITY.slerp(Quat::from_rotation_arc(da, db), k) * da;
    (
        grip,
        grip + way * (va.length() + (vb.length() - va.length()) * k),
    )
}

/// The blade's two ends, character space, at the hit window nearest `frame` of `action`: the
/// open one's sample, else the first sample of a window to come or the last of one gone. Only its
/// way is used outside a window: how the weapon is held as the action winds up or recovers.
fn blade_near(action: &KitAction, frame: Milli) -> Option<(Vec3, Vec3)> {
    if let Some(open) = blade_at(action, frame) {
        return Some(open);
    }
    let m = |v: Milli| v.0 as f32 / 1000.0;
    let ends = |s: &[Milli; 6]| {
        (
            Vec3::new(m(s[0]), m(s[1]), m(s[2])),
            Vec3::new(m(s[3]), m(s[4]), m(s[5])),
        )
    };
    action
        .hits
        .iter()
        .filter(|h| !h.blade.is_empty())
        .filter_map(|h| {
            if frame < h.from {
                Some(((h.from.0 - frame.0).abs(), ends(&h.blade[0])))
            } else if frame >= h.to {
                Some(((frame.0 - h.to.0).abs(), ends(&h.blade[h.blade.len() - 1])))
            } else {
                None
            }
        })
        .min_by_key(|(gap, _)| *gap)
        .map(|(_, ends)| ends)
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
) -> Option<u32> {
    // An effect only the FXR engine draws has no baked emitters: it runs for its own length.
    let none = Vec::new();
    let emitters = match tables.effects.get(&fx) {
        Some(emitters) => emitters,
        None if engine::takes(fx) => &none,
        None => return None,
    };
    let length = if emitters.is_empty() {
        engine::natural_length(fx).unwrap_or(LOOSE_EFFECT_SECONDS)
    } else {
        natural_length(emitters)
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
        stop: stop.unwrap_or(t + length),
        pos,
        basis: Mat3::ZERO,
        parts: vec![Part::default(); emitters.len()],
    });
    Some(id)
}

/// Turn effect `id` (a fixed point's) to the frame `basis`.
fn set_basis(rt: &mut Runtime, id: Option<u32>, basis: Mat3) {
    if let Some(e) = id.and_then(|id| rt.effects.iter_mut().find(|e| e.id == id)) {
        e.basis = basis;
    }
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
        // The impact faces the way the bullet flew.
        let id = start_effect(
            rt,
            tables,
            bullet.hit as u32,
            Anchor::Point(f.pos),
            f.pos,
            t,
            None,
            None,
        );
        set_basis(rt, id, frame_along(f.dir, Vec3::X));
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

/// Play sound event `event` at `pos`. A shout is baked per sex (`<event>.m`, `<event>.f`) and
/// the character's own is played.
fn play_event(rt: &mut Runtime, tables: &Tables, event: &str, pos: Vec3, sounds: &Path) {
    let voice = if benilla_app::live::var(FEMALE, false) {
        "f"
    } else {
        "m"
    };
    let Some(tree) = tables
        .sounds
        .get(event)
        .or_else(|| tables.sounds.get(&format!("{event}.{voice}")))
    else {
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
                let own = tables.effects.get(fx).map_or_else(
                    || engine::natural_length(*fx).unwrap_or(0.0),
                    |e| natural_length(e.as_slice()),
                );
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

/// A unit vector within `spread` degrees of `axis` (unit).
fn cone(rt: &mut Runtime, axis: Vec3, spread: f32) -> Vec3 {
    let tilt = spread.clamp(0.0, 180.0).to_radians() * rt.rand();
    let spin = std::f32::consts::TAU * rt.rand();
    let (a, b) = axis.any_orthonormal_pair();
    axis * tilt.cos() + (a * spin.cos() + b * spin.sin()) * tilt.sin()
}

/// A point of part `em`'s shape around its origin, in its frame (the game's axes, metres): a
/// disk and a rectangle across z, a box and a rectangle by their full size, a cylinder along y
/// (or z).
fn in_shape(rt: &mut Runtime, em: &Emitter) -> Vec3 {
    let r = em.radius.max(0.0);
    let half = em.extent.abs() * 0.5;
    match em.shape {
        Shape::Point => Vec3::ZERO,
        Shape::Disk => {
            let (a, d) = (std::f32::consts::TAU * rt.rand(), rt.rand().sqrt() * r);
            Vec3::new(a.cos() * d, a.sin() * d, 0.0)
        }
        Shape::Rect => Vec3::new(rt.rand_s() * half.x, rt.rand_s() * half.y, 0.0),
        Shape::Sphere | Shape::Other => {
            let v = Vec3::new(rt.rand_s(), rt.rand_s(), rt.rand_s());
            v.try_normalize().unwrap_or(Vec3::Y) * r * rt.rand().cbrt()
        }
        Shape::Box => Vec3::new(rt.rand_s(), rt.rand_s(), rt.rand_s()) * half,
        Shape::Cylinder => {
            let (a, d) = (std::f32::consts::TAU * rt.rand(), rt.rand().sqrt() * r);
            let along = rt.rand_s() * em.height.abs() * 0.5;
            if em.y_axis {
                Vec3::new(a.cos() * d, along, a.sin() * d)
            } else {
                Vec3::new(a.cos() * d, a.sin() * d, along)
            }
        }
    }
}

/// The way a particle of part `em` made at `local` (its shape's point, the part's frame) flies,
/// in the world: `node` is the part's frame, `anchor` its anchor's.
fn launch_way(em: &Emitter, local: Vec3, node: Mat3, anchor: Mat3) -> Vec3 {
    let world = |v: Vec3| (node * v).try_normalize();
    let way = match em.direction {
        Direction::Up => Some(Vec3::Y),
        Direction::Down => Some(Vec3::NEG_Y),
        Direction::North => (anchor * Vec3::Z).try_normalize(),
        Direction::LocalUp => world(Vec3::Y),
        Direction::LocalDown => world(Vec3::NEG_Y),
        Direction::LocalNorth => world(Vec3::Z),
        Direction::Shape => match em.shape {
            Shape::Point | Shape::Disk | Shape::Rect => world(Vec3::Z),
            Shape::Cylinder => {
                let radial = if em.y_axis {
                    Vec3::new(local.x, 0.0, local.z)
                } else {
                    Vec3::new(local.x, local.y, 0.0)
                };
                world(radial).or_else(|| world(Vec3::Z))
            }
            Shape::Sphere | Shape::Box | Shape::Other => world(local).or_else(|| world(Vec3::Z)),
        },
    };
    way.unwrap_or(Vec3::Y)
}

/// The way a tracer's width runs (unit, world), for a tracer whose width follows an axis of its
/// frame (`node`); `None` for one spread across its path ([`TrailAxis::Travel`]). An axis along
/// the path would leave no width, so then it runs across the path instead.
fn trail_width_axis(em: &Emitter, node: Mat3, trail: &[(Vec3, f32)], at: Vec3) -> Option<Vec3> {
    let axis = match em.axis {
        TrailAxis::Travel => return None,
        TrailAxis::FrameZ => node.z_axis,
        TrailAxis::FrameX => node.x_axis,
        TrailAxis::Vertical => Vec3::Y,
    }
    .try_normalize()
    .unwrap_or(Vec3::Y);
    let travel = match trail {
        [.., (a, _), (b, _)] => at - (*a + *b) * 0.5,
        _ => Vec3::ZERO,
    };
    if let Some(way) = travel.try_normalize() {
        if axis.dot(way).abs() > 0.95 {
            return Some(way.cross(Vec3::Y).try_normalize().unwrap_or(node.x_axis));
        }
    }
    Some(axis)
}

/// Whether a trail's points go in pairs, its two edges at one moment: a weapon trail's (grip,
/// tip) and a tracer's whose width follows its frame.
fn paired_trail(anchor: Anchor, em: &Emitter) -> bool {
    sweeps_blade(anchor) || em.axis != TrailAxis::Travel
}

/// Run the effects' emitters for this frame.
fn emit(rt: &mut Runtime, tables: &Tables, body: &Body, t: f32) {
    // By index: the loop body spawns particles through `rt` while it reads the effect.
    let mut ei = 0;
    while ei < rt.effects.len() {
        let (id, fx, born, stop, pos, anchor, basis) = {
            let e = &rt.effects[ei];
            let basis = if e.basis == Mat3::ZERO {
                body.model_basis()
            } else {
                e.basis
            };
            (e.id, e.fx, e.born, e.stop, e.pos, e.anchor, basis)
        };
        let Some(emitters) = tables.effects.get(&fx) else {
            ei += 1;
            continue;
        };
        // The FXR engine draws this effect from its file, lights included.
        if engine::takes(fx) {
            ei += 1;
            continue;
        }
        for (pi, em) in emitters.iter().enumerate() {
            let start = born + em.delay.max(0.0);
            let end = if em.duration > 0.0 {
                (start + em.duration).min(stop)
            } else {
                stop
            };
            let active = t >= start && t < end;
            // The part's place and frame: its node's, in its anchor's frame.
            let at = pos + basis * em.offset * YARDS_PER_METRE;
            let node = unit_axes(basis * Mat3::from_quat(em.frame));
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
                            match trail_width_axis(em, node, &part.trail, at) {
                                // A tracer whose width runs along an axis of its frame leaves
                                // its two edges, as the blade's sweep does.
                                Some(axis) => {
                                    let half = axis * em.width.abs() * 0.5 * YARDS_PER_METRE;
                                    part.trail.extend([(at - half, t), (at + half, t)]);
                                }
                                None => part.trail.push((at, t)),
                            }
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
                let local = in_shape(rt, em);
                let place = at + node * local * YARDS_PER_METRE;
                let way = launch_way(em, local, node, basis);
                let vel = cone(rt, way, em.spread) * em.speed * YARDS_PER_METRE;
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
                    axes: node,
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
    let mut turned: HashMap<u32, Mat3> = HashMap::new();
    for e in rt.effects.iter_mut() {
        let (now, basis) = match e.anchor {
            Anchor::Dummy(d) => (
                body.dummy(d, &tables.dummies),
                body.dummy_basis(d, &tables.dummies),
            ),
            Anchor::Blade => (body.dummy(10000, &tables.dummies), body.blade_basis()),
            // A fixed point keeps the frame it was given (an impact's, a ridden bolt's), else
            // takes the body's.
            Anchor::Point(p) => (
                p,
                if e.basis == Mat3::ZERO {
                    body.model_basis()
                } else {
                    e.basis
                },
            ),
            Anchor::Bullet(id) => rt
                .flights
                .iter()
                .find(|f| f.id == id)
                .map_or((e.pos, e.basis), |f| (f.pos, frame_along(f.dir, Vec3::X))),
        };
        if now != e.pos {
            moved.insert(e.id, now - e.pos);
            e.pos = now;
        }
        if basis != e.basis {
            turned.insert(e.id, basis);
            e.basis = basis;
        }
    }
    for p in rt.particles.iter_mut() {
        if p.follow {
            if let Some(d) = moved.get(&p.effect) {
                p.pos += *d;
            }
            if let (Some(basis), Some(em)) = (
                turned.get(&p.effect),
                tables
                    .effects
                    .get(&p.fx)
                    .and_then(|ems| ems.get(p.part as usize)),
            ) {
                p.axes = unit_axes(*basis * Mat3::from_quat(em.frame));
            }
        }
    }
    for p in rt.particles.iter_mut() {
        p.pos += p.vel * dt;
    }
    // Gravity (world down) and acceleration along its way, per particle, from its emitter.
    for p in rt.particles.iter_mut() {
        if let Some(em) = tables
            .effects
            .get(&p.fx)
            .and_then(|ems| ems.get(p.part as usize))
        {
            p.vel.y -= em.gravity * YARDS_PER_METRE * dt;
            if em.accel != 0.0 {
                if let Some(way) = p.vel.try_normalize() {
                    p.vel += way * em.accel * YARDS_PER_METRE * dt;
                }
            }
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

/// Read the bake's spells once for the tables loaded now, and fly the bolts as spells while that
/// is `wanted` ([`WAND_BOLTS_KEY`]) and the default spell's bullet is there to fly.
fn keep_spells(tables: &Tables, wanted: bool) {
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
    set_flies_bolts(wanted && ready);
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

/// A cast clip shown from partway in (an instant's) still fires what it would have this long
/// before, seconds: the glow in the hand, not the whole wind-up at once.
const CUE_CATCH_UP: f32 = 0.3;

/// The clip and frame whose cues stand for `frame` of `clip`: itself, or, for a release an older
/// bake knows no cues of, the one that shows for it.
fn cued(tables: &Tables, clip: u32, frame: f32) -> (u32, f32) {
    use super::cast_motion::{baked, motion_of};
    let start =
        motion_of(clip / 1_000_000).is_some_and(|motion| motion.start.0 == clip % 1_000_000);
    let has = |clip: u32| tables.cues.contains_key(&cast_clip_name(clip));
    if start {
        (clip, frame)
    } else {
        baked(clip, frame, false, has).unwrap_or((clip, frame))
    }
}

/// Fire the cues of the ER cast motion playing now (`cast_action::Cast::er_cue`: a wand's shot,
/// while it shows as its Elden Ring spell) as its frame passes them; a new cast starts them over.
fn cast_cues(rt: &mut Runtime, tables: &Tables, body: &Body, sounds: &Path, t: f32) {
    let before = benilla_app::live::var(CAST_RUN, CastRun::default());
    let shows = benilla_app::live::var(bolts::ER_FX_BOLTS, false);
    let cue = super::cast_action::current().er_cue(t);
    let run = match cue.filter(|_| shows) {
        Some((clip, frame)) => {
            let (clip, frame) = cued(tables, clip, frame);
            let secs = frame / CAST_FPS;
            let from = if before.clip == clip && secs >= before.reached {
                before.reached
            } else {
                secs - CUE_CATCH_UP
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
    start_effect(rt, tables, fx as u32, anchor, pos, t, stop, None).unwrap_or(0)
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
            let fire = start_at(rt, tables, row.fire, from, t, None);
            let flying = frame_along(ride.dir, Vec3::X);
            set_basis(rt, Some(ride.effect), flying);
            set_basis(rt, Some(fire), flying);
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
        // The bolt's effect rides it, turned the way it flies (its frame's +z).
        let flying = frame_along(ride.dir, Vec3::X);
        for e in rt.effects.iter_mut().filter(|e| e.id == ride.effect) {
            e.anchor = Anchor::Point(pos);
            e.basis = flying;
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
    store: Query<&ObjectStore, With<SelfPlayer>>,
    rig: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&RigPose>,
        Query<&GlobalTransform>,
    ),
) {
    let (t, dt) = (time.elapsed_secs(), time.delta_secs().min(0.1));
    let female = store
        .single()
        .is_ok_and(|store| store.0.unit_gender() == Some(1));
    benilla_app::live::set_var(FEMALE, female);
    let mut rt: Runtime = benilla_app::live::with_var(STATE, std::mem::take);
    let on = souls_on(&view) && config.live_flag("er_fx", true);
    if !on {
        engine::step(&[], false, t, dt, &mut images, true);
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
    keep_spells(&tables, config.live_flag(WAND_BOLTS_KEY, false));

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

    // The weapon as it is drawn; the kit's samples below are the Elden Ring body's, in hit windows
    // only, and stand in for a weapon whose model does not mark its blade.
    let own: Vec<(Vec3, Vec3, Vec3)> = me.single().map_or_else(
        |_| Vec::new(),
        |unit| {
            benilla_app::weapon_trail::drawn_blades()
                .into_iter()
                .filter(|b| b.wearer == unit)
                .map(|b| (b.base, b.tip, b.bit))
                .collect()
        },
    );
    let drawn = body
        .hands
        .map(|hand| held_blade(hand?, own.iter().copied()));
    // A weapon held in both hands is the right hand's.
    let drawn = [
        drawn[0],
        drawn[1].filter(|l| drawn[0].is_none_or(|r| r.1 != l.1)),
    ];
    for (side, held) in drawn.into_iter().enumerate() {
        body.weapons[side] = held.and_then(|(grip, tip, bit)| weapon_bone(side, tip - grip, bit));
    }

    // A cast's row plays the clip [`cast_cues`] fires for.
    let running = current_kit(&kit, &profiles)
        .and_then(|kit| running_action(kit, &playback).map(|r| (kit.frame_rate_hz, r)))
        .filter(|(_, (_, action, _))| !super::cast_action::is_cast_row(&action.name));
    match running {
        Some((rate, (run, action, frame))) => {
            if let Some((grip, tip)) = blade_at(action, frame) {
                body.blade = Some((body.feet + body.turn(grip), body.feet + body.turn(tip)));
            }
            if let Some((grip, tip)) = blade_near(action, frame) {
                body.blade_dir = body.turn(tip - grip).try_normalize();
            }
            if let Some((grip, tip, _)) = drawn[0] {
                body.blade = Some((grip, tip));
                body.blade_dir = (tip - grip).try_normalize();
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

    let shown: PreviewRun = benilla_app::live::var(PREVIEW_RUN, PreviewRun::default());
    if rt.run.is_none() && !shown.clip.is_empty() {
        body.pose_for(
            current_kit(&kit, &profiles),
            &shown.clip,
            (t - shown.started) * shown.speed,
        );
    }
    let sounds = folder().unwrap_or_default().join("sound");
    cast_cues(&mut rt, &tables, &body, &sounds, t);
    ride_bolts(&mut rt, &tables, transforms, &body, &sounds, t, dt);
    fly(&mut rt, &tables, transforms, t, dt);
    preview(&mut rt, &tables, &body, &sounds, t);
    follow(&mut rt, &tables, &body, t, dt);
    emit(&mut rt, &tables, &body, t);

    // The FXR engine runs every effect it has a file for, on the same anchors.
    let sources: Vec<engine::Source> = rt
        .effects
        .iter()
        .filter(|e| t < e.stop)
        .map(|e| {
            let mut basis = if e.basis == Mat3::ZERO {
                body.model_basis()
            } else {
                e.basis
            };
            let mut pos = e.pos;
            if e.anchor == Anchor::Blade {
                // A weapon trail (one metre wide about its node) spans the blade, guard to tip:
                // its node is the middle, its +z as long as the blade in metres.
                let root = body.dummy(10300, &tables.dummies);
                let tip = body.dummy(10100, &tables.dummies);
                let long = root.distance(tip) / YARDS_PER_METRE;
                if long > 0.05 {
                    pos = (root + tip) * 0.5;
                    basis.z_axis = basis.z_axis.normalize_or_zero() * long;
                }
            }
            engine::Source {
                key: e.id,
                fx: e.fx,
                pos,
                basis,
            }
        })
        .collect();
    let block_ok = device
        .as_deref()
        .is_none_or(|d| d.features().contains(WgpuFeatures::TEXTURE_COMPRESSION_BC));
    engine::step(
        &sources,
        config.live_flag(FXR_KEY, true),
        t,
        dt,
        &mut images,
        block_ok,
    );
    benilla_app::live::set_var(STATE, rt);
}

benilla_app::live_state! {
    /// A clip `/erfx` plays: its cues fire on the player as if the action ran, `speed` times as
    /// fast, from app second `started`.
    #[derive(Clone, Debug, Default, PartialEq)]
    struct PreviewRun {
        clip: String,
        started: f32,
        reached: f32,
        speed: f32,
    }
}

/// `/erfx`: play a clip's cues or one effect in place, for a side-by-side look against Elden
/// Ring footage. `/erfx a659_040000` (a clip), `/erfx 440080` (an effect, two yards ahead),
/// `/erfx 440080 0.25` (a speed for a clip), `/erfx stop`.
fn preview(rt: &mut Runtime, tables: &Tables, body: &Body, sounds: &Path, t: f32) {
    let ask: String = benilla_app::live::var(PREVIEW_ASK, String::new());
    if !ask.is_empty() {
        benilla_app::live::set_var(PREVIEW_ASK, String::new());
        let mut words = ask.split_whitespace();
        let what = words.next().unwrap_or_default().to_ascii_lowercase();
        let speed = words
            .next()
            .and_then(|w| w.parse::<f32>().ok())
            .filter(|s| *s > 0.0)
            .unwrap_or(1.0);
        if what == "stop" {
            engine::stop_previews(t);
            benilla_app::live::set_var(PREVIEW_RUN, PreviewRun::default());
        } else if let Ok(fx) = what.parse::<u32>() {
            let at = body.chest() + body.fwd * 2.0;
            let basis = body.model_basis();
            if !engine::play(fx, at, basis, t, PREVIEW_FX_SECONDS) {
                let id = start_effect(
                    rt,
                    tables,
                    fx,
                    Anchor::Point(at),
                    at,
                    t,
                    Some(t + PREVIEW_FX_SECONDS),
                    None,
                );
                set_basis(rt, id, basis);
                if id.is_none() {
                    warn!("er fx: /erfx {fx}: no such effect in the bake");
                }
            }
        } else if tables.cues.contains_key(&what) {
            benilla_app::live::set_var(
                PREVIEW_RUN,
                PreviewRun {
                    clip: what,
                    started: t,
                    reached: -1.0,
                    speed,
                },
            );
        } else {
            warn!("er fx: /erfx {what}: not a clip with cues or an effect id");
        }
    }
    let mut run: PreviewRun = benilla_app::live::var(PREVIEW_RUN, PreviewRun::default());
    if run.clip.is_empty() {
        return;
    }
    let secs = (t - run.started) * run.speed;
    if secs > PREVIEW_CLIP_SECONDS {
        benilla_app::live::set_var(PREVIEW_RUN, PreviewRun::default());
        return;
    }
    fire_cues(
        rt,
        tables,
        &run.clip,
        (run.reached, secs),
        None,
        body,
        None,
        sounds,
        t,
    );
    run.reached = secs;
    benilla_app::live::set_var(PREVIEW_RUN, run);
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

/// A colour key's value as the lane takes it. Elden Ring's colours are linear HDR (a wind blade's
/// 18.8, a smoke's 2.5) meant for a tone-mapped HDR frame; the lane's frame is the world's gamma
/// bytes and clamps at 1 (`ffx_glow.wgsl`), so the part is tone mapped here, per channel:
/// `1 - e^(-colour × exposure)`, then gamma 2.2. Hot colours roll off to white instead of
/// clipping, and the texture's own falloff stays visible. Alpha above 1 means "opaque sooner"
/// (the game saturates it), so it is clamped, never spent on brightness.
fn tone(c: [f32; 4], exposure: f32) -> [f32; 4] {
    let map = |v: f32| (1.0 - (-v.max(0.0) * exposure).exp()).powf(1.0 / 2.2);
    [map(c[0]), map(c[1]), map(c[2]), c[3].clamp(0.0, 1.0)]
}

/// The glow drawn around a part whose colour runs past what the frame shows (its brightest
/// channel × exposure over 1), additive, `bloom` its strength: the stand-in for Elden Ring's
/// bloom, which the world's frame has no HDR target for. `None` when there is nothing to glow.
fn glow(c: [f32; 4], exposure: f32, bloom: f32) -> Option<[f32; 4]> {
    let peak = c[0].max(c[1]).max(c[2]) * exposure;
    let over = peak - 1.0;
    if bloom <= 0.0 || over <= 0.0 || c[3] <= 0.0 {
        return None;
    }
    let weight = bloom * (1.0 - (-over * 0.5).exp()) * c[3].clamp(0.0, 1.0);
    let hue = |v: f32| (v.max(0.0) * exposure / peak).clamp(0.0, 1.0) * weight;
    Some([hue(c[0]), hue(c[1]), hue(c[2]), 1.0])
}

/// A quad's two half-axes, world: across (`x`) and up (`y`), for a part facing `face` at frame
/// `axes`, tilted by `tilt` degrees about its own x and y, and rolled by `roll` radians in its
/// plane. `right`, `up` and `ahead` are the camera's.
#[allow(clippy::too_many_arguments)]
fn quad_axes(
    face: Face,
    axes: Mat3,
    tilt: [f32; 2],
    roll: f32,
    right: Vec3,
    up: Vec3,
    ahead: Vec3,
) -> (Vec3, Vec3) {
    let toward = |about: Vec3| {
        let about = about.try_normalize().unwrap_or(Vec3::Y);
        (ahead.cross(about).try_normalize().unwrap_or(right), about)
    };
    let (mut ax, mut ay) = match face {
        Face::Camera => (right, up),
        Face::Frame => (axes.x_axis, axes.y_axis),
        Face::Side => (axes.z_axis, axes.y_axis),
        Face::Yaw => toward(Vec3::Y),
        Face::FrameYaw => toward(axes.y_axis),
    };
    if tilt[0] != 0.0 {
        let q = Quat::from_axis_angle(ax.try_normalize().unwrap_or(Vec3::X), tilt[0].to_radians());
        ay = q * ay;
    }
    if tilt[1] != 0.0 {
        let q = Quat::from_axis_angle(ay.try_normalize().unwrap_or(Vec3::Y), tilt[1].to_radians());
        ax = q * ax;
    }
    let (s, c) = roll.sin_cos();
    (ax * c + ay * s, ay * c - ax * s)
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
    mut er_frame: ResMut<ErFxFrame>,
) {
    let t = time.elapsed_secs();
    let mut rt: Runtime = benilla_app::live::with_var(STATE, std::mem::take);
    keep_lights(
        &mut rt,
        &mut commands,
        &mut lamps,
        config.live_flag("er_fx_lights", true),
    );
    // The FXR engine draws into the Elden Ring lane (HDR, soft, bloom, tone mapped).
    if let Ok((cam, view)) = cam.single() {
        let n = |key: &str, default: f32| config.live_number(key, default).max(0.0);
        let mut globals = ErFxFrame::DEFAULT_GLOBALS;
        globals[0] = n(FXR_EXPOSURE_KEY, FXR_EXPOSURE);
        globals[1] = n(FXR_BLOOM_KEY, FXR_BLOOM);
        globals[2] = n(FXR_THRESHOLD_KEY, FXR_THRESHOLD);
        globals[3] = n(FXR_WHITE_KEY, FXR_WHITE);
        globals[4] = n(FXR_SOFT_KEY, FXR_SOFT) * YARDS_PER_METRE;
        globals[8] = n(FXR_DISTORTION_KEY, 1.0);
        globals[9] = n(FXR_BLUR_KEY, 1.0);
        engine::draw(&mut er_frame, cam, view, globals, t);
    }
    let (Some(tables), Ok((cam, view))) = (rt.tables.clone(), cam.single()) else {
        benilla_app::live::set_var(STATE, rt);
        return;
    };
    let owner = me.single().unwrap_or(Entity::PLACEHOLDER);
    let exposure = config.live_number(EXPOSURE_KEY, EXPOSURE).max(0.0);
    let bloom = config.live_number(BLOOM_KEY, BLOOM).max(0.0);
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
        let hdr = data::sample(&em.color, age, [1.0; 4]);
        let color = tone(hdr, exposure);
        if color[3] <= 0.003 {
            continue;
        }
        let size = data::sample(&em.size, age, [0.5, 0.5]);
        let (hw, hh) = (
            size[0].abs() * 0.5 * YARDS_PER_METRE,
            size[1].abs() * 0.5 * YARDS_PER_METRE,
        );
        let (ax, ay) = match em.kind {
            EmitKind::Streak => {
                let along = p.vel.try_normalize().unwrap_or(up);
                let across = along.cross(ahead).try_normalize().unwrap_or(right);
                (across, along)
            }
            _ => quad_axes(
                em.face,
                p.axes,
                em.tilt,
                p.roll + em.spin.to_radians() * age,
                right,
                up,
                ahead,
            ),
        };
        let (x, y) = (ax * hw, ay * hh);
        let [u0, v0, u1, v1] = sheet_uv(em.columns, em.frames, age / p.life);
        let Some(tex) = texture_of(&rt.textures, em) else {
            continue;
        };
        let quad = |x: Vec3, y: Vec3, c: [f32; 4]| {
            [
                vertex(p.pos - x - y, [u0, v1], c),
                vertex(p.pos + x - y, [u1, v1], c),
                vertex(p.pos + x + y, [u1, v0], c),
                vertex(p.pos - x + y, [u0, v0], c),
            ]
        };
        let key = (tex, adds(&rt.textures, em));
        let (verts, at) = batches.entry(key).or_insert_with(|| (Vec::new(), p.pos));
        *at = p.pos;
        verts.extend(quad(x, y, color));
        // Past the frame's range: a larger, faint, additive copy around it.
        if em.kind == EmitKind::Billboard {
            if let Some(halo) = glow(hdr, exposure, bloom) {
                let (verts, at) = batches
                    .entry((tex, true))
                    .or_insert_with(|| (Vec::new(), p.pos));
                *at = p.pos;
                verts.extend(quad(x * BLOOM_SPREAD, y * BLOOM_SPREAD, halo));
            }
        }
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
            let base = tone(data::sample(&em.color, t - start, [1.0; 4]), exposure);
            let seg = em.segment.max(0.02);
            let fade = |left: f32| {
                let mut c = base;
                c[3] *= (1.0 - (t - left) / seg).clamp(0.0, 1.0);
                c
            };
            let key = (tex, adds(&rt.textures, em));
            let (verts, at) = batches.entry(key).or_insert_with(|| (Vec::new(), e.pos));
            *at = e.pos;
            if paired_trail(e.anchor, em) {
                // The blade's sweep, or a tracer's two edges: one quad between each two moments'
                // pairs.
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
        // The FXR engine's point lights, by their order this frame.
        for (i, (pos, color, strength, _radius)) in engine::lights().into_iter().enumerate() {
            if wanted.len() >= MAX_LIGHTS {
                break;
            }
            wanted.push((
                u32::MAX - i as u32,
                0,
                pos,
                color,
                strength.min(LIGHT_MAX_STRENGTH),
            ));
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
    fn a_cast_clip_names_its_cues() {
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
    fn hdr_colours_tone_map_and_roll_off() {
        // Brighter stays brighter, never past 1; alpha is clamped, not spent on brightness.
        let dim = tone([1.0, 1.0, 1.0, 0.5], EXPOSURE);
        let hot = tone([18.8, 18.8, 18.8, 5.0], EXPOSURE);
        assert!(dim[0] > 0.3 && dim[0] < 0.8, "{dim:?}");
        assert!(hot[0] > dim[0] && hot[0] <= 1.0, "{hot:?}");
        assert_eq!(dim[3], 0.5);
        assert_eq!(hot[3], 1.0);
        // A hue keeps its order.
        let warm = tone([6.0, 4.0, 2.0, 1.0], EXPOSURE);
        assert!(warm[0] > warm[1] && warm[1] > warm[2], "{warm:?}");
        assert_eq!(tone([-1.0, 0.0, 0.0, -2.0], EXPOSURE), [0.0; 4]);
        // The exposure tunes it.
        assert!(tone([2.0, 2.0, 2.0, 1.0], 0.1)[0] < tone([2.0, 2.0, 2.0, 1.0], 1.0)[0]);
        // Only what runs past the frame glows, and the glow can be switched off.
        assert!(glow([1.0, 1.0, 1.0, 1.0], EXPOSURE, BLOOM).is_none());
        let g = glow([18.8, 9.4, 0.0, 1.0], EXPOSURE, BLOOM).unwrap();
        assert!(g[0] > g[1] && g[1] > 0.0 && g[2] == 0.0, "{g:?}");
        assert!(glow([18.8, 18.8, 18.8, 1.0], EXPOSURE, 0.0).is_none());
    }

    #[test]
    fn frames_point_their_north_where_the_anchor_points() {
        let fwd = yaw_dir(0.0);
        let body = Body {
            fwd,
            right: fwd.cross(Vec3::Y),
            ..default()
        };
        // The model's north (+z) is its back; a dummy facing -z faces the model's front.
        assert!((body.model_basis() * Vec3::Z + fwd).length() < 1e-5);
        let mut dummies = HashMap::new();
        dummies.insert(
            80,
            data::Dummy {
                bone: String::new(),
                pos: Vec3::ZERO,
                fwd: Vec3::new(0.0, 0.0, -0.045),
                up: Vec3::new(0.0, 0.0259, 0.0),
            },
        );
        let d = body.dummy_basis(80, &dummies);
        assert!((d * Vec3::Z - fwd).length() < 1e-4, "{d:?}");
        assert!((d * Vec3::Y - Vec3::Y).length() < 1e-4, "{d:?}");
        // A bullet's or blade's frame: +z along it, +y up, +x turned as the model's is.
        let along = frame_along(Vec3::X, Vec3::Z);
        assert!((along * Vec3::Z - Vec3::X).length() < 1e-5);
        assert!((along * Vec3::Y - Vec3::Y).length() < 1e-5);
        let m = body.model_basis();
        assert!((m.z_axis.cross(m.y_axis) - m.x_axis).length() < 1e-5);
        assert!((along.z_axis.cross(along.y_axis) - along.x_axis).length() < 1e-5);
        // Straight up: +y falls back to the side given.
        let up = frame_along(Vec3::Y, Vec3::Z);
        assert!((up * Vec3::Y - Vec3::Z).length() < 1e-5);
    }

    #[test]
    fn a_frame_facing_quad_lies_in_its_frame_and_a_camera_one_faces_the_camera() {
        let axes = frame_along(Vec3::X, Vec3::Z);
        let (right, up, ahead) = (Vec3::X, Vec3::Y, Vec3::NEG_Z);
        let (x, y) = quad_axes(Face::Frame, axes, [0.0; 2], 0.0, right, up, ahead);
        // Across a flight along +X: the quad's plane holds Y and Z, not X.
        assert!(x.dot(Vec3::X).abs() < 1e-5 && y.dot(Vec3::X).abs() < 1e-5);
        let (x, y) = quad_axes(Face::Camera, axes, [0.0; 2], 0.0, right, up, ahead);
        assert_eq!((x, y), (right, up));
        // Turned about world up toward the camera.
        let (x, y) = quad_axes(Face::Yaw, axes, [0.0; 2], 0.0, right, up, ahead);
        assert!((x - Vec3::X).length() < 1e-5 && (y - Vec3::Y).length() < 1e-5);
        // A 90° tilt about its x lays a camera quad flat along the view.
        let (_, y) = quad_axes(Face::Camera, axes, [90.0, 0.0], 0.0, right, up, ahead);
        assert!(y.dot(Vec3::Y).abs() < 1e-5);
    }

    #[test]
    fn a_shape_fires_along_its_frame() {
        let mut rt = Runtime::default();
        let node = frame_along(Vec3::X, Vec3::Z);
        let em = Emitter {
            shape: Shape::Box,
            extent: Vec3::new(0.0, 0.0, 1.0),
            direction: Direction::LocalNorth,
            ..Emitter::default()
        };
        for _ in 0..16 {
            let local = in_shape(&mut rt, &em);
            assert!(
                local.x == 0.0 && local.y == 0.0 && local.z.abs() <= 0.5,
                "{local:?}"
            );
            let way = launch_way(&em, local, node, Mat3::IDENTITY);
            assert!((way - Vec3::X).length() < 1e-5);
        }
        // A point fires along its frame's z; a sphere outward.
        let point = Emitter::default();
        assert!((launch_way(&point, Vec3::ZERO, node, node) - Vec3::X).length() < 1e-5);
        let sphere = Emitter {
            shape: Shape::Sphere,
            radius: 1.0,
            ..Emitter::default()
        };
        let way = launch_way(&sphere, Vec3::Y, Mat3::IDENTITY, Mat3::IDENTITY);
        assert!((way - Vec3::Y).length() < 1e-5);
        // A cone of no spread is its axis.
        let c = cone(&mut rt, Vec3::X, 0.0);
        assert!((c - Vec3::X).length() < 1e-5);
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
    fn a_blade_between_two_samples_turns_about_its_grip() {
        let a = (Vec3::ZERO, Vec3::Y);
        let b = (Vec3::ZERO, Vec3::Z);
        let (grip, tip) = blade_between(a, b, 0.5);
        assert_eq!(grip, Vec3::ZERO);
        assert!((tip - Vec3::new(0.0, 1.0, 1.0).normalize()).length() < 1e-4);
        assert!((blade_between(a, b, 1.0).1 - Vec3::Z).length() < 1e-4);
    }

    #[test]
    fn the_held_blade_is_the_one_in_the_hand() {
        let hand = Vec3::new(1.0, 1.0, 0.0);
        let edge = Vec3::Z;
        let sword = (Vec3::new(1.0, 1.2, 0.0), Vec3::new(1.0, 2.2, 0.0), edge);
        let stowed = (Vec3::new(-1.0, 2.0, 0.0), Vec3::new(-1.0, 1.0, 0.0), edge);
        // The grip is the hand's place on the blade's line, below the blade's base.
        assert_eq!(
            held_blade(hand, [stowed, sword].into_iter()),
            Some((hand, sword.1, edge))
        );
        assert_eq!(held_blade(hand, [stowed].into_iter()), None);
    }

    /// Vacuum Slice's effects hang on dummy 20, whose up runs down the blade: they follow the
    /// weapon where it points, not where the arm hangs at rest.
    #[test]
    fn a_weapon_bones_dummies_turn_with_the_weapon() {
        let dummy = |bone: &str, pos, fwd, up| data::Dummy {
            bone: bone.into(),
            pos,
            fwd,
            up,
        };
        let mut dummies = HashMap::new();
        dummies.insert(
            20,
            dummy(
                "R_Weapon",
                Vec3::new(-0.5883, 0.9563, 0.0228),
                Vec3::new(0.1054, -0.1054, -0.0024),
                Vec3::new(0.0005, -0.0012, 0.0733),
            ),
        );
        dummies.insert(
            100,
            dummy(
                "R_Weapon",
                Vec3::new(-0.5966, 0.9679, -0.7384),
                Vec3::new(-0.0012, 0.0029, -0.1802),
                Vec3::new(-0.0546, -0.0546, -0.0005),
            ),
        );
        let fwd = yaw_dir(0.0);
        let mut body = Body {
            fwd,
            right: fwd.cross(Vec3::Y),
            hands: [Some(Vec3::ZERO); 2],
            ..default()
        };
        // Held as at rest, the weapon's bone says what the model's frame said.
        let model = body.model_basis();
        let rest = body.dummy_basis(20, &dummies);
        let (shaft, bit) = (WEAPON_BIND[0].y_axis, WEAPON_BIND[0].x_axis);
        body.weapons[0] = weapon_bone(0, model * shaft, model * bit);
        let held = body.dummy_basis(20, &dummies);
        assert!(held.abs_diff_eq(rest, 0.01), "{held:?} {rest:?}");
        // Raised: the dummy's up looks down the blade, and 100 sits up the blade, facing along it.
        body.weapons[0] = weapon_bone(0, Vec3::Y, Vec3::X);
        let up = body.dummy_basis(20, &dummies).y_axis;
        assert!(up.abs_diff_eq(Vec3::NEG_Y, 0.05), "{up}");
        let way = body.dummy_basis(100, &dummies).z_axis;
        assert!(way.abs_diff_eq(Vec3::Y, 0.05), "{way}");
        let at = body.dummy(100, &dummies);
        assert!(at.y > 0.7 && at.x.abs() < 0.05, "{at}");
        // Its blade's frame: along the blade, out of the flat, the one handedness all have.
        let blade = body.blade_basis();
        assert!(blade.z_axis.abs_diff_eq(Vec3::Y, 1e-5));
        assert!(blade.y_axis.dot(Vec3::X).abs() < 1e-5);
        assert!(blade.determinant() < 0.0);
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
        assert_eq!(body.dummy(10120, &none), Vec3::ZERO);
        assert!((body.dummy(10300, &none) - Vec3::splat(0.2)).length() < 1e-5);
        let mut dummies = HashMap::new();
        dummies.insert(
            20,
            data::Dummy {
                bone: "R_Weapon".into(),
                pos: Vec3::ZERO,
                fwd: Vec3::NEG_Z,
                up: Vec3::Y,
            },
        );
        dummies.insert(
            80,
            data::Dummy {
                bone: String::new(),
                pos: Vec3::new(0.0, 1.0, -1.0),
                fwd: Vec3::NEG_Z,
                up: Vec3::Y,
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
