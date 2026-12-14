//! The Souls presses: dodge (on release; a hold while moving sprints, mounted a Mouse5 toggle),
//! light, heavy (charged on hold, the uncharged swing when released inside the charge window),
//! the running attacks, the guard and the guard counter, poise and hyperarmor, the crouch and
//! crouch attack, the jump attacks, the left-hand chain and the parry. Every request goes through the engine
//! ([`submit_and_play`]), so buffering, cancel windows, stamina and refusals are its rules.
//! An accepted jump attack keeps its playback clock through touchdown. If the kit has only
//! a landing row or the air request was refused, touchdown submits the landing row once.
//!
//! The raw keys run through the binding dispatch's typing gate ([`UiKeyboardCapture`]): a focused
//! EditBox eats every key and a shown keyboard frame eats the key it consumed.

use benilla_combat_core::{
    ActionId, ActionKind, ActionRefusal, EngineEvent, Kit, KitAction, Milli,
};
use bevy::prelude::*;

use super::config::{SoulsBind, SoulsFeatures, SoulsKey};
use super::{
    current_kit, in_window, running_action, souls_on, ChargeHold, ErControls, SoulsConfig,
    SoulsState,
};
use crate::bindings::{BindingsState, Input};
use crate::combat_kit::{
    resolve_dodge, resolve_press, roll_load, GripHand, PlayerKit, Press, STAMINA_SCALE,
};
use crate::combat_mode::CombatModeView;
use crate::combat_playback::{
    play_clip, play_starts, stock_press, submit_and_play, ActionPhase, CombatPlaybackState, Defense,
};
use crate::combat_profiles::CombatProfiles;
use crate::creature_anim::{move_flags, ActionAnim, PlaySeq};
use crate::entities::GripStow;
use crate::net::SelfPlayer;
use crate::player::Player;
use crate::ui_script::UiKeyboardCapture;

/// Holding dodge this long while moving is a sprint, not a roll (ER's tap/hold split).
const SPRINT_AFTER_SECONDS: f32 = 0.35;
/// The sprint's drain, kit points a second (authored; the bar is the kit's).
const SPRINT_DRAIN_POINTS_PER_SECOND: f32 = 8.0;
/// A crouched sprint (`stealth_moves`) drains this much more: the stealth penalty on the client's
/// side (the server's is a run-speed cap and more noise and sight).
const STEALTH_SPRINT_DRAIN_FACTOR: f32 = 1.5;
/// A crouched roll (`stealth_moves`) costs this many kit points on top of the roll's own: the
/// server is not told of a roll, so its stealth penalty is the stamina.
const STEALTH_ROLL_EXTRA_POINTS: u32 = 10;
/// The movement keys may all be up this long without ending a sprint (a direction change).
const SPRINT_NEUTRAL_GRACE_SECONDS: f32 = 0.2;
/// Live-store name of the mounted sprint toggle being on (`bool`). It sprints while a movement key is
/// held, so stopping only pauses it; a second press, a cast, running out of stamina or leaving
/// the mode puts it down.
const SPRINT_ARMED: &str = "souls.sprint_armed";
/// `UNIT_FIELD_FLAGS`: carried by a flight master's taxi.
const UNIT_FLAG_TAXI: u32 = 0x0010_0000;
/// A light or heavy press this long after the sprint ends (Space let go to click) is still the
/// running attack, so it does not need both held at once.
const RUN_ATTACK_GRACE_SECONDS: f32 = 0.3;
/// A guarded hit's stamina cost in kit points until the server sends the attacker's guard damage
/// (authored).
const GUARD_HIT_POINTS: u32 = 25;
/// A guard broken at zero stamina stays down this long.
const GUARD_BREAK_SECONDS: f32 = 1.0;
/// A guarded hit opens the guard counter for this long.
const GUARD_COUNTER_SECONDS: f32 = 1.0;
/// Live-store name of when a dodge was last pressed against a recovery whose cancel window had
/// not opened yet (`Option<f32>`, seconds): it goes when the window opens ([`late_dodge`]).
const DODGE_WISH: &str = "souls.dodge_wish";
/// ...if that is within this long of the press; after it the press is forgotten.
const DODGE_WISH_SECONDS: f32 = 0.4;
/// Live-store name of when a cast was last pressed against a body not free for it yet
/// (`Option<f32>`, seconds): it begins when the action running lets it ([`kept_cast`]).
const CAST_WISH: &str = "souls.cast.wish";
/// ...if that is within this long of the press.
pub(super) const CAST_WISH_SECONDS: f32 = 1.0;
/// The bar flashes red this long after a press refused for stamina.
const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// Full poise, authored points (ER's medium-armour range).
const POISE_MAX: f32 = 51.0;
/// What one landed hit takes off poise until the server sends the attacker's poise damage
/// (authored).
const POISE_DAMAGE_PER_HIT: f32 = 20.0;
/// Inside a heavy's windup and swing a hit takes this share of that (hyperarmor).
const HYPERARMOR_POISE_FACTOR: f32 = 0.5;
/// Poise refills this long after the last hit that took it, as ER's does.
const POISE_RESET_SECONDS: f32 = 30.0;
/// `ShieldBlock`, the stand-in clip for raising the guard and taking a guarded hit.
const ANIM_SHIELD_BLOCK: u16 = 24;

/// The raw key state behind the typing gate, read as the Souls binds read it.
///
/// - With the ER layout on, a mouse bind counts only while the layout claims its button: the
///   primary buttons while the camera orbits (with the cursor up they are the UI's again).
/// - A `Shift+` bind's press needs Shift down; a plain bind whose key also has a `Shift+` bind
///   needs Shift up, for its press and its hold. A `Shift+` bind's hold ignores Shift, so letting
///   go of Shift mid-charge keeps the charge.
///
/// - With a chord key set ([`Self::without_chords`]) and held, the grip chords' two keys read as
///   up: held interact + a mouse button switches the grip ([`grip_toggle`]) and must not also
///   swing or raise the guard.
pub(super) struct KeyRead<'a> {
    keys: &'a ButtonInput<KeyCode>,
    mouse: &'a ButtonInput<MouseButton>,
    capture: &'a UiKeyboardCapture,
    er: &'a ErControls,
    /// The chord's held key and its two pressed keys.
    chord: Option<(SoulsKey, [SoulsKey; 2])>,
}

impl<'a> KeyRead<'a> {
    pub(super) fn new(
        keys: &'a ButtonInput<KeyCode>,
        mouse: &'a ButtonInput<MouseButton>,
        capture: &'a UiKeyboardCapture,
        er: &'a ErControls,
    ) -> Self {
        Self {
            keys,
            mouse,
            capture,
            er,
            chord: None,
        }
    }

    /// The same read with the grip chords' keys taken out while interact is held; nothing
    /// changes with the grip switch off.
    pub(super) fn without_chords(mut self, config: &SoulsConfig) -> Self {
        let binds = config.binds;
        self.chord = config
            .features
            .two_hand
            .then_some((binds.interact, [binds.grip_right, binds.grip_left]));
        self
    }

    /// The chords' held key is down.
    fn chord_held(&self, held: SoulsKey) -> bool {
        !self.capture.typing
            && match held {
                SoulsKey::Key(code) => self.keys.pressed(code),
                SoulsKey::Mouse(button) => self.mouse.pressed(button),
            }
    }

    fn eaten(&self, key: SoulsKey) -> bool {
        let super_down =
            self.keys.pressed(KeyCode::SuperLeft) || self.keys.pressed(KeyCode::SuperRight);
        super_down
            || self.capture.typing
            || self
                .chord
                .is_some_and(|(held, pressed)| pressed.contains(&key) && self.chord_held(held))
            || match key {
                SoulsKey::Key(code) => self.capture.consumed.contains(&code),
                SoulsKey::Mouse(button) => self.er.active() && !self.er.claims_mouse(button),
            }
    }

    /// A key went down this frame, read raw behind the typing gate and the layout's claim.
    pub(super) fn key_just_pressed(&self, key: SoulsKey) -> bool {
        !self.eaten(key)
            && match key {
                SoulsKey::Key(code) => self.keys.just_pressed(code),
                SoulsKey::Mouse(button) => self.mouse.just_pressed(button),
            }
    }

    fn shift(&self) -> bool {
        self.keys.pressed(KeyCode::ShiftLeft) || self.keys.pressed(KeyCode::ShiftRight)
    }

    /// Whether Shift is as the bind wants it.
    fn shift_fits(&self, bind: SoulsBind, press: bool) -> bool {
        if bind.shift {
            !press || self.shift()
        } else {
            !self.er.shifted.contains(&bind.key) || !self.shift()
        }
    }

    pub(super) fn raw_down(&self, key: SoulsKey) -> bool {
        !self.eaten(key)
            && match key {
                SoulsKey::Key(code) => self.keys.pressed(code),
                SoulsKey::Mouse(button) => self.mouse.pressed(button),
            }
    }

    pub(super) fn down(&self, bind: SoulsBind) -> bool {
        self.shift_fits(bind, false) && self.raw_down(bind.key)
    }

    pub(super) fn just_pressed(&self, bind: SoulsBind) -> bool {
        self.shift_fits(bind, true)
            && !self.eaten(bind.key)
            && match bind.key {
                SoulsKey::Key(code) => self.keys.just_pressed(code),
                SoulsKey::Mouse(button) => self.mouse.just_pressed(button),
            }
    }

    /// Whether a hold is still held: only typing eats it. A shown keyboard frame's per-frame
    /// consumption (an OS key repeat landing on it) must not end a sprint mid-hold.
    fn held(&self, bind: SoulsBind) -> bool {
        !self.capture.typing
            && match bind.key {
                SoulsKey::Key(code) => self.keys.pressed(code),
                SoulsKey::Mouse(button) => self.mouse.pressed(button),
            }
    }

    fn just_released(&self, bind: SoulsBind) -> bool {
        !self.eaten(bind.key)
            && match bind.key {
                SoulsKey::Key(code) => self.keys.just_released(code),
                SoulsKey::Mouse(button) => self.mouse.just_released(button),
            }
    }
}

/// The held movement keys as `MOVEMENTFLAGS` bits, the turn keys counting as strafes while they
/// strafe (lock-on). Under the free camera without a lock the body runs where it faces, so any
/// held key is forward.
fn held_flags(bindings: &BindingsState, turn_keys_strafe: bool, free_run: bool) -> u32 {
    if free_run {
        let any = [
            Input::MoveForward,
            Input::MoveBackward,
            Input::StrafeLeft,
            Input::StrafeRight,
            Input::TurnLeft,
            Input::TurnRight,
        ]
        .into_iter()
        .any(|input| bindings.pressed(input));
        return if any { move_flags::FORWARD } else { 0 };
    }
    let mut flags = 0;
    if bindings.pressed(Input::MoveForward) {
        flags |= move_flags::FORWARD;
    }
    if bindings.pressed(Input::MoveBackward) {
        flags |= move_flags::BACKWARD;
    }
    if bindings.pressed(Input::StrafeLeft)
        || (turn_keys_strafe && bindings.pressed(Input::TurnLeft))
    {
        flags |= move_flags::STRAFE_LEFT;
    }
    if bindings.pressed(Input::StrafeRight)
        || (turn_keys_strafe && bindings.pressed(Input::TurnRight))
    {
        flags |= move_flags::STRAFE_RIGHT;
    }
    flags
}

/// The uncharged swing a charged heavy releases into: the same name without `Charge`.
fn uncharged(kit: &Kit, id: ActionId) -> Option<ActionId> {
    let action = kit.action(id)?;
    let base = action.name.strip_suffix("Charge")?;
    kit.action_named(base).map(|action| action.id)
}

