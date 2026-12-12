//! The bake's files (`scripts/er_vfx/bake.py`), read into tables: what each Elden Ring clip
//! spawns and when, what each effect draws, how each bullet flies, what each sound plays and
//! where the player model's dummy polys sit.
//!
//! Every file is lines of a keyword and fields; `#` starts a comment. A line the reader does not
//! know is skipped, so an older client reads a newer bake. Lengths are metres and times seconds,
//! as the game has them; the runtime turns them into yards.
//!
//! ```text
//! cues.txt     clip a668_040000                      (the kit row's `source`)
//!              fx <from> <to> <fx id> <dmy>          one-shot effect at a dummy poly
//!              blade <from> <to> <fx id>             effect on the weapon
//!              sound <at> <event>                    s000440560, c102963100
//!              bullet <at> <dmy> <bullet id>
//! effects.txt  fx <id>
//!              emit <billboard|streak|trail|light> key=value ...
//! bullets.txt  bullet <id> key=value ...
//! sounds.txt   sound <event> <tree>                  (media <id> <dB> <cents lo> <cents hi>),
//!                                                    (random ...), (all ...)
//! dummies.txt  dmy <id> <bone|-> <x> <y> <z> [<forward xyz> <up xyz>]
//!                                                    model space: +x left, +y up, -z forward
//! spells.txt   spell <name> <bullet> magic=<id> charged=<bullet> fire=<fx> se=<a,b> hit_se=<a>
//!                                                    a catalyst's or wand's bolt (`SpellRow`)
//! ```

use std::collections::HashMap;

use bevy::math::{Quat, Vec3};

/// One timed thing a clip does.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Cue {
    /// Clip seconds.
    pub at: f32,
    pub kind: CueKind,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) enum CueKind {
    /// Effect `fx` at dummy poly `dmy` until clip second `until`.
    Fx {
        fx: u32,
        dmy: i32,
        until: f32,
    },
    /// Effect `fx` on the weapon until clip second `until`.
    Blade {
        fx: u32,
        until: f32,
    },
    Sound {
        event: String,
    },
    /// Bullet row `bullet` leaves dummy poly `dmy`.
    Bullet {
        dmy: i32,
        bullet: i32,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum EmitKind {
    /// A camera-facing quad.
    Billboard,
    /// An untextured quad stretched along its motion.
    Streak,
    /// A ribbon left behind its anchor.
    Trail,
    /// A point light.
    Light,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Shape {
    Point,
    /// Across the frame's z.
    Disk,
    /// Across the frame's z, `extent` x by y.
    Rect,
    Sphere,
    /// `extent` x by y by z.
    Box,
    /// `radius` around the frame's y (or z), `height` long.
    Cylinder,
    Other,
}

/// Where a part's particles fly (FXR InitialDirection): the shape's own way (a point, disk or
/// rectangle along the frame's z, the rest outward), world up or down, the anchor's north, or the
/// frame's up, down or z.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) enum Direction {
    #[default]
    Shape,
    Up,
    Down,
    North,
    LocalUp,
    LocalDown,
    LocalNorth,
}

impl Direction {
    fn from_code(code: f32) -> Self {
        match code as i32 {
            1 => Direction::Up,
            2 => Direction::Down,
            3 => Direction::North,
            4 => Direction::LocalUp,
            5 => Direction::LocalDown,
            6 => Direction::LocalNorth,
            _ => Direction::Shape,
        }
    }
}

/// Which way a billboard faces (FXR OrientationMode).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) enum Face {
    /// The camera's plane (1, the default) or the camera (6).
    #[default]
    Camera,
    /// The frame's -z: the quad lies in the frame's x-y plane (2, and the world-fixed 0 and 3,
    /// drawn in the frame too: Elden Ring's world axes mean nothing here).
    Frame,
    /// Across the frame's x (5, east): the quad lies in the frame's z-y plane.
    Side,
    /// Turned about world up toward the camera (4).
    Yaw,
    /// Turned about the frame's y toward the camera (7).
    FrameYaw,
}

impl Face {
    fn from_code(code: f32) -> Self {
        match code as i32 {
            0 | 2 | 3 => Face::Frame,
            4 => Face::Yaw,
            5 => Face::Side,
            7 => Face::FrameYaw,
            _ => Face::Camera,
        }
    }
}

/// Which way a trail's width runs (FXR TracerOrientationMode).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) enum TrailAxis {
    /// Across its path (0), level with the ground.
    #[default]
    Travel,
    /// The frame's z (1).
    FrameZ,
    /// World up (2).
    Vertical,
    /// The frame's x (3, its world x; 4 and 5, a cross and a diagonal, are drawn so too).
    FrameX,
}

