//! Body shapes: a playable female body takes the shape a local bake holds for her race.
//!
//! A bake (`benilla-config/shapes/<race>female.rwshape`, made outside the client from a
//! modelled body and never committed) is a cloud of samples on the stock skin, each with how
//! far the skin there moves. [`reshape`] applies one to a model as it loads:
//!
//! 1. the triangles the bake reaches are cut finer ([`refine`]), so the new forms have
//!    vertices to stand on;
//! 2. every vertex near a sample moves as the samples around it do ([`Shape::moved`]). That is
//!    by position alone, so armour lying on the skin moves with the skin under it, whichever
//!    batch it is in;
//! 3. a moved vertex takes the normal of the new surface;
//! 4. a bone is appended in each buttock and breast, and the skin that moved most hangs partly
//!    on it, for a consumer to swing (`benilla-souls`'s soft-body pass). The bones follow the
//!    file's own, so every file bone keeps its index, and a consumer finds them through
//!    [`soft_rig`], by the skeleton it was built with.
//!
//! A bake has two parts, the rear (with the hips and thighs) and the chest, each applied at its
//! own strength ([`set_strength`]; 1 is the bake, 0 the stock body). A strength is read when a
//! model loads, so a change shows on the next load of that model.
//!
//! All geometry here is in the model file's axes: `+X` forward, `+Y` left, `+Z` up.

use std::collections::HashMap;
use std::hash::{Hash, Hasher};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};

use benilla_formats::{RenderSubmesh, Skeleton, SkeletonBone};
use bevy::math::Vec3;

/// Which part of a shape a sample or a soft bone belongs to; the bake's part numbers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SoftKind {
    Rear = 0,
    Chest = 1,
}

const KINDS: [SoftKind; 2] = [SoftKind::Rear, SoftKind::Chest];

/// One appended bone.
#[derive(Clone, Copy, Debug)]
pub struct SoftBone {
    /// Its index in the skeleton.
    pub bone: u16,
    pub kind: SoftKind,
    /// The size of the region that hangs on it, model units.
    pub radius: f32,
}

/// The soft bones of one skeleton.
#[derive(Clone, Debug, Default)]
pub struct SoftRig {
    pub bones: Vec<SoftBone>,
    /// The body's race as its model folder is named, lower case (`"nightelf"`); empty when the
    /// rig was not made from a file.
    pub race: &'static str,
}

/// The playable races, as their model folders are named.
const RACES: [&str; 10] = [
    "human", "orc", "dwarf", "nightelf", "scourge", "tauren", "gnome", "troll", "bloodelf",
    "draenei",
];

/// The geosets that are bare skin on a default body: the trunk, wrists, feet and legs. The
/// soft bones are placed on these alone.
const SKIN_GEOSETS: [u16; 5] = [0, 401, 501, 1101, 1301];
/// Hair and facial geosets end here; they are left as they are.
const LAST_HEAD_GEOSET: u16 = 399;

/// The side of the grid cells the samples are kept in, model units.
const CELL: f32 = 0.015;
/// How far from a sample a vertex still moves with it: armour stands this far off the skin.
const REACH: f32 = 0.03;
/// A triangle edge this near a sample is cut.
const CUT_REACH: f32 = 0.012;
/// How many times every reached triangle is cut in four, and the difference in move between an
/// edge's ends (model units) past which it is cut once more: the cleft and the folds, where
/// the skin turns sharply, get the vertices a smooth cheek does not need.
const CUTS: usize = 2;
const SHARP: f32 = 0.004;
/// A vertex moved this far has the new surface's normal alone; less, part of its own.
const NORMAL_EASE: f32 = 0.006;
/// The most of a vertex's weight a soft bone takes, where the skin moved most.
const SOFT_SHARE: f32 = 0.6;
/// A share under this is not worth a weight slot.
const MIN_SHARE: f32 = 0.02;

/// The race of a playable female body's model (`Character\Human\Female\HumanFemale.m2` is
/// `"human"`), and `None` for any other file.
pub fn female_race(path: &Path) -> Option<&'static str> {
    // By text, not by component: an archive path keeps its backslashes on every platform.
    let path = path
        .to_string_lossy()
        .to_ascii_lowercase()
        .replace('\\', "/");
    let mut parts = path.rsplit('/');
    let file = parts.next().unwrap_or_default();
    let in_character = parts.any(|part| part == "character");
    RACES
        .into_iter()
        .filter(|_| in_character)
        .find(|race| file.strip_suffix(".m2") == Some(format!("{race}female").as_str()))
}

