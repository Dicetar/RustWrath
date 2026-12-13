//! Elden Ring's FXR effect files (format version 5), read losslessly into a generic tree.
//!
//! A file is a tree of nodes; a node holds configs (the reference's "effects") and children; a
//! config holds actions. Every action is kept as the game stores it: its type id, its two field
//! lists (raw 4-byte words: an int or a float, as the action's layout says) and its two property
//! lists (a value over time: a constant, or a keyframed curve, with random and external
//! modifiers). Nothing here knows what an action means: that is the interpreter's
//! ([`super::engine`]), so a newly understood action, field or property is interpreter code.
//!
//! The layout follows the community's research (EvenTorset's `@cccode/fxr`, SoulsFormats FXR),
//! used as reference only. The names of each action's slots are in [`super::layouts`].

#![allow(clippy::needless_range_loop, dead_code)]

use std::collections::HashMap;

/// A property's function (`typeEnumA` bits 4..8).
pub const ZERO: u8 = 0;
pub const ONE: u8 = 1;
pub const CONSTANT: u8 = 2;
pub const STEPPED: u8 = 3;
pub const LINEAR: u8 = 4;
pub const BEZIER: u8 = 5;
pub const HERMITE: u8 = 6;
pub const COMPONENT_HERMITE: u8 = 7;

/// A modifier's type (`typeEnumA` bits 12..14 << 4 | bits 4..8).
pub const MOD_RANDOM_DELTA: u8 = 21;
pub const MOD_RANDOM_RANGE: u8 = 24;
pub const MOD_EXTERNAL_1: u8 = 38;
pub const MOD_EXTERNAL_2: u8 = 39;
pub const MOD_RANDOM_FRACTION: u8 = 53;

/// The names of an action type's slots in Elden Ring (generated, [`super::layouts`]).
#[derive(Clone, Copy, Debug)]
pub struct Layout {
    pub name: &'static str,
    pub fields1: &'static [&'static str],
    pub fields2: &'static [&'static str],
    pub props1: &'static [&'static str],
    pub props2: &'static [&'static str],
}

/// One key of a curve: its time and `components` values, and for a Bézier or Hermite curve
/// its two tangent (or control) values per component.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Key {
    pub t: f32,
    pub v: [f32; 4],
    pub t1: [f32; 4],
    pub t2: [f32; 4],
}

/// A modifier: random variation per particle or emission, or a factor from an external value.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Modifier {
    pub kind: u8,
    /// Raw fields (seeds are ints, the rest floats).
    pub fields: Vec<u32>,
    pub props: Vec<Property>,
}