impl TrailAxis {
    fn from_code(code: f32) -> Self {
        match code as i32 {
            1 => TrailAxis::FrameZ,
            2 => TrailAxis::Vertical,
            3..=5 => TrailAxis::FrameX,
            _ => TrailAxis::Travel,
        }
    }
}

/// One drawn part of an effect, reduced from an FXR config.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Emitter {
    pub kind: EmitKind,
    /// The texture's file stem under `tex/`.
    pub tex: Option<String>,
    pub additive: bool,
    /// Seconds after the effect starts that this part starts.
    pub delay: f32,
    /// How long the part emits; not positive is as long as the effect.
    pub duration: f32,
    /// A particle's life; not positive is as long as the part.
    pub life: f32,
    /// Emits on a period (`interval`, `per` each time, `total` in all, -1 unbounded), else once.
    pub periodic: bool,
    pub interval: f32,
    pub per: u32,
    pub total: i32,
    pub shape: Shape,
    pub radius: f32,
    /// A box's or rectangle's full size, m.
    pub extent: Vec3,
    /// A cylinder's length, m, and whether it stands along the frame's y (else its z).
    pub height: f32,
    pub y_axis: bool,
    /// Launch speed, m/s, along `direction` within `spread` degrees.
    pub speed: f32,
    pub direction: Direction,
    pub spread: f32,
    /// m/s² down.
    pub gravity: f32,
    /// m/s² along the particle's way.
    pub accel: f32,
    /// Particles move with their anchor.
    pub follow: bool,
    /// Offset from the anchor in the anchor's frame, metres.
    pub offset: Vec3,
    /// The part's node frame in the anchor's frame (the FXR node transforms down to it), in the
    /// game's axes: +y up, +z the frame's north.
    pub frame: Quat,
    /// Which way a billboard faces, and its tilt about its own x and y, degrees.
    pub face: Face,
    pub tilt: [f32; 2],
    /// Which way a trail's width runs.
    pub axis: TrailAxis,
    pub columns: u32,
    pub frames: u32,
    /// Roll, degrees, and its rate, degrees a second.
    pub roll: f32,
    pub spin: f32,
    /// `(particle age s, [width, height] m)`.
    pub size: Vec<(f32, [f32; 2])>,
    /// `(particle age s, rgba)`, the colour channels may be over 1 (they glow).
    pub color: Vec<(f32, [f32; 4])>,
    /// A trail's width, m, and how long each point of it stays, s.
    pub width: f32,
    pub segment: f32,
    /// A light's brightness multiplier (its reach is the world lights' own falloff).
    pub power: f32,
}

impl Default for Emitter {
    fn default() -> Self {
        Self {
            kind: EmitKind::Billboard,
            tex: None,
            additive: false,
            delay: 0.0,
            duration: -1.0,
            life: -1.0,
            periodic: false,
            interval: 1.0,
            per: 1,
            total: 1,
            shape: Shape::Point,
            radius: 0.0,
            extent: Vec3::ZERO,
            height: 0.0,
            y_axis: true,
            speed: 0.0,
            direction: Direction::Shape,
            spread: 0.0,
            gravity: 0.0,
            accel: 0.0,
            follow: false,
            offset: Vec3::ZERO,
            frame: Quat::IDENTITY,
            face: Face::Camera,
            tilt: [0.0; 2],
            axis: TrailAxis::Travel,
            columns: 1,
            frames: 1,
            roll: 0.0,
            spin: 0.0,
            size: Vec::new(),
            color: Vec::new(),
            width: 1.0,
            segment: 0.4,
            power: 1.0,
        }
    }
}

