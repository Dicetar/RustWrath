//! The Elden Ring control layout ([`ErControls`]), on the `er_controls` switch while Souls combat
//! is on (`F10`):
//!
//! - **The orbit.** The cursor is hidden and the mouse orbits the camera (the free camera,
//!   `free_camera`; off, the orbit turns the body as right-button mouselook does). The left and
//!   right buttons are the Souls attacks and the guard: the world neither looks nor clicks with
//!   them ([`crate::player::camera`] drops their presses, the bindings skip `BUTTON1`/`BUTTON2`).
//! - **The cursor key** (`LeftCtrl`), tapped alone, brings the cursor up: the buttons are the stock
//!   ones again, so the action bars, the panels and a world click work as ever. Tapped again, back
//!   to the orbit. A panel key (`[controls] cursor_keys`) and an interaction bring the cursor up
//!   too, and then the next movement key puts it away.
//! - **The layout's keys** take over their WoW bindings: a claimed key runs no binding of its own
//!   (Space no longer jumps, Q and E no longer strafe), and a remapped one runs the binding the
//!   layout names (`jump` runs `JUMP`, `use_item` the quick-item binding, `walk` `TOGGLERUN` on
//!   its press and its release). The number keys, and every key the layout does not name, keep
//!   their bindings, so the hotbar casts without the cursor.
//! - **Interact** (`E`): the selection when it is in reach and can be used, else the nearest
//!   usable thing in front (a lootable corpse, a chest, a door, a mailbox, a friendly NPC), as a
//!   right-click on it would.
//!
//! Off (the switch, the mode or the world), nothing is claimed and the cursor is the stock one.

use benilla_protocol::messages::ObjectType;
use bevy::prelude::*;

use super::config::SoulsKey;
use super::targets::{attackable, off_facing};
use super::{souls_on, SoulsConfig};
use crate::bindings::{BindingsState, Input};
use crate::client_state::ClientState;
use crate::combat_mode::CombatModeView;
use crate::net::{Guid, ObjectStore, SelfPlayer};
use crate::player::camera::FlyCam;
use crate::player::Player;
use crate::target::click::Interact;
use crate::target::{RelationWorld, Selection};
use crate::ui_script::UiKeyboardCapture;
pub(crate) use benilla_app::souls::ErControls;

/// Interaction reaches this far, yards (the stock interact range is about five).
const INTERACT_YARDS: f32 = 5.0;
/// ...and this far above or below.
const INTERACT_HEIGHT_YARDS: f32 = 3.0;
/// "In front" for the interact pick: within this many degrees of the facing.
const INTERACT_FRONT_DEGREES: f32 = 100.0;
/// Closer than this, the pick ignores the angle (the thing is underfoot).
const INTERACT_UNDERFOOT_YARDS: f32 = 1.5;
/// Yards of distance one radian off the facing costs the interact pick.
const INTERACT_ANGLE_COST: f32 = 2.0;
/// `UNIT_DYNFLAG_LOOTABLE`.
const DYNFLAG_LOOTABLE: u32 = 0x1;
/// `GO_FLAG_NOT_SELECTABLE`: no interact.
const GO_FLAG_NO_INTERACT: u32 = 0x10;
/// The GameObject types a press uses: door, button, quest giver, chest, chair, text, goober,
/// fishing node, ritual, mailbox, spell caster, meeting stone, flag stand, fishing hole, flag
/// drop, barber chair.
const USABLE_GO_TYPES: [i32; 16] = [0, 1, 2, 3, 7, 9, 10, 17, 18, 19, 22, 23, 24, 25, 26, 32];
/// Of those, the ones that open a window: quest giver, chest, text, goober, fishing node,
/// mailbox, fishing hole.
const WINDOW_GO_TYPES: [i32; 7] = [2, 3, 9, 10, 17, 19, 25];

/// The keys of the `Shift+` combat binds.
fn shifted_keys(config: &SoulsConfig) -> Vec<SoulsKey> {
    let mut keys = Vec::new();
    for bind in config.binds.combat() {
        if bind.shift && !keys.contains(&bind.key) {
            keys.push(bind.key);
        }
    }
    keys
}

