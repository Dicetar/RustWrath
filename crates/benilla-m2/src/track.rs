//! M2Track readers and the cubic track sampler.

use benilla_bytes::{capped, ByteExt};

/// One `M2Track` (`0x1c` bytes before Wrath): `interp`@0, `gseq`@2, then ranges, timestamps (u32
/// ms) and values as `(count, offset)` pairs @`0x04`, `0x0c`, `0x14`. Keys are absolute timeline
/// ms: a sequence track keys inside each sequence's band, a `gseq` track loops on its global
/// sequence (`0x713d50`). The key count is `min(timestamps, values)`, as vanilla art pads one
/// array.
///
/// Wrath (v264) shrank the record to `0x14` bytes and gave each sequence its own timeline:
/// timestamps @`0x04` and values @`0x0c` are two-level arrays (`M2Array<M2Array<_>>`), one inner
/// array per sequence, keyed from that sequence's own start. [`track_read`] flattens them and
/// fills [`M2Track::ranges`] with each sequence's index window, which every consumer already
/// selects by file slot (`key_anim::bake_track`'s `(lo, hi)`), so the flattened keys need no
/// rebase.
#[derive(Clone, Debug)]
pub struct M2Track<V> {
    /// `0` step (the previous key), nonzero linear: the scalar sampler's two-way test (`0x71af20`).
    pub interp: u16,
    /// Global-sequence index, `0xffff` = an ordinary sequence-timeline track.
    pub gseq: u16,
    /// The per-sequence key-index window `(lo, hi)`, one per sequence in file order, which the
    /// reference's key search reads before any timestamp (`0x713d50`; empty means search all
    /// keys). Brackets, not the clip's keys: `hi` often lands in a later sequence's band. A band
    /// with no keys resolves to `keys[lo]`.
    pub ranges: Vec<(u32, u32)>,
    /// `(absolute ms, value)` keys, file order (time-ascending within a band); a Wrath track's
    /// times are per-sequence, which [`Self::ranges`] disambiguates.
    pub keys: Vec<(u32, V)>,
}

impl<V> Default for M2Track<V> {
    fn default() -> Self {
        Self {
            interp: 0,
            gseq: 0,
            ranges: Vec::new(),
            keys: Vec::new(),
        }
    }
}

/// A scalar track: the M2Color alpha and the M2TextureWeight weight.
pub type M2ScalarTrack = M2Track<f32>;
/// A `C3Vector` track: the M2Color RGB and the texture-transform translation and scaling.
pub type M2Vec3Track = M2Track<[f32; 3]>;
/// A quaternion track (4×f32): the texture-transform rotation.
pub type M2QuatTrack = M2Track<[f32; 4]>;

impl<V: Copy + PartialEq> M2Track<V> {
    /// The track's value when every key holds the same one.
    pub fn constant(&self) -> Option<V> {
        let (_, first) = *self.keys.first()?;
        self.keys.iter().all(|&(_, v)| v == first).then_some(first)
    }
}

/// Read one `M2Track<V>` with a per-value reader. An out-of-range track reads as no keys, a
/// tolerance real art needs. Version ≥ 264 carries the per-sequence layout (see [`M2Track`]).
fn track_read<V>(
    b: &[u8],
    track_ofs: usize,
    val_size: usize,
    read_val: impl Fn(&[u8], usize) -> Option<V>,
) -> M2Track<V> {
    let (Some(interp), Some(gseq)) = (b.u16_at(track_ofs), b.u16_at(track_ofs + 2)) else {
        return M2Track::default();
    };
    if b.u32_at(4).is_some_and(|v| v >= 264) {
        return track_read_sequences(b, track_ofs, val_size, interp, gseq, read_val);
    }
    let Some(((tn, to), (vn, vo))) = b
        .u32_at(track_ofs + 0x0c)
        .zip(b.u32_at(track_ofs + 0x10))
        .zip(b.u32_at(track_ofs + 0x14).zip(b.u32_at(track_ofs + 0x18)))
    else {
        return M2Track::default();
    };
    let n = tn.min(vn) as usize;
    let (to, vo) = (to as usize, vo as usize);
    let keys = (0..n)
        .map_while(|i| b.u32_at(to + i * 4).zip(read_val(b, vo + i * val_size)))
        .collect();
    // The `(lo, hi)` windows, 8 bytes each; an unreadable array is empty, the reference's
    // no-ranges case.
    let ranges = match b.u32_at(track_ofs + 0x04).zip(b.u32_at(track_ofs + 0x08)) {
        Some((rn, ro)) => (0..rn as usize)
            .map_while(|i| {
                let e = ro as usize + i * 8;
                b.u32_at(e).zip(b.u32_at(e + 4))
            })
            .collect(),
        None => Vec::new(),
    };
    M2Track {
        interp,
        gseq,
        ranges,
        keys,
    }
}