/// A bullet row (BulletParam), what the client needs to fly it.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Bullet {
    /// Its flight effect and impact effect, -1 none.
    pub fx: i32,
    pub hit: i32,
    /// m/s, its cap, and its change per second.
    pub speed: f32,
    pub max_speed: f32,
    pub accel: f32,
    /// Seconds (not positive: until `dist`) and metres (not positive: until `life`).
    pub life: f32,
    pub dist: f32,
    pub count: u32,
    /// Degrees: the first bullet's turn off the aim, the step between bullets sideways and up.
    pub angle: f32,
    pub step: f32,
    pub step_up: f32,
    /// Degrees a second it turns toward the target.
    pub homing: f32,
    pub pierce: bool,
    /// The bullet it drops every `every` seconds of flight, and the one it leaves where it ends.
    pub child: i32,
    pub every: f32,
    pub next: i32,
    /// m/s² down.
    pub gravity: f32,
}

/// What a sound event plays.
#[derive(Clone, Debug, PartialEq)]
pub(crate) enum SoundTree {
    /// A recording (`sound/<id>.wav`), its volume in dB and its pitch spread in cents.
    Media {
        id: u32,
        volume_db: f32,
        cents: (f32, f32),
    },
    /// One of these, at random.
    Random(Vec<SoundTree>),
    /// All of these at once.
    All(Vec<SoundTree>),
}

/// A dummy poly of the player model: the bone it rides (empty for the model root), its
/// model-space position and its bind orientation, forward and up (not unit length; an older
/// bake has neither: -z forward, +y up).
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Dummy {
    pub bone: String,
    pub pos: Vec3,
    pub fwd: Vec3,
    pub up: Vec3,
}

/// Everything the bake wrote.
#[derive(Default, Debug)]
pub(crate) struct Tables {
    /// Clip name -> its cues, by time.
    pub cues: HashMap<String, Vec<Cue>>,
    pub effects: HashMap<u32, Vec<Emitter>>,
    pub bullets: HashMap<i32, Bullet>,
    pub sounds: HashMap<String, SoundTree>,
    pub dummies: HashMap<i32, Dummy>,
}

fn lines(text: &str) -> impl Iterator<Item = &str> {
    text.lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
}

fn num<T: std::str::FromStr>(field: Option<&str>) -> Option<T> {
    field?.parse().ok()
}

pub(crate) fn parse_cues(text: &str) -> HashMap<String, Vec<Cue>> {
    let mut out: HashMap<String, Vec<Cue>> = HashMap::new();
    let mut clip: Option<String> = None;
    for line in lines(text) {
        let mut f = line.split_whitespace();
        let cue = match f.next() {
            Some("clip") => {
                clip = f.next().map(str::to_owned);
                continue;
            }
            Some("fx") => (|| {
                let at = num(f.next())?;
                let until = num(f.next())?;
                let fx = num(f.next())?;
                let dmy = num(f.next())?;
                Some(Cue {
                    at,
                    kind: CueKind::Fx { fx, dmy, until },
                })
            })(),
            Some("blade") => (|| {
                let at = num(f.next())?;
                let until = num(f.next())?;
                let fx = num(f.next())?;
                Some(Cue {
                    at,
                    kind: CueKind::Blade { fx, until },
                })
            })(),
            Some("sound") => (|| {
                let at = num(f.next())?;
                let event = f.next()?.to_owned();
                Some(Cue {
                    at,
                    kind: CueKind::Sound { event },
                })
            })(),
            Some("bullet") => (|| {
                let at = num(f.next())?;
                let dmy = num(f.next())?;
                let bullet = num(f.next())?;
                Some(Cue {
                    at,
                    kind: CueKind::Bullet { dmy, bullet },
                })
            })(),
            _ => None,
        };
        if let (Some(clip), Some(cue)) = (clip.as_ref(), cue) {
            out.entry(clip.clone()).or_default().push(cue);
        }
    }
    for cues in out.values_mut() {
        cues.sort_by(|a, b| a.at.total_cmp(&b.at));
    }
    out
}

