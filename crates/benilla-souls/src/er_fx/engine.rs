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
//!   ([`NODE_MOTION`]: translation, speed, acceleration, spin, random turns). It is attached to
//!   its parent as its NodeAttributes (128) say: whole, by place only, or left where it started,
//!   going along by its motion's follow factor. It starts after its delay and runs for its
//!   duration; a level-of-detail node runs its nearest level.
//! - **Node emitters** (2202) make copies of their children on an emitter's schedule, each with
//!   its own clock and frame. **Proxies** (2001) run another effect's tree in their place
//!   ([`Tree`]).
//! - **States.** An effect leaves a state by a condition (a time, or being told to end); a node's
//!   StateConfigMap (199) names the config it runs in each, so an effect has an ending of its own.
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
//!   (`fxr/m<id>.mesh`) and, for one the effect animates, its vertices at each step of the
//!   animation (`fxr/m<id>_<animation>.poses`); they are drawn through the same lane.
//!
//! - **Warps** ([`warp`]): distortion (607) and radial blur (608) move the scene behind them.
//!
//! Not drawn yet (see `docs/superpowers/specs/2026-12-11-er-fxr-engine-plan.md`): GPU particles
//! (10000s).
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

use super::fxr::{self, Action, Condition, Config, Ctx, Fxr, Node, Property};
use super::YARDS_PER_METRE;

/// The engine's state in the live store.
const ENGINE: &str = "souls.er_fx.engine.5";
/// The mark on a second entry of a texture whose alpha is no mask ([`super::dds::has_mask`]).
const MASKLESS: &str = "#maskless";
/// Part of the state's layout: bump it when a type the state holds changes shape.
// A size change can hide in padding: the number in [`ENGINE`] moves with this one.
const SCHEMA: usize = 4;
const RECHECK_SECONDS: f32 = 3.0;
const MAX_INSTANCES: usize = 96;
const MAX_PARTICLES_PER_INSTANCE: usize = 1200;
const MAX_PARTICLES: usize = 6000;
const MAX_TRACER_POINTS: usize = 64;
/// How long an instance whose effect has no duration of its own runs.
const LOOSE_SECONDS: f32 = 2.0;
/// Node copies one instance runs at once.
const MAX_SLOTS: usize = 1536;
/// How long an effect told to end may take over its own ending.
const ENDING_SECONDS: f32 = 3.0;
/// Proxies followed from one effect into the next.
const MAX_PROXY_DEPTH: usize = 4;

// ---- action types -----------------------------------------------------------------------------

const NODE_ATTRIBUTES: u16 = 128;
const PARTICLE_ATTRIBUTES: u16 = 129;
const PARTICLE_MODIFIER: u16 = 131;
const STATIC_TRANSFORM: u16 = 35;
const RANDOM_TRANSFORM: u16 = 36;
/// The node motions: 1 and 106 and 83 accelerate, 15 translates, 34 spins, 120 to 123 have a
/// speed; 83, 106, 121 and 122 turn at random, and 106 and 122 follow the parent in part.
const NODE_MOTION: [u16; 10] = [1, 15, 34, 83, 106, 113, 120, 121, 122, 123];
/// The node motions whose vertical acceleration is along the world's up, not the node's.
const WORLD_LIFT: [u16; 2] = [106, 122];
const SFX_REFERENCE: u16 = 132;
const STATE_CONFIG_MAP: u16 = 199;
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
const DISTORTION: u16 = 607;
const RADIAL_BLUR: u16 = 608;
/// The kinds that make particles: all but the light, which is last.
const DRAWN: usize = 9;
const APPEARANCES: [u16; DRAWN + 1] = [
    MODEL,
    RICH_MODEL,
    POINT_SPRITE,
    QUAD_LINE,
    BILLBOARD,
    MULTI_BILLBOARD,
    TRACER,
    DISTORTION,
    RADIAL_BLUR,
    POINT_LIGHT,
];
const NODE_PROXY: u16 = 2001;
const NODE_LOD: u16 = 2002;
const NODE_EMITTER: u16 = 2202;
const BLEND_ADD: i32 = 4;
/// The share of a lit model's colour the effect lane shows: it has no scene light of its own.
const LIT: f32 = 0.35;
/// How far a distortion's `intensity` moves the scene, metres for each 1 of it. The files do not
/// say what it counts (the real effects set 1 to 50), so this is a judgement by eye;
/// `[live] er_fxr_distortion` scales it.
const DISTORTION_METRES: f32 = 0.004;
/// The motions with a follow factor.
const FOLLOWS: [u16; 2] = [65, 105];

// ---- the library ------------------------------------------------------------------------------

/// The baked effects: each id's tree and resource list.
#[derive(Default)]
pub(super) struct Library {
    fxrs: HashMap<u32, Arc<Tree>>,
    res: HashMap<u32, Vec<String>>,
    /// The effect models (`fxr/m<id>.mesh`), each its parts.
    models: HashMap<u32, Vec<ModelPart>>,
    /// A model's animations (`fxr/m<id>_<animation>.poses`).
    poses: HashMap<(u32, i32), Poses>,
}

/// An effect's nodes in one list, the root first, the effects its proxies name grown in place.
#[derive(Default)]
struct Tree {
    nodes: Vec<TreeNode>,
    states: Vec<Vec<Condition>>,
    /// The longest it runs by itself (seconds), 0 for open-ended.
    length: f32,
}

#[derive(Default)]
struct TreeNode {
    ty: u16,
    /// The effect the node is from: its resource list names the textures.
    fx: u32,
    configs: Vec<Config>,
    /// The config each state runs, -1 for none.
    select: Vec<i32>,
    children: Vec<usize>,
    /// A proxy's: how long the effect it names runs before it ends itself.
    limit: Option<f32>,
}

impl TreeNode {
    /// The config it runs in `state`.
    fn config_in(&self, state: usize) -> Option<usize> {
        let i = self.select.get(state).copied().unwrap_or(0);
        usize::try_from(i).ok().filter(|&i| i < self.configs.len())
    }
}

/// The seconds after which an effect in its first state ends by itself.
fn state_limit(states: &[Vec<Condition>]) -> Option<f32> {
    states
        .first()?
        .iter()
        .filter(|c| c.to < 0)
        .filter_map(Condition::after)
        .reduce(f32::min)
}

impl Tree {
    fn new(id: u32, all: &HashMap<u32, Fxr>) -> Option<Tree> {
        let fxr = all.get(&id)?;
        let mut tree = Tree {
            states: fxr.states.clone(),
            ..default()
        };
        tree.add(&fxr.root, id, all, 0);
        let own = tree.length_from(0, 0.0);
        tree.length = match state_limit(&fxr.states) {
            Some(limit) if own <= 0.0 || limit < own => limit,
            _ => own,
        };
        Some(tree)
    }

