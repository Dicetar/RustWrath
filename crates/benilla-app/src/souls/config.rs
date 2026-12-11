//! `benilla-config/combat/souls.toml`: one switch per Souls feature and the binds, re-read each
//! time `F10` turns Souls combat on, so a change takes effect without a restart.
//! The equipped main-hand subclass selects combat/kits/<name>.kit (scripts/combat-kits.csv);
//! missing kits fall back to combat/player.kit, then stock. Weapon changes re-read the kit too.
//!
//! ```toml
//! [features]          # every switch defaults to true; a missing key keeps its default
//! root_motion = true  # actions move the body by the kit's root motion
//! turn_lock = true    # the kit's no-turn windows hold the facing
//! lock_on = true      # the lock-on key holds the facing on a target; A/D circle it
//! lock_targets = true # the lock is the WoW target (target frame, Tab); a Tab or click onto
//!                     # another attackable unit moves the lock to it
//! heavy = true        # the heavy key runs the heavy chain
//! charge = true       # holding heavy charges; releasing in the window swings uncharged
//! sprint = true       # holding dodge while moving sprints (and drains stamina); mounted, the
//!                     # sprint toggle ([live] sprint_key, Mouse5) does instead
//! running_attacks = true # light/heavy while sprinting are RunLight/RunHeavy
//! guard = true        # holding guard absorbs hits for stamina instead of being staggered
//! guard_counter = true # heavy right after a guarded hit is the guard counter
//! iframes = true      # a hit inside a dodge's i-frames does not stagger
//! hits = true         # the kit's hit windows test the blade's reach against attackable units
//! hit_stop = true     # a landed hit freezes the action briefly
//! hit_shake = false   # and jolts the camera for as long (needs hit_stop)
//! engage_on_hit = true # a landed hit starts stock melee on the target (without the server script)
//! hud = true          # stamina bar, mode chip and lock-on marker
//! turn_rate = true    # the kit's turn-rate windows cap how fast an attack turns
//! poise = true        # hits take poise before they stagger; heavy windups halve it (hyperarmor)
//! crouch = true       # the crouch key crouches; light from a crouch is the crouch attack
//! jump_attacks = true # light/heavy in the air are the kit's jump attacks, when it has them
//! left_hand = true    # the left key runs the kit's left-hand chain, when it has one
//! parry = true        # the parry key runs the kit's Parry, when it has one
//! two_hand = true     # the grip key and chords switch a weapon between one hand and both, as
//!                     # in Elden Ring: a one-handed weapon in both hands (kits/<name>-twohand.kit
//!                     # and the server's two-hand bonus), a two-handed one in one hand
//!                     # (kits/<name>-onehand.kit), or the left-hand weapon in both hands
//! server = true       # talk to the server script (integrations/ale/rustwrath_souls.lua): hits
//!                     # are reported for Souls damage, sprint raises the run speed
//! enemy_strikes = true # judge the server's telegraphed enemy strikes (dodge, guard, parry)
//! enemy_projectiles = true # judge creature bolts, arrows and throws aimed at us (dodge, guard;
//!                     # straight bolts can be side-stepped); the server holds their hit for it
//! retarget = true     # kit actions pose the player's rig from the Elden Ring clip each row was
//!                     # read from (benilla-config/combat/player_anims.bin)
//! retarget_locomotion = true # idle, guard, walk, run, sprint, crouch and airborne play the
//!                     # Elden Ring locomotion clips too
//! er_controls = true  # the Elden Ring layout below takes its keys and buttons from the WoW
//!                     # bindings; the mouse orbits with the cursor hidden, the cursor key
//!                     # (LeftCtrl) brings the cursor up for the action bars and panels
//! free_camera = true  # the camera orbits freely, movement is camera-relative and the body
//!                     # faces where it runs (off: the orbit turns the body, as mouselook does)
//! unit_collision = true # with the ER controls on, attackable units are solid: the body slides
//!                     # round them and an attack's step forward stops at their body
//! stealth_moves = true # sprint and roll keep the crouch: a crouched sprint is no faster than a
//!                     # run and drains more stamina, and the server hears and sees both farther
//! mount_moves = true  # on a mount that cannot fly: hold dodge to sprint (no stamina), and jump
//!                     # again in the air (one double jump)
//! ranged = true       # the ranged key draws the ranged-slot weapon (bow, gun, crossbow, thrown,
//!                     # wand); light then shoots the locked or nearest enemy in front
//!
//! [live]              # settings a live patch added, read by name; any name is accepted and
//!                     # each has its default in code (true/false, a number, or a key name)
//! skill = "Mouse4"    # the held weapon's skill (the left-hand weapon's while held in both)
//! target_on_hit = true # with no lock-on, the nearest unit a strike, Ash, spell or shot of
//!                     # ours struck becomes the target, replacing any target
//!
//! [binds]             # key names: A-Z, 0-9, F1-F12, Space, Tab, Backquote, Escape, Enter, Up,
//!                     # Down, Left, Right,
//! light = "MouseLeft" # LeftShift, LeftCtrl, LeftAlt, CapsLock, MouseLeft, MouseRight,
//! heavy = "Shift+MouseLeft" # MouseMiddle, Mouse4, Mouse5 (BUTTON4/BUTTON5); the combat binds
//! guard = "MouseRight" # take a "Shift+" prefix
//! parry = "Shift+MouseRight"
//! grip = "G"          # the right-hand weapon: one hand / both hands (two_hand)
//! grip_right = "MouseRight" # held interact + this: the same switch (Elden Ring's chord)
//! grip_left = "MouseLeft" # held interact + this: the left-hand weapon in both hands, or back
//! pose_dump = "F9"    # writes the posed rig to benilla-config/combat/pose-dump.txt
//! cam_up = "Up"       # the framing keys (arrow keys: Up, Down, Left, Right), with the ER
//! cam_down = "Down"   # controls on: hold to move the camera off the body, so the character
//! cam_left = "Left"   # sits lower, higher or to a side of the screen; an opposite pair held
//! cam_right = "Right" # together puts that axis back. Kept in combat/camera-offset.txt
//! left = "Mouse5"     # mounted, Mouse5 is the sprint toggle ([live] sprint_key)
//! dodge = "Space"     # tap rolls, hold sprints (mounted: Mouse5 toggles the sprint)
//! lock_on = "Q"
//! lock_on_alt = "MouseMiddle"
//! crouch = "X"
//! jump = "F"          # runs the JUMP binding
//! interact = "E"      # opens, loots or talks to what is in front
//! use_item = "R"      # runs the `quick_item` binding
//! walk = "LeftAlt"    # hold to walk (TOGGLERUN on press and release)
//! cursor = "LeftCtrl" # tap: the cursor up for the UI, tap again: back to the orbit
//! ranged = "V"        # the ranged stance on and off (ranged)
//!
//! [controls]
//! quick_item = "ACTIONBUTTON12" # the WoW binding the use-item key runs
//! cursor_keys = ["Escape", "B", "C", "P", "M", "L", "N", "O", "I", "K", "U", "H", "J"]
//!                     # keys that open a panel: the cursor comes up with it, and a movement key
//!                     # puts it away again
//! ```
//!
//! The raw keys run through the binding dispatch's typing gate (a focused EditBox eats them).
//! With `er_controls` on, a Souls key's own WoW binding does not run (Space no longer jumps, Q
//! and E no longer strafe: A and D move left and right against the camera), and the mouse's
//! primary buttons are the attacks while the camera orbits. With the cursor up they are the
//! stock buttons again, so the action bars and every panel work as ever. With `er_controls` off
//! a Souls key also runs its WoW binding, and mouse binds act beside the stock clicks.