/// Turn the layout on and off with the mode, the switch and the world; the cursor key's tap and
/// the panel keys. Runs before the UI's input feed, which hides the cursor by it.
#[allow(clippy::too_many_arguments)]
pub(super) fn claim_inputs(
    keys: Res<ButtonInput<KeyCode>>,
    mouse: Res<ButtonInput<MouseButton>>,
    capture: Res<UiKeyboardCapture>,
    bindings: Res<BindingsState>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    client: Option<Res<State<ClientState>>>,
    mut er: ResMut<ErControls>,
) {
    let in_world = client.is_some_and(|state| *state.get() == ClientState::InWorld);
    let souls = souls_on(&view) && in_world;
    let active = souls && config.features.er_controls;
    if !active {
        let shifted = if souls {
            shifted_keys(&config)
        } else {
            Vec::new()
        };
        if er.active || er.orbit || er.shifted != shifted {
            *er = ErControls {
                shifted,
                ..ErControls::default()
            };
        }
        return;
    }
    if !er.active {
        // On: the orbit first, as ER plays.
        er.active = true;
        er.orbit = true;
        er.auto_cursor = false;
        er.cursor_tap = false;
    }
    if config.is_changed() || er.keys.is_empty() {
        let config = &*config;
        er.claim(config);
        er.shifted = shifted_keys(config);
    }
    er.free_camera = config.features.free_camera;
    if capture.typing {
        er.cursor_tap = false;
        return;
    }

    // The cursor key: a tap alone toggles the cursor.
    if let SoulsKey::Key(cursor) = config.binds.cursor {
        if keys.just_pressed(cursor) {
            er.cursor_tap = true;
        } else if keys.pressed(cursor)
            && (keys.get_just_pressed().any(|&key| key != cursor)
                || mouse.get_just_pressed().next().is_some())
        {
            er.cursor_tap = false;
        }
        if keys.just_released(cursor) && std::mem::take(&mut er.cursor_tap) {
            er.orbit = !er.orbit;
            er.auto_cursor = false;
            return;
        }
    }
    // A panel key brings the cursor up; then a movement key puts it away.
    let panel = config
        .controls
        .cursor_keys
        .iter()
        .any(|&key| keys.just_pressed(key) && !capture.consumed.contains(&key));
    if panel {
        er.summon_cursor();
    } else if er.auto_cursor && !er.orbit {
        let moved = [
            Input::MoveForward,
            Input::MoveBackward,
            Input::StrafeLeft,
            Input::StrafeRight,
            Input::TurnLeft,
            Input::TurnRight,
        ]
        .into_iter()
        .any(|input| bindings.just_pressed(input));
        if moved {
            er.orbit = true;
            er.auto_cursor = false;
        }
    }
}

/// The things the interact key considers.
type Things<'w, 's> = Query<
    'w,
    's,
    (
        Entity,
        &'static Guid,
        &'static ObjectStore,
        &'static GlobalTransform,
    ),
    Without<SelfPlayer>,
>;

/// What a press of interact does to `store`: `None` when it is nothing to use, else whether it
/// opens a window (the cursor comes up for it).
fn usable(relations: &RelationWorld, guid: u64, store: &ObjectStore) -> Option<bool> {
    let fields = &store.0;
    match fields.object_type()? {
        ObjectType::GameObject => {
            let kind = fields.gameobject_type_id();
            let can_use = fields.gameobject_flags() & GO_FLAG_NO_INTERACT == 0
                && USABLE_GO_TYPES.contains(&kind);
            can_use.then_some(WINDOW_GO_TYPES.contains(&kind))
        }
        ObjectType::Unit => {
            if fields.unit_is_dead() {
                (fields.unit_dynamic_flags() & DYNFLAG_LOOTABLE != 0).then_some(true)
            } else {
                (fields.unit_npc_flags() != 0 && !attackable(relations, guid, store))
                    .then_some(true)
            }
        }
        ObjectType::Corpse => fields.corpse_lootable().then_some(true),
        _ => None,
    }
}