    fn add(&mut self, node: &Node, fx: u32, all: &HashMap<u32, Fxr>, depth: usize) -> usize {
        let at = self.nodes.len();
        let select = node
            .actions
            .iter()
            .find(|a| a.ty == STATE_CONFIG_MAP)
            .and_then(|a| a.section10.first().cloned())
            .unwrap_or_default();
        self.nodes.push(TreeNode {
            ty: node.ty,
            fx,
            configs: node.configs.clone(),
            select,
            ..default()
        });
        // A level-of-detail node runs its nearest level only.
        let levels = if node.ty == NODE_LOD { 1 } else { usize::MAX };
        let mut children: Vec<usize> = Vec::new();
        for child in node.children.iter().take(levels) {
            children.push(self.add(child, fx, all, depth));
        }
        if node.ty == NODE_PROXY && depth < MAX_PROXY_DEPTH {
            let named = node
                .actions
                .iter()
                .find(|a| a.ty == SFX_REFERENCE)
                .and_then(|a| u32::try_from(a.i1(0, 0)).ok());
            if let Some((id, other)) = named.and_then(|id| Some((id, all.get(&id)?))) {
                children.push(self.add(&other.root, id, all, depth + 1));
                self.nodes[at].limit = state_limit(&other.states);
            }
        }
        self.nodes[at].children = children;
        at
    }