/// A value over time.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Property {
    pub function: u8,
    /// 1..=4.
    pub components: u8,
    pub looped: bool,
    pub keys: Vec<Key>,
    /// A component Hermite curve: one key list per component (`keys` empty).
    pub split: Vec<Vec<Key>>,
    pub modifiers: Vec<Modifier>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Action {
    pub ty: u16,
    pub fields1: Vec<u32>,
    pub fields2: Vec<u32>,
    pub props1: Vec<Property>,
    pub props2: Vec<Property>,
    pub section10: Vec<Vec<i32>>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Config {
    pub ty: u16,
    pub actions: Vec<Action>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Node {
    pub ty: u16,
    pub configs: Vec<Config>,
    pub actions: Vec<Action>,
    pub children: Vec<Node>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Fxr {
    pub id: i32,
    pub root: Node,
    /// Its states, each the conditions that leave it, checked in order; it starts in the first.
    pub states: Vec<Vec<Condition>>,
}

/// What a state's condition compares.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Operand {
    Literal(f32),
    /// A value the game supplies, by its id ([`EXTERNAL_END`]).
    External(i32),
    /// Seconds in the state.
    StateTime,
    #[default]
    Unknown,
}

/// The external value that turns 1 when the effect is told to end.
pub const EXTERNAL_END: i32 = 0;

/// When `left op right` holds, the effect goes to state `to` (-1: it ends).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Condition {
    /// 0 equal, 1 not equal, 2 less, 3 less or equal.
    pub op: u8,
    pub left: Operand,
    pub right: Operand,
    pub to: i32,
}

impl Condition {
    /// Whether it holds `time` seconds into the state, the effect told to end or not. One that
    /// reads any other external value never does.
    pub fn holds(&self, time: f32, told_to_end: bool) -> bool {
        let value = |o: Operand| match o {
            Operand::Literal(v) => Some(v),
            Operand::StateTime => Some(time),
            Operand::External(EXTERNAL_END) => Some(f32::from(u8::from(told_to_end))),
            _ => None,
        };
        let (Some(a), Some(b)) = (value(self.left), value(self.right)) else {
            return false;
        };
        match self.op {
            0 => a == b,
            1 => a != b,
            2 => a < b,
            _ => a <= b,
        }
    }

    /// The seconds after which it holds by itself, when it waits for a time.
    pub fn after(&self) -> Option<f32> {
        match (self.left, self.right) {
            (Operand::Literal(v), Operand::StateTime) if self.op >= 2 => Some(v),
            _ => None,
        }
    }
}

// ---- reading ----------------------------------------------------------------------------------

struct Reader<'a> {
    data: &'a [u8],
    base: i64,
}

