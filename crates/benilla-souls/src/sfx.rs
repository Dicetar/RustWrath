//! Server-described effects: custom looks for alchemy and enchant effects that no stock spell
//! visual shows (an area's edge, the units an effect can act on, a strand between two units).
//!
//! The server describes an effect as a line of text and the client draws it, so a new look is a
//! server change alone. Lines come as addon whispers to oneself under the prefix `RWSFX`
//! (`integrations/ale/rustwrath_sfx.lua`); the core's chat handler puts their bodies in the live
//! store ([`INBOX`]) and [`receive`] reads them, TAB-separated:
//!
//! ```text
//! RING   <id> <unit|0> <x> <y> <z> <radius> <rrggbb> <seconds> <posts>
//! MARK   <id> <unit> <rrggbb> <seconds>
//! STRAND <id> <from unit> <to unit|0> <rrggbb> <seconds> <count>
//! BURST  <id> <unit|0> <x> <y> <z> <rrggbb> <seconds> <count>
//! OFF    <id>
//! CLEAR
//! ```
//!
//! - **Ring**: a circle on the ground, at a unit's feet (it follows the unit) or at a world
//!   point; `posts` upright stalks stand round it (a bamboo fence).
//! - **Mark**: a small turning ring under a unit: "this one can be acted on".
//! - **Strand**: `count` swaying lines from one unit to another, or, with no second unit,
//!   rising from the first and waving about it.
//! - **Burst**: `count` streaks thrown out from a point and falling.
//!
//! A line with an id already shown replaces it. Positions are the server's (WoW axes), units
//! their GUIDs. Everything fades over its last half second. Effects are drawn in any combat
//! mode: they are the world's, not Souls combat's.
//!
//! Drawn with gizmo lines, as the fishing line and the bowstring are: no assets, and nothing a
//! live patch cannot take. The state is in the live store for the same reason.

use std::f32::consts::{PI, TAU};

use bevy::prelude::*;

use crate::net::Guid;

/// The live-store name of the unread lines, which the core's chat handler fills
/// (`souls::tap_addon`).
const INBOX: &str = benilla_app::souls::server::SFX_INBOX;
/// The live-store name of the effects being drawn.
const ITEMS: &str = "souls.sfx.items";
/// No more effects than this are kept; the oldest go first.
const MAX_ITEMS: usize = 96;
/// An effect lasts at most this long, seconds, whatever the server asks.
const MAX_SECONDS: f32 = 600.0;
/// Effects fade over their last moments, seconds.
const FADE_SECONDS: f32 = 0.5;
/// Lines are drawn this far above the ground or the feet, yards, to clear the terrain.
const LIFT: f32 = 0.12;

const RING: u8 = 0;
const MARK: u8 = 1;
const STRAND: u8 = 2;
const BURST: u8 = 3;

benilla_app::live_state! {
    /// One effect being drawn.
    #[derive(Clone, Debug, PartialEq)]
    pub(super) struct Sfx {
        id: String,
        kind: u8,
        /// The unit it is anchored to (a GUID), or 0 for the world point `pos`.
        unit: u64,
        /// A strand's far end (a GUID), or 0.
        other: u64,
        /// The world point, Bevy axes.
        pos: Vec3,
        radius: f32,
        /// `0xRRGGBB`.
        color: u32,
        born: f32,
        until: f32,
        /// Posts, strands or streaks.
        count: u32,
    }
}

/// What one line asks for.
#[derive(Debug, PartialEq)]
enum Line {
    Show(Sfx),
    Off(String),
    Clear,
}

fn number<T: std::str::FromStr>(field: Option<&str>) -> Option<T> {
    field?.trim().parse().ok()
}

fn seconds(field: Option<&str>) -> Option<f32> {
    number::<f32>(field)
        .filter(|s| s.is_finite() && *s > 0.0)
        .map(|s| s.min(MAX_SECONDS))
}

fn color(field: Option<&str>) -> Option<u32> {
    u32::from_str_radix(field?.trim(), 16)
        .ok()
        .filter(|c| *c <= 0xff_ffff)
}

