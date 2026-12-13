// The Elden Ring effect lane (`er_lane.rs`): particles into an HDR buffer of their own, a bloom
// chain over it, and a tone-mapped composite over the world's frame.
//
// This text is hot-reloadable: `er_lane::shader_source` includes it, and the lane's main-world
// sync re-inserts the shader asset when the text changes, so a live patch recompiles the
// pipelines. The bindings and the vertex layout are fixed (a restart to change); everything the
// shader does with them is not.
//
// Vertex (`ErFxVertex`): pos, uv0 (main texture), uv1 (second layer), colour (linear HDR,
// straight alpha), p0, p1 (material slots, the interpreter's to fill):
//   p0.x  blend: 0 alpha (over), 1 additive; between mixes. 2 and up is no particle but a warp of
//         the scene behind it (`fs_warp_map`, which has its own slots)
//   p0.y  soft-particle distance, metres (0: hard)
//   p0.z  second layer's weight: 0 off, 1 multiplied into the first
//   p0.w  alpha clip threshold (alphaFadeThreshold), 0..1
//   p1.x  third layer's weight (multiplied), p1.yz third layer's uv, p1.w which layers have no
//         alpha of their own (1, 2, 4 summed): their brightness is their mask
//
// Globals (`ErFxFrame::globals`): g0 = (exposure, bloom strength, bloom threshold, white point),
// g1 = (soft default, alpha scale, how many draws at the end are warps, unused), g2 = (distortion
// strength, blur strength, unused, unused), g3 free for interpreter use.

struct Globals {
    clip_from_world: mat4x4<f32>,
    // xyz camera, w the projection's near plane
    view: vec4<f32>,
    // width, height, 1/width, 1/height of the full-resolution target
    screen: vec4<f32>,
    g0: vec4<f32>,
    g1: vec4<f32>,
    g2: vec4<f32>,
    g3: vec4<f32>,
};

#ifndef POST
@group(0) @binding(0) var<uniform> globals: Globals;
#ifdef MULTISAMPLED
@group(0) @binding(1) var scene_depth: texture_depth_multisampled_2d;
#else
@group(0) @binding(1) var scene_depth: texture_depth_2d;
#endif

@group(1) @binding(0) var tex0: texture_2d<f32>;
@group(1) @binding(1) var tex1: texture_2d<f32>;
@group(1) @binding(2) var tex2: texture_2d<f32>;
@group(1) @binding(3) var samp: sampler;

struct VertexIn {
    @location(0) pos: vec3<f32>,
    @location(1) uv0: vec2<f32>,
    @location(2) uv1: vec2<f32>,
    @location(3) color: vec4<f32>,
    @location(4) p0: vec4<f32>,
    @location(5) p1: vec4<f32>,
};

struct VertexOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv0: vec2<f32>,
    @location(1) uv1: vec2<f32>,
    @location(2) color: vec4<f32>,
    @location(3) p0: vec4<f32>,
    @location(4) p1: vec4<f32>,
    @location(5) view_depth: f32,
};

@vertex
fn vs_particle(in: VertexIn) -> VertexOut {
    var out: VertexOut;
    out.clip = globals.clip_from_world * vec4<f32>(in.pos, 1.0);
    out.uv0 = in.uv0;
    out.uv1 = in.uv1;
    out.color = in.color;
    out.p0 = in.p0;
    out.p1 = in.p1;
    out.view_depth = out.clip.w;
    return out;
}

// The scene's view depth at this fragment (infinite reverse z: depth = near / view depth).
fn scene_view_depth(frag: vec4<f32>) -> f32 {
    let px = vec2<i32>(frag.xy);
#ifdef MULTISAMPLED
    let d = textureLoad(scene_depth, px, 0);
#else
    let d = textureLoad(scene_depth, px, 0);
#endif
    if d <= 0.0 {
        return 1.0e9;
    }
    return globals.view.w / d;
}

// A layer's texel. One without an alpha channel keeps its shape in its brightness over black: the
// brightness becomes the alpha, so black is clear in either blend.
fn layer(texel: vec4<f32>, flags: i32, bit: i32) -> vec4<f32> {
    if (flags & bit) == 0 {
        return texel;
    }
    let mask = max(texel.r, max(texel.g, texel.b));
    return vec4<f32>(texel.rgb / max(mask, 1.0e-4), mask);
}