impl Reader<'_> {
    fn u16(&self, off: usize) -> Result<u16, String> {
        self.data
            .get(off..off + 2)
            .map(|b| u16::from_le_bytes([b[0], b[1]]))
            .ok_or_else(|| format!("read past the end at {off:#x}"))
    }

    fn u32(&self, off: usize) -> Result<u32, String> {
        self.data
            .get(off..off + 4)
            .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
            .ok_or_else(|| format!("read past the end at {off:#x}"))
    }

    fn i32(&self, off: usize) -> Result<i32, String> {
        self.u32(off).map(|v| v as i32)
    }

    fn f32(&self, off: usize) -> Result<f32, String> {
        self.u32(off).map(f32::from_bits)
    }

    fn u64(&self, off: usize) -> Result<u64, String> {
        Ok(self.u32(off)? as u64 | (self.u32(off + 4)? as u64) << 32)
    }

    /// A stored pointer as a file offset.
    fn at(&self, ptr: u64) -> Result<usize, String> {
        let off = ptr as i64 - self.base;
        if off < 0 || off as usize > self.data.len() {
            return Err(format!("pointer {ptr:#x} outside the file"));
        }
        Ok(off as usize)
    }

    fn count(&self, off: usize) -> Result<usize, String> {
        let n = self.i32(off)?;
        if !(0..=1 << 20).contains(&n) {
            return Err(format!("count {n} at {off:#x}"));
        }
        Ok(n as usize)
    }

    fn words(&self, ptr: u64, n: usize) -> Result<Vec<u32>, String> {
        if n == 0 {
            return Ok(Vec::new());
        }
        let off = self.at(ptr)?;
        (0..n).map(|i| self.u32(off + i * 4)).collect()
    }

    fn property(&self, off: usize, with_modifiers: bool) -> Result<Property, String> {
        let enum_a = self.u16(off)?;
        let field_count = self.count(off + 8)?;
        let fields_ptr = self.u64(off + 16)?;
        let components = (enum_a & 3) as u8 + 1;
        let function = ((enum_a >> 4) & 0xf) as u8;
        let looped = (enum_a >> 12) & 1 == 1;
        let c = components as usize;
        let fields = self.words(fields_ptr, field_count)?;
        let f = |i: usize| fields.get(i).copied().map_or(0.0, f32::from_bits);
        let mut prop = Property {
            function,
            components,
            looped,
            ..Default::default()
        };
        match function {
            CONSTANT => {
                let mut key = Key::default();
                for i in 0..c {
                    key.v[i] = f(i);
                }
                prop.keys.push(key);
            }
            STEPPED | LINEAR | BEZIER | HERMITE if !fields.is_empty() => {
                let n = fields[0] as usize;
                if n > 4096 {
                    return Err(format!("{n} keys"));
                }
                let times = 1 + 2 * c;
                let values = times + n;
                for i in 0..n {
                    let mut key = Key {
                        t: f(times + i),
                        ..Default::default()
                    };
                    for k in 0..c {
                        key.v[k] = f(values + i * c + k);
                        if function == BEZIER || function == HERMITE {
                            key.t1[k] = f(values + (n + i) * c + k);
                            key.t2[k] = f(values + (2 * n + i) * c + k);
                        }
                    }
                    prop.keys.push(key);
                }
            }
            COMPONENT_HERMITE if !fields.is_empty() => {
                let mut at = 1 + 3 * c;
                for k in 0..c {
                    let n = fields.get(1 + k).copied().unwrap_or(0) as usize;
                    if n > 4096 {
                        return Err(format!("{n} keys"));
                    }
                    let mut keys = Vec::with_capacity(n);
                    for i in 0..n {
                        let mut key = Key {
                            t: f(at + i),
                            ..Default::default()
                        };
                        key.v[0] = f(at + n + i);
                        key.t1[0] = f(at + 2 * n + i);
                        key.t2[0] = f(at + 3 * n + i);
                        keys.push(key);
                    }
                    at += 4 * n;
                    prop.split.push(keys);
                }
            }
            _ => {}
        }
        if with_modifiers {
            let mods_ptr = self.u64(off + 24)?;
            let mod_count = self.count(off + 32)?;
            if mod_count > 0 {
                let base = self.at(mods_ptr)?;
                for m in 0..mod_count {
                    let mo = base + m * 32;
                    let enum_a = self.u16(mo)?;
                    let kind = ((((enum_a >> 12) & 3) << 4) | ((enum_a >> 4) & 0xf)) as u8;
                    let fields = self.count(mo + 8)?;
                    let props = self.count(mo + 12)?;
                    let fptr = self.u64(mo + 16)?;
                    let pptr = self.u64(mo + 24)?;
                    let mut modifier = Modifier {
                        kind,
                        fields: self.words(fptr, fields)?,
                        props: Vec::new(),
                    };
                    if props > 0 {
                        let pbase = self.at(pptr)?;
                        for p in 0..props {
                            modifier.props.push(self.property(pbase + p * 40, false)?);
                        }
                    }
                    prop.modifiers.push(modifier);
                }
            }
        }
        Ok(prop)
    }

    fn action(&self, off: usize) -> Result<Action, String> {
        let ty = self.u16(off)?;
        let f1 = self.count(off + 8)?;
        let s10 = self.count(off + 12)?;
        let p1 = self.count(off + 16)?;
        let f2 = self.count(off + 20)?;
        let p2 = self.count(off + 28)?;
        let fields_ptr = self.u64(off + 32)?;
        let s10_ptr = self.u64(off + 40)?;
        let props_ptr = self.u64(off + 48)?;
        let mut fields = self.words(fields_ptr, f1 + f2)?;
        let fields2 = fields.split_off(f1.min(fields.len()));
        let mut props = Vec::with_capacity(p1 + p2);
        if p1 + p2 > 0 {
            let base = self.at(props_ptr)?;
            for i in 0..p1 + p2 {
                props.push(self.property(base + i * 40, true)?);
            }
        }
        let props2 = props.split_off(p1.min(props.len()));
        let mut section10 = Vec::with_capacity(s10);
        if s10 > 0 {
            let base = self.at(s10_ptr)?;
            for i in 0..s10 {
                let ptr = self.u64(base + i * 16)?;
                let n = self.count(base + i * 16 + 8)?;
                section10.push(self.words(ptr, n)?.into_iter().map(|w| w as i32).collect());
            }
        }
        Ok(Action {
            ty,
            fields1: fields,
            fields2,
            props1: props,
            props2,
            section10,
        })
    }

    fn config(&self, off: usize) -> Result<Config, String> {
        let ty = self.u16(off)?;
        let count = self.count(off + 12)?;
        let ptr = self.u64(off + 24)?;
        let mut actions = Vec::with_capacity(count);
        if count > 0 {
            let base = self.at(ptr)?;
            for i in 0..count {
                actions.push(self.action(base + i * 64)?);
            }
        }
        Ok(Config { ty, actions })
    }

    fn node(&self, off: usize, depth: u32) -> Result<Node, String> {
        let ty = self.u16(off)?;
        let configs = self.count(off + 8)?;
        let actions = self.count(off + 12)?;
        let children = self.count(off + 16)?;
        let c_ptr = self.u64(off + 24)?;
        let a_ptr = self.u64(off + 32)?;
        let n_ptr = self.u64(off + 40)?;
        let mut node = Node {
            ty,
            ..Default::default()
        };
        if configs > 0 {
            let base = self.at(c_ptr)?;
            for i in 0..configs {
                node.configs.push(self.config(base + i * 32)?);
            }
        }
        if actions > 0 {
            let base = self.at(a_ptr)?;
            for i in 0..actions {
                node.actions.push(self.action(base + i * 64)?);
            }
        }
        if children > 0 && depth < 32 {
            let base = self.at(n_ptr)?;
            for i in 0..children {
                node.children.push(self.node(base + i * 48, depth + 1)?);
            }
        }
        Ok(node)
    }
}