use bevy::prelude::*;
use serde::Deserialize;

/// The feature switches. Each one only acts while Souls combat is on (`F10`); off, the feature
/// leaves the stock path untouched.
#[derive(Deserialize, serde::Serialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(default, deny_unknown_fields)]
pub struct SoulsFeatures {
    pub root_motion: bool,
    pub turn_lock: bool,
    pub lock_on: bool,
    pub lock_targets: bool,
    pub heavy: bool,
    pub charge: bool,
    pub sprint: bool,
    pub running_attacks: bool,
    pub guard: bool,
    pub guard_counter: bool,
    pub iframes: bool,
    pub hits: bool,
    pub hit_stop: bool,
    pub hit_shake: bool,
    pub engage_on_hit: bool,
    pub hud: bool,
    pub turn_rate: bool,
    pub poise: bool,
    pub crouch: bool,
    pub jump_attacks: bool,
    pub left_hand: bool,
    pub parry: bool,
    pub two_hand: bool,
    pub server: bool,
    pub enemy_strikes: bool,
    pub enemy_projectiles: bool,
    pub retarget: bool,
    pub retarget_locomotion: bool,
    pub er_controls: bool,
    pub free_camera: bool,
    pub unit_collision: bool,
    pub stealth_moves: bool,
    pub mount_moves: bool,
    pub ranged: bool,
}

impl Default for SoulsFeatures {
    fn default() -> Self {
        Self {
            root_motion: true,
            turn_lock: true,
            lock_on: true,
            lock_targets: true,
            heavy: true,
            charge: true,
            sprint: true,
            running_attacks: true,
            guard: true,
            guard_counter: true,
            iframes: true,
            hits: true,
            hit_stop: true,
            // Off: a jolt on every landed hit read as a stuttering camera in a melee.
            hit_shake: false,
            engage_on_hit: true,
            hud: true,
            turn_rate: true,
            poise: true,
            crouch: true,
            jump_attacks: true,
            left_hand: true,
            parry: true,
            two_hand: true,
            server: true,
            enemy_strikes: true,
            enemy_projectiles: true,
            retarget: true,
            retarget_locomotion: true,
            er_controls: true,
            free_camera: true,
            unit_collision: true,
            stealth_moves: true,
            mount_moves: true,
            ranged: true,
        }
    }
}