@fragment
fn fs_particle(in: VertexOut) -> @location(0) vec4<f32> {
    let maskless = i32(round(in.p1.w));
    var texel = layer(textureSample(tex0, samp, in.uv0), maskless, 1);
    let layer1 = layer(textureSample(tex1, samp, in.uv1), maskless, 2);
    texel = mix(texel, texel * layer1, in.p0.z);
    let layer2 = layer(textureSample(tex2, samp, in.p1.yz), maskless, 4);
    texel = mix(texel, texel * layer2, in.p1.x);

    var c = in.color * texel;
    c.a = c.a * globals.g1.y;
    // A warp (`fs_warp_map`) is no particle.
    if c.a <= in.p0.w || in.p0.x > 1.5 {
        discard;
    }
    // What is left above the threshold is stretched over the whole range.
    c.a = (c.a - in.p0.w) / (1.0 - in.p0.w);
    // Soft particles, and the depth test (a fragment behind the scene fades to nothing).
    let scene = scene_view_depth(in.clip);
    let gap = scene - in.view_depth;
    var soft = in.p0.y;
    if soft <= 0.0 {
        soft = globals.g1.x;
    }
    var fade = select(1.0, clamp(gap / max(soft, 1.0e-4), 0.0, 1.0), soft > 0.0);
    if gap < 0.0 {
        fade = 0.0;
    }
    let a = clamp(c.a * fade, 0.0, 1.0);
    // Premultiplied: the blend is One, OneMinusSrcAlpha; additive writes no coverage.
    let additive = clamp(in.p0.x, 0.0, 1.0);
    return vec4<f32>(max(c.rgb, vec3<f32>(0.0)) * a, a * (1.0 - additive));
}

// How a distortion (FXR 607) or a radial blur (608) moves the scene behind it, added into a buffer
// `fs_warp` reads: rg a shift, ba the stretch to blur along, in screen uv. The slots of its vertex:
//   uv0    the normal map's uv (kind 3: the shift's direction); uv1 the place in the quad, 0..1
//   color  rgb the quad's middle in the world, a the strength
//   p0     x the kind: 2 by the normal map, 3 a stir (one way, turning), 4 a twist, 5 a radial blur;
//          y soft distance; z the shift in half quads (4: radians; 5: the share of the way to the
//          middle)
//   p1.w   as a particle's
@fragment
fn fs_warp_map(in: VertexOut) -> @location(0) vec4<f32> {
    let kind = i32(round(in.p0.x));
    let map = textureSample(tex0, samp, in.uv0);
    let mask = layer(textureSample(tex0, samp, in.uv1), i32(round(in.p1.w)), 1);
    let q = in.uv1 * 2.0 - 1.0;
    let r = length(q);
    // Pixels in half a quad, as it lies on the screen here.
    let dx = length(vec2<f32>(dpdx(q.x), dpdy(q.x)));
    let dy = length(vec2<f32>(dpdx(q.y), dpdy(q.y)));
    let half_px = vec2<f32>(1.0) / max(vec2<f32>(dx, dy), vec2<f32>(1.0e-4));

    let gap = scene_view_depth(in.clip) - in.view_depth;
    if kind < 2 || gap < 0.0 || r >= 1.0 {
        discard;
    }
    var soft = in.p0.y;
    if soft <= 0.0 {
        soft = globals.g1.x;
    }
    let near = select(1.0, clamp(gap / max(soft, 1.0e-4), 0.0, 1.0), soft > 0.0);
    let a = clamp(in.color.a, 0.0, 1.0) * near;

    if kind == 5 {
        let centre = globals.clip_from_world * vec4<f32>(in.color.rgb, 1.0);
        if centre.w <= 1.0e-3 {
            discard;
        }
        let ndc = centre.xy / centre.w;
        let middle = vec2<f32>(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
        let here = in.clip.xy * globals.screen.zw;
        return vec4<f32>(0.0, 0.0, (middle - here) * in.p0.z * a * mask.a * globals.g2.y);
    }
    // Only the ellipse inside the quad bends, and it lets go at its edge.
    let hold = (1.0 - smoothstep(0.6, 1.0, r)) * a * globals.g2.x;
    var shift = map.rg * 2.0 - vec2<f32>(1.0);
    if kind == 3 {
        shift = in.uv0;
    }
    shift *= in.p0.z * hold;
    if kind == 4 {
        let turn = in.p0.z * hold * (1.0 - r);
        let s = sin(turn);
        let k = cos(turn);
        shift = vec2<f32>(q.x * k - q.y * s, q.x * s + q.y * k) - q;
    }
    return vec4<f32>(shift * half_px * globals.screen.zw, 0.0, 0.0);
}

#endif

// ---- full-screen passes -----------------------------------------------------------------------

#ifdef POST

@group(0) @binding(0) var post_src: texture_2d<f32>;
@group(0) @binding(1) var post_samp: sampler;
@group(0) @binding(2) var<uniform> post_globals: Globals;
@group(0) @binding(3) var post_bloom: texture_2d<f32>;

struct FullOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex
fn vs_full(@builtin(vertex_index) i: u32) -> FullOut {
    var out: FullOut;
    let uv = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    out.clip = vec4<f32>(uv * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0), 0.0, 1.0);
    out.uv = uv;
    return out;
}