/// A server point (WoW axes) in the world's (Bevy) axes.
fn point<'a>(fields: &mut impl Iterator<Item = &'a str>) -> Option<Vec3> {
    let x = number::<f32>(fields.next())?;
    let y = number::<f32>(fields.next())?;
    let z = number::<f32>(fields.next())?;
    (x.is_finite() && y.is_finite() && z.is_finite())
        .then(|| benilla_assets::coords::wow_to_bevy([x, y, z]))
}

/// Parse one line's body at time `now` (seconds on the app clock).
fn parse(line: &str, now: f32) -> Option<Line> {
    let mut fields = line.split('\t');
    let word = fields.next()?;
    if word == "CLEAR" {
        return Some(Line::Clear);
    }
    let id = fields.next().filter(|id| !id.is_empty())?.to_string();
    let blank = Sfx {
        id: id.clone(),
        kind: RING,
        unit: 0,
        other: 0,
        pos: Vec3::ZERO,
        radius: 0.0,
        color: 0xff_ffff,
        born: now,
        until: now,
        count: 0,
    };
    let sfx = match word {
        "OFF" => return Some(Line::Off(id)),
        "RING" => {
            let unit = number::<u64>(fields.next())?;
            let pos = point(&mut fields)?;
            let radius = number::<f32>(fields.next()).filter(|r| *r > 0.0 && *r <= 100.0)?;
            Sfx {
                kind: RING,
                unit,
                pos,
                radius,
                color: color(fields.next())?,
                until: now + seconds(fields.next())?,
                count: number::<u32>(fields.next()).unwrap_or(0).min(64),
                ..blank
            }
        }
        "MARK" => Sfx {
            kind: MARK,
            unit: number::<u64>(fields.next()).filter(|unit| *unit != 0)?,
            color: color(fields.next())?,
            until: now + seconds(fields.next())?,
            ..blank
        },
        "STRAND" => Sfx {
            kind: STRAND,
            unit: number::<u64>(fields.next()).filter(|unit| *unit != 0)?,
            other: number::<u64>(fields.next())?,
            color: color(fields.next())?,
            until: now + seconds(fields.next())?,
            count: number::<u32>(fields.next()).unwrap_or(3).clamp(1, 12),
            ..blank
        },
        "BURST" => {
            let unit = number::<u64>(fields.next())?;
            let pos = point(&mut fields)?;
            Sfx {
                kind: BURST,
                unit,
                pos,
                color: color(fields.next())?,
                until: now + seconds(fields.next())?,
                count: number::<u32>(fields.next()).unwrap_or(12).clamp(1, 48),
                ..blank
            }
        }
        _ => return None,
    };
    Some(Line::Show(sfx))
}

/// Apply `lines` to `items` at `now`, and drop what has run out.
fn apply(items: &mut Vec<Sfx>, lines: &[String], now: f32) {
    for line in lines {
        match parse(line, now) {
            Some(Line::Clear) => items.clear(),
            Some(Line::Off(id)) => items.retain(|item| item.id != id),
            Some(Line::Show(sfx)) => {
                items.retain(|item| item.id != sfx.id);
                items.push(sfx);
            }
            None => debug!("sfx: a line that does not read: {line:?}"),
        }
    }
    items.retain(|item| item.until > now);
    if items.len() > MAX_ITEMS {
        let extra = items.len() - MAX_ITEMS;
        items.drain(..extra);
    }
}

/// Read the server's new lines into the effects being drawn.
pub(super) fn receive(time: Res<Time>) {
    let lines = benilla_app::live::with_var::<Vec<String>, _>(INBOX, std::mem::take);
    let now = time.elapsed_secs();
    benilla_app::live::with_var::<Vec<Sfx>, _>(ITEMS, |items| {
        if !lines.is_empty() || items.iter().any(|item| item.until <= now) {
            apply(items, &lines, now);
        }
    });
}

/// A stable number in `0..1` from an effect's id and an index: each strand and streak keeps its
/// own shape from frame to frame.
fn noise(id: &str, index: u32) -> f32 {
    let mut hash = 0x811c_9dc5_u32 ^ index.wrapping_mul(0x9e37_79b9);
    for byte in id.bytes() {
        hash = (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193);
    }
    hash ^= hash >> 15;
    (hash & 0xffff) as f32 / 65535.0
}

