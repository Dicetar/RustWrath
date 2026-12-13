//! The Elden Ring effect lane: a particle pipeline of its own for the Souls effects engine
//! (`benilla-souls`, `er_fx::engine`), drawn the way Elden Ring draws them.
//!
//! - Particles go into an HDR buffer of the effects' own (`Rgba16Float`, premultiplied: one
//!   blend, `One, OneMinusSrcAlpha`, mixes alpha-blended and additive parts by a vertex slot).
//! - Soft particles: each fragment fades by its distance in front of the scene's depth, and
//!   one behind the scene is not drawn (the pass has no depth attachment; it reads the depth).
//! - Bloom: the bright part of the buffer is downsampled through [`BLOOM_LEVELS`] halvings and
//!   added back up.
//! - Warps: distortions and radial blurs do not draw; they move the scene behind them. The last
//!   `g1.z` draws go into a buffer of shifts, and the world's frame is drawn again through it,
//!   before the composite.
//! - Composite: the buffer and its bloom are tone mapped (exposure, a white point) and laid over
//!   the world's frame, which holds gamma-encoded colour until FFXGlow's combine
//!   ([`crate::ffx_glow`]) decodes it. It runs after the main transparent pass.
//!
//! The contract is fixed and generic, so it lands with one restart and the engine's later work
//! needs none: [`ErFxFrame`] (the vertices, indices and draws the engine writes each frame, and
//! sixteen global numbers), [`ErFxVertex`] (position, two uvs, HDR colour and eight material
//! slots) and three textures per draw. What the shader does with them is `er_lane.wgsl`, which
//! [`shader_source`] includes and [`sync_shader`] re-inserts when its text changes, so a live
//! patch recompiles the pipelines.

use bevy::core_pipeline::core_3d::graph::{Core3d, Node3d};
use bevy::ecs::query::QueryItem;
use bevy::mesh::VertexBufferLayout;
use bevy::platform::collections::HashMap;
use bevy::prelude::*;
use bevy::render::render_asset::RenderAssets;
use bevy::render::render_graph::{
    NodeRunError, RenderGraphContext, RenderGraphExt, RenderLabel, ViewNode, ViewNodeRunner,
};
use bevy::render::render_resource::binding_types::{
    sampler, texture_2d, texture_depth_2d, texture_depth_2d_multisampled, uniform_buffer_sized,
};
use bevy::render::render_resource::*;
use bevy::render::renderer::{RenderContext, RenderDevice, RenderQueue};
use bevy::render::sync_world::MainEntity;
use bevy::render::texture::{CachedTexture, GpuImage, TextureCache};
use bevy::render::view::{ExtractedView, Msaa, ViewDepthTexture, ViewTarget};
use bevy::render::{Extract, ExtractSchedule, Render, RenderApp, RenderStartup, RenderSystems};
use bevy::shader::{Shader, ShaderDefVal};

use crate::view::WorldCamera;

/// One vertex: world position, the main texture's uv, the second layer's uv, linear HDR colour
/// (straight alpha) and two rows of material slots (`er_lane.wgsl` says what each is).
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq, bytemuck::Pod, bytemuck::Zeroable)]
pub struct ErFxVertex {
    pub pos: [f32; 3],
    pub uv0: [f32; 2],
    pub uv1: [f32; 2],
    pub color: [f32; 4],
    pub p0: [f32; 4],
    pub p1: [f32; 4],
}

/// One draw: `count` indices from `first`, with up to three textures (the default id is none:
/// white). A draw whose first texture is not on the GPU yet is skipped.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ErFxDraw {
    pub first: u32,
    pub count: u32,
    pub textures: [AssetId<Image>; 3],
}

/// What the engine draws this frame; cleared in `First`, written after the effect stream's clear.
#[derive(Resource, Clone, Debug, Default)]
pub struct ErFxFrame {
    /// The world camera this draws in; `None` draws nothing.
    pub cam: Option<Entity>,
    pub verts: Vec<ErFxVertex>,
    pub indices: Vec<u32>,
    pub draws: Vec<ErFxDraw>,
    /// `g0` = exposure, bloom strength, bloom threshold, white point; `g1` = soft distance by
    /// default, alpha scale; the rest free (`er_lane.wgsl`).
    pub globals: [f32; 16],
}

