//! The Souls HUD: the predicted stamina bar (bottom centre), a mode chip at its left end, a
//! marker on the locked-on unit, and a windup bar under each striking enemy's nameplate (under
//! its head when it has none), clear of its name ([`super::server`]). Plain coloured quads above the world (no text yet). Hidden when Souls
//! combat is off, the `hud` switch is off, or there is no local player.
//!
//! The bar is green; red for a moment after a press refused for stamina, blue while guarding,
//! yellow while sprinting. The chip is gold with the kit's table, grey on the stock fallback; it
//! turns teal while the server script answers. The marker is red, gold while a riposte is open. A
//! strike bar is a dark track the length of the windup. A pale zone at its end and a white tick
//! where the zone starts mark the dodge window: a roll pressed once the fill passes the tick covers
//! the strike. The fill is the strike's kind colour (orange, blue for a thrust, purple for a
//! slam) and turns near-white inside the zone; dimmed for a strike on someone else.
//!
//! A thin blue mana line sits under the stamina bar while the player has mana (every class has it on
//! a server with mod-rustwrath's mana feature; weapon skills spend it): [`mana_fraction`].
//!
//! Riding, the mount's health runs beside the load meter to the bar's right end ([`MountBar`]).
//! A short equip load meter sits under the mana line at the bar's left end ([`LoadMeter`]): the
//! share of capacity carried, teal while light, sand medium, orange heavy, red overloaded, with
//! ticks at 30 % and 70 %.
//!
//! The weapon skill chip sits at the bar's right end while a weapon with a skill is held
//! ([`SkillChip`]): blue when ready, grey over the share of its cooldown still to run, red for a
//! moment after a refused press or while mana is short of its cost.
//!
//! While crouched, the eye meter sits over the bar ([`super::server::Eye`]): a dark track (red
//! while the stealth is broken) filled with the highest suspicion around, pale while unnoticed,
//! yellow once a creature looks, orange once it comes to investigate, red when it spots us; a
//! dot of the same colour hangs over that creature. A sneak attack flashes the meter white.

use benilla_world::view::WorldCamera;
use bevy::prelude::*;

use super::server::{Eye, EyeMode, SoulsLink, StrikeKind};
use super::{current_kit, souls_on, SoulsConfig, SoulsState};
use crate::combat_kit::PlayerKit;
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::entities::{overhead_anchor, BoneAttach, OverheadFallback};
use crate::net::{ObjectStore, SelfGuid, SelfPlayer};
use crate::vplates::{gx_px, plate_basis, VPlates, PLATE_H, PLATE_LIFT};
use crate::wrath::WrathWorldView;

const BAR_WIDTH: f32 = 320.0;
const BAR_HEIGHT: f32 = 10.0;
const BAR_BOTTOM: f32 = 172.0;
const CHIP: f32 = 14.0;
/// The mana line under the stamina bar: its height and its gap under the bar, px.
const MANA_HEIGHT: f32 = 4.0;
const MANA_GAP: f32 = 2.0;
const MARKER: f32 = 10.0;
/// The marker sits this far above the locked unit's feet, yards.
const MARKER_HEIGHT_YARDS: f32 = 1.6;
/// Strike bars: how many can show at once, their full size, and the gap under the plate (or the
/// head), px.
const STRIKE_BARS: u8 = 4;
const STRIKE_WIDTH: f32 = 84.0;
const STRIKE_HEIGHT: f32 = 8.0;
/// The tick at the dodge zone's start: its width, and how far it reaches above and below the
/// track, px.
const STRIKE_TICK: f32 = 2.0;
const STRIKE_TICK_OVERHANG: f32 = 3.0;
const STRIKE_GAP: f32 = 3.0;
/// The creature stance (ER poise) bar: its size, and its gap over the plate, px.
const POISE_WIDTH: f32 = 88.0;
const POISE_HEIGHT: f32 = 5.0;
const POISE_GAP: f32 = 16.0;
/// A stance reading stays up this long after it arrived, seconds.
const POISE_SHOW_SECONDS: f32 = 5.0;
/// The eye meter: its size and its gap over the stamina bar, px.
const EYE_WIDTH: f32 = 96.0;
const EYE_HEIGHT: f32 = 6.0;
const EYE_GAP: f32 = 8.0;
/// The dot over the watching creature: its size, px, and its height over the feet, yards.
const EYE_MARK: f32 = 8.0;
const EYE_MARK_HEIGHT_YARDS: f32 = 2.4;

/// One HUD quad.
#[derive(Component, Clone, Copy, PartialEq, Eq, Debug)]
pub(super) enum HudPart {
    Bar,
    Fill,
    Chip,
    Lock,
    /// The n-th strike bar's track; the four below are its children.
    Strike(u8),
    /// The dodge zone: from [`super::server::StrikeShown::dodge_from`] to the end.
    StrikeZone(u8),
    /// The windup so far.
    StrikeFill(u8),
    /// The tick where the dodge zone starts.
    StrikeTick(u8),
    /// The tick where the parry window starts, inside the dodge zone.
    StrikeParry(u8),
    /// The stance bar over a creature's plate, and its fill.
    Poise,
    PoiseFill,
    /// The mana line under the stamina bar, and its fill.
    Mana,
    ManaFill,
    /// The eye meter's track; the fill is its child.
    Eye,
    EyeFill,
    /// The dot over the creature holding the suspicion.
    EyeMark,
}

/// The weapon skill chip at the stamina bar's right end, and its cooldown fill. Spawned lazily by
/// [`drive_hud`] (a live patch adds no startup system), so not a [`HudPart`].
#[derive(Component, Clone, Copy, PartialEq, Eq, Debug)]
pub(super) enum SkillChip {
    Frame,
    /// Grey over the share of the cooldown still to run.
    Cooldown,
}

/// The skill chip's colour: red for a refusal's flash or while mana is short, else blue.
fn skill_chip_color(refused: bool, mana_short: bool) -> Color {
    if refused || mana_short {
        Color::srgb(0.85, 0.15, 0.1)
    } else {
        Color::srgb(0.25, 0.5, 0.95)
    }
}