/// The kit action a heavy press asks for.
///
/// - Sprinting (with running attacks on): `RunHeavy`.
/// - Inside the guard counter window: `GuardCounter`.
/// - Otherwise the running action's `next_heavy`, else `Heavy1Charge`, else `Heavy1`, else the
///   kit's first heavy. With charging off, a `…Charge` action is swapped for its uncharged swing.
fn heavy_action(
    kit: &Kit,
    running: Option<ActionId>,
    sprinting: bool,
    counter: bool,
    features: &SoulsFeatures,
) -> Option<ActionId> {
    let named = |name: &str| kit.action_named(name).map(|action| action.id);
    if sprinting && features.running_attacks {
        if let Some(id) = named("RunHeavy") {
            return Some(id);
        }
    }
    if counter && features.guard_counter {
        if let Some(id) = named("GuardCounter") {
            return Some(id);
        }
    }
    let chosen = running
        .and_then(|id| kit.action(id))
        .and_then(|action| action.next_heavy)
        .or_else(|| named("Heavy1Charge"))
        .or_else(|| named("Heavy1"))
        .or_else(|| {
            kit.actions
                .iter()
                .find(|action| action.kind == ActionKind::MeleeHeavy)
                .map(|action| action.id)
        })?;
    if features.charge {
        Some(chosen)
    } else {
        Some(uncharged(kit, chosen).unwrap_or(chosen))
    }
}

/// The light press: `RunLight` while sprinting (with running attacks on), else the kit's chain.
fn light_action(
    kit: &Kit,
    running: Option<ActionId>,
    sprinting: bool,
    features: &SoulsFeatures,
) -> Option<ActionId> {
    if sprinting && features.running_attacks {
        if let Some(action) = kit.action_named("RunLight") {
            return Some(action.id);
        }
    }
    // A light press during an Ash does not follow its `next_light` (the importer links
    // `Skill<art>` to `Skill<art>Follow`): only the skill key plays the follow-up and reports it.
    let running = running.filter(|id| {
        kit.action(*id)
            .is_none_or(|action| !action.name.starts_with("Skill"))
    });
    resolve_press(kit, running, Press::Light, 0)
}

/// Whether a swing's tunable dodge cancel is open at `frame`: `share` of the way through the
/// recovery after its last hit (0 at the hit's end, 1 at the action's). `None` when `share` is
/// negative (the kit's own cancel frame stands) or the action is no swing with a hit. Frames
/// are the action's own, so the window keeps its place when attack speed runs the action
/// faster.
fn melee_cancel_open(action: &KitAction, frame: Milli, share: f32) -> Option<bool> {
    if share < 0.0 || !matches!(action.kind, ActionKind::MeleeLight | ActionKind::MeleeHeavy) {
        return None;
    }
    let last = action.hits.iter().map(|hit| hit.to.0).max()?;
    let recovery = (action.total.0 - last).max(0) as f32;
    Some(frame.0 as f32 >= last as f32 + recovery * share.min(1.0))
}

/// A dodge press against a recovery's cancel window `gate` (`None`: no recovery with a window
/// of its own is running; `Some(open)`: one is). `pressed` is this frame's press and `wished`
/// when an earlier one was held back. Returns whether a dodge goes this frame, whether it ends
/// a recovery to do so, and the press still waiting.
fn late_dodge(
    gate: Option<bool>,
    pressed: bool,
    wished: Option<f32>,
    t: f32,
) -> (bool, bool, Option<f32>) {
    let wished = if pressed {
        Some(t)
    } else {
        wished.filter(|at| t - at <= DODGE_WISH_SECONDS)
    };
    match gate {
        Some(true) if wished.is_some() => (true, true, None),
        Some(_) => (false, false, wished),
        // Nothing is owed: a press goes at once, and so does one that was waiting when its
        // recovery ended by itself.
        None => (wished.is_some(), false, None),
    }
}

/// A cast pressed while the body is busy: a press in a cast's release or recovery, a swing or a
/// roll waits up to [`CAST_WISH_SECONDS`]. `pressed` is this frame's press, `wished` when an
/// earlier one was held back, `free` whether the body may begin a cast. Returns whether one begins
/// now, and the press still waiting.
pub(super) fn kept_cast(
    pressed: bool,
    free: bool,
    wished: Option<f32>,
    t: f32,
) -> (bool, Option<f32>) {
    let wished = if pressed {
        Some(t)
    } else {
        wished.filter(|at| t - at <= CAST_WISH_SECONDS)
    };
    if free {
        (wished.is_some(), None)
    } else {
        (false, wished)
    }
}

/// The kit row `name`, for the presses that need a row of their own (jump attacks, the crouch
/// attack, the parry). A kit without it leaves the press doing nothing, said in the log.
fn kit_row(kit: &Kit, name: &str) -> Option<ActionId> {
    let row = kit.action_named(name).map(|action| action.id);
    if row.is_none() {
        info!("souls: the kit has no {name} row");
    }
    row
}

/// A weapon skill's action: the first of its catalog row's `clip` names (comma-separated) that
/// the kit has, else `Heavy1`. The server lists an Elden Ring Ash of War first (`Skill100`, from
/// `scripts/er-skill-arts.py`) and the clip every kit has after it (`JumpHeavy`), so a kit built
/// before the skill clips were imported still plays the skill. An attack skill (`pose` false)
/// never takes a hitless clip (a pose, or a step such as Blinkbolt's): the server would wait for a hit that
/// never comes, so it falls through to the next name.
fn skill_row(kit: &Kit, clips: &str, pose: bool) -> Option<ActionId> {
    clips
        .split(',')
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .find_map(|name| {
            kit.action_named(name)
                .filter(|action| pose || !action.hits.is_empty())
                .map(|action| action.id)
        })
        .or_else(|| kit_row(kit, "Heavy1"))
}

/// A step Ash's direction (Quickstep, Bloodhound's Step): `Skill<art>Back`, `Left` or `Right`
/// for the held `flags` when the kit has it, else the forward `row`. Only under a lock does a
/// held key pick a side; free, the body already faces where it moves.
fn step_row(kit: &Kit, row: ActionId, flags: u32, locked: bool) -> ActionId {
    let Some(name) = kit.action(row).map(|action| action.name.as_str()) else {
        return row;
    };
    let side = if !locked {
        None
    } else if flags & move_flags::BACKWARD != 0 {
        Some("Back")
    } else if flags & move_flags::STRAFE_LEFT != 0 {
        Some("Left")
    } else if flags & move_flags::STRAFE_RIGHT != 0 {
        Some("Right")
    } else {
        None
    };
    side.and_then(|side| kit.action_named(&format!("{name}{side}")))
        .map_or(row, |action| action.id)
}

/// An Ash of War's follow-up: `Skill<art>Follow` while `Skill<art>` runs (the kit importer's
/// names, `scripts/er-skill-arts.py`). None for any other running action, and for a follow-up
/// itself.
fn follow_action(kit: &Kit, running: ActionId) -> Option<ActionId> {
    let name = &kit.action(running)?.name;
    let art = name.strip_prefix("Skill")?;
    if art.is_empty() || !art.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    // One with a stretch of its own to start in is [`ash_next`]'s, and so is the ending of a press
    // nothing cuts short.
    let cut = &kit.action(running)?.cancel;
    if cut.light.is_none() && cut.heavy.is_none() && cut.dodge.is_none() {
        return None;
    }
    kit.action_named(&format!("{name}Follow"))
        .filter(|action| action.charge.is_none())
        .map(|action| action.id)
}

/// Which of its clips an Ash of War goes on to, as the server is told (`SKILL_FOLLOW`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum AshPiece {
    /// The key let go early: the quick version (`Skill<art>Release`).
    Tap,
    /// Let go in the second stage (`Skill<art>Release2`).
    Tap2,
    /// The next cut of the chain, paid again.
    Follow,
    /// The ending the press runs into by itself.
    End,
}

impl AshPiece {
    fn word(self) -> &'static str {
        match self {
            AshPiece::Tap => "tap",
            AshPiece::Tap2 => "tap2",
            AshPiece::Follow => "follow",
            AshPiece::End => "end",
        }
    }
}

/// `Skill4180Release` as (`Skill4180`, `Release`); None for any other action.
fn ash_name(name: &str) -> Option<(&str, &str)> {
    let digits = name
        .strip_prefix("Skill")?
        .bytes()
        .take_while(u8::is_ascii_digit)
        .count();
    (digits > 0).then(|| name.split_at("Skill".len() + digits))
}

/// A clip that cannot be cut short goes on this long before its last frame, so a slow frame does
/// not let it end first.
const ASH_END_FRAMES: i32 = 2000;

/// What the Ash of War clip `running` at `frame` goes on to now, with the skill key `held` and a
/// follow-up `wished` for. The clips after a press carry as their `charge` the stretch of the one
/// before them in which they take over (`scripts/er-skill-arts.py`):
/// - the quick version (`Release`, `Release2`) when the key is up there;
/// - the next cut (`Follow`, then `Follow2`, `Follow3` and round again) when it is asked for;
/// - and a press nothing can cut short ends in its `Follow` by itself (a leap's landing), or while
///   the key is held in its striking `Hold` loop (Charging Rush).
fn ash_next(
    kit: &Kit,
    running: ActionId,
    frame: Milli,
    held: bool,
    wished: bool,
) -> Option<(AshPiece, ActionId)> {
    let action = kit.action(running)?;
    let (base, piece) = ash_name(&action.name)?;
    let row = |suffix: &str| kit.action_named(&format!("{base}{suffix}"));
    if piece.is_empty() && !held {
        let quick = [("Release", AshPiece::Tap), ("Release2", AshPiece::Tap2)];
        for (suffix, piece) in quick {
            let open = |row: &&KitAction| row.charge.is_some_and(|window| in_window(frame, window));
            if let Some(next) = row(suffix).filter(open) {
                return Some((piece, next.id));
            }
        }
    }
    if wished {
        let next = match piece {
            "" | "Back" | "Left" | "Right" => Some("Follow"),
            "Release" | "Release2" => Some("ReleaseFollow"),
            "Follow" | "Follow3" => Some("Follow2"),
            "Follow2" => Some("Follow3"),
            _ => None,
        };
        let open = |row: &&KitAction| row.charge.is_some_and(|(from, _)| frame >= from);
        if let Some(next) = next.and_then(row).filter(open) {
            return Some((AshPiece::Follow, next.id));
        }
    }
    // A stance (it has an Enter) has its own loop ([`loop_piece`]).
    let endless = action.cancel.light.is_none()
        && action.cancel.heavy.is_none()
        && action.cancel.dodge.is_none();
    if !endless
        || !matches!(piece, "" | "Hold")
        || frame.0 + ASH_END_FRAMES < action.total.0
        || row("Enter").is_some()
    {
        return None;
    }
    if let Some(hold) = row("Hold").filter(|hold| held && !hold.hits.is_empty()) {
        return Some((AshPiece::Follow, hold.id));
    }
    let ending = if piece.is_empty() {
        AshPiece::End
    } else {
        AshPiece::Follow
    };
    row("Follow").map(|next| (ending, next.id))
}

/// A stance Ash's actions when the kit has them: `Skill<art>Enter` and `Skill<art>Hold` beside
/// the skill's own `row` (the light strike), and `Skill<art>Follow` for the heavy one (0 when
/// absent). None for any other skill, which plays `row` on the press.
fn stance_of(
    kit: &Kit,
    row: ActionId,
    skill_id: u32,
    off_hand: bool,
) -> Option<super::skill::StanceHold> {
    let name = &kit.action(row)?.name;
    // Only hitless stance pieces make a stance: a looped attack (Wild Strikes, Spinning
    // Strikes) has hits in its Enter and Hold and plays as a plain Ash.
    let named = |suffix: &str| {
        kit.action_named(&format!("{name}{suffix}"))
            .filter(|action| action.hits.is_empty())
            .map(|action| action.id.0)
    };
    Some(super::skill::StanceHold {
        skill_id,
        off_hand,
        enter: named("Enter")?,
        hold: named("Hold")?,
        light: row.0,
        heavy: kit
            .action_named(&format!("{name}Follow"))
            .map_or(0, |action| action.id.0),
        seen: false,
    })
}