impl ErFxFrame {
    /// The globals before the engine writes its own.
    pub const DEFAULT_GLOBALS: [f32; 16] = [
        1.0, 0.6, 1.0, 4.0, //
        0.4, 1.0, 0.0, 0.0, //
        0.0, 0.0, 0.0, 0.0, //
        0.0, 0.0, 0.0, 0.0,
    ];
}

/// The halvings of the bloom chain.
pub const BLOOM_LEVELS: usize = 5;

/// The lane's shader text. Its body is patchable: a patch with new text re-inserts the shader
/// ([`sync_shader`]). A change to the text alone needs an edit here for `dx` to rebuild this crate:
/// text revision 3.
pub fn shader_source() -> &'static str {
    include_str!("er_lane.wgsl")
}

const SHADER: Handle<Shader> = bevy::asset::uuid_handle!("5e7f1a2b-0c3d-4e5f-8a6b-7c8d9e0f1a2b");

// ---------------------------------------------------------------- main world

fn clear_frame(mut frame: ResMut<ErFxFrame>) {
    if frame.cam.is_some() || !frame.draws.is_empty() {
        frame.cam = None;
        frame.verts.clear();
        frame.indices.clear();
        frame.draws.clear();
    }
}

/// The shader asset, inserted again whenever [`shader_source`] changes under a patch.
fn sync_shader(shaders: Option<ResMut<Assets<Shader>>>, mut last: Local<u64>) {
    let Some(mut shaders) = shaders else {
        return;
    };
    use std::hash::{Hash, Hasher};
    let source = shader_source();
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    source.hash(&mut hasher);
    let hash = hasher.finish() | 1;
    if *last == hash {
        return;
    }
    *last = hash;
    let _ = shaders.insert(
        SHADER.id(),
        Shader::from_wgsl(source, "benilla_world/particles/er_lane.wgsl"),
    );
}

/// The world camera's depth must be readable for soft particles.
fn readable_depth(mut cams: Query<&mut Camera3d, With<WorldCamera>>) {
    for mut cam in &mut cams {
        let usages = TextureUsages::from(cam.depth_texture_usages);
        if !usages.contains(TextureUsages::TEXTURE_BINDING) {
            cam.depth_texture_usages = (usages | TextureUsages::TEXTURE_BINDING).into();
        }
    }
}

// ---------------------------------------------------------------- render world

#[derive(Debug, Hash, PartialEq, Eq, Clone, RenderLabel)]
struct ErFxLabel;

/// The frame's copy in the render world, and its GPU buffers.
#[derive(Resource)]
struct ErFxRender {
    frame: ErFxFrame,
    vertices: RawBufferVec<ErFxVertex>,
    indices: RawBufferVec<u32>,
}

impl Default for ErFxRender {
    fn default() -> Self {
        Self {
            frame: ErFxFrame::default(),
            vertices: RawBufferVec::new(BufferUsages::VERTEX),
            indices: RawBufferVec::new(BufferUsages::INDEX),
        }
    }
}

/// The globals uniform: clip_from_world, view (camera, near), screen, g0..g3: 40 floats.
const GLOBALS_BYTES: u64 = 160;

#[derive(Resource)]
struct ErFxPipelines {
    particle_layout: BindGroupLayoutDescriptor,
    particle_layout_ms: BindGroupLayoutDescriptor,
    texture_layout: BindGroupLayoutDescriptor,
    post_layout: BindGroupLayoutDescriptor,
    particle: CachedRenderPipelineId,
    particle_ms: HashMap<u32, CachedRenderPipelineId>,
    bright: CachedRenderPipelineId,
    down: CachedRenderPipelineId,
    up: CachedRenderPipelineId,
    composite: HashMap<TextureFormat, CachedRenderPipelineId>,
    sampler: Sampler,
    clamp_sampler: Sampler,
    white: TextureView,
    globals: Buffer,
}