fn tint(color: u32, alpha: f32) -> Color {
    let channel = |shift: u32| ((color >> shift) & 0xff) as f32 / 255.0;
    Color::srgba(channel(16), channel(8), channel(0), alpha.clamp(0.0, 1.0))
}

/// A circle of `radius` on the ground plane round `centre`, starting at angle `turn`, covering
/// `share` of the way round.
fn arc(centre: Vec3, radius: f32, turn: f32, share: f32) -> impl Iterator<Item = Vec3> {
    let segments = ((radius * 10.0) as usize).clamp(16, 96);
    (0..=segments).map(move |i| {
        let angle = turn + TAU * share * i as f32 / segments as f32;
        centre + Vec3::new(angle.cos() * radius, 0.0, angle.sin() * radius)
    })
}

fn draw_ring(gizmos: &mut Gizmos, sfx: &Sfx, at: Vec3, now: f32, alpha: f32) {
    let centre = at + Vec3::Y * LIFT;
    let main = tint(sfx.color, alpha);
    gizmos.linestrip(arc(centre, sfx.radius, 0.0, 1.0), main);
    gizmos.linestrip(
        arc(centre, (sfx.radius - 0.12).max(0.05), 0.0, 1.0),
        tint(sfx.color, alpha * 0.6),
    );
    // A slow pulse just inside the edge, so a still ring reads as alive.
    let pulse = 0.5 + 0.5 * (now * 1.6).sin();
    gizmos.linestrip(
        arc(
            centre,
            (sfx.radius - 0.3 - 0.25 * pulse).max(0.05),
            0.0,
            1.0,
        ),
        tint(sfx.color, alpha * 0.35 * (1.0 - pulse * 0.5)),
    );
    // Bamboo: jointed stalks standing round the ring, leaning a little, each its own height.
    for post in 0..sfx.count {
        let angle = TAU * (post as f32 + noise(&sfx.id, post) * 0.5) / sfx.count as f32;
        let outward = Vec3::new(angle.cos(), 0.0, angle.sin());
        let foot = centre + outward * sfx.radius - Vec3::Y * 1.0;
        let height = 3.2 + noise(&sfx.id, post + 100) * 1.4;
        let lean = outward * (noise(&sfx.id, post + 200) - 0.5) * 0.5
            + Vec3::new(-outward.z, 0.0, outward.x) * (noise(&sfx.id, post + 300) - 0.5) * 0.5;
        let top = foot + Vec3::Y * height + lean;
        gizmos.line(foot, top, main);
        // The joints, and two leaves off the top.
        let joints = (height / 0.6) as u32;
        let across = Vec3::new(-outward.z, 0.0, outward.x) * 0.07;
        for joint in 1..joints {
            let node = foot.lerp(top, joint as f32 / joints as f32);
            gizmos.line(node - across, node + across, main);
        }
        let leaf = (outward * 0.35 + Vec3::Y * 0.2) * (0.8 + noise(&sfx.id, post + 400) * 0.5);
        gizmos.line(top, top + leaf, tint(sfx.color, alpha * 0.8));
        gizmos.line(
            top - Vec3::Y * 0.3,
            top - Vec3::Y * 0.3 - leaf * 0.8 + Vec3::Y * 0.3,
            tint(sfx.color, alpha * 0.8),
        );
    }
}

fn draw_mark(gizmos: &mut Gizmos, sfx: &Sfx, at: Vec3, now: f32, alpha: f32) {
    let centre = at + Vec3::Y * LIFT;
    let turn = (now - sfx.born) * 1.8;
    // Three turning arcs and a thin full ring inside them.
    for part in 0..3 {
        gizmos.linestrip(
            arc(centre, 0.85, turn + TAU * part as f32 / 3.0, 0.22),
            tint(sfx.color, alpha),
        );
    }
    gizmos.linestrip(arc(centre, 0.65, 0.0, 1.0), tint(sfx.color, alpha * 0.45));
}