/// `key=value` fields of a line.
fn pairs<'a>(fields: impl Iterator<Item = &'a str>) -> HashMap<&'a str, &'a str> {
    fields.filter_map(|f| f.split_once('=')).collect()
}

fn floats(value: &str) -> Vec<f32> {
    value.split(',').filter_map(|v| v.parse().ok()).collect()
}

/// `t:a,b;t:a,b` keys.
fn keyed<const N: usize>(value: Option<&&str>) -> Vec<(f32, [f32; N])> {
    let Some(value) = value else {
        return Vec::new();
    };
    value
        .split(';')
        .filter_map(|key| {
            let (t, v) = key.split_once(':')?;
            let v = floats(v);
            let mut out = [0.0; N];
            for (i, slot) in out.iter_mut().enumerate() {
                *slot = *v.get(i).or(v.last())?;
            }
            Some((t.parse().ok()?, out))
        })
        .collect()
}

fn emitter(kind: EmitKind, p: &HashMap<&str, &str>) -> Emitter {
    let f = |k: &str, d: f32| p.get(k).and_then(|v| v.parse().ok()).unwrap_or(d);
    let offset = p.get("off").map(|v| floats(v)).unwrap_or_default();
    let vec3 = |k: &str| {
        let v = p.get(k).map(|v| floats(v)).unwrap_or_default();
        Vec3::new(
            v.first().copied().unwrap_or(0.0),
            v.get(1).copied().unwrap_or(0.0),
            v.get(2).copied().unwrap_or(0.0),
        )
    };
    let frame = p
        .get("q")
        .map(|v| floats(v))
        .filter(|q| q.len() == 4)
        .map(|q| Quat::from_xyzw(q[0], q[1], q[2], q[3]))
        .filter(|q| q.length_squared().is_finite() && q.length_squared() > 1e-12)
        .map(Quat::normalize)
        .unwrap_or(Quat::IDENTITY);
    let tilt = p.get("tilt").map(|v| floats(v)).unwrap_or_default();
    Emitter {
        kind,
        tex: p.get("tex").filter(|t| **t != "-").map(|t| (*t).to_owned()),
        additive: p.get("blend") == Some(&"add"),
        delay: f("delay", 0.0),
        duration: f("dur", -1.0),
        life: f("life", -1.0),
        periodic: p.get("emit") == Some(&"periodic"),
        interval: f("rate", 1.0).max(1.0 / 60.0),
        per: f("per", 1.0).max(1.0) as u32,
        total: f("total", 1.0) as i32,
        shape: match p.get("shape").copied() {
            Some("point") | None => Shape::Point,
            Some("disk") => Shape::Disk,
            Some("rect") => Shape::Rect,
            Some("sphere") => Shape::Sphere,
            Some("box") => Shape::Box,
            Some("cylinder") => Shape::Cylinder,
            Some(_) => Shape::Other,
        },
        radius: f("r", 0.0),
        extent: vec3("box"),
        height: f("h", 0.0),
        y_axis: f("yaxis", 1.0) != 0.0,
        speed: f("speed", 0.0),
        direction: Direction::from_code(f("dir", 0.0)),
        spread: f("spread", 0.0),
        gravity: f("gravity", 0.0),
        accel: f("accel", 0.0),
        follow: f("follow", 0.0) != 0.0,
        offset: Vec3::new(
            offset.first().copied().unwrap_or(0.0),
            offset.get(1).copied().unwrap_or(0.0),
            offset.get(2).copied().unwrap_or(0.0),
        ),
        frame,
        face: Face::from_code(f("face", 1.0)),
        tilt: [
            tilt.first().copied().unwrap_or(0.0),
            tilt.get(1).copied().unwrap_or(0.0),
        ],
        axis: TrailAxis::from_code(f("axis", 0.0)),
        columns: f("cols", 1.0).max(1.0) as u32,
        frames: f("frames", 1.0).max(1.0) as u32,
        roll: f("rot", 0.0),
        spin: f("spin", 0.0),
        size: keyed(p.get("size")),
        color: keyed(p.get("color")),
        width: f("width", 1.0),
        segment: f("seg", 0.4).max(0.02),
        power: f("power", 1.0),
    }
}