impl Reader<'_> {
    fn operand(&self, off: usize) -> Result<Operand, String> {
        let ty = self.u16(off)? as i16;
        let value = |r: &Self| -> Result<usize, String> { r.at(r.u64(off + 16)?) };
        Ok(match ty {
            -4 => Operand::Literal(self.f32(value(self)?)?),
            -3 => Operand::External(self.i32(value(self)?)?),
            -1 => Operand::StateTime,
            _ => Operand::Unknown,
        })
    }

    /// The states: 16 bytes each (zero, condition count, pointer), a condition 96.
    fn states(&self, off: usize, count: usize) -> Result<Vec<Vec<Condition>>, String> {
        let mut out = Vec::new();
        for i in 0..count {
            let n = self.count(off + i * 16 + 4)?;
            let mut state = Vec::new();
            if n > 0 {
                let base = self.at(self.u64(off + i * 16 + 8)?)?;
                for k in 0..n {
                    let at = base + k * 96;
                    state.push(Condition {
                        op: (self.u16(at)? & 3) as u8,
                        to: self.i32(at + 8)?,
                        left: self.operand(at + 16)?,
                        right: self.operand(at + 56)?,
                    });
                }
            }
            out.push(state);
        }
        Ok(out)
    }
}

/// Read an FXR v5 file.
pub fn read(data: &[u8]) -> Result<Fxr, String> {
    if data.len() < 0x30 || &data[..4] != b"FXR\0" {
        return Err("not an FXR".into());
    }
    let r0 = Reader { data, base: 0 };
    let version = r0.u16(6)?;
    if version != 5 {
        return Err(format!("FXR version {version}, expected 5"));
    }
    let id = r0.i32(0x0c)?;
    let state_list = r0.i32(0x10)? as usize;
    let states_off = r0.i32(0x18)? as i64;
    let node_off = r0.i32(0x28)? as usize;
    let states_ptr = r0.u64(state_list + 8)?;
    let reader = Reader {
        data,
        base: states_ptr as i64 - states_off,
    };
    let count = reader.count(state_list + 4)?;
    Ok(Fxr {
        id,
        root: reader.node(node_off, 0)?,
        states: reader.states(states_off as usize, count)?,
    })
}

// ---- evaluating -------------------------------------------------------------------------------