/// A looping Ash's next piece after `running` (Wild Strikes, Spinning Strikes: their
/// `Skill<art>Hold` strikes): its hold loop while the skill key is `held`, out of the press or a
/// loop; released in a loop, its finisher (`Skill<art>Follow`). None for an Ash whose hold has no
/// hit (a stance's), a released press, or anything else.
fn loop_piece(kit: &Kit, running: ActionId, held: bool) -> Option<ActionId> {
    let name = kit.action(running)?.name.as_str();
    let base = name.strip_suffix("Hold").unwrap_or(name);
    let art = base.strip_prefix("Skill")?;
    if art.is_empty() || !art.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    // A loop with no Enter is no stance: its press runs into it ([`ash_next`]).
    kit.action_named(&format!("{base}Enter"))?;
    let hold = kit
        .action_named(&format!("{base}Hold"))
        .filter(|action| !action.hits.is_empty())?;
    if held {
        Some(hold.id)
    } else if running == hold.id {
        kit.action_named(&format!("{base}Follow"))
            .map(|action| action.id)
    } else {
        None
    }
}

/// The skill in flight's next loop piece ([`loop_piece`]), on the same terms as a follow-up
/// ([`skill_follow`]): the skill's id and the piece.
fn skill_loop(kit: &Kit, running: ActionId, held: bool) -> Option<(u32, ActionId)> {
    let skill = super::skill::active()?;
    if !super::skill::may_loop(skill.skill_id, running.0)
        || benilla_app::weapon_skills::skill(skill.skill_id).is_none_or(|info| info.pose)
    {
        return None;
    }
    super::skill::cooldown_end(skill.skill_id)?;
    Some((skill.skill_id, loop_piece(kit, running, held)?))
}

/// The skill in flight's follow-up, while it plays its own Ash and has had none: the skill's id
/// and the follow-up's action.
fn skill_follow(kit: &Kit, running: ActionId) -> Option<(u32, ActionId)> {
    let skill = super::skill::active()?;
    if !super::skill::may_follow(skill.skill_id, running.0) {
        return None;
    }
    // A pose (a buff, a missile) has no hit to follow: the server refuses its follow-up.
    if benilla_app::weapon_skills::skill(skill.skill_id).is_none_or(|info| info.pose) {
        return None;
    }
    // A press the server refused (no mana, the wrong weapon) cleared its cooldown: nothing runs
    // on the server to follow.
    super::skill::cooldown_end(skill.skill_id)?;
    Some((skill.skill_id, follow_action(kit, running)?))
}

/// The left-hand press: the running left-hand chain's next swing, else the chain's first
/// (`LeftLight1`, else `PairedLight1`, as the kit importer names them). In power stance (the same
/// weapon type in both hands) the paired chain comes first.
fn left_action(kit: &Kit, running: Option<ActionId>, power_stance: bool) -> Option<ActionId> {
    let left_chain = |name: &str| name.starts_with("LeftLight") || name.starts_with("PairedLight");
    let (first, second) = if power_stance {
        ("PairedLight1", "LeftLight1")
    } else {
        ("LeftLight1", "PairedLight1")
    };
    running
        .and_then(|id| kit.action(id))
        .filter(|action| left_chain(action.name.as_str()))
        .and_then(|action| action.next_light)
        .or_else(|| kit.action_named(first).map(|action| action.id))
        .or_else(|| kit_row(kit, second))
}

/// Whether the running action is a dodge inside its i-frames. The kit's `Parry` is Dodge-kind
/// but no dodge: it shields only inside its parry window ([`in_parry_window`]), so it is skipped
/// here ([`dodge_shields`]).
pub(super) fn in_iframes(
    kit: Option<&Kit>,
    playback: &CombatPlaybackState,
    profiles: &CombatProfiles,
) -> bool {
    dodge_active(playback, profiles)
        && dodge_shields(
            kit.and_then(|kit| running_action(kit, playback))
                .map(|(_, action, _)| action.name.as_str()),
        )
}

/// Whether the running action is Dodge-kind and in its i-frames (the `Parry` too).
fn dodge_active(playback: &CombatPlaybackState, profiles: &CombatProfiles) -> bool {
    let dodge = playback
        .engine
        .as_ref()
        .and_then(|engine| engine.active())
        .and_then(|id| profiles.table.as_ref()?.get(id))
        .is_some_and(|spec| spec.kind == ActionKind::Dodge);
    dodge && playback.phase(profiles) == Some(ActionPhase::Active)
}

/// Whether a Dodge-kind action named `name` (None: not known) shields as a dodge in its
/// i-frames: every one but the kit's `Parry` (owner, 2026-12-10: "parry only").
pub(super) fn dodge_shields(name: Option<&str>) -> bool {
    name != Some("Parry")
}

/// What a hit meets in the running action: `(dodged, parried)`. `dodge_active` is a Dodge-kind
/// action in its i-frames; `running` the kit row and frame. With `parry` off the `Parry` row is a
/// plain animation.
pub(super) fn shields(
    iframes: bool,
    parry: bool,
    dodge_active: bool,
    running: Option<(&KitAction, Milli)>,
) -> (bool, bool) {
    let dodged =
        iframes && dodge_active && dodge_shields(running.map(|(action, _)| action.name.as_str()));
    let parried = parry && running.is_some_and(|(action, frame)| parry_open(action, frame));
    (dodged, parried)
}

/// The share of the kit's `iframes` row a `Parry` is active for. A parry is a read, not a
/// default: the window is cut so a mistimed press is a commitment, and past it a hit lands (the
/// `Parry` gives no dodge i-frames, [`dodge_shields`]), where a dodge keeps its row.
pub(super) const PARRY_WINDOW_SHARE: f32 = 0.65;

/// The kit's `iframes` row cut to [`PARRY_WINDOW_SHARE`], starting where the row starts.
pub(super) fn parry_window((from, to): (Milli, Milli)) -> (Milli, Milli) {
    let len = ((to.0 - from.0) as f32 * PARRY_WINDOW_SHARE).round() as i32;
    (from, Milli(from.0 + len))
}

/// Whether the running action is the kit's `Parry` inside its window (its `iframes` row, cut to
/// [`PARRY_WINDOW_SHARE`]): a hit there is deflected, and an enemy strike judged there is a parry
/// ([`super::server`]).
pub(super) fn in_parry_window(kit: &Kit, playback: &CombatPlaybackState) -> bool {
    running_action(kit, playback).is_some_and(|(_, action, frame)| parry_open(action, frame))
}

/// Whether `action` at `frame` is the kit's `Parry` inside its window.
pub(super) fn parry_open(action: &KitAction, frame: Milli) -> bool {
    action.name == "Parry"
        && action
            .iframes
            .is_some_and(|window| in_window(frame, parry_window(window)))
}

/// The grip switch, as Elden Ring's: any weapon in one hand or in both.
///
/// - The grip key, or held interact + `grip_right`: the right-hand weapon between one hand and
///   both.
/// - Held interact + `grip_left`: the left-hand weapon in both hands, or back.
///
/// The switch waits for the hands to be free: nothing running, not guarding. The kit swaps to the
/// held weapon's moveset for that grip on the spot (the profiles recompile from the new
/// generation), and [`grip_stow`] puts the other hand's item away.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn grip_toggle(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<ErControls>,
    ),
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    playback: Res<CombatPlaybackState>,
    souls: Res<SoulsState>,
    mut kit: ResMut<PlayerKit>,
) {
    let (keys, mouse, capture, er) = raw;
    if !souls_on(&view) || !config.features.two_hand {
        return;
    }
    let binds = config.binds;
    let input = KeyRead::new(&keys, &mouse, &capture, &er);
    let chord = |key| input.chord_held(binds.interact) && input.key_just_pressed(key);
    let hand = if input.just_pressed(binds.grip) || chord(binds.grip_right) {
        GripHand::Right
    } else if chord(binds.grip_left) {
        GripHand::Left
    } else {
        return;
    };
    let busy = souls.guarding
        || playback
            .engine
            .as_ref()
            .is_some_and(|engine| engine.active().is_some());
    if busy {
        info!("souls: grip switch waits for free hands");
        return;
    }
    if !kit.switch_grip(hand) {
        info!("souls: no weapon in that hand to switch the grip of");
    }
}

/// Where the grip leaves our own hand items ([`PlayerKit::grip_stow`]), kept on the player for
/// the equipment resolve; off with the mode, so stock play shows every item where it is worn.
pub(super) fn grip_stow(
    mut commands: Commands,
    view: Res<CombatModeView>,
    kit: Res<PlayerKit>,
    me: Query<(Entity, Option<&GripStow>), With<SelfPlayer>>,
) {
    let Ok((entity, current)) = me.single() else {
        return;
    };
    let wanted = if souls_on(&view) {
        kit.grip_stow()
    } else {
        GripStow::default()
    };
    if current.copied().unwrap_or_default() != wanted {
        commands.entity(entity).insert(wanted);
    }
}

