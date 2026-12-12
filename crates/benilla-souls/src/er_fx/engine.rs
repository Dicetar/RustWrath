//! The FXR interpreter: Elden Ring's effects run from their own files, the way the game runs
//! them, and drawn through the Elden Ring effect lane
//! ([`benilla_world::particles::er_lane`]: an HDR buffer of their own, soft particles, bloom,
//! a tone-mapped composite).
//!
//! The bake (`scripts/er_vfx/bake.py`) copies each wanted effect's `.fxr` into `er_fx/fxr/` with
//! its resource list (`.res`) and textures. They are read here losslessly ([`super::fxr`]) and
//! interpreted every frame:
//!
//! - **Node tree.** Each node's frame is its parent's, moved and turned by its transform
//!   (StaticNodeTransform 35, RandomNodeTransform 36, its variance per instance) and its motion
//!   (NodeAcceleration 1, NodeTranslation 15, NodeSpin 34). A node starts after its
//!   NodeAttributes (128) delay and runs for its duration; a level-of-detail node runs its
//!   nearest level.
//! - **Emitters** (OneTime 399, Periodic 300, EqualDistance 301) make particles in their
//!   shape (point, disk, rectangle, sphere, box, cylinder: 400–405) flying in its
//!   InitialDirection, spread by 500–503, at the ParticleModifier's (131) speed and scale.
//! - **Particles** live their ParticleAttributes (129) duration, in the world or attached to
//!   their node, and move by 55/60/64/65/84/105 (gravity, speed, acceleration).
//! - **Appearances**: billboards (603), multi-texture billboards (604, three layers scrolling),
//!   point sprites (600), quad lines (602), tracers (10012, a ribbon behind each particle) and
//!   point lights (609). Every property is evaluated at its own time argument (the particle's
//!   age, the emitter's, or none), curves and modifiers included.
//!
//! - **Models** (605, 10015): the bake writes the meshes of each wanted `.flver`
//!   (`fxr/m<id>.mesh`); they are drawn through the same lane, without skeleton or animation.
//!
//! Not drawn yet (see `docs/superpowers/specs/2026-12-11-er-fxr-engine-plan.md`): distortion (607), radial blur (608), GPU particles (10000s),
//! proxies to other effects (2001).
//!
//! Hot-patching: everything here is live state ([`ENGINE`], declared with `live_state!`) and
//! function bodies. The state's [`SCHEMA`] is part of its layout: bump it when a type held
//! inside an `Arc` or a `Vec` of it changes, so a patched build starts the state over instead
//! of misreading it. The lane's contract ([`ErFxFrame`], [`ErFxVertex`]) is the one fixed part.

#![allow(clippy::needless_range_loop, clippy::too_many_arguments)]

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::SystemTime;

use benilla_world::particles::er_lane::{ErFxDraw, ErFxFrame, ErFxVertex};
use bevy::prelude::*;

use super::fxr::{self, Action, Config, Ctx, Fxr, Node};
use super::YARDS_PER_METRE;

/// The engine's state in the live store.
const ENGINE: &str = "souls.er_fx.engine.3";
/// The mark on a second entry of a texture whose alpha is no mask ([`super::dds::has_mask`]).
const MASKLESS: &str = "#maskless";
/// Part of the state's layout: bump it when a type the state holds changes shape.
// A size change can hide in padding: the number in [`ENGINE`] moves with this one.
const SCHEMA: usize = 2;
const RECHECK_SECONDS: f32 = 3.0;
const MAX_INSTANCES: usize = 96;
const MAX_PARTICLES_PER_INSTANCE: usize = 600;
const MAX_PARTICLES: usize = 4000;
const MAX_TRACER_POINTS: usize = 64;
/// How long an instance whose effect has no duration of its own runs.
const LOOSE_SECONDS: f32 = 2.0;

// ---- action types -----------------------------------------------------------------------------

const NODE_ATTRIBUTES: u16 = 128;
const PARTICLE_ATTRIBUTES: u16 = 129;
const PARTICLE_MODIFIER: u16 = 131;
const STATIC_TRANSFORM: u16 = 35;
const RANDOM_TRANSFORM: u16 = 36;
const NODE_ACCELERATION: u16 = 1;
const NODE_TRANSLATION: u16 = 15;
const NODE_SPIN: u16 = 34;
const PERIODIC: u16 = 300;
const EQUAL_DISTANCE: u16 = 301;
const SHAPES: [u16; 6] = [400, 401, 402, 403, 404, 405];
const SPREADS: [u16; 4] = [500, 501, 502, 503];
const PARTICLE_MOTION: [u16; 6] = [55, 60, 64, 65, 84, 105];
const POINT_SPRITE: u16 = 600;
const QUAD_LINE: u16 = 602;
const BILLBOARD: u16 = 603;
const MULTI_BILLBOARD: u16 = 604;
const TRACER: u16 = 10012;
const POINT_LIGHT: u16 = 609;
const MODEL: u16 = 605;
const RICH_MODEL: u16 = 10015;
/// The kinds that make particles: all but the light, which is last.
const DRAWN: usize = 7;
const APPEARANCES: [u16; DRAWN + 1] = [
    MODEL,
    RICH_MODEL,
    POINT_SPRITE,
    QUAD_LINE,
    BILLBOARD,
    MULTI_BILLBOARD,
    TRACER,
    POINT_LIGHT,
];
const NODE_LOD: u16 = 2002;
const BLEND_ADD: i32 = 4;
/// The share of a lit model's colour the effect lane shows: it has no scene light of its own.
const LIT: f32 = 0.35;
/// The motions with a follow factor.
const FOLLOWS: [u16; 2] = [65, 105];

// ---- the library ------------------------------------------------------------------------------

/// The baked effects: each id's tree and resource list.
#[derive(Default)]
pub(super) struct Library {
    fxrs: HashMap<u32, Arc<Fxr>>,
    res: HashMap<u32, Vec<String>>,
    /// The effect models (`fxr/m<id>.mesh`), each its parts.
    models: HashMap<u32, Vec<ModelPart>>,
}

/// One mesh of an effect model: model space, metres.
struct ModelPart {
    texture: String,
    /// Its material adds to the scene and takes no light.
    add: bool,
    verts: Vec<ModelVertex>,
    indices: Vec<u32>,
}

struct ModelVertex {
    pos: Vec3,
    uv: [f32; 2],
    color: [f32; 4],
}