/// A deterministic random number in `0..1` from a seed pair (the particle's and the
/// modifier's), so a particle keeps its variation over its life.
pub fn hash01(a: u32, b: u32) -> f32 {
    let mut x = a.wrapping_mul(0x9e37_79b1) ^ b.wrapping_mul(0x85eb_ca77);
    x ^= x >> 15;
    x = x.wrapping_mul(0x2c1b_3c6d);
    x ^= x >> 12;
    x = x.wrapping_mul(0x297a_2d39);
    x ^= x >> 15;
    (x >> 8) as f32 / (1u32 << 24) as f32
}

/// What a property's modifiers read: the random seed of what it is evaluated for, and the
/// external values the game would supply (by id; unknown ones read as 1).
#[derive(Clone, Copy, Debug, Default)]
pub struct Ctx<'a> {
    pub seed: u32,
    pub externals: Option<&'a HashMap<i32, f32>>,
}

fn segment(keys: &[Key], t: f32, looped: bool) -> Option<(usize, f32)> {
    let last = keys.last()?;
    let mut t = t;
    if looped && last.t > 0.0 {
        t = t.rem_euclid(last.t);
    }
    if keys.len() == 1 || t <= keys[0].t {
        return Some((0, 0.0));
    }
    if t >= last.t {
        return Some((keys.len() - 1, 0.0));
    }
    let i = keys.partition_point(|k| k.t <= t).max(1) - 1;
    let span = keys[i + 1].t - keys[i].t;
    Some((
        i,
        if span > 0.0 {
            (t - keys[i].t) / span
        } else {
            0.0
        },
    ))
}

fn cubic_bezier(p0: f32, p1: f32, p2: f32, p3: f32, x: f32) -> f32 {
    let u = 1.0 - x;
    u * u * u * p0 + 3.0 * u * u * x * p1 + 3.0 * u * x * x * p2 + x * x * x * p3
}

/// The reference's approximation of the game's Hermite curve: the blend between two keys eased
/// by the keys' tangent angles (radians, scaled to 0..1 by π/2).
fn hermite_ease(t1: f32, t2: f32, x: f32) -> f32 {
    let a = (t1 / std::f32::consts::FRAC_PI_2).clamp(-4.0, 4.0);
    let b = (t2 / std::f32::consts::FRAC_PI_2).clamp(-4.0, 4.0);
    let x2 = x * x;
    let x3 = x2 * x;
    (x3 - 2.0 * x2 + x) * a + (-2.0 * x3 + 3.0 * x2) + (x3 - x2) * b
}

fn curve(function: u8, keys: &[Key], looped: bool, t: f32, k: usize) -> f32 {
    let Some((i, x)) = segment(keys, t, looped) else {
        return 0.0;
    };
    let a = &keys[i];
    if x <= 0.0 || i + 1 >= keys.len() {
        return a.v[k];
    }
    let b = &keys[i + 1];
    match function {
        STEPPED => a.v[k],
        BEZIER => cubic_bezier(
            a.v[k],
            a.v[k] + a.t1[k] / 3.0,
            b.v[k] - b.t2[k] / 3.0,
            b.v[k],
            x,
        ),
        HERMITE => a.v[k] + (b.v[k] - a.v[k]) * hermite_ease(a.t1[k], a.t2[k], x),
        _ => a.v[k] + (b.v[k] - a.v[k]) * x,
    }
}

impl Property {
    /// The value at time `t` (seconds of whatever the property's argument is), modifiers
    /// applied, in `components` slots of the returned array (the rest 0).
    pub fn at(&self, t: f32, ctx: Ctx) -> [f32; 4] {
        let c = self.components as usize;
        let mut out = [0.0; 4];
        match self.function {
            ZERO => {}
            ONE => out[..c].fill(1.0),
            COMPONENT_HERMITE => {
                for (k, keys) in self.split.iter().enumerate().take(c) {
                    out[k] = curve(HERMITE, keys, self.looped, t, 0);
                }
            }
            _ => {
                for (k, slot) in out.iter_mut().enumerate().take(c) {
                    *slot = curve(self.function, &self.keys, self.looped, t, k);
                }
            }
        }
        for m in &self.modifiers {
            m.apply(&mut out, c, ctx);
        }
        out
    }