/// The equip load meter under the stamina bar's left end: a dark track, filled to the share of
/// the capacity carried in the tier's colour, with ticks at the light and heavy thresholds (30 %
/// and 70 %). Spawned lazily by [`drive_load_meter`] (a live patch adds no startup system), so
/// not a [`HudPart`]. The server names the percent and the tier in chat when the tier changes.
#[derive(Component, Clone, Copy, PartialEq, Eq, Debug)]
pub(super) enum LoadMeter {
    Track,
    Fill,
    Tick,
}

/// The load meter's size, its gap under the mana line, and its tick's overhang, px.
const LOAD_WIDTH: f32 = 72.0;
const LOAD_HEIGHT: f32 = 4.0;
const LOAD_GAP: f32 = 3.0;
const LOAD_TICK: f32 = 1.0;
/// The tier thresholds the ticks mark, percent of capacity.
const LOAD_TICKS: [f32; 2] = [30.0, 70.0];

/// The load meter fill's colour for a tier.
fn load_color(tier: super::server::LoadTier) -> Color {
    use super::server::LoadTier;
    match tier {
        LoadTier::Light => Color::srgb(0.3, 0.8, 0.75),
        LoadTier::Medium => Color::srgb(0.8, 0.75, 0.45),
        LoadTier::Heavy => Color::srgb(0.95, 0.55, 0.15),
        LoadTier::Overloaded => Color::srgb(0.9, 0.15, 0.1),
    }
}

/// Spawn the load meter, hidden; [`drive_load_meter`] shows and fills it.
fn spawn_load_meter(commands: &mut Commands) {
    commands
        .spawn((
            LoadMeter::Track,
            Node {
                position_type: PositionType::Absolute,
                left: Val::Percent(50.0),
                bottom: Val::Px(BAR_BOTTOM - MANA_GAP - MANA_HEIGHT - LOAD_GAP - LOAD_HEIGHT),
                width: Val::Px(LOAD_WIDTH),
                height: Val::Px(LOAD_HEIGHT),
                margin: UiRect {
                    left: Val::Px(-BAR_WIDTH / 2.0),
                    ..default()
                },
                ..default()
            },
            BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.6)),
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|track| {
            track.spawn((
                LoadMeter::Fill,
                Node {
                    width: Val::Percent(0.0),
                    height: Val::Percent(100.0),
                    ..default()
                },
                BackgroundColor(load_color(super::server::LoadTier::Medium)),
                Visibility::Inherited,
            ));
            for at in LOAD_TICKS {
                track.spawn((
                    LoadMeter::Tick,
                    Node {
                        position_type: PositionType::Absolute,
                        left: Val::Percent(at),
                        top: Val::Px(-LOAD_TICK),
                        width: Val::Px(1.0),
                        height: Val::Px(LOAD_HEIGHT + 2.0 * LOAD_TICK),
                        ..default()
                    },
                    BackgroundColor(Color::srgba(1.0, 1.0, 1.0, 0.7)),
                    Visibility::Inherited,
                ));
            }
        });
}

/// The equip load meter: shown while the Souls HUD is and the server has sent our load.
pub(super) fn drive_load_meter(
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    link: Res<SoulsLink>,
    me: Query<(), With<SelfPlayer>>,
    mut commands: Commands,
    mut meter: Query<(&LoadMeter, &mut Node, &mut BackgroundColor, &mut Visibility)>,
) {
    let on = souls_on(&view) && config.features.hud && me.single().is_ok();
    let load = super::server::equip_load(&link).filter(|_| on);
    if meter.is_empty() {
        if load.is_some() {
            spawn_load_meter(&mut commands);
        }
        return;
    }
    for (part, mut node, mut color, mut visibility) in &mut meter {
        match (part, load) {
            (LoadMeter::Track, None) => {
                if *visibility != Visibility::Hidden {
                    *visibility = Visibility::Hidden;
                }
            }
            (LoadMeter::Track, Some(_)) => {
                if *visibility != Visibility::Visible {
                    *visibility = Visibility::Visible;
                }
            }
            (LoadMeter::Fill, Some((tier, percent))) => {
                // An older server sends no percent: the fill stands at the tier's middle.
                let share = percent.map_or(
                    match tier {
                        super::server::LoadTier::Light => 15.0,
                        super::server::LoadTier::Medium => 50.0,
                        super::server::LoadTier::Heavy => 85.0,
                        super::server::LoadTier::Overloaded => 100.0,
                    },
                    |percent| (percent as f32).min(100.0),
                );
                let width = Val::Percent(share);
                if node.width != width {
                    node.width = width;
                }
                let want = load_color(tier);
                if color.0 != want {
                    color.0 = want;
                }
            }
            _ => {}
        }
    }
}

/// The mount's health, beside the load meter under the mana line: a dark track and its fill.
/// Spawned lazily by [`drive_mount_bar`], as the load meter is.
#[derive(Component, Clone, Copy, PartialEq, Eq, Debug)]
pub(super) enum MountBar {
    Track,
    Fill,
}

/// The mount bar's gap to the load meter, px; it runs to the stamina bar's right end.
const MOUNT_GAP: f32 = 6.0;
/// Below this share the mount is about to throw its rider: the bar turns red.
const MOUNT_LOW: f32 = 0.3;