pub(crate) fn parse_effects(text: &str) -> HashMap<u32, Vec<Emitter>> {
    let mut out: HashMap<u32, Vec<Emitter>> = HashMap::new();
    let mut current: Option<u32> = None;
    for line in lines(text) {
        let mut f = line.split_whitespace();
        match f.next() {
            Some("fx") => current = num(f.next()),
            Some("emit") => {
                let kind = match f.next() {
                    Some("billboard") => EmitKind::Billboard,
                    Some("streak") => EmitKind::Streak,
                    Some("trail") => EmitKind::Trail,
                    Some("light") => EmitKind::Light,
                    _ => continue,
                };
                if let Some(fx) = current {
                    out.entry(fx).or_default().push(emitter(kind, &pairs(f)));
                }
            }
            _ => {}
        }
    }
    out
}

pub(crate) fn parse_bullets(text: &str) -> HashMap<i32, Bullet> {
    let mut out = HashMap::new();
    for line in lines(text) {
        let mut f = line.split_whitespace();
        if f.next() != Some("bullet") {
            continue;
        }
        let Some(id) = num::<i32>(f.next()) else {
            continue;
        };
        let p = pairs(f);
        let g = |k: &str, d: f32| p.get(k).and_then(|v| v.parse().ok()).unwrap_or(d);
        // An id has more digits than an `f32` holds.
        let row = |k: &str| num::<i32>(p.get(k).copied()).unwrap_or(-1);
        out.insert(
            id,
            Bullet {
                fx: row("fx"),
                hit: row("hit"),
                speed: g("speed", 10.0),
                max_speed: g("max", 0.0),
                accel: g("accel", 0.0),
                life: g("life", -1.0),
                dist: g("dist", 0.0),
                count: g("count", 1.0).clamp(1.0, 32.0) as u32,
                angle: g("angle", 0.0),
                step: g("step", 0.0),
                step_up: g("stepx", 0.0),
                homing: g("homing", 0.0),
                pierce: g("pierce", 0.0) != 0.0,
                child: row("child"),
                every: g("every", 0.0),
                next: row("next"),
                gravity: g("gravity", 0.0),
            },
        );
    }
    out
}

/// One s-expression node: `(media 1 -3 0 0)` or `(random (...) (...))`.
fn sound_tree(tokens: &mut std::iter::Peekable<impl Iterator<Item = String>>) -> Option<SoundTree> {
    if tokens.next()? != "(" {
        return None;
    }
    let head = tokens.next()?;
    let tree = match head.as_str() {
        "media" => {
            // Whole, not through `f32`: an id has more digits than one holds.
            let id = tokens.next()?.parse().ok()?;
            let mut n = || tokens.next().and_then(|t| t.parse::<f32>().ok());
            let volume_db = n()?;
            let lo = n()?;
            let hi = n()?;
            SoundTree::Media {
                id,
                volume_db,
                cents: (lo, hi),
            }
        }
        "random" | "all" => {
            let mut kids = Vec::new();
            while tokens.peek().is_some_and(|t| t == "(") {
                kids.push(sound_tree(tokens)?);
            }
            if head == "random" {
                SoundTree::Random(kids)
            } else {
                SoundTree::All(kids)
            }
        }
        _ => return None,
    };
    (tokens.next()? == ")").then_some(tree)
}