/// The binds as written in the file.
#[derive(Deserialize, serde::Serialize, Clone, Debug, PartialEq, Eq)]
#[serde(default, deny_unknown_fields)]
struct BindNames {
    light: String,
    heavy: String,
    dodge: String,
    guard: String,
    lock_on: String,
    lock_on_alt: String,
    crouch: String,
    left: String,
    parry: String,
    grip: String,
    grip_right: String,
    grip_left: String,
    pose_dump: String,
    cam_up: String,
    cam_down: String,
    cam_left: String,
    cam_right: String,
    jump: String,
    interact: String,
    use_item: String,
    walk: String,
    cursor: String,
    ranged: String,
}

impl Default for BindNames {
    fn default() -> Self {
        Self {
            light: "MouseLeft".into(),
            heavy: "Shift+MouseLeft".into(),
            dodge: "Space".into(),
            guard: "MouseRight".into(),
            lock_on: "Q".into(),
            lock_on_alt: "MouseMiddle".into(),
            crouch: "X".into(),
            left: "Mouse5".into(),
            parry: "Shift+MouseRight".into(),
            grip: "G".into(),
            grip_right: "MouseRight".into(),
            grip_left: "MouseLeft".into(),
            pose_dump: "F9".into(),
            cam_up: "Up".into(),
            cam_down: "Down".into(),
            cam_left: "Left".into(),
            cam_right: "Right".into(),
            jump: "F".into(),
            interact: "E".into(),
            use_item: "R".into(),
            walk: "LeftAlt".into(),
            cursor: "LeftCtrl".into(),
            ranged: "V".into(),
        }
    }
}

/// The `[controls]` section as written.
#[derive(Deserialize, Clone, Debug, PartialEq, Eq)]
#[serde(default, deny_unknown_fields)]
struct ControlNames {
    quick_item: String,
    cursor_keys: Vec<String>,
}

impl Default for ControlNames {
    fn default() -> Self {
        Self {
            quick_item: "ACTIONBUTTON12".into(),
            cursor_keys: [
                "Escape", "B", "C", "P", "M", "L", "N", "O", "I", "K", "U", "H", "J",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
        }
    }
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
struct SoulsFile {
    features: SoulsFeatures,
    binds: BindNames,
    controls: ControlNames,
    live: std::collections::BTreeMap<String, toml::Value>,
}

/// A key or mouse button a Souls bind names.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum SoulsKey {
    Key(KeyCode),
    Mouse(MouseButton),
}

/// The weapon skill's key when `[live]` `skill` names none: `Mouse4` (`BUTTON4`, winit's
/// `Forward`; `Mouse5` is the left-hand chain's).
pub const SKILL_KEY: SoulsKey = SoulsKey::Mouse(MouseButton::Forward);

/// The spell slot cycle's key when `[live]` `spell_cycle_key` names none: `T`. Not Mouse4, which
/// is the weapon skill's ([`SKILL_KEY`]): one press would fire a staff's skill and cycle too.
pub const SPELL_CYCLE_KEY: SoulsKey = SoulsKey::Key(KeyCode::KeyT);

/// The mounted sprint toggle's key when `[live]` `sprint_key` names none: `Mouse5` (owner,
/// 2026-12-11: only when mounted). On foot the dodge key's hold sprints and Mouse5 stays the
/// `left` bind's. `[live]` `sprint_hold = true` keeps the hold mounted too.
pub const SPRINT_KEY: SoulsKey = SoulsKey::Mouse(MouseButton::Back);

/// A combat bind: a key or button, with Shift held or not. A plain bind whose key also has a
/// Shift bind waits for Shift up ([`super::input::KeyRead`]), so `MouseLeft` and
/// `Shift+MouseLeft` are two presses.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct SoulsBind {
    pub key: SoulsKey,
    pub shift: bool,
}

impl SoulsBind {
    pub const fn plain(key: SoulsKey) -> Self {
        Self { key, shift: false }
    }

    pub const fn shifted(key: SoulsKey) -> Self {
        Self { key, shift: true }
    }
}

/// The resolved binds. The combat binds may carry Shift; the rest are bare keys.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct SoulsBinds {
    pub light: SoulsBind,
    pub heavy: SoulsBind,
    pub dodge: SoulsBind,
    pub guard: SoulsBind,
    pub lock_on: SoulsBind,
    pub lock_on_alt: SoulsBind,
    pub crouch: SoulsBind,
    pub left: SoulsBind,
    pub parry: SoulsBind,
    /// The right-hand weapon in one hand or both: [`crate::combat_kit::PlayerKit::switch_grip`].
    pub grip: SoulsBind,
    /// Pressed with [`Self::interact`] held: the same switch, Elden Ring's chord.
    pub grip_right: SoulsKey,
    /// Pressed with [`Self::interact`] held: the left-hand weapon in both hands, or back.
    pub grip_left: SoulsKey,
    /// Writes the posed rig to a text file (the Souls crate's pose dump).
    pub pose_dump: SoulsKey,
    /// The framing keys: held, each moves the camera's orbit centre off the body that way
    /// ([`crate::player::SoulsDrive::cam_offset`]).
    pub cam_up: SoulsKey,
    pub cam_down: SoulsKey,
    pub cam_left: SoulsKey,
    pub cam_right: SoulsKey,
    /// Runs the `JUMP` binding while the layout is on.
    pub jump: SoulsKey,
    /// Interacts with what is in front ([`super::controls`]).
    pub interact: SoulsKey,
    /// Runs [`SoulsControls::quick_item`].
    pub use_item: SoulsKey,
    /// Hold to walk: `TOGGLERUN` on its press and on its release.
    pub walk: SoulsKey,
    /// Tap to bring the cursor up for the UI, tap again to orbit.
    pub cursor: SoulsKey,
    /// The ranged stance on and off.
    pub ranged: SoulsBind,
}