/// The mount's health: shown while the server keeps one and we ride.
pub(super) fn drive_mount_bar(
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    me: Query<(), With<SelfPlayer>>,
    mut commands: Commands,
    mut bar: Query<(&MountBar, &mut Node, &mut BackgroundColor, &mut Visibility)>,
) {
    let on = souls_on(&view) && config.features.hud && me.single().is_ok();
    let health = super::riding::mount_health().filter(|_| on);
    if bar.is_empty() {
        if health.is_some() {
            commands
                .spawn((
                    MountBar::Track,
                    Node {
                        position_type: PositionType::Absolute,
                        ..default()
                    },
                    BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.6)),
                    GlobalZIndex(900),
                    Visibility::Hidden,
                ))
                .with_children(|track| {
                    track.spawn((
                        MountBar::Fill,
                        Node {
                            width: Val::Percent(100.0),
                            height: Val::Percent(100.0),
                            ..default()
                        },
                        BackgroundColor(Color::NONE),
                        Visibility::Inherited,
                    ));
                });
        }
        return;
    }
    let place = benilla_app::live::var(PLACE, StaminaPlace::STOCK);
    let left = LOAD_WIDTH + MOUNT_GAP;
    for (part, mut node, mut color, mut visibility) in &mut bar {
        match part {
            MountBar::Track => {
                let want = if health.is_some() {
                    Visibility::Visible
                } else {
                    Visibility::Hidden
                };
                if *visibility != want {
                    *visibility = want;
                }
                set_anchored(
                    &mut node,
                    &place,
                    [
                        left - BAR_WIDTH / 2.0,
                        MANA_DY - LOAD_GAP - LOAD_HEIGHT,
                        BAR_WIDTH - left,
                        LOAD_HEIGHT,
                    ],
                );
            }
            MountBar::Fill => {
                let Some(health) = health else { continue };
                let width = Val::Percent(health.clamp(0.0, 1.0) * 100.0);
                if node.width != width {
                    node.width = width;
                }
                let want = if health <= MOUNT_LOW {
                    Color::srgb(0.9, 0.15, 0.1)
                } else {
                    Color::srgb(0.72, 0.5, 0.28)
                };
                if color.0 != want {
                    color.0 = want;
                }
            }
        }
    }
}

/// The share of `cooldown` (its end and its length, seconds) still to run at `now`, `0..=1`.
fn cooldown_left(now: f32, cooldown: Option<super::skill::SkillCooldown>) -> f32 {
    let Some(cooldown) = cooldown.filter(|cooldown| cooldown.ends_at > now) else {
        return 0.0;
    };
    if cooldown.total <= 0.0 {
        return 1.0;
    }
    ((cooldown.ends_at - now) / cooldown.total).clamp(0.0, 1.0)
}

/// Spawn the skill chip, hidden; [`drive_hud`] shows and fills it.
fn spawn_skill_chip(commands: &mut Commands) {
    commands
        .spawn((
            SkillChip::Frame,
            Node {
                position_type: PositionType::Absolute,
                left: Val::Percent(50.0),
                bottom: Val::Px(BAR_BOTTOM - (CHIP - BAR_HEIGHT) / 2.0),
                width: Val::Px(CHIP),
                height: Val::Px(CHIP),
                margin: UiRect {
                    left: Val::Px(BAR_WIDTH / 2.0 + 6.0),
                    ..default()
                },
                ..default()
            },
            BackgroundColor(skill_chip_color(false, false)),
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|chip| {
            chip.spawn((
                SkillChip::Cooldown,
                Node {
                    position_type: PositionType::Absolute,
                    left: Val::Px(0.0),
                    top: Val::Px(0.0),
                    width: Val::Percent(100.0),
                    height: Val::Percent(0.0),
                    ..default()
                },
                BackgroundColor(Color::srgb(0.45, 0.45, 0.45)),
                Visibility::Inherited,
            ));
        });
}

/// Spawn the quads once, parked hidden.
pub(super) fn spawn_hud(mut commands: Commands) {
    commands
        .spawn((
            HudPart::Bar,
            Node {
                position_type: PositionType::Absolute,
                left: Val::Percent(50.0),
                bottom: Val::Px(BAR_BOTTOM),
                width: Val::Px(BAR_WIDTH),
                height: Val::Px(BAR_HEIGHT),
                margin: UiRect {
                    left: Val::Px(-BAR_WIDTH / 2.0),
                    ..default()
                },
                ..default()
            },
            BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.6)),
            // Above the world and the UI quads, below the loading cover (1000), like the letterbox.
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|bar| {
            bar.spawn((
                HudPart::Fill,
                Node {
                    width: Val::Percent(100.0),
                    height: Val::Percent(100.0),
                    ..default()
                },
                BackgroundColor(Color::srgb(0.2, 0.75, 0.25)),
                Visibility::Inherited,
            ));
        });
    commands
        .spawn((
            HudPart::Mana,
            Node {
                position_type: PositionType::Absolute,
                left: Val::Percent(50.0),
                bottom: Val::Px(BAR_BOTTOM - MANA_GAP - MANA_HEIGHT),
                width: Val::Px(BAR_WIDTH),
                height: Val::Px(MANA_HEIGHT),
                margin: UiRect {
                    left: Val::Px(-BAR_WIDTH / 2.0),
                    ..default()
                },
                ..default()
            },
            BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.6)),
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|bar| {
            bar.spawn((
                HudPart::ManaFill,
                Node {
                    width: Val::Percent(0.0),
                    height: Val::Percent(100.0),
                    ..default()
                },
                BackgroundColor(Color::srgb(0.25, 0.45, 1.0)),
                Visibility::Inherited,
            ));
        });
    commands.spawn((
        HudPart::Chip,
        Node {
            position_type: PositionType::Absolute,
            left: Val::Percent(50.0),
            bottom: Val::Px(BAR_BOTTOM - (CHIP - BAR_HEIGHT) / 2.0),
            width: Val::Px(CHIP),
            height: Val::Px(CHIP),
            margin: UiRect {
                left: Val::Px(-BAR_WIDTH / 2.0 - CHIP - 6.0),
                ..default()
            },
            ..default()
        },
        BackgroundColor(Color::srgb(0.85, 0.7, 0.2)),
        GlobalZIndex(900),
        Visibility::Hidden,
    ));
    commands.spawn((
        HudPart::Lock,
        Node {
            position_type: PositionType::Absolute,
            width: Val::Px(MARKER),
            height: Val::Px(MARKER),
            ..default()
        },
        BackgroundColor(Color::srgb(0.9, 0.15, 0.1)),
        GlobalZIndex(900),
        Visibility::Hidden,
    ));
    commands
        .spawn((
            HudPart::Poise,
            Node {
                position_type: PositionType::Absolute,
                width: Val::Px(POISE_WIDTH),
                height: Val::Px(POISE_HEIGHT),
                ..default()
            },
            BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.6)),
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|bar| {
            bar.spawn((
                HudPart::PoiseFill,
                Node {
                    width: Val::Percent(100.0),
                    height: Val::Percent(100.0),
                    ..default()
                },
                BackgroundColor(Color::srgb(0.45, 0.65, 0.95)),
                Visibility::Inherited,
            ));
        });
    for index in 0..STRIKE_BARS {
        let child = |left: Val, width: Val, top: Val, height: Val| Node {
            position_type: PositionType::Absolute,
            left,
            width,
            top,
            height,
            ..default()
        };
        commands
            .spawn((
                HudPart::Strike(index),
                Node {
                    position_type: PositionType::Absolute,
                    width: Val::Px(STRIKE_WIDTH),
                    height: Val::Px(STRIKE_HEIGHT),
                    ..default()
                },
                BackgroundColor(Color::srgba(0.0, 0.0, 0.0, 0.7)),
                GlobalZIndex(900),
                Visibility::Hidden,
            ))
            .with_children(|track| {
                // Later children draw over earlier ones: zone, then fill, then tick.
                track.spawn((
                    HudPart::StrikeZone(index),
                    child(
                        Val::Percent(100.0),
                        Val::Percent(0.0),
                        Val::Px(0.0),
                        Val::Percent(100.0),
                    ),
                    BackgroundColor(Color::srgba(1.0, 1.0, 1.0, 0.25)),
                ));
                track.spawn((
                    HudPart::StrikeFill(index),
                    child(
                        Val::Px(0.0),
                        Val::Percent(0.0),
                        Val::Px(0.0),
                        Val::Percent(100.0),
                    ),
                    BackgroundColor(Color::srgb(0.95, 0.5, 0.1)),
                ));
                track.spawn((
                    HudPart::StrikeTick(index),
                    child(
                        Val::Percent(100.0),
                        Val::Px(STRIKE_TICK),
                        Val::Px(-STRIKE_TICK_OVERHANG),
                        Val::Px(STRIKE_HEIGHT + 2.0 * STRIKE_TICK_OVERHANG),
                    ),
                    BackgroundColor(Color::WHITE),
                ));
                // The parry window's start, later than the dodge's: gold, so a parry read is
                // told apart from a roll at a glance.
                track.spawn((
                    HudPart::StrikeParry(index),
                    child(
                        Val::Percent(100.0),
                        Val::Px(STRIKE_TICK),
                        Val::Px(-STRIKE_TICK_OVERHANG),
                        Val::Px(STRIKE_HEIGHT + 2.0 * STRIKE_TICK_OVERHANG),
                    ),
                    BackgroundColor(Color::srgb(0.95, 0.8, 0.2)),
                ));
            });
    }
    commands
        .spawn((
            HudPart::Eye,
            Node {
                position_type: PositionType::Absolute,
                left: Val::Percent(50.0),
                bottom: Val::Px(BAR_BOTTOM + BAR_HEIGHT + EYE_GAP),
                width: Val::Px(EYE_WIDTH),
                height: Val::Px(EYE_HEIGHT),
                margin: UiRect {
                    left: Val::Px(-EYE_WIDTH / 2.0),
                    ..default()
                },
                ..default()
            },
            BackgroundColor(Color::srgba(0.05, 0.08, 0.12, 0.75)),
            GlobalZIndex(900),
            Visibility::Hidden,
        ))
        .with_children(|track| {
            track.spawn((
                HudPart::EyeFill,
                Node {
                    width: Val::Percent(0.0),
                    height: Val::Percent(100.0),
                    ..default()
                },
                BackgroundColor(eye_fill(0)),
                Visibility::Inherited,
            ));
        });
    commands.spawn((
        HudPart::EyeMark,
        Node {
            position_type: PositionType::Absolute,
            width: Val::Px(EYE_MARK),
            height: Val::Px(EYE_MARK),
            ..default()
        },
        BackgroundColor(eye_fill(0)),
        GlobalZIndex(900),
        Visibility::Hidden,
    ));
}