fn smooth(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// One sample of a bake: a point on the stock skin and where it moves.
#[derive(Clone, Copy, Debug)]
struct Sample {
    at: Vec3,
    moved: Vec3,
    kind: u8,
}

/// A bake, with its samples in a grid.
#[derive(Debug, Default)]
pub struct Shape {
    samples: Vec<Sample>,
    grid: HashMap<[i32; 3], Vec<u32>>,
    /// The longest move of each part.
    largest: [f32; 2],
}

fn cell_of(p: Vec3) -> [i32; 3] {
    (p / CELL).floor().as_ivec3().to_array()
}

impl Shape {
    /// Read a bake: `RWSH`, version 1, then per part its kind, its count and that many
    /// `(stock x y z, move x y z)` rows of `f32`, little endian.
    pub fn parse(bytes: &[u8]) -> Result<Self, String> {
        let word = |at: usize| -> Result<u32, String> {
            bytes
                .get(at..at + 4)
                .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
                .ok_or_else(|| format!("truncated at byte {at}"))
        };
        if bytes.get(..4) != Some(b"RWSH") {
            return Err("not an RWSH file".into());
        }
        if word(4)? != 1 {
            return Err(format!("version {} is not one this client reads", word(4)?));
        }
        let mut shape = Self::default();
        let mut at = 12;
        for _ in 0..word(8)? {
            let (kind, count) = (word(at)?, word(at + 4)? as usize);
            at += 8;
            if kind > 1 {
                return Err(format!("part kind {kind} is not one this client reads"));
            }
            for _ in 0..count {
                let mut row = [0.0f32; 6];
                for (k, value) in row.iter_mut().enumerate() {
                    *value = f32::from_bits(word(at + k * 4)?);
                }
                at += 24;
                if row.iter().any(|v| !v.is_finite()) {
                    continue;
                }
                let moved = Vec3::new(row[3], row[4], row[5]);
                shape.largest[kind as usize] = shape.largest[kind as usize].max(moved.length());
                shape.samples.push(Sample {
                    at: Vec3::new(row[0], row[1], row[2]),
                    moved,
                    kind: kind as u8,
                });
            }
        }
        for (i, sample) in shape.samples.iter().enumerate() {
            shape
                .grid
                .entry(cell_of(sample.at))
                .or_default()
                .push(i as u32);
        }
        Ok(shape)
    }

    /// The samples within `reach` of `p`, each with its distance.
    fn near(&self, p: Vec3, reach: f32) -> impl Iterator<Item = (&Sample, f32)> + '_ {
        let (lo, hi) = (
            cell_of(p - Vec3::splat(reach)),
            cell_of(p + Vec3::splat(reach)),
        );
        (lo[0]..=hi[0])
            .flat_map(move |x| (lo[1]..=hi[1]).map(move |y| (x, y)))
            .flat_map(move |(x, y)| (lo[2]..=hi[2]).map(move |z| [x, y, z]))
            .filter_map(move |cell| self.grid.get(&cell))
            .flatten()
            .filter_map(move |&i| {
                let sample = &self.samples[i as usize];
                let d = sample.at.distance(p);
                (d <= reach).then_some((sample, d))
            })
    }

    /// Whether a sample lies within `reach` of `p`.
    fn touches(&self, p: Vec3, reach: f32) -> bool {
        self.near(p, reach).next().is_some()
    }

    /// How a point at `p` moves, per part: as the samples around it do, the nearest counting
    /// by far the most, and less the further `p` stands off the skin. `None` out of reach.
    fn moved(&self, p: Vec3) -> Option<[Vec3; 2]> {
        let mut sum = [Vec3::ZERO; 2];
        let (mut total, mut nearest) = (0.0f32, f32::MAX);
        for (sample, d) in self.near(p, REACH) {
            let w = 1.0 / (d * d + 9e-6).powi(2);
            sum[usize::from(sample.kind)] += sample.moved * w;
            total += w;
            nearest = nearest.min(d);
        }
        if total <= 0.0 {
            return None;
        }
        let ease = smooth((REACH - nearest) / (REACH * 0.4));
        Some(sum.map(|s| s / total * ease))
    }
}