impl SoulsBinds {
    /// The combat binds, for the Shift pairing and the claims.
    pub fn combat(&self) -> [SoulsBind; 11] {
        [
            self.light,
            self.heavy,
            self.dodge,
            self.guard,
            self.lock_on,
            self.lock_on_alt,
            self.crouch,
            self.left,
            self.parry,
            self.grip,
            self.ranged,
        ]
    }
}

/// The `[controls]` section, resolved.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct SoulsControls {
    /// The WoW binding the use-item key runs (by default the twelfth action button's).
    pub quick_item: String,
    /// Keys that open a panel: the cursor comes up with them.
    pub cursor_keys: Vec<KeyCode>,
}

/// The live Souls configuration.
#[derive(Resource, Clone, PartialEq, Eq, Debug)]
pub struct SoulsConfig {
    pub features: SoulsFeatures,
    pub binds: SoulsBinds,
    pub controls: SoulsControls,
    /// The `[live]` table, each value as its text: settings read by name, with their defaults
    /// in code ([`Self::live_flag`], [`Self::live_number`], [`Self::live_key`]). A setting
    /// added by a live patch goes here, since a new field above is a new layout
    /// ([`crate::live`]). Any name is accepted: one nothing reads is only unused.
    pub live: std::collections::BTreeMap<String, String>,
}

impl Default for SoulsConfig {
    fn default() -> Self {
        use SoulsKey::{Key, Mouse};
        resolve(SoulsFile::default()).unwrap_or(Self {
            features: SoulsFeatures::default(),
            binds: SoulsBinds {
                light: SoulsBind::plain(Mouse(MouseButton::Left)),
                heavy: SoulsBind::shifted(Mouse(MouseButton::Left)),
                dodge: SoulsBind::plain(Key(KeyCode::Space)),
                guard: SoulsBind::plain(Mouse(MouseButton::Right)),
                lock_on: SoulsBind::plain(Key(KeyCode::KeyQ)),
                lock_on_alt: SoulsBind::plain(Mouse(MouseButton::Middle)),
                crouch: SoulsBind::plain(Key(KeyCode::KeyX)),
                left: SoulsBind::plain(Mouse(MouseButton::Back)),
                parry: SoulsBind::shifted(Mouse(MouseButton::Right)),
                grip: SoulsBind::plain(Key(KeyCode::KeyG)),
                grip_right: Mouse(MouseButton::Right),
                grip_left: Mouse(MouseButton::Left),
                pose_dump: Key(KeyCode::F9),
                cam_up: Key(KeyCode::ArrowUp),
                cam_down: Key(KeyCode::ArrowDown),
                cam_left: Key(KeyCode::ArrowLeft),
                cam_right: Key(KeyCode::ArrowRight),
                jump: Key(KeyCode::KeyF),
                interact: Key(KeyCode::KeyE),
                use_item: Key(KeyCode::KeyR),
                walk: Key(KeyCode::AltLeft),
                cursor: Key(KeyCode::ControlLeft),
                ranged: SoulsBind::plain(Key(KeyCode::KeyV)),
            },
            controls: SoulsControls {
                quick_item: "ACTIONBUTTON12".into(),
                cursor_keys: vec![KeyCode::Escape],
            },
            live: Default::default(),
        })
    }
}

impl SoulsConfig {
    /// The `[live]` switch `name`, or `default` when the file does not set it to `true` or
    /// `false`.
    pub fn live_flag(&self, name: &str, default: bool) -> bool {
        self.live
            .get(name)
            .and_then(|text| text.parse().ok())
            .unwrap_or(default)
    }

    /// The `[live]` number `name`, or `default` when the file does not set it to a finite number.
    pub fn live_number(&self, name: &str, default: f32) -> f32 {
        self.live
            .get(name)
            .and_then(|text| text.parse::<f32>().ok())
            .filter(|number| number.is_finite())
            .unwrap_or(default)
    }

    /// The `[live]` key `name` (a key name as in `[binds]`), or `default` when the file does not
    /// set it to one.
    pub fn live_key(&self, name: &str, default: SoulsKey) -> SoulsKey {
        self.live
            .get(name)
            .and_then(|text| parse_key(text.as_str()))
            .unwrap_or(default)
    }

    /// Parse the file's text; an unknown key name, switch or section is an error naming it.
    pub fn from_text(text: &str) -> Result<Self, String> {
        let file: SoulsFile = toml::from_str(text).map_err(|error| error.to_string())?;
        resolve(file)
    }