    /// The first component at `t`.
    pub fn scalar(&self, t: f32, ctx: Ctx) -> f32 {
        self.at(t, ctx)[0]
    }

    /// The last key's time (0 for a constant).
    pub fn length(&self) -> f32 {
        let own = self.keys.last().map_or(0.0, |k| k.t);
        self.split
            .iter()
            .filter_map(|keys| keys.last().map(|k| k.t))
            .fold(own, f32::max)
    }
}

impl Modifier {
    fn int(&self, i: usize) -> u32 {
        self.fields.get(i).copied().unwrap_or(0)
    }

    fn float(&self, i: usize) -> f32 {
        f32::from_bits(self.int(i))
    }

    fn apply(&self, out: &mut [f32; 4], c: usize, ctx: Ctx) {
        match self.kind {
            MOD_RANDOM_DELTA => {
                for k in 0..c {
                    let r = hash01(ctx.seed, self.int(k)) * 2.0 - 1.0;
                    out[k] += r * self.float(c + k);
                }
            }
            MOD_RANDOM_RANGE => {
                for k in 0..c {
                    let r = hash01(ctx.seed, self.int(k));
                    let (lo, hi) = (self.float(c + k), self.float(2 * c + k));
                    out[k] += lo + (hi - lo) * r;
                }
            }
            MOD_RANDOM_FRACTION => {
                for k in 0..c {
                    let r = hash01(ctx.seed, self.int(k)) * 2.0 - 1.0;
                    out[k] *= 1.0 + r * self.float(c + k);
                }
            }
            MOD_EXTERNAL_1 | MOD_EXTERNAL_2 => {
                let id = self.int(0) as i32;
                let value = ctx
                    .externals
                    .and_then(|e| e.get(&id).copied())
                    .unwrap_or(1.0);
                if let Some(factor) = self.props.first() {
                    let f = factor.at(value, Ctx::default());
                    for k in 0..c {
                        out[k] *= if factor.components as usize > k {
                            f[k]
                        } else {
                            f[0]
                        };
                    }
                }
            }
            _ => {}
        }
    }
}

impl Action {
    pub fn i1(&self, i: usize, default: i32) -> i32 {
        self.fields1.get(i).map_or(default, |&w| w as i32)
    }

    pub fn f1(&self, i: usize, default: f32) -> f32 {
        self.fields1.get(i).map_or(default, |&w| f32::from_bits(w))
    }

    pub fn i2(&self, i: usize, default: i32) -> i32 {
        self.fields2.get(i).map_or(default, |&w| w as i32)
    }

    pub fn f2(&self, i: usize, default: f32) -> f32 {
        self.fields2.get(i).map_or(default, |&w| f32::from_bits(w))
    }

    pub fn p1(&self, i: usize) -> Option<&Property> {
        self.props1.get(i)
    }

    pub fn p2(&self, i: usize) -> Option<&Property> {
        self.props2.get(i)
    }

    /// The reference's layout for this action type.
    pub fn layout(&self) -> Option<Layout> {
        super::layouts::layout(self.ty)
    }

    /// A property by its layout name (without the `@` argument suffix), in either list.
    pub fn prop(&self, name: &str) -> Option<&Property> {
        let layout = self.layout()?;
        let find = |names: &[&str]| names.iter().position(|n| n.split('@').next() == Some(name));
        if let Some(i) = find(layout.props1) {
            return self.props1.get(i);
        }
        find(layout.props2).and_then(|i| self.props2.get(i))
    }