pub(crate) fn parse_sounds(text: &str) -> HashMap<String, SoundTree> {
    let mut out = HashMap::new();
    for line in lines(text) {
        let Some(rest) = line.strip_prefix("sound ") else {
            continue;
        };
        let Some((event, tree)) = rest.trim().split_once(' ') else {
            continue;
        };
        let spaced = tree.replace('(', " ( ").replace(')', " ) ");
        let mut tokens = spaced
            .split_whitespace()
            .map(str::to_owned)
            .collect::<Vec<_>>()
            .into_iter()
            .peekable();
        if let Some(tree) = sound_tree(&mut tokens) {
            out.insert(event.to_owned(), tree);
        }
    }
    out
}

pub(crate) fn parse_dummies(text: &str) -> HashMap<i32, Dummy> {
    let mut out = HashMap::new();
    for line in lines(text) {
        let mut f = line.split_whitespace();
        if f.next() != Some("dmy") {
            continue;
        }
        let (Some(id), Some(bone)) = (num::<i32>(f.next()), f.next()) else {
            continue;
        };
        let (Some(x), Some(y), Some(z)) = (num(f.next()), num(f.next()), num(f.next())) else {
            continue;
        };
        let rest: Vec<f32> = f.filter_map(|v| v.parse().ok()).collect();
        let (fwd, up) = if rest.len() >= 6 {
            (
                Vec3::new(rest[0], rest[1], rest[2]),
                Vec3::new(rest[3], rest[4], rest[5]),
            )
        } else {
            (Vec3::NEG_Z, Vec3::Y)
        };
        out.insert(
            id,
            Dummy {
                bone: if bone == "-" {
                    String::new()
                } else {
                    bone.to_owned()
                },
                pos: Vec3::new(x, y, z),
                fwd,
                up,
            },
        );
    }
    out
}

benilla_app::live_state! {
    /// A spell the catalyst or a wand casts as (MagicParam): the bullet its bolt flies, its
    /// charged bolt's (-1 none), the effect at the hand as it leaves (-1 none), and the sound
    /// events of its launch and its impact.
    #[derive(Clone, Debug, Default, PartialEq)]
    pub(crate) struct SpellRow {
        pub name: String,
        pub bullet: i32,
        pub charged: i32,
        pub fire: i32,
        pub launch_sounds: Vec<String>,
        pub hit_sounds: Vec<String>,
    }
}