// The stamina bar's place and size --------------------------------------------------------------

/// The CVars the interface registers for the bar (`ManaBars.xml`: its mover, `/rwstamina`, the
/// options window). Position as shares of the screen, so the interface's units and ours agree
/// whatever the UI scale; a negative share is the stock place.
const CVAR_X: &str = "rwUi_stamina_x";
const CVAR_Y: &str = "rwUi_stamina_y";
const CVAR_SCALE: &str = "rwUi_stamina_scale";
const CVAR_UNLOCK: &str = "rwUi_stamina_unlock";
/// The scale's bounds, as the interface clamps it.
const SCALE_MIN: f32 = 0.5;
const SCALE_MAX: f32 = 3.0;
/// The live store's key for the place [`read_stamina_place`] read this frame.
const PLACE: &str = "souls.stamina_place";

benilla_app::live_state! {
    /// Where the stamina bar and the quads around it sit, and how large they are.
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub(super) struct StaminaPlace {
        /// The bar's centre, share of the screen's width from the left; negative: the centre.
        pub(super) x: f32,
        /// The bar's bottom edge, share of the screen's height from the bottom; negative:
        /// [`BAR_BOTTOM`] px.
        pub(super) y: f32,
        /// Every size and gap of the group, times this.
        pub(super) scale: f32,
        /// The interface's mover is up: the bar shows, full, whatever the mode.
        pub(super) unlocked: bool,
    }
}

impl StaminaPlace {
    const STOCK: Self = Self {
        x: -1.0,
        y: -1.0,
        scale: 1.0,
        unlocked: false,
    };

    /// The anchor every quad of the group is offset from: the bar's bottom centre.
    fn anchor(&self) -> (Val, Val) {
        let left = if self.x >= 0.0 {
            Val::Percent(self.x.min(1.0) * 100.0)
        } else {
            Val::Percent(50.0)
        };
        let bottom = if self.y >= 0.0 {
            Val::Percent(self.y.min(1.0) * 100.0)
        } else {
            Val::Px(BAR_BOTTOM)
        };
        (left, bottom)
    }
}

/// A number CVar, or `default` while the interface has not registered it or it does not parse.
fn cvar_number(world: &World, name: &str, default: f32) -> f32 {
    crate::cvars::value_of(world, name)
        .and_then(|text| text.trim().parse::<f32>().ok())
        .filter(|number| number.is_finite())
        .unwrap_or(default)
}