/// A Wrath `M2Track` (`0x14` bytes): timestamps @`0x04` and values @`0x0c`, each two-level. A
/// global-sequence track takes the first inner timeline: 12340 `M2TrackBase::m_sequenceTimes`
/// and `M2Track::m_sequenceKeys` remain nested regardless of `m_loopIndex`. A sequence track's
/// inner arrays are indexed by file slot and flatten into `keys` behind `(lo, hi)` windows.
fn track_read_sequences<V>(
    b: &[u8],
    track_ofs: usize,
    val_size: usize,
    interp: u16,
    gseq: u16,
    read_val: impl Fn(&[u8], usize) -> Option<V>,
) -> M2Track<V> {
    let (tc, to, vc, vo) = match (
        b.u32_at(track_ofs + 0x04),
        b.u32_at(track_ofs + 0x08),
        b.u32_at(track_ofs + 0x0c),
        b.u32_at(track_ofs + 0x10),
    ) {
        (Some(tc), Some(to), Some(vc), Some(vo)) => {
            (tc as usize, to as usize, vc as usize, vo as usize)
        }
        _ => return M2Track::default(),
    };
    let read_keys = |n: usize, ts: usize, vs: usize| -> Vec<(u32, V)> {
        // Bound the count by the bytes present, as the Wrath bone reader does
        // (`benilla_formats::models::anim::read_wrath_track`): a forged count cannot make the
        // iterator address past the file.
        let n = capped(n, 4, b.len().saturating_sub(ts));
        let n = capped(n, val_size, b.len().saturating_sub(vs));
        (0..n)
            .map_while(|i| b.u32_at(ts + i * 4).zip(read_val(b, vs + i * val_size)))
            .collect()
    };
    let count = capped(tc.min(vc), 8, b.len().saturating_sub(to));
    let count = capped(count, 8, b.len().saturating_sub(vo));
    if gseq != 0xffff {
        let keys = if count > 0 {
            match (
                b.u32_at(to).zip(b.u32_at(to + 4)),
                b.u32_at(vo).zip(b.u32_at(vo + 4)),
            ) {
                (Some((tn, ts)), Some((vn, vs))) => {
                    read_keys(tn.min(vn) as usize, ts as usize, vs as usize)
                }
                _ => Vec::new(),
            }
        } else {
            Vec::new()
        };
        return M2Track {
            interp,
            gseq,
            ranges: Vec::new(),
            keys,
        };
    }
    let (seq_count, seq_ofs) = if b.len() >= 0x24 && b.get(0..4) == Some(b"MD20") {
        (
            b.u32_at(0x1c).unwrap_or(0) as usize,
            b.u32_at(0x20).unwrap_or(0) as usize,
        )
    } else {
        (0, 0)
    };
    let mut keys = Vec::new();
    let mut ranges = Vec::with_capacity(count);
    for s in 0..count {
        let external_seq = s < seq_count
            && seq_ofs
                .checked_add(s * 64 + 16)
                .is_some_and(|end| end <= b.len())
            && b.u32_at(seq_ofs + s * 64 + 12)
                .is_some_and(|flags| flags & 0x20 == 0);
        let (Some((tn, ts)), Some((vn, vs))) = (
            b.u32_at(to + s * 8).zip(b.u32_at(to + s * 8 + 4)),
            b.u32_at(vo + s * 8).zip(b.u32_at(vo + s * 8 + 4)),
        ) else {
            break;
        };
        let start = keys.len() as u32;
        if !external_seq {
            keys.extend(read_keys(tn.min(vn) as usize, ts as usize, vs as usize));
        }
        // `hi` is the slot's last key, inclusive like the file's own brackets: the consumers read
        // the window as `[lo, hi]`. A slot with no keys keeps `lo == hi` at the next key, the
        // bracket's forward hold; a trailing one lands past the end and is clamped below.
        let hi = if keys.len() as u32 > start {
            keys.len() as u32 - 1
        } else {
            start
        };
        ranges.push((start, hi));
    }
    // A trailing empty slot's forward hold has no key to point at; clamp both ends onto the last
    // key, where every consumer's own bounds clamp already lands.
    if let Some(last) = keys.len().checked_sub(1) {
        for r in &mut ranges {
            r.0 = r.0.min(last as u32);
            r.1 = r.1.min(last as u32);
        }
    }
    M2Track {
        interp,
        gseq,
        ranges,
        keys,
    }
}