/// The folder the bakes are read from, set once by the client.
#[cfg_attr(windows, link_section = ".data$live")]
static SHAPE_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);
/// The bakes read so far, by race; `None` for a race with no readable bake.
static SHAPES: Mutex<Option<HashMap<&'static str, Option<Arc<Shape>>>>> = Mutex::new(None);
/// The strength of each race's parts, `[rear, chest]`; a race not here is at 1.
#[cfg_attr(windows, link_section = ".data$live")]
static STRENGTHS: Mutex<Option<HashMap<String, [f32; 2]>>> = Mutex::new(None);

fn locked<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Tell the loader where the bakes are (`benilla-config/shapes`). Until this is called no
/// body is reshaped.
pub fn set_shape_dir(dir: PathBuf) {
    *locked(&SHAPE_DIR) = Some(dir);
    *locked(&SHAPES) = None;
}

/// Set how much of a part of `race`'s bake is applied to models loaded from now on: 1 is the
/// bake, 0 the stock body. `race` is the model folder's name, lower case.
pub fn set_strength(race: &str, kind: SoftKind, strength: f32) {
    if !strength.is_finite() {
        return;
    }
    locked(&STRENGTHS)
        .get_or_insert_with(HashMap::new)
        .entry(race.to_string())
        .or_insert([1.0; 2])[kind as usize] = strength.clamp(0.0, 2.0);
}

/// The strengths of `race`'s parts, `[rear, chest]`.
pub fn strengths(race: &str) -> [f32; 2] {
    locked(&STRENGTHS)
        .as_ref()
        .and_then(|all| all.get(race).copied())
        .unwrap_or([1.0; 2])
}

/// The bake of `race`, read once.
fn shape_of(race: &'static str) -> Option<Arc<Shape>> {
    let dir = locked(&SHAPE_DIR).clone()?;
    let mut shapes = locked(&SHAPES);
    shapes
        .get_or_insert_with(HashMap::new)
        .entry(race)
        .or_insert_with(|| {
            let path = dir.join(format!("{race}female.rwshape"));
            let bytes = std::fs::read(&path).ok()?;
            match Shape::parse(&bytes) {
                Ok(shape) => Some(Arc::new(shape)),
                Err(e) => {
                    bevy::prelude::warn!("body shape {}: {e}", path.display());
                    None
                }
            }
        })
        .clone()
}

/// Give a female body of `race` the shape of her race's bake, at the strengths set for it, and
/// append its soft bones. `None`, with nothing changed, when there is no bake for the race or
/// both strengths are 0.
pub fn reshape(
    race: &'static str,
    skel: &mut Skeleton,
    subs: &mut [RenderSubmesh],
) -> Option<SoftRig> {
    let shape = shape_of(race)?;
    let strength = strengths(race);
    if strength == [0.0; 2] {
        return None;
    }
    let mut rig = apply(&shape, strength, skel, subs);
    rig.race = race;
    Some(rig)
}

/// The batches a shape may change: skinned, triangles, and no hair or face.
fn soft(sub: &RenderSubmesh) -> bool {
    !(1..=LAST_HEAD_GEOSET).contains(&sub.geoset_id)
        && sub.joints.len() == sub.positions.len()
        && sub.weights.len() == sub.positions.len()
        && sub.indices.len() % 3 == 0
}

/// [`reshape`] with the bake in hand.
fn apply(
    shape: &Shape,
    strength: [f32; 2],
    skel: &mut Skeleton,
    subs: &mut [RenderSubmesh],
) -> SoftRig {
    refine(subs, shape);
    // Each vertex's move, per part, kept for the bones below.
    let mut moves: Vec<Vec<[Vec3; 2]>> = Vec::with_capacity(subs.len());
    for sub in subs.iter_mut() {
        let mut of_sub = vec![[Vec3::ZERO; 2]; sub.positions.len()];
        if soft(sub) {
            for (i, p) in sub.positions.iter_mut().enumerate() {
                let Some(moved) = shape.moved(Vec3::from_array(*p)) else {
                    continue;
                };
                let moved = [moved[0] * strength[0], moved[1] * strength[1]];
                of_sub[i] = moved;
                *p = (Vec3::from_array(*p) + moved[0] + moved[1]).to_array();
            }
        }
        moves.push(of_sub);
    }
    renormal(subs, &moves);
    attach(skel, subs, &moves)
}