fn word(data: &[u8], at: &mut usize) -> Result<u32, String> {
    let b = data
        .get(*at..*at + 4)
        .ok_or_else(|| "cut short".to_string())?;
    *at += 4;
    Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

/// Read a `.mesh` the bake wrote: "ERM1", the part count, then for each part its texture name
/// (length, bytes padded to 4), flags (1 adds), vertex and index counts, the vertices (position,
/// uv, colour: 9 floats) and the indices; every number 4 bytes, little-endian.
fn read_model(data: &[u8]) -> Result<Vec<ModelPart>, String> {
    if data.get(..4) != Some(b"ERM1".as_slice()) {
        return Err("not a mesh".into());
    }
    let mut at = 4;
    let count = word(data, &mut at)?;
    let mut parts = Vec::new();
    for _ in 0..count {
        let len = word(data, &mut at)? as usize;
        let name = data
            .get(at..at.saturating_add(len))
            .ok_or_else(|| "cut short".to_string())?;
        let texture = String::from_utf8_lossy(name).into_owned();
        at += len.next_multiple_of(4);
        let flags = word(data, &mut at)?;
        let nv = word(data, &mut at)?;
        let ni = word(data, &mut at)?;
        let mut verts = Vec::new();
        for _ in 0..nv {
            let mut f = [0.0f32; 9];
            for v in &mut f {
                *v = f32::from_bits(word(data, &mut at)?);
            }
            verts.push(ModelVertex {
                pos: Vec3::new(f[0], f[1], f[2]),
                uv: [f[3], f[4]],
                color: [f[5], f[6], f[7], f[8]],
            });
        }
        let mut indices = Vec::new();
        for _ in 0..ni {
            let i = word(data, &mut at)?;
            if i >= nv {
                return Err(format!("index {i} of {nv} vertices"));
            }
            indices.push(i);
        }
        parts.push(ModelPart {
            texture,
            add: flags & 1 != 0,
            verts,
            indices,
        });
    }
    Ok(parts)
}

struct LoadedLib {
    lib: Library,
    images: Vec<(String, Image)>,
    stamp: Option<SystemTime>,
}

type Loading = Arc<Mutex<Option<Result<LoadedLib, String>>>>;

/// One running effect.
#[derive(Clone, Default)]
struct Inst {
    /// The runtime effect it draws (its id), or a preview's own number.
    key: u32,
    fx: u32,
    fxr: Option<Arc<Fxr>>,
    born: f32,
    /// When its anchor ended: no emission after.
    ended: Option<f32>,
    pos: Vec3,
    /// World directions of the game's axes (+x, +y up, +z north).
    basis: Mat3,
    seed: u32,
    slots: Vec<Slot>,
    particles: Vec<P>,
    /// The longest a node of it runs (seconds), 0 for open-ended.
    length: f32,
}

/// One config's state in an instance, by its walk order.
#[derive(Clone, Default)]
struct Slot {
    next: f32,
    emitted: i32,
    started: bool,
    /// Where it last emitted (EqualDistance).
    last: Vec3,
    /// Its world frame this frame.
    pos: Vec3,
    rot: Mat3,
    /// And last frame's, for the particles that follow it.
    was: (Vec3, Mat3),
    /// Its node's start and end, app seconds.
    start: f32,
    end: f32,
    /// A light's colour and radius this frame, if it has one and it is on.
    light: Option<([f32; 3], f32)>,
}

/// One particle.
#[derive(Clone, Default)]
struct P {
    slot: u16,
    /// World position, or its offset in its slot's frame when attached.
    pos: Vec3,
    /// Unit direction (world, or slot frame when attached) and speed (metres a second).
    dir: Vec3,
    speed: f32,
    /// Accumulated velocity from gravity and acceleration (world, metres a second).
    vel: Vec3,
    born: f32,
    life: f32,
    seed: u32,
    attached: bool,
    /// The emitter's age when it was made (the `@e` time of its emission values).
    emitter_age: f32,
    /// Scale (x, y, z) and colour multiplier from the ParticleModifier, and the appearance's
    /// scale variation.
    scale: Vec3,
    tint: [f32; 4],
    /// Its frame at birth (world), for the orientations that follow the frame.
    axes: Mat3,
    /// A tracer's points: (world position, the frame's width axis, time).
    trail: Vec<(Vec3, Vec3, f32)>,
    trail_next: f32,
}

benilla_app::live_state! {
    #[derive(Default)]
    pub(super) struct Engine {
        schema: [u8; SCHEMA],
        lib: Option<Arc<Library>>,
        stamp: Option<SystemTime>,
        checked_at: f32,
        loading: Option<Loading>,
        textures: HashMap<String, Handle<Image>>,
        instances: Vec<Inst>,
        on: bool,
        next_seed: u32,
    }
}

/// What the runtime hands the engine each frame: a running effect and its anchor.
#[derive(Clone, Copy, Debug)]
pub(super) struct Source {
    pub key: u32,
    pub fx: u32,
    pub pos: Vec3,
    pub basis: Mat3,
}

fn fxr_dir(root: &Path) -> PathBuf {
    root.join("fxr")
}

/// Read the library: every `fxr/f<id>.fxr`, its `.res`, and the textures they name.
fn load(root: &Path) -> Result<LoadedLib, String> {
    let dir = fxr_dir(root);
    let stamp = super::modified(&dir.join("index.txt"));
    let mut lib = Library::default();
    let entries = std::fs::read_dir(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        if let Some(id) = stem.strip_prefix('m').and_then(|n| n.parse::<u32>().ok()) {
            match std::fs::read(&path)
                .map_err(|e| e.to_string())
                .and_then(|b| read_model(&b))
            {
                Ok(parts) => {
                    lib.models.insert(id, parts);
                }
                Err(e) => warn!("er fxr: {}: {e}", path.display()),
            }
            continue;
        }
        let Some(id) = stem.strip_prefix('f').and_then(|n| n.parse::<u32>().ok()) else {
            continue;
        };
        match path.extension().and_then(|e| e.to_str()) {
            Some("fxr") => match std::fs::read(&path)
                .map_err(|e| e.to_string())
                .and_then(|b| fxr::read(&b))
            {
                Ok(tree) => {
                    lib.fxrs.insert(id, Arc::new(tree));
                }
                Err(e) => warn!("er fxr: {}: {e}", path.display()),
            },
            Some("res") => {
                let text = std::fs::read_to_string(&path).unwrap_or_default();
                lib.res.insert(
                    id,
                    text.lines()
                        .map(|l| l.trim().to_ascii_lowercase())
                        .filter(|l| !l.is_empty())
                        .collect(),
                );
            }
            _ => {}
        }
    }
    let mut names: Vec<String> = Vec::new();
    for list in lib.res.values() {
        for entry in list {
            let base = entry
                .rsplit(['\\', '/'])
                .next()
                .unwrap_or(entry)
                .rsplit_once('.')
                .map_or(entry.as_str(), |(b, _)| b)
                .to_string();
            if !names.contains(&base) {
                names.push(base);
            }
        }
    }
    for part in lib.models.values().flatten() {
        if !names.contains(&part.texture) {
            names.push(part.texture.clone());
        }
    }
    let mut images = Vec::new();
    for name in names {
        let path = root.join("tex").join(format!("{name}.dds"));
        let Ok(bytes) = std::fs::read(&path) else {
            continue;
        };
        match super::dds::image(&bytes) {
            Ok(image) => {
                let name = if super::dds::has_mask(&bytes) {
                    name
                } else {
                    format!("{name}{MASKLESS}")
                };
                images.push((name, image));
            }
            Err(e) => debug!("er fxr: texture {}: {e}", path.display()),
        }
    }
    Ok(LoadedLib { lib, images, stamp })
}

fn keep_loaded(en: &mut Engine, t: f32, images: &mut Assets<Image>, block_ok: bool) {
    if let Some(slot) = en.loading.clone() {
        let done = slot.lock().unwrap_or_else(PoisonError::into_inner).take();
        match done {
            None => return,
            Some(Ok(loaded)) => {
                en.loading = None;
                en.textures.clear();
                for (name, image) in loaded.images {
                    if !block_ok && super::dds::is_block(&image) {
                        continue;
                    }
                    let handle = images.add(image);
                    if let Some(base) = name.strip_suffix(MASKLESS) {
                        en.textures.insert(base.to_string(), handle.clone());
                    }
                    en.textures.insert(name, handle);
                }
                info!(
                    "er fxr: {} effects, {} models, {} textures",
                    loaded.lib.fxrs.len(),
                    loaded.lib.models.len(),
                    en.textures.len()
                );
                en.stamp = loaded.stamp;
                en.lib = Some(Arc::new(loaded.lib));
                en.instances.clear();
            }
            Some(Err(e)) => {
                en.loading = None;
                warn!("er fxr: not loaded: {e}");
            }
        }
    }
    if t - en.checked_at < RECHECK_SECONDS && en.checked_at > 0.0 {
        return;
    }
    en.checked_at = t.max(f32::MIN_POSITIVE);
    let Some(root) = super::folder() else {
        return;
    };
    let stamp = super::modified(&fxr_dir(&root).join("index.txt"));
    if stamp.is_none() {
        en.lib = None;
        en.stamp = None;
        return;
    }
    if stamp == en.stamp {
        return;
    }
    en.stamp = stamp;
    let slot: Loading = Arc::new(Mutex::new(None));
    en.loading = Some(slot.clone());
    std::thread::spawn(move || {
        let loaded = load(&root);
        *slot.lock().unwrap_or_else(PoisonError::into_inner) = Some(loaded);
    });
}

/// Whether the engine runs effect `fx` (it is on and has its file): the old path then leaves
/// it alone.
pub(super) fn takes(fx: u32) -> bool {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        en.on && en.lib.as_ref().is_some_and(|l| l.fxrs.contains_key(&fx))
    })
}

/// How long effect `fx` runs by its own nodes (seconds), when the engine has it.
pub(super) fn natural_length(fx: u32) -> Option<f32> {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        let tree = en.lib.as_ref()?.fxrs.get(&fx)?.clone();
        let len = tree_length(&tree.root, 0.0);
        Some(if len > 0.0 {
            len.min(10.0)
        } else {
            LOOSE_SECONDS
        })
    })
}

/// The point lights the engine's effects shine this frame: world point, linear colour (hue)
/// and strength, and radius in yards.
pub(super) fn lights() -> Vec<(Vec3, [f32; 3], f32, f32)> {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        let mut out = Vec::new();
        for inst in &en.instances {
            for slot in &inst.slots {
                if let Some((c, radius)) = slot.light {
                    let bright = c[0].max(c[1]).max(c[2]).max(0.01);
                    out.push((
                        slot.pos,
                        [c[0] / bright, c[1] / bright, c[2] / bright],
                        bright,
                        radius * YARDS_PER_METRE,
                    ));
                }
            }
        }
        out
    })
}

// ---- time -------------------------------------------------------------------------------------

fn node_config(node: &Node) -> Option<&Config> {
    node.configs.first()
}