fn draw_strands(
    gizmos: &mut Gizmos,
    sfx: &Sfx,
    from: Vec3,
    to: Option<Vec3>,
    now: f32,
    alpha: f32,
) {
    const POINTS: usize = 14;
    let root = from + Vec3::Y * 1.5;
    for strand in 0..sfx.count {
        let seed = noise(&sfx.id, strand);
        let phase = now * (2.2 + seed * 1.6) + seed * TAU;
        let around = TAU * (strand as f32 + seed * 0.6) / sfx.count as f32;
        let side = Vec3::new(around.cos(), 0.0, around.sin());
        let tip = match to {
            // A lash: to the other unit's body.
            Some(other) => other + Vec3::Y * 1.0,
            // Idle: out and down from the head, the tip swaying.
            None => {
                root + side * (1.3 + 0.35 * phase.sin())
                    + Vec3::Y * (-0.5 + 0.3 * (phase * 0.7).cos())
            }
        };
        let span = tip - root;
        let across = span.cross(Vec3::Y).try_normalize().unwrap_or(Vec3::X);
        gizmos.linestrip(
            (0..=POINTS).map(|i| {
                let t = i as f32 / POINTS as f32;
                // A wave that is still at both ends, wider in the middle.
                let swell = (PI * t).sin();
                let wave = (phase + t * 7.0 + strand as f32).sin() * 0.22 * swell;
                let sag = Vec3::Y * (-0.35 * swell * (0.5 + seed));
                root + span * t + across * wave + sag
            }),
            tint(sfx.color, alpha * (0.65 + 0.35 * seed)),
        );
    }
}

fn draw_burst(gizmos: &mut Gizmos, sfx: &Sfx, at: Vec3, now: f32, alpha: f32) {
    let age = now - sfx.born;
    let life = (sfx.until - sfx.born).max(0.05);
    let origin = at + Vec3::Y * 1.0;
    for streak in 0..sfx.count {
        let angle = TAU * noise(&sfx.id, streak);
        let rise = 1.5 + 3.5 * noise(&sfx.id, streak + 50);
        let speed = 2.0 + 3.0 * noise(&sfx.id, streak + 100);
        let velocity = Vec3::new(angle.cos() * speed, rise, angle.sin() * speed);
        // Thrown and falling: where it is now, and where it was a moment ago.
        let place = |t: f32| origin + velocity * t - Vec3::Y * (4.9 * t * t);
        let head = place(age);
        let tail = place((age - 0.07).max(0.0));
        gizmos.line(
            tail,
            head,
            tint(sfx.color, alpha * (1.0 - age / life).max(0.0)),
        );
    }
}