/// The Souls presses, the guard, the sprint and the charge release. Off, the state resets and the
/// playback's defense goes back to the stock rule.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn souls_input(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<BindingsState>,
        Res<ErControls>,
    ),
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    player: Res<Player>,
    me: Query<Entity, With<SelfPlayer>>,
    mut critical: (
        super::targets::Units,
        crate::target::RelationWorld,
        ResMut<super::server::SoulsLink>,
    ),
    mut playback: ResMut<CombatPlaybackState>,
    mut souls: ResMut<SoulsState>,
    mut play_seq: ResMut<PlaySeq>,
    mut actions: MessageWriter<ActionAnim>,
) {
    if !souls_on(&view) {
        if !souls.is_reset() {
            *souls = SoulsState::default();
        }
        if playback.defense != Defense::default()
            || playback.guarded_hits != 0
            || playback.poised_hits != 0
        {
            playback.defense = Defense::default();
            playback.guarded_hits = 0;
            playback.poised_hits = 0;
        }
        if benilla_app::live::var(SPRINT_ARMED, false) {
            benilla_app::live::set_var(SPRINT_ARMED, false);
        }
        super::riding::set_riding(false);
        return;
    }
    let (keys, mouse, capture, bindings, er) = raw;
    let Ok(entity) = me.single() else {
        return;
    };
    let input = KeyRead::new(&keys, &mouse, &capture, &er).without_chords(&config);
    let t = time.elapsed_secs();
    let dt = time.delta_secs();
    let features = config.features;
    let binds = config.binds;
    let kit_now = current_kit(&kit, &profiles);
    // Dual wielding, the guard bind swings the left hand instead (Elden Ring's left-hand button).
    let dual = kit.dual_wielding();
    // Mounted, the body rides: no roll, guard or crouch. On the ground it fights from the saddle
    // with the horseback swings, the shots and the casts ([`super::riding`]); in the air not at all.
    let me_store = critical.1.me_store();
    let mounted = me_store.is_some_and(|store| store.0.unit_mount_display_id() != 0);
    let taxi = me_store.is_some_and(|store| store.0.unit_flags() & UNIT_FLAG_TAXI != 0);
    let riding = mounted && !taxi && !player.in_flight();
    super::riding::set_riding(riding);
    // Mounted, the sprint is a toggle (`[live]` `sprint_key`, Mouse5; owner, 2026-12-11: "Mouse5
    // must toggle sprint ONLY THEN MOUNTED"); on foot it is the dodge key's hold, and Mouse5 is the
    // left hand's. `[live]` `sprint_hold` keeps the hold mounted too.
    let sprint_hold = !mounted || config.live_flag("sprint_hold", false);
    let sprint_key = config.live_key("sprint_key", super::config::SPRINT_KEY);
    let sprint_toggled = !sprint_hold && input.key_just_pressed(sprint_key);
    let left_on_sprint = !sprint_hold && !binds.left.shift && binds.left.key == sprint_key;
    // A shield or an empty left hand beside a weapon has no left-hand attacks.
    let left_press = features.left_hand
        && kit.left_hand_attacks()
        && ((input.just_pressed(binds.left) && !left_on_sprint)
            || (dual && input.just_pressed(binds.guard)));
    // Costs authored in kit points are scaled like the kit's own; the stock bar is unscaled.
    let scale = if kit_now.is_some() {
        STAMINA_SCALE.unsigned_abs()
    } else {
        1
    };
    // In the ranged stance a lock holds the body only while a draw is held ([`super::drive`]).
    let locked = features.lock_on
        && souls.lock.is_some()
        && (!souls.ranged
            || super::ranged::drawing()
            || config.live_flag("ranged_lock_steers", false));
    let flags = held_flags(&bindings, locked, er.free_camera && !locked);
    let moving = flags != 0;
    let now = playback.ticks_at();
    // A mount that cannot fly sprints (without stamina) and double-jumps (`mount_moves`).
    let mount_moves = mounted && features.mount_moves && !benilla_app::souls::can_fly();
    if souls.mount_moves != mount_moves {
        souls.mount_moves = mount_moves;
    }
    // Sprinting is the body's, unless overloaded, or a ground mount's, or a flyer's (owner,
    // 2026-12-11: "ER sprint while flying"; the server raises the flight speed with the run's).
    let may_sprint = (!mounted && !super::server::overloaded(&critical.2))
        || mount_moves
        || (mounted && benilla_app::souls::can_fly());

    // The regen's share of normal: Alchemy's Vigor (the server's `AURA regen`) times the equip
    // load tier's (light 1.5, heavy and overloaded 0.8, as the server tunes its own pool). What
    // the bar regenerated since last frame is topped up, or held back, by the difference. Only a
    // rise counts, so spends and the regen delay are the engine's as always.
    let aura = critical.2.aura;
    let load_regen = super::server::equip_load(&critical.2).map_or(1.0, |(tier, _)| tier.regen());
    // Overloaded (Elden Ring's): no roll and no sprint; the server slows the run to a walk.
    let overloaded = super::server::overloaded(&critical.2);
    {
        let link = &mut *critical.2;
        match playback.engine.as_mut() {
            Some(engine) => {
                let bar = engine.stamina();
                let rose = link.regen_seen.map_or(0, |seen| bar.saturating_sub(seen));
                let regen = aura.regen(t) * load_regen;
                let whole = regen_adjust(&mut link.regen_owed, rose, regen);
                if whole > 0 {
                    engine.add_stamina(u32::try_from(whole).unwrap_or(u32::MAX));
                } else if whole < 0 {
                    engine.take_stamina(u32::try_from(-whole).unwrap_or(u32::MAX));
                }
                link.regen_seen = Some(engine.stamina());
            }
            None => link.regen_seen = None,
        }
    }

    // Guarded hits since last frame: each costs stamina; an empty bar breaks the guard.
    let guarded = std::mem::take(&mut playback.guarded_hits);
    if guarded > 0 {
        if let Some(engine) = playback.engine.as_mut() {
            // Stamina stat widens the bar's effective depth: the same blow costs less of it.
            let stamina_stat = critical
                .1
                .me_store()
                .and_then(|store| store.0.unit_stat(2))
                .unwrap_or(0)
                .min(2_000);
            let cost = GUARD_HIT_POINTS
                .saturating_mul(scale)
                .saturating_mul(guarded)
                .saturating_mul(120)
                / (120 + stamina_stat);
            // Alchemy's Grit (`AURA guard`) cuts it.
            let cost = (cost as f32 * aura.guard(t)).round() as u32;
            let stamina = engine.stamina();
            if stamina <= cost {
                engine.set_stamina(0, now);
                souls.guarding = false;
                souls.guard_broken_until = t + GUARD_BREAK_SECONDS;
                info!("souls: guard broken");
            } else {
                engine.set_stamina(stamina - cost, now);
                if features.guard_counter {
                    // `[live]` `guard_counter_seconds` tunes the window in game (0.2..3 s).
                    let window = config
                        .live_number("guard_counter_seconds", GUARD_COUNTER_SECONDS)
                        .clamp(0.2, 3.0);
                    souls.counter_until = t + window;
                }
                // The retarget holds the stance's own guard; the stock one is a shield's.
                if !features.retarget_locomotion {
                    play_clip(ANIM_SHIELD_BLOCK, entity, &mut play_seq, &mut actions);
                }
            }
        }
    }

    // Poise: a hit poise held costs poise (half inside a heavy's windup, the hyperarmor); at zero
    // it breaks, the hit staggers and the poise refills. It also refills a while after the last
    // hit, as ER's does.
    let poised = std::mem::take(&mut playback.poised_hits);
    if !features.poise || (souls.poise.is_some() && t >= souls.poise_reset_at) {
        souls.poise = None;
    }
    if poised > 0 && features.poise {
        let armoured = kit_now.is_some_and(|kit| hyperarmor(kit, &playback));
        let factor = if armoured {
            HYPERARMOR_POISE_FACTOR
        } else {
            1.0
        };
        // Alchemy's Weight (`AURA poise`) raises the full poise.
        let full = POISE_MAX * aura.poise(t);
        let left =
            souls.poise.unwrap_or(full).min(full) - POISE_DAMAGE_PER_HIT * factor * poised as f32;
        souls.poise_reset_at = t + POISE_RESET_SECONDS;
        if left <= 0.0 {
            souls.poise = None;
            info!("souls: poise broken");
            stagger(
                &mut playback,
                entity,
                &profiles,
                &mut play_seq,
                &mut actions,
            );
        } else {
            souls.poise = Some(left);
        }
    }

    // The guard: held while nothing runs, not sprinting and not broken.
    let idle = playback
        .engine
        .as_ref()
        .is_some_and(|engine| engine.active().is_none());
    let guard = features.guard
        && !dual
        && input.down(binds.guard)
        && t >= souls.guard_broken_until
        && idle
        && !souls.sprinting
        && !mounted
        && !souls.ranged;
    if guard && !souls.guarding && !features.retarget_locomotion {
        play_clip(ANIM_SHIELD_BLOCK, entity, &mut play_seq, &mut actions);
    }
    souls.guarding = guard;

    // The dodge key: a tap rolls on release, a hold while moving sprints.
    if input.just_pressed(binds.dodge) {
        souls.dodge_down_at = Some(t);
        souls.dodge_sprinted = false;
    }
    let dodge_held = input.held(binds.dodge);
    let dodge_released =
        input.just_released(binds.dodge) || (!dodge_held && souls.dodge_down_at.is_some());
    let held_for = souls.dodge_down_at.map_or(0.0, |at| t - at);
    let has_stamina = playback
        .engine
        .as_ref()
        .is_some_and(|engine| engine.stamina() > 0);
    if moving {
        souls.last_moving_at = t;
    }
    // A direction change through neutral (or a frame of no keys) keeps the sprint.
    let moving_now = moving || t - souls.last_moving_at < SPRINT_NEUTRAL_GRACE_SECONDS;
    // The player's own cast ends a sprint too ([`super::catalyst`]); a mount runs on under it.
    let cast_now = super::catalyst::plants(riding);
    let mut toggled_off = false;
    let sprint_wanted = if sprint_hold {
        // Off the mount the toggle goes down with it.
        if benilla_app::live::var(SPRINT_ARMED, false) {
            benilla_app::live::set_var(SPRINT_ARMED, false);
        }
        dodge_held && held_for >= SPRINT_AFTER_SECONDS
    } else {
        // The toggle: a press turns it on (sprinting with the next movement key when standing),
        // a second press off.
        let mut armed = benilla_app::live::var(SPRINT_ARMED, false);
        if sprint_toggled {
            if souls.sprinting || armed {
                toggled_off = true;
                armed = false;
            } else {
                armed = true;
            }
        }
        if cast_now || !features.sprint || !may_sprint {
            armed = false;
        }
        if benilla_app::live::var(SPRINT_ARMED, false) != armed {
            benilla_app::live::set_var(SPRINT_ARMED, armed);
        }
        armed
    };
    if !souls.sprinting
        && features.sprint
        && may_sprint
        && sprint_wanted
        && moving
        && has_stamina
        && !cast_now
    {
        info!("souls: sprint");
        souls.sprinting = true;
        souls.dodge_sprinted = sprint_hold;
    }
    let still_wanted = if sprint_hold {
        dodge_held
    } else {
        !toggled_off
    };
    if souls.sprinting
        && (!still_wanted || !moving_now || !features.sprint || !may_sprint || cast_now)
    {
        info!(
            "souls: sprint ends (wanted {still_wanted}, moving {moving_now}, on {})",
            features.sprint
        );
        souls.sprinting = false;
        souls.sprint_ended_at = Some(t);
        souls.sprint_owed = 0.0;
    }
    // The mount runs on its own legs: its sprint costs nothing.
    if souls.sprinting && !mounted {
        if let Some(engine) = playback.engine.as_mut() {
            let stealth = if souls.crouched {
                STEALTH_SPRINT_DRAIN_FACTOR
            } else {
                1.0
            };
            souls.sprint_owed += SPRINT_DRAIN_POINTS_PER_SECOND * stealth * scale as f32 * dt;
            let whole = souls.sprint_owed.floor();
            if whole >= 1.0 {
                souls.sprint_owed -= whole;
                let left = engine.stamina().saturating_sub(whole as u32);
                engine.set_stamina(left, now);
                if left == 0 {
                    info!("souls: sprint ends, out of stamina");
                    souls.sprinting = false;
                    benilla_app::live::set_var(SPRINT_ARMED, false);
                }
            }
        }
    }
    // With the sprint on its own toggle the dodge key has no hold to wait for: it rolls on the
    // press.
    let dodge_press = if mounted {
        // Nobody rolls in the saddle: the key is the mount's jump.
        false
    } else if features.sprint && sprint_hold {
        dodge_released && souls.dodge_down_at.is_some() && !souls.dodge_sprinted
    } else {
        input.just_pressed(binds.dodge)
    };
    if dodge_released || !dodge_held {
        souls.dodge_down_at = None;
    }

    // Thrown from the saddle, or into it, in the middle of a swing: it ends there. A swing of the
    // one has no pose and no reach in the other.
    let mut running = kit_now.and_then(|kit| running_action(kit, &playback));
    let out_of_place = running.is_some_and(|(_, action, _)| {
        let on_foot = !action.hits.is_empty() || action.kind == ActionKind::Dodge;
        match super::riding::side(&action.name) {
            Some(_) => !riding,
            None => mounted && on_foot,
        }
    });
    if out_of_place {
        if let Some(engine) = playback.engine.as_mut() {
            if let Err(error) = engine.release(now) {
                warn!("souls: the swing could not end with the ride: {error}");
            }
        }
        running = None;
        souls.charge = None;
    }
    // The late-recovery dodge cancel (owner, 2026-12-06). A shot's recovery has a window after
    // the arrow's release (`ranged::dodge_gate`), and a swing's recovery one after its last
    // hit when `dodge_cancel_melee` sets it ([`melee_cancel_open`]; unset, the kit's own
    // cancel frame stands and the engine holds the press as before). A dodge pressed before
    // the window waits for it; in it, the dodge ends the rest of the recovery and rolls.
    // A cast's row has the same two halves ([`super::cast_action::dodge_gate`]): a roll cancels
    // the cast until the spell leaves, then waits for the next-cast frame.
    let gate = super::cast_action::dodge_gate(t)
        .or_else(|| super::ranged::dodge_gate(t))
        .or_else(|| {
            let (_, action, frame) = running.as_ref()?;
            melee_cancel_open(
                action,
                *frame,
                config.live_number("dodge_cancel_melee", -1.0),
            )
        });
    let (dodge_press, late_cancel, wish) = late_dodge(
        gate,
        dodge_press,
        benilla_app::live::var(DODGE_WISH, None::<f32>),
        t,
    );
    if benilla_app::live::var(DODGE_WISH, None::<f32>) != wish {
        benilla_app::live::set_var(DODGE_WISH, wish);
    }

    // The charge release: released inside the charge window, the charged heavy is swapped for
    // its uncharged swing (its cost refunded, the uncharged one's spent).
    if let Some(mut hold) = souls.charge {
        if !input.down(binds.heavy) {
            hold.released = true;
        }
        let engine = playback.engine.as_ref();
        match (hold.instance, running) {
            (None, Some((instance, _, _))) if instance.id == hold.id => {
                hold.instance = Some(instance);
            }
            // Neither running nor held any more: refused or dropped.
            (None, _) if engine.and_then(|engine| engine.buffered()) != Some(hold.id) => {
                souls.charge = None;
            }
            _ => {}
        }
        souls.charge = souls.charge.map(|_| hold);
        if let (Some(instance), Some(kit)) = (hold.instance, kit_now) {
            match running {
                Some((now_running, action, frame)) if now_running == instance => {
                    let window = action.charge.filter(|_| features.charge);
                    match window {
                        Some(window) if hold.released && in_window(frame, window) => {
                            souls.charge = None;
                            if let Some(swing) = uncharged(kit, instance.id) {
                                release_charge(
                                    &mut playback,
                                    instance.id,
                                    swing,
                                    super::riding::side(&action.name).is_some(),
                                    entity,
                                    &profiles,
                                    &mut play_seq,
                                    &mut actions,
                                );
                            }
                        }
                        Some((_, to)) if frame < to => {}
                        // Past the window (or no window): the charged swing plays out.
                        _ => souls.charge = None,
                    }
                }
                _ => souls.charge = None,
            }
        }
    }

    // The crouch: its key toggles it; an accepted action stands back up, but a swing only when
    // its hit lands (below, and `targets::resolve_hits`). With `stealth_moves` a sprint and a
    // roll keep it (the penalty is the sprint's drain and the server's noise), without them
    // they stand up too.
    let stands = !features.stealth_moves && (dodge_press || souls.sprinting);
    if !features.crouch || stands || mounted {
        souls.crouched = false;
    } else if input.just_pressed(binds.crouch) {
        souls.crouched = !souls.crouched;
        info!(
            "souls: {}",
            if souls.crouched { "crouched" } else { "stood" }
        );
    }

    let airborne = player.airborne();
    let landed = souls.was_airborne && !airborne;
    souls.was_airborne = airborne;
    let jumping = features.jump_attacks && airborne && !mounted && !souls.ranged;
    // Keep one press per jump. A landing row is pending; an air row records that the engine
    // already accepted the press, even if the action finishes before touchdown.
    let landing = if jumping {
        None
    } else {
        souls
            .air_attack
            .take()
            .filter(|row| features.jump_attacks && landed && row.ends_with("Land"))
    };

    // The presses.
    let active = playback.engine.as_ref().and_then(|engine| engine.active());
    let counter = t < souls.counter_until;
    let run_attack = souls.sprinting
        || souls
            .sprint_ended_at
            .is_some_and(|at| t - at < RUN_ATTACK_GRACE_SECONDS);
    let mut heavy_pressed = None;
    // The weapon skill pressed this frame and the hand it is swung with.
    let mut skill_pressed = None;
    // The weapon skill's follow-up pressed this frame (`Skill<art>Follow`): the skill's id.
    let mut follow_pressed = None;
    let mut air_row = None;
    let (units, relations, mut link) = critical;
    // The Ash of War in flight goes on to its next clip by itself: let go early, its quick version;
    // asked for, the next cut; at the end of a leap, its landing ([`ash_next`]).
    let went_on = !dodge_press
        && !mounted
        && link.reporting()
        && ash_goes_on(
            &mut playback,
            kit_now,
            running.map(|(instance, _, frame)| (instance.id, frame)),
            &input,
            config.live_key("skill", super::config::SKILL_KEY),
            t,
            &mut link,
            entity,
            &profiles,
            &mut play_seq,
            &mut actions,
        );
    let mut crit = None;
    // The ranged stance shoots on light ([`super::ranged`]); only the dodge stays a press.
    let melee = !souls.ranged;
    let mut rolled = false;
    // A stance Ash held ([`super::skill::StanceHold`]): its step this frame. Over once anything
    // else plays; a roll is still a roll (the stance ends the next frame).
    let mut stance_cut = false;
    let stance_now = super::skill::stance().and_then(|mut stance| {
        let running = active.map(|id| id.0);
        if !stance.seen && running.is_some_and(|id| id == stance.enter || id == stance.hold) {
            stance.seen = true;
            super::skill::set_stance(Some(stance));
        }
        let skill_key = config.live_key("skill", super::config::SKILL_KEY);
        // A light press strikes too, as a release would.
        let held = input.raw_down(skill_key) && !input.just_pressed(binds.light);
        let heavy = features.heavy && input.just_pressed(binds.heavy);
        match super::skill::stance_step(stance, running, held, heavy) {
            super::skill::StanceStep::End => {
                super::skill::set_stance(None);
                None
            }
            _ if dodge_press || mounted || jumping => None,
            step => Some((stance, step)),
        }
    });
    // A cast reads the heavy held: let go it is a tap ([`super::catalyst::HEAVY_HELD`]).
    benilla_app::live::set_var(
        super::catalyst::HEAVY_HELD,
        features.heavy && input.held(binds.heavy),
    );
    if running.is_some_and(|(_, action, _)| action.kind == ActionKind::Dodge) {
        super::bow_art::dodging(t);
    }
    // A catalyst in hand and a spell in the selected slot: the heavy casts it
    // ([`super::catalyst`]), and no kit heavy starts in its place. In a swing, a roll or the last
    // cast, wherever that is, the press is kept until the body may begin it.
    let casts = features.heavy
        && (!mounted || riding)
        && !jumping
        && !dodge_press
        && super::catalyst::wants_cast();
    let cast_press = casts && input.just_pressed(binds.heavy);
    let cast_begins = {
        let cast = super::cast_action::current();
        let body_free = running.is_none_or(|(_, action, frame)| {
            super::cast_action::is_cast_row(&action.name)
                || action.cancel.heavy.is_some_and(|from| frame >= from)
        });
        let free = body_free && cast.free(t) && !super::catalyst::casting();
        let wished = benilla_app::live::var(CAST_WISH, None::<f32>).filter(|_| casts);
        let (begins, wish) = kept_cast(cast_press, free, wished, t);
        if benilla_app::live::var(CAST_WISH, None::<f32>) != wish {
            benilla_app::live::set_var(CAST_WISH, wish);
        }
        let cost = super::cast_action::CAST_POINTS.saturating_mul(scale);
        let poor = playback
            .engine
            .as_ref()
            .is_some_and(|engine| engine.stamina() < cost);
        if begins && poor {
            souls.refused_until = t + REFUSAL_FLASH_SECONDS;
        }
        begins && !poor
    };
    let request = if went_on || (mounted && !riding) {
        None
    } else if riding {
        // From the saddle: the casts as on foot, the light swings down the right side, the heavy
        // down the left (`[live]` `ride_heavy_right` the right), the guard bind or the left hand's
        // a light down the left. The stance, the bow's own, shoots ([`super::ranged`]).
        let heavy = features.heavy && input.just_pressed(binds.heavy);
        let left =
            input.just_pressed(binds.guard) || (input.just_pressed(binds.left) && !left_on_sprint);
        let press = if input.just_pressed(binds.light) {
            Some(super::riding::Press::Light)
        } else if heavy {
            Some(super::riding::Press::Heavy {
                right: config.live_flag("ride_heavy_right", false),
            })
        } else {
            left.then_some(super::riding::Press::Left)
        };
        if cast_press || cast_begins {
            benilla_app::live::set_var(super::catalyst::PRESS, cast_begins);
            None
        } else if super::catalyst::casting() || !melee {
            None
        } else if let (Some(press), Some(kit)) = (press, kit_now) {
            let chosen = super::riding::swing(kit, active, press);
            if chosen.is_none() {
                info!("souls: the kit has no horseback swings");
            }
            let chosen = chosen.map(|id| {
                if features.charge {
                    id
                } else {
                    uncharged(kit, id).unwrap_or(id)
                }
            });
            if matches!(press, super::riding::Press::Heavy { .. }) {
                heavy_pressed = chosen;
            }
            chosen
        } else {
            None
        }
    } else if let Some(row) = landing {
        kit_now.and_then(|kit| kit_row(kit, row))
    } else if jumping {
        if souls.air_attack.is_none() {
            souls.air_attack = if input.just_pressed(binds.light) {
                Some("JumpLightLand")
            } else if features.heavy && input.just_pressed(binds.heavy) {
                Some("JumpHeavyLand")
            } else if left_press {
                Some("PairedJumpLand")
            } else {
                None
            };
            air_row = souls.air_attack.and_then(|row| row.strip_suffix("Land"));
        }
        air_row
            .and_then(|name| kit_now?.action_named(name))
            .map(|row| row.id)
    } else if dodge_press && overloaded {
        // Overloaded: no roll. The bar flashes as for a press short of stamina.
        souls.refused_until = t + REFUSAL_FLASH_SECONDS;
        None
    } else if let Some((stance, step)) = stance_now {
        // A stance Ash held: loop its hold, or strike out of it (cutting the stance clip short).
        match step {
            super::skill::StanceStep::Loop(hold) => Some(ActionId(hold)),
            super::skill::StanceStep::Strike { action, heavy } => {
                super::skill::set_stance(None);
                let hand = if stance.off_hand {
                    super::server::Hand::Off
                } else {
                    super::server::Hand::Main
                };
                benilla_app::weapon_skills::held_skill(stance.off_hand)
                    .filter(|info| info.id == stance.skill_id)
                    .map(|info| {
                        stance_cut = true;
                        skill_pressed = Some((info, hand, Some(heavy)));
                        ActionId(action)
                    })
            }
            super::skill::StanceStep::Wait | super::skill::StanceStep::End => None,
        }
    } else if dodge_press {
        rolled = true;
        // A roll ends the player's own cast ([`super::catalyst`]). On an empty bar there is none.
        if has_stamina {
            benilla_app::live::set_var(super::catalyst::ROLLED, true);
        }
        match kit_now {
            // Under a lock or the ranged aim the drive turns the body to the held direction
            // (`drive::ROLL_YAW`), so any held key is the front roll, in any of eight
            // directions, and none is the backstep. Before, the four side rolls kept the body on
            // the target and a diagonal collapsed to one of them.
            Some(kit) => {
                let steered = locked
                    || (souls.ranged && benilla_app::live::var(super::ranged::AIMING, false));
                let held = if steered && flags != 0 {
                    move_flags::FORWARD
                } else {
                    flags
                };
                resolve_dodge(kit, held, Some(roll_load(link.load)))
            }
            None => Some(stock_press(Press::Dodge)),
        }
    } else if cast_press || cast_begins {
        // Sent even on a cooldown: the server says so.
        benilla_app::live::set_var(super::catalyst::PRESS, cast_begins);
        None
    } else if super::catalyst::casting() {
        // No swing during the player's own cast or channel: only a roll ends it.
        None
    } else if !melee {
        None
    } else if input.just_pressed(binds.light) {
        crit = kit_now
            .filter(|_| idle && link.reporting())
            .and_then(|kit| {
                let broken = link.broken.and_then(|opening| {
                    super::targets::broken_opening(&units, &relations, player.pos, t, opening)
                });
                let (guid, back) = if let Some(guid) = broken {
                    (guid, false)
                } else {
                    (
                        super::targets::backstab_opening(&units, &relations, player.pos)?,
                        true,
                    )
                };
                let action = kit
                    .action_named("Critical")
                    .or_else(|| kit.action_named("Heavy1"))?;
                Some((guid, back, action.id))
            });
        if let Some((_, _, id)) = crit {
            Some(id)
        } else {
            match kit_now {
                Some(kit) if souls.crouched => kit_row(kit, "CrouchAttack")
                    .or_else(|| light_action(kit, active, false, &features)),
                Some(kit) => light_action(kit, active, run_attack, &features),
                None => Some(stock_press(Press::Light)),
            }
        }
    } else if features.heavy && input.just_pressed(binds.heavy) {
        let id = kit_now.and_then(|kit| heavy_action(kit, active, run_attack, counter, &features));
        heavy_pressed = id;
        id
    } else if left_press {
        kit_now.and_then(|kit_now| left_action(kit_now, active, kit.power_stance()))
    } else if features.parry && input.just_pressed(binds.parry) {
        kit_now.and_then(|kit| kit_row(kit, "Parry"))
    } else if let Some((skill_id, next)) = (!idle && link.reporting())
        .then(|| {
            let held = input.raw_down(config.live_key("skill", super::config::SKILL_KEY));
            kit_now
                .zip(active)
                .and_then(|(kit, running)| skill_loop(kit, running, held))
        })
        .flatten()
    {
        // A looping Ash: held, it queues its hold loop again; released in the loop, its finisher.
        // Each piece is the skill's follow-up (`SKILL_FOLLOW`), queued once the engine takes it.
        follow_pressed = Some(skill_id);
        Some(next)
    } else if let Some((skill_id, follow)) = (!idle
        && link.reporting()
        && input.key_just_pressed(config.live_key("skill", super::config::SKILL_KEY)))
    .then(|| {
        kit_now
            .zip(active)
            .and_then(|(kit, running)| skill_follow(kit, running))
    })
    .flatten()
    {
        // The skill key again while the skill's Ash plays: its follow-up, buffered into the
        // chain like a light press (the engine keeps the kit's own input window).
        follow_pressed = Some(skill_id);
        Some(follow)
    } else if let Some(instead) = input
        .key_just_pressed(config.live_key("skill", super::config::SKILL_KEY))
        .then(|| {
            let own = benilla_app::weapon_skills::held_skill(kit.off_in_both_hands());
            super::bow_art::stand_in(souls.ranged, own.is_some())
        })
        .flatten()
    {
        // A drawn bow's Art is [`super::ranged`]'s; a catalyst without a skill lays the sigil.
        let cast = super::cast_action::current();
        let body_free = running
            .is_none_or(|(_, action, _)| super::cast_action::is_cast_row(&action.name))
            && cast.free(t)
            && !super::catalyst::casting();
        if instead == super::bow_art::SIGIL && link.reporting() && body_free {
            super::catalyst::ask_sigil();
        }
        None
    } else if idle
        && link.reporting()
        && input.key_just_pressed(config.live_key("skill", super::config::SKILL_KEY))
    {
        // The weapon skill (`[live]` `skill`): the held weapon's, the left-hand one's while that
        // is held in both hands. Refused on its cooldown, it flashes the chip and does nothing
        // else. Mana is the server's call (a charm can cut the cost): it answers NO mana.
        let hand_off = kit.off_in_both_hands();
        benilla_app::weapon_skills::held_skill(hand_off).and_then(|info| {
            let cooldown = super::skill::cooldown_end(info.id);
            if let Err(why) = super::skill::skill_ready(t, cooldown) {
                debug!("souls: skill {} refused ({why:?})", info.name);
                super::skill::refuse(t);
                return None;
            }
            let row = kit_now.and_then(|kit| {
                let row = skill_row(kit, &info.clip, info.pose)?;
                Some(step_row(kit, row, flags, locked))
            })?;
            let hand = if hand_off {
                super::server::Hand::Off
            } else {
                super::server::Hand::Main
            };
            // A stance Ash (`Skill<art>Enter` and `Skill<art>Hold` in the kit) only takes the
            // stance; its strike out of it is the skill ([`super::skill::stance_step`]).
            if let Some(stance) = kit_now.and_then(|kit| stance_of(kit, row, info.id, hand_off)) {
                super::skill::set_stance(Some(stance));
                return Some(ActionId(stance.enter));
            }
            skill_pressed = Some((info, hand, None));
            Some(row)
        })
    } else {
        None
    };
    if let Some(action) = request {
        // A dodge in a recovery's late cancel window ends what is left of the running action
        // first, so the roll starts now. Not with an empty bar: the roll would be refused and
        // the recovery would have been skipped for nothing.
        // A strike out of a stance cuts the stance clip short, so it starts now.
        if stance_cut {
            if let Some(engine) = playback.engine.as_mut() {
                if let Err(error) = engine.release(now) {
                    warn!("souls: the stance strike could not end the stance: {error}");
                }
            }
        }
        if rolled && late_cancel {
            if let Some(engine) = playback
                .engine
                .as_mut()
                .filter(|engine| engine.stamina() > 0)
            {
                if let Err(error) = engine.release(now) {
                    warn!("souls: the late dodge cancel could not end the action: {error}");
                }
            }
        }
        let events = submit_and_play(
            &mut playback,
            action,
            entity,
            &profiles,
            &mut play_seq,
            &mut actions,
        );
        if let Some((guid, back, _)) = crit.filter(|_| {
            events
                .iter()
                .any(|e| matches!(e, EngineEvent::Started { id, .. } if *id == action))
        }) {
            if let Some((instance, ..)) = kit_now.and_then(|kit| running_action(kit, &playback)) {
                souls.critical = Some(instance);
                if !back {
                    link.broken = None;
                }
                link.critical(guid, back);
            }
        }
        let refused = events.iter().any(|event| {
            matches!(
                event,
                EngineEvent::Refused {
                    reason: ActionRefusal::InsufficientStamina,
                    ..
                }
            )
        });
        if refused {
            souls.refused_until = t + REFUSAL_FLASH_SECONDS;
        }
        let accepted = events.iter().any(|event| {
            matches!(
                event,
                EngineEvent::Started { id, .. } | EngineEvent::Buffered { id, .. } if *id == action
            )
        });
        if accepted {
            if let Some(name) = air_row {
                souls.air_attack = Some(name);
            }
            if let Some(name) = kit_now
                .and_then(|kit| kit.action(action))
                .map(|row| row.name.as_str())
                .filter(|name| name.starts_with("Run") || name.starts_with("Jump"))
            {
                info!("souls: {name}");
            }
            // The mount runs on under a swing.
            if !riding {
                souls.sprinting = false;
                souls.sprint_ended_at = None;
            }
            // A roll keeps the crouch with `stealth_moves`, for a little more stamina. A swing
            // keeps it too (owner, 2026-12-06: hiding lasts through the wind-up and the swing,
            // and a swing that strikes nothing or is cut short leaves it): standing up here
            // told the server to end the hiding before the blow, so no swing was ever a sneak
            // attack. The hit that lands stands the body up (`targets::resolve_hits`). Every
            // other action stands up. The `crouch_swings` `[live]` switch off, a swing does
            // too, as before.
            let swing = !rolled
                && config.live_flag("crouch_swings", true)
                && kit_now
                    .and_then(|kit| kit.action(action))
                    .is_none_or(|row| {
                        matches!(row.kind, ActionKind::MeleeLight | ActionKind::MeleeHeavy)
                    });
            if rolled && features.stealth_moves && souls.crouched {
                if let Some(engine) = playback.engine.as_mut() {
                    let extra = STEALTH_ROLL_EXTRA_POINTS.saturating_mul(scale);
                    let left = engine.stamina().saturating_sub(extra);
                    engine.set_stamina(left, now);
                }
            } else if !swing {
                souls.crouched = false;
            }
            if counter && heavy_pressed.is_some() {
                souls.counter_until = 0.0;
            }
            // The weapon skill goes to the server, and its cooldown is guessed from the catalog
            // until the server's `SKILL OK` sets its own. A pose-only skill plays and reports no
            // hit.
            // A follow-up gives the skill in flight a new set of striking windows.
            if let Some(skill_id) = follow_pressed.take() {
                let hits = kit_now
                    .and_then(|kit| kit.action(action))
                    .map_or(1, |row| row.hits.len() as u32)
                    .clamp(1, super::skill::MAX_HITS);
                info!("souls: skill {skill_id} follow-up ({hits} hits)");
                link.report_skill_follow(skill_id, hits);
                super::skill::follow(skill_id, action.0, hits);
            }
            if let Some((info, hand, strike)) = skill_pressed.take() {
                info!("souls: skill {} ({})", info.name, info.id);
                // Every striking window of its clip lands a share of the skill (the server
                // splits the skill's motion value over the windows it is told of).
                let hits = kit_now
                    .and_then(|kit| kit.action(action))
                    .map_or(1, |row| row.hits.len() as u32)
                    .clamp(1, super::skill::MAX_HITS);
                match strike {
                    Some(heavy) => link.report_stance_strike(info.id, hand, hits, heavy),
                    None => link.report_skill_start(info.id, hand, hits),
                }
                let total = info.cd_ms as f32 / 1000.0;
                super::skill::set_cooldown(info.id, t + total, total);
                // Its instance is latched the first frame it runs (`skill::track`).
                super::skill::set_active(Some(super::skill::ActiveSkill {
                    skill_id: info.id,
                    action_id: action.0,
                    instance_started: None,
                    started_at: t,
                    reported: info.pose,
                    hits,
                    hits_left: hits,
                    ..Default::default()
                }));
            }
        }
        let charges = kit_now
            .and_then(|kit| kit.action(action))
            .is_some_and(|row| row.charge.is_some());
        if accepted && features.charge && heavy_pressed == Some(action) && charges {
            souls.charge = Some(ChargeHold {
                id: action,
                instance: None,
                released: false,
            });
        }
    }

    // What shields the prediction from the next landed hit.
    let (dodged, parried) = shields(
        features.iframes,
        features.parry,
        dodge_active(&playback, &profiles),
        kit_now
            .and_then(|kit| running_action(kit, &playback))
            .map(|(_, action, frame)| (action, frame)),
    );
    let defense = Defense {
        iframes: dodged || parried,
        guarding: souls.guarding,
        poised: features.poise,
    };
    if playback.defense != defense {
        playback.defense = defense;
    }
}