/// A node's (delay, duration): NodeAttributes' delay and duration (-1 open).
fn node_timing(config: Option<&Config>) -> (f32, f32) {
    let Some(a) = config.and_then(|c| c.action(NODE_ATTRIBUTES)) else {
        return (0.0, -1.0);
    };
    (
        a.float("delay", 0.0).max(0.0),
        a.value("duration", 0.0, Ctx::default(), -1.0),
    )
}

fn tree_length(node: &Node, start: f32) -> f32 {
    let (delay, duration) = node_timing(node_config(node));
    let here = start + delay;
    let own = if duration > 0.0 { here + duration } else { 0.0 };
    node.children
        .iter()
        .map(|c| tree_length(c, here))
        .fold(own, f32::max)
}

// ---- frames -----------------------------------------------------------------------------------

/// The rotation of (x, y, z) degrees: Z first, then X, then Y (R = Ry·Rx·Rz).
fn euler_zxy(deg: Vec3) -> Mat3 {
    Mat3::from_rotation_y(deg.y.to_radians())
        * Mat3::from_rotation_x(deg.x.to_radians())
        * Mat3::from_rotation_z(deg.z.to_radians())
}

fn ctx(seed: u32) -> Ctx<'static> {
    Ctx {
        seed,
        externals: None,
    }
}

fn mix(a: u32, b: u32) -> u32 {
    (fxr::hash01(a, b) * 16_777_216.0) as u32 ^ b.rotate_left(16) ^ a
}

/// A node's frame under its parent's: transform, then motion at `age` (seconds since it
/// started), all in the game's metres, the result in the world.
fn node_frame(config: Option<&Config>, parent: (Vec3, Mat3), age: f32, seed: u32) -> (Vec3, Mat3) {
    let (mut pos, mut rot) = parent;
    let Some(config) = config else {
        return (pos, rot);
    };
    let c = ctx(seed);
    if let Some(t) = config
        .action(STATIC_TRANSFORM)
        .or_else(|| config.action(RANDOM_TRANSFORM))
    {
        let mut offset = Vec3::new(t.f1(0, 0.0), t.f1(1, 0.0), t.f1(2, 0.0));
        let mut turn = Vec3::new(t.f1(3, 0.0), t.f1(4, 0.0), t.f1(5, 0.0));
        if t.ty == RANDOM_TRANSFORM {
            let r = |i: u32| fxr::hash01(seed, i) * 2.0 - 1.0;
            offset += Vec3::new(
                t.f1(6, 0.0) * r(1),
                t.f1(7, 0.0) * r(2),
                t.f1(8, 0.0) * r(3),
            );
            turn += Vec3::new(
                t.f1(9, 0.0) * r(4),
                t.f1(10, 0.0) * r(5),
                t.f1(11, 0.0) * r(6),
            );
        }
        pos += rot * offset * YARDS_PER_METRE;
        rot *= euler_zxy(turn);
    }
    if let Some(a) = config.action(NODE_TRANSLATION) {
        let v = a.vector("translation", age, c, [0.0; 4]);
        pos += rot * Vec3::new(v[0], v[1], v[2]) * YARDS_PER_METRE;
    }
    if let Some(a) = config.action(NODE_ACCELERATION) {
        let speed = a.value("speedZ", 0.0, c, 0.0);
        let acc =
            a.value("accelerationZ", age, c, 0.0) * a.value("accelerationMultiplierZ", age, c, 1.0);
        let acc_y = a.value("accelerationY", age, c, 0.0);
        let along = speed * age + 0.5 * acc * age * age;
        pos += rot * Vec3::Z * along * YARDS_PER_METRE
            + Vec3::Y * 0.5 * acc_y * age * age * YARDS_PER_METRE;
    }
    if let Some(a) = config.action(NODE_SPIN) {
        let s = |n: &str, m: &str| a.value(n, age, c, 0.0) * a.value(m, age, c, 1.0) * age;
        rot *= euler_zxy(Vec3::new(
            s("angularSpeedX", "angularSpeedMultiplierX"),
            s("angularSpeedY", "angularSpeedMultiplierY"),
            s("angularSpeedZ", "angularSpeedMultiplierZ"),
        ));
    }
    (pos, rot)
}

// ---- emission ---------------------------------------------------------------------------------

/// A point of `shape`'s, in its frame (metres), and the way it fires from there (frame), by the
/// shape's InitialDirection.
fn shape_point(shape: Option<&Action>, emitter_age: f32, seed: u32, rot: Mat3) -> (Vec3, Vec3) {
    let c = ctx(seed);
    let r = |i: u32| fxr::hash01(seed, 0x5100 + i);
    let rs = |i: u32| r(i) * 2.0 - 1.0;
    let Some(shape) = shape else {
        return (Vec3::ZERO, Vec3::Z);
    };
    let direction = if shape.ty == 403 {
        0
    } else {
        shape.int("direction", 0)
    };
    let (local, own) = match shape.ty {
        401 => {
            let radius = shape.value("radius", emitter_age, c, 0.0);
            let (a, d) = (std::f32::consts::TAU * r(1), r(2).sqrt() * radius);
            let p = Vec3::new(a.cos() * d, a.sin() * d, 0.0);
            (p, p.try_normalize().unwrap_or(Vec3::Z))
        }
        402 => {
            let x = shape.value("sizeX", emitter_age, c, 0.0) * 0.5;
            let y = shape.value("sizeY", emitter_age, c, 0.0) * 0.5;
            (Vec3::new(rs(1) * x, rs(2) * y, 0.0), Vec3::Z)
        }
        403 => {
            let radius = shape.value("radius", emitter_age, c, 0.0);
            let v = Vec3::new(rs(1), rs(2), rs(3))
                .try_normalize()
                .unwrap_or(Vec3::Y);
            let inside = shape.int("emitInside", 1) != 0;
            let d = if inside { r(4).cbrt() } else { 1.0 };
            (v * radius * d, v)
        }
        404 => {
            let half = Vec3::new(
                shape.value("sizeX", emitter_age, c, 0.0),
                shape.value("sizeY", emitter_age, c, 0.0),
                shape.value("sizeZ", emitter_age, c, 0.0),
            ) * 0.5;
            let p = Vec3::new(rs(1), rs(2), rs(3)) * half;
            (p, p.try_normalize().unwrap_or(Vec3::Z))
        }
        405 => {
            let radius = shape.value("radius", emitter_age, c, 0.0);
            let height = shape.value("height", emitter_age, c, 0.0);
            let (a, d) = (std::f32::consts::TAU * r(1), r(2).sqrt() * radius);
            let along = rs(3) * height * 0.5;
            if shape.int("yAxis", 1) != 0 {
                let p = Vec3::new(a.cos() * d, along, a.sin() * d);
                (
                    p,
                    Vec3::new(p.x, 0.0, p.z).try_normalize().unwrap_or(Vec3::Z),
                )
            } else {
                let p = Vec3::new(a.cos() * d, a.sin() * d, along);
                (
                    p,
                    Vec3::new(p.x, p.y, 0.0).try_normalize().unwrap_or(Vec3::Z),
                )
            }
        }
        _ => (Vec3::ZERO, Vec3::Z),
    };
    // InitialDirection: 0 the shape's, 1 up, 2 down, 3 north, 4 local up, 5 local down,
    // 6 local north. The world ones are turned back into the frame.
    let into = rot.transpose();
    let dir = match direction {
        1 => into * Vec3::Y,
        2 => into * Vec3::NEG_Y,
        3 => Vec3::Z,
        4 => Vec3::Y,
        5 => Vec3::NEG_Y,
        6 => Vec3::Z,
        _ => own,
    };
    (local, dir.try_normalize().unwrap_or(Vec3::Z))
}

/// `dir` (unit) turned within the spread's cone (degrees).
fn spread(spread: Option<&Action>, dir: Vec3, emitter_age: f32, seed: u32) -> Vec3 {
    let Some(s) = spread else {
        return dir;
    };
    let c = ctx(seed);
    let (ax, ay) = match s.ty {
        501 => {
            let a = s.value("angle", emitter_age, c, 0.0);
            (a, a)
        }
        502 | 503 => (
            s.value("angleX", emitter_age, c, 0.0),
            s.value("angleY", emitter_age, c, 0.0),
        ),
        _ => return dir,
    };
    let (a, b) = dir.any_orthonormal_pair();
    let r = |i: u32| fxr::hash01(seed, 0x5200 + i);
    let (tx, ty) = if s.ty == 503 {
        ((r(1) * 2.0 - 1.0) * ax, (r(2) * 2.0 - 1.0) * ay)
    } else {
        let spin = std::f32::consts::TAU * r(1);
        let k = r(2).sqrt();
        (spin.cos() * ax * k, spin.sin() * ay * k)
    };
    let q = Quat::from_axis_angle(a, ty.to_radians()) * Quat::from_axis_angle(b, tx.to_radians());
    (q * dir).try_normalize().unwrap_or(dir)
}