/// The interact key: use the selection in reach, else the best usable thing in front.
#[allow(clippy::too_many_arguments)]
pub(super) fn interact_key(
    keys: Res<ButtonInput<KeyCode>>,
    capture: Res<UiKeyboardCapture>,
    config: Res<SoulsConfig>,
    selection: Res<Selection>,
    player: Res<Player>,
    cams: Query<&FlyCam>,
    relations: RelationWorld,
    things: Things,
    mut er: ResMut<ErControls>,
    mut interact: MessageWriter<Interact>,
) {
    let SoulsKey::Key(key) = config.binds.interact else {
        return;
    };
    let super_down = keys.pressed(KeyCode::SuperLeft) || keys.pressed(KeyCode::SuperRight);
    if !er.active
        || !keys.just_pressed(key)
        || capture.typing
        || capture.consumed.contains(&key)
        || super_down
    {
        return;
    }
    let facing = match cams.single() {
        Ok(cam) if er.free_camera => cam.yaw(),
        _ => player.facing(),
    };
    let front = INTERACT_FRONT_DEGREES.to_radians();
    // Reach, and the pick's cost: distance plus the angle off the facing.
    let cost = |at: Vec3| {
        let to = at - player.pos;
        let flat = Vec2::new(to.x, to.z).length();
        if flat > INTERACT_YARDS || to.y.abs() > INTERACT_HEIGHT_YARDS {
            return None;
        }
        if flat <= INTERACT_UNDERFOOT_YARDS {
            return Some(flat);
        }
        let off = off_facing(facing, to).abs();
        (off <= front).then_some(flat + off * INTERACT_ANGLE_COST)
    };
    let selected = selection
        .target
        .and_then(|entity| things.get(entity).ok())
        .and_then(|(entity, guid, store, at)| {
            let to = at.translation() - player.pos;
            let near = Vec2::new(to.x, to.z).length() <= INTERACT_YARDS
                && to.y.abs() <= INTERACT_HEIGHT_YARDS;
            if !near {
                return None;
            }
            usable(&relations, guid.0, store).map(|window| (entity, window))
        });
    let pick = selected.or_else(|| {
        things
            .iter()
            .filter_map(|(entity, guid, store, at)| {
                let cost = cost(at.translation())?;
                let window = usable(&relations, guid.0, store)?;
                Some((cost, entity, window))
            })
            .min_by(|a, b| a.0.total_cmp(&b.0))
            .map(|(_, entity, window)| (entity, window))
    });
    let Some((entity, window)) = pick else {
        debug!("souls: nothing to interact with");
        return;
    };
    interact.write(Interact(entity));
    if window {
        er.summon_cursor();
    }
}

/// The framing file, beside `souls.toml`: the offset as `right up`, yards.
const FRAMING_FILE: &str = "camera-offset.txt";
/// A held framing key moves the camera this fast, yards a second.
const FRAMING_YARDS_PER_SECOND: f32 = 2.0;
/// The camera goes no further to a side of the body than this, yards.
const FRAMING_SIDE_YARDS: f32 = 3.0;
/// And no further below or above its stock height than this, yards.
const FRAMING_UP_YARDS: (f32, f32) = (-1.5, 4.0);

/// The framing: how far off the body the camera's orbit centre sits, set with the framing keys
/// (the arrows) and kept between sessions. Up moves the camera up, so the character sits lower
/// on the screen; left moves it left, so the character sits to the right.
#[derive(Resource, Default)]
pub(super) struct CameraFraming {
    /// Yards in the camera's own plane: `x` to its right, `y` up
    /// ([`crate::player::SoulsDrive::cam_offset`]).
    pub(super) offset: Vec2,
    /// The saved offset was read.
    loaded: bool,
    /// The offset moved since it was last written.
    unsaved: bool,
}

/// The offset inside its bounds.
fn bounded_framing(offset: Vec2) -> Vec2 {
    Vec2::new(
        offset.x.clamp(-FRAMING_SIDE_YARDS, FRAMING_SIDE_YARDS),
        offset.y.clamp(FRAMING_UP_YARDS.0, FRAMING_UP_YARDS.1),
    )
}

/// The saved offset: two numbers, `right up`. Anything else is no offset.
fn parse_framing(text: &str) -> Option<Vec2> {
    let mut numbers = text.split_whitespace().map(str::parse::<f32>);
    let (Some(Ok(right)), Some(Ok(up)), None) = (numbers.next(), numbers.next(), numbers.next())
    else {
        return None;
    };
    (right.is_finite() && up.is_finite()).then(|| bounded_framing(Vec2::new(right, up)))
}

/// One axis after a frame: a held key moves it `step`, the opposite pair held together puts it
/// back on the body, and neither leaves it.
fn framing_axis(value: f32, plus: bool, minus: bool, step: f32) -> f32 {
    match (plus, minus) {
        (true, true) => 0.0,
        (true, false) => value + step,
        (false, true) => value - step,
        (false, false) => value,
    }
}