fn rd_vec3(b: &[u8], o: usize) -> Option<[f32; 3]> {
    Some([b.f32_at(o)?, b.f32_at(o + 4)?, b.f32_at(o + 8)?])
}

/// Read a `fix16` scalar track, `int16 / 32767`. The key is signed (`movsx`, then `fmul` by the
/// `1/0x7fff` at `0x811610`, `0x715b2f`–`0x715b46`; from the colour alpha `0x715b21` and the weight
/// `0x715ce2`): art authors `0x8001` (−1.0) to hide a batch, which the cull (`A ≤ 0`,
/// `0x707b3a`–`0x707b5c`) drops. Values outside `[0, 1]` are authored, not noise.
pub(crate) fn track_fix16(b: &[u8], track_ofs: usize) -> M2ScalarTrack {
    track_read(b, track_ofs, 2, |b, o| {
        b.u16_at(o).map(|v| f32::from(v as i16) / 32767.0)
    })
}

/// Read a `C3Vector` (3×f32) track.
pub(crate) fn track_vec3_timed(b: &[u8], track_ofs: usize) -> M2Vec3Track {
    track_read(b, track_ofs, 12, rd_vec3)
}

/// Read a quaternion track: 4×f32, as vanilla does not compress quaternion keys.
pub(crate) fn track_quat(b: &[u8], track_ofs: usize) -> M2QuatTrack {
    track_read(b, track_ofs, 16, |b, o| {
        Some([
            b.f32_at(o)?,
            b.f32_at(o + 4)?,
            b.f32_at(o + 8)?,
            b.f32_at(o + 12)?,
        ])
    })
}

/// One key of a cubic track: the value, then the in and out tangents, each `sizeof(T)` apart. The
/// wide key is the stride whatever `interp` says: the reference addresses keys as `k*0x24`
/// (`0x716b51`) or `k*0xc` (`0x7173cc`) before dispatching, and step and linear read its `value`
/// (`Cameras\FlyByDwarf.m2`'s roll track is `interp = 0` with 12-byte keys).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct M2SplineKey<V> {
    pub value: V,
    pub in_tan: V,
    pub out_tan: V,
}

/// A cubic `C3Vector` track: the M2Camera position and target.
pub type M2Vec3SplineTrack = M2Track<M2SplineKey<[f32; 3]>>;
/// A cubic scalar track: the M2Camera roll.
pub type M2ScalarSplineTrack = M2Track<M2SplineKey<f32>>;

/// A value a cubic track can hold.
pub trait CubicValue: Copy {
    /// `w0·p0 + w1·p1 + w2·p2 + w3·p3`.
    fn combine(w: [f32; 4], p: [Self; 4]) -> Self;
    /// The linear leg in the reference's form `a + (b − a)·t` (`0x716cf1`), which rounds
    /// differently in f32 from `(1−t)·a + t·b`.
    fn lerp(a: Self, b: Self, t: f32) -> Self;
}

impl CubicValue for f32 {
    fn combine(w: [f32; 4], p: [Self; 4]) -> Self {
        w[0] * p[0] + w[1] * p[1] + w[2] * p[2] + w[3] * p[3]
    }
    fn lerp(a: Self, b: Self, t: f32) -> Self {
        a + (b - a) * t
    }
}

impl CubicValue for [f32; 3] {
    fn combine(w: [f32; 4], p: [Self; 4]) -> Self {
        std::array::from_fn(|j| w[0] * p[0][j] + w[1] * p[1][j] + w[2] * p[2][j] + w[3] * p[3][j])
    }
    fn lerp(a: Self, b: Self, t: f32) -> Self {
        std::array::from_fn(|j| a[j] + (b[j] - a[j]) * t)
    }
}