/// `spells.txt`: `spell <name> <bullet> magic=<id> charged=<bullet> fire=<fx> se=<a,b> hit_se=<a>`
/// (`-` for no sounds).
pub(crate) fn parse_spells(text: &str) -> Vec<SpellRow> {
    let list = |v: Option<&&str>| -> Vec<String> {
        v.filter(|v| **v != "-")
            .map(|v| {
                v.split(',')
                    .filter(|s| !s.is_empty())
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default()
    };
    let mut out = Vec::new();
    for line in lines(text) {
        let mut f = line.split_whitespace();
        if f.next() != Some("spell") {
            continue;
        }
        let (Some(name), Some(bullet)) = (f.next(), num::<i32>(f.next())) else {
            continue;
        };
        let p = pairs(f);
        let int = |k: &str| p.get(k).and_then(|v| v.parse().ok()).unwrap_or(-1);
        out.push(SpellRow {
            name: name.to_owned(),
            bullet,
            charged: int("charged"),
            fire: int("fire"),
            launch_sounds: list(p.get("se")),
            hit_sounds: list(p.get("hit_se")),
        });
    }
    out
}

impl SoundTree {
    /// The recordings to play now, `(id, dB, cents)`: one child of a random node (`pick` in
    /// `0..1` chooses it), every child of an all node.
    pub(crate) fn pick(&self, pick: &mut impl FnMut() -> f32, out: &mut Vec<(u32, f32, f32)>) {
        match self {
            SoundTree::Media {
                id,
                volume_db,
                cents,
            } => {
                let cents = cents.0 + (cents.1 - cents.0) * pick();
                out.push((*id, *volume_db, cents));
            }
            SoundTree::Random(kids) => {
                if !kids.is_empty() {
                    let i = ((pick() * kids.len() as f32) as usize).min(kids.len() - 1);
                    kids[i].pick(pick, out);
                }
            }
            SoundTree::All(kids) => {
                for kid in kids {
                    kid.pick(pick, out);
                }
            }
        }
    }
}

/// The value of `keys` at `t`, linear between keys and held past the ends; `fallback` with none.
pub(crate) fn sample<const N: usize>(
    keys: &[(f32, [f32; N])],
    t: f32,
    fallback: [f32; N],
) -> [f32; N] {
    let Some(first) = keys.first() else {
        return fallback;
    };
    if t <= first.0 {
        return first.1;
    }
    for pair in keys.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        if t < b.0 {
            let span = b.0 - a.0;
            let f = if span > 0.0 { (t - a.0) / span } else { 0.0 };
            let mut out = a.1;
            for (i, v) in out.iter_mut().enumerate() {
                *v += (b.1[i] - a.1[i]) * f;
            }
            return out;
        }
    }
    keys[keys.len() - 1].1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cues_read_by_clip_and_time() {
        let cues = parse_cues(
            "# header\nclip a668_040000\nbullet 1.5 80 2061\nfx 0.6667 1.1667 440560 20\n\
             sound 0.5333 s000440562\nblade 1.4667 1.5667 401002\nnonsense 1 2\nclip a650_040000\n\
             fx 0.33 1.1 523040 901\n",
        );
        let vs = &cues["a668_040000"];
        assert_eq!(vs.len(), 4);
        assert_eq!(
            vs[0].kind,
            CueKind::Sound {
                event: "s000440562".into()
            }
        );
        assert_eq!(
            vs[1].kind,
            CueKind::Fx {
                fx: 440560,
                dmy: 20,
                until: 1.1667
            }
        );
        assert_eq!(
            vs[3].kind,
            CueKind::Bullet {
                dmy: 80,
                bullet: 2061
            }
        );
        assert_eq!(cues["a650_040000"].len(), 1);
    }

    #[test]
    fn spells_read_their_bullet_effects_and_sounds() {
        let spells = parse_spells(
            "# header\nspell glintstone_pebble 10400000 magic=4000 charged=10400099 fire=523001 \
             se=s000523004 hit_se=-\nspell heal 10642100 magic=6421 charged=-1 fire=525001 se=- \
             hit_se=-\nspell broken\n",
        );
        assert_eq!(spells.len(), 2);
        assert_eq!(spells[0].name, "glintstone_pebble");
        assert_eq!(spells[0].bullet, 10400000);
        assert_eq!(spells[0].charged, 10400099);
        assert_eq!(spells[0].fire, 523001);
        assert_eq!(spells[0].launch_sounds, vec!["s000523004".to_owned()]);
        assert!(spells[0].hit_sounds.is_empty());
        assert_eq!(spells[1].charged, -1);
    }

    #[test]
    fn effects_read_their_emitters() {
        let fx = parse_effects(
            "fx 440562\nemit trail tex=s26041_a blend=add delay=0 dur=-0.0333 life=-0.0333 \
             emit=one rate=0 per=1 total=1 shape=point r=0 speed=0 spread=0 gravity=0 follow=0 \
             off=0,0,0 width=2 seg=0.4 color=0:5,5,5,2.5\n\
             emit billboard tex=s34020_a blend=alpha delay=0.1 dur=-1 life=0.6 emit=periodic \
             rate=0.0667 per=1 total=-1 shape=disk r=0.5 speed=3 spread=10 gravity=0 follow=1 \
             off=0,0.1,0 cols=4 frames=16 rot=90 spin=0 size=0:0.35,0.12;0.6:0.87,0.12 \
             color=0:1,1,1,0.5;0.6:1,1,1,0\n",
        );
        let e = &fx[&440562];
        assert_eq!(e.len(), 2);
        assert_eq!(e[0].kind, EmitKind::Trail);
        assert!(e[0].additive);
        assert_eq!(e[0].width, 2.0);
        assert_eq!(e[0].color, vec![(0.0, [5.0, 5.0, 5.0, 2.5])]);
        assert_eq!(e[1].shape, Shape::Disk);
        assert!(e[1].periodic && e[1].follow && !e[1].additive);
        assert_eq!((e[1].columns, e[1].frames), (4, 16));
        assert_eq!(e[1].size.len(), 2);
        assert_eq!(e[1].offset, Vec3::new(0.0, 0.1, 0.0));
        assert_eq!(e[1].total, -1);
        // An older bake: no frame, the camera's plane, the shape's own direction.
        assert_eq!(e[1].frame, Quat::IDENTITY);
        assert_eq!(e[1].face, Face::Camera);
        assert_eq!(e[1].direction, Direction::Shape);
        let fx = parse_effects(
            "fx 1\nemit billboard tex=a blend=add shape=box box=0,0,1 dir=6 face=2 tilt=90,0 \
             q=0,0.7071068,0,0.7071068 accel=2\nemit trail tex=b axis=1\n",
        );
        let e = &fx[&1];
        assert_eq!(e[0].shape, Shape::Box);
        assert_eq!(e[0].extent, Vec3::new(0.0, 0.0, 1.0));
        assert_eq!(e[0].direction, Direction::LocalNorth);
        assert_eq!(e[0].face, Face::Frame);
        assert_eq!(e[0].tilt, [90.0, 0.0]);
        assert_eq!(e[0].accel, 2.0);
        assert!((e[0].frame * Vec3::Z - Vec3::X).length() < 1e-5);
        assert_eq!(e[1].axis, TrailAxis::FrameZ);
    }

    #[test]
    fn bullets_sounds_and_dummies_read() {
        let b = parse_bullets(
            "bullet 2061 fx=440563 hit=-1 speed=40.5 max=40.5 accel=0 life=0.44 dist=10 count=1 \
             angle=0 step=0 stepx=0 homing=0 radius=0.15 pierce=1 child=200002074 every=0.05 next=-1 \
             gravity=0\n",
        );
        assert_eq!(b[&2061].fx, 440563);
        assert!(b[&2061].pierce);
        assert_eq!(b[&2061].child, 200002074);
        let s = parse_sounds(
            "sound s000440562 (all (media 657220531 -6 -150 150) (random (media 1 -3 0 0) (media 2 -3 0 0)))\n",
        );
        let mut out = Vec::new();
        let mut zero = || 0.0;
        s["s000440562"].pick(&mut zero, &mut out);
        assert_eq!(out, vec![(657220531, -6.0, -150.0), (1, -3.0, 0.0)]);
        let d = parse_dummies(
            "dmy 80 - 0 1.1712 -0.77\ndmy 20 R_Weapon -0.5883 0.9563 0.0228 0.1 -0.1 0 0 0 0.07\n",
        );
        assert_eq!(d[&80].bone, "");
        assert_eq!(d[&80].fwd, Vec3::NEG_Z);
        assert_eq!(d[&20].bone, "R_Weapon");
        assert_eq!(d[&20].fwd, Vec3::new(0.1, -0.1, 0.0));
        assert_eq!(d[&20].up, Vec3::new(0.0, 0.0, 0.07));
    }

    #[test]
    fn keys_sample_linearly_and_hold() {
        let k = [(0.0, [0.0, 2.0]), (1.0, [1.0, 4.0])];
        assert_eq!(sample(&k, -1.0, [9.0; 2]), [0.0, 2.0]);
        assert_eq!(sample(&k, 0.5, [9.0; 2]), [0.5, 3.0]);
        assert_eq!(sample(&k, 2.0, [9.0; 2]), [1.0, 4.0]);
        assert_eq!(sample::<2>(&[], 0.5, [9.0; 2]), [9.0, 9.0]);
    }
}
