//! Elden Ring's effect textures (DDS, from the bake's `tex/`) as Bevy images.
//!
//! BC1, BC2, BC3, BC5 and BC7 go to the GPU as they are, compressed, with every mip level the
//! file has: desktop GPUs sample them natively. BC4 (one channel, the game's masks) is expanded
//! on the CPU to grey RGBA with that channel as alpha too, since a red-only texture would tint
//! the particle red. Uncompressed RGBA/BGRA is passed through.

use bevy::asset::RenderAssetUsages;
use bevy::image::Image;
use bevy::render::render_resource::{Extent3d, TextureDimension, TextureFormat};

/// How a file's pixels are stored.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Pixels {
    Block(TextureFormat, usize),
    Bc4,
    Rgba8(TextureFormat),
}

/// The pixel layout from the DDS header: its FourCC, or the DX10 header's DXGI format.
fn pixels(fourcc: &[u8], dxgi: Option<u32>) -> Option<Pixels> {
    use TextureFormat as F;
    Some(match (fourcc, dxgi) {
        (b"DXT1", _) => Pixels::Block(F::Bc1RgbaUnorm, 8),
        (b"DXT3", _) => Pixels::Block(F::Bc2RgbaUnorm, 16),
        (b"DXT5", _) => Pixels::Block(F::Bc3RgbaUnorm, 16),
        (b"ATI1" | b"BC4U", _) => Pixels::Bc4,
        (b"ATI2" | b"BC5U", _) => Pixels::Block(F::Bc5RgUnorm, 16),
        (b"DX10", Some(71)) => Pixels::Block(F::Bc1RgbaUnorm, 8),
        (b"DX10", Some(72)) => Pixels::Block(F::Bc1RgbaUnormSrgb, 8),
        (b"DX10", Some(74)) => Pixels::Block(F::Bc2RgbaUnorm, 16),
        (b"DX10", Some(75)) => Pixels::Block(F::Bc2RgbaUnormSrgb, 16),
        (b"DX10", Some(77)) => Pixels::Block(F::Bc3RgbaUnorm, 16),
        (b"DX10", Some(78)) => Pixels::Block(F::Bc3RgbaUnormSrgb, 16),
        (b"DX10", Some(80)) => Pixels::Bc4,
        (b"DX10", Some(83)) => Pixels::Block(F::Bc5RgUnorm, 16),
        (b"DX10", Some(98)) => Pixels::Block(F::Bc7RgbaUnorm, 16),
        (b"DX10", Some(99)) => Pixels::Block(F::Bc7RgbaUnormSrgb, 16),
        (b"DX10", Some(28)) => Pixels::Rgba8(F::Rgba8Unorm),
        (b"DX10", Some(29)) => Pixels::Rgba8(F::Rgba8UnormSrgb),
        (b"DX10", Some(87)) => Pixels::Rgba8(F::Bgra8Unorm),
        _ => return None,
    })
}

fn u32_at(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?))
}

/// Bytes of one mip level of `w`×`h` in 4×4 blocks of `block` bytes.
fn block_bytes(w: u32, h: u32, block: usize) -> usize {
    (w.div_ceil(4).max(1) * h.div_ceil(4).max(1)) as usize * block
}

/// One BC4 block's 16 values, row by row.
fn bc4_block(b: &[u8]) -> [u8; 16] {
    let (r0, r1) = (b[0] as u32, b[1] as u32);
    let mut table = [0u32; 8];
    table[0] = r0;
    table[1] = r1;
    if r0 > r1 {
        for i in 1..7 {
            table[i + 1] = ((7 - i as u32) * r0 + i as u32 * r1) / 7;
        }
    } else {
        for i in 1..5 {
            table[i + 1] = ((5 - i as u32) * r0 + i as u32 * r1) / 5;
        }
        table[6] = 0;
        table[7] = 255;
    }
    let bits = b[2..8]
        .iter()
        .enumerate()
        .fold(0u64, |acc, (i, &x)| acc | (u64::from(x) << (8 * i)));
    let mut out = [0u8; 16];
    for (i, v) in out.iter_mut().enumerate() {
        *v = table[((bits >> (3 * i)) & 7) as usize] as u8;
    }
    out
}