/// Make one particle of `config` in slot `si`.
fn spawn(inst: &mut Inst, config: &Config, si: usize, t: f32, emitter_age: f32, n: u32) {
    let slot = &inst.slots[si];
    let seed = mix(
        inst.seed,
        ((si as u32) << 16) | ((slot.emitted as u32) & 0xffff) | (n << 24),
    );
    let c = ctx(seed);
    let shape = config.any(&SHAPES);
    let (local, way) = shape_point(shape, emitter_age, seed, slot.rot);
    let way = spread(config.any(&SPREADS), way, emitter_age, seed);
    let attrs = config.action(PARTICLE_ATTRIBUTES);
    let life = attrs.map_or(-1.0, |a| a.value("duration", 0.0, c, -1.0));
    let life = if life > 0.0 { life } else { 1.0 };
    let attached = attrs.is_some_and(|a| a.int("attachment", 0) == 1);
    let modifier = config.action(PARTICLE_MODIFIER);
    let speed = modifier.map_or(0.0, |m| m.value("speed", emitter_age, c, 0.0));
    let (mut scale, tint) = match modifier {
        Some(m) => {
            let x = m.value("scaleX", emitter_age, c, 1.0);
            let uniform = m.int("uniformScale", 0) != 0;
            let y = if uniform {
                x
            } else {
                m.value("scaleY", emitter_age, c, 1.0)
            };
            let z = if uniform {
                x
            } else {
                m.value("scaleZ", emitter_age, c, 1.0)
            };
            (
                Vec3::new(x, y, z),
                m.vector("color", emitter_age, c, [1.0; 4]),
            )
        }
        None => (Vec3::ONE, [1.0; 4]),
    };
    if let Some(app) = config.action(BILLBOARD) {
        let vx = app.float("scaleVariationX", 1.0);
        let vy = app.float("scaleVariationY", 1.0);
        let r = |i: u32| fxr::hash01(seed, 0x5300 + i);
        scale.x *= 1.0 + (vx - 1.0) * r(1);
        scale.y *= if app.int("uniformScale", 0) != 0 {
            1.0 + (vx - 1.0) * r(1)
        } else {
            1.0 + (vy - 1.0) * r(2)
        };
    }
    let (pos, dir) = if attached {
        (local * YARDS_PER_METRE, way)
    } else {
        (
            slot.pos + slot.rot * local * YARDS_PER_METRE,
            (slot.rot * way).try_normalize().unwrap_or(Vec3::Y),
        )
    };
    let axes = slot.rot;
    inst.particles.push(P {
        slot: si as u16,
        pos,
        dir,
        speed,
        vel: Vec3::ZERO,
        born: t,
        life,
        seed,
        attached,
        emitter_age,
        scale,
        tint,
        axes,
        trail: Vec::new(),
        trail_next: t,
    });
}

/// Walk the tree: each config's frame, timing and emission this frame.
fn walk(
    inst: &mut Inst,
    node: &Node,
    parent: (Vec3, Mat3),
    parent_start: f32,
    parent_end: f32,
    index: &mut usize,
    t: f32,
) {
    let config = node_config(node);
    let (delay, duration) = node_timing(config);
    let start = parent_start + delay;
    let end = if duration > 0.0 {
        (start + duration).min(parent_end)
    } else {
        parent_end
    };
    let si = *index;
    *index += 1;
    if inst.slots.len() <= si {
        inst.slots.resize(si + 1, Slot::default());
    }
    let node_seed = mix(inst.seed, 0x7000 + si as u32);
    let age = (t - start).max(0.0);
    let frame = node_frame(config, parent, age, node_seed);
    {
        let slot = &mut inst.slots[si];
        slot.was = (slot.pos, slot.rot);
        slot.pos = frame.0;
        slot.rot = frame.1;
        slot.start = start;
        slot.end = end;
        slot.light = None;
    }
    let active = t >= start && t < end && inst.ended.is_none_or(|e| t < e);
    if let Some(config) = config {
        if active {
            emit(inst, config, si, t, age);
            if let Some(light) = config.action(POINT_LIGHT) {
                let c = ctx(node_seed);
                let d = light.vector("diffuseColor", age, c, [1.0; 4]);
                let m = light.value("diffuseMultiplier", age, c, 1.0);
                let radius = light.value("radius", age, c, 3.0);
                inst.slots[si].light = Some(([d[0] * m, d[1] * m, d[2] * m], radius));
            }
        }
    }
    // A level-of-detail node runs its nearest level only.
    let children: &[Node] = if node.ty == NODE_LOD {
        &node.children[..node.children.len().min(1)]
    } else {
        &node.children
    };
    for child in children {
        walk(inst, child, frame, start, end, index, t);
    }
}

fn emit(inst: &mut Inst, config: &Config, si: usize, t: f32, age: f32) {
    if config.any(&APPEARANCES).is_none()
        || config
            .action(POINT_LIGHT)
            .is_some_and(|_| config.any(&APPEARANCES[..DRAWN]).is_none())
    {
        return;
    }
    if inst.particles.len() >= MAX_PARTICLES_PER_INSTANCE {
        return;
    }
    let c = ctx(mix(inst.seed, si as u32));
    let live = |inst: &Inst| {
        inst.particles
            .iter()
            .filter(|p| p.slot as usize == si)
            .count() as i32
    };
    if let Some(e) = config.action(PERIODIC) {
        let interval = e.value("interval", age, c, 1.0).max(1.0 / 120.0);
        let per = e.value("perEmission", age, c, 1.0).round().max(0.0) as i32;
        let total = e.value("totalEmissions", age, c, -1.0).round() as i32;
        let cap = e.value("maxConcurrent", age, c, -1.0).round() as i32;
        let mut guard = 0;
        while (!inst.slots[si].started || t >= inst.slots[si].next) && guard < 8 {
            guard += 1;
            let slot = &mut inst.slots[si];
            if total >= 0 && slot.emitted >= total {
                break;
            }
            if !slot.started {
                slot.started = true;
                slot.next = t;
            }
            slot.next += interval;
            for n in 0..per {
                if cap > 0 && live(inst) >= cap {
                    break;
                }
                spawn(inst, config, si, t, age, n as u32);
            }
            inst.slots[si].emitted += 1;
        }
    } else if let Some(e) = config.action(EQUAL_DISTANCE) {
        let threshold = e.value("threshold", age, c, 0.1).max(0.01) * YARDS_PER_METRE;
        let total = e.value("totalEmissions", age, c, -1.0).round() as i32;
        let cap = e.value("maxConcurrent", age, c, -1.0).round() as i32;
        let here = inst.slots[si].pos;
        let slot = &inst.slots[si];
        let due = !slot.started || slot.last.distance(here) >= threshold;
        if due && (total < 0 || slot.emitted < total) && (cap <= 0 || live(inst) < cap) {
            spawn(inst, config, si, t, age, 0);
            let slot = &mut inst.slots[si];
            slot.started = true;
            slot.last = here;
            slot.emitted += 1;
        }
    } else if !inst.slots[si].started {
        // OneTime (399), or none: one emission when the node starts.
        inst.slots[si].started = true;
        spawn(inst, config, si, t, age, 0);
        inst.slots[si].emitted = 1;
    }
}

// ---- motion -----------------------------------------------------------------------------------

/// The configs in walk order, so a particle finds its own.
fn configs_in_order<'a>(node: &'a Node, out: &mut Vec<Option<&'a Config>>) {
    out.push(node_config(node));
    let children: &[Node] = if node.ty == NODE_LOD {
        &node.children[..node.children.len().min(1)]
    } else {
        &node.children
    };
    for child in children {
        configs_in_order(child, out);
    }
}