/// Read the bar's place from the interface's CVars into the live store, for [`place_stamina`].
pub(super) fn read_stamina_place(world: &World) {
    let place = StaminaPlace {
        x: cvar_number(world, CVAR_X, -1.0),
        y: cvar_number(world, CVAR_Y, -1.0),
        scale: cvar_number(world, CVAR_SCALE, 1.0).clamp(SCALE_MIN, SCALE_MAX),
        unlocked: cvar_number(world, CVAR_UNLOCK, 0.0) != 0.0,
    };
    benilla_app::live::set_var(PLACE, place);
}

/// A quad of the group, offset `(dx, dy)` px from the bar's bottom centre with size `(w, h)` px,
/// all at scale 1: written to `node` only where it differs.
fn set_anchored(node: &mut Mut<Node>, place: &StaminaPlace, [dx, dy, w, h]: [f32; 4]) {
    let (left, bottom) = place.anchor();
    let s = place.scale;
    let margin = UiRect {
        left: Val::Px(dx * s),
        bottom: Val::Px(dy * s),
        ..default()
    };
    let (width, height) = (Val::Px(w * s), Val::Px(h * s));
    if node.left != left
        || node.bottom != bottom
        || node.margin != margin
        || node.width != width
        || node.height != height
    {
        node.left = left;
        node.bottom = bottom;
        node.margin = margin;
        node.width = width;
        node.height = height;
    }
}

/// The skill chip's and the mode chip's lift, so they sit centred on the bar.
const CHIP_DY: f32 = -(CHIP - BAR_HEIGHT) / 2.0;
const MANA_DY: f32 = -MANA_GAP - MANA_HEIGHT;

/// Move and size the stamina bar and the quads around it (mana line, mode chip, skill chip, load
/// meter, eye meter) to the interface's place, and show the bar, full, while its mover is up.
/// After [`drive_hud`] and [`drive_load_meter`], whose visibility and fill this overrides.
#[allow(clippy::type_complexity)]
pub(super) fn place_stamina(
    mut parts: Query<
        (&HudPart, &mut Node, &mut Visibility),
        (Without<SkillChip>, Without<LoadMeter>),
    >,
    mut chips: Query<(&SkillChip, &mut Node), (Without<HudPart>, Without<LoadMeter>)>,
    mut meter: Query<(&LoadMeter, &mut Node), (Without<HudPart>, Without<SkillChip>)>,
) {
    let place = benilla_app::live::var(PLACE, StaminaPlace::STOCK);
    for (part, mut node, mut visibility) in &mut parts {
        match part {
            HudPart::Bar => {
                set_anchored(
                    &mut node,
                    &place,
                    [-BAR_WIDTH / 2.0, 0.0, BAR_WIDTH, BAR_HEIGHT],
                );
                if place.unlocked && *visibility != Visibility::Visible {
                    *visibility = Visibility::Visible;
                }
            }
            HudPart::Fill if place.unlocked => {
                if node.width != Val::Percent(100.0) {
                    node.width = Val::Percent(100.0);
                }
            }
            HudPart::Mana => set_anchored(
                &mut node,
                &place,
                [-BAR_WIDTH / 2.0, MANA_DY, BAR_WIDTH, MANA_HEIGHT],
            ),
            HudPart::Chip => set_anchored(
                &mut node,
                &place,
                [-BAR_WIDTH / 2.0 - CHIP - 6.0, CHIP_DY, CHIP, CHIP],
            ),
            HudPart::Eye => set_anchored(
                &mut node,
                &place,
                [
                    -EYE_WIDTH / 2.0,
                    BAR_HEIGHT + EYE_GAP,
                    EYE_WIDTH,
                    EYE_HEIGHT,
                ],
            ),
            _ => {}
        }
    }
    for (chip, mut node) in &mut chips {
        if *chip == SkillChip::Frame {
            set_anchored(
                &mut node,
                &place,
                [BAR_WIDTH / 2.0 + 6.0, CHIP_DY, CHIP, CHIP],
            );
        }
    }
    for (part, mut node) in &mut meter {
        match part {
            LoadMeter::Track => set_anchored(
                &mut node,
                &place,
                [
                    -BAR_WIDTH / 2.0,
                    MANA_DY - LOAD_GAP - LOAD_HEIGHT,
                    LOAD_WIDTH,
                    LOAD_HEIGHT,
                ],
            ),
            LoadMeter::Tick => {
                let top = Val::Px(-LOAD_TICK * place.scale);
                let height = Val::Px((LOAD_HEIGHT + 2.0 * LOAD_TICK) * place.scale);
                if node.top != top || node.height != height {
                    node.top = top;
                    node.height = height;
                }
            }
            LoadMeter::Fill => {}
        }
    }
}

/// The eye meter's colour for a suspicion: pale, yellow from a look, orange from an
/// investigation, red when spotted.
fn eye_fill(suspicion: u8) -> Color {
    if suspicion >= 100 {
        Color::srgb(0.9, 0.15, 0.1)
    } else if suspicion >= Eye::INVESTIGATE {
        Color::srgb(0.95, 0.5, 0.1)
    } else if suspicion >= Eye::NOTICE {
        Color::srgb(0.95, 0.8, 0.2)
    } else {
        Color::srgb(0.7, 0.75, 0.8)
    }
}

/// One strike as the bars draw it.
#[derive(Clone, Copy, Debug)]
struct StrikeBar {
    /// The track's top centre, px.
    at: Vec2,
    progress: f32,
    dodge_from: f32,
    parry_from: f32,
    mine: bool,
    kind: StrikeKind,
}

impl StrikeBar {
    /// The fill has reached the dodge zone: roll now.
    fn dodge_now(&self) -> bool {
        self.progress >= self.dodge_from
    }