fn vertex_layout() -> VertexBufferLayout {
    VertexBufferLayout::from_vertex_formats(
        VertexStepMode::Vertex,
        vec![
            VertexFormat::Float32x3,
            VertexFormat::Float32x2,
            VertexFormat::Float32x2,
            VertexFormat::Float32x4,
            VertexFormat::Float32x4,
            VertexFormat::Float32x4,
        ],
    )
}

/// One blend component: `src·src_factor + dst·dst_factor`.
fn add(src_factor: BlendFactor, dst_factor: BlendFactor) -> BlendComponent {
    BlendComponent {
        src_factor,
        dst_factor,
        operation: BlendOperation::Add,
    }
}

fn premultiplied() -> BlendState {
    BlendState {
        color: add(BlendFactor::One, BlendFactor::OneMinusSrcAlpha),
        alpha: add(BlendFactor::One, BlendFactor::OneMinusSrcAlpha),
    }
}

fn particle_descriptor(
    layout: &BindGroupLayoutDescriptor,
    textures: &BindGroupLayoutDescriptor,
    multisampled: bool,
) -> RenderPipelineDescriptor {
    let defs: Vec<ShaderDefVal> = if multisampled {
        vec!["MULTISAMPLED".into()]
    } else {
        vec![]
    };
    RenderPipelineDescriptor {
        label: Some("er_fx_particles".into()),
        layout: vec![layout.clone(), textures.clone()],
        vertex: VertexState {
            shader: SHADER,
            shader_defs: defs.clone(),
            entry_point: Some("vs_particle".into()),
            buffers: vec![vertex_layout()],
        },
        fragment: Some(FragmentState {
            shader: SHADER,
            shader_defs: defs,
            entry_point: Some("fs_particle".into()),
            targets: vec![Some(ColorTargetState {
                format: ViewTarget::TEXTURE_FORMAT_HDR,
                blend: Some(premultiplied()),
                write_mask: ColorWrites::ALL,
            })],
        }),
        primitive: PrimitiveState {
            cull_mode: None,
            ..default()
        },
        ..default()
    }
}

/// The particles' pipeline writing shifts instead, each added to the others'.
fn warp_descriptor(
    layout: &BindGroupLayoutDescriptor,
    textures: &BindGroupLayoutDescriptor,
    multisampled: bool,
) -> RenderPipelineDescriptor {
    let mut out = particle_descriptor(layout, textures, multisampled);
    out.label = Some("er_fx_warps".into());
    if let Some(fragment) = out.fragment.as_mut() {
        fragment.entry_point = Some("fs_warp_map".into());
        for target in fragment.targets.iter_mut().flatten() {
            target.blend = Some(BlendState {
                color: add(BlendFactor::One, BlendFactor::One),
                alpha: add(BlendFactor::One, BlendFactor::One),
            });
        }
    }
    out
}

fn post_descriptor(
    layout: &BindGroupLayoutDescriptor,
    label: &'static str,
    entry: &'static str,
    format: TextureFormat,
    blend: Option<BlendState>,
) -> RenderPipelineDescriptor {
    RenderPipelineDescriptor {
        label: Some(label.into()),
        layout: vec![layout.clone()],
        vertex: VertexState {
            shader: SHADER,
            shader_defs: vec!["POST".into()],
            entry_point: Some("vs_full".into()),
            buffers: vec![],
        },
        fragment: Some(FragmentState {
            shader: SHADER,
            shader_defs: vec!["POST".into()],
            entry_point: Some(entry.into()),
            targets: vec![Some(ColorTargetState {
                format,
                blend,
                write_mask: ColorWrites::ALL,
            })],
        }),
        ..default()
    }
}