fn move_particles(inst: &mut Inst, configs: &[Option<&Config>], t: f32, dt: f32) {
    let slots = &inst.slots;
    for p in inst.particles.iter_mut() {
        let Some(Some(config)) = configs.get(p.slot as usize) else {
            continue;
        };
        let age = t - p.born;
        let c = ctx(p.seed);
        // ParticleSpeed and its kin set a speed over the particle's age (added to the
        // modifier's launch speed); the acceleration kinds change the speed it has.
        let (gravity, accel, set) = match config.any(&PARTICLE_MOTION) {
            Some(m) if matches!(m.ty, 60 | 64 | 65) => (
                m.value("gravity", age, c, 0.0),
                0.0,
                Some(m.value("speed", age, c, 0.0) * m.value("speedMultiplier", age, c, 1.0)),
            ),
            Some(m) => (
                m.value("gravity", age, c, 0.0),
                m.value("acceleration", age, c, 0.0)
                    * m.value("accelerationMultiplier", age, c, 1.0),
                None,
            ),
            None => (0.0, 0.0, None),
        };
        p.speed += accel * dt;
        let speed = set.map_or(p.speed, |s| s + p.speed);
        p.vel.y -= gravity * dt;
        let step = (p.dir * speed + p.vel) * dt * YARDS_PER_METRE;
        p.pos += step;
        let Some(slot) = slots.get(p.slot as usize) else {
            continue;
        };
        if p.attached {
            p.axes = slot.rot;
        } else if let Some(m) = config.any(&FOLLOWS) {
            // A particle made this frame is where its node is now; an older one goes along with
            // its node by the follow factor.
            let k = m.value("followFactor", age, c, 0.0).clamp(0.0, 1.0);
            if k > 0.0 && p.born < t && slot.was.1 != Mat3::ZERO {
                let (pos, rot) = slot.was;
                if m.int("followRotation", 0) != 0 {
                    let turn = Quat::from_mat3(&(slot.rot * rot.transpose()));
                    let turn = Quat::IDENTITY.slerp(turn, k);
                    p.pos = pos + turn * (p.pos - pos);
                    p.dir = turn * p.dir;
                    p.axes = Mat3::from_quat(turn) * p.axes;
                }
                p.pos += (slot.pos - pos) * k;
            }
        }
    }
    let now = t;
    inst.particles
        .retain(|p| now - p.born < p.life + tracer_tail(configs, p));
}

/// A tracer's particle stays while its trail fades.
fn tracer_tail(configs: &[Option<&Config>], p: &P) -> f32 {
    configs
        .get(p.slot as usize)
        .copied()
        .flatten()
        .and_then(|c| c.action(TRACER))
        .map_or(0.0, |a| a.float("segmentDuration", 0.5).max(0.0))
}

/// A particle's world position.
fn world_pos(p: &P, slots: &[Slot]) -> Vec3 {
    if p.attached {
        slots
            .get(p.slot as usize)
            .map_or(p.pos, |s| s.pos + s.rot * p.pos)
    } else {
        p.pos
    }
}

fn record_trails(inst: &mut Inst, configs: &[Option<&Config>], t: f32) {
    let slots = inst.slots.clone();
    for p in inst.particles.iter_mut() {
        let Some(Some(config)) = configs.get(p.slot as usize) else {
            continue;
        };
        let Some(tracer) = config.action(TRACER) else {
            continue;
        };
        let interval = tracer.float("segmentInterval", 0.0).max(1.0 / 60.0);
        let duration = tracer.float("segmentDuration", 0.5).max(0.02);
        if t - p.born < p.life && t >= p.trail_next {
            let at = world_pos(p, &slots);
            let axes = slots.get(p.slot as usize).map_or(p.axes, |s| s.rot);
            let width_axis = match tracer.int("orientation", 1) {
                1 => axes.z_axis,
                2 => Vec3::Y,
                3 => Vec3::X,
                _ => Vec3::ZERO,
            };
            p.trail.push((at, width_axis, t));
            p.trail_next = t + interval;
            if p.trail.len() > MAX_TRACER_POINTS {
                p.trail.remove(0);
            }
        }
        p.trail.retain(|&(_, _, at)| t - at < duration);
    }
}

// ---- the step ---------------------------------------------------------------------------------

/// Run the engine for this frame: load, follow `sources` (the runtime's running effects), and
/// advance every instance.
pub(super) fn step(
    sources: &[Source],
    on: bool,
    t: f32,
    dt: f32,
    images: &mut Assets<Image>,
    block_ok: bool,
) {
    let mut en: Engine = benilla_app::live::with_var(ENGINE, std::mem::take);
    en.on = on;
    if !on {
        en.instances.clear();
        benilla_app::live::set_var(ENGINE, en);
        return;
    }
    keep_loaded(&mut en, t, images, block_ok);
    let Some(lib) = en.lib.clone() else {
        en.instances.clear();
        benilla_app::live::set_var(ENGINE, en);
        return;
    };
    // New sources start instances; known ones move; gone ones end.
    for inst in en.instances.iter_mut() {
        match sources
            .iter()
            .find(|s| s.key == inst.key && s.fx == inst.fx)
        {
            Some(s) => {
                inst.pos = s.pos;
                if s.basis != Mat3::ZERO {
                    inst.basis = s.basis;
                }
            }
            None if inst.key & PREVIEW_BIT == 0 => {
                inst.ended.get_or_insert(t);
            }
            None => {}
        }
    }
    for s in sources {
        if en.instances.iter().any(|i| i.key == s.key && i.fx == s.fx) {
            continue;
        }
        let Some(tree) = lib.fxrs.get(&s.fx) else {
            continue;
        };
        if en.instances.len() >= MAX_INSTANCES {
            en.instances.remove(0);
        }
        en.next_seed = en.next_seed.wrapping_add(0x9e37_79b9);
        let len = tree_length(&tree.root, 0.0);
        en.instances.push(Inst {
            key: s.key,
            fx: s.fx,
            fxr: Some(tree.clone()),
            born: t,
            pos: s.pos,
            basis: if s.basis == Mat3::ZERO {
                Mat3::IDENTITY
            } else {
                s.basis
            },
            seed: en.next_seed,
            length: len,
            ..default()
        });
    }
    let mut total = 0;
    for inst in en.instances.iter_mut() {
        let Some(tree) = inst.fxr.clone() else {
            continue;
        };
        // An open-ended effect with no anchor left to end it stops after a while.
        if inst.ended.is_none() && inst.length <= 0.0 && t - inst.born > 8.0 {
            inst.ended = Some(t);
        }
        let mut index = 0;
        let end = f32::INFINITY;
        walk(
            inst,
            &tree.root,
            (inst.pos, inst.basis),
            inst.born,
            end,
            &mut index,
            t,
        );
        let mut configs = Vec::new();
        configs_in_order(&tree.root, &mut configs);
        move_particles(inst, &configs, t, dt);
        record_trails(inst, &configs, t);
        total += inst.particles.len();
    }
    // Over the budget: the oldest instances' particles go first.
    let mut i = 0;
    while total > MAX_PARTICLES && i < en.instances.len() {
        total -= en.instances[i].particles.len();
        en.instances[i].particles.clear();
        i += 1;
    }
    en.instances.retain(|inst| {
        let done_emitting =
            inst.ended.is_some_and(|e| t > e) || (inst.length > 0.0 && t - inst.born > inst.length);
        !(done_emitting && inst.particles.is_empty())
    });
    benilla_app::live::set_var(ENGINE, en);
}

/// Preview instances carry this bit in their key, so a missing source does not end them.
pub(super) const PREVIEW_BIT: u32 = 1 << 31;

/// Start effect `fx` on its own (the `/erfx` preview), at `pos` facing `basis`, for
/// `seconds` of emission.
pub(super) fn play(fx: u32, pos: Vec3, basis: Mat3, t: f32, seconds: f32) -> bool {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        let Some(tree) = en.lib.as_ref().and_then(|l| l.fxrs.get(&fx)).cloned() else {
            return false;
        };
        en.next_seed = en.next_seed.wrapping_add(0x9e37_79b9);
        let key = PREVIEW_BIT | (en.next_seed >> 1);
        let len = tree_length(&tree.root, 0.0);
        en.instances.push(Inst {
            key,
            fx,
            fxr: Some(tree),
            born: t,
            ended: Some(t + seconds.max(0.1)),
            pos,
            basis,
            seed: en.next_seed,
            length: len,
            ..default()
        });
        true
    })
}

/// Stop every preview instance's emission.
pub(super) fn stop_previews(t: f32) {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        for inst in en.instances.iter_mut() {
            if inst.key & PREVIEW_BIT != 0 {
                inst.ended = Some(inst.ended.map_or(t, |e| e.min(t)));
            }
        }
    });
}

// ---- drawing ----------------------------------------------------------------------------------

/// The texture a texture id names: `s<id:05>` with its suffix, from the effect's resource
/// list, else any loaded texture with that stem; and whether it has no alpha of its own.
fn texture_name(
    id: i32,
    res: Option<&Vec<String>>,
    textures: &HashMap<String, Handle<Image>>,
) -> Option<(AssetId<Image>, bool)> {
    if id <= 1 {
        return None;
    }
    let stem = format!("s{id:05}");
    if let Some(list) = res {
        for entry in list {
            let base = entry
                .rsplit(['\\', '/'])
                .next()
                .unwrap_or(entry)
                .rsplit_once('.')
                .map_or(entry.as_str(), |(b, _)| b);
            if base == stem || base.starts_with(&format!("{stem}_")) {
                if let Some(found) = texture_named(base, textures) {
                    return Some(found);
                }
            }
        }
    }
    texture_named(&format!("{stem}_a"), textures).or_else(|| texture_named(&stem, textures))
}