    /// The fill's colour: the kind's colour, near-white inside the dodge zone; dimmed for a
    /// strike on someone else.
    fn fill(&self) -> Color {
        let (r, g, b) = match self.kind {
            StrikeKind::Legacy | StrikeKind::Sweep => (0.95, 0.5, 0.1),
            StrikeKind::Thrust => (0.2, 0.65, 1.0),
            StrikeKind::Slam => (0.85, 0.2, 0.85),
        };
        let (r, g, b) = if self.dodge_now() {
            let lift = |c: f32| c + (1.0 - c) * 0.7;
            (lift(r), lift(g), lift(b))
        } else {
            (r * 0.8, g * 0.8, b * 0.8)
        };
        let brightness = if self.mine { 1.0 } else { 0.55 };
        Color::srgb(r * brightness, g * brightness, b * brightness)
    }

    /// The zone's colour: pale, brighter once the fill is in it.
    fn zone(&self) -> Color {
        let alpha = match (self.mine, self.dodge_now()) {
            (false, _) => 0.12,
            (true, false) => 0.3,
            (true, true) => 0.55,
        };
        Color::srgba(1.0, 0.95, 0.6, alpha)
    }

    fn tick(&self) -> Color {
        if self.mine {
            Color::WHITE
        } else {
            Color::srgb(0.55, 0.55, 0.55)
        }
    }

    /// The parry tick: gold, dimmed on someone else's strike.
    fn parry_tick(&self) -> Color {
        if self.mine {
            Color::srgb(0.95, 0.8, 0.2)
        } else {
            Color::srgb(0.55, 0.48, 0.2)
        }
    }
}

/// The player's mana (power type 0, whatever the display power is: a warrior's rage bar is the
/// stock frame's, its mana is this line) from the Wrath view, as [`mana_fraction`] reads it.
fn self_mana(view: Option<&WrathWorldView>, guid: Option<u64>) -> Option<f32> {
    let resources = view?.resources(guid?)?;
    mana_fraction(resources.powers[0], resources.max_powers[0])
}

/// Mana as a fraction of its max, or `None` when there is no pool (max 0 or not yet sent). A
/// current value not yet sent reads as empty, one over the max as full.
pub(super) fn mana_fraction(current: Option<u32>, max: Option<u32>) -> Option<f32> {
    let max = max.filter(|max| *max > 0)?;
    Some((current.unwrap_or(0) as f32 / max as f32).clamp(0.0, 1.0))
}

/// The stamina bar's fill: the lower of the engine's prediction and the server's pool, each a
/// fraction of its own max. Either alone stands in for the other; neither is empty.
pub(super) fn bar_fraction(predicted: Option<f32>, server: Option<f32>) -> f32 {
    let fill = match (predicted, server) {
        (Some(p), Some(s)) => p.min(s),
        (Some(f), None) | (None, Some(f)) => f,
        (None, None) => 0.0,
    };
    fill.clamp(0.0, 1.0)
}

fn shown(visible: bool) -> Visibility {
    if visible {
        Visibility::Visible
    } else {
        Visibility::Hidden
    }
}