    /// Read the file again. No file is the defaults; a file that does not parse keeps the
    /// current configuration and says why.
    pub fn reload(&mut self) {
        let Some(path) = crate::local_state::souls_config_path() else {
            return;
        };
        let text = match std::fs::read_to_string(&path) {
            Ok(text) => text,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                *self = Self::default();
                info!(
                    "souls config: none at {}; every feature on, default binds",
                    path.display()
                );
                return;
            }
            Err(error) => {
                warn!(
                    "souls config: {} could not be read: {error}",
                    path.display()
                );
                return;
            }
        };
        match Self::from_text(&text) {
            Ok(config) => {
                *self = config;
                info!("souls config: {} — {:?}", path.display(), self.features);
            }
            Err(error) => warn!(
                "souls config: {} is not usable, keeping the current one: {error}",
                path.display()
            ),
        }
    }
}

/// The startup read.
pub fn load_souls_config(mut config: ResMut<SoulsConfig>) {
    config.reload();
}

/// The options window's Souls page (`assets/ui/RwOptions.xml`) asks through this CVar, which the
/// page registers: `<n>;<section>.<key>=<value>;…`, `n` counting up so a repeat is a new ask. An
/// empty value takes the key out of the file, back to its default.
pub const OPTIONS_SET_CVAR: &str = "rwSoulsSet";
/// And reads the answer here: `ok` or `error=<why>`, then `<section>.<key>=<value>` for every
/// feature switch and bind as they stand (defaults filled in) and every `[live]` entry the file
/// sets.
pub const OPTIONS_NOW_CVAR: &str = "rwSoulsNow";

/// The live store's names for the bridge's memory ([`crate::live`]): the last ask handled, the
/// last answer published, and whether the answer must be built again.
const OPTIONS_SEEN: &str = "souls.options.seen";
const OPTIONS_SAID: &str = "souls.options.said";
const OPTIONS_STATUS: &str = "souls.options.status";

/// The options window's bridge to `souls.toml`, run each frame from a Souls dispatcher: an ask
/// in [`OPTIONS_SET_CVAR`] is written into the file (its comments and order kept, one line per
/// key), checked by parsing it as the startup read would, and applied at once; the file's state
/// is published in [`OPTIONS_NOW_CVAR`]. A file that would not parse is not written, and the
/// answer says why. Neither CVar exists until the interface registers them, so with no options
/// window this does nothing.
pub fn options_bridge(world: &mut World) {
    let (ask, said) = {
        let Some(cvars) = world.get_resource::<crate::cvars::Cvars>() else {
            return;
        };
        (
            cvars.get(OPTIONS_SET_CVAR).map(str::to_string),
            cvars.get(OPTIONS_NOW_CVAR).map(str::to_string),
        )
    };
    let mut status: Option<String> = crate::live::var(OPTIONS_STATUS, None);
    if let Some(ask) = ask {
        // The first sight of the row is its saved value, an ask already handled: remember it.
        match crate::live::var::<Option<String>>(OPTIONS_SEEN, None) {
            None => crate::live::set_var(OPTIONS_SEEN, Some(ask)),
            Some(seen) if seen == ask => {}
            Some(_) => {
                crate::live::set_var(OPTIONS_SEEN, Some(ask.clone()));
                let answer = match apply_options_ask(&ask) {
                    Ok(config) => {
                        if let Some(mut live) = world.get_resource_mut::<SoulsConfig>() {
                            *live = config;
                        }
                        "ok".to_string()
                    }
                    Err(error) => {
                        warn!("souls config: the options window's change was not saved: {error}");
                        format!("error={}", error.replace([';', '\n', '\r'], ","))
                    }
                };
                status = Some(answer);
                crate::live::set_var(OPTIONS_STATUS, status.clone());
            }
        }
    }
    let Some(said) = said else {
        return;
    };
    let changed = world.is_resource_changed::<SoulsConfig>();
    let mut text: Option<String> = crate::live::var(OPTIONS_SAID, None);
    if text.is_none() || changed || status.is_some() {
        let built = options_state(status.as_deref().unwrap_or("ok"));
        crate::live::set_var(OPTIONS_STATUS, None::<String>);
        crate::live::set_var(OPTIONS_SAID, Some(built.clone()));
        text = Some(built);
    }
    if let Some(text) = text.filter(|text| *text != said) {
        if let Some(mut cvars) = world.get_resource_mut::<crate::cvars::Cvars>() {
            cvars.set(OPTIONS_NOW_CVAR, &text);
        }
    }
}