/// A loaded texture by its file stem, and whether it has no alpha of its own.
fn texture_named(
    name: &str,
    textures: &HashMap<String, Handle<Image>>,
) -> Option<(AssetId<Image>, bool)> {
    let handle = textures.get(name)?;
    let maskless = textures.contains_key(&format!("{name}{MASKLESS}"));
    Some((handle.id(), maskless))
}

/// The opacity `f` along a trail (0 its start, the oldest end; 1 at its source) with the two
/// fade endpoints in percent: it rises from 0 at the start to full `start` % along, and falls to
/// 0 at the source over the last `end` %.
fn trail_fade(f: f32, start: f32, end: f32) -> f32 {
    let ramp = |x: f32, percent: f32| {
        if percent > 0.0 {
            (x * 100.0 / percent).clamp(0.0, 1.0)
        } else {
            1.0
        }
    };
    let (start, end) = (start.max(0.0), end.max(0.0));
    if start + end > 100.0 {
        // Split at the start's endpoint, each part fading on its own.
        return if f * 100.0 < start {
            ramp(f, start)
        } else {
            ramp(1.0 - f, end)
        };
    }
    ramp(f, start).min(ramp(1.0 - f, end))
}

/// Pieces each stretch between two of a trail's points is cut into.
const TRAIL_STEPS: usize = 4;

/// A trail's points on a smooth curve through them (Catmull-Rom).
fn smooth_trail(points: &[(Vec3, Vec3, f32)]) -> Vec<(Vec3, Vec3, f32)> {
    let last = points.len().saturating_sub(1);
    let mut out = Vec::with_capacity(last * TRAIL_STEPS + 1);
    for i in 0..last {
        let p = |k: usize| points[k.min(last)];
        let (a, b, c, d) = (p(i.saturating_sub(1)), p(i), p(i + 1), p(i + 2));
        for s in 0..TRAIL_STEPS {
            let x = s as f32 / TRAIL_STEPS as f32;
            let at = |a: Vec3, b: Vec3, c: Vec3, d: Vec3| {
                0.5 * (b * 2.0
                    + (c - a) * x
                    + (a * 2.0 - b * 5.0 + c * 4.0 - d) * x * x
                    + (b * 3.0 - a - c * 3.0 + d) * x * x * x)
            };
            out.push((
                at(a.0, b.0, c.0, d.0),
                at(a.1, b.1, c.1, d.1),
                b.2 + (c.2 - b.2) * x,
            ));
        }
    }
    out.extend(points.last().copied());
    out
}

/// One quad (or ribbon piece) to draw, before sorting.
struct Quad {
    depth: f32,
    textures: [AssetId<Image>; 3],
    verts: [ErFxVertex; 4],
}

/// A model's frame for ModelOrientationMode `mode`: 1 turns its north along the particle's way,
/// 2 is the node's, the rest the effect's own.
fn model_axes(mode: i32, axes: Mat3, basis: Mat3, way: Vec3) -> Mat3 {
    match mode {
        1 => way.try_normalize().map_or(axes, |z| {
            let up = axes.y_axis;
            let y = (up - z * up.dot(z))
                .try_normalize()
                .unwrap_or_else(|| z.any_orthonormal_vector());
            // The handedness the anchor's frame has.
            let x = if axes.determinant() < 0.0 {
                z.cross(y)
            } else {
                y.cross(z)
            };
            Mat3::from_cols(x, y, z)
        }),
        2 => axes,
        _ => basis,
    }
}

/// What a frame's models may add to its vertices before the rest are left out.
const MAX_MODEL_VERTS: usize = 300_000;

/// What is drawn back to front: a quad, or a model part's vertices and triangles.
enum Piece {
    Quad(Quad),
    Mesh {
        depth: f32,
        texture: AssetId<Image>,
        verts: Vec<ErFxVertex>,
        indices: Vec<u32>,
    },
}

impl Piece {
    fn depth(&self) -> f32 {
        match self {
            Piece::Quad(q) => q.depth,
            Piece::Mesh { depth, .. } => *depth,
        }
    }
}

/// Material slots: blend (0 alpha, 1 add), soft distance, layer 2 and 3 weights, alpha clip.
#[derive(Clone, Copy, Default)]
struct Material {
    add: f32,
    soft: f32,
    layer1: f32,
    layer2: f32,
    clip: f32,
    /// The layers without an alpha of their own: 1, 2 and 4, summed.
    maskless: f32,
}

/// [`Material::maskless`] of three layers.
fn maskless(layers: [bool; 3]) -> f32 {
    layers
        .into_iter()
        .zip([1.0, 2.0, 4.0])
        .map(|(on, bit)| if on { bit } else { 0.0 })
        .sum()
}

/// A fade threshold (0..255 in the files) as an alpha.
fn threshold(app: &Action, age: f32, c: Ctx) -> f32 {
    (app.value("alphaFadeThreshold", age, c, 0.0) / 255.0).clamp(0.0, 0.99)
}

fn vertex(
    pos: Vec3,
    uv0: [f32; 2],
    uv1: [f32; 2],
    uv2: [f32; 2],
    color: [f32; 4],
    m: Material,
) -> ErFxVertex {
    ErFxVertex {
        pos: pos.to_array(),
        uv0,
        uv1,
        color,
        p0: [m.add, m.soft, m.layer1, m.clip],
        p1: [m.layer2, uv2[0], uv2[1], m.maskless],
    }
}

fn blend_of(app: &Action, ctx: Ctx) -> f32 {
    let mode = app.value("blendMode", 0.0, ctx, 2.0).round() as i32;
    if mode == BLEND_ADD {
        1.0
    } else {
        0.0
    }
}

fn mul4(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    [a[0] * b[0], a[1] * b[1], a[2] * b[2], a[3] * b[3]]
}

/// A flipbook frame's uv rectangle (u0, v0, u1, v1).
fn sheet(columns: i32, frames: i32, index: f32) -> [f32; 4] {
    let columns = columns.max(1);
    let frames = frames.max(1);
    let rows = ((frames + columns - 1) / columns).max(1);
    let i = (index.floor() as i32).rem_euclid(frames);
    let (cx, cy) = (i % columns, i / columns);
    let (w, h) = (1.0 / columns as f32, 1.0 / rows as f32);
    [
        cx as f32 * w,
        cy as f32 * h,
        (cx + 1) as f32 * w,
        (cy + 1) as f32 * h,
    ]
}

/// The quad's axes for OrientationMode `mode`: (right, up), each unit.
fn facing(mode: i32, axes: Mat3, cam_right: Vec3, cam_up: Vec3, to_cam: Vec3) -> (Vec3, Vec3) {
    let about = |up: Vec3| {
        let up = up.try_normalize().unwrap_or(Vec3::Y);
        let right = up.cross(to_cam).try_normalize().unwrap_or(cam_right);
        (right, up)
    };
    let unit = |v: Vec3, d: Vec3| v.try_normalize().unwrap_or(d);
    match mode {
        // South, LocalSouth, UnkSouth: the frame's xy plane, facing its -z.
        0 | 2 | 3 => (unit(axes.x_axis, Vec3::X), unit(axes.y_axis, Vec3::Y)),
        4 => about(Vec3::Y),
        // East: the frame's zy plane.
        5 => (unit(axes.z_axis, Vec3::Z), unit(axes.y_axis, Vec3::Y)),
        // Camera: facing the camera's position.
        6 => {
            let right = cam_up.cross(to_cam).try_normalize().unwrap_or(cam_right);
            (right, to_cam.cross(right).try_normalize().unwrap_or(cam_up))
        }
        7 => about(axes.y_axis),
        _ => (cam_right, cam_up),
    }
}