/// Update the quads from the prediction and the Souls state.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn drive_hud(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    playback: Res<CombatPlaybackState>,
    souls: Res<SoulsState>,
    link: Res<SoulsLink>,
    me: Query<Option<&ObjectStore>, With<SelfPlayer>>,
    // One parameter for these, so the system stays within Bevy's sixteen. The skill chip is
    // spawned here when missing ([`SkillChip`]).
    (self_guid, wrath_view, mut commands, mut chips): (
        Res<SelfGuid>,
        Option<Res<WrathWorldView>>,
        Commands,
        Query<(&SkillChip, &mut Node, &mut BackgroundColor, &mut Visibility), Without<HudPart>>,
    ),
    camera: Query<(&Camera, &GlobalTransform), With<WorldCamera>>,
    targets: Query<&GlobalTransform, Without<HudPart>>,
    plates: Res<VPlates>,
    index: Res<crate::net::GuidIndex>,
    heads: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&benilla_world::rig_anim::RigPose>,
        Query<&OverheadFallback>,
        Query<(), With<crate::entities::mount::MountChild>>,
    ),
    mut parts: Query<(&HudPart, &mut Node, &mut BackgroundColor, &mut Visibility)>,
) {
    let on = souls_on(&view) && config.features.hud && me.single().is_ok();
    let engine = playback.engine.as_ref().filter(|_| on);
    let max = profiles.stamina.map_or(0, |stamina| stamina.max);
    // S02-04: the server's stamina pool caps the bar, but the bar is the engine's prediction.
    // The server never charges the sprint, a guarded blow or a swing's own kit cost, so a bar
    // of the server's pool alone stayed full through a sprint.
    let server = self_guid
        .0
        .and_then(crate::rw_souls::get)
        .filter(|souls| souls.max_stamina > 0)
        .map(|souls| souls.stamina as f32 / souls.max_stamina as f32);
    let predicted = engine
        .filter(|_| max > 0)
        .map(|engine| engine.stamina() as f32 / max as f32);
    let fraction = bar_fraction(predicted, server);
    let mana = self_mana(wrath_view.as_deref(), self_guid.0).filter(|_| on);
    let t = time.elapsed_secs();
    let fill = if t < souls.refused_until {
        Color::srgb(0.85, 0.15, 0.1)
    } else if souls.guarding {
        Color::srgb(0.25, 0.5, 0.95)
    } else if souls.sprinting {
        Color::srgb(0.95, 0.8, 0.2)
    } else {
        Color::srgb(0.2, 0.75, 0.25)
    };
    let chip = if link.up {
        Color::srgb(0.2, 0.75, 0.75)
    } else if current_kit(&kit, &profiles).is_some() {
        Color::srgb(0.85, 0.7, 0.2)
    } else {
        Color::srgb(0.5, 0.5, 0.5)
    };
    let project = |at: Vec3| {
        let (camera, view_at) = camera.single().ok()?;
        camera.world_to_viewport(view_at, at).ok()
    };
    // The strike bars: each telegraphed strike under its unit's plate, which hangs from its top
    // centre 2/3 yd over the overhead anchor; with no plate, under the anchor (the name sits over
    // it). `at` is the bar's top centre.
    let plate_h = camera
        .single()
        .ok()
        .and_then(|(camera, _)| camera.logical_viewport_size())
        .map_or(0.0, |viewport| gx_px(PLATE_H, plate_basis(viewport)));
    let (units, attach, poses, fallbacks, mounts) = &heads;
    let strikes: Vec<StrikeBar> = link
        .shown
        .iter()
        .filter(|_| on)
        .filter_map(|strike| {
            let tf = units.get(strike.unit).ok()?;
            let head = overhead_anchor(strike.unit, tf, attach, poses, fallbacks, &targets, mounts);
            let at = if plates.0.contains(&strike.unit) {
                project(head + Vec3::Y * PLATE_LIFT)? + Vec2::Y * (plate_h + STRIKE_GAP)
            } else {
                project(head)? + Vec2::Y * STRIKE_GAP
            };
            Some(StrikeBar {
                at,
                progress: strike.progress,
                dodge_from: strike.dodge_from,
                parry_from: strike.parry_from,
                mine: strike.mine,
                kind: strike.kind,
            })
        })
        .take(usize::from(STRIKE_BARS))
        .collect();
    // The stance (poise) bar: over the plate of the creature whose stance last moved, while it
    // is below full and the reading is fresh.
    let poise = link
        .poise
        .filter(|poise| on && poise.current < poise.max && t - poise.at < POISE_SHOW_SECONDS)
        .and_then(|poise| {
            let entity = index.0.get(&poise.creature).copied()?;
            let tf = units.get(entity).ok()?;
            let head = overhead_anchor(entity, tf, attach, poses, fallbacks, &targets, mounts);
            let at = if plates.0.contains(&entity) {
                project(head + Vec3::Y * PLATE_LIFT)? + Vec2::Y * (plate_h + POISE_GAP)
            } else {
                project(head)? + Vec2::Y * POISE_GAP
            };
            Some((at, poise.ratio()))
        });
    let project_marker = |entity| {
        let at = targets.get(entity).ok()?;
        let (camera, _) = camera.single().ok()?;
        let bounds = camera.logical_viewport_rect()?;
        project(at.translation() + Vec3::Y * MARKER_HEIGHT_YARDS)
            .filter(|point| bounds.contains(*point))
    };
    let broken_marker = link
        .broken
        .filter(|_| on)
        .and_then(|(guid, _)| index.0.get(&guid).copied())
        .and_then(project_marker);
    let lock_color = if broken_marker.is_some() || link.riposte.is_some() {
        Color::srgb(0.95, 0.8, 0.2)
    } else {
        Color::srgb(0.9, 0.15, 0.1)
    };
    // The marker: the locked unit projected through the world camera.
    let marker = broken_marker.or_else(|| souls.lock.filter(|_| on).and_then(project_marker));

    // The eye meter, while crouched: the track's colour by the stealth (white for a sneak
    // attack's flash), the fill by the suspicion, and the dot over the creature holding it.
    let eye = link.eye.filter(|eye| on && eye.mode != EyeMode::Standing);
    let flash = on && link.sneak.is_some();
    let eye_track = if flash {
        Color::WHITE
    } else if eye.is_some_and(|eye| eye.mode == EyeMode::Seen) {
        Color::srgba(0.35, 0.05, 0.05, 0.75)
    } else {
        Color::srgba(0.05, 0.08, 0.12, 0.75)
    };
    let suspicion = eye.map_or(0, |eye| eye.suspicion);
    let eye_mark = eye
        .filter(|eye| eye.suspicion > 0 && eye.creature != 0)
        .and_then(|eye| index.0.get(&eye.creature).copied())
        .and_then(|entity| targets.get(entity).ok())
        .and_then(|at| project(at.translation() + Vec3::Y * EYE_MARK_HEIGHT_YARDS));

    // The weapon skill chip: the held skill's cooldown, its refusal and the mana it needs.
    // A drawn bow's Art or a catalyst's sigil in its place ([`super::bow_art::stand_in`]).
    let held = benilla_app::weapon_skills::held_skill(kit.off_in_both_hands()).map(|held| held.id);
    let skill = super::bow_art::stand_in(souls.ranged, held.is_some())
        .or(held)
        .filter(|&id| on && id != 0);
    if chips.is_empty() && skill.is_some() {
        spawn_skill_chip(&mut commands);
    }
    if let Some(skill) = skill {
        let store = me.single().ok().flatten();
        let (mana, max_mana, level) = super::skill::mana_and_level(store);
        let refused = t - super::skill::refused_at() < super::skill::REFUSAL_FLASH_SECONDS;
        let frame = skill_chip_color(refused, super::skill::mana_short(mana, max_mana, level));
        let left = cooldown_left(t, super::skill::cooldown(skill));
        for (chip, mut node, mut color, mut visibility) in &mut chips {
            match chip {
                SkillChip::Frame => {
                    if *visibility != Visibility::Visible {
                        *visibility = Visibility::Visible;
                    }
                    if color.0 != frame {
                        color.0 = frame;
                    }
                }
                SkillChip::Cooldown => {
                    let height = Val::Percent(left * 100.0);
                    if node.height != height {
                        node.height = height;
                    }
                }
            }
        }
    } else {
        for (chip, _, _, mut visibility) in &mut chips {
            if *chip == SkillChip::Frame && *visibility != Visibility::Hidden {
                *visibility = Visibility::Hidden;
            }
        }
    }

    for (part, mut node, mut color, mut visibility) in &mut parts {
        let (visible, wanted) = match part {
            HudPart::Bar => (on && engine.is_some(), None),
            HudPart::Fill => (true, Some(fill)),
            HudPart::Chip => (on, Some(chip)),
            HudPart::Lock => (marker.is_some(), Some(lock_color)),
            HudPart::Strike(index) => (strikes.get(usize::from(*index)).is_some(), None),
            HudPart::StrikeZone(index) => {
                (true, strikes.get(usize::from(*index)).map(StrikeBar::zone))
            }
            HudPart::StrikeFill(index) => {
                (true, strikes.get(usize::from(*index)).map(StrikeBar::fill))
            }
            HudPart::StrikeTick(index) => {
                (true, strikes.get(usize::from(*index)).map(StrikeBar::tick))
            }
            HudPart::StrikeParry(index) => (
                true,
                strikes.get(usize::from(*index)).map(StrikeBar::parry_tick),
            ),
            HudPart::Poise => (poise.is_some(), None),
            HudPart::PoiseFill => (true, None),
            HudPart::Mana => (mana.is_some(), None),
            HudPart::ManaFill => (true, None),
            HudPart::Eye => (eye.is_some() || flash, Some(eye_track)),
            HudPart::EyeFill => (true, Some(eye_fill(suspicion))),
            HudPart::EyeMark => (eye_mark.is_some(), Some(eye_fill(suspicion))),
        };
        let child = matches!(
            part,
            HudPart::Fill
                | HudPart::StrikeZone(_)
                | HudPart::StrikeFill(_)
                | HudPart::StrikeTick(_)
                | HudPart::StrikeParry(_)
                | HudPart::PoiseFill
                | HudPart::ManaFill
                | HudPart::EyeFill
        );
        let visible = if child {
            Visibility::Inherited
        } else {
            shown(visible)
        };
        if *visibility != visible {
            *visibility = visible;
        }
        if let Some(wanted) = wanted {
            if color.0 != wanted {
                color.0 = wanted;
            }
        }
        match part {
            HudPart::Fill => {
                let width = Val::Percent(fraction * 100.0);
                if node.width != width {
                    node.width = width;
                }
            }
            HudPart::Lock => {
                if let Some(at) = marker {
                    let (left, top) = (Val::Px(at.x - MARKER / 2.0), Val::Px(at.y - MARKER / 2.0));
                    if node.left != left || node.top != top {
                        node.left = left;
                        node.top = top;
                    }
                }
            }
            HudPart::Strike(index) => {
                if let Some(strike) = strikes.get(usize::from(*index)) {
                    let left = Val::Px(strike.at.x - STRIKE_WIDTH / 2.0);
                    let top = Val::Px(strike.at.y);
                    if node.left != left || node.top != top {
                        node.left = left;
                        node.top = top;
                    }
                }
            }
            HudPart::StrikeZone(index) => {
                if let Some(strike) = strikes.get(usize::from(*index)) {
                    let from = strike.dodge_from.clamp(0.0, 1.0) * 100.0;
                    let (left, width) = (Val::Percent(from), Val::Percent(100.0 - from));
                    if node.left != left || node.width != width {
                        node.left = left;
                        node.width = width;
                    }
                }
            }
            HudPart::StrikeFill(index) => {
                if let Some(strike) = strikes.get(usize::from(*index)) {
                    let width = Val::Percent(strike.progress.clamp(0.0, 1.0) * 100.0);
                    if node.width != width {
                        node.width = width;
                    }
                }
            }
            HudPart::StrikeTick(index) => {
                if let Some(strike) = strikes.get(usize::from(*index)) {
                    let at = strike.dodge_from.clamp(0.0, 1.0) * STRIKE_WIDTH;
                    let left =
                        Val::Px((at - STRIKE_TICK / 2.0).clamp(0.0, STRIKE_WIDTH - STRIKE_TICK));
                    if node.left != left {
                        node.left = left;
                    }
                }
            }
            HudPart::StrikeParry(index) => {
                if let Some(strike) = strikes.get(usize::from(*index)) {
                    let at = strike.parry_from.clamp(0.0, 1.0) * STRIKE_WIDTH;
                    let left =
                        Val::Px((at - STRIKE_TICK / 2.0).clamp(0.0, STRIKE_WIDTH - STRIKE_TICK));
                    if node.left != left {
                        node.left = left;
                    }
                }
            }
            HudPart::Poise => {
                if let Some((at, _)) = poise {
                    let left = Val::Px(at.x - POISE_WIDTH / 2.0);
                    let top = Val::Px(at.y);
                    if node.left != left || node.top != top {
                        node.left = left;
                        node.top = top;
                    }
                }
            }
            HudPart::PoiseFill => {
                if let Some((_, ratio)) = poise {
                    let width = Val::Percent(ratio.clamp(0.0, 1.0) * 100.0);
                    if node.width != width {
                        node.width = width;
                    }
                }
            }
            HudPart::ManaFill => {
                let width = Val::Percent(mana.unwrap_or(0.0) * 100.0);
                if node.width != width {
                    node.width = width;
                }
            }
            HudPart::EyeFill => {
                let width = Val::Percent(f32::from(suspicion.min(100)));
                if node.width != width {
                    node.width = width;
                }
            }
            HudPart::EyeMark => {
                if let Some(at) = eye_mark {
                    let (left, top) = (
                        Val::Px(at.x - EYE_MARK / 2.0),
                        Val::Px(at.y - EYE_MARK / 2.0),
                    );
                    if node.left != left || node.top != top {
                        node.left = left;
                        node.top = top;
                    }
                }
            }
            HudPart::Bar | HudPart::Chip | HudPart::Mana | HudPart::Eye => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{bar_fraction, mana_fraction};

    /// A sprint drains only the prediction (the server never charges it), so the bar must
    /// follow the lower of the two; the server's pool still shows a charge the client missed.
    #[test]
    fn the_stamina_bar_shows_the_lower_of_prediction_and_server() {
        assert_eq!(
            bar_fraction(Some(0.4), Some(1.0)),
            0.4,
            "a sprint drains the bar"
        );
        assert_eq!(
            bar_fraction(Some(0.9), Some(0.6)),
            0.6,
            "a server charge shows"
        );
        assert_eq!(bar_fraction(None, Some(0.5)), 0.5);
        assert_eq!(bar_fraction(Some(0.5), None), 0.5);
        assert_eq!(bar_fraction(None, None), 0.0);
        assert_eq!(bar_fraction(Some(1.3), Some(1.2)), 1.0);
    }

    /// The mana line: no pool (a server without the mana feature) hides it; a warrior's pool
    /// reads as a fraction; a value the server has not sent yet, or one past the max during a
    /// max-mana drop, stays inside the bar.
    #[test]
    fn mana_fraction_reads_the_pool() {
        assert_eq!(mana_fraction(Some(0), Some(0)), None);
        assert_eq!(mana_fraction(Some(50), None), None);
        assert_eq!(mana_fraction(Some(450), Some(900)), Some(0.5));
        assert_eq!(mana_fraction(None, Some(900)), Some(0.0));
        assert_eq!(mana_fraction(Some(1200), Some(900)), Some(1.0));
    }
}