impl<V: CubicValue> M2Track<M2SplineKey<V>> {
    /// Sample at absolute timeline `ms`, clamped at both ends, by the cubic loops' four-way
    /// `interp` dispatch (the bone loops have only two):
    ///
    /// - `0` step: `value[k0]` (`0x716b5f`).
    /// - `1` linear (`0x716cf1`).
    /// - `2` Bézier over `{value[k0], outTan[k0], inTan[k1], value[k1]}` (`0x716c41`), what every
    ///   `Cameras\*.m2` fly-by authors for position and target.
    /// - `3` Hermite over `value[k0]`, `outTan[k0]`, `value[k1]`, `inTan[k1]` (`0x716b9e`).
    ///
    /// A span takes the out tangent of the key it leaves and the in tangent of the key it enters.
    pub fn sample_ms(&self, ms: u32) -> Option<V> {
        let first = self.keys.first()?;
        let last = self.keys.last()?;
        if ms <= first.0 {
            return Some(first.1.value);
        }
        if ms >= last.0 {
            return Some(last.1.value);
        }
        // The key pair bracketing `ms` (keys are time-ascending within a band).
        let k1 = self.keys.partition_point(|&(t, _)| t <= ms);
        let (t0, a) = self.keys[k1 - 1];
        let (t1, b) = self.keys[k1];
        let t = if t1 > t0 {
            (ms - t0) as f32 / (t1 - t0) as f32
        } else {
            0.0
        };
        let (t2, t3) = (t * t, t * t * t);
        Some(match self.interp {
            0 => a.value,
            1 => V::lerp(a.value, b.value, t),
            2 => V::combine(
                [
                    (1.0 - t) * (1.0 - t) * (1.0 - t),
                    3.0 * t * (1.0 - t) * (1.0 - t),
                    3.0 * t2 * (1.0 - t),
                    t3,
                ],
                [a.value, a.out_tan, b.in_tan, b.value],
            ),
            _ => V::combine(
                [
                    2.0 * t3 - 3.0 * t2 + 1.0,
                    t3 - 2.0 * t2 + t,
                    3.0 * t2 - 2.0 * t3,
                    t3 - t2,
                ],
                [a.value, a.out_tan, b.value, b.in_tan],
            ),
        })
    }
}

fn rd_spline<V>(
    b: &[u8],
    o: usize,
    step: usize,
    rd: impl Fn(&[u8], usize) -> Option<V>,
) -> Option<M2SplineKey<V>> {
    Some(M2SplineKey {
        value: rd(b, o)?,
        in_tan: rd(b, o + step)?,
        out_tan: rd(b, o + 2 * step)?,
    })
}

/// Read a cubic `C3Vector` track (key stride `0x24`).
pub(crate) fn track_spline_vec3(b: &[u8], track_ofs: usize) -> M2Vec3SplineTrack {
    track_read(b, track_ofs, 0x24, |b, o| rd_spline(b, o, 12, rd_vec3))
}