/// Build this frame's lane data from every instance.
pub(super) fn draw(
    frame: &mut ErFxFrame,
    cam: Entity,
    view: &GlobalTransform,
    globals: [f32; 16],
    t: f32,
) {
    benilla_app::live::with_var(ENGINE, |en: &mut Engine| {
        let Some(lib) = en.lib.clone() else {
            return;
        };
        let cam_pos = view.translation();
        let cam_right = view.right().as_vec3();
        let cam_up = view.up().as_vec3();
        let ahead = view.forward().as_vec3();
        let mut quads: Vec<Quad> = Vec::new();
        let mut meshes: Vec<Piece> = Vec::new();
        let mut model_verts = 0;
        for inst in &en.instances {
            let Some(tree) = inst.fxr.as_ref() else {
                continue;
            };
            let mut configs = Vec::new();
            configs_in_order(&tree.root, &mut configs);
            let res = lib.res.get(&inst.fx);
            for p in &inst.particles {
                let Some(Some(config)) = configs.get(p.slot as usize) else {
                    continue;
                };
                let Some(app) = config.any(&APPEARANCES[..DRAWN]) else {
                    continue;
                };
                let slot = inst.slots.get(p.slot as usize);
                let age = t - p.born;
                let alive = age < p.life;
                let c = ctx(p.seed);
                // The emitter-age properties run on the node's clock.
                let node_age = slot.map_or(age, |s| (t - s.start).max(0.0));
                let at = world_pos(p, &inst.slots);
                let axes = if p.attached {
                    slot.map_or(p.axes, |s| s.rot)
                } else {
                    p.axes
                };
                let to_cam = (cam_pos - at).try_normalize().unwrap_or(-ahead);
                let tex = |id: i32| {
                    texture_name(id, res, &en.textures).unwrap_or((AssetId::default(), false))
                };
                let base_color = |a: &Action| {
                    let c1 = a.vector("color1", age, c, [1.0; 4]);
                    let c2 = a.vector("color2", node_age, c, [1.0; 4]);
                    let c3 = a.vector("color3", age, c, [1.0; 4]);
                    let rgb = a.value("rgbMultiplier", node_age, c, 1.0);
                    let alpha = a.value("alphaMultiplier", node_age, c, 1.0);
                    let col = mul4(mul4(mul4(c1, c2), c3), p.tint);
                    [col[0] * rgb, col[1] * rgb, col[2] * rgb, col[3] * alpha]
                };
                let depth = (at - cam_pos).dot(ahead);
                match app.ty {
                    MODEL | RICH_MODEL if alive => {
                        let id = app.value("model", 0.0, c, 0.0).round() as u32;
                        let Some(parts) = lib.models.get(&id) else {
                            continue;
                        };
                        let color = base_color(app);
                        let x = app.value("sizeX", age, c, 1.0);
                        let size = if app.int("uniformScale", 0) != 0 {
                            Vec3::splat(x)
                        } else {
                            let y = app.value("sizeY", age, c, 1.0);
                            Vec3::new(x, y, app.value("sizeZ", age, c, 1.0))
                        };
                        let size = size * p.scale * YARDS_PER_METRE;
                        if color[3] <= 0.002 || size.length_squared() < 1e-8 {
                            continue;
                        }
                        let over = |base: &str, at: f32, speed: &str, mult: &str| {
                            app.value(base, at, c, 0.0)
                                + app.value(speed, age, c, 0.0) * app.value(mult, age, c, 1.0) * age
                        };
                        let turn = euler_zxy(Vec3::new(
                            over("rotationX", 0.0, "angularSpeedX", "angularSpeedMultiplierX"),
                            over("rotationY", 0.0, "angularSpeedY", "angularSpeedMultiplierY"),
                            over("rotationZ", 0.0, "angularSpeedZ", "angularSpeedMultiplierZ"),
                        ));
                        let way = if p.attached { axes * p.dir } else { p.dir };
                        let mode = app.int("orientation", 1);
                        let turned = model_axes(mode, axes, inst.basis, way) * turn;
                        let uv = sheet(
                            app.int("columns", 1),
                            app.int("totalFrames", 1),
                            app.value("frameIndex", age, c, 0.0)
                                + app.value("frameIndexOffset", age, c, 0.0),
                        );
                        let su = over("offsetU", age, "speedU", "speedMultiplierU");
                        let sv = over("offsetV", age, "speedV", "speedMultiplierV");
                        for part in parts {
                            model_verts += part.verts.len();
                            if model_verts > MAX_MODEL_VERTS {
                                break;
                            }
                            let (texture, no_mask) = texture_named(&part.texture, &en.textures)
                                .unwrap_or((AssetId::default(), false));
                            let m = Material {
                                add: if part.add { 1.0 } else { blend_of(app, c) },
                                maskless: maskless([no_mask, false, false]),
                                ..default()
                            };
                            let light = if part.add { 1.0 } else { LIT };
                            let shade = mul4(color, [light, light, light, 1.0]);
                            let verts = part
                                .verts
                                .iter()
                                .map(|v| {
                                    vertex(
                                        at + turned * (v.pos * size),
                                        [
                                            uv[0] + (uv[2] - uv[0]) * v.uv[0] + su,
                                            uv[1] + (uv[3] - uv[1]) * v.uv[1] + sv,
                                        ],
                                        [0.0; 2],
                                        [0.0; 2],
                                        // A vertex's rgb are the game's shader weights
                                        // (1, 0, 1 or 1, 0, 0 in every model), not a tint.
                                        mul4(shade, [1.0, 1.0, 1.0, v.color[3]]),
                                        m,
                                    )
                                })
                                .collect();
                            meshes.push(Piece::Mesh {
                                depth,
                                texture,
                                verts,
                                indices: part.indices.clone(),
                            });
                        }
                    }
                    BILLBOARD | MULTI_BILLBOARD | POINT_SPRITE if alive => {
                        let multi = app.ty == MULTI_BILLBOARD;
                        let mut color = base_color(app);
                        let (w, h) = if app.ty == POINT_SPRITE {
                            let s = app.value("size", age, c, 1.0);
                            (s, s)
                        } else {
                            let w = app.value("width", age, c, 1.0);
                            let h = if app.int("uniformScale", 0) != 0 {
                                w
                            } else {
                                app.value("height", age, c, 1.0)
                            };
                            (w, h)
                        };
                        let (w, h) = (
                            w * p.scale.x * 0.5 * YARDS_PER_METRE,
                            h * p.scale.y * 0.5 * YARDS_PER_METRE,
                        );
                        if multi {
                            for (layer, tint) in [
                                ("layer1", "layer1Color"),
                                ("layer2", "layer2Color"),
                                ("layer3", "layer3Color"),
                            ] {
                                if app.int(layer, 0) > 0 {
                                    color = mul4(color, app.vector(tint, age, c, [1.0; 4]));
                                }
                            }
                        }
                        if color[3] <= 0.002 || w.abs() < 1e-5 || h.abs() < 1e-5 {
                            continue;
                        }
                        let offset = Vec3::new(
                            app.value("offsetX", age, c, 0.0),
                            app.value("offsetY", age, c, 0.0),
                            app.value("offsetZ", age, c, 0.0),
                        );
                        let center = at + axes * offset * YARDS_PER_METRE;
                        let mode = if app.ty == POINT_SPRITE {
                            1
                        } else {
                            app.int("orientation", 1)
                        };
                        let (mut right, mut up) = facing(mode, axes, cam_right, cam_up, to_cam);
                        // Rotation: degrees, plus its angular speed over the particle's life.
                        let spin = |base: &str, speed: &str, mult: &str| {
                            app.value(base, 0.0, c, 0.0)
                                + app.value(speed, age, c, 0.0) * app.value(mult, age, c, 1.0) * age
                        };
                        let rx = spin("rotationX", "angularSpeedX", "angularSpeedMultiplierX");
                        let ry = spin("rotationY", "angularSpeedY", "angularSpeedMultiplierY");
                        let rz = spin("rotationZ", "angularSpeedZ", "angularSpeedMultiplierZ");
                        if rx != 0.0 {
                            up = Quat::from_axis_angle(right, rx.to_radians()) * up;
                        }
                        if ry != 0.0 {
                            right = Quat::from_axis_angle(up, ry.to_radians()) * right;
                        }
                        if rz != 0.0 {
                            let (s, k) = rz.to_radians().sin_cos();
                            (right, up) = (right * k + up * s, up * k - right * s);
                        }
                        let frame_index = app.value("frameIndex", age, c, 0.0)
                            + app.value("frameIndexOffset", age, c, 0.0);
                        let uv = sheet(
                            app.int("columns", 1),
                            app.int("totalFrames", 1),
                            frame_index,
                        );
                        let (t0, t1, t2, layer_w) = if multi {
                            (
                                tex(app.int("layer1", 0)),
                                tex(app.int("layer2", 0)),
                                tex(app.int("layer3", 0)),
                                true,
                            )
                        } else {
                            (
                                tex(app.value("texture", 0.0, c, 0.0).round() as i32),
                                (AssetId::default(), false),
                                (AssetId::default(), false),
                                false,
                            )
                        };
                        let no_mask = maskless([t0.1, t1.1, t2.1]);
                        let (t0, t1, t2) = (t0.0, t1.0, t2.0);
                        let layer_uv = |n: u8, u: f32, v: f32| -> [f32; 2] {
                            if !layer_w {
                                return [u, v];
                            }
                            let name = |s: &str| format!("layer{n}{s}");
                            let su = app.value(&name("ScaleU"), age, c, 1.0);
                            let sv = app.value(&name("ScaleV"), age, c, 1.0);
                            let ou = app.value(&name("OffsetU"), 0.0, c, 0.0)
                                + app.value(&name("SpeedU"), age, c, 0.0) * age;
                            let ov = app.value(&name("OffsetV"), 0.0, c, 0.0)
                                + app.value(&name("SpeedV"), age, c, 0.0) * age;
                            [u * su + ou, v * sv + ov]
                        };
                        let m = Material {
                            add: blend_of(app, c),
                            soft: 0.0,
                            layer1: if layer_w && t1 != AssetId::default() {
                                1.0
                            } else {
                                0.0
                            },
                            layer2: if layer_w && t2 != AssetId::default() {
                                1.0
                            } else {
                                0.0
                            },
                            clip: threshold(app, age, c),
                            maskless: no_mask,
                        };
                        let corners = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)];
                        let mut verts = [ErFxVertex::default(); 4];
                        for (k, (sx, sy)) in corners.into_iter().enumerate() {
                            let u01 = (sx + 1.0) * 0.5;
                            let v01 = 1.0 - (sy + 1.0) * 0.5;
                            let uv0 =
                                [uv[0] + (uv[2] - uv[0]) * u01, uv[1] + (uv[3] - uv[1]) * v01];
                            verts[k] = vertex(
                                center + right * sx * w + up * sy * h,
                                uv0,
                                layer_uv(2, u01, v01),
                                layer_uv(3, u01, v01),
                                color,
                                m,
                            );
                        }
                        quads.push(Quad {
                            depth,
                            textures: [t0, t1, t2],
                            verts,
                        });
                    }
                    QUAD_LINE if alive => {
                        let color = base_color(app);
                        let width = app.value("width", node_age, c, 0.05)
                            * app.value("widthMultiplier", age, c, 1.0)
                            * p.scale.x
                            * 0.5
                            * YARDS_PER_METRE;
                        let length = app.value("length", node_age, c, 0.5)
                            * app.value("lengthMultiplier", age, c, 1.0)
                            * p.scale.y
                            * YARDS_PER_METRE;
                        let way = if p.attached { axes * p.dir } else { p.dir };
                        let way = (way * p.speed + p.vel).try_normalize().unwrap_or(way);
                        let side = way.cross(to_cam).try_normalize().unwrap_or(cam_right) * width;
                        let tail = at - way * length;
                        let m = Material {
                            add: blend_of(app, c),
                            ..default()
                        };
                        let verts = [
                            vertex(tail - side, [0.0, 1.0], [0.0; 2], [0.0; 2], color, m),
                            vertex(at - side, [1.0, 1.0], [0.0; 2], [0.0; 2], color, m),
                            vertex(at + side, [1.0, 0.0], [0.0; 2], [0.0; 2], color, m),
                            vertex(tail + side, [0.0, 0.0], [0.0; 2], [0.0; 2], color, m),
                        ];
                        quads.push(Quad {
                            depth,
                            textures: [AssetId::default(); 3],
                            verts,
                        });
                    }
                    TRACER => {
                        if p.trail.len() < 2 {
                            continue;
                        }
                        let (texture, no_mask) =
                            tex(app.value("texture", 0.0, c, 0.0).round() as i32);
                        let age = age.min(p.life);
                        let width = app.value("width", age, c, 1.0)
                            * app.value("widthMultiplier", node_age, c, 1.0)
                            * p.scale.x
                            * 0.5
                            * YARDS_PER_METRE;
                        let mut color = base_color(app);
                        // Ended: what is left of it goes out over its fade time.
                        let over = (t - p.born - p.life).max(0.0);
                        let linger = app.float("fadeOutTime", 0.0);
                        if over > 0.0 && linger > 0.0 {
                            color[3] *= (1.0 - over / linger).clamp(0.0, 1.0);
                        }
                        if color[3] <= 0.002 {
                            continue;
                        }
                        let m = Material {
                            add: blend_of(app, c),
                            clip: threshold(app, age, c),
                            maskless: maskless([no_mask, false, false]),
                            ..default()
                        };
                        let start_fade = app.value("startFadeEndpoint", age, c, 0.0);
                        let end_fade = app.value("endFadeEndpoint", age, c, 0.0);
                        // The texture's width goes along the trail: a share of it over the whole
                        // trail when it is attached, else a share for each segment.
                        let share = app.value("textureFraction", age, c, 0.1);
                        let attached = app.int("attachedUV", 1) != 0;
                        let segment = (app.float("segmentDuration", 1.0)
                            / app.int("concurrentSegments", 100).max(1) as f32)
                            .max(app.float("segmentInterval", 0.0))
                            .max(1.0 / 60.0);
                        let shift = fxr::hash01(p.seed, 71) * app.float("varianceU", 0.0)
                            + app.value("speedU", age, c, 0.0) * age;
                        let points = smooth_trail(&p.trail);
                        let n = points.len();
                        // The trail's edge at point `i`: its middle, half its width across, the
                        // u and the colour there.
                        let edge = |i: usize| {
                            let (at, axis, made) = points[i];
                            let travel = (points[(i + 1).min(n - 1)].0
                                - points[i.saturating_sub(1)].0)
                                .try_normalize()
                                .unwrap_or(Vec3::Y);
                            // The axis is as long as the frame's: a blade's is the blade's length.
                            let long = axis.length();
                            let side = if long < 1e-4 || axis.dot(travel).abs() > 0.95 * long {
                                travel.cross(to_cam).try_normalize().unwrap_or(cam_right)
                                    * if long < 1e-4 { 1.0 } else { long }
                            } else {
                                axis
                            };
                            let f = i as f32 / (n - 1) as f32;
                            let u = shift
                                + if attached {
                                    (1.0 - f) * share
                                } else {
                                    (made - p.born) / segment * share
                                };
                            let mut col = color;
                            col[3] *= trail_fade(f, start_fade, end_fade);
                            (at, side * width, u, col)
                        };
                        for i in 0..n - 1 {
                            let (a, sa, ua, ca) = edge(i);
                            let (b, sb, ub, cb) = edge(i + 1);
                            let verts = [
                                vertex(a - sa, [ua, 1.0], [0.0; 2], [0.0; 2], ca, m),
                                vertex(b - sb, [ub, 1.0], [0.0; 2], [0.0; 2], cb, m),
                                vertex(b + sb, [ub, 0.0], [0.0; 2], [0.0; 2], cb, m),
                                vertex(a + sa, [ua, 0.0], [0.0; 2], [0.0; 2], ca, m),
                            ];
                            quads.push(Quad {
                                depth: ((a + b) * 0.5 - cam_pos).dot(ahead),
                                textures: [texture, AssetId::default(), AssetId::default()],
                                verts,
                            });
                        }
                    }
                    _ => {}
                }
            }
        }
        let mut pieces = meshes;
        pieces.extend(quads.into_iter().map(Piece::Quad));
        if pieces.is_empty() {
            return;
        }
        // Back to front, then runs of one texture set become one draw.
        pieces.sort_by(|a, b| b.depth().total_cmp(&a.depth()));
        frame.cam = Some(cam);
        frame.globals = globals;
        for piece in pieces {
            // A first texture not loaded draws white only for untextured kinds; a missing
            // texture on a textured part is skipped by the lane until it is on the GPU.
            let base = frame.verts.len() as u32;
            let first = frame.indices.len() as u32;
            let textures = match piece {
                Piece::Quad(q) => {
                    frame.verts.extend_from_slice(&q.verts);
                    let two = [0, 1, 2, 0, 2, 3].map(|i| base + i);
                    frame.indices.extend_from_slice(&two);
                    q.textures
                }
                Piece::Mesh {
                    texture,
                    verts,
                    indices,
                    ..
                } => {
                    frame.verts.extend(verts);
                    frame.indices.extend(indices.into_iter().map(|i| base + i));
                    [texture, AssetId::default(), AssetId::default()]
                }
            };
            let count = frame.indices.len() as u32 - first;
            match frame.draws.last_mut() {
                Some(d) if d.textures == textures && d.first + d.count == first => {
                    d.count += count;
                }
                _ => frame.draws.push(ErFxDraw {
                    first,
                    count,
                    textures,
                }),
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_trail_fades_to_nothing_at_both_ends() {
        assert_eq!(trail_fade(0.0, 90.0, 10.0), 0.0);
        assert!((trail_fade(0.45, 90.0, 10.0) - 0.5).abs() < 1e-4);
        assert!((trail_fade(0.9, 90.0, 10.0) - 1.0).abs() < 1e-3);
        assert_eq!(trail_fade(1.0, 90.0, 10.0), 0.0);
        assert_eq!(trail_fade(0.5, 0.0, 0.0), 1.0);
    }

    #[test]
    fn a_smoothed_trail_keeps_its_points() {
        let at = |x: f32, y: f32| (Vec3::new(x, y, 0.0), Vec3::Z, x);
        let points = [at(0.0, 0.0), at(1.0, 1.0), at(2.0, 0.0)];
        let out = smooth_trail(&points);
        assert_eq!(out.len(), 2 * TRAIL_STEPS + 1);
        assert!((out[TRAIL_STEPS].0 - points[1].0).length() < 1e-5);
        assert_eq!(out.last(), points.last());
    }
}