/// Write one options-window ask into `souls.toml` and answer the configuration it makes.
fn apply_options_ask(ask: &str) -> Result<SoulsConfig, String> {
    let path = crate::local_state::souls_config_path().ok_or("no benilla-config folder")?;
    let mut text = match std::fs::read_to_string(&path) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            "# Local Souls settings. Everything not set here keeps its default.\n".to_string()
        }
        Err(error) => return Err(format!("{} could not be read: {error}", path.display())),
    };
    for pair in ask.split(';').skip(1) {
        let pair = pair.trim();
        if pair.is_empty() {
            continue;
        }
        let (name, value) = pair
            .split_once('=')
            .ok_or_else(|| format!("`{pair}` is no name=value"))?;
        let (section, key) = name
            .trim()
            .split_once('.')
            .ok_or_else(|| format!("`{name}` is no section.key"))?;
        if !matches!(section, "features" | "binds" | "live")
            || key.is_empty()
            || !key
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
        {
            return Err(format!("`{name}` is not a setting the page may write"));
        }
        let value = value.trim();
        let literal = (!value.is_empty()).then(|| toml_literal(value));
        text = set_toml_line(&text, section, key, literal.as_deref());
    }
    let config = SoulsConfig::from_text(&text)?;
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|error| error.to_string())?;
    }
    crate::local_state::write_atomic(&path, &text)
        .map_err(|error| format!("{} could not be written: {error}", path.display()))?;
    info!("souls config: the options window wrote {}", path.display());
    Ok(config)
}