/// Read a cubic scalar track (key stride `0xc`).
pub(crate) fn track_spline_f32(b: &[u8], track_ofs: usize) -> M2ScalarSplineTrack {
    track_read(b, track_ofs, 0xc, |b, o| {
        rd_spline(b, o, 4, |b, o| b.f32_at(o))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The fixture's track sits past the version word that track_read reads at +0x04.
    const TRACK_OFS: usize = 0x40;

    fn fixture(version: u32) -> Vec<u8> {
        let mut b = vec![0u8; TRACK_OFS + 0x1c];
        b[4..8].copy_from_slice(&version.to_le_bytes());
        b
    }

    fn put(b: &mut [u8], ofs: usize, bytes: &[u8]) {
        b[ofs..ofs + bytes.len()].copy_from_slice(bytes);
    }

    /// A Wrath M2Track record (0x14 bytes), timestamps and values as two-level arrays.
    fn wrath_record(gseq: u16, timestamps: (u32, u32), values: (u32, u32)) -> Vec<u8> {
        let mut t = vec![0u8; 0x14];
        t[0..2].copy_from_slice(&1u16.to_le_bytes());
        t[2..4].copy_from_slice(&gseq.to_le_bytes());
        t[0x04..0x08].copy_from_slice(&timestamps.0.to_le_bytes());
        t[0x08..0x0c].copy_from_slice(&timestamps.1.to_le_bytes());
        t[0x0c..0x10].copy_from_slice(&values.0.to_le_bytes());
        t[0x10..0x14].copy_from_slice(&values.1.to_le_bytes());
        t
    }

    /// One fix16 track whose file layout is the v264 per-sequence one.
    fn wrath_fix16_track(seqs: &[&[(u32, u16)]]) -> M2ScalarTrack {
        let mut b = fixture(264);
        let mut ts_desc = Vec::with_capacity(seqs.len());
        let mut v_desc = Vec::with_capacity(seqs.len());
        for seq in seqs {
            let ts = b.len() as u32;
            for (ms, _) in seq.iter() {
                b.extend(ms.to_le_bytes());
            }
            ts_desc.push((seq.len() as u32, ts));
            let vs = b.len() as u32;
            for (_, value) in seq.iter() {
                b.extend(value.to_le_bytes());
            }
            v_desc.push((seq.len() as u32, vs));
        }
        let ts_ofs = b.len() as u32;
        for (count, ofs) in &ts_desc {
            b.extend(count.to_le_bytes());
            b.extend(ofs.to_le_bytes());
        }
        let v_ofs = b.len() as u32;
        for (count, ofs) in &v_desc {
            b.extend(count.to_le_bytes());
            b.extend(ofs.to_le_bytes());
        }
        let record = wrath_record(
            0xffff,
            (seqs.len() as u32, ts_ofs),
            (seqs.len() as u32, v_ofs),
        );
        put(&mut b, TRACK_OFS, &record);
        track_fix16(&b, TRACK_OFS)
    }

    /// The v264 reader's window is per sequence: each band carries its own key count and timestamps,
    /// not the flattened total. A two-sequence track with different counts catches a reader that
    /// ends every window on the whole track.
    #[test]
    fn v264_track_keeps_each_sequences_keys_in_its_band() {
        let first: &[(u32, u16)] = &[(0, 0x7fff), (100, 0x7fff), (250, 0x8001)];
        let second: &[(u32, u16)] = &[(0, 0x8001), (80, 0x7fff)];
        let track = wrath_fix16_track(&[first, second]);

        assert_eq!(
            track.keys.len(),
            first.len() + second.len(),
            "both sequences flatten in file order"
        );
        assert_eq!(
            track.ranges,
            vec![(0, 2), (3, 4)],
            "one inclusive window per sequence"
        );
        for (i, seq) in [first, second].iter().enumerate() {
            let (lo, hi) = track.ranges[i];
            assert_eq!(
                (hi - lo + 1) as usize,
                seq.len(),
                "sequence {i}'s window holds its own key count, not the flattened total"
            );
            let band: Vec<u32> = track.keys[lo as usize..=hi as usize]
                .iter()
                .map(|&(ms, _)| ms)
                .collect();
            assert_eq!(
                band,
                seq.iter().map(|&(ms, _)| ms).collect::<Vec<_>>(),
                "sequence {i}'s window brackets only its own timestamps"
            );
        }
        assert_eq!(
            track.ranges[0].1 + 1,
            track.ranges[1].0,
            "the adjacent windows do not overlap or skip a sequence's keys"
        );
        assert!((track.keys[0].1 - 1.0).abs() < 1e-4);
        assert!((track.keys[2].1 + 1.0).abs() < 1e-4);
        assert!((track.keys[3].1 + 1.0).abs() < 1e-4);
        assert!((track.keys[4].1 - 1.0).abs() < 1e-4);
    }

    /// A pre-Wrath M2Track record (0x1c bytes), timestamps and values as flat arrays.
    fn pre_wrath_record(gseq: u16, timestamps: (u32, u32), values: (u32, u32)) -> Vec<u8> {
        let mut t = vec![0u8; 0x1c];
        t[0..2].copy_from_slice(&1u16.to_le_bytes());
        t[2..4].copy_from_slice(&gseq.to_le_bytes());
        t[0x0c..0x10].copy_from_slice(&timestamps.0.to_le_bytes());
        t[0x10..0x14].copy_from_slice(&timestamps.1.to_le_bytes());
        t[0x14..0x18].copy_from_slice(&values.0.to_le_bytes());
        t[0x18..0x1c].copy_from_slice(&values.1.to_le_bytes());
        t
    }

    /// Widening the reader to v264 must leave the v256 flat-array path intact.
    #[test]
    fn v256_track_still_parses() {
        let mut b = fixture(256);
        let ts_ofs = b.len() as u32;
        b.extend(0u32.to_le_bytes());
        b.extend(333u32.to_le_bytes());
        let val_ofs = b.len() as u32;
        b.extend(0x7fffu16.to_le_bytes());
        b.extend(0x8001u16.to_le_bytes());
        let record = pre_wrath_record(0xffff, (2, ts_ofs), (2, val_ofs));
        put(&mut b, TRACK_OFS, &record);

        let track = track_fix16(&b, TRACK_OFS);
        assert!(
            track.ranges.is_empty(),
            "a flat track has no per-sequence windows"
        );
        assert_eq!(track.keys.len(), 2);
        assert_eq!(track.keys[0].0, 0);
        assert_eq!(track.keys[1].0, 333);
        assert!((track.keys[0].1 - 1.0).abs() < 1e-4);
        assert!((track.keys[1].1 + 1.0).abs() < 1e-4);
    }
}