/// The framing keys, under the ER layout: move the offset while held, and write it to the file
/// once they are let go.
pub(super) fn frame_camera(
    keys: Res<ButtonInput<KeyCode>>,
    mouse: Res<ButtonInput<MouseButton>>,
    capture: Res<UiKeyboardCapture>,
    time: Res<Time>,
    config: Res<SoulsConfig>,
    er: Res<ErControls>,
    mut framing: ResMut<CameraFraming>,
) {
    let path = crate::local_state::souls_config_path().map(|p| p.with_file_name(FRAMING_FILE));
    if !framing.loaded {
        framing.loaded = true;
        let saved = path
            .as_deref()
            .and_then(|path| std::fs::read_to_string(path).ok())
            .and_then(|text| parse_framing(&text));
        if let Some(offset) = saved {
            framing.offset = offset;
            info!("souls camera: framing {} right, {} up", offset.x, offset.y);
        }
    }
    if !er.active() || capture.typing {
        return;
    }
    let held = |key: SoulsKey| match key {
        SoulsKey::Key(code) => keys.pressed(code),
        SoulsKey::Mouse(button) => mouse.pressed(button),
    };
    let binds = config.binds;
    let (up, down) = (held(binds.cam_up), held(binds.cam_down));
    let (right, left) = (held(binds.cam_right), held(binds.cam_left));
    let step = FRAMING_YARDS_PER_SECOND * time.delta_secs();
    let offset = bounded_framing(Vec2::new(
        framing_axis(framing.offset.x, right, left, step),
        framing_axis(framing.offset.y, up, down, step),
    ));
    if offset != framing.offset {
        framing.offset = offset;
        framing.unsaved = true;
    } else if framing.unsaved && !(up || down || left || right) {
        framing.unsaved = false;
        if let Some(path) = path {
            match std::fs::write(&path, format!("{:.3} {:.3}\n", offset.x, offset.y)) {
                Ok(()) => info!(
                    "souls camera: framing {:.2} right, {:.2} up saved",
                    offset.x, offset.y
                ),
                Err(error) => warn!(
                    "souls camera: {} could not be written: {error}",
                    path.display()
                ),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The framing keys move an axis while held, the opposite pair puts it back, and the saved
    /// offset reads back inside its bounds; a file that is not two numbers is no offset.
    #[test]
    fn framing_moves_resets_and_reads_back() {
        assert_eq!(framing_axis(1.0, true, false, 0.25), 1.25);
        assert_eq!(framing_axis(1.0, false, true, 0.25), 0.75);
        assert_eq!(framing_axis(1.0, true, true, 0.25), 0.0);
        assert_eq!(framing_axis(1.0, false, false, 0.25), 1.0);
        assert_eq!(parse_framing("0.500 1.250\n"), Some(Vec2::new(0.5, 1.25)));
        assert_eq!(
            parse_framing("-9 9"),
            Some(Vec2::new(-FRAMING_SIDE_YARDS, FRAMING_UP_YARDS.1)),
            "held inside the bounds"
        );
        for bad in ["", "1.0", "1 2 3", "left up", "nan 1"] {
            assert_eq!(parse_framing(bad), None, "{bad:?}");
        }
    }

    /// The default layout claims its keys and remaps, takes the side buttons but leaves the
    /// primary two to the orbit, and pairs the Shift binds; off, it claims nothing.
    #[test]
    fn default_layout_claims() {
        let config = SoulsConfig::default();
        let mut er = ErControls::default();
        er.claim(&config);
        er.shifted = shifted_keys(&config);
        assert!(!er.claims_key(KeyCode::Space), "inactive claims nothing");
        er.active = true;
        er.orbit = true;
        for key in [
            KeyCode::Space,
            KeyCode::KeyQ,
            KeyCode::KeyE,
            KeyCode::KeyF,
            KeyCode::KeyR,
        ] {
            assert!(er.claims_key(key), "{key:?}");
        }
        assert!(!er.claims_key(KeyCode::Digit1), "the hotbar keeps its keys");
        assert!(!er.claims_key(KeyCode::KeyW), "movement keeps its keys");
        assert_eq!(er.remap(KeyCode::KeyF), Some(("JUMP", false)));
        assert_eq!(er.remap(KeyCode::KeyR), Some(("ACTIONBUTTON12", false)));
        assert_eq!(er.remap(KeyCode::AltLeft), Some(("TOGGLERUN", true)));
        assert!(er.claims_mouse(MouseButton::Left) && er.claims_mouse(MouseButton::Middle));
        assert!(er.hides_cursor());
        er.summon_cursor();
        assert!(
            !er.claims_mouse(MouseButton::Left),
            "the cursor gives the buttons back"
        );
        assert!(er.claims_mouse(MouseButton::Back));
        assert!(
            er.claims_mouse(MouseButton::Forward),
            "the weapon skill's Mouse4"
        );
        assert!(!er.hides_cursor());
        assert!(er.shifted.contains(&SoulsKey::Mouse(MouseButton::Left)));
        assert!(er.shifted.contains(&SoulsKey::Mouse(MouseButton::Right)));
    }
}