/// A value as TOML: `true`, `false` and finite numbers as they are, anything else a string.
fn toml_literal(value: &str) -> String {
    if value == "true" || value == "false" {
        return value.to_string();
    }
    if value.parse::<f64>().is_ok_and(f64::is_finite) {
        return value.to_string();
    }
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

/// `text` with `key = literal` in `[section]`: the key's line replaced where it is, else added
/// after the section's last setting, else the section added at the end. `None` drops the line.
/// Everything else (comments, order, other sections) stays as written.
fn set_toml_line(text: &str, section: &str, key: &str, literal: Option<&str>) -> String {
    let mut lines: Vec<String> = text.lines().map(str::to_string).collect();
    let header = format!("[{section}]");
    let is_key = |line: &str| {
        let line = line.trim_start();
        line.strip_prefix(key)
            .is_some_and(|rest| rest.trim_start().starts_with('='))
    };
    let start = lines.iter().position(|line| line.trim() == header);
    let Some(start) = start else {
        if let Some(literal) = literal {
            if lines.last().is_some_and(|line| !line.trim().is_empty()) {
                lines.push(String::new());
            }
            lines.push(header);
            lines.push(format!("{key} = {literal}"));
        }
        return lines.join("\n") + "\n";
    };
    let end = lines[start + 1..]
        .iter()
        .position(|line| line.trim_start().starts_with('['))
        .map_or(lines.len(), |i| start + 1 + i);
    match ((start + 1..end).find(|&i| is_key(&lines[i])), literal) {
        (Some(i), Some(literal)) => lines[i] = format!("{key} = {literal}"),
        (Some(i), None) => {
            lines.remove(i);
        }
        (None, Some(literal)) => {
            let last = (start + 1..end)
                .rev()
                .find(|&i| !lines[i].trim().is_empty())
                .unwrap_or(start);
            lines.insert(last + 1, format!("{key} = {literal}"));
        }
        (None, None) => {}
    }
    lines.join("\n") + "\n"
}

/// The page's answer: `status`, then every feature switch and bind as the file makes them
/// (defaults filled in), then the file's `[live]` entries.
fn options_state(status: &str) -> String {
    let text = crate::local_state::souls_config_path()
        .and_then(|path| std::fs::read_to_string(path).ok())
        .unwrap_or_default();
    let file: SoulsFile = toml::from_str(&text).unwrap_or_default();
    let mut out = vec![status.to_string()];
    let mut put = |section: &str, table: Option<toml::Value>| {
        if let Some(toml::Value::Table(table)) = table {
            for (key, value) in table {
                let value = match value {
                    toml::Value::String(text) => text,
                    other => other.to_string(),
                };
                out.push(format!("{section}.{key}={}", value.replace(';', ",")));
            }
        }
    };
    put("features", toml::Value::try_from(file.features).ok());
    put("binds", toml::Value::try_from(file.binds).ok());
    put(
        "live",
        Some(toml::Value::Table(file.live.into_iter().collect())),
    );
    out.join(";")
}

fn resolve(file: SoulsFile) -> Result<SoulsConfig, String> {
    let key = |what: &str, name: &str| {
        parse_key(name).ok_or_else(|| format!("binds.{what}: unknown key `{name}`"))
    };
    let bind = |what: &str, name: &str| {
        parse_bind(name).ok_or_else(|| format!("binds.{what}: unknown key `{name}`"))
    };
    // The keys the layout hands to a WoW binding go through the keyboard dispatch.
    let keyboard = |what: &str, name: &str| match key(what, name)? {
        SoulsKey::Key(code) => Ok(SoulsKey::Key(code)),
        SoulsKey::Mouse(_) => Err(format!("binds.{what}: `{name}` must be a keyboard key")),
    };
    let names = &file.binds;
    let cursor_keys = file
        .controls
        .cursor_keys
        .iter()
        .map(|name| match parse_key(name) {
            Some(SoulsKey::Key(code)) => Ok(code),
            _ => Err(format!(
                "controls.cursor_keys: unknown keyboard key `{name}`"
            )),
        })
        .collect::<Result<Vec<_>, _>>()?;
    let live = file
        .live
        .into_iter()
        .map(|(name, value)| match value {
            toml::Value::String(text) => (name, text),
            other => (name, other.to_string()),
        })
        .collect();
    let quick_item = file.controls.quick_item.trim().to_ascii_uppercase();
    if quick_item.is_empty() {
        return Err("controls.quick_item: empty binding name".into());
    }
    Ok(SoulsConfig {
        features: file.features,
        binds: SoulsBinds {
            light: bind("light", &names.light)?,
            heavy: bind("heavy", &names.heavy)?,
            dodge: bind("dodge", &names.dodge)?,
            guard: bind("guard", &names.guard)?,
            lock_on: bind("lock_on", &names.lock_on)?,
            lock_on_alt: bind("lock_on_alt", &names.lock_on_alt)?,
            crouch: bind("crouch", &names.crouch)?,
            left: bind("left", &names.left)?,
            parry: bind("parry", &names.parry)?,
            grip: bind("grip", &names.grip)?,
            grip_right: key("grip_right", &names.grip_right)?,
            grip_left: key("grip_left", &names.grip_left)?,
            pose_dump: key("pose_dump", &names.pose_dump)?,
            cam_up: key("cam_up", &names.cam_up)?,
            cam_down: key("cam_down", &names.cam_down)?,
            cam_left: key("cam_left", &names.cam_left)?,
            cam_right: key("cam_right", &names.cam_right)?,
            jump: keyboard("jump", &names.jump)?,
            interact: key("interact", &names.interact)?,
            use_item: keyboard("use_item", &names.use_item)?,
            walk: keyboard("walk", &names.walk)?,
            cursor: keyboard("cursor", &names.cursor)?,
            ranged: bind("ranged", &names.ranged)?,
        },
        controls: SoulsControls {
            quick_item,
            cursor_keys,
        },
        live,
    })
}

/// A combat bind's name: a key name, optionally after `Shift+`.
pub fn parse_bind(name: &str) -> Option<SoulsBind> {
    let trimmed = name.trim();
    let (shift, rest) = match trimmed.split_once('+') {
        Some((modifier, rest)) if modifier.trim().eq_ignore_ascii_case("shift") => (true, rest),
        Some(_) => return None,
        None => (false, trimmed),
    };
    let key = parse_key(rest)?;
    // Shift is no chord with itself.
    if shift && matches!(key, SoulsKey::Key(KeyCode::ShiftLeft | KeyCode::ShiftRight)) {
        return None;
    }
    Some(SoulsBind { key, shift })
}

/// A bind's key name, case-insensitive.
pub fn parse_key(name: &str) -> Option<SoulsKey> {
    use KeyCode as K;
    let upper = name.trim().to_ascii_uppercase();
    let key = match upper.as_str() {
        "A" => K::KeyA,
        "B" => K::KeyB,
        "C" => K::KeyC,
        "D" => K::KeyD,
        "E" => K::KeyE,
        "F" => K::KeyF,
        "G" => K::KeyG,
        "H" => K::KeyH,
        "I" => K::KeyI,
        "J" => K::KeyJ,
        "K" => K::KeyK,
        "L" => K::KeyL,
        "M" => K::KeyM,
        "N" => K::KeyN,
        "O" => K::KeyO,
        "P" => K::KeyP,
        "Q" => K::KeyQ,
        "R" => K::KeyR,
        "S" => K::KeyS,
        "T" => K::KeyT,
        "U" => K::KeyU,
        "V" => K::KeyV,
        "W" => K::KeyW,
        "X" => K::KeyX,
        "Y" => K::KeyY,
        "Z" => K::KeyZ,
        "0" => K::Digit0,
        "1" => K::Digit1,
        "2" => K::Digit2,
        "3" => K::Digit3,
        "4" => K::Digit4,
        "5" => K::Digit5,
        "6" => K::Digit6,
        "7" => K::Digit7,
        "8" => K::Digit8,
        "9" => K::Digit9,
        "F1" => K::F1,
        "F2" => K::F2,
        "F3" => K::F3,
        "F4" => K::F4,
        "F5" => K::F5,
        "F6" => K::F6,
        "F7" => K::F7,
        "F8" => K::F8,
        "F9" => K::F9,
        // F10 is the mode toggle itself.
        "F11" => K::F11,
        "F12" => K::F12,
        "SPACE" => K::Space,
        "TAB" => K::Tab,
        "BACKQUOTE" | "`" => K::Backquote,
        "LEFTSHIFT" | "SHIFT" => K::ShiftLeft,
        "LEFTCTRL" | "CTRL" => K::ControlLeft,
        "LEFTALT" | "ALT" => K::AltLeft,
        "CAPSLOCK" => K::CapsLock,
        "ESCAPE" | "ESC" => K::Escape,
        "ENTER" | "RETURN" => K::Enter,
        "UP" | "ARROWUP" => K::ArrowUp,
        "DOWN" | "ARROWDOWN" => K::ArrowDown,
        "LEFT" | "ARROWLEFT" => K::ArrowLeft,
        "RIGHT" | "ARROWRIGHT" => K::ArrowRight,
        "RIGHTSHIFT" => K::ShiftRight,
        "RIGHTCTRL" => K::ControlRight,
        "RIGHTALT" => K::AltRight,
        "MOUSELEFT" | "BUTTON1" => return Some(SoulsKey::Mouse(MouseButton::Left)),
        "MOUSERIGHT" | "BUTTON2" => return Some(SoulsKey::Mouse(MouseButton::Right)),
        "MOUSEMIDDLE" | "BUTTON3" => return Some(SoulsKey::Mouse(MouseButton::Middle)),
        // The bindings map BUTTON4 to winit's `Forward` and BUTTON5 to `Back`.
        "MOUSE4" | "BUTTON4" => return Some(SoulsKey::Mouse(MouseButton::Forward)),
        "MOUSE5" | "BUTTON5" => return Some(SoulsKey::Mouse(MouseButton::Back)),
        _ => return None,
    };
    Some(SoulsKey::Key(key))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A partial file keeps every default it does not name; a bad key name or switch is refused
    /// with the name.
    #[test]
    fn partial_file_keeps_defaults_and_bad_names_are_refused() {
        let config = SoulsConfig::from_text(
            "[features]\nroot_motion = false\n[binds]\nheavy = \"g\"\nguard = \"Mouse5\"\n",
        )
        .expect("a valid file");
        assert!(!config.features.root_motion);
        assert!(config.features.lock_on);
        assert_eq!(
            config.binds.heavy,
            SoulsBind::plain(SoulsKey::Key(KeyCode::KeyG))
        );
        assert_eq!(
            config.binds.guard,
            SoulsBind::plain(SoulsKey::Mouse(MouseButton::Back))
        );
        assert_eq!(
            config.binds.light,
            SoulsBind::plain(SoulsKey::Mouse(MouseButton::Left))
        );
        assert_eq!(
            config.binds.parry,
            SoulsBind::shifted(SoulsKey::Mouse(MouseButton::Right))
        );
        assert_eq!(config.controls.cursor_keys.first(), Some(&KeyCode::Escape));
        assert_eq!(
            SoulsConfig::from_text("").expect("empty"),
            SoulsConfig::default()
        );

        let bad_key = SoulsConfig::from_text("[binds]\nlight = \"F10\"\n").unwrap_err();
        assert!(bad_key.contains("F10"), "{bad_key}");
        assert!(SoulsConfig::from_text("[features]\nfly = true\n").is_err());
        assert!(SoulsConfig::from_text("[binds]\nlight = \"Ctrl+E\"\n").is_err());
        let mouse_jump = SoulsConfig::from_text("[binds]\njump = \"MouseLeft\"\n").unwrap_err();
        assert!(mouse_jump.contains("keyboard"), "{mouse_jump}");

        // The `[live]` table takes any name; each is read by name with its default in code.
        let live = SoulsConfig::from_text(
            "[live]\nnew_switch = true\nreach = 1.5\nsteps = 3\nkey = \"F8\"\n",
        )
        .expect("a live table");
        assert!(live.live_flag("new_switch", false));
        assert!(live.live_flag("absent", true), "the default");
        assert_eq!(live.live_number("reach", 0.0), 1.5);
        assert_eq!(live.live_number("steps", 0.0), 3.0);
        assert_eq!(
            live.live_number("key", 9.0),
            9.0,
            "not a number: the default"
        );
        assert_eq!(
            live.live_key("key", SoulsKey::Key(KeyCode::KeyA)),
            SoulsKey::Key(KeyCode::F8)
        );
        assert_eq!(
            live.live_key("absent", SoulsKey::Key(KeyCode::KeyA)),
            SoulsKey::Key(KeyCode::KeyA)
        );
    }

    /// The options window's writes keep the owner's comments and order: a key is replaced where
    /// it stands, added after its section's last setting or in a new section, and dropped for its
    /// default; values become TOML literals.
    #[test]
    fn the_options_window_edits_souls_toml_in_place() {
        let text =
            "# mine\n[live]\n# jiggle\nsoft_jiggle = 0.2\n\n[binds]\nlight = \"MouseLeft\"\n";
        let out = set_toml_line(text, "live", "soft_jiggle", Some("0.5"));
        assert_eq!(
            out,
            "# mine\n[live]\n# jiggle\nsoft_jiggle = 0.5\n\n[binds]\nlight = \"MouseLeft\"\n"
        );
        let out = set_toml_line(&out, "live", "crosshair", Some("false"));
        assert!(
            out.contains("soft_jiggle = 0.5\ncrosshair = false\n\n[binds]"),
            "{out}"
        );
        let out = set_toml_line(&out, "features", "hud", Some("false"));
        assert!(
            out.ends_with("light = \"MouseLeft\"\n\n[features]\nhud = false\n"),
            "{out}"
        );
        let out = set_toml_line(&out, "live", "soft_jiggle", None);
        assert!(
            !out.contains("soft_jiggle") && out.contains("# jiggle"),
            "{out}"
        );
        assert_eq!(toml_literal("Shift+MouseLeft"), "\"Shift+MouseLeft\"");
        assert_eq!(toml_literal("1.5"), "1.5");
        assert_eq!(toml_literal("true"), "true");
        assert!(SoulsConfig::from_text(&out).is_ok());
    }
}