/// The top level of a BC4 image as grey RGBA, the value in every channel.
fn bc4_to_rgba(data: &[u8], w: u32, h: u32) -> Option<Vec<u8>> {
    let (bw, bh) = (w.div_ceil(4) as usize, h.div_ceil(4) as usize);
    if data.len() < bw * bh * 8 {
        return None;
    }
    let (w, h) = (w as usize, h as usize);
    let mut out = vec![0u8; w * h * 4];
    for by in 0..bh {
        for bx in 0..bw {
            let at = (by * bw + bx) * 8;
            let values = bc4_block(&data[at..at + 8]);
            for (i, v) in values.iter().enumerate() {
                let (x, y) = (bx * 4 + i % 4, by * 4 + i / 4);
                if x < w && y < h {
                    let p = (y * w + x) * 4;
                    out[p..p + 4].copy_from_slice(&[*v, *v, *v, *v]);
                }
            }
        }
    }
    Some(out)
}

/// Whether a DDS file's alpha is a real mask. Many of Elden Ring's effect textures carry their
/// shape in the colour alone over black (its shaders read them so): BC1 with no transparent texel,
/// or BC7 mostly in the modes without alpha (0–3). Blended by their alpha those draw as squares;
/// they are drawn additive instead, where black adds nothing.
pub(crate) fn has_mask(bytes: &[u8]) -> bool {
    let (Some(height), Some(width)) = (u32_at(bytes, 12), u32_at(bytes, 16)) else {
        return true;
    };
    let Some(fourcc) = bytes.get(84..88) else {
        return true;
    };
    let (dxgi, start) = if fourcc == b"DX10" {
        (u32_at(bytes, 128), 148)
    } else {
        (None, 128)
    };
    let blocks = (width.div_ceil(4).max(1) * height.div_ceil(4).max(1)) as usize;
    let top = |size: usize| bytes.get(start..start + blocks * size);
    match (fourcc, dxgi) {
        (b"DXT1", _) | (b"DX10", Some(71 | 72)) => top(8).is_none_or(|data| {
            data.chunks_exact(8).any(|b| {
                let (c0, c1) = (
                    u16::from_le_bytes([b[0], b[1]]),
                    u16::from_le_bytes([b[2], b[3]]),
                );
                let idx = u32::from_le_bytes([b[4], b[5], b[6], b[7]]);
                // The three-colour mode: index 3 is transparent.
                c0 <= c1 && (0..16).any(|i| (idx >> (2 * i)) & 3 == 3)
            })
        }),
        (b"DX10", Some(98 | 99)) => top(16).is_none_or(|data| {
            let opaque = data
                .chunks_exact(16)
                .filter(|b| b[0] != 0 && b[0].trailing_zeros() < 4)
                .count();
            opaque * 2 <= blocks
        }),
        _ => true,
    }
}

/// A DDS file as an image, or why not.
pub(crate) fn image(bytes: &[u8]) -> Result<Image, String> {
    if bytes.get(..4) != Some(b"DDS ".as_slice()) {
        return Err("not a DDS file".into());
    }
    let height = u32_at(bytes, 12).ok_or("short header")?;
    let width = u32_at(bytes, 16).ok_or("short header")?;
    let mips = u32_at(bytes, 28).ok_or("short header")?.max(1);
    let fourcc = bytes.get(84..88).ok_or("short header")?;
    let (dxgi, start) = if fourcc == b"DX10" {
        (u32_at(bytes, 128), 148)
    } else {
        (None, 128)
    };
    if width == 0 || height == 0 || width > 8192 || height > 8192 {
        return Err(format!("{width}×{height} is not a texture size"));
    }
    let body = bytes.get(start..).ok_or("no pixel data")?;
    let layout = pixels(fourcc, dxgi).ok_or_else(|| {
        format!(
            "unsupported pixel format {} {dxgi:?}",
            String::from_utf8_lossy(fourcc)
        )
    })?;
    let size = Extent3d {
        width,
        height,
        depth_or_array_layers: 1,
    };
    let usage = RenderAssetUsages::RENDER_WORLD;
    let (format, data, levels) = match layout {
        Pixels::Block(format, block) => {
            // Keep the mip levels the file holds whole; a texture smaller than a block ends them.
            let mut used = 0;
            let mut levels = 0;
            let (mut w, mut h) = (width, height);
            while levels < mips {
                let need = block_bytes(w, h, block);
                if used + need > body.len() || w % 4 != 0 || h % 4 != 0 {
                    break;
                }
                used += need;
                levels += 1;
                w = (w / 2).max(1);
                h = (h / 2).max(1);
            }
            if levels == 0 {
                return Err("pixel data shorter than its top level".into());
            }
            (format, body[..used].to_vec(), levels)
        }
        Pixels::Bc4 => (
            TextureFormat::Rgba8Unorm,
            bc4_to_rgba(body, width, height).ok_or("pixel data shorter than its top level")?,
            1,
        ),
        Pixels::Rgba8(format) => {
            let need = (width * height * 4) as usize;
            (
                format,
                body.get(..need)
                    .ok_or("pixel data shorter than its top level")?
                    .to_vec(),
                1,
            )
        }
    };
    let mut image = Image::new_uninit(size, TextureDimension::D2, format, usage);
    image.texture_descriptor.mip_level_count = levels;
    image.data = Some(data);
    Ok(image)
}