/// The heaviest four of two vertices' weights, halved and summed: a new vertex midway.
fn blend_weights(a: ([u16; 4], [f32; 4]), b: ([u16; 4], [f32; 4])) -> ([u16; 4], [f32; 4]) {
    let mut mixed: Vec<(u16, f32)> = Vec::with_capacity(8);
    for (joints, weights) in [a, b] {
        for k in 0..4 {
            if weights[k] <= 0.0 {
                continue;
            }
            match mixed.iter_mut().find(|m| m.0 == joints[k]) {
                Some(m) => m.1 += weights[k] * 0.5,
                None => mixed.push((joints[k], weights[k] * 0.5)),
            }
        }
    }
    mixed.sort_by(|x, y| y.1.total_cmp(&x.1).then(x.0.cmp(&y.0)));
    mixed.truncate(4);
    let total: f32 = mixed.iter().map(|m| m.1).sum();
    if total <= 0.0 {
        return a;
    }
    let (mut joints, mut weights) = ([0u16; 4], [0.0f32; 4]);
    for (k, (joint, weight)) in mixed.into_iter().enumerate() {
        joints[k] = joint;
        weights[k] = weight / total;
    }
    (joints, weights)
}

/// What names a position to the batches that share it.
fn position_key(p: [f32; 3]) -> [u32; 3] {
    p.map(f32::to_bits)
}

/// Cut the triangles a shape reaches finer: [`CUTS`] times wherever a sample is near, and once
/// more where the skin's move changes sharply along an edge.
///
/// Whether an edge is cut is decided by its two ends' positions alone, so the triangles on
/// both sides of an edge agree, across batches too, and no crack opens. A triangle is cut by
/// its cut edges, into two, three or four. A new vertex is the middle of its edge, with the
/// mean of its ends' attributes: on the stock surface, where the bake's samples were taken.
fn refine(subs: &mut [RenderSubmesh], shape: &Shape) {
    let reached = |a: Vec3, b: Vec3| {
        shape.touches(a, CUT_REACH)
            || shape.touches(b, CUT_REACH)
            || shape.touches((a + b) * 0.5, CUT_REACH)
    };
    let sharp = |a: Vec3, b: Vec3| {
        let total = |p: Vec3| shape.moved(p).map_or(Vec3::ZERO, |m| m[0] + m[1]);
        let (at_a, at_b) = (total(a), total(b));
        let bent = total((a + b) * 0.5).distance((at_a + at_b) * 0.5);
        at_a.distance(at_b) > SHARP || bent > SHARP * 0.25
    };
    for level in 0..=CUTS {
        let cut: &dyn Fn(Vec3, Vec3) -> bool = if level < CUTS { &reached } else { &sharp };
        for sub in subs.iter_mut() {
            if soft(sub) {
                let mut batch = Batch {
                    positions: &mut sub.positions,
                    normals: &mut sub.normals,
                    uvs: &mut sub.uvs,
                    vertex_colors: &mut sub.vertex_colors,
                    joints: &mut sub.joints,
                    weights: &mut sub.weights,
                    indices: &mut sub.indices,
                };
                refine_batch(&mut batch, cut);
            }
        }
    }
}

/// One batch's vertices and triangles, as [`refine_batch`] grows them. `normals`, `uvs` and
/// `vertex_colors` are per vertex or empty.
struct Batch<'a> {
    positions: &'a mut Vec<[f32; 3]>,
    normals: &'a mut Vec<[f32; 3]>,
    uvs: &'a mut Vec<[f32; 2]>,
    vertex_colors: &'a mut Vec<[f32; 4]>,
    joints: &'a mut Vec<[u16; 4]>,
    weights: &'a mut Vec<[f32; 4]>,
    indices: &'a mut Vec<u32>,
}