/// Whether the running action is a heavy before its last hit ends: its windup and swing carry
/// hyperarmor.
fn hyperarmor(kit: &Kit, playback: &CombatPlaybackState) -> bool {
    running_action(kit, playback).is_some_and(|(_, action, frame)| {
        action.kind == ActionKind::MeleeHeavy
            && action.hits.last().is_some_and(|hit| frame < hit.to)
    })
}

/// A broken poise staggers: the running action is interrupted where the engine lets it be (an
/// attack until its first hit, a dodge throughout); past that the action plays out.
fn stagger(
    playback: &mut CombatPlaybackState,
    entity: Entity,
    profiles: &CombatProfiles,
    play_seq: &mut PlaySeq,
    actions: &mut MessageWriter<ActionAnim>,
) {
    let now = playback.ticks_at();
    let Some(engine) = playback.engine.as_mut() else {
        return;
    };
    if engine.active().is_none() {
        return;
    }
    match engine.interrupt(now) {
        Ok(events) => play_starts(&events, entity, profiles, play_seq, actions),
        Err(error) => debug!("souls: poise break did not interrupt: {error}"),
    }
}

/// Swap the running charged heavy `charged` for `swing`: interrupt it (an attack yields until its
/// first hit, and the charge window is before it), refund its cost, and submit the swing. A rider's
/// weapon is `dragged` through the charge and strikes as it goes, so that one is let go of at any
/// time.
fn release_charge(
    playback: &mut CombatPlaybackState,
    charged: ActionId,
    swing: ActionId,
    dragged: bool,
    entity: Entity,
    profiles: &CombatProfiles,
    play_seq: &mut PlaySeq,
    actions: &mut MessageWriter<ActionAnim>,
) {
    let now = playback.ticks_at();
    let Some(engine) = playback.engine.as_mut() else {
        return;
    };
    let ended = if dragged {
        engine.release(now)
    } else {
        engine.interrupt(now)
    };
    match ended {
        Ok(_) if engine.active().is_none() => {
            let refund = engine
                .table()
                .get(charged)
                .map_or(0, |spec| spec.stamina_cost);
            let bar = engine.stamina().saturating_add(refund);
            engine.set_stamina(bar, now);
        }
        Ok(_) => return,
        Err(error) => {
            warn!("souls: charge release failed: {error}");
            return;
        }
    }
    submit_and_play(playback, swing, entity, profiles, play_seq, actions);
}