fn luma(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

// The first downsample: the bright part only (soft knee at the threshold).
@fragment
fn fs_bright(in: FullOut) -> @location(0) vec4<f32> {
    let texel = 1.0 / vec2<f32>(textureDimensions(post_src));
    var c = vec3<f32>(0.0);
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, 1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, 1.0)).rgb;
    c *= 0.25 * post_globals.g0.x;
    let threshold = post_globals.g0.z;
    let l = luma(c);
    let knee = max(l - threshold, 0.0) / max(l, 1.0e-4);
    return vec4<f32>(c * knee, 1.0);
}

@fragment
fn fs_down(in: FullOut) -> @location(0) vec4<f32> {
    let texel = 1.0 / vec2<f32>(textureDimensions(post_src));
    var c = vec3<f32>(0.0);
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, 1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, 1.0)).rgb;
    return vec4<f32>(c * 0.25, 1.0);
}

// Upsample: a tent over the smaller level, added into the larger (the pipeline blends One, One).
@fragment
fn fs_up(in: FullOut) -> @location(0) vec4<f32> {
    let texel = 1.0 / vec2<f32>(textureDimensions(post_src));
    var c = textureSample(post_src, post_samp, in.uv).rgb * 4.0;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, 0.0)).rgb * 2.0;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, 0.0)).rgb * 2.0;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(0.0, -1.0)).rgb * 2.0;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(0.0, 1.0)).rgb * 2.0;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, -1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(-1.0, 1.0)).rgb;
    c += textureSample(post_src, post_samp, in.uv + texel * vec2<f32>(1.0, 1.0)).rgb;
    return vec4<f32>(c / 16.0, 1.0);
}

// The world's frame moved and blurred as the warps say (`fs_warp_map`); outside them, as it was.
@fragment
fn fs_warp(in: FullOut) -> @location(0) vec4<f32> {
    let warp = clamp(
        textureSampleLevel(post_bloom, post_samp, in.uv, 0.0),
        vec4<f32>(-0.15),
        vec4<f32>(0.15),
    );
    let at = in.uv + warp.rg;
    var c = textureSampleLevel(post_src, post_samp, at, 0.0);
    if dot(warp.ba, warp.ba) > 1.0e-8 {
        for (var i = 1; i < 12; i++) {
            c += textureSampleLevel(post_src, post_samp, at + warp.ba * (f32(i) / 11.0), 0.0);
        }
        c = c / 12.0;
    }
    return c;
}

// The composite over the world's frame, which holds gamma-encoded colour until FFXGlow's combine
// decodes it: tone map the effects (exposure, a filmic shoulder), encode, and lay them over the
// frame premultiplied (the pipeline blends One, OneMinusSrcAlpha).
@fragment
fn fs_composite(in: FullOut) -> @location(0) vec4<f32> {
    let fx = textureSample(post_src, post_samp, in.uv);
    let bloom = textureSample(post_bloom, post_samp, in.uv).rgb * post_globals.g0.y;
    let hdr = fx.rgb * post_globals.g0.x + bloom;
    let white = max(post_globals.g0.w, 1.0);
    // Reinhard with a white point, per channel, then gamma.
    let mapped = hdr * (1.0 + hdr / (white * white)) / (1.0 + hdr);
    let encoded = pow(clamp(mapped, vec3<f32>(0.0), vec3<f32>(1.0)), vec3<f32>(1.0 / 2.2));
    return vec4<f32>(encoded, clamp(fx.a, 0.0, 1.0));
}
#endif