/// One level of [`refine`] on one batch: every edge `cut` says to is cut in its middle.
fn refine_batch(sub: &mut Batch, cut: &dyn Fn(Vec3, Vec3) -> bool) {
    let count = sub.positions.len();
    let (has_normals, has_uvs, has_colors) = (
        sub.normals.len() == count,
        sub.uvs.len() == count,
        sub.vertex_colors.len() == count,
    );
    let mut made: HashMap<(u32, u32), Option<u32>> = HashMap::new();
    let mut middle = |sub: &mut Batch, a: u32, b: u32| -> Option<u32> {
        let key = (a.min(b), a.max(b));
        if let Some(&known) = made.get(&key) {
            return known;
        }
        let (i, j) = (key.0 as usize, key.1 as usize);
        let mut new = None;
        if j < sub.positions.len() {
            let (pa, pb) = (
                Vec3::from_array(sub.positions[i]),
                Vec3::from_array(sub.positions[j]),
            );
            if cut(pa, pb) {
                new = Some(sub.positions.len() as u32);
                sub.positions.push(((pa + pb) * 0.5).to_array());
                if has_normals {
                    let mean = Vec3::from_array(sub.normals[i]) + Vec3::from_array(sub.normals[j]);
                    let normal = mean
                        .try_normalize()
                        .map_or(sub.normals[i], |n| n.to_array());
                    sub.normals.push(normal);
                }
                if has_uvs {
                    let (ua, ub) = (sub.uvs[i], sub.uvs[j]);
                    sub.uvs.push([(ua[0] + ub[0]) * 0.5, (ua[1] + ub[1]) * 0.5]);
                }
                if has_colors {
                    let (ca, cb) = (sub.vertex_colors[i], sub.vertex_colors[j]);
                    let colour = std::array::from_fn(|k| (ca[k] + cb[k]) * 0.5);
                    sub.vertex_colors.push(colour);
                }
                let (joints, weights) = blend_weights(
                    (sub.joints[i], sub.weights[i]),
                    (sub.joints[j], sub.weights[j]),
                );
                sub.joints.push(joints);
                sub.weights.push(weights);
            }
        }
        made.insert(key, new);
        new
    };
    let triangles = std::mem::take(&mut *sub.indices);
    let mut out: Vec<u32> = Vec::with_capacity(triangles.len());
    for t in triangles.chunks_exact(3) {
        let (a, b, c) = (t[0], t[1], t[2]);
        let cuts = (
            middle(&mut *sub, a, b),
            middle(&mut *sub, b, c),
            middle(&mut *sub, c, a),
        );
        // Each case keeps the triangle's winding.
        let pieces: &[[u32; 3]] = &match cuts {
            (None, None, None) => vec![[a, b, c]],
            (Some(ab), Some(bc), Some(ca)) => {
                vec![[a, ab, ca], [ab, b, bc], [ca, bc, c], [ab, bc, ca]]
            }
            (Some(ab), None, None) => vec![[a, ab, c], [ab, b, c]],
            (None, Some(bc), None) => vec![[a, b, bc], [a, bc, c]],
            (None, None, Some(ca)) => vec![[a, b, ca], [ca, b, c]],
            (None, Some(bc), Some(ca)) => vec![[a, b, bc], [a, bc, ca], [ca, bc, c]],
            (Some(ab), None, Some(ca)) => vec![[a, ab, ca], [ab, b, ca], [ca, b, c]],
            (Some(ab), Some(bc), None) => vec![[a, ab, c], [ab, bc, c], [ab, b, bc]],
        };
        out.extend(pieces.iter().flatten());
    }
    *sub.indices = out;
}

/// Give every moved vertex the normal of the surface it is now on.
///
/// The surface's normal at a position is the sum of the normals of the triangles that meet
/// there, larger triangles counting more, over every batch, so the copies of a vertex on a
/// texture seam agree. It is turned to the side the vertex's own normal is on (a file's
/// winding does not say which side is out), and a vertex moved less than [`NORMAL_EASE`] keeps
/// part of its own, so the shading has no edge where the change starts.
fn renormal(subs: &mut [RenderSubmesh], moves: &[Vec<[Vec3; 2]>]) {
    let mut surface: HashMap<[u32; 3], Vec3> = HashMap::new();
    for sub in subs.iter().filter(|&sub| soft(sub)) {
        for t in sub.indices.chunks_exact(3) {
            let corner = |k: usize| sub.positions.get(t[k] as usize).copied();
            let (Some(a), Some(b), Some(c)) = (corner(0), corner(1), corner(2)) else {
                continue;
            };
            let (va, vb, vc) = (
                Vec3::from_array(a),
                Vec3::from_array(b),
                Vec3::from_array(c),
            );
            let face = (vb - va).cross(vc - va);
            // The side the triangle's own corners call out.
            let own = [0, 1, 2]
                .into_iter()
                .filter_map(|k| sub.normals.get(t[k] as usize))
                .map(|n| Vec3::from_array(*n))
                .sum::<Vec3>();
            let face = if face.dot(own) < 0.0 { -face } else { face };
            for p in [a, b, c] {
                *surface.entry(position_key(p)).or_default() += face;
            }
        }
    }
    for (sub, of_sub) in subs.iter_mut().zip(moves) {
        if !soft(sub) || sub.normals.len() != sub.positions.len() {
            continue;
        }
        for i in 0..sub.positions.len() {
            let moved = (of_sub[i][0] + of_sub[i][1]).length();
            if moved <= 0.0 {
                continue;
            }
            let own = Vec3::from_array(sub.normals[i]);
            let Some(new) = surface
                .get(&position_key(sub.positions[i]))
                .and_then(|n| n.try_normalize())
            else {
                continue;
            };
            let mixed = own.lerp(new, smooth(moved / NORMAL_EASE));
            if let Some(normal) = mixed.try_normalize() {
                sub.normals[i] = normal.to_array();
            }
        }
    }
}