/// Take the Ash of War in flight on to its next clip when it is time ([`ash_next`]), and tell the
/// server. The clip it was in ends here: a quick version gives its cost back first. Whether it
/// did.
#[allow(clippy::too_many_arguments)]
fn ash_goes_on(
    playback: &mut CombatPlaybackState,
    kit: Option<&Kit>,
    running: Option<(ActionId, Milli)>,
    input: &KeyRead<'_>,
    key: SoulsKey,
    t: f32,
    link: &mut super::server::SoulsLink,
    entity: Entity,
    profiles: &CombatProfiles,
    play_seq: &mut PlaySeq,
    actions: &mut MessageWriter<ActionAnim>,
) -> bool {
    let Some((kit, (id, frame))) = kit.zip(running) else {
        super::skill::clear_wish();
        return false;
    };
    let Some(skill) = super::skill::may_go_on(id.0) else {
        return false;
    };
    // The server refused the press (it cleared the cooldown), or the skill is unknown: no more.
    let info = benilla_app::weapon_skills::skill(skill.skill_id);
    let Some(info) = info.filter(|_| super::skill::cooldown_end(skill.skill_id).is_some()) else {
        return false;
    };
    let wished = super::skill::wished(input.key_just_pressed(key), t);
    let Some((piece, next)) = ash_next(kit, id, frame, input.raw_down(key), wished) else {
        return false;
    };
    let Some(row) = kit.action(next) else {
        return false;
    };
    let now = playback.ticks_at();
    let Some(engine) = playback.engine.as_mut() else {
        return false;
    };
    if let Err(error) = engine.release(now) {
        warn!("souls: the Ash of War could not go on: {error}");
        return false;
    }
    if piece != AshPiece::Follow {
        let refund = engine.table().get(id).map_or(0, |spec| spec.stamina_cost);
        let bar = engine.stamina().saturating_add(refund);
        engine.set_stamina(bar, now);
    }
    super::skill::clear_wish();
    let started = submit_and_play(playback, next, entity, profiles, play_seq, actions)
        .iter()
        .any(|event| matches!(event, EngineEvent::Started { id, .. } if *id == next));
    if !started {
        super::skill::spend(skill.skill_id);
        return true;
    }
    let hits = (row.hits.len() as u32).clamp(1, super::skill::MAX_HITS);
    info!("souls: skill {} goes on to {}", skill.skill_id, row.name);
    // The server lands a leap's blow from the press: its landing is nothing new to it.
    let told = !(info.pose && piece == AshPiece::End);
    if told {
        link.report_skill_piece(skill.skill_id, hits, piece.word());
    }
    super::skill::went_on(skill.skill_id, next.0, hits, info.pose, told);
    true
}