fn init_pipelines(
    mut commands: Commands,
    device: Res<RenderDevice>,
    queue: Res<RenderQueue>,
    pipeline_cache: Res<PipelineCache>,
) {
    let globals_entry = || uniform_buffer_sized(false, std::num::NonZero::new(GLOBALS_BYTES));
    let particle_layout = BindGroupLayoutDescriptor::new(
        "er_fx_particle_layout",
        &BindGroupLayoutEntries::sequential(
            ShaderStages::VERTEX_FRAGMENT,
            (globals_entry(), texture_depth_2d()),
        ),
    );
    let particle_layout_ms = BindGroupLayoutDescriptor::new(
        "er_fx_particle_layout_ms",
        &BindGroupLayoutEntries::sequential(
            ShaderStages::VERTEX_FRAGMENT,
            (globals_entry(), texture_depth_2d_multisampled()),
        ),
    );
    let tex = || texture_2d(TextureSampleType::Float { filterable: true });
    let texture_layout = BindGroupLayoutDescriptor::new(
        "er_fx_texture_layout",
        &BindGroupLayoutEntries::sequential(
            ShaderStages::FRAGMENT,
            (tex(), tex(), tex(), sampler(SamplerBindingType::Filtering)),
        ),
    );
    let post_layout = BindGroupLayoutDescriptor::new(
        "er_fx_post_layout",
        &BindGroupLayoutEntries::sequential(
            ShaderStages::FRAGMENT,
            (
                tex(),
                sampler(SamplerBindingType::Filtering),
                globals_entry(),
                tex(),
            ),
        ),
    );
    let particle = pipeline_cache.queue_render_pipeline(particle_descriptor(
        &particle_layout,
        &texture_layout,
        false,
    ));
    let hdr = ViewTarget::TEXTURE_FORMAT_HDR;
    let bright = pipeline_cache.queue_render_pipeline(post_descriptor(
        &post_layout,
        "er_fx_bright",
        "fs_bright",
        hdr,
        None,
    ));
    let down = pipeline_cache.queue_render_pipeline(post_descriptor(
        &post_layout,
        "er_fx_down",
        "fs_down",
        hdr,
        None,
    ));
    let up = pipeline_cache.queue_render_pipeline(post_descriptor(
        &post_layout,
        "er_fx_up",
        "fs_up",
        hdr,
        Some(BlendState {
            color: add(BlendFactor::One, BlendFactor::One),
            alpha: add(BlendFactor::One, BlendFactor::One),
        }),
    ));
    let sampler = device.create_sampler(&SamplerDescriptor {
        label: Some("er_fx_repeat"),
        address_mode_u: AddressMode::Repeat,
        address_mode_v: AddressMode::Repeat,
        mag_filter: FilterMode::Linear,
        min_filter: FilterMode::Linear,
        mipmap_filter: FilterMode::Linear,
        ..default()
    });
    let clamp_sampler = device.create_sampler(&SamplerDescriptor {
        label: Some("er_fx_clamp"),
        mag_filter: FilterMode::Linear,
        min_filter: FilterMode::Linear,
        ..default()
    });
    let white = device
        .create_texture_with_data(
            &queue,
            &TextureDescriptor {
                label: Some("er_fx_white"),
                size: Extent3d {
                    width: 1,
                    height: 1,
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: TextureDimension::D2,
                format: TextureFormat::Rgba8Unorm,
                usage: TextureUsages::TEXTURE_BINDING | TextureUsages::COPY_DST,
                view_formats: &[],
            },
            TextureDataOrder::LayerMajor,
            &[255, 255, 255, 255],
        )
        .create_view(&TextureViewDescriptor::default());
    let globals = device.create_buffer(&BufferDescriptor {
        label: Some("er_fx_globals"),
        size: GLOBALS_BYTES,
        usage: BufferUsages::UNIFORM | BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    commands.insert_resource(ErFxPipelines {
        particle_layout,
        particle_layout_ms,
        texture_layout,
        post_layout,
        particle,
        particle_ms: HashMap::default(),
        bright,
        down,
        up,
        composite: HashMap::default(),
        sampler,
        clamp_sampler,
        white,
        globals,
    });
}

fn extract_frame(mut render: ResMut<ErFxRender>, frame: Extract<Res<ErFxFrame>>) {
    let into = &mut render.frame;
    into.cam = frame.cam;
    into.globals = frame.globals;
    into.verts.clear();
    into.verts.extend_from_slice(&frame.verts);
    into.indices.clear();
    into.indices.extend_from_slice(&frame.indices);
    into.draws.clear();
    into.draws.extend_from_slice(&frame.draws);
}

fn upload(device: Res<RenderDevice>, queue: Res<RenderQueue>, mut render: ResMut<ErFxRender>) {
    let render = &mut *render;
    if render.frame.draws.is_empty() {
        return;
    }
    render.vertices.clear();
    for v in &render.frame.verts {
        render.vertices.push(*v);
    }
    render.indices.clear();
    for i in &render.frame.indices {
        render.indices.push(*i);
    }
    render.vertices.write_buffer(&device, &queue);
    render.indices.write_buffer(&device, &queue);
}

/// One view's buffers: the HDR accumulation and the bloom chain.
#[derive(Component)]
struct ErFxViewTextures {
    acc: CachedTexture,
    mips: Vec<CachedTexture>,
    particle: CachedRenderPipelineId,
    composite: CachedRenderPipelineId,
    multisampled: bool,
}

fn prepare_views(
    mut commands: Commands,
    mut cache: ResMut<TextureCache>,
    device: Res<RenderDevice>,
    pipeline_cache: Res<PipelineCache>,
    mut pipelines: ResMut<ErFxPipelines>,
    render: Res<ErFxRender>,
    views: Query<(Entity, &MainEntity, &ViewTarget, &Msaa), With<ExtractedView>>,
) {
    for (entity, main, target, msaa) in &views {
        let ours = !render.frame.draws.is_empty() && render.frame.cam == Some(main.id());
        if !ours {
            commands
                .entity(entity)
                .remove::<(ErFxViewTextures, ErFxWarp)>();
            continue;
        }
        let size = target.main_texture().size();
        let mut tex = |label: &'static str, width: u32, height: u32| {
            cache.get(
                &device,
                TextureDescriptor {
                    label: Some(label),
                    size: Extent3d {
                        width: width.max(1),
                        height: height.max(1),
                        depth_or_array_layers: 1,
                    },
                    mip_level_count: 1,
                    sample_count: 1,
                    dimension: TextureDimension::D2,
                    format: ViewTarget::TEXTURE_FORMAT_HDR,
                    usage: TextureUsages::RENDER_ATTACHMENT | TextureUsages::TEXTURE_BINDING,
                    view_formats: &[],
                },
            )
        };
        let acc = tex("er_fx_acc", size.width, size.height);
        const MIP_LABELS: [&str; BLOOM_LEVELS] = [
            "er_fx_bloom_1",
            "er_fx_bloom_2",
            "er_fx_bloom_3",
            "er_fx_bloom_4",
            "er_fx_bloom_5",
        ];
        let mips = MIP_LABELS
            .iter()
            .enumerate()
            .map(|(i, label)| tex(label, size.width >> (i + 1), size.height >> (i + 1)))
            .collect();
        let samples = msaa.samples();
        let multisampled = samples > 1;
        let particle = if multisampled {
            let layout = pipelines.particle_layout_ms.clone();
            let textures = pipelines.texture_layout.clone();
            *pipelines.particle_ms.entry(samples).or_insert_with(|| {
                pipeline_cache.queue_render_pipeline(particle_descriptor(&layout, &textures, true))
            })
        } else {
            pipelines.particle
        };
        let format = target.main_texture_format();
        let post = pipelines.post_layout.clone();
        let composite = *pipelines.composite.entry(format).or_insert_with(|| {
            pipeline_cache.queue_render_pipeline(post_descriptor(
                &post,
                "er_fx_composite",
                "fs_composite",
                format,
                Some(premultiplied()),
            ))
        });
        if warps(&render.frame) > 0 {
            let map = tex("er_fx_warp", size.width, size.height);
            // The pipelines are kept beside the multisampled ones, under keys no sample count has.
            const WRITE: u32 = 1 << 16;
            const APPLY: u32 = 1 << 17;
            let layout = if multisampled {
                pipelines.particle_layout_ms.clone()
            } else {
                pipelines.particle_layout.clone()
            };
            let images = pipelines.texture_layout.clone();
            let write = *pipelines
                .particle_ms
                .entry(WRITE | samples)
                .or_insert_with(|| {
                    pipeline_cache.queue_render_pipeline(warp_descriptor(
                        &layout,
                        &images,
                        multisampled,
                    ))
                });
            let post = pipelines.post_layout.clone();
            let hdr = u32::from(format == ViewTarget::TEXTURE_FORMAT_HDR);
            let apply = *pipelines.particle_ms.entry(APPLY | hdr).or_insert_with(|| {
                pipeline_cache.queue_render_pipeline(post_descriptor(
                    &post,
                    "er_fx_warp",
                    "fs_warp",
                    format,
                    None,
                ))
            });
            commands
                .entity(entity)
                .insert(ErFxWarp { map, write, apply });
        } else {
            commands.entity(entity).remove::<ErFxWarp>();
        }
        commands.entity(entity).insert(ErFxViewTextures {
            acc,
            mips,
            particle,
            composite,
            multisampled,
        });
    }
}

/// A view's warp this frame: the buffer of shifts and the two pipelines, when something warps.
#[derive(Component)]
struct ErFxWarp {
    map: CachedTexture,
    write: CachedRenderPipelineId,
    apply: CachedRenderPipelineId,
}

/// How many of the frame's draws, at its end, are warps (`g1.z`).
fn warps(frame: &ErFxFrame) -> usize {
    (frame.globals[6].max(0.0) as usize).min(frame.draws.len())
}

#[derive(Default)]
struct ErFxNode;

impl ViewNode for ErFxNode {
    type ViewQuery = (
        &'static ViewTarget,
        &'static ViewDepthTexture,
        &'static ExtractedView,
        &'static ErFxViewTextures,
        Option<&'static ErFxWarp>,
    );

    fn run<'w>(
        &self,
        _graph: &mut RenderGraphContext,
        render_context: &mut RenderContext<'w>,
        (target, depth, view, textures, warp): QueryItem<'w, '_, Self::ViewQuery>,
        world: &'w World,
    ) -> Result<(), NodeRunError> {
        let render = world.resource::<ErFxRender>();
        if render.frame.draws.is_empty() {
            return Ok(());
        }
        let pipelines = world.resource::<ErFxPipelines>();
        let cache = world.resource::<PipelineCache>();
        let (Some(particle), Some(bright), Some(down), Some(up), Some(composite)) = (
            cache.get_render_pipeline(textures.particle),
            cache.get_render_pipeline(pipelines.bright),
            cache.get_render_pipeline(pipelines.down),
            cache.get_render_pipeline(pipelines.up),
            cache.get_render_pipeline(textures.composite),
        ) else {
            return Ok(()); // still compiling
        };
        let (Some(vertices), Some(indices)) = (render.vertices.buffer(), render.indices.buffer())
        else {
            return Ok(());
        };
        let images = world.resource::<RenderAssets<GpuImage>>();
        let device = render_context.render_device().clone();

        // The globals: clip_from_world, camera and near, screen, then the engine's sixteen.
        let clip_from_world = view
            .clip_from_world
            .unwrap_or_else(|| view.clip_from_view * view.world_from_view.to_matrix().inverse());
        let cam = view.world_from_view.translation();
        let size = target.main_texture().size();
        let (w, h) = (size.width as f32, size.height as f32);
        let mut globals = [0.0f32; 40];
        globals[..16].copy_from_slice(&clip_from_world.to_cols_array());
        globals[16..20].copy_from_slice(&[cam.x, cam.y, cam.z, view.clip_from_view.w_axis.z]);
        globals[20..24].copy_from_slice(&[w, h, 1.0 / w.max(1.0), 1.0 / h.max(1.0)]);
        globals[24..40].copy_from_slice(&render.frame.globals);
        world.resource::<RenderQueue>().write_buffer(
            &pipelines.globals,
            0,
            bytemuck::cast_slice(&globals),
        );

        let particle_layout = if textures.multisampled {
            &pipelines.particle_layout_ms
        } else {
            &pipelines.particle_layout
        };
        let view_bind = device.create_bind_group(
            "er_fx_view",
            &cache.get_bind_group_layout(particle_layout),
            &BindGroupEntries::sequential((pipelines.globals.as_entire_binding(), depth.view())),
        );
        let texture_layout = cache.get_bind_group_layout(&pipelines.texture_layout);
        let view_of = |id: AssetId<Image>| -> Option<&TextureView> {
            if id == AssetId::default() {
                return Some(&pipelines.white);
            }
            images.get(id).map(|image| &image.texture_view)
        };
        let mut binds = Vec::with_capacity(render.frame.draws.len());
        let mut warp_binds = Vec::new();
        let first_warp = render.frame.draws.len() - warps(&render.frame);
        for (i, draw) in render.frame.draws.iter().enumerate() {
            let (Some(t0), Some(t1), Some(t2)) = (
                view_of(draw.textures[0]),
                view_of(draw.textures[1]).or(Some(&pipelines.white)),
                view_of(draw.textures[2]).or(Some(&pipelines.white)),
            ) else {
                continue;
            };
            let into = if i < first_warp {
                &mut binds
            } else {
                &mut warp_binds
            };
            into.push((
                draw,
                device.create_bind_group(
                    "er_fx_textures",
                    &texture_layout,
                    &BindGroupEntries::sequential((t0, t1, t2, &pipelines.sampler)),
                ),
            ));
        }

        // 1. The particles into the HDR buffer.
        {
            let mut pass =
                render_context
                    .command_encoder()
                    .begin_render_pass(&RenderPassDescriptor {
                        label: Some("er_fx_particles"),
                        color_attachments: &[Some(RenderPassColorAttachment {
                            view: &textures.acc.default_view,
                            depth_slice: None,
                            resolve_target: None,
                            ops: Operations {
                                load: LoadOp::Clear(Default::default()),
                                store: StoreOp::Store,
                            },
                        })],
                        depth_stencil_attachment: None,
                        timestamp_writes: None,
                        occlusion_query_set: None,
                    });
            pass.set_pipeline(particle);
            pass.set_bind_group(0, &view_bind, &[]);
            pass.set_vertex_buffer(0, *vertices.slice(..));
            pass.set_index_buffer(*indices.slice(..), IndexFormat::Uint32);
            for (draw, bind) in &binds {
                pass.set_bind_group(1, bind, &[]);
                pass.draw_indexed(draw.first..draw.first + draw.count, 0, 0..1);
            }
        }

        // The warps into their buffer of shifts, when their pipelines are ready.
        let warp = warp.filter(|_| !warp_binds.is_empty()).and_then(|w| {
            Some((
                w,
                cache.get_render_pipeline(w.write)?,
                cache.get_render_pipeline(w.apply)?,
            ))
        });
        if let Some((warp, write, _)) = warp {
            let mut pass =
                render_context
                    .command_encoder()
                    .begin_render_pass(&RenderPassDescriptor {
                        label: Some("er_fx_warps"),
                        color_attachments: &[Some(RenderPassColorAttachment {
                            view: &warp.map.default_view,
                            depth_slice: None,
                            resolve_target: None,
                            ops: Operations {
                                load: LoadOp::Clear(Default::default()),
                                store: StoreOp::Store,
                            },
                        })],
                        depth_stencil_attachment: None,
                        timestamp_writes: None,
                        occlusion_query_set: None,
                    });
            pass.set_pipeline(write);
            pass.set_bind_group(0, &view_bind, &[]);
            pass.set_vertex_buffer(0, *vertices.slice(..));
            pass.set_index_buffer(*indices.slice(..), IndexFormat::Uint32);
            for (draw, bind) in &warp_binds {
                pass.set_bind_group(1, bind, &[]);
                pass.draw_indexed(draw.first..draw.first + draw.count, 0, 0..1);
            }
        }

        // 2. Bloom: bright part down the chain, then back up, added.
        let post_layout = cache.get_bind_group_layout(&pipelines.post_layout);
        let post_bind = |src: &TextureView| {
            device.create_bind_group(
                "er_fx_post",
                &post_layout,
                &BindGroupEntries::sequential((
                    src,
                    &pipelines.clamp_sampler,
                    pipelines.globals.as_entire_binding(),
                    &pipelines.white,
                )),
            )
        };
        let mut full = |label: &'static str,
                        pipeline: &RenderPipeline,
                        bind: &BindGroup,
                        dst: &TextureView,
                        load: LoadOp<_>| {
            let mut pass =
                render_context
                    .command_encoder()
                    .begin_render_pass(&RenderPassDescriptor {
                        label: Some(label),
                        color_attachments: &[Some(RenderPassColorAttachment {
                            view: dst,
                            depth_slice: None,
                            resolve_target: None,
                            ops: Operations {
                                load,
                                store: StoreOp::Store,
                            },
                        })],
                        depth_stencil_attachment: None,
                        timestamp_writes: None,
                        occlusion_query_set: None,
                    });
            pass.set_pipeline(pipeline);
            pass.set_bind_group(0, bind, &[]);
            pass.draw(0..3, 0..1);
        };
        let clear = LoadOp::Clear(Default::default());
        full(
            "er_fx_bright",
            bright,
            &post_bind(&textures.acc.default_view),
            &textures.mips[0].default_view,
            clear,
        );
        for i in 1..textures.mips.len() {
            full(
                "er_fx_down",
                down,
                &post_bind(&textures.mips[i - 1].default_view),
                &textures.mips[i].default_view,
                clear,
            );
        }
        for i in (1..textures.mips.len()).rev() {
            full(
                "er_fx_up",
                up,
                &post_bind(&textures.mips[i].default_view),
                &textures.mips[i - 1].default_view,
                LoadOp::Load,
            );
        }

        // 3. The world's frame through the warps, into the view's other main texture.
        if let Some((warp, _, apply)) = warp {
            let frame = target.post_process_write();
            let bind = device.create_bind_group(
                "er_fx_warp",
                &post_layout,
                &BindGroupEntries::sequential((
                    frame.source,
                    &pipelines.clamp_sampler,
                    pipelines.globals.as_entire_binding(),
                    &warp.map.default_view,
                )),
            );
            full("er_fx_warp", apply, &bind, frame.destination, clear);
        }

        // 4. The composite over the world's frame.
        let composite_bind = device.create_bind_group(
            "er_fx_composite",
            &post_layout,
            &BindGroupEntries::sequential((
                &textures.acc.default_view,
                &pipelines.clamp_sampler,
                pipelines.globals.as_entire_binding(),
                &textures.mips[0].default_view,
            )),
        );
        full(
            "er_fx_composite",
            composite,
            &composite_bind,
            target.main_texture_view(),
            LoadOp::Load,
        );
        Ok(())
    }
}

/// The lane: [`ErFxFrame`] in the main world, the passes after the main transparent pass.
/// Adding it is a restart; everything it then draws is the engine's, patchable.
pub struct ErFxLanePlugin;

impl Plugin for ErFxLanePlugin {
    fn build(&self, app: &mut App) {
        app.init_resource::<ErFxFrame>()
            .add_systems(First, clear_frame)
            .add_systems(Update, (sync_shader, readable_depth));
        let Some(render_app) = app.get_sub_app_mut(RenderApp) else {
            return;
        };
        render_app
            .init_resource::<ErFxRender>()
            .add_systems(RenderStartup, init_pipelines)
            .add_systems(ExtractSchedule, extract_frame)
            .add_systems(
                Render,
                (
                    upload.in_set(RenderSystems::PrepareResources),
                    prepare_views.in_set(RenderSystems::PrepareResources),
                ),
            )
            .add_render_graph_node::<ViewNodeRunner<ErFxNode>>(Core3d, ErFxLabel)
            .add_render_graph_edges(
                Core3d,
                (Node3d::MainTransparentPass, ErFxLabel, Node3d::EndMainPass),
            );
    }
}