/// Append a soft bone for each part and side of the body that moved, and hang the skin that
/// moved most partly on it: [`SOFT_SHARE`] of a vertex's weight where the part moved its
/// furthest, none where it did not move. The bones are appended in rest position, so nothing
/// moves until one is moved.
fn attach(skel: &mut Skeleton, subs: &mut [RenderSubmesh], moves: &[Vec<[Vec3; 2]>]) -> SoftRig {
    let mut rig = SoftRig::default();
    let most: [f32; 2] = std::array::from_fn(|k| {
        moves
            .iter()
            .flatten()
            .map(|m| m[k].length())
            .fold(0.0, f32::max)
    });
    // (part, side) of each bone made, beside the rig's entries
    let mut made: Vec<(usize, f32)> = Vec::new();
    for kind in KINDS {
        let k = kind as usize;
        if most[k] <= 1e-4 {
            continue;
        }
        for side in [1.0f32, -1.0] {
            // The middle of the bare skin that moved more than half the part's furthest, and
            // the bone most of it already hangs on.
            let (mut sum, mut count) = (Vec3::ZERO, 0usize);
            let mut carried: HashMap<u16, f32> = HashMap::new();
            let mut core: Vec<Vec3> = Vec::new();
            for (sub, of_sub) in subs.iter().zip(moves) {
                if !soft(sub) || !SKIN_GEOSETS.contains(&sub.geoset_id) {
                    continue;
                }
                for i in 0..sub.positions.len() {
                    let p = Vec3::from_array(sub.positions[i]);
                    if p.y * side < 0.0 || of_sub[i][k].length() < most[k] * 0.5 {
                        continue;
                    }
                    sum += p;
                    count += 1;
                    core.push(p);
                    for slot in 0..4 {
                        *carried.entry(sub.joints[i][slot]).or_default() += sub.weights[i][slot];
                    }
                }
            }
            let parent = carried
                .into_iter()
                .max_by(|a, b| a.1.total_cmp(&b.1).then(b.0.cmp(&a.0)))
                .map(|(bone, _)| usize::from(bone))
                .filter(|&bone| bone < skel.bones.len());
            let (Some(parent), true) = (parent, count >= 3) else {
                continue;
            };
            let Ok(index) = u16::try_from(skel.bones.len()) else {
                continue;
            };
            if i16::try_from(index).is_err() {
                continue;
            }
            let middle = sum / count as f32;
            let radius = (core.iter().map(|p| p.distance_squared(middle)).sum::<f32>()
                / count as f32)
                .sqrt();
            skel.bones.push(SkeletonBone {
                parent: parent as i16,
                pivot: middle.to_array(),
                key_bone: -1,
                billboard: None,
                parent_arm: None,
            });
            rig.bones.push(SoftBone {
                bone: index,
                kind,
                radius,
            });
            made.push((k, side));
        }
    }
    if rig.bones.is_empty() {
        return rig;
    }
    for (sub, of_sub) in subs.iter_mut().zip(moves) {
        if !soft(sub) {
            continue;
        }
        for i in 0..sub.positions.len() {
            let y = sub.positions[i][1];
            let mut shares: Vec<(u16, f32)> = Vec::with_capacity(8);
            for (bone, &(k, side)) in rig.bones.iter().zip(&made) {
                // a vertex on the body's middle hangs half on each side's bone
                let on_side = smooth(y * side / 0.02 * 0.5 + 0.5);
                let share = SOFT_SHARE * smooth(of_sub[i][k].length() / most[k]) * on_side;
                if share >= MIN_SHARE {
                    shares.push((bone.bone, share));
                }
            }
            if shares.is_empty() {
                continue;
            }
            let taken: f32 = shares.iter().map(|s| s.1).sum();
            let kept = 1.0 - taken.min(1.0);
            shares.extend(
                (0..4)
                    .map(|slot| (sub.joints[i][slot], sub.weights[i][slot] * kept))
                    .filter(|&(_, weight)| weight > 0.0),
            );
            // A vertex has four slots: the heaviest four stay, and share the whole weight.
            shares.sort_by(|a, b| b.1.total_cmp(&a.1));
            shares.truncate(4);
            let total: f32 = shares.iter().map(|s| s.1).sum();
            if total <= 0.0 {
                continue;
            }
            let (mut joints, mut weights) = ([0u16; 4], [0.0f32; 4]);
            for (slot, (joint, weight)) in shares.into_iter().enumerate() {
                joints[slot] = joint;
                weights[slot] = weight / total;
            }
            sub.joints[i] = joints;
            sub.weights[i] = weights;
        }
    }
    rig
}