/// The whole points to add (positive) or take back (negative) for `rose` points regenerated
/// this frame at `regen` times normal (Vigor times the equip load tier), carrying the fraction
/// in `owed` to the next frame.
fn regen_adjust(owed: &mut f32, rose: u32, regen: f32) -> i64 {
    if rose == 0 || (regen - 1.0).abs() < f32::EPSILON {
        return 0;
    }
    *owed += rose as f32 * (regen - 1.0);
    let whole = owed.trunc();
    *owed -= whole;
    whole as i64
}

#[cfg(test)]
mod tests {
    use super::*;
    use benilla_combat_core::{KitAction, KitCancels, Milli};

    /// The light tier's regen tops the bar up by half of what it regenerated, the heavy tier's
    /// holds a fifth back, and the fractions carry over rather than being lost.
    #[test]
    fn regen_is_topped_up_or_held_back_by_the_load() {
        let mut owed = 0.0;
        assert_eq!(regen_adjust(&mut owed, 10, 1.5), 5);
        // Exact in binary; the heavy tier's 0.8 is checked below for nothing lost.
        assert_eq!(regen_adjust(&mut owed, 8, 0.75), -2);
        assert_eq!(
            regen_adjust(&mut owed, 10, 1.0),
            0,
            "medium changes nothing"
        );
        assert_eq!(regen_adjust(&mut owed, 0, 1.5), 0, "nothing regenerated");
        let mut owed = 0.0;
        let held: i64 = (0..10).map(|_| regen_adjust(&mut owed, 1, 0.8)).sum();
        // Ten frames of one point each hold back two tenths each: two points in all, as wholes
        // taken plus the fraction still owed, none of it lost to rounding.
        assert!((held as f32 + owed + 2.0).abs() < 0.001, "{held} {owed}");
        assert!(held <= -1);
        // Vigor 150 % on the light tier: 2.25 times normal.
        let mut owed = 0.0;
        assert_eq!(regen_adjust(&mut owed, 4, 1.5 * 1.5), 5);
    }

    fn action(id: u32, name: &str, kind: ActionKind, next_heavy: Option<u32>) -> KitAction {
        KitAction {
            id: ActionId(id),
            name: name.into(),
            source: String::new(),
            kind,
            total: Milli(30_000),
            input_from: None,
            dodge_input_from: None,
            cancel: KitCancels::default(),
            iframes: None,
            airborne: false,
            stamina: Milli::ZERO,
            hits: Vec::new(),
            charge: name
                .ends_with("Charge")
                .then_some((Milli(5_000), Milli(24_000))),
            no_turn: Vec::new(),
            turn: Vec::new(),
            motion: Vec::new(),
            next_light: None,
            next_heavy: next_heavy.map(ActionId),
        }
    }

    fn kit() -> Kit {
        Kit {
            label: "test".into(),
            frame_rate_hz: 30,
            stamina_max: None,
            stance: None,
            actions: vec![
                action(110, "RunLight", ActionKind::MeleeLight, None),
                action(111, "RunHeavy", ActionKind::MeleeHeavy, None),
                action(115, "Heavy1Charge", ActionKind::MeleeHeavy, Some(117)),
                action(116, "Heavy1", ActionKind::MeleeHeavy, Some(117)),
                action(117, "Heavy2Charge", ActionKind::MeleeHeavy, None),
                action(118, "Heavy2", ActionKind::MeleeHeavy, None),
                action(119, "GuardCounter", ActionKind::MeleeHeavy, None),
            ],
        }
    }

    /// A rider's light chain goes round its side; a weapon without one (the fists) swings its quick
    /// heavy, and a kit without horseback rows swings nothing.
    #[test]
    fn a_rider_swings_what_the_kit_has() {
        use crate::riding::{swing, Press};
        let mut kit = kit();
        let heavy = Press::Heavy { right: false };
        for press in [Press::Light, Press::Left, heavy] {
            assert_eq!(swing(&kit, None, press), None);
        }
        for (id, name) in [
            (201, "RideHeavyCharge"),
            (202, "RideHeavy"),
            (203, "RideLeftHeavyCharge"),
            (204, "RideLeftHeavy"),
        ] {
            kit.actions
                .push(action(id, name, ActionKind::MeleeHeavy, None));
        }
        assert_eq!(swing(&kit, None, Press::Light), Some(ActionId(202)));
        assert_eq!(swing(&kit, None, Press::Left), Some(ActionId(204)));
        assert_eq!(swing(&kit, None, heavy), Some(ActionId(203)));
        let mut first = action(205, "RideLight1", ActionKind::MeleeLight, None);
        first.next_light = Some(ActionId(206));
        kit.actions.push(first);
        kit.actions
            .push(action(206, "RideLight2", ActionKind::MeleeLight, None));
        assert_eq!(swing(&kit, None, Press::Light), Some(ActionId(205)));
        let on = Some(ActionId(205));
        assert_eq!(swing(&kit, on, Press::Light), Some(ActionId(206)));
        assert_eq!(swing(&kit, on, Press::Left), Some(ActionId(204)));
    }

    /// A skill plays the first of its listed clips the kit has: the Ash of War when the kit was
    /// built with it, the borrowed clip otherwise, and `Heavy1` when the kit has neither. An
    /// attack skill skips a hitless clip (a pose, a step); a pose skill takes it.
    #[test]
    fn a_skill_plays_the_first_listed_clip_the_kit_has() {
        // The rows an attack skill may take have a hit.
        let struck = |mut row: KitAction| {
            row.hits.push(benilla_combat_core::KitHit {
                from: Milli(1_000),
                to: Milli(2_000),
                motion_value: Milli(1_000),
                guard_damage: Milli::ZERO,
                stamina: Milli::ZERO,
                hit_stop: Milli::ZERO,
                radius: Milli::ZERO,
                blade: Vec::new(),
            });
            row
        };
        let mut base = kit();
        base.actions = base.actions.into_iter().map(struck).collect();
        let mut with_art = base.clone();
        with_art.actions.push(struck(action(
            130,
            "Skill100",
            ActionKind::MeleeHeavy,
            None,
        )));
        assert_eq!(
            skill_row(&with_art, "Skill100,RunHeavy", false),
            Some(ActionId(130))
        );
        assert_eq!(
            skill_row(&base, "Skill100,RunHeavy", false),
            Some(ActionId(111))
        );
        assert_eq!(skill_row(&base, "RunHeavy", false), Some(ActionId(111)));
        assert_eq!(
            skill_row(&base, " Skill100 , ,GuardCounter", false),
            Some(ActionId(119))
        );
        assert_eq!(
            skill_row(&base, "Skill100", false),
            Some(ActionId(116)),
            "Heavy1"
        );
        let mut hitless = base.clone();
        hitless.actions.extend([
            action(131, "Skill651", ActionKind::Guard, None),
            action(132, "Skill4130", ActionKind::Dodge, None),
        ]);
        assert_eq!(
            skill_row(&hitless, "Skill651,RunHeavy", true),
            Some(ActionId(131))
        );
        assert_eq!(
            skill_row(&hitless, "Skill651,RunHeavy", false),
            Some(ActionId(111))
        );
        assert_eq!(
            skill_row(&hitless, "Skill4130,RunHeavy", false),
            Some(ActionId(111)),
            "a hitless step is no attack"
        );
    }

    /// A step Ash picks its side from the held key under a lock, and steps forward otherwise or
    /// when the kit lacks that side.
    #[test]
    fn a_step_ash_picks_its_side_under_a_lock() {
        let mut steps = kit();
        steps.actions.extend([
            action(160, "Skill800", ActionKind::Dodge, None),
            action(161, "Skill800Back", ActionKind::Dodge, None),
            action(162, "Skill800Left", ActionKind::Dodge, None),
        ]);
        let row = ActionId(160);
        assert_eq!(
            step_row(&steps, row, move_flags::BACKWARD, true),
            ActionId(161)
        );
        assert_eq!(
            step_row(&steps, row, move_flags::STRAFE_LEFT, true),
            ActionId(162)
        );
        assert_eq!(
            step_row(&steps, row, move_flags::STRAFE_RIGHT, true),
            row,
            "no Right"
        );
        assert_eq!(
            step_row(&steps, row, move_flags::BACKWARD, false),
            row,
            "free"
        );
        assert_eq!(step_row(&steps, row, 0, true), row);
        assert_eq!(
            step_row(&kit(), ActionId(116), move_flags::BACKWARD, true),
            ActionId(116)
        );
    }

    /// A light press during an Ash starts the light chain; it never plays the Ash's follow-up
    /// through the Ash's `next_light`.
    #[test]
    fn a_light_press_during_an_ash_does_not_follow_it() {
        let mut ashes = kit();
        let mut ash = action(130, "Skill100", ActionKind::MeleeHeavy, None);
        ash.next_light = Some(ActionId(131));
        ashes.actions.extend([
            ash,
            action(131, "Skill100Follow", ActionKind::MeleeHeavy, None),
            action(100, "Light1", ActionKind::MeleeLight, None),
        ]);
        let features = SoulsFeatures::default();
        assert_ne!(
            light_action(&ashes, Some(ActionId(130)), false, &features),
            Some(ActionId(131))
        );
    }

    /// An Ash's follow-up is `Skill<art>Follow`, and only out of `Skill<art>` itself.
    #[test]
    fn an_ash_follows_up_into_its_own_follow_clip() {
        let mut ashes = kit();
        ashes.actions.extend([
            action(130, "Skill100", ActionKind::MeleeHeavy, None),
            action(131, "Skill100Follow", ActionKind::MeleeHeavy, None),
            action(132, "Skill117", ActionKind::MeleeHeavy, None),
        ]);
        for ash in &mut ashes.actions {
            ash.cancel.heavy = Some(Milli(20_000));
        }
        assert_eq!(follow_action(&ashes, ActionId(130)), Some(ActionId(131)));
        assert_eq!(
            follow_action(&ashes, ActionId(131)),
            None,
            "no follow of a follow"
        );
        assert_eq!(follow_action(&ashes, ActionId(132)), None, "no follow clip");
        assert_eq!(follow_action(&ashes, ActionId(116)), None, "not an Ash");
    }