    /// A field's raw word by its layout name, in either list (`offset.1` for a vector's slot).
    pub fn field(&self, name: &str) -> Option<u32> {
        let layout = self.layout()?;
        if let Some(i) = layout.fields1.iter().position(|n| *n == name) {
            return self.fields1.get(i).copied();
        }
        let i = layout.fields2.iter().position(|n| *n == name)?;
        self.fields2.get(i).copied()
    }

    pub fn int(&self, name: &str, default: i32) -> i32 {
        self.field(name).map_or(default, |w| w as i32)
    }

    pub fn float(&self, name: &str, default: f32) -> f32 {
        self.field(name).map_or(default, f32::from_bits)
    }

    /// A property's value at `t`, or `default` when the action has none by that name.
    pub fn value(&self, name: &str, t: f32, ctx: Ctx, default: f32) -> f32 {
        self.prop(name).map_or(default, |p| p.scalar(t, ctx))
    }

    pub fn vector(&self, name: &str, t: f32, ctx: Ctx, default: [f32; 4]) -> [f32; 4] {
        self.prop(name).map_or(default, |p| {
            let mut v = p.at(t, ctx);
            if p.components == 1 {
                v = [v[0]; 4];
            }
            v
        })
    }
}

impl Config {
    pub fn action(&self, ty: u16) -> Option<&Action> {
        self.actions.iter().find(|a| a.ty == ty)
    }

    pub fn any(&self, types: &[u16]) -> Option<&Action> {
        self.actions.iter().find(|a| types.contains(&a.ty))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn linear(keys: &[(f32, f32)]) -> Property {
        Property {
            function: LINEAR,
            components: 1,
            keys: keys
                .iter()
                .map(|&(t, v)| Key {
                    t,
                    v: [v, 0.0, 0.0, 0.0],
                    ..Default::default()
                })
                .collect(),
            ..Default::default()
        }
    }

    #[test]
    fn a_linear_curve_interpolates_and_holds_its_ends() {
        let p = linear(&[(0.0, 0.0), (1.0, 10.0)]);
        assert_eq!(p.scalar(-1.0, Ctx::default()), 0.0);
        assert!((p.scalar(0.25, Ctx::default()) - 2.5).abs() < 1e-5);
        assert_eq!(p.scalar(2.0, Ctx::default()), 10.0);
    }

    #[test]
    fn a_looped_curve_wraps() {
        let mut p = linear(&[(0.0, 0.0), (1.0, 10.0)]);
        p.looped = true;
        assert!((p.scalar(1.5, Ctx::default()) - 5.0).abs() < 1e-4);
    }

    #[test]
    fn a_random_delta_stays_in_range_and_is_stable_per_seed() {
        let mut p = linear(&[(0.0, 1.0)]);
        p.modifiers.push(Modifier {
            kind: MOD_RANDOM_DELTA,
            fields: vec![7, 0.5f32.to_bits()],
            props: vec![],
        });
        for seed in 0..50 {
            let ctx = Ctx {
                seed,
                ..Default::default()
            };
            let v = p.scalar(0.0, ctx);
            assert!((0.5..=1.5).contains(&v));
            assert_eq!(v, p.scalar(0.3, ctx));
        }
    }

    #[test]
    fn a_condition_waits_for_its_time_or_for_the_end() {
        let timed = Condition {
            op: 3,
            left: Operand::Literal(1.0),
            right: Operand::StateTime,
            to: -1,
        };
        assert!(!timed.holds(0.5, true) && timed.holds(1.0, false));
        assert_eq!(timed.after(), Some(1.0));
        let told = Condition {
            right: Operand::External(EXTERNAL_END),
            ..timed
        };
        assert!(!told.holds(9.0, false) && told.holds(0.0, true));
        assert_eq!(told.after(), None);
        let other = Condition {
            right: Operand::External(2200),
            ..timed
        };
        assert!(!other.holds(9.0, true));
    }

    #[test]
    fn not_an_fxr_is_refused() {
        assert!(read(b"nope").is_err());
    }
}