/// The soft rigs of the loaded models, by [`skeleton_key`].
#[cfg_attr(windows, link_section = ".data$live")]
static RIGS: Mutex<Option<HashMap<u64, Arc<SoftRig>>>> = Mutex::new(None);

/// What names a skeleton to a consumer that holds only its parents and bind translations.
fn skeleton_key(parents: &[i16], binds: &[Vec3]) -> u64 {
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    parents.hash(&mut hasher);
    for bind in binds {
        bind.to_array().map(f32::to_bits).hash(&mut hasher);
    }
    hasher.finish()
}

/// Record `rig` for the skeleton with these parents and bind translations (each joint's
/// [`crate::ModelJoint::local_translation`]).
pub(crate) fn register(parents: &[i16], binds: &[Vec3], rig: SoftRig) {
    locked(&RIGS)
        .get_or_insert_with(HashMap::new)
        .insert(skeleton_key(parents, binds), Arc::new(rig));
}

/// The soft bones of the skeleton with these parents and bind translations, when its model was
/// loaded with any.
pub fn soft_rig(parents: &[i16], binds: &[Vec3]) -> Option<Arc<SoftRig>> {
    locked(&RIGS)
        .as_ref()?
        .get(&skeleton_key(parents, binds))
        .cloned()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A bake's bytes from `(kind, stock, move)` rows.
    fn bake(rows: &[(u32, [f32; 3], [f32; 3])]) -> Vec<u8> {
        let mut out = b"RWSH".to_vec();
        out.extend(1u32.to_le_bytes());
        out.extend(2u32.to_le_bytes());
        for kind in 0..2u32 {
            let of_kind: Vec<_> = rows.iter().filter(|r| r.0 == kind).collect();
            out.extend(kind.to_le_bytes());
            out.extend((of_kind.len() as u32).to_le_bytes());
            for (_, at, moved) in of_kind {
                for v in at.iter().chain(moved) {
                    out.extend(v.to_le_bytes());
                }
            }
        }
        out
    }

    #[test]
    fn names_the_playable_female_bodies_only() {
        assert_eq!(
            female_race(Path::new("Character/Human/Female/HumanFemale.m2")),
            Some("human")
        );
        assert_eq!(
            female_race(Path::new(r"character\bloodelf\female\bloodelffemale.m2")),
            Some("bloodelf")
        );
        for other in [
            "Character/Human/Male/HumanMale.m2",
            "Creature/Banshee/HumanFemale.m2",
            "Character/Human/Female/HumanFemaleDeathSkeleton.m2",
        ] {
            assert_eq!(female_race(Path::new(other)), None, "{other}");
        }
    }

    #[test]
    fn a_bake_is_read_and_a_point_moves_as_the_samples_by_it() {
        let back = [-0.05, 0.0, 0.0];
        let shape = Shape::parse(&bake(&[
            (0, [0.0, 0.0, 1.0], back),
            (0, [0.0, 0.01, 1.0], back),
            (1, [0.1, 0.0, 1.5], [0.02, 0.0, 0.0]),
        ]))
        .expect("parses");
        assert_eq!(shape.samples.len(), 3);
        assert!((shape.largest[0] - 0.05).abs() < 1e-6 && (shape.largest[1] - 0.02).abs() < 1e-6);
        // On a sample: its move, in its part alone.
        let on = shape.moved(Vec3::new(0.0, 0.0, 1.0)).expect("on a sample");
        assert!(on[0].distance(Vec3::from_array(back)) < 1e-4 && on[1] == Vec3::ZERO);
        // Just off the skin, as armour is: nearly all of it. Out of reach: none.
        let off = shape.moved(Vec3::new(-0.008, 0.005, 1.0)).expect("near");
        assert!(off[0].x < -0.045, "armour on the skin moved {}", off[0].x);
        assert!(shape.moved(Vec3::new(0.0, 0.0, 1.2)).is_none());
        assert!(Shape::parse(b"nope").is_err());
        assert!(Shape::parse(&bake(&[])[..10]).is_err(), "a truncated file");
    }

    /// Two triangles sharing an edge, all of it reached: each is cut in four, the shared edge
    /// once, and every new vertex carries a whole weight and its ends' attributes.
    #[test]
    fn reached_triangles_are_cut_without_a_crack() {
        let mut positions = vec![
            [0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0],
            [0.0, 0.0, 1.0],
            [0.0, 1.0, 1.0],
        ];
        let mut normals = vec![[-1.0, 0.0, 0.0]; 4];
        let mut uvs = vec![[0.0, 0.0], [1.0, 0.0], [0.0, 1.0], [1.0, 1.0]];
        let mut vertex_colors = Vec::new();
        let mut joints = vec![[1, 0, 0, 0], [2, 0, 0, 0], [1, 0, 0, 0], [2, 0, 0, 0]];
        let mut weights = vec![[1.0, 0.0, 0.0, 0.0]; 4];
        let mut indices = vec![0, 1, 2, 2, 1, 3];
        refine_batch(
            &mut Batch {
                positions: &mut positions,
                normals: &mut normals,
                uvs: &mut uvs,
                vertex_colors: &mut vertex_colors,
                joints: &mut joints,
                weights: &mut weights,
                indices: &mut indices,
            },
            &|_, _| true,
        );
        // Five edges, one of them shared: five new vertices, eight triangles.
        assert_eq!(positions.len(), 9);
        assert_eq!(indices.len(), 8 * 3);
        assert_eq!(
            (normals.len(), uvs.len(), joints.len(), weights.len()),
            (9, 9, 9, 9)
        );
        assert!(
            vertex_colors.is_empty(),
            "a batch without colours gained some"
        );
        assert!(indices.iter().all(|&i| (i as usize) < positions.len()));
        let area: f32 = indices
            .chunks_exact(3)
            .map(|t| {
                let [a, b, c] = [t[0], t[1], t[2]].map(|i| Vec3::from_array(positions[i as usize]));
                (b - a).cross(c - a).length() * 0.5
            })
            .sum();
        assert!((area - 1.0).abs() < 1e-5, "the patch covers {area}");
        // The middle of the edge between the two bones hangs on both.
        let between = positions
            .iter()
            .position(|p| *p == [0.0, 0.5, 0.0])
            .expect("the first edge was cut");
        assert_eq!(weights[between][..2], [0.5, 0.5]);
        assert_eq!(uvs[between], [0.5, 0.0]);
    }

    #[test]
    fn a_rig_is_found_by_its_skeleton() {
        let parents = [-1, 0, 1];
        let binds = [Vec3::ZERO, Vec3::Y, Vec3::new(0.25, 0.5, -1.0)];
        assert!(soft_rig(&parents, &binds[..2]).is_none());
        register(
            &parents,
            &binds,
            SoftRig {
                bones: vec![SoftBone {
                    bone: 2,
                    kind: SoftKind::Chest,
                    radius: 0.1,
                }],
                race: "",
            },
        );
        assert_eq!(
            soft_rig(&parents, &binds).expect("registered").bones[0].bone,
            2
        );
        assert!(
            soft_rig(&parents, &binds[..2]).is_none(),
            "another skeleton"
        );
    }

    #[test]
    fn a_strength_is_kept_per_race_and_part() {
        assert_eq!(strengths("test-race"), [1.0; 2]);
        set_strength("test-race", SoftKind::Chest, 0.5);
        set_strength("test-race", SoftKind::Rear, 9.0);
        assert_eq!(
            strengths("test-race"),
            [2.0, 0.5],
            "clamped to twice the bake"
        );
        assert_eq!(strengths("another-race"), [1.0; 2]);
    }
}