    /// An Ash goes on by itself: let go early into its quick version, asked for into the next cut
    /// and round again, and at the end of a press nothing cuts short into its ending.
    #[test]
    fn an_ash_goes_on_to_its_next_clip() {
        let row = |id, name: &str, window: Option<(i32, i32)>, cancels: bool| {
            let mut row = action(id, name, ActionKind::Guard, None);
            row.charge = window.map(|(from, to)| (Milli(from), Milli(to)));
            row.cancel.heavy = cancels.then_some(Milli(20_000));
            row
        };
        let mut ashes = kit();
        ashes.actions.extend([
            row(200, "Skill218", None, true),
            row(201, "Skill218Release", Some((5_000, 10_000)), true),
            row(202, "Skill218Release2", Some((10_000, 15_000)), true),
            row(210, "Skill210", None, true),
            row(211, "Skill210Follow", Some((8_000, 12_000)), true),
            row(212, "Skill210Follow2", Some((8_000, 12_000)), true),
            row(213, "Skill210Follow3", Some((8_000, 12_000)), true),
            row(220, "Skill506", None, false),
            row(221, "Skill506Follow", None, true),
        ]);
        let next = |id, frame, held, wished| {
            ash_next(&ashes, ActionId(id), Milli(frame), held, wished)
                .map(|(piece, next)| (piece, next.0))
        };
        assert_eq!(next(200, 4_000, false, false), None, "not yet");
        assert_eq!(next(200, 6_000, false, false), Some((AshPiece::Tap, 201)));
        assert_eq!(next(200, 11_000, false, false), Some((AshPiece::Tap2, 202)));
        assert_eq!(next(200, 11_000, true, false), None, "held to the full");
        assert_eq!(next(200, 16_000, false, false), None, "past both");
        assert_eq!(next(210, 7_000, false, true), None, "asked for too soon");
        assert_eq!(next(210, 9_000, false, false), None, "not asked for");
        assert_eq!(next(210, 9_000, false, true), Some((AshPiece::Follow, 211)));
        assert_eq!(next(211, 9_000, false, true), Some((AshPiece::Follow, 212)));
        assert_eq!(next(212, 9_000, false, true), Some((AshPiece::Follow, 213)));
        assert_eq!(next(213, 9_000, false, true), Some((AshPiece::Follow, 212)));
        assert_eq!(next(220, 9_000, false, true), None, "still in the air");
        assert_eq!(next(220, 29_000, false, false), Some((AshPiece::End, 221)));
        assert_eq!(next(221, 29_000, false, false), None, "landed");
        assert_eq!(next(116, 29_000, false, true), None, "not an Ash");
    }

    /// A stance Ash needs both its Enter and Hold clips; its heavy strike is the Follow clip.
    #[test]
    fn a_stance_ash_has_enter_and_hold() {
        let mut ashes = kit();
        ashes.actions.extend([
            action(140, "Skill107", ActionKind::MeleeHeavy, None),
            action(141, "Skill107Enter", ActionKind::MeleeHeavy, None),
            action(142, "Skill107Hold", ActionKind::MeleeHeavy, None),
            action(143, "Skill107Follow", ActionKind::MeleeHeavy, None),
            action(150, "Skill108", ActionKind::MeleeHeavy, None),
            action(151, "Skill108Enter", ActionKind::MeleeHeavy, None),
        ]);
        let stance = stance_of(&ashes, ActionId(140), 6, true).unwrap();
        assert_eq!(
            (stance.enter, stance.hold, stance.light, stance.heavy),
            (141, 142, 140, 143)
        );
        assert!(stance.off_hand && !stance.seen && stance.skill_id == 6);
        assert_eq!(stance_of(&ashes, ActionId(150), 6, false), None, "no Hold");
        // A looped attack (hits in its Hold) is no stance.
        let mut looped = ashes.clone();
        let mut hold = action(171, "Skill110Hold", ActionKind::MeleeHeavy, None);
        hold.hits.push(benilla_combat_core::KitHit {
            from: Milli(1_000),
            to: Milli(2_000),
            motion_value: Milli(1_000),
            guard_damage: Milli::ZERO,
            stamina: Milli::ZERO,
            hit_stop: Milli::ZERO,
            radius: Milli::ZERO,
            blade: Vec::new(),
        });
        looped.actions.extend([
            action(170, "Skill110", ActionKind::MeleeHeavy, None),
            action(172, "Skill110Enter", ActionKind::Guard, None),
            hold,
        ]);
        assert_eq!(
            stance_of(&looped, ActionId(170), 6, false),
            None,
            "Wild Strikes"
        );
        assert_eq!(
            stance_of(&ashes, ActionId(116), 6, false),
            None,
            "not an Ash"
        );
    }

    /// A swing's tunable dodge cancel opens a share of the way through the recovery after its
    /// last hit; unset, or for anything that is no swing with a hit, the kit's own frame stands.
    #[test]
    fn a_swings_dodge_cancel_opens_in_its_recovery() {
        let hit = |from: i32, to: i32| benilla_combat_core::KitHit {
            from: Milli(from),
            to: Milli(to),
            motion_value: Milli(1_000),
            guard_damage: Milli::ZERO,
            stamina: Milli::ZERO,
            hit_stop: Milli::ZERO,
            radius: Milli::ZERO,
            blade: Vec::new(),
        };
        // Thirty frames, two hits, the last over at frame 14: sixteen frames of recovery.
        let mut swing = action(1, "Light1", ActionKind::MeleeLight, None);
        swing.hits = vec![hit(6_000, 9_000), hit(11_000, 14_000)];
        let open = |frame: i32, share: f32| melee_cancel_open(&swing, Milli(frame), share);
        assert_eq!(open(20_000, -1.0), None, "unset: the kit's own cancel");
        assert_eq!(open(13_000, 0.0), Some(false), "the last hit is still out");
        assert_eq!(
            open(14_000, 0.0),
            Some(true),
            "share 0: from the last hit's end"
        );
        assert_eq!(open(21_000, 0.5), Some(false));
        assert_eq!(open(22_000, 0.5), Some(true), "half the recovery in");
        assert_eq!(open(29_000, 1.0), Some(false));
        assert_eq!(open(30_000, 9.0), Some(true), "never past the action's end");
        let roll = action(2, "RollFront", ActionKind::Dodge, None);
        assert_eq!(melee_cancel_open(&roll, Milli(20_000), 0.5), None);
        let hitless = action(3, "Parry", ActionKind::MeleeLight, None);
        assert_eq!(melee_cancel_open(&hitless, Milli(20_000), 0.5), None);
    }

    /// The `Parry` shields only inside its window (the first 65 % of its `iframes` row): the late
    /// 35 % takes the hit, and with the parry feature off it shields nothing. A roll keeps its
    /// whole row.
    #[test]
    fn a_parry_shields_only_in_its_window() {
        let mut parry = action(3, "Parry", ActionKind::Dodge, None);
        parry.iframes = Some((Milli(2_000), Milli(12_000)));
        // The window is 2.0 .. 8.5.
        let at = |frame: i32, iframes: bool, on: bool| {
            shields(iframes, on, true, Some((&parry, Milli(frame))))
        };
        assert_eq!(
            at(5_000, true, true),
            (false, true),
            "in the window: parried"
        );
        assert_eq!(at(8_500, true, true), (false, false), "the late 35 %: hit");
        assert_eq!(at(11_000, true, true), (false, false), "still hit");
        assert_eq!(
            at(5_000, true, false),
            (false, false),
            "parry off: a plain animation"
        );
        assert_eq!(at(11_000, true, false), (false, false));
        let mut roll = action(2, "RollFront", ActionKind::Dodge, None);
        roll.iframes = Some((Milli(2_000), Milli(12_000)));
        assert_eq!(
            shields(true, true, true, Some((&roll, Milli(11_000)))),
            (true, false),
            "a roll dodges its whole row"
        );
        assert_eq!(
            shields(false, true, true, Some((&roll, Milli(5_000)))),
            (false, false)
        );
        assert!(
            dodge_shields(None),
            "a dodge with no kit row known still dodges"
        );
        assert!(!dodge_shields(Some("Parry")));
    }

    /// A dodge pressed before a recovery's cancel window waits for it and then ends the
    /// recovery; pressed in the window it goes at once; a press too old is forgotten; with no
    /// such recovery a press is a press.
    #[test]
    fn a_dodge_waits_for_the_recoverys_cancel_window() {
        // Nothing owed.
        assert_eq!(late_dodge(None, true, None, 10.0), (true, false, None));
        assert_eq!(late_dodge(None, false, None, 10.0), (false, false, None));
        // Pressed too soon: held, not sent.
        assert_eq!(
            late_dodge(Some(false), true, None, 10.0),
            (false, false, Some(10.0))
        );
        assert_eq!(
            late_dodge(Some(false), false, Some(10.0), 10.2),
            (false, false, Some(10.0))
        );
        // The window opens while it waits: the roll, ending the recovery.
        assert_eq!(
            late_dodge(Some(true), false, Some(10.0), 10.3),
            (true, true, None)
        );
        // Pressed in the window.
        assert_eq!(late_dodge(Some(true), true, None, 10.0), (true, true, None));
        // The window open and nothing pressed.
        assert_eq!(
            late_dodge(Some(true), false, None, 10.0),
            (false, false, None)
        );
        // Too old a press is forgotten, in the recovery and after it.
        assert_eq!(
            late_dodge(
                Some(true),
                false,
                Some(10.0),
                10.0 + DODGE_WISH_SECONDS + 0.01
            ),
            (false, false, None)
        );
        // The recovery ended by itself while the press waited: it goes now.
        assert_eq!(
            late_dodge(None, false, Some(10.0), 10.1),
            (true, false, None)
        );
        // A cast is kept in the same way: pressed in a recovery it begins as the body is free,
        // and a press too old is forgotten.
        assert_eq!(kept_cast(true, true, None, 10.0), (true, None));
        assert_eq!(kept_cast(true, false, None, 10.0), (false, Some(10.0)));
        assert_eq!(kept_cast(false, true, Some(10.0), 10.9), (true, None));
        assert_eq!(kept_cast(false, true, Some(10.0), 11.1), (false, None));
        assert_eq!(kept_cast(false, true, None, 10.0), (false, None));
    }

    /// The heavy press follows the ER rules: running heavy while sprinting, the guard counter in
    /// its window, the chain's next heavy, the charged opener; with charging off, the uncharged
    /// swing of the same step.
    #[test]
    fn heavy_press_resolves_like_elden_ring() {
        let kit = kit();
        let on = SoulsFeatures::default();
        assert_eq!(
            heavy_action(&kit, None, false, false, &on),
            Some(ActionId(115))
        );
        assert_eq!(
            heavy_action(&kit, Some(ActionId(115)), false, false, &on),
            Some(ActionId(117))
        );
        assert_eq!(
            heavy_action(&kit, None, true, false, &on),
            Some(ActionId(111))
        );
        assert_eq!(
            heavy_action(&kit, None, false, true, &on),
            Some(ActionId(119))
        );
        let no_charge = SoulsFeatures {
            charge: false,
            ..on
        };
        assert_eq!(
            heavy_action(&kit, None, false, false, &no_charge),
            Some(ActionId(116))
        );
        assert_eq!(
            heavy_action(&kit, Some(ActionId(116)), false, false, &no_charge),
            Some(ActionId(118))
        );
        let no_run = SoulsFeatures {
            running_attacks: false,
            guard_counter: false,
            ..on
        };
        assert_eq!(
            heavy_action(&kit, None, true, true, &no_run),
            Some(ActionId(115))
        );
        assert_eq!(uncharged(&kit, ActionId(117)), Some(ActionId(118)));
        assert_eq!(uncharged(&kit, ActionId(118)), None);
    }

    /// The kit's i-frame row is cut to 65 % for a parry; a dodge keeps its own row.
    #[test]
    fn the_parry_window_is_cut_to_65_percent_of_the_kit_row() {
        assert_eq!(
            parry_window((Milli(1_000), Milli(2_000))),
            (Milli(1_000), Milli(1_650))
        );
        assert_eq!(parry_window((Milli(0), Milli(0))), (Milli(0), Milli(0)));
    }
}