    fn length_from(&self, at: usize, start: f32) -> f32 {
        let node = &self.nodes[at];
        let (delay, duration) = node_timing(node.config_in(0).map(|i| &node.configs[i]));
        let here = start + delay;
        let own = if duration > 0.0 { here + duration } else { 0.0 };
        node.children
            .iter()
            .map(|&c| self.length_from(c, here))
            .fold(own, f32::max)
    }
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

/// A model's animation: where every vertex of its parts, in their order, is at evenly spaced steps
/// from its start to its end.
struct Poses {
    seconds: f32,
    /// The vertices of one step.
    verts: usize,
    at: Vec<Vec3>,
}

impl Poses {
    /// The two steps around `age` seconds in, as the index of each one's first vertex, and how far
    /// it is from the first to the second.
    fn steps(&self, age: f32, loops: bool) -> (usize, usize, f32) {
        let last = (self.at.len() / self.verts).saturating_sub(1);
        let age = if loops {
            age.rem_euclid(self.seconds)
        } else {
            age.clamp(0.0, self.seconds)
        };
        let along = age / self.seconds * last as f32;
        let from = (along.floor() as usize).min(last);
        let to = (from + 1).min(last);
        (from * self.verts, to * self.verts, along - from as f32)
    }
}

/// Read a `.poses` the bake wrote: "ERP1", the steps, the vertices of each, the length in seconds,
/// then the positions.
fn read_poses(data: &[u8]) -> Result<Poses, String> {
    if data.get(..4) != Some(b"ERP1".as_slice()) {
        return Err("not a pose file".into());
    }
    let mut at = 4;
    let steps = word(data, &mut at)? as usize;
    let verts = word(data, &mut at)? as usize;
    let seconds = f32::from_bits(word(data, &mut at)?);
    let rest = &data[at..];
    if steps == 0 || verts == 0 || seconds <= 0.0 || rest.len() != steps * verts * 12 {
        return Err(format!("{steps} steps of {verts} vertices do not fit"));
    }
    let number = |b: &[u8]| f32::from_le_bytes([b[0], b[1], b[2], b[3]]);
    Ok(Poses {
        seconds,
        verts,
        at: rest
            .chunks_exact(12)
            .map(|b| Vec3::new(number(b), number(&b[4..]), number(&b[8..])))
            .collect(),
    })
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
    tree: Option<Arc<Tree>>,
    born: f32,
    /// When it is told to end (its anchor went): its states then play its ending.
    told: Option<f32>,
    /// When it ended: no emission after.
    ended: Option<f32>,
    /// The state it is in, and since when.
    state: usize,
    state_at: f32,
    pos: Vec3,
    /// World directions of the game's axes (+x, +y up, +z north).
    basis: Mat3,
    seed: u32,
    /// Its running nodes, the root first, and the numbers of those free to use again.
    slots: Vec<Slot>,
    free: Vec<u16>,
    /// Nodes made so far (each one's seed).
    grown: u32,
    particles: Vec<P>,
}

/// One running copy of a node.
#[derive(Clone, Default)]
struct Slot {
    /// Its node in the tree.
    node: usize,
    kids: Vec<u16>,
    seed: u32,
    /// The config it runs.
    cfg: usize,
    /// Made by a node emitter at this time, at this place (metres) and turn in its frame.
    copy: Option<(f32, Vec3, Mat3)>,
    /// When a change of state gave it another config: its clock starts there.
    changed: Option<f32>,
    /// A node not attached to its parent: the frame it stands in, and the parent's when it was
    /// last moved along.
    held: Option<((Vec3, Mat3), (Vec3, Mat3))>,
    /// Particles made.
    made: u32,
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
    /// The config of its node that made it.
    cfg: u8,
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
    let mut files: HashMap<u32, Fxr> = HashMap::new();
    let entries = std::fs::read_dir(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        let posed = stem.strip_prefix('m').and_then(|n| n.split_once('_'));
        if let Some((model, animation)) = posed {
            let (Ok(model), Ok(animation)) = (model.parse(), animation.parse()) else {
                continue;
            };
            match std::fs::read(&path)
                .map_err(|e| e.to_string())
                .and_then(|b| read_poses(&b))
            {
                Ok(poses) => {
                    lib.poses.insert((model, animation), poses);
                }
                Err(e) => warn!("er fxr: {}: {e}", path.display()),
            }
            continue;
        }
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
                    files.insert(id, tree);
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
    for &id in files.keys() {
        if let Some(tree) = Tree::new(id, &files) {
            lib.fxrs.insert(id, Arc::new(tree));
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
        let len = en.lib.as_ref()?.fxrs.get(&fx)?.length;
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

// ---- frames -----------------------------------------------------------------------------------

/// The rotation of (x, y, z) degrees: Z first, then X, then Y (R = Ry·Rx·Rz).
///
/// +X lifts the north (+z) and +Y swings it to the left (−x); +Z rolls x toward y. The files say
/// so: all 19 sprays on ground dummies turned 90 about X go up this way and into the floor the
/// other; what a hilt's dummy sends along the blade goes to the tip; and the fans of parts set out
/// left and right of a middle (441000, 441001, 451130) lean outward. A quad's own rotations
/// (below) turn the same way.
fn euler_zxy(deg: Vec3) -> Mat3 {
    Mat3::from_rotation_y(-deg.y.to_radians())
        * Mat3::from_rotation_x(-deg.x.to_radians())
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

/// Whether a property does not change over time.
fn steady(p: Option<&Property>) -> bool {
    p.is_none_or(|p| p.function <= fxr::CONSTANT || p.length() <= 0.0)
}

/// How far `value` (a property by name, times its multiplier) goes in `age` seconds: its
/// integral, or with `twice` the integral of that (a speed's, an acceleration's way).
fn gone(a: &Action, value: &str, multiplier: &str, age: f32, c: Ctx, twice: bool) -> f32 {
    const STEPS: usize = 12;
    let (p, m) = (a.prop(value), a.prop(multiplier));
    if age <= 0.0 || p.is_none_or(|p| p.function == fxr::ZERO && p.modifiers.is_empty()) {
        return 0.0;
    }
    let at = |t: f32| {
        p.map_or(0.0, |p| p.scalar(t, c))
            * m.map_or(1.0, |m| m.scalar(t, c))
            * if twice { age - t } else { 1.0 }
    };
    if steady(p) && steady(m) {
        return at(0.0) * age * if twice { 0.5 } else { 1.0 };
    }
    let dt = age / STEPS as f32;
    (0..STEPS).map(|i| at((i as f32 + 0.5) * dt)).sum::<f32>() * dt
}

/// How far a node motion takes its node along its way in `age` seconds (metres).
fn along(a: &Action, age: f32, c: Ctx) -> f32 {
    let speed = a.value("speedZ", 0.0, c, 0.0);
    let speed = if speed == 0.0 {
        0.0
    } else {
        speed
            * match a.prop("speedMultiplierZ") {
                Some(_) => gone(a, "speedMultiplierZ", "", age, c, false),
                None => age,
            }
    };
    speed + gone(a, "accelerationZ", "accelerationMultiplierZ", age, c, true)
}

/// Where a node motion takes its node in `age` seconds along a way that turns by up to its
/// maxTurnAngle at each turnInterval (fiftieths of a second), and the turn it ends with.
fn wander(a: &Action, age: f32, c: Ctx, seed: u32) -> (Vec3, Mat3) {
    const MOST: usize = 64;
    let interval = a.int("turnInterval", 0) as f32 / 50.0;
    let most = |t: f32| a.value("maxTurnAngle", t, c, 0.0);
    if interval <= 0.0
        || a.prop("maxTurnAngle").is_none()
        || (most(0.0) == 0.0 && steady(a.prop("maxTurnAngle")))
    {
        return (Vec3::Z * along(a, age, c), Mat3::IDENTITY);
    }
    let turns = ((age / interval) as usize).min(MOST);
    let (mut pos, mut way, mut before) = (Vec3::ZERO, Quat::IDENTITY, 0.0);
    for i in 0..=turns {
        let until = if i == turns {
            age
        } else {
            (i + 1) as f32 * interval
        };
        let here = along(a, until, c);
        pos += way * Vec3::Z * (here - before);
        before = here;
        if i < turns {
            let r = |k: u32| fxr::hash01(seed, 0x5400 + i as u32 * 2 + k);
            let around = std::f32::consts::TAU * r(0);
            let axis = Vec3::new(around.cos(), around.sin(), 0.0);
            let angle = most(until).to_radians() * r(1);
            way = (way * Quat::from_axis_angle(axis, angle)).normalize();
        }
    }
    (pos, Mat3::from_quat(way))
}

/// `basis` upright: its up the world's, its north kept level, its handedness kept.
fn upright(basis: Mat3) -> Mat3 {
    let north = Vec3::new(basis.z_axis.x, 0.0, basis.z_axis.z)
        .try_normalize()
        .unwrap_or(Vec3::Z);
    let x = if basis.determinant() < 0.0 {
        north.cross(Vec3::Y)
    } else {
        Vec3::Y.cross(north)
    };
    Mat3::from_cols(x, Vec3::Y, north)
}

/// `held`, moved along with its parent as it went from `was` to `now`, by the share `k`.
fn follow(
    held: (Vec3, Mat3),
    was: (Vec3, Mat3),
    now: (Vec3, Mat3),
    k: f32,
    turns: bool,
) -> (Vec3, Mat3) {
    if k == 0.0 || was == now {
        return held;
    }
    let (mut pos, mut rot) = held;
    if turns && was.1.determinant().abs() > 1e-9 {
        let turn = now.1 * was.1.inverse();
        // A share of the turn; the whole of it as it is, with any stretch of the frame.
        let turn = if (k - 1.0).abs() < 1e-3 {
            turn
        } else {
            let q = Quat::from_mat3(&turn).normalize();
            Mat3::from_quat(Quat::IDENTITY.slerp(q, k.clamp(0.0, 1.0)))
        };
        pos = was.0 + turn * (pos - was.0);
        rot = turn * rot;
    }
    (pos + (now.0 - was.0) * k, rot)
}

/// A node's frame in the frame it is attached to: transform, then motion at `age` (seconds since
/// it started), all in the game's metres, the result in the world.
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
    let Some(a) = config.any(&NODE_MOTION) else {
        return (pos, rot);
    };
    let v = a.vector("translation", age, c, [0.0; 4]);
    let (way, turn) = wander(a, age, c, seed);
    pos += rot * (Vec3::new(v[0], v[1], v[2]) + way) * YARDS_PER_METRE;
    let lift = gone(a, "accelerationY", "", age, c, true) * YARDS_PER_METRE;
    pos += if WORLD_LIFT.contains(&a.ty) {
        Vec3::Y * lift
    } else {
        rot * Vec3::Y * lift
    };
    let spin = |n: &str, m: &str| gone(a, n, m, age, c, false);
    rot *= turn
        * euler_zxy(Vec3::new(
            spin("angularSpeedX", "angularSpeedMultiplierX"),
            spin("angularSpeedY", "angularSpeedMultiplierY"),
            spin("angularSpeedZ", "angularSpeedMultiplierZ"),
        ));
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
fn spawn(inst: &mut Inst, config: &Config, si: usize, t: f32, emitter_age: f32) {
    let slot = &mut inst.slots[si];
    slot.made = slot.made.wrapping_add(1);
    let seed = mix(slot.seed, slot.made);
    let cfg = slot.cfg as u8;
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
    if let Some(app) = config.any(&[BILLBOARD, DISTORTION]) {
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
        cfg,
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

/// Start a copy of tree node `node` and of all under it down to the next node emitter; its slot.
fn grow(inst: &mut Inst, tree: &Tree, node: usize) -> Option<u16> {
    if inst.slots.len() - inst.free.len() >= MAX_SLOTS {
        return None;
    }
    inst.grown = inst.grown.wrapping_add(1);
    let slot = Slot {
        node,
        seed: mix(inst.seed, 0x7000 + inst.grown),
        cfg: tree.nodes[node].config_in(inst.state).unwrap_or(0),
        end: f32::INFINITY,
        ..default()
    };
    let si = match inst.free.pop() {
        Some(i) => {
            inst.slots[i as usize] = slot;
            i
        }
        None => {
            inst.slots.push(slot);
            (inst.slots.len() - 1) as u16
        }
    };
    if tree.nodes[node].ty != NODE_EMITTER {
        let kids: Vec<u16> = tree.nodes[node]
            .children
            .iter()
            .filter_map(|&c| grow(inst, tree, c))
            .collect();
        inst.slots[si as usize].kids = kids;
    }
    Some(si)
}

/// Walk the running nodes from slot `si`: each one's frame, timing and emission this frame.
fn walk(
    inst: &mut Inst,
    tree: &Tree,
    si: usize,
    parent: (Vec3, Mat3),
    parent_start: f32,
    parent_end: f32,
    t: f32,
) {
    let node = &tree.nodes[inst.slots[si].node];
    let runs = node.config_in(inst.state);
    {
        let state_at = inst.state_at;
        let slot = &mut inst.slots[si];
        if let Some(cfg) = runs.filter(|&cfg| cfg != slot.cfg) {
            // Another config: its clock and its emitter start over.
            slot.cfg = cfg;
            slot.changed = Some(state_at);
            slot.started = false;
            slot.emitted = 0;
        }
    }
    let config = node.configs.get(inst.slots[si].cfg);
    let (delay, duration) = node_timing(config);
    let copy = inst.slots[si].copy;
    let start = inst.slots[si]
        .changed
        .or(copy.map(|c| c.0))
        .unwrap_or(parent_start)
        + delay;
    let end = match (duration > 0.0, copy.is_some()) {
        // A copy outlives the emitter that made it.
        (true, true) => start + duration,
        (true, false) => (start + duration).min(parent_end),
        (false, _) => parent_end,
    };
    let end = node.limit.map_or(end, |limit| end.min(start + limit));
    let age = (t - start).max(0.0);
    let seed = inst.slots[si].seed;
    let parent = copy.map_or(parent, |(_, pos, rot)| {
        (parent.0 + parent.1 * pos * YARDS_PER_METRE, parent.1 * rot)
    });
    let attachment = config
        .and_then(|c| c.action(NODE_ATTRIBUTES))
        .map_or(1, |a| a.int("attachment", 1));
    let base = match attachment {
        0 if t >= start => {
            let (held, was) = inst.slots[si].held.unwrap_or((parent, parent));
            let motion = config.and_then(|c| c.any(&NODE_MOTION));
            let k = motion.map_or(0.0, |m| m.value("followFactor", age, ctx(seed), 0.0));
            // The file's flag turns the following of the rotation off.
            let turns = motion.is_some_and(|m| m.int("followRotation", 0) == 0);
            let held = follow(held, was, parent, k, turns);
            inst.slots[si].held = Some((held, parent));
            held
        }
        2 => (inst.pos, inst.basis),
        3 => (parent.0, upright(inst.basis)),
        4 => (inst.pos, upright(inst.basis)),
        _ => parent,
    };
    let frame = node_frame(config, base, age, seed);
    {
        let slot = &mut inst.slots[si];
        slot.was = (slot.pos, slot.rot);
        slot.pos = frame.0;
        slot.rot = frame.1;
        slot.start = start;
        slot.end = end;
        slot.light = None;
    }
    let active = t >= start
        && t < end
        && inst.ended.is_none_or(|e| t < e)
        && (runs.is_some() || node.configs.is_empty());
    if let Some(config) = config.filter(|_| active) {
        if node.ty == NODE_EMITTER {
            emit_nodes(inst, tree, config, si, t, age);
        } else {
            emit(inst, config, si, t, age);
        }
        if let Some(light) = config.action(POINT_LIGHT) {
            let c = ctx(seed);
            let d = light.vector("diffuseColor", age, c, [1.0; 4]);
            let m = light.value("diffuseMultiplier", age, c, 1.0);
            let radius = light.value("radius", age, c, 3.0);
            inst.slots[si].light = Some(([d[0] * m, d[1] * m, d[2] * m], radius));
        }
    }
    for i in 0..inst.slots[si].kids.len() {
        let kid = inst.slots[si].kids[i] as usize;
        walk(inst, tree, kid, frame, start, end, t);
    }
}

/// How many `config`'s emitter makes this frame, `age` seconds into its node, with `live` of
/// them still there.
fn due(slot: &mut Slot, config: &Config, t: f32, age: f32, live: i32) -> i32 {
    let c = ctx(slot.seed);
    let mut count = 0;
    if let Some(e) = config.action(PERIODIC) {
        let interval = e.value("interval", age, c, 1.0).max(1.0 / 120.0);
        let per = e.value("perEmission", age, c, 1.0).round().max(0.0) as i32;
        let total = e.value("totalEmissions", age, c, -1.0).round() as i32;
        let cap = e.value("maxConcurrent", age, c, -1.0).round() as i32;
        let mut guard = 0;
        while (!slot.started || t >= slot.next) && guard < 8 {
            guard += 1;
            if total >= 0 && slot.emitted >= total {
                break;
            }
            if !slot.started {
                slot.started = true;
                slot.next = t;
            }
            slot.next += interval;
            count += if cap > 0 {
                per.min(cap - live - count).max(0)
            } else {
                per
            };
            slot.emitted += 1;
        }
    } else if let Some(e) = config.action(EQUAL_DISTANCE) {
        let threshold = e.value("threshold", age, c, 0.1).max(0.01) * YARDS_PER_METRE;
        let total = e.value("totalEmissions", age, c, -1.0).round() as i32;
        let cap = e.value("maxConcurrent", age, c, -1.0).round() as i32;
        let due = !slot.started || slot.last.distance(slot.pos) >= threshold;
        if due && (total < 0 || slot.emitted < total) && (cap <= 0 || live < cap) {
            slot.started = true;
            slot.last = slot.pos;
            slot.emitted += 1;
            count = 1;
        }
    } else if !slot.started {
        // OneTime (399), or none: one emission when the node starts.
        slot.started = true;
        slot.emitted = 1;
        count = 1;
    }
    count
}

fn emit(inst: &mut Inst, config: &Config, si: usize, t: f32, age: f32) {
    if config.any(&APPEARANCES[..DRAWN]).is_none()
        || inst.particles.len() >= MAX_PARTICLES_PER_INSTANCE
    {
        return;
    }
    let live = inst
        .particles
        .iter()
        .filter(|p| p.slot as usize == si)
        .count() as i32;
    for _ in 0..due(&mut inst.slots[si], config, t, age, live) {
        spawn(inst, config, si, t, age);
    }
}

/// A node emitter's emission: each makes a copy of every child at a point of the shape, its north
/// the way the shape fires.
fn emit_nodes(inst: &mut Inst, tree: &Tree, config: &Config, si: usize, t: f32, age: f32) {
    let children = &tree.nodes[inst.slots[si].node].children;
    let live = inst.slots[si].kids.len() / children.len().max(1);
    for _ in 0..due(&mut inst.slots[si], config, t, age, live as i32) {
        let slot = &mut inst.slots[si];
        slot.made = slot.made.wrapping_add(1);
        let seed = mix(slot.seed, slot.made);
        let (at, way) = shape_point(config.any(&SHAPES), age, seed, slot.rot);
        let way = spread(config.any(&SPREADS), way, age, seed);
        let turn = Mat3::from_quat(Quat::from_rotation_arc(Vec3::Z, way));
        for &child in children {
            let Some(kid) = grow(inst, tree, child) else {
                return;
            };
            inst.slots[kid as usize].copy = Some((t, at, turn));
            inst.slots[si].kids.push(kid);
        }
    }
}

/// Free the node emitters' copies that have run out and have no particle left.
fn prune(inst: &mut Inst, tree: &Tree, t: f32) {
    let mut used = vec![false; inst.slots.len()];
    for p in &inst.particles {
        used[p.slot as usize] = true;
    }
    fn done(slots: &[Slot], used: &[bool], si: usize, t: f32, ended: bool) -> bool {
        let slot = &slots[si];
        (ended || t >= slot.end)
            && !used[si]
            && slot
                .kids
                .iter()
                .all(|&k| done(slots, used, k as usize, t, ended))
    }
    fn release(inst: &mut Inst, si: u16) {
        let slot = std::mem::take(&mut inst.slots[si as usize]);
        for kid in slot.kids {
            release(inst, kid);
        }
        inst.free.push(si);
    }
    let ended = inst.ended.is_some_and(|e| t >= e);
    for si in 0..inst.slots.len() {
        // A freed slot's node is the root's number, which is no emitter.
        if tree.nodes[inst.slots[si].node].ty != NODE_EMITTER {
            continue;
        }
        let kids = std::mem::take(&mut inst.slots[si].kids);
        let (over, kept): (Vec<u16>, Vec<u16>) = kids
            .into_iter()
            .partition(|&k| done(&inst.slots, &used, k as usize, t, ended));
        inst.slots[si].kids = kept;
        for k in over {
            release(inst, k);
        }
    }
}

/// Move the instance through its effect's states at `t`.
fn advance(inst: &mut Inst, tree: &Tree, t: f32) {
    let told = inst.told.filter(|&at| t >= at);
    for _ in 0..4 {
        if inst.ended.is_some() {
            return;
        }
        let conditions = tree.states.get(inst.state).map_or(&[][..], |c| c);
        let time = t - inst.state_at;
        match conditions.iter().find(|c| c.holds(time, told.is_some())) {
            Some(c) if c.to < 0 || c.to as usize >= tree.states.len() => inst.ended = Some(t),
            Some(c) if c.to as usize != inst.state => {
                inst.state = c.to as usize;
                inst.state_at = t;
            }
            // Told to end, with nothing that ends it: end it here.
            _ => {
                if told.is_some_and(|at| {
                    t - at > ENDING_SECONDS || !conditions.iter().any(|c| c.after().is_some())
                }) {
                    inst.ended = Some(t);
                }
                return;
            }
        }
    }
}

// ---- motion -----------------------------------------------------------------------------------

/// The config that made particle `p`.
fn config_of<'a>(tree: &'a Tree, slots: &[Slot], p: &P) -> Option<&'a Config> {
    let slot = slots.get(p.slot as usize)?;
    tree.nodes.get(slot.node)?.configs.get(p.cfg as usize)
}

/// A particle's way after the random turns it makes between ages `before` and `age`: one of up to
/// maxTurnAngle, to any side, at each turnInterval (fiftieths of a second).
fn turned(a: &Action, dir: Vec3, (before, age): (f32, f32), c: Ctx, seed: u32) -> Vec3 {
    // A long frame's turns past these are left out: the way is random by then.
    const MOST: u32 = 16;
    let interval = a.int("turnInterval", 0) as f32 / 50.0;
    if interval <= 0.0 || a.prop("maxTurnAngle").is_none() {
        return dir;
    }
    let count = |age: f32| (age.max(0.0) / interval) as u32;
    let (from, to) = (count(before), count(age));
    let mut dir = dir;
    for i in from..to.min(from + MOST) {
        let most = a.value("maxTurnAngle", (i + 1) as f32 * interval, c, 0.0);
        if most == 0.0 || dir == Vec3::ZERO {
            continue;
        }
        let r = |k: u32| fxr::hash01(seed, 0x5500 + i * 2 + k);
        let (u, v) = dir.any_orthonormal_pair();
        let (sin, cos) = (std::f32::consts::TAU * r(0)).sin_cos();
        let angle = most.to_radians() * r(1);
        dir = (Quat::from_axis_angle(u * cos + v * sin, angle) * dir).normalize();
    }
    dir
}

fn move_particles(inst: &mut Inst, tree: &Tree, t: f32, dt: f32) {
    let slots = &inst.slots;
    for p in inst.particles.iter_mut() {
        let Some(config) = config_of(tree, slots, p) else {
            continue;
        };
        let age = t - p.born;
        let c = ctx(p.seed);
        if let Some(m) = config.any(&PARTICLE_MOTION) {
            p.dir = turned(m, p.dir, (age - dt, age), c, p.seed);
        }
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
                // The file's flag turns the following of the rotation off.
                if m.int("followRotation", 0) == 0 {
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
    inst.particles.retain(|p| {
        config_of(tree, slots, p).is_some_and(|c| now - p.born < p.life + tracer_tail(c))
    });
}

/// A tracer's particle stays while its trail fades: its fade time, or with none until the last
/// of the trail has gone.
fn tracer_tail(config: &Config) -> f32 {
    config.action(TRACER).map_or(0.0, |a| {
        let trail = a.float("segmentDuration", 0.5).max(0.0);
        let fade = a.float("fadeOutTime", 0.0);
        if fade > 0.0 {
            trail.min(fade)
        } else {
            trail
        }
    })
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

fn record_trails(inst: &mut Inst, tree: &Tree, t: f32) {
    let slots = &inst.slots;
    for p in inst.particles.iter_mut() {
        let Some(config) = config_of(tree, slots, p) else {
            continue;
        };
        let Some(tracer) = config.action(TRACER) else {
            continue;
        };
        let interval = tracer.float("segmentInterval", 0.0).max(1.0 / 60.0);
        let duration = tracer.float("segmentDuration", 0.5).max(0.02);
        if t - p.born < p.life && t >= p.trail_next {
            let at = world_pos(p, slots);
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
                inst.told.get_or_insert(t);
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
        en.instances.push(Inst {
            key: s.key,
            fx: s.fx,
            tree: Some(tree.clone()),
            born: t,
            state_at: t,
            pos: s.pos,
            basis: if s.basis == Mat3::ZERO {
                Mat3::IDENTITY
            } else {
                s.basis
            },
            seed: en.next_seed,
            ..default()
        });
    }
    let mut total = 0;
    for inst in en.instances.iter_mut() {
        let Some(tree) = inst.tree.clone() else {
            continue;
        };
        if inst.slots.is_empty() {
            grow(inst, &tree, 0);
        }
        advance(inst, &tree, t);
        let anchor = (inst.pos, inst.basis);
        walk(inst, &tree, 0, anchor, inst.born, f32::INFINITY, t);
        move_particles(inst, &tree, t, dt);
        record_trails(inst, &tree, t);
        prune(inst, &tree, t);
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
        let length = inst.tree.as_ref().map_or(0.0, |tree| tree.length);
        let done_emitting =
            inst.ended.is_some_and(|e| t > e) || (length > 0.0 && t - inst.born > length);
        // One whose anchor is still there stays, or it would start over.
        !(done_emitting && inst.told.is_some() && inst.particles.is_empty())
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
        en.instances.push(Inst {
            key,
            fx,
            tree: Some(tree),
            born: t,
            state_at: t,
            told: Some(t + seconds.max(0.1)),
            pos,
            basis,
            seed: en.next_seed,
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
                inst.told = Some(inst.told.map_or(t, |e| e.min(t)));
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

/// The most pieces each stretch between two of a trail's points is cut into, and about how many
/// a whole trail is.
const TRAIL_STEPS: usize = 4;
const TRAIL_PIECES: usize = 40;

/// A trail's points on a smooth curve through them (Catmull-Rom).
fn smooth_trail(points: &[(Vec3, Vec3, f32)]) -> Vec<(Vec3, Vec3, f32)> {
    let last = points.len().saturating_sub(1);
    let steps = (TRAIL_PIECES / last.max(1)).clamp(1, TRAIL_STEPS);
    let mut out = Vec::with_capacity(last * steps + 1);
    for i in 0..last {
        let p = |k: usize| points[k.min(last)];
        let (a, b, c, d) = (p(i.saturating_sub(1)), p(i), p(i + 1), p(i + 2));
        for s in 0..steps {
            let x = s as f32 / steps as f32;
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

/// A model's frame for ModelOrientationMode `mode`: 1 looks the way the camera does, 2 along the
/// particle's way, 4 away from the camera about the vertical, the rest are the effect's own.
fn model_axes(
    mode: i32,
    axes: Mat3,
    basis: Mat3,
    way: Vec3,
    (ahead, cam_up): (Vec3, Vec3),
) -> Mat3 {
    let along = |z: Vec3, up: Vec3| {
        z.try_normalize().map_or(axes, |z| {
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
        })
    };
    match mode {
        1 => along(ahead, cam_up),
        2 => along(way, axes.y_axis),
        4 => along(Vec3::new(ahead.x, 0.0, ahead.z), Vec3::Y),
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

/// The quad that moves the scene behind it for a distortion (607) or a radial blur (608) at its
/// ages (its own, its node's); the lane's `fs_warp_map` says what each slot is. `None` when it
/// moves nothing now.
fn warp(
    app: &Action,
    p: &P,
    c: Ctx,
    (age, node_age): (f32, f32),
    (at, axes): (Vec3, Mat3),
    (cam_right, cam_up, to_cam): (Vec3, Vec3, Vec3),
    tex: impl Fn(i32) -> Option<(AssetId<Image>, bool)>,
) -> Option<Quad> {
    let blur = app.ty == RADIAL_BLUR;
    let (x, y) = if blur {
        ("width", "height")
    } else {
        ("sizeX", "sizeY")
    };
    let w = app.value(x, age, c, 1.0);
    let h = if app.int("uniformScale", 0) != 0 {
        w
    } else {
        app.value(y, age, c, 1.0)
    };
    let (w, h) = (
        w * p.scale.x * 0.5 * YARDS_PER_METRE,
        h * p.scale.y * 0.5 * YARDS_PER_METRE,
    );
    let strength = app.vector("color", age, c, [1.0; 4])[3]
        * app.value("alphaMultiplier", node_age, c, 1.0)
        * p.tint[3];
    if strength <= 0.002 || w.abs() < 1e-3 || h.abs() < 1e-3 {
        return None;
    }
    // What the shader does, how much of it, and the map or mask it reads.
    let (kind, amount, texture) = if blur {
        let mask = tex(app.value("mask", 0.0, c, 0.0).round() as i32);
        let radius = app.value("blurRadius", age, c, 0.5);
        (5.0, radius, mask.unwrap_or_default())
    } else {
        let metres = app.value("intensity", age, c, 1.0) * DISTORTION_METRES;
        let share = metres * YARDS_PER_METRE / w.abs().min(h.abs());
        match app.int("mode", 1) {
            0 => (3.0, share, default()),
            2 => (4.0, share, default()),
            _ => (2.0, share, tex(app.int("normalMap", 0))?),
        }
    };
    if amount.abs() < 1e-5 {
        return None;
    }
    let offset = Vec3::new(
        app.value("offsetX", age, c, 0.0),
        app.value("offsetY", age, c, 0.0),
        app.value("offsetZ", age, c, 0.0),
    );
    let center = at + axes * offset * YARDS_PER_METRE;
    // A solid shape (a half or whole ellipsoid) is drawn as its outline, the same from all sides.
    let (right, up) = if blur || app.int("shape", 0) != 0 {
        (cam_right, cam_up)
    } else {
        facing(app.int("orientation", 1), axes, cam_right, cam_up, to_cam)
    };
    let slide = |axis: &str| {
        app.value(&format!("normalMapOffset{axis}"), 0.0, c, 0.0)
            + app.value(&format!("normalMapSpeed{axis}"), age, c, 0.0) * age
    };
    let (su, sv) = (slide("U"), slide("V"));
    let ku = app.value("normalMapScaleU", node_age, c, 1.0);
    let kv = app.value("normalMapScaleV", node_age, c, 1.0);
    let stir = app.value("stirSpeed", age, c, 60.0) * age;
    let (sin, cos) = stir.to_radians().sin_cos();
    let corners: [(f32, f32); 4] = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)];
    let verts = corners.map(|(sx, sy)| {
        let place = [(sx + 1.0) * 0.5, (1.0 - sy) * 0.5];
        let map = if kind == 3.0 {
            [cos, sin]
        } else {
            [place[0] * ku + su, place[1] * kv + sv]
        };
        ErFxVertex {
            pos: (center + right * sx * w + up * sy * h).to_array(),
            uv0: map,
            uv1: place,
            color: [center.x, center.y, center.z, strength.min(1.0)],
            p0: [kind, 0.0, amount, 0.0],
            p1: [0.0, 0.0, 0.0, maskless([texture.1, false, false])],
        }
    });
    Some(Quad {
        depth: 0.0,
        textures: [texture.0, AssetId::default(), AssetId::default()],
        verts,
    })
}

/// One segment of a trail that bends the view behind it, `shift` yards at most, by the normal map
/// `map`. Its ends are (middle, half its width across, u, opacity). The lane's `fs_warp_map` lets
/// go toward the rim of a quad's ellipse: the segment lies in the middle of one, so its long
/// edges fade and its joints do not.
fn bent_segment(ends: [(Vec3, Vec3, f32, f32); 2], shift: f32, map: AssetId<Image>) -> Quad {
    let [(a, sa, ua, oa), (b, sb, ub, ob)] = ends;
    let half = ((sa.length() + sb.length()) * 0.5).max(1e-3);
    // As long in the ellipse as it is against its width, kept off the rim.
    let reach = (a.distance(b) * 0.25 / half).clamp(1e-3, 0.15);
    let center = (a + b) * 0.5;
    let vert = |at: Vec3, u: f32, x: f32, v: f32, o: f32| ErFxVertex {
        pos: at.to_array(),
        uv0: [u, v],
        uv1: [0.5 + x, v],
        color: [center.x, center.y, center.z, o.clamp(0.0, 1.0)],
        p0: [2.0, 0.0, shift / half, 0.0],
        p1: [0.0; 4],
    };
    Quad {
        depth: 0.0,
        textures: [map, AssetId::default(), AssetId::default()],
        verts: [
            vert(a - sa, ua, -reach, 1.0, oa),
            vert(b - sb, ub, reach, 1.0, ob),
            vert(b + sb, ub, reach, 0.0, ob),
            vert(a + sa, ua, -reach, 0.0, oa),
        ],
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
        let mut warps: Vec<Quad> = Vec::new();
        let mut model_verts = 0;
        for inst in &en.instances {
            let Some(tree) = inst.tree.as_ref() else {
                continue;
            };
            for p in &inst.particles {
                let Some(config) = config_of(tree, &inst.slots, p) else {
                    continue;
                };
                let res = inst
                    .slots
                    .get(p.slot as usize)
                    .and_then(|s| lib.res.get(&tree.nodes[s.node].fx));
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
                    DISTORTION | RADIAL_BLUR if alive => {
                        warps.extend(warp(
                            app,
                            p,
                            c,
                            (age, node_age),
                            (at, axes),
                            (cam_right, cam_up, to_cam),
                            |id| texture_name(id, res, &en.textures),
                        ));
                    }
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
                        let mode = app.int("orientation", 2);
                        let turned =
                            model_axes(mode, axes, inst.basis, way, (ahead, cam_up)) * turn;
                        let uv = sheet(
                            app.int("columns", 1),
                            app.int("totalFrames", 1),
                            app.value("frameIndex", age, c, 0.0)
                                + app.value("frameIndexOffset", age, c, 0.0),
                        );
                        let su = over("offsetU", age, "speedU", "speedMultiplierU");
                        let sv = over("offsetV", age, "speedV", "speedMultiplierV");
                        // Its animation's pose now, when it has one for these very vertices.
                        let all: usize = parts.iter().map(|part| part.verts.len()).sum();
                        let pose = lib
                            .poses
                            .get(&(id, app.int("animation", 0)))
                            .filter(|poses| app.int("anibnd", 0) > 0 && poses.verts == all)
                            .map(|poses| {
                                let age = age * app.float("animationSpeed", 1.0);
                                let loops = app.int("loopAnimation", 1) != 0;
                                (poses, poses.steps(age, loops))
                            });
                        let mut before = 0;
                        for part in parts {
                            let first = before;
                            before += part.verts.len();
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
                                .enumerate()
                                .map(|(i, v)| {
                                    let pos = pose.map_or(v.pos, |(poses, (from, to, f))| {
                                        let i = first + i;
                                        poses.at[from + i].lerp(poses.at[to + i], f)
                                    });
                                    vertex(
                                        at + turned * (pos * size),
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
                        // A trail with a normal map is glass: it bends what is behind it and
                        // tints it by its colour. White tints nothing; drawn it was a pale plate.
                        let bend = app.value("distortionIntensity", node_age, c, 0.0);
                        let glass = app.int("normalMap", 0) > 0 && bend > 0.0;
                        let clear = glass && color[..3].iter().all(|&v| v > 0.9);
                        let map = texture_name(app.int("normalMap", 0), res, &en.textures)
                            .filter(|_| glass);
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
                            // It is kept when the blade moves along itself: a thrust's trail is
                            // a line.
                            let side = if axis.length() < 1e-4 {
                                travel.cross(to_cam).try_normalize().unwrap_or(cam_right)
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
                            if let Some((map, _)) = map {
                                warps.push(bent_segment(
                                    [(a, sa, ua, ca[3]), (b, sb, ub, cb[3])],
                                    bend * DISTORTION_METRES * YARDS_PER_METRE,
                                    map,
                                ));
                            }
                            if clear {
                                continue;
                            }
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
        if pieces.is_empty() && warps.is_empty() {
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
        // The warps last: the lane takes as many draws off the end as `g1.z` says. A trail's
        // segments, one after the other with one map, are one draw.
        let before = frame.draws.len();
        for quad in warps {
            let base = frame.verts.len() as u32;
            let first = frame.indices.len() as u32;
            frame.verts.extend_from_slice(&quad.verts);
            let two = [0, 1, 2, 0, 2, 3].map(|i| base + i);
            frame.indices.extend_from_slice(&two);
            match frame.draws[before..].last_mut() {
                Some(d) if d.textures == quad.textures => d.count += 6,
                _ => frame.draws.push(ErFxDraw {
                    first,
                    count: 6,
                    textures: quad.textures,
                }),
            }
        }
        frame.globals[6] = (frame.draws.len() - before) as f32;
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn word(v: f32) -> u32 {
        v.to_bits()
    }

    fn constant(v: f32) -> Property {
        Property {
            function: fxr::CONSTANT,
            components: 1,
            keys: vec![fxr::Key {
                v: [v, 0.0, 0.0, 0.0],
                ..default()
            }],
            ..default()
        }
    }

    /// NodeAttributes: a duration and an attachment.
    fn attributes(duration: f32, attachment: u32) -> Action {
        Action {
            ty: NODE_ATTRIBUTES,
            fields1: vec![word(0.0), 1, attachment, word(0.0)],
            props1: vec![constant(duration)],
            ..default()
        }
    }

    fn node(ty: u16, actions: Vec<Action>, children: Vec<Node>) -> Node {
        Node {
            ty,
            configs: vec![Config { ty: 0, actions }],
            children,
            ..default()
        }
    }

    fn tree(root: Node) -> Tree {
        let fxr = Fxr {
            id: 1,
            root,
            ..default()
        };
        Tree::new(1, &HashMap::from([(1, fxr)])).expect("in the map")
    }

    fn run(inst: &mut Inst, tree: &Tree, t: f32) {
        if inst.slots.is_empty() {
            inst.basis = Mat3::IDENTITY;
            grow(inst, tree, 0);
        }
        advance(inst, tree, t);
        walk(inst, tree, 0, (inst.pos, inst.basis), 0.0, f32::INFINITY, t);
        prune(inst, tree, t);
    }

    #[test]
    fn a_node_emitter_makes_copies_that_run_out() {
        let every = Action {
            ty: PERIODIC,
            fields1: vec![1],
            props1: vec![constant(0.1), constant(2.0), constant(-1.0), constant(-1.0)],
            ..default()
        };
        let child = node(2200, vec![attributes(0.25, 1)], vec![]);
        let tree = tree(node(2202, vec![attributes(1.0, 1), every], vec![child]));
        let mut inst = Inst::default();
        let mut most = 0;
        for i in 0..100 {
            run(&mut inst, &tree, i as f32 * 0.02);
            most = most.max(inst.slots[0].kids.len());
        }
        assert!((4..=8).contains(&most), "{most} at once");
        assert!(inst.slots[0].kids.is_empty(), "the last ran out");
        assert!(inst.slots.len() < 12, "slots are used again");
    }

    #[test]
    fn a_proxy_runs_the_effect_it_names() {
        let proxy = Node {
            ty: NODE_PROXY,
            actions: vec![Action {
                ty: SFX_REFERENCE,
                fields1: vec![2],
                ..default()
            }],
            ..default()
        };
        let all = HashMap::from([
            (
                1,
                Fxr {
                    id: 1,
                    root: proxy,
                    ..default()
                },
            ),
            (
                2,
                Fxr {
                    id: 2,
                    root: node(2200, vec![attributes(0.5, 1)], vec![]),
                    ..default()
                },
            ),
        ]);
        let tree = Tree::new(1, &all).expect("in the map");
        assert_eq!(tree.nodes.len(), 2);
        assert_eq!(tree.nodes[1].fx, 2);
        assert_eq!(tree.length, 0.5);
    }

    #[test]
    fn a_node_left_where_it_started_goes_along_only_as_it_follows() {
        let root = |motion: Vec<Action>| {
            let mut actions = vec![attributes(-1.0, 0)];
            actions.extend(motion);
            tree(node(2200, actions, vec![]))
        };
        let follows = Action {
            ty: 106,
            fields1: vec![0; 4],
            props1: vec![
                constant(0.0),
                constant(0.0),
                constant(1.0),
                constant(0.0),
                constant(0.0),
                constant(1.0),
            ],
            ..default()
        };
        for (tree, x) in [(root(vec![]), 0.0), (root(vec![follows]), 3.0)] {
            let mut inst = Inst::default();
            run(&mut inst, &tree, 0.0);
            inst.pos = Vec3::X * 3.0;
            run(&mut inst, &tree, 0.1);
            assert!((inst.slots[0].pos.x - x).abs() < 1e-5);
        }
    }

    #[test]
    fn an_effect_told_to_end_plays_its_ending_first() {
        let mut tree = tree(node(2200, vec![attributes(-1.0, 1)], vec![]));
        let when = |right: fxr::Operand, at: f32, to: i32| Condition {
            op: 3,
            left: fxr::Operand::Literal(at),
            right,
            to,
        };
        tree.states = vec![
            vec![when(fxr::Operand::External(fxr::EXTERNAL_END), 1.0, 1)],
            vec![when(fxr::Operand::StateTime, 0.2, -1)],
        ];
        let mut inst = Inst::default();
        run(&mut inst, &tree, 1.0);
        assert_eq!((inst.state, inst.ended), (0, None));
        inst.told = Some(1.5);
        run(&mut inst, &tree, 1.5);
        assert_eq!((inst.state, inst.ended), (1, None));
        run(&mut inst, &tree, 1.8);
        assert_eq!(inst.ended, Some(1.8));
    }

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

    #[test]
    fn a_bent_trail_fades_at_its_edges_not_at_its_joints() {
        let end = |x: f32| (Vec3::X * x, Vec3::Y, x, 0.5);
        let q = bent_segment([end(0.0), end(9.0)], 0.01, AssetId::default());
        // Where the lane's ellipse has each corner: at its rim up and down, near its middle along.
        for v in &q.verts {
            let place = [v.uv1[0] * 2.0 - 1.0, v.uv1[1] * 2.0 - 1.0];
            assert!(place[0].abs() <= 0.31 && place[1].abs() > 0.99, "{place:?}");
            assert_eq!(v.p0[0], 2.0);
            assert!((v.p0[2] - 0.01).abs() < 1e-6);
            assert_eq!(v.color[3], 0.5);
        }
    }

    #[test]
    fn a_node_turns_its_north_up_and_left() {
        let north = |x, y, z| euler_zxy(Vec3::new(x, y, z)) * Vec3::Z;
        assert!(north(90.0, 0.0, 0.0).abs_diff_eq(Vec3::Y, 1e-6));
        assert!(north(0.0, 90.0, 0.0).abs_diff_eq(Vec3::NEG_X, 1e-6));
        let roll = euler_zxy(Vec3::new(0.0, 0.0, 90.0)) * Vec3::X;
        assert!(roll.abs_diff_eq(Vec3::Y, 1e-6));
    }

    #[test]
    fn a_model_stands_along_its_particles_way() {
        let frame = Mat3::from_cols(Vec3::NEG_X, Vec3::Y, Vec3::Z);
        let cam = (Vec3::new(0.6, -0.8, 0.0), Vec3::new(0.8, 0.6, 0.0));
        let of = |mode, way| model_axes(mode, frame, Mat3::IDENTITY, way, cam);
        // Fired north it has its node's frame; fired up (Spinning Slash's dust) it lies down.
        assert!(of(2, Vec3::Z).abs_diff_eq(frame, 1e-6));
        assert!(of(2, Vec3::Y).z_axis.abs_diff_eq(Vec3::Y, 1e-6));
        assert!(of(1, Vec3::Z).z_axis.abs_diff_eq(cam.0, 1e-6));
        assert!(of(1, Vec3::Z).determinant() < 0.0);
    }

    /// A distortion bends by its normal map and draws nothing without it; a blur pulls to its middle.
    #[test]
    fn a_warp_carries_its_middle_and_its_strength() {
        let p = P {
            scale: Vec3::ONE,
            tint: [1.0, 1.0, 1.0, 0.5],
            ..default()
        };
        let at = Vec3::new(3.0, 4.0, 5.0);
        let image = AssetId::<Image>::invalid();
        let run = |app: &Action, found: bool| {
            let way = (Vec3::X, Vec3::Y, Vec3::Z);
            let tex = |_| found.then_some((image, false));
            warp(app, &p, ctx(1), (0.0, 0.0), (at, Mat3::IDENTITY), way, tex)
        };
        // The layout's first ten properties, the size 2 and the blur 0.15.
        let mut props1: Vec<Property> = (0..10).map(|_| constant(0.0)).collect();
        props1[5] = constant(2.0);
        props1[7] = constant(1.0);
        props1[9] = constant(0.15);
        let blur = Action {
            ty: RADIAL_BLUR,
            fields1: vec![1],
            props1,
            ..default()
        };
        let quad = run(&blur, true).expect("it blurs");
        assert_eq!(quad.verts[0].color, [3.0, 4.0, 5.0, 0.5]);
        assert_eq!(quad.verts[0].p0, [5.0, 0.0, 0.15, 0.0]);
        let across = Vec3::from(quad.verts[1].pos) - Vec3::from(quad.verts[0].pos);
        assert!((across - Vec3::X * 2.0 * YARDS_PER_METRE).length() < 1e-4);
        let bend = Action {
            ty: DISTORTION,
            fields1: vec![1],
            ..default()
        };
        assert_eq!(run(&bend, true).expect("it bends").textures[0], image);
        assert!(run(&bend, false).is_none());
    }

    #[test]
    fn a_models_poses_run_from_the_first_step_to_the_last() {
        let mut data = b"ERP1".to_vec();
        for w in [3, 1, word(2.0)] {
            data.extend(w.to_le_bytes());
        }
        for x in [0.0f32, 1.0, 5.0] {
            for v in [x, 0.0, 0.0] {
                data.extend(v.to_le_bytes());
            }
        }
        let poses = read_poses(&data).expect("it reads");
        assert_eq!(poses.at[2], Vec3::X * 5.0);
        assert_eq!(poses.steps(0.5, false), (0, 1, 0.5));
        assert_eq!(poses.steps(9.0, false), (2, 2, 0.0));
        assert_eq!(poses.steps(2.5, true), (0, 1, 0.5));
        assert!(read_poses(&data[..data.len() - 1]).is_err());
    }

    #[test]
    fn a_particle_turns_at_each_interval_and_no_further_than_it_may() {
        // ParticleSpeedRandomTurns: a turn each 0.1 s, of 30 degrees at most.
        let a = Action {
            ty: 64,
            fields1: vec![0, 5],
            props1: vec![constant(0.0), constant(1.0), constant(1.0), constant(30.0)],
            ..default()
        };
        let go = |from: f32, to: f32| turned(&a, Vec3::Z, (from, to), ctx(9), 9);
        assert_eq!(go(0.01, 0.09), Vec3::Z);
        let once = go(0.09, 0.11);
        assert!(once != Vec3::Z && once.is_normalized());
        assert!(once.angle_between(Vec3::Z) <= 30f32.to_radians() + 1e-4);
        // The same turns whatever the frames they fall in.
        let again = turned(&a, once, (0.11, 0.21), ctx(9), 9);
        assert!((go(0.0, 0.21) - again).length() < 1e-5);
    }
}