/// Whether `format` needs the GPU's block compression feature.
pub(crate) fn is_block(image: &Image) -> bool {
    image.texture_descriptor.format.is_compressed()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn header(w: u32, h: u32, mips: u32, fourcc: &[u8; 4], dxgi: Option<u32>) -> Vec<u8> {
        let mut b = vec![0u8; if dxgi.is_some() { 148 } else { 128 }];
        b[..4].copy_from_slice(b"DDS ");
        b[4..8].copy_from_slice(&124u32.to_le_bytes());
        b[12..16].copy_from_slice(&h.to_le_bytes());
        b[16..20].copy_from_slice(&w.to_le_bytes());
        b[28..32].copy_from_slice(&mips.to_le_bytes());
        b[84..88].copy_from_slice(fourcc);
        if let Some(d) = dxgi {
            b[128..132].copy_from_slice(&d.to_le_bytes());
        }
        b
    }

    #[test]
    fn bc7_keeps_its_whole_mip_chain() {
        let mut b = header(8, 8, 4, b"DX10", Some(98));
        // 8x8: 4 blocks, 4x4: 1, 2x2 and 1x1 are not whole blocks and end the chain.
        b.extend(vec![0u8; (4 + 1 + 1 + 1) * 16]);
        let image = image(&b).expect("an image");
        assert_eq!(image.texture_descriptor.format, TextureFormat::Bc7RgbaUnorm);
        assert_eq!(image.texture_descriptor.mip_level_count, 2);
        assert_eq!(image.data.as_ref().map(Vec::len), Some(5 * 16));
        assert!(is_block(&image));
    }

    #[test]
    fn bc4_becomes_grey_rgba() {
        let mut b = header(4, 4, 1, b"ATI1", None);
        // r0 = 255, r1 = 0, every index 0: all 255.
        b.extend([255, 0, 0, 0, 0, 0, 0, 0]);
        let image = image(&b).expect("an image");
        assert_eq!(image.texture_descriptor.format, TextureFormat::Rgba8Unorm);
        let data = image.data.expect("pixels");
        assert_eq!(data.len(), 4 * 4 * 4);
        assert!(data.iter().all(|&v| v == 255));
    }

    #[test]
    fn bc4_block_interpolates() {
        // r0 > r1: index 2 is (6*r0 + r1) / 7.
        let mut block = [70u8, 0, 0, 0, 0, 0, 0, 0];
        block[2] = 2; // the first texel takes index 2
        assert_eq!(bc4_block(&block)[0], 60);
    }

    #[test]
    fn a_mask_is_told_from_colour_over_black() {
        // BC1, 8×4: two four-colour blocks (c0 > c1) are opaque; a three-colour block using
        // index 3 has transparent texels.
        let mut opaque = header(8, 4, 1, b"DXT1", None);
        for _ in 0..2 {
            opaque.extend([0xff, 0xff, 0, 0, 0xff, 0xff, 0xff, 0xff]);
        }
        assert!(!has_mask(&opaque));
        let mut keyed = header(8, 4, 1, b"DXT1", None);
        keyed.extend([0xff, 0xff, 0, 0, 0, 0, 0, 0]);
        keyed.extend([0, 0, 0xff, 0xff, 0xff, 0, 0, 0]);
        assert!(has_mask(&keyed));
        // BC7, 8×4: the mode is the lowest set bit of the first byte; 1 (mode 0) and 2 (mode 1)
        // carry no alpha, 0x40 (mode 6) does. Half and half counts as a mask.
        let bc7 = |modes: [u8; 2]| {
            let mut b = header(8, 4, 1, b"DX10", Some(98));
            for m in modes {
                let mut block = [0u8; 16];
                block[0] = m;
                b.extend(block);
            }
            b
        };
        assert!(!has_mask(&bc7([1, 2])));
        assert!(has_mask(&bc7([1, 0x40])));
        assert!(has_mask(&bc7([0x40, 0x40])));
        // Anything else keeps its alpha.
        assert!(has_mask(&header(4, 4, 1, b"DXT5", None)));
    }

    #[test]
    fn bad_files_say_why() {
        assert!(image(b"nope").is_err());
        assert!(image(&header(4, 4, 1, b"WHAT", None)).is_err());
        assert!(image(&header(4, 4, 1, b"DXT1", None)).is_err(), "no pixels");
    }
}