/// Draw every effect whose anchor is in sight.
pub(super) fn draw(time: Res<Time>, units: Query<(&Guid, &GlobalTransform)>, mut gizmos: Gizmos) {
    let items = benilla_app::live::var(ITEMS, Vec::<Sfx>::new());
    if items.is_empty() {
        return;
    }
    let now = time.elapsed_secs();
    let unit_at = |guid: u64| {
        units
            .iter()
            .find(|(unit, _)| unit.0 == guid)
            .map(|(_, at)| at.translation())
    };
    for sfx in &items {
        if sfx.until <= now {
            continue;
        }
        let alpha = ((sfx.until - now) / FADE_SECONDS).min(1.0);
        // A unit not streamed to us has nothing drawn on it.
        let at = if sfx.unit == 0 {
            Some(sfx.pos)
        } else {
            unit_at(sfx.unit)
        };
        let Some(at) = at else {
            continue;
        };
        match sfx.kind {
            RING => draw_ring(&mut gizmos, sfx, at, now, alpha),
            MARK => draw_mark(&mut gizmos, sfx, at, now, alpha),
            STRAND => {
                // A lash whose far end is out of sight is not drawn at all.
                let to = (sfx.other != 0).then(|| unit_at(sfx.other));
                match to {
                    Some(None) => {}
                    Some(Some(other)) => {
                        draw_strands(&mut gizmos, sfx, at, Some(other), now, alpha)
                    }
                    None => draw_strands(&mut gizmos, sfx, at, None, now, alpha),
                }
            }
            BURST => draw_burst(&mut gizmos, sfx, at, now, alpha),
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Each line reads into its effect, in the world's axes and on the app clock; a line that
    /// does not read is nothing.
    #[test]
    fn lines_read_into_effects() {
        let Some(Line::Show(ring)) =
            parse("RING\tbamboo:7\t0\t10\t20\t30\t12.5\t55cc44\t30\t16", 100.0)
        else {
            panic!("a ring");
        };
        assert_eq!((ring.kind, ring.unit, ring.count), (RING, 0, 16));
        assert_eq!(
            ring.pos,
            Vec3::new(-20.0, 30.0, -10.0),
            "WoW x y z in Bevy axes"
        );
        assert_eq!((ring.radius, ring.color), (12.5, 0x55cc44));
        assert_eq!((ring.born, ring.until), (100.0, 130.0));

        let Some(Line::Show(mark)) = parse("MARK\tclap:1\t42\t66aaff\t2.5", 1.0) else {
            panic!("a mark");
        };
        assert_eq!((mark.kind, mark.unit, mark.until), (MARK, 42, 3.5));

        let Some(Line::Show(strand)) = parse("STRAND\thair:9\t42\t0\t221122\t5\t40", 0.0) else {
            panic!("a strand");
        };
        assert_eq!((strand.kind, strand.unit, strand.other), (STRAND, 42, 0));
        assert_eq!(strand.count, 12, "no more strands than the cap");

        let Some(Line::Show(burst)) = parse("BURST\tgrind:3\t42\t0\t0\t0\taa1111\t0.8\t20", 0.0)
        else {
            panic!("a burst");
        };
        assert_eq!((burst.kind, burst.unit, burst.count), (BURST, 42, 20));

        assert_eq!(
            parse("OFF\tbamboo:7", 0.0),
            Some(Line::Off("bamboo:7".into()))
        );
        assert_eq!(parse("CLEAR", 0.0), Some(Line::Clear));
        for bad in [
            "",
            "RING",
            "RING\tx\t0\t1\t2\t3\t0\t55cc44\t30\t0",
            "MARK\tm\t0\tffffff\t2",
            "MARK\tm\t42\tzzzzzz\t2",
            "MARK\tm\t42\tffffff\t-1",
            "SPIN\tm\t42",
        ] {
            assert_eq!(parse(bad, 0.0), None, "{bad:?}");
        }
        let Some(Line::Show(long)) = parse("MARK\tm\t42\tffffff\t99999", 0.0) else {
            panic!("a mark");
        };
        assert_eq!(long.until, MAX_SECONDS, "no effect outlives the cap");
    }

    /// A line with a shown id replaces it, OFF and CLEAR remove, and what has run out goes.
    #[test]
    fn lines_replace_remove_and_expire() {
        let mut items = Vec::new();
        let lines = |text: &[&str]| text.iter().map(|line| line.to_string()).collect::<Vec<_>>();
        apply(
            &mut items,
            &lines(&[
                "MARK\ta\t1\tffffff\t5",
                "MARK\tb\t2\tffffff\t1",
                "MARK\ta\t3\tffffff\t5",
            ]),
            10.0,
        );
        assert_eq!(items.len(), 2);
        assert_eq!(
            items
                .iter()
                .find(|item| item.id == "a")
                .map(|item| item.unit),
            Some(3)
        );
        apply(&mut items, &[], 11.5);
        assert_eq!(items.len(), 1, "b ran out");
        apply(&mut items, &lines(&["OFF\ta"]), 11.5);
        assert!(items.is_empty());
        apply(
            &mut items,
            &lines(&["MARK\ta\t1\tffffff\t5", "CLEAR", "MARK\tc\t1\tffffff\t5"]),
            12.0,
        );
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].id, "c");
    }

    /// The shapes are stable from frame to frame and inside their bounds.
    #[test]
    fn shapes_are_stable() {
        assert_eq!(noise("hair:9", 3), noise("hair:9", 3));
        assert_ne!(noise("hair:9", 3), noise("hair:9", 4));
        for index in 0..64 {
            let n = noise("x", index);
            assert!((0.0..=1.0).contains(&n), "{n}");
        }
        let ring: Vec<Vec3> = arc(Vec3::new(1.0, 2.0, 3.0), 5.0, 0.0, 1.0).collect();
        assert!(
            ring.iter().all(|p| (p.y - 2.0).abs() < 1e-6),
            "flat on the ground plane"
        );
        assert!(ring
            .iter()
            .all(|p| ((*p - Vec3::new(1.0, 2.0, 3.0)).length() - 5.0).abs() < 1e-4));
        assert!(
            ring[0].distance(*ring.last().expect("points")) < 1e-3,
            "closed"
        );
    }
}
