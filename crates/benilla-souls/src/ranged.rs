//! The ranged stance, Elden Ring style: the ranged key draws the ranged-slot weapon (a bow, gun,
//! crossbow, thrown weapon or wand) and puts it away again; while it is drawn, light shoots it.
//!
//! - **Drawing** is the stock sheath order (`CMSG_SETSHEATHED` 2 ranged, 1 back to melee), so the
//!   weapon shows in hand for everyone and the stock draw clip plays.
//! - **A shot** goes to the server script as `SHOT <target>` while its link is up. This side
//!   flies the arrow (`bolts::fly_arrow`: the script's spell has no visual for the stock
//!   launcher); the script holds the hit until the arrow would arrive and lands it then, so
//!   the shooter walks, strafes and rolls between shots and stays hidden until an arrow lands
//!   (the stock Shoot and Auto Shot stop when the shooter moves). Shots come no faster than
//!   [`SHOT_PACE`] of the weapon's attack time. A server without the script gets the stock
//!   ranged spell instead: Wand Shoot (5019), Throw (2764), Auto Shot (75) for a hunter's bow,
//!   gun or crossbow, Shoot (3018) for anyone else's.
//! - **A wand** (owner, 2026-12-06) is the script's shot too, so its manual aim can be
//!   unguided. It has no draw: the press casts it. `bolts::fly_wand_bolt` plays the wand's own
//!   cast clip and flies its own bolt (the look the stock Shoot borrows from the wand), that
//!   clip is the cycle's recovery, and the script lands the wand's roll in the wand's school.
//!   The `wand_script` `[live]` switch off, a wand casts the stock Shoot as before.
//! - **The draw** (owner, 2026-12-06: "bows must at least have bowstring drawing animation",
//!   "i cant draw it stronger"): the script's shot is drawn, not snapped. Pressing light
//!   starts the draw: the weapon's stock Load clip plays (LoadBow, LoadRifle, LoadThrown), an
//!   arrow is nocked on a bow so the string bends to the hand, and the Hold clip keeps the pose
//!   (`bolts::hold_draw`: the animation driver's cast-hold slot).
//!   Letting go looses the shot with the stock fire clip. The draw's progress at the release
//!   ([`draw_progress`]: the time held from the press, at the weapon's attack speed, over
//!   [`FULL_DRAW_SECONDS`]; it stays at 1 while the draw is held on) goes to the script, whose
//!   curve turns it into damage: 0.8 of a draw is exactly the roll, a full draw the bonus.
//! - **The cycle** (owner, 2026-12-06): a shot is a whole draw, release and recovery, and no
//!   other begins inside it. The Load clip plays out before anything is loosed: a tap looses
//!   at its end, a held button holds the draw. The fire clip then plays out, the arrow leaves
//!   at its release key, and only when the driver stops showing it may the next draw begin;
//!   the last press in between is kept for it ([`SHOT_WISH`]). The weapon's attack speed (its own
//!   delay over its attack time now, [`shot_rate`]) is the rate all three clips play at
//!   (`bolts::pace_draw`),
//!   so haste shortens the whole cycle. Nothing can leave the bow locked: a roll, the stance
//!   put away or dropped and a lost link clear the cycle, a clip the driver never showed is
//!   not waited for, and each phase has a deadline off its clip's own length.
//! - **Elden Ring's bow** (owner, 2026-12-12; [`super::bow_motion`]): with its clips in the bake a
//!   bow's draw, hold and release are Elden Ring's, and so is the recovery: the next draw may begin
//!   a share into the release ([`super::bow_motion::BowSet::recovery`]), and a press before that is
//!   kept for it. The stock clips still run the string, the arrow and its release key. `[live]`
//!   `er_bow` off, or a bake without the clips, leaves the cycle above.
//! - **The dodge cancel** (owner, 2026-12-06): after the arrow has left, a share of the rest
//!   of the fire clip in ([`DODGE_CANCEL_SHOT`]), a dodge ends the recovery
//!   ([`dodge_gate`], read by [`super::input`]); pressed sooner it waits for that moment.
//!   A roll during the draw gives the draw up, with no arrow.
//! - **Drawing on the move** (owner, 2026-12-06: "moving while drawing loses the pose - this
//!   is bad"): standing, the clips are whole-body. Moving, the driver plays them on the torso
//!   over the gait, the held draw carries across a start and a stop, and the retarget keeps
//!   its Elden Ring legs under that stock upper body ([`draw_clip`], `retarget`).
//! - **Headshots**: aiming, a shot whose crosshair line passes through the target's head
//!   ([`headshot`], off the unit's overhead anchor) is reported as one, for the script's bonus.
//! - **Aiming** (owner, 2026-12-06: "add aiming mode for bow on rmb hold"): with the stance
//!   up and no lock, holding the guard bind (the right mouse button) aims. The body turns to
//!   the camera's line and the movement keys strafe, the camera moves over the shoulder
//!   ([`super::drive`]), and [`crosshair`] draws a reticle at the screen's centre, red on a
//!   unit the shot would take. Let go, the body runs freely again with the bow in hand.
//!   [`AIMING`] carries the state to the drive and the input. The `aim_hold` `[live]` switch
//!   off, the stance always aims, as it did before.
//! - **The target** (owner, 2026-12-06), three ways:
//!   - *Manual aim* is unguided (owner, 2026-12-06): no target is picked. The arrow leaves the
//!     bow toward the point the reticle is on, at its own launch speed, and falls with its own
//!     gravity ([`projectile`]); [`arrow_flight`] steps it and the first thing in its way
//!     takes it, an enemy's body or the scenery, within [`AIM_RANGE_FACTOR`] times the
//!     weapon's base range ([`RANGE_YARDS`]). A body struck is reported to the script then
//!     (`LOOSE` at the release, `ARROW` at the hit, both naming the flight's token so each
//!     arrow lands its own shot). The stock spell, when it is cast
//!     instead, needs a unit: aiming, it takes the one under the crosshair
//!     ([`crosshair_pick`]).
//!   - *A lock* is the enemy chosen outright: it comes before the hip's assist and is shot
//!     wherever the body or the camera look, within the base range. The camera and the body stay
//!     free under a lock in this stance ([`super::drive`]); while a draw is held the body turns to
//!     the locked unit.
//!   - *From the hip* an assist zone at the screen's centre picks ([`hip_pick`]): of the
//!     enemies in sight within the base range and inside the zone, the one whose aim point is
//!     nearest the centre. With none there, the WoW target; that came before the zone until
//!     2026-12-12, but the last enemy struck is selected by itself, and every shot went on to it
//!     wherever the reticle was ([`hip_target`]). With neither, the arrow flies level along the
//!     camera's line and strikes nothing.
//! - **Scenery** between the bow and the target takes the arrow ([`bolts::Scenery`]): the
//!   shot is loosed unguided at the unit it cannot reach, and strikes what is in the way.
//! - **Stuck arrows** (owner, 2026-12-06): an arrow or a bolt that strikes stays there
//!   (`bolts::StuckArrow`, the missile's own model with its flight taken off), a little
//!   shorter ([`STUCK_SCALE`]) and with [`STUCK_EMBED`] of its length in: it is placed by its
//!   tip, since the model's origin is its tail ([`model_extent`] measures it). In scenery it
//!   is fixed. Its model's own clips stop (a thrown axe's spin freezes). In a unit
//!   [`stuck_arrows`] draws its leading edge onto the body's surface about the bone nearest
//!   its line ([`body_surface`], [`STUCK_FLESH_YARDS`] out from the bones) and makes the
//!   arrow a child of that bone's anchor, at its place and angle in the bone's frame, so
//!   it moves with the model through its clips and its death. It goes with its host, after
//!   [`STUCK_SECONDS`], far from the player, or as the oldest past [`STUCK_CAP`]. A bullet, a
//!   thrown weapon and a wand's bolt leave nothing. Server-spawned objects (doors,
//!   transports) are not in the flight's scenery, so nothing sticks in them yet.
//! - **What flies** ([`projectile`]): an arrow, a crossbow's bolt, a bullet and a thrown
//!   weapon each have a launch speed and a gravity. Strength adds a little to a bow's speed
//!   ([`strength_bonus`]); a gun's shot is flat and as fast as every shot was before. A shot
//!   at a chosen enemy or from the hip flies at that speed too and homes, as before. A wand's
//!   bolt has no gravity, and its speed follows Intelligence against what the level expects
//!   ([`wand_speed`]; for the stock Shoot's bolt, shown alone, `bolts::pace_wand`).
//! - **Sounds and feedback** (owner, 2026-12-07). The Souls shot is no spell packet, so none
//!   of a stock shot's sounds rang. They are the weapon's own, off its visual row: the pull at
//!   the draw and the release at the loose (`bolts::shot_sound`), the arrow's loop in flight
//!   and its hit on a unit (`bolts::fly_arrow`), its hit on scenery (`bolts::impact_sound_at`),
//!   a wand's launch (`bolts::fly_wand_bolt`). [`crosshair`] shows the draw: its ticks close in
//!   as the draw fills, turn gold at 0.8 of a draw (the roll itself) and bright at a full one,
//!   from the hip too; and it marks a hit with a cross, red for the head ([`HitMark`]).
//! - **Arts** (owner, 2026-12-12; [`super::bow_art`]): the weapon skill's key draws a Mighty Shot or
//!   looses a Barrage (a thrown weapon's is a Flurry). They are draws of the cycle above: the one is
//!   let go for the player once it is full, the others begin their next draw themselves until their
//!   shots are out. A roll ends them.
//! - **Stamina**: each shot costs [`SHOT_POINTS`] kit points, as an Elden Ring bow draw does; with
//!   too little the shot is refused and the bar flashes.
//!
//! Mounted, or with the ranged weapon gone, the stance drops. The melee presses are off while it is
//! up (the dodge still rolls); [`super::input`] reads [`SoulsState::ranged`].

use benilla_assets::ModelAnimations;
use benilla_combat_core::ActionKind;
use benilla_world::view::WorldCamera;
use bevy::camera::primitives::Aabb;
use bevy::math::{Affine3A, Vec3A};
use bevy::prelude::*;

use super::input::KeyRead;
use super::server::SoulsLink;
use super::targets::{attackable, Units};
use super::{current_kit, souls_on, ErControls, SoulsConfig, SoulsState};
use crate::combat_kit::{PlayerKit, STAMINA_SCALE};
use crate::combat_mode::CombatModeView;
use crate::combat_playback::CombatPlaybackState;
use crate::combat_profiles::CombatProfiles;
use crate::creature_anim::Wielded;
use crate::creature_anim::{ActionAnim, AnimDriver, PlaySeq};
use crate::entities::{overhead_anchor, BoneAttach, OverheadFallback};
use crate::items::Items;
use crate::net::{ClientCommand, NetCommands, ObjectStore, SelfPlayer};
use crate::player::camera::FlyCam;
use crate::player::Player;
use crate::query_cache::Ask;
use crate::target::{RelationWorld, Selection};
use crate::ui_script::UiKeyboardCapture;
use benilla_app::souls::bolts;

/// `ITEM_CLASS_WEAPON`.
pub(super) const ITEM_CLASS_WEAPON: u8 = 2;
/// Weapon subclasses (`ItemSubClassWeapon`): bow, gun, thrown, crossbow, wand.
pub(super) const BOW: u8 = 2;
pub(super) const GUN: u8 = 3;
pub(super) const THROWN: u8 = 16;
pub(super) const CROSSBOW: u8 = 18;
const WAND: u8 = 19;
/// `CLASS_HUNTER`.
const CLASS_HUNTER: u8 = 3;
/// The stock ranged spells (3.3.5a `Spell.dbc`).
const SPELL_AUTO_SHOT: u32 = 75;
const SPELL_SHOOT: u32 = 3018;
const SPELL_THROW: u32 = 2764;
const SPELL_WAND_SHOOT: u32 = 5019;
/// `CMSG_SETSHEATHED` states.
const SHEATH_MELEE: u32 = 1;
const SHEATH_RANGED: u32 = 2;
/// The weapon's base range, yards: a shot from the hip or at a locked unit reaches this far
/// (the stock ranged spells reach 30 to 35 yards). Doubled from 35 (owner, 2026-12-08: "increase
/// max range for aimed shots and quick shots by x2"); the script allows 80. `[live]`
/// `shot_range`.
pub(super) const RANGE_YARDS: f32 = 70.0;
/// A manually aimed shot reaches this many times as far (owner, 2026-12-06): 350 yards since the
/// base was doubled, past what the client shows (the script allows 400).
const AIM_RANGE_FACTOR: f32 = 5.0;
/// ESTIMATE: the hip's assist zone, degrees either side of the camera's line across the screen
/// and up and down it: the middle third of the view or so. `[live]` `hip_zone_across`,
/// `hip_zone_up`.
const HIP_ZONE_ACROSS_DEGREES: f32 = 14.0;
const HIP_ZONE_UP_DEGREES: f32 = 10.0;
/// The bow is held this far above the feet, yards: where a shot's line of sight starts.
const CHEST_YARDS: f32 = 1.3;
/// Gravity, yards a second squared (9.8 m/s²); a projectile's own scale multiplies it.
const GRAVITY_YARDS: f32 = 10.72;
/// ESTIMATE: what each projectile leaves at, yards a second, and its share of gravity. `[live]`
/// `<name>_speed` and `<name>_gravity` for `arrow`, `bolt`, `bullet` and `thrown`. The bullet
/// flies flat and far faster than an arrow (owner, 2026-12-08: "a lot faster and straighter";
/// 90 before).
const ARROW_FLIGHT: (f32, f32) = (85.0, 0.6);
const BOLT_FLIGHT: (f32, f32) = (110.0, 0.4);
const BULLET_FLIGHT: (f32, f32) = (220.0, 0.0);
const THROWN_FLIGHT: (f32, f32) = (55.0, 1.0);
/// A wand's bolt: no gravity. `[live]` `wand_speed` (and `wand_gravity`, 0).
const WAND_FLIGHT: (f32, f32) = (45.0, 0.0);
/// ESTIMATE: Strength adds up to this share to a bow's launch speed, all of it at
/// [`STRENGTH_PER_LEVEL_FULL`] Strength a level. `[live]` `bow_strength_bonus`.
const BOW_STRENGTH_BONUS: f32 = 0.2;
const STRENGTH_PER_LEVEL_FULL: f32 = 10.0;
/// ESTIMATE: a full draw with full Strength and ammunition of the shooter's level falls with
/// this much less gravity; a bare full draw with half of it ([`draw_lift`]). `[live]`
/// `draw_lift`.
const DRAW_LIFT: f32 = 0.4;
/// ESTIMATE: a wand's bolt flies this share faster for each whole multiple of the level's
/// expected Intelligence the caster has over it (slower under it), by no more than the span
/// either way. `[live]` `wand_speed_span`.
const WAND_INTELLECT_SHARE: f32 = 0.25;
const WAND_SPEED_SPAN: f32 = 0.15;
/// `UNIT_FIELD_STAT0 + n`: Strength and Intelligence.
const STAT_STRENGTH: u8 = 0;
const STAT_INTELLECT: u8 = 3;
/// The reticle's point is taken no nearer than this, yards: the bow is beside the camera's
/// line, and an arrow sent at a point right in front of it would leave far across that line.
const AIM_CONVERGE_MIN_YARDS: f32 = 4.0;
/// An unguided arrow's body: it strikes a unit it passes within this of, yards (the unit's
/// bounding radius when that is wider). `[live]` `shot_body`.
const SHOT_BODY_YARDS: f32 = 0.5;
/// An unguided arrow the bow has not let go this long after the release starts from the
/// chest instead (the fire clip never played), seconds.
const ARROW_LAUNCH_WAIT_SECONDS: f32 = 1.5;
/// No arrow flies longer than this, seconds, and a landed one keeps its slot this long, so
/// the mover has shown it land.
const ARROW_LIFE_SECONDS: f32 = 8.0;
const ARROW_LINGER_SECONDS: f32 = 0.5;
/// A stuck arrow stays this long, seconds, and no more than this many are kept (the oldest go
/// first). `[live]` `arrow_stuck_seconds`, `arrows_stuck`; `arrows_stick` off, none stay.
const STUCK_SECONDS: f32 = 300.0;
const STUCK_CAP: f32 = 40.0;
/// A stuck arrow this far from the player is gone (another map, or long out of sight), yards.
const STUCK_FAR_YARDS: f32 = 300.0;
/// ESTIMATE: a stuck arrow within this many yards of the player's feet across the ground, and
/// [`PICKUP_HEIGHT_YARDS`] above or below them, is picked up. `[live]` `arrow_pickup_yards`; 0
/// picks none up.
const PICKUP_YARDS: f32 = 1.5;
const PICKUP_HEIGHT_YARDS: f32 = 2.5;

/// Whether a stuck arrow at `at` is within `reach` of the player's feet at `feet`
/// ([`PICKUP_YARDS`]).
fn within_pickup(at: Vec3, feet: Vec3, reach: f32) -> bool {
    reach > 0.0
        && Vec2::new(at.x - feet.x, at.z - feet.z).length() <= reach
        && (at.y - feet.y).abs() <= PICKUP_HEIGHT_YARDS
}
/// A stuck arrow is this share of its flying size (owner, 2026-12-06: "a bit shorter") and
/// this share of its length is in what it struck ("stuck at 40% in"). `[live]`
/// `arrow_stuck_scale`, `arrow_embed`.
const STUCK_SCALE: f32 = 0.75;
const STUCK_EMBED: f32 = 0.4;
/// ESTIMATE: an arrow model whose parts cannot be measured is this long, yards, with its
/// origin at its tail (what the stock arrows showed in game: planted by its origin, the whole
/// shaft went through and out the far side). `[live]` `arrow_length`.
const ARROW_LENGTH_YARDS: f32 = 1.2;
/// In a body the tip goes no further than this past the bone nearest its line, yards, however
/// thick the body's capsule is: an arrow never comes out the far side.
const STUCK_PAST_BONE_YARDS: f32 = 0.05;
/// ESTIMATE: a body's own surface lies this share of its capsule's radius inside the capsule
/// (the flight strikes the capsule, which a hunched or slender model does not fill), by no
/// more than this many yards: the tip goes that much further before its share of the shaft
/// counts as in. `[live]` `arrow_body_slack`.
const STUCK_BODY_SLACK_SHARE: f32 = 0.5;
const STUCK_BODY_SLACK_YARDS: f32 = 0.25;
/// A bone is looked for no further than this along the arrow's line, yards.
const STUCK_DEPTH_YARDS: f32 = 1.5;
/// ESTIMATE: a body's surface lies this far out from its bones, yards, at model scale 1: a
/// stuck projectile is drawn onto it (owner, 2026-12-11). `[live]` `stuck_flesh_yards`.
const STUCK_FLESH_YARDS: f32 = 0.15;
/// A missile model's forward in its own frame: -Z lies along the flight
/// (`entities::missile`'s facing).
const ARROW_FORWARD: Vec3 = Vec3::NEG_Z;
/// Live-store name of how many unguided arrows have been loosed (`u32`): each one's token.
const ARROW_COUNT: &str = "souls.arrow_count";
/// A shot's stamina, kit points (authored; ER's short bow draws cost about this).
const SHOT_POINTS: u32 = 10;
/// The bar flashes red this long after a shot refused for stamina.
const REFUSAL_FLASH_SECONDS: f32 = 0.4;
/// One shot per this long at most: a held or bounced key does not spam the server.
const SHOT_INTERVAL_SECONDS: f32 = 0.35;
/// ESTIMATE: a new draw may begin this share of the weapon's attack time after the last shot
/// (the script holds the same pace, `K.SHOT_PACE`): a 2.8 s bow every second. The draw itself
/// is the rest of a shot's time. `[live]` `shot_pace`.
const SHOT_PACE: f32 = 0.35;
/// ...and never sooner than this, seconds.
const SHOT_PACE_FLOOR_SECONDS: f32 = 0.35;
/// The crosshair takes a unit whose body the camera's line passes within this of, yards (its
/// bounding radius when that is wider)...
const AIM_BODY_YARDS: f32 = 0.8;
/// ...plus this many degrees of assist. None: manual aim fires where it points (owner,
/// 2026-12-06); it was 1.5. `[live]` `aim_assist`.
const AIM_ASSIST_DEGREES: f32 = 0.0;
/// A body's centre is this far above its feet, yards (its bounding radius when that is more).
const AIM_CENTRE_YARDS: f32 = 1.0;
/// The reticle is drawn this far in front of the camera, yards: nearer than anything the camera
/// keeps clear of, so nothing hides it.
const RETICLE_YARDS: f32 = 1.0;
/// An undrawn bow's ticks stand this many times as far from the centre as a full draw's.
const RETICLE_SLACK: f32 = 2.6;
/// The script's `K.SHOT_BASE_DRAW`: this share of a draw is the roll itself, and the ticks
/// say so.
const BASE_DRAW: f32 = 0.8;
/// A hit is marked on the reticle for this long, seconds.
const HIT_MARK_SECONDS: f32 = 0.22;
/// The reticle's sight of a shot ([`flight_strike`]): the flight is tried in steps this long,
/// seconds, for no more than this many, and the scenery along it in legs of this many steps
/// (a tenth of a second: an arrow's arc is a hundredth of a yard off such a chord).
const SIGHT_STEP_SECONDS: f32 = 0.025;
const SIGHT_MAX_STEPS: usize = 400;
const SIGHT_LEG_STEPS: usize = 4;
/// A homing shot's hit is marked this long after the release when the fire clip's own release
/// time is not known, seconds (the script's `K.SHOT_RELEASE_MS`).
const RELEASE_GUESS_SECONDS: f32 = 0.12;
/// Live-store name of the last hit to mark ([`HitMark`]).
const HIT_MARK: &str = "souls.hit_mark";
/// Live-store name of when the homing shots and spells in the air arrive (`Vec<f32>`, seconds).
const HIT_MARKS: &str = "souls.hit_marks";
/// A perfect release is marked on the reticle for this long, seconds.
const PERFECT_MARK_SECONDS: f32 = 0.3;
/// The reticle's ticks: the gap from the centre and their length, degrees of view.
const RETICLE_GAP_DEGREES: f32 = 0.35;
const RETICLE_TICK_DEGREES: f32 = 0.55;
/// The bar that marks a shot's fall shows from this many degrees under the centre.
const FALL_MARK_DEGREES: f32 = 0.2;

/// ESTIMATE: a draw held this long from its press is a full draw (`[live]`
/// `full_draw_seconds`); the progress sent to the script is the share of it held, and the
/// script's curve makes the damage of that (0.8 the roll itself). The Load clip's own
/// time counts: for two pushes on 2026-12-06 the count began only when that clip had run out,
/// so an ordinary full draw came out at no strength (0.7 of the roll for 1.7; the owner: "bow
/// damage dropped significantly"). Both are counted at the weapon's attack speed.
const FULL_DRAW_SECONDS: f32 = 1.0;
/// A Load or fire clip the model does not name runs this long, seconds, and looses its arrow
/// this share of the way in.
const CLIP_FALLBACK_SECONDS: f32 = 1.0;
const RELEASE_FALLBACK_SHARE: f32 = 0.3;
/// A clip the driver has not shown this long after it was asked for is not coming (a request
/// the driver dropped): the cycle goes by the clip's length alone.
const CLIP_START_GRACE_SECONDS: f32 = 0.35;
/// A phase is over this long past its clip's own length whatever the driver shows, seconds.
const PHASE_SLACK_SECONDS: f32 = 0.4;
/// ESTIMATE: a dodge may end a shot's recovery once this share of the fire clip's remainder
/// after the arrow's release has played. `[live]` `dodge_cancel_shot`.
const DODGE_CANCEL_SHOT: f32 = 0.35;
/// A wand shot's wind-up before a release may loose it, seconds at the wand's own speed
/// (`[live]` `wand_windup`): the press winds up, the held light holds it, the release shoots.
const WAND_WINDUP_SECONDS: f32 = 0.45;
/// Live-store name of when light was last pressed against a wand's or a bow's shot still in its
/// recovery (`Option<f32>`, seconds): the next one begins when it may
/// ([`super::input::kept_cast`]).
const SHOT_WISH: &str = "souls.shot_wish";
/// Attack speed plays the cycle no slower and no faster than this.
const SHOT_RATE_MIN: f32 = 0.5;
const SHOT_RATE_MAX: f32 = 2.5;
/// `EQUIPMENT_SLOT_RANGED`.
const RANGED_SLOT: u8 = 17;
/// The clip keys that loose a projectile (`entities::missile`'s release idents).
const RELEASE_KEYS: [[u8; 4]; 4] = [*b"$CSL", *b"$CSR", *b"$CST", *b"$BWR"];
/// The held draw is asked of the driver again this often (`bolts::hold_draw`): a real cast
/// that began and ended meanwhile took its slot.
const HOLD_CLIP_SECONDS: f32 = 0.7;
/// The head is this share of the body's height below the overhead anchor, and this share of
/// the height in radius (not less than the floor, yards): a humanoid's is about a quarter yard.
const HEAD_DROP: f32 = 0.12;
const HEAD_RADIUS: f32 = 0.13;
const HEAD_RADIUS_FLOOR_YARDS: f32 = 0.22;

/// Live-store name of the draw in progress ([`BowDraw`]).
const DRAW: &str = "souls.bow_draw";

benilla_app::live_state! {
    /// A shot's cycle. Drawing: `since` is when the press began it, `hold_at` when its hold is
    /// next asked of the driver, `ready` when the Load clip ran out (the draw is complete and
    /// its strength builds from there) and `let_go` that the button came up meanwhile, so it
    /// looses the moment it is complete. Recovering: `loosed` is when the shot went, `cancel_at`
    /// when a dodge may end the rest and `over_at` when it is over whatever the driver shows.
    /// `shown`: the driver has shown the phase's clip (the Load, then the fire clip).
    /// `full_at`: when the draw is a full one, for the reticle.
    #[derive(Clone, Default)]
    struct BowDraw {
        since: Option<f32>,
        hold_at: f32,
        ready: Option<f32>,
        let_go: bool,
        shown: bool,
        loosed: Option<f32>,
        cancel_at: f32,
        over_at: f32,
        full_at: f32,
    }
}

benilla_app::live_state! {
    /// A hit for the reticle to mark: when it lands (a shot that homes lands a flight later)
    /// and whether it is on the head.
    #[derive(Clone, Default)]
    struct HitMark {
        at: Option<f32>,
        head: bool,
    }
}

/// The stock clips of a draw with `ranged` (its `(class, subclass)`): Load, Hold and the fire
/// clip, `AnimationData.dbc` ids. A wand and anything unknown has none.
fn draw_clips(ranged: Option<(u8, u8)>) -> Option<(u16, u16, u16)> {
    match ranged? {
        (ITEM_CLASS_WEAPON, BOW) => Some((105, 109, 46)), // LoadBow, HoldBow, AttackBow
        (ITEM_CLASS_WEAPON, GUN | CROSSBOW) => Some((106, 110, 49)), // ...Rifle
        (ITEM_CLASS_WEAPON, THROWN) => Some((112, 111, 107)), // ...Thrown
        _ => None,
    }
}

/// Whether `anim` is one of a draw's stock clips ([`draw_clips`]): on the torso over a moving
/// body, the retarget keeps its own legs under it.
pub(super) fn draw_clip(anim: u16) -> bool {
    bolts::is_shot_clip(anim)
}

/// The rate a shot's clips play at: the weapon's attack speed, its own `delay_ms` over the
/// `attack_ms` the server now gives it (haste shortens that, a slow lengthens it), `share` of
/// the way from the authored speed, inside [`SHOT_RATE_MIN`] to [`SHOT_RATE_MAX`]. 1 while
/// either is unknown.
fn shot_rate(delay_ms: Option<u32>, attack_ms: Option<u32>, share: f32) -> f32 {
    match (delay_ms, attack_ms) {
        (Some(delay), Some(attack)) if delay > 0 && attack > 0 => {
            let haste = delay as f32 / attack as f32 - 1.0;
            (1.0 + haste * share.max(0.0)).clamp(SHOT_RATE_MIN, SHOT_RATE_MAX)
        }
        _ => 1.0,
    }
}

/// How long the model's clip `anim` runs at its authored speed, seconds, and how far in its
/// release key is, when it has one. `None` for a clip the model does not name.
fn clip_times(anims: Option<&ModelAnimations>, anim: u16) -> Option<(f32, Option<f32>)> {
    let clip = anims?.clips.iter().find(|clip| clip.anim_id == anim)?;
    let release = clip
        .events
        .iter()
        .filter(|event| RELEASE_KEYS.contains(&event.ident))
        .map(|event| event.time)
        .min_by(f32::total_cmp);
    (clip.duration > 0.0).then_some((clip.duration, release))
}

/// When a dodge may end a shot's recovery, seconds after the fire clip began at its authored
/// speed: `share` of the way from the arrow's release to the clip's end.
fn dodge_cancel_from(length: f32, release: Option<f32>, share: f32) -> f32 {
    let release = release
        .unwrap_or(length * RELEASE_FALLBACK_SHARE)
        .clamp(0.0, length);
    release + (length - release) * share.clamp(0.0, 1.0)
}

/// A dodge against the shot's cycle at time `t`: `None` outside a shot's recovery (the roll is
/// the input's own business; during a draw it gives the draw up), `Some(false)` while the
/// recovery is still owed, `Some(true)` once its cancel window is open.
pub(super) fn dodge_gate(t: f32) -> Option<bool> {
    let draw = benilla_app::live::var(DRAW, BowDraw::default());
    draw.loosed.map(|_| t >= draw.cancel_at)
}

/// The draw's progress, 0 to 1: `held` seconds from the press (at the weapon's attack speed)
/// of the `full` a full draw takes. Held on past that it stays at 1. A tap is held as long as
/// the Load clip runs, since a shot looses no sooner.
fn draw_progress(held: f32, full: f32) -> f32 {
    (held / full.max(0.05)).clamp(0.0, 1.0)
}

/// A model's extent along its flight from the `points` of its parts, in the model's own frame
/// (forward is [`ARROW_FORWARD`]): its length, and how far ahead of its origin its tip is.
/// `None` for no points, or a length or a tip no arrow has.
fn model_extent(points: impl Iterator<Item = Vec3>) -> Option<(f32, f32)> {
    let (back, front) = points
        .map(|point| point.dot(ARROW_FORWARD))
        .filter(|along| along.is_finite())
        .fold(
            (f32::INFINITY, f32::NEG_INFINITY),
            |(back, front), along| (back.min(along), front.max(along)),
        );
    let length = front - back;
    ((0.2..=4.0).contains(&length) && (0.0..=length + 0.2).contains(&front))
        .then_some((length, front))
}

/// How far past the point it struck a stuck arrow's tip goes, yards. `embed` is the length
/// of it that is to be in; `pad` is how far outside the body the struck point lies (the
/// capsule is at least a set thickness, a thin body's own surface is inside that); `bone` is
/// how far along the line the nearest bone is, past which the tip goes only
/// [`STUCK_PAST_BONE_YARDS`] (a shot that homed on its unit struck at the bone already).
fn tip_depth(embed: f32, pad: f32, bone: Option<f32>) -> f32 {
    let depth = pad.max(0.0) + embed.max(0.0);
    bone.map_or(depth, |along| depth.min(along + STUCK_PAST_BONE_YARDS))
        .max(0.0)
}

/// The nearest points of the segments `p1..q1` and `p2..q2`, one on each.
fn closest_on_segments(p1: Vec3, q1: Vec3, p2: Vec3, q2: Vec3) -> (Vec3, Vec3) {
    let (d1, d2, r) = (q1 - p1, q2 - p2, p1 - p2);
    let (a, e, f) = (d1.dot(d1), d2.dot(d2), d2.dot(r));
    let (s, t) = if a <= 1e-9 && e <= 1e-9 {
        (0.0, 0.0)
    } else if a <= 1e-9 {
        (0.0, (f / e).clamp(0.0, 1.0))
    } else {
        let c = d1.dot(r);
        if e <= 1e-9 {
            ((-c / a).clamp(0.0, 1.0), 0.0)
        } else {
            let b = d1.dot(d2);
            let denom = a * e - b * b;
            let s = if denom > 1e-9 {
                ((b * f - c * e) / denom).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let t = (b * s + f) / e;
            if t < 0.0 {
                ((-c / a).clamp(0.0, 1.0), 0.0)
            } else if t > 1.0 {
                (((b - c) / a).clamp(0.0, 1.0), 1.0)
            } else {
                (s, t)
            }
        }
    };
    (p1 + d1 * s, p2 + d2 * t)
}

/// Where a projectile whose model leads at `lead`, flying `dir` (unit length), meets the body:
/// of `segments` (bone, its pivot, its parent's pivot), the one nearest the flight's line from a
/// little behind `lead` to [`STUCK_DEPTH_YARDS`] past it, wrapped in `flesh` yards of body.
/// A line through that flesh meets it where it enters; one that passes beside it is drawn in
/// to the nearest point of its surface. Returns the bone and that point.
fn body_surface(
    lead: Vec3,
    dir: Vec3,
    segments: impl Iterator<Item = (usize, Vec3, Vec3)>,
    flesh: f32,
) -> Option<(usize, Vec3)> {
    let (from, to) = (lead - dir * 0.5, lead + dir * STUCK_DEPTH_YARDS);
    let (_, bone, on_bone, on_line) = segments
        .filter(|(_, at, parent)| at.is_finite() && parent.is_finite())
        .map(|(bone, at, parent)| {
            let (on_line, on_bone) = closest_on_segments(from, to, at, parent);
            (on_line.distance(on_bone), bone, on_bone, on_line)
        })
        .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))?;
    let gap = on_line - on_bone;
    let off = gap.length();
    let entry = if off < flesh {
        // Through the flesh: where the line enters the sphere of `flesh` about the bone point.
        on_line - dir * (flesh * flesh - off * off).sqrt()
    } else {
        on_bone + gap / off * flesh
    };
    entry.is_finite().then_some((bone, entry))
}

/// Whether the line from `origin` along `dir` (unit length) passes through the head of a body
/// standing at `feet` whose overhead anchor is `top`.
fn headshot(origin: Vec3, dir: Vec3, feet: Vec3, top: Vec3) -> bool {
    let height = (top.y - feet.y).max(0.5);
    let centre = top - Vec3::Y * (height * HEAD_DROP);
    let to = centre - origin;
    let along = to.dot(dir);
    along > 0.0
        && (to - dir * along).length() <= (height * HEAD_RADIUS).max(HEAD_RADIUS_FLOOR_YARDS)
}

/// When `draw` is whole: the clip run out and the full draw reached. `None` while the clip plays.
fn whole_at(draw: &BowDraw) -> Option<f32> {
    draw.ready.map(|ready| ready.max(draw.full_at))
}

/// Whether `draw` let go at `t` is a perfect release. One let go before it was whole only waited
/// for its clip.
fn perfect_at(draw: &BowDraw, t: f32) -> bool {
    !draw.let_go && whole_at(draw).is_some_and(|whole| super::bow_art::perfect(t, whole))
}

/// Give up a shot's cycle wherever it is: the state cleared (so the next press draws), the
/// pose let go and the arrow off the string.
fn end_draw(commands: &mut Commands, entity: Entity, now: f32) {
    super::bow_art::clear();
    benilla_app::live::set_var(DRAW, BowDraw::default());
    super::catalyst::wand_drop(now);
    super::catalyst::wand_unglow(commands, entity, false);
    super::bow_motion::with(|bow| bow.give_up(now));
    bolts::release_draw(commands, entity);
    bolts::unnock(commands, entity);
}

/// Seconds between Souls shots for a weapon that attacks every `attack_ms`.
fn shot_pace(attack_ms: Option<u32>, share: f32) -> f32 {
    let attack = attack_ms.filter(|&ms| ms > 0).unwrap_or(2000) as f32 / 1000.0;
    (attack * share.max(0.0)).max(SHOT_PACE_FLOOR_SECONDS)
}

/// A body's aim point: its centre, [`AIM_CENTRE_YARDS`] above the feet or its bounding radius.
fn body_centre(feet: Vec3, radius: f32) -> Vec3 {
    feet + Vec3::Y * radius.max(AIM_CENTRE_YARDS)
}

/// The level direction a yaw faces (the inverse of `drive::yaw_toward`).
pub(super) fn yaw_dir(yaw: f32) -> Vec3 {
    Vec3::new(-yaw.sin(), 0.0, -yaw.cos())
}

/// What `ranged` (its `(class, subclass)`) looses: its name for the `[live]` settings, its
/// launch speed in yards a second and its share of gravity. `None` for no ranged weapon.
fn projectile(ranged: Option<(u8, u8)>) -> Option<(&'static str, f32, f32)> {
    let (name, (speed, gravity)) = match ranged? {
        (ITEM_CLASS_WEAPON, BOW) => ("arrow", ARROW_FLIGHT),
        (ITEM_CLASS_WEAPON, CROSSBOW) => ("bolt", BOLT_FLIGHT),
        (ITEM_CLASS_WEAPON, GUN) => ("bullet", BULLET_FLIGHT),
        (ITEM_CLASS_WEAPON, THROWN) => ("thrown", THROWN_FLIGHT),
        (ITEM_CLASS_WEAPON, WAND) => ("wand", WAND_FLIGHT),
        _ => return None,
    };
    Some((name, speed, gravity))
}

/// What `ranged` looses for the character of `store` now: its launch speed, yards a second
/// (the `[live]` setting, a bow's Strength and a wand's Intelligence in), and its gravity,
/// yards a second squared. The shot and the reticle's sight of it go by the same numbers.
fn launch(
    config: &SoulsConfig,
    ranged: Option<(u8, u8)>,
    store: &ObjectStore,
    items: &Items,
    drawn: f32,
) -> (f32, f32) {
    let (name, speed, gravity) = projectile(ranged).unwrap_or(("arrow", 90.0, 0.0));
    let mut speed = config
        .live_number(&format!("{name}_speed"), speed)
        .clamp(10.0, 600.0);
    let level = store.0.unit_level().unwrap_or(1);
    // What flies: the ammunition, or a thrown weapon itself.
    let flown = match ranged {
        Some((_, THROWN)) => store.0.player_visible_item_entry(RANGED_SLOT),
        _ => store.0.player_ammo_id(),
    };
    let tier = flown
        .filter(|&entry| entry != 0)
        .and_then(|entry| items.template(entry, 0, Ask::Read))
        .map_or(0.0, |template| {
            template.item_level as f32 / level.max(1) as f32
        });
    let strength = store.0.unit_stat(STAT_STRENGTH).unwrap_or(0) as f32
        / (level.max(1) as f32 * STRENGTH_PER_LEVEL_FULL);
    let gravity = config
        .live_number(&format!("{name}_gravity"), gravity)
        .max(0.0)
        * GRAVITY_YARDS
        * draw_lift(
            drawn,
            strength,
            tier,
            config.live_number("draw_lift", DRAW_LIFT),
        );
    match ranged {
        Some((ITEM_CLASS_WEAPON, BOW)) => {
            speed *= 1.0
                + strength_bonus(
                    store.0.unit_stat(STAT_STRENGTH).unwrap_or(0),
                    level,
                    config.live_number("bow_strength_bonus", BOW_STRENGTH_BONUS),
                );
        }
        Some((ITEM_CLASS_WEAPON, WAND)) => {
            speed *= wand_speed(
                store.0.unit_stat(STAT_INTELLECT).unwrap_or(0),
                level,
                config.live_number("wand_speed_span", WAND_SPEED_SPAN),
            );
        }
        _ => {}
    }
    (speed, gravity)
}

/// Where a manually aimed shot is sent: along `dir` from `from` (where the camera's line passes
/// the body) to the nearest of what the reticle is on (`nearer`: the scenery and the body
/// under the line, yards along it), else to the end of the `reach`; never nearer than
/// [`AIM_CONVERGE_MIN_YARDS`].
fn aim_toward(from: Vec3, dir: Vec3, reach: f32, nearer: [Option<f32>; 2]) -> Vec3 {
    from + dir
        * nearer
            .into_iter()
            .flatten()
            .fold(reach, f32::min)
            .max(AIM_CONVERGE_MIN_YARDS)
}

/// What an arrow loosed now would strike: flown from `from` toward `toward` at `speed` under
/// `gravity` for `reach` yards, as [`arrow_flight`] flies one, against `bodies` (feet, height,
/// radius). Returns the body struck (its place in `bodies`) and the flight's path to the
/// strike, a point every [`SIGHT_LEG_STEPS`] steps, for the scenery to be tried along; `None`
/// when it strikes no body.
fn flight_strike(
    from: Vec3,
    toward: Vec3,
    speed: f32,
    gravity: f32,
    reach: f32,
    bodies: &[(Vec3, f32, f32)],
) -> Option<(usize, Vec<Vec3>)> {
    if !(speed.is_finite() && speed > 0.0) {
        return None;
    }
    let mut velocity = (toward - from).try_normalize()? * speed;
    let (mut at, mut left) = (from, reach);
    let mut path = vec![from];
    for step in 1..=SIGHT_MAX_STEPS {
        let (mut to, after) = arrow_step(at, velocity, gravity, SIGHT_STEP_SECONDS);
        let length = at.distance(to);
        if length > left && length > 0.0 {
            to = at + (to - at) * (left / length);
        }
        let struck = bodies
            .iter()
            .enumerate()
            .filter_map(|(body, &(feet, height, radius))| {
                Some((step_strikes_body(at, to, feet, height, radius)?, body))
            })
            .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        if let Some((along, body)) = struck {
            path.push(at + (to - at) * along);
            return Some((body, path));
        }
        left -= length;
        if left <= 0.0 {
            return None;
        }
        at = to;
        velocity = after;
        if step % SIGHT_LEG_STEPS == 0 {
            path.push(at);
        }
    }
    None
}

/// The share of its gravity a shot drawn `drawn` (0 to 1) keeps: a full draw flies flatter
/// (owner, 2026-12-08: "give a full draw a bit less curve ... with str and arrow type/level"). A
/// full draw sheds half of `cap` for itself, and up to a quarter more each for `strength` (the
/// share of [`STRENGTH_PER_LEVEL_FULL`] Strength a level) and for `tier` (the ammunition's,
/// or the thrown weapon's, item level over the shooter's), both capped at 1. A weaker draw
/// sheds in proportion.
fn draw_lift(drawn: f32, strength: f32, tier: f32, cap: f32) -> f32 {
    let share = 0.5 + 0.25 * strength.clamp(0.0, 1.0) + 0.25 * tier.clamp(0.0, 1.0);
    1.0 - drawn.clamp(0.0, 1.0) * cap.clamp(0.0, 0.9) * share
}

/// The share Strength adds to a bow's launch speed: `cap` at [`STRENGTH_PER_LEVEL_FULL`]
/// Strength a level and in proportion below it, never more and never less than nothing.
fn strength_bonus(strength: u32, level: u32, cap: f32) -> f32 {
    let full = level.max(1) as f32 * STRENGTH_PER_LEVEL_FULL;
    (strength as f32 / full).min(1.0) * cap.max(0.0)
}

/// ESTIMATE: the Intelligence a caster of `level` is expected to have, gear in: 31 at level
/// 10, 140 at 30, 440 at 60, 740 at 80.
fn expected_intellect(level: u32) -> f32 {
    let level = level.max(1) as f32;
    20.0 + level + 0.1 * level * level
}

/// The share of its own speed a wand's bolt flies at for a caster of `intellect` at `level`:
/// 1 at the level's expected Intelligence, faster over it and slower under it, by no more
/// than `span` either way.
fn wand_speed(intellect: u32, level: u32, span: f32) -> f32 {
    let span = span.max(0.0);
    let over = intellect as f32 / expected_intellect(level) - 1.0;
    1.0 + (over * WAND_INTELLECT_SHARE).clamp(-span, span)
}

/// One step of an unguided flight: from `at` moving at `velocity` under `gravity` (yards a
/// second squared, downward) for `dt` seconds. Returns where it is and how it moves after.
fn arrow_step(at: Vec3, velocity: Vec3, gravity: f32, dt: f32) -> (Vec3, Vec3) {
    let after = velocity - Vec3::Y * gravity * dt;
    (at + (velocity + after) * 0.5 * dt, after)
}

/// The nearest points of the segments `p1..q1` and `p2..q2`, as how far along each they lie
/// (0 to 1).
fn nearest_on_segments(p1: Vec3, q1: Vec3, p2: Vec3, q2: Vec3) -> (f32, f32) {
    const TINY: f32 = 1e-8;
    let (d1, d2, r) = (q1 - p1, q2 - p2, p1 - p2);
    let (a, e, f) = (d1.length_squared(), d2.length_squared(), d2.dot(r));
    if a <= TINY && e <= TINY {
        return (0.0, 0.0);
    }
    if a <= TINY {
        return (0.0, (f / e).clamp(0.0, 1.0));
    }
    let c = d1.dot(r);
    if e <= TINY {
        return ((-c / a).clamp(0.0, 1.0), 0.0);
    }
    let b = d1.dot(d2);
    let denom = a * e - b * b;
    let s = if denom > TINY {
        ((b * f - c * e) / denom).clamp(0.0, 1.0)
    } else {
        0.0
    };
    let t = (b * s + f) / e;
    if t < 0.0 {
        ((-c / a).clamp(0.0, 1.0), 0.0)
    } else if t > 1.0 {
        (((b - c) / a).clamp(0.0, 1.0), 1.0)
    } else {
        (s, t)
    }
}

/// Whether a flight's step from `from` to `to` strikes a body standing at `feet`, `height`
/// tall and `radius` thick (an upright capsule), and how far along the step (0 to 1) it does.
fn step_strikes_body(from: Vec3, to: Vec3, feet: Vec3, height: f32, radius: f32) -> Option<f32> {
    let height = height.max(2.0 * radius);
    let (low, high) = (feet + Vec3::Y * radius, feet + Vec3::Y * (height - radius));
    let (along, up) = nearest_on_segments(from, to, low, high);
    let step = to - from;
    let apart = (from + step * along).distance(low + (high - low) * up);
    if apart > radius {
        return None;
    }
    // The surface is met a little before the nearest point.
    let length = step.length();
    let back = (radius * radius - apart * apart).max(0.0).sqrt();
    Some(if length > 0.0 {
        (along - back / length).max(0.0)
    } else {
        0.0
    })
}

/// The hip's assist: of `bodies` (guid, feet, bounding radius), the one whose aim point is
/// nearest the screen's centre, among those inside the zone there. The zone is `zone`, the
/// tangents of its half-angles across and up the view of a camera at `origin` turned by
/// `rotation`; a point's place in that view is its place on the screen whatever the field of
/// view, so nearest in it is nearest on the screen. None behind the camera.
pub(super) fn hip_pick(
    origin: Vec3,
    rotation: Quat,
    zone: Vec2,
    bodies: impl Iterator<Item = (u64, Vec3, f32)>,
) -> Option<u64> {
    let to_view = rotation.inverse();
    bodies
        .filter_map(|(guid, feet, radius)| {
            let seen = to_view * (body_centre(feet, radius) - origin);
            let depth = -seen.z;
            if depth <= 0.0 {
                return None;
            }
            let at = Vec2::new(seen.x, seen.y) / depth;
            (at.x.abs() <= zone.x && at.y.abs() <= zone.y).then_some((at.length_squared(), guid))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))
        .map(|(_, guid)| guid)
}

/// The enemy a shot that is not aimed goes to: the `lock`, else the hip's pick ([`hip_pick`]) of those
/// `sees` finds in sight, else the WoW target `selected`. Each only when it is one of `bodies` (the
/// enemies within reach). `view` is the camera's place and turn.
fn hip_target(
    lock: Option<u64>,
    selected: Option<u64>,
    view: Option<(Vec3, Quat)>,
    zone: Vec2,
    bodies: &[(u64, Vec3, f32)],
    sees: impl Fn(Vec3) -> bool,
) -> Option<u64> {
    let within = |guid: &u64| bodies.iter().any(|body| body.0 == *guid);
    if let Some(lock) = lock.filter(within) {
        return Some(lock);
    }
    let mut left = bodies.to_vec();
    while let Some(guid) =
        view.and_then(|(origin, rotation)| hip_pick(origin, rotation, zone, left.iter().copied()))
    {
        // Only the one at hand is looked for through the scenery, so a crowd costs little.
        let at = left.iter().position(|body| body.0 == guid)?;
        let (_, feet, radius) = left.swap_remove(at);
        if sees(body_centre(feet, radius)) {
            return Some(guid);
        }
    }
    selected.filter(within)
}

/// Where the camera's line (from `origin` along `dir`) passes the body whose shot starts at
/// `shot_at`: a manually aimed shot is sighted from there, not from the camera behind the body.
fn sight_from(origin: Vec3, dir: Vec3, shot_at: Vec3) -> Vec3 {
    origin + dir * (shot_at - origin).dot(dir).max(0.0)
}

/// Where a shot from `from` toward `toward` passes once it is that far out, at `speed` under
/// `gravity`: under `toward` by its fall.
fn falls_to(from: Vec3, toward: Vec3, speed: f32, gravity: f32) -> Vec3 {
    let secs = from.distance(toward) / speed.max(1.0);
    toward - Vec3::Y * (0.5 * gravity * secs * secs)
}

/// The unit the crosshair is on: of `bodies` (guid, feet, bounding radius), the one the line
/// from `origin` along `dir` (unit length) passes nearest by angle, among those it passes within
/// a body's width plus `assist_degrees` of. None behind the camera.
pub(super) fn crosshair_pick(
    origin: Vec3,
    dir: Vec3,
    assist_degrees: f32,
    bodies: impl Iterator<Item = (u64, Vec3, f32)>,
) -> Option<u64> {
    let assist = assist_degrees.max(0.0).to_radians().tan();
    bodies
        .filter_map(|(guid, feet, radius)| {
            let centre = body_centre(feet, radius);
            let to = centre - origin;
            let along = to.dot(dir);
            if along <= 0.0 {
                return None;
            }
            let off = (to - dir * along).length();
            (off <= radius.max(AIM_BODY_YARDS) + along * assist).then_some((off / along, guid))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)))
        .map(|(_, guid)| guid)
}

/// Live-store name of whether the bow is being aimed (`bool`): written by [`ranged_stance`]
/// each frame, read by the drive (the body on the camera's line, the shoulder camera), the input
/// (a roll goes where the keys point) and the reticle. Not a [`SoulsState`] field, which would be
/// a new layout for a value already held.
pub(super) const AIMING: &str = "souls.aiming";

/// Whether the stance may aim at all: up with no lock, under the free camera with the cursor
/// hidden (with the cursor out there is no screen centre to aim with).
fn may_aim(souls: &SoulsState, er: &ErControls) -> bool {
    souls.ranged && souls.lock.is_none() && er.active() && er.free_camera && er.hides_cursor()
}

/// Whether the crosshair aims the shot: [`may_aim`], and the aim is held ([`AIMING`]).
fn crosshair_aims(souls: &SoulsState, er: &ErControls) -> bool {
    may_aim(souls, er) && benilla_app::live::var(AIMING, false)
}

/// The attach-point ids of the hands (`entities::equipment::attach_id`): the right hand is 1,
/// the left 2.
const HAND_RIGHT: u16 = 1;
const HAND_LEFT: u16 = 2;

/// The hand a ranged weapon hangs in (`0x611e10`): a bow in the left, every other ranged
/// weapon in the right.
fn ranged_hand(ranged: Option<(u8, u8)>) -> u16 {
    if ranged == Some((ITEM_CLASS_WEAPON, BOW)) {
        HAND_LEFT
    } else {
        HAND_RIGHT
    }
}

/// The world point of `unit`'s attachment `attach_id`, posed through its [`BoneAttach`] bone
/// and offset; `None` when the body carries no such point or no pose.
fn attach_point(
    unit: Entity,
    tf: &Transform,
    anchors: &Query<&BoneAttach>,
    poses: &Query<&benilla_world::rig_anim::RigPose>,
    globals: &Query<&GlobalTransform>,
    attach_id: u16,
) -> Option<Vec3> {
    let &(bone, offset) = anchors.get(unit).ok()?.points.get(&attach_id)?;
    let pose = poses.get(unit).ok()?;
    let own;
    // The rig root is the unit itself for a streamed body: its frame comes from `tf`, not the
    // `GlobalTransform` Bevy propagates a frame late (as [`overhead_anchor`] reads it).
    let root = if pose.joints_root == unit {
        own = GlobalTransform::from(*tf);
        &own
    } else {
        globals.get(pose.joints_root).ok()?
    };
    pose.posed_point(root, bone, offset)
}

/// Where a shot starts for the sight and the arrival mark: the ranged weapon's hand point,
/// else the chest above `feet` ([`CHEST_YARDS`]).
fn shot_origin(
    unit: Entity,
    tf: Option<&Transform>,
    anchors: &Query<&BoneAttach>,
    poses: &Query<&benilla_world::rig_anim::RigPose>,
    globals: &Query<&GlobalTransform>,
    ranged: Option<(u8, u8)>,
    feet: Vec3,
) -> Vec3 {
    shot_start(
        tf.and_then(|tf| attach_point(unit, tf, anchors, poses, globals, ranged_hand(ranged))),
        feet,
    )
}

/// [`shot_origin`]'s choice alone: the hand point when the body has it, else the chest.
fn shot_start(hand: Option<Vec3>, feet: Vec3) -> Vec3 {
    hand.unwrap_or(feet + Vec3::Y * CHEST_YARDS)
}

/// The progress of the draw being held at time `t`, 0 to 1; `None` with no draw held.
fn draw_now(t: f32) -> Option<f32> {
    let draw = benilla_app::live::var(DRAW, BowDraw::default());
    let since = draw.since?;
    Some(draw_progress(t - since, draw.full_at - since))
}

/// How far from the centre the reticle's ticks stand for a draw at `progress` (`None`: no
/// draw is held), as a multiple of their gap at a full draw: wide for an undrawn bow, closing
/// in evenly to 1.
fn reticle_spread(progress: Option<f32>) -> f32 {
    progress.map_or(1.0, |progress| {
        1.0 + (RETICLE_SLACK - 1.0) * (1.0 - progress.clamp(0.0, 1.0))
    })
}

/// A homing shot or spell arrives at `at`: marked on the reticle then.
pub(super) fn mark_hit(at: f32) {
    benilla_app::live::with_var::<Vec<f32>, _>(HIT_MARKS, |marks| {
        marks.push(at);
        if marks.len() > 16 {
            marks.remove(0);
        }
    });
}

/// Whether one of the `marks` shows at `t`; the ones past are dropped.
fn hit_shows(marks: &mut Vec<f32>, t: f32) -> bool {
    marks.retain(|at| t < at + HIT_MARK_SECONDS);
    marks.iter().any(|&at| at <= t)
}

/// The world camera as the reticle reads it: its own `Transform` (it has no parent), which is this
/// frame's once `Update` is over. Its `GlobalTransform` is last frame's until it is propagated, and
/// [`RETICLE_YARDS`] from the eye a frame of running is some seven degrees of view: the reticle
/// jumped about the screen of a moving caster (owner, 2026-12-12).
type ReticleCamera<'w, 's> = Query<'w, 's, &'static Transform, With<WorldCamera>>;

/// Where the camera is this frame, for the reticle.
fn reticle_pose(camera: &ReticleCamera) -> Option<Transform> {
    camera.single().ok().copied()
}

/// The reticle's four ticks, `spread` times their gap at a full draw from the centre, and its dot.
fn draw_reticle(
    gizmos: &mut Gizmos,
    centre: Vec3,
    axes: [Vec3; 2],
    spread: f32,
    ticks: Color,
    dot: Color,
) {
    let gap = RETICLE_YARDS * RETICLE_GAP_DEGREES.to_radians().tan();
    let tick = RETICLE_YARDS * RETICLE_TICK_DEGREES.to_radians().tan();
    for axis in axes {
        for side in [1.0, -1.0] {
            let from = centre + axis * (side * gap * spread);
            gizmos.line(from, from + axis * (side * tick), ticks);
        }
        // The dot: a short stroke each way through the centre, longer on an enemy.
        let arm = gap * if dot == ON_TARGET { 0.35 } else { 0.12 };
        gizmos.line(centre - axis * arm, centre + axis * arm, dot);
    }
}

/// The reticle's colours: red on an enemy, green while a release is a perfect one, gold once it is
/// whole.
const ON_TARGET: Color = Color::srgb(1.0, 0.25, 0.2);
const PERFECT: Color = Color::srgb(0.5, 1.0, 0.55);
const WHOLE: Color = Color::srgb(1.0, 0.8, 0.3);
const PLAIN: Color = Color::srgba(1.0, 1.0, 1.0, 0.85);

/// Whether a shot's cycle runs (its draw or its recovery): the drive turns the body to the
/// shot while it does.
pub(super) fn drawing() -> bool {
    let draw = benilla_app::live::var(DRAW, BowDraw::default());
    draw.since.is_some() || draw.loosed.is_some()
}

/// The hip assist zone's half extents, as tangents across and up (`[live] hip_zone_across`,
/// `hip_zone_up`, degrees).
pub(super) fn hip_zone(config: &SoulsConfig) -> Vec2 {
    Vec2::new(
        config
            .live_number("hip_zone_across", HIP_ZONE_ACROSS_DEGREES)
            .to_radians()
            .tan(),
        config
            .live_number("hip_zone_up", HIP_ZONE_UP_DEGREES)
            .to_radians()
            .tan(),
    )
}

/// The attackable units within `reach` yards of `me` (guid, feet, bounding radius), for the
/// picks.
pub(super) fn aim_bodies(
    units: &Units,
    relations: &RelationWorld,
    me: Vec3,
    reach: f32,
) -> Vec<(u64, Vec3, f32)> {
    units
        .iter()
        .filter_map(|(_, guid, store, at)| {
            let feet = at.translation();
            (attackable(relations, guid.0, store) && (feet - me).xz().length() <= reach)
                .then(|| (guid.0, feet, store.0.unit_bounding_radius()))
        })
        .collect()
}

/// The reticle at the screen's centre: four ticks and a dot, red when the shot loosed now
/// would strike an enemy ([`flight_strike`]: its fall and the scenery in its way count), or from
/// the hip has one to home on ([`hip_target`]). It is drawn while the crosshair aims, and while a
/// draw is held from the hip. Aiming, a short bar under the centre is where the shot falls to at
/// the range of what the reticle is on ([`falls_to`]). While a draw is held only the dot is red,
/// and the ticks show the draw: wide for an undrawn bow, closing in as it fills, gold from the share of a draw that is
/// the roll itself ([`BASE_DRAW`]) and bright at a full one. A hit is marked with a cross for a
/// moment, red for the head ([`HitMark`]). Gizmo lines just in front of the camera (the
/// `crosshair` `[live]` switch turns it off).
///
/// A catalyst's spell has it too (owner, 2026-12-12), while it is cast: the ticks close in over the
/// cast time, green while letting go is a perfect release, gold past it, orange once it goes
/// charged, and the dot is red with a unit for it to home on.
///
/// Runs in the late pass, once the camera has its place for the frame ([`ReticleCamera`]).
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn crosshair(
    time: Res<Time>,
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    er: Res<ErControls>,
    souls: Res<SoulsState>,
    player: Res<Player>,
    camera: ReticleCamera,
    aim: (Units, RelationWorld, Res<Selection>),
    me: Query<(Entity, &Wielded, &ObjectStore), With<SelfPlayer>>,
    items: Res<Items>,
    scenery: bolts::Scenery,
    heads: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&benilla_world::rig_anim::RigPose>,
        Query<&OverheadFallback>,
        Query<(), With<crate::entities::mount::MountChild>>,
        Query<&GlobalTransform>,
    ),
    mut gizmos: Gizmos,
) {
    if !souls_on(&view)
        || !config.features.ranged
        || !(souls.ranged || super::catalyst::wielded())
        || !config.live_flag("crosshair", true)
    {
        return;
    }
    let Some(cam) = reticle_pose(&camera) else {
        return;
    };
    let t = time.elapsed_secs();
    let (origin, dir) = (cam.translation, *cam.forward());
    let centre = origin + dir * RETICLE_YARDS;
    let (right, up) = (*cam.right(), *cam.up());
    // A hit: a cross through the centre, whatever else is drawn.
    let mark = benilla_app::live::var(HIT_MARK, HitMark::default());
    let arrived = !benilla_app::live::var(HIT_MARKS, Vec::<f32>::new()).is_empty()
        && benilla_app::live::with_var::<Vec<f32>, _>(HIT_MARKS, |marks| hit_shows(marks, t));
    let struck = mark
        .at
        .is_some_and(|at| (at..at + HIT_MARK_SECONDS).contains(&t));
    if struck || arrived {
        let colour = if struck && mark.head {
            Color::srgb(1.0, 0.25, 0.2)
        } else {
            Color::WHITE
        };
        let reach = RETICLE_YARDS
            * (RETICLE_GAP_DEGREES + RETICLE_TICK_DEGREES)
                .to_radians()
                .tan();
        for diagonal in [right + up, right - up] {
            let arm = diagonal.normalize_or_zero() * reach;
            gizmos.line(centre + arm * 0.35, centre + arm, colour);
            gizmos.line(centre - arm * 0.35, centre - arm, colour);
        }
    }
    // A perfect release: a green diamond that opens from the reticle.
    let perfect = super::bow_art::since_perfect(t) / PERFECT_MARK_SECONDS;
    if (0.0..1.0).contains(&perfect) {
        let reach = RETICLE_YARDS * RETICLE_TICK_DEGREES.to_radians().tan() * (1.0 + 2.0 * perfect);
        let colour = PERFECT.with_alpha(1.0 - perfect);
        let points = [right, up, -right, -up].map(|axis| centre + axis * reach);
        for i in 0..4 {
            gizmos.line(points[i], points[(i + 1) % 4], colour);
        }
    }
    if let Some((part, fill, homes)) = super::catalyst::charge(t) {
        use super::cast_action::Fill;
        let ticks = match fill {
            Fill::Building => PLAIN,
            Fill::Perfect => PERFECT,
            Fill::Whole => WHOLE,
            Fill::Charged => Color::srgb(1.0, 0.5, 0.15),
        };
        let dot = if homes { ON_TARGET } else { ticks };
        let spread = reticle_spread(Some(part));
        draw_reticle(&mut gizmos, centre, [right, up], spread, ticks, dot);
        return;
    }
    if !souls.ranged {
        return;
    }
    let aiming = crosshair_aims(&souls, &er);
    let progress = draw_now(t);
    if !aiming && progress.is_none() {
        return;
    }
    // Red when the shot, loosed now, would strike an enemy; else the draw's colour. The shot is
    // sighted as it would fly ([`flight_strike`]): sent where [`ranged_stance`] sends it, at
    // its own speed and under its own gravity, and stopped by the scenery in its way. Before
    // 2026-12-07 the reticle went red on the unit under the camera's line, which an arrow
    // falls short of at range (some 14 yards at 175) and which may stand behind a wall.
    let (units, relations, selection) = aim;
    let (transforms, attach, poses, fallbacks, mounts, globals) = heads;
    // The shot starts at the ranged hand, the chest when the body carries no such point,
    // not at the camera: [`shot_origin`].
    let hand = me
        .single()
        .ok()
        .map_or(player.pos + Vec3::Y * CHEST_YARDS, |(unit, wielded, _)| {
            shot_origin(
                unit,
                transforms.get(unit).ok(),
                &attach,
                &poses,
                &globals,
                wielded.ranged,
                player.pos,
            )
        });
    let base = config.live_number("shot_range", RANGE_YARDS);
    let on_target = if aiming {
        let reach = base * AIM_RANGE_FACTOR;
        let thick = config.live_number("shot_body", SHOT_BODY_YARDS);
        // Sighted as [`ranged_stance`] sends it: to a point on the camera's own line. Until
        // 2026-12-12 it was a line beside that one, through the hand, and the red was off by as
        // much.
        let from = sight_from(origin, dir, hand);
        let bodies = aim_bodies(&units, &relations, player.pos, reach);
        let body_at = crosshair_pick(
            origin,
            dir,
            config.live_number("aim_assist", AIM_ASSIST_DEGREES),
            bodies.iter().copied(),
        )
        .and_then(|guid| bodies.iter().find(|body| body.0 == guid))
        .map(|&(_, feet, radius)| (body_centre(feet, radius) - from).dot(dir));
        let scenery_at = scenery
            .first_hit(from, from + dir * reach, 0.05, 0.0)
            .map(|point| point.distance(from));
        let toward = aim_toward(from, dir, reach, [scenery_at, body_at]);
        let (speed, gravity) = me.single().map_or((90.0, 0.0), |(_, wielded, store)| {
            launch(
                &config,
                wielded.ranged,
                store,
                &items,
                progress.unwrap_or(0.0),
            )
        });
        // Where it falls to, at the range of what the reticle is on.
        if (scenery_at.is_some() || body_at.is_some()) && gravity > 0.0 {
            let to = falls_to(hand, toward, speed, gravity) - origin;
            let mark = origin + to * (RETICLE_YARDS / to.dot(dir).max(0.01));
            if mark.distance(centre) > RETICLE_YARDS * FALL_MARK_DEGREES.to_radians().tan() {
                let arm = right * (RETICLE_YARDS * RETICLE_GAP_DEGREES.to_radians().tan() * 0.6);
                gizmos.line(mark - arm, mark + arm, PLAIN);
            }
        }
        // The bodies as the flight strikes them: upright capsules, feet to overhead anchor.
        let capsules: Vec<(Vec3, f32, f32)> = units
            .iter()
            .filter(|(_, guid, store, _)| attackable(&relations, guid.0, store))
            .filter_map(|(unit, _, store, at)| {
                let feet = at.translation();
                if (feet - player.pos).xz().length() > reach {
                    return None;
                }
                let top = transforms.get(unit).ok().map(|tf| {
                    overhead_anchor(unit, tf, &attach, &poses, &fallbacks, &globals, &mounts)
                })?;
                let radius = store.0.unit_bounding_radius().max(thick);
                Some((feet, top.y - feet.y, radius))
            })
            .collect();
        flight_strike(hand, toward, speed, gravity, reach, &capsules).is_some_and(|(_, path)| {
            path.windows(2).enumerate().all(|(leg, ends)| {
                let start_slack = if leg == 0 { 0.05 } else { 0.0 };
                scenery
                    .first_hit(ends[0], ends[1], start_slack, 0.0)
                    .is_none()
            })
        })
    } else {
        let guid_of = |entity: Entity| units.get(entity).ok().map(|(_, guid, ..)| guid.0);
        let bodies = aim_bodies(&units, &relations, player.pos, base);
        let sees = |centre: Vec3| scenery.struck(hand, centre).is_none();
        hip_target(
            souls.lock.and_then(guid_of),
            selection.target.and_then(guid_of),
            Some((origin, cam.rotation)),
            hip_zone(&config),
            &bodies,
            sees,
        )
        .and_then(|guid| bodies.iter().find(|body| body.0 == guid))
        .is_some_and(|&(_, feet, radius)| sees(body_centre(feet, radius)))
    };
    let draw = benilla_app::live::var(DRAW, BowDraw::default());
    let perfect = super::bow_art::current().id == 0 && perfect_at(&draw, t);
    let colour = match progress {
        _ if perfect => PERFECT,
        None if on_target => ON_TARGET,
        Some(progress) if progress >= 1.0 => Color::srgb(1.0, 0.95, 0.55),
        Some(progress) if progress >= BASE_DRAW => WHOLE,
        _ => PLAIN,
    };
    let dot = if on_target { ON_TARGET } else { colour };
    let spread = reticle_spread(progress);
    draw_reticle(&mut gizmos, centre, [right, up], spread, colour, dot);
}

/// The spell that shoots `ranged` (its `(class, subclass)`) for a character of `class`, or `None`
/// for anything that is not a ranged weapon.
pub(super) fn shot_spell(ranged: Option<(u8, u8)>, class: Option<u8>) -> Option<u32> {
    let (item_class, subclass) = ranged?;
    if item_class != ITEM_CLASS_WEAPON {
        return None;
    }
    match subclass {
        WAND => Some(SPELL_WAND_SHOOT),
        THROWN => Some(SPELL_THROW),
        BOW | GUN | CROSSBOW if class == Some(CLASS_HUNTER) => Some(SPELL_AUTO_SHOT),
        BOW | GUN | CROSSBOW => Some(SPELL_SHOOT),
        _ => None,
    }
}

/// The stance key, the stance's upkeep and the shots.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn ranged_stance(
    raw: (
        Res<ButtonInput<KeyCode>>,
        Res<ButtonInput<MouseButton>>,
        Res<UiKeyboardCapture>,
        Res<ErControls>,
        Res<Time>,
    ),
    view: Res<CombatModeView>,
    config: Res<SoulsConfig>,
    kit: Res<PlayerKit>,
    profiles: Res<CombatProfiles>,
    player: Res<Player>,
    cams: (
        Query<&FlyCam>,
        Query<&GlobalTransform, With<WorldCamera>>,
        bolts::Scenery,
    ),
    rig: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&benilla_world::rig_anim::RigPose>,
        Query<&GlobalTransform>,
    ),
    me: Query<
        (
            Entity,
            &Wielded,
            &ObjectStore,
            Option<&AnimDriver>,
            Option<&ModelAnimations>,
        ),
        With<SelfPlayer>,
    >,
    aim: (Units, RelationWorld, Res<Selection>),
    net: Option<Res<NetCommands>>,
    mut link: ResMut<SoulsLink>,
    anim: (
        MessageWriter<ActionAnim>,
        ResMut<PlaySeq>,
        Commands,
        Res<Items>,
    ),
    mut playback: ResMut<CombatPlaybackState>,
    mut souls: ResMut<SoulsState>,
    mut last_shot: Local<f32>,
) {
    let (keys, mouse, capture, er, time) = raw;
    let (cams, world_camera, scenery) = cams;
    let (mut actions, mut play_seq, mut commands, items) = anim;
    let send = |command: ClientCommand| {
        if let Some(net) = net.as_deref() {
            if net.0.send(command).is_err() {
                warn!("souls ranged: the network thread is gone");
            }
        }
    };
    let Ok((entity, wielded, store, driver, anims)) = me.single() else {
        return;
    };
    let spell = shot_spell(wielded.ranged, store.0.unit_class());
    // From the saddle of a ground mount it shoots as on foot.
    let mounted = store.0.unit_mount_display_id() != 0 && !super::riding::riding();
    let usable = souls_on(&view) && config.features.ranged && spell.is_some() && !mounted;
    if !usable {
        benilla_app::live::set_var(AIMING, false);
        bolts::pace_draw(None, 1.0);
        bolts::pace_wand(None, 1.0);
        if souls.ranged {
            end_draw(&mut commands, entity, time.elapsed_secs());
            souls.ranged = false;
            info!("souls ranged: stance dropped");
            if souls_on(&view) {
                send(ClientCommand::SetSheathed {
                    state: SHEATH_MELEE,
                });
            }
        }
        return;
    }
    let input = KeyRead::new(&keys, &mouse, &capture, &er).without_chords(&config);
    if input.just_pressed(config.binds.ranged) {
        souls.ranged = !souls.ranged;
        let state = if souls.ranged {
            SHEATH_RANGED
        } else {
            SHEATH_MELEE
        };
        info!(
            "souls ranged: {}",
            if souls.ranged { "drawn" } else { "put away" }
        );
        send(ClientCommand::SetSheathed { state });
        end_draw(&mut commands, entity, time.elapsed_secs());
        return;
    }
    // The aim: the guard bind held (the guard itself is off in the stance), or always with the
    // `aim_hold` switch off.
    let aiming = may_aim(&souls, &er)
        && (input.down(config.binds.guard) || !config.live_flag("aim_hold", true));
    benilla_app::live::set_var(AIMING, aiming);
    let Some(spell) = spell.filter(|_| souls.ranged) else {
        bolts::pace_draw(None, 1.0);
        bolts::pace_wand(None, 1.0);
        super::bow_art::clear();
        return;
    };
    // The dead and the ghosts shoot nothing, and a draw held at the death is given up: its
    // button let go would have loosed an arrow from the corpse.
    if store.0.unit_health().is_some_and(|health| health == 0) || store.0.player_is_ghost() {
        bolts::pace_draw(None, 1.0);
        bolts::pace_wand(None, 1.0);
        if drawing() {
            end_draw(&mut commands, entity, time.elapsed_secs());
        }
        return;
    }
    let t = time.elapsed_secs();
    let level = store.0.unit_level().unwrap_or(1);
    let wand = wielded.ranged == Some((ITEM_CLASS_WEAPON, WAND));
    let wand_bolt = bolts::wand_bolt(super::er_fx::wand_school(&store.0, &items));
    if !wand {
        // Put away mid-wind-up: its glow goes with it.
        super::catalyst::wand_unglow(&mut commands, entity, false);
    }
    // A wand's bolt follows Intelligence against the level's: this share of its speed.
    let wand_scale = wand_speed(
        store.0.unit_stat(STAT_INTELLECT).unwrap_or(0),
        level,
        config.live_number("wand_speed_span", WAND_SPEED_SPAN),
    );
    // The script's shot while its link is up; else the stock spell. A wand's with the
    // `wand_script` switch on.
    let scripted = link.reporting() && (!wand || config.live_flag("wand_script", true));
    // The stock Shoot's bolt is flown by the core at the spell's own speed: paced there.
    if wand && !scripted {
        bolts::pace_wand(Some(entity), wand_scale);
    } else {
        bolts::pace_wand(None, 1.0);
    }
    let pace = if scripted {
        shot_pace(
            store.0.unit_ranged_attack_time(),
            config.live_number("shot_pace", SHOT_PACE),
        )
    } else {
        SHOT_INTERVAL_SECONDS
    };
    // The shot's stamina, scaled like the kit's own costs.
    let scale = if current_kit(&kit, &profiles).is_some() {
        STAMINA_SCALE.unsigned_abs()
    } else {
        1
    };
    let cost = SHOT_POINTS.saturating_mul(scale);
    let light = config.binds.light;
    // The script's shot is a whole cycle: the press begins the draw, the Load clip plays out, a
    // held button holds it, the release looses it at the strength it reached, and the fire clip
    // plays out before another may begin. The stock spell is a press, as it was.
    let mut drawn: Option<f32> = None;
    // How long after the release the fire clip lets the arrow go, seconds, when that is known.
    let mut release_in: Option<f32> = None;
    // The Art the shot is of (0 none), and whether it left right at its full draw.
    let mut loosed_art = 0;
    let mut perfect = false;
    let cycle = benilla_app::live::var(DRAW, BowDraw::default());
    if !scripted {
        bolts::pace_draw(None, 1.0);
        if cycle.since.is_some() || cycle.loosed.is_some() {
            // The link dropped mid-cycle: a draw left standing would loose itself later.
            end_draw(&mut commands, entity, time.elapsed_secs());
        }
    }
    if scripted {
        let clips = draw_clips(wielded.ranged);
        // Attack speed: the weapon's own delay over its attack time now, the rate of all three
        // clips. `[live]` `shot_haste_share` (1: all of it).
        let delay_ms = store
            .0
            .player_visible_item_entry(RANGED_SLOT)
            .and_then(|entry| items.template(entry, 0, Ask::Read))
            .map(|template| template.delay_ms);
        let own_rate = shot_rate(
            delay_ms,
            store.0.unit_ranged_attack_time(),
            config.live_number("shot_haste_share", 1.0),
        );
        // A Barrage's draws, and one out of a roll, run faster from their start to their recovery.
        let boost = if wand {
            1.0
        } else {
            super::bow_art::boost_now()
        };
        let rate = own_rate * boost;
        bolts::pace_draw(Some(entity), rate);
        let offered = super::bow_art::art_of(wielded.ranged, delay_ms);
        super::bow_art::offer(offered);
        let skill_key = config.live_key("skill", super::config::SKILL_KEY);
        // The server looses no Art from the saddle.
        let skill_press =
            offered != 0 && !super::riding::riding() && input.key_just_pressed(skill_key);
        // A bow with Elden Ring's clips in the bake shows those.
        let er_bow = (wielded.ranged == Some((ITEM_CLASS_WEAPON, BOW))
            && config.features.retarget
            && config.features.retarget_locomotion
            && config.live_flag("er_bow", true))
        .then(|| super::bow_motion::bow_set(delay_ms.unwrap_or(u32::MAX)))
        .filter(|set| super::bow_motion::baked(set));
        super::bow_motion::with(|bow| bow.arm(er_bow));
        let shows = |anim: u16| {
            driver.is_some_and(|driver| {
                let (base, overlay) = driver.playing();
                base == Some(anim) || overlay == Some(anim)
            })
        };
        // A kit action (the roll) took the body. A cast's recovery gives it back from its next-cast
        // frame, a roll's from the frame a swing may follow on.
        let mut rolled_out = false;
        let acting = current_kit(&kit, &profiles)
            .and_then(|kit| super::running_action(kit, &playback))
            .is_some_and(|(_, action, frame)| {
                if action.kind == ActionKind::Dodge {
                    rolled_out = action.cancel.light.is_some_and(|from| frame >= from);
                    return !rolled_out;
                }
                !super::cast_action::is_cast_row(&action.name)
                    || !super::cast_action::current().open(t)
            });
        // An Art the server refused, or a roll took: no more of its shots.
        let art = super::bow_art::current();
        if art.refused || (art.id != 0 && acting) {
            if !art.refused {
                link.art("end");
            }
            end_draw(&mut commands, entity, t);
            return;
        }
        // A volley's next shot, its last one loosed.
        let volley = super::bow_art::volley(art.id) && cycle.since.is_none() && !wand;
        let mut play = |anim_id: u16| {
            actions.write(ActionAnim {
                entity,
                contact_in: None,
                anim_id,
                seq: play_seq.next(),
            });
        };
        let mut draw = cycle;
        // A press in the recovery is kept, so a chain of shots runs at the weapon's own pace. A
        // wand's recovery and an Elden Ring bow's end at their time, any other's with its clip.
        let press = input.just_pressed(light) || skill_press;
        if press && draw.since.is_none() {
            super::bow_art::ask(skill_press);
        }
        let begins = if volley {
            (draw.loosed.is_none() || t >= draw.over_at) && !super::catalyst::casting()
        } else {
            let idle = draw.since.is_none();
            let timed = wand || er_bow.is_some();
            let recovering = draw.loosed.is_some() && (!timed || t < draw.over_at);
            let free = idle
                && !recovering
                && !acting
                && t - *last_shot >= pace
                && !super::catalyst::casting();
            let wished = benilla_app::live::var(SHOT_WISH, None::<f32>);
            let pressed = idle && press;
            let (begins, wish) = super::input::kept_cast(pressed, free, wished, t);
            if wish != wished {
                benilla_app::live::set_var(SHOT_WISH, wish);
            }
            begins
        };
        // The recovery: over when the driver stops showing the fire clip (it ran out, or a roll
        // or another clip took its place), when it never showed it, or at the deadline.
        if let Some(loosed) = draw.loosed {
            let over = if volley {
                begins
            } else if wand {
                acting || t >= draw.over_at
            } else if er_bow.is_some() {
                // The next draw may begin before a dodge may.
                acting || begins || t >= draw.cancel_at.max(draw.over_at)
            } else {
                let showing = clips.is_some_and(|(.., fire)| shows(fire));
                draw.shown |= showing;
                acting
                    || (draw.shown && !showing)
                    || (!draw.shown && t - loosed > CLIP_START_GRACE_SECONDS)
                    || t >= draw.over_at
            };
            if !over {
                benilla_app::live::set_var(DRAW, draw);
                return;
            }
            draw = BowDraw::default();
            benilla_app::live::set_var(DRAW, draw.clone());
            if acting {
                super::bow_motion::with(|bow| bow.give_up(t));
            }
        }
        if wand {
            // A wand winds up as a bow draws (owner, 2026-12-10): the press raises it, a held light
            // keeps it at the ready, and letting go once it is wound up casts. The motion
            // ([`super::cast_action`]) says when the bolt leaves and when the next shot may begin.
            let Some(_) = draw.since else {
                if !begins {
                    return;
                }
                if playback
                    .engine
                    .as_ref()
                    .is_some_and(|engine| engine.stamina() < cost)
                {
                    souls.refused_until = t + REFUSAL_FLASH_SECONDS;
                    return;
                }
                let windup = config.live_number("wand_windup", WAND_WINDUP_SECONDS) / rate;
                benilla_app::live::set_var(
                    DRAW,
                    BowDraw {
                        since: Some(t),
                        full_at: t + windup,
                        ..default()
                    },
                );
                super::catalyst::wand_windup(t, windup);
                // Its bolt's glow at the hand; the Elden Ring cast motion's cues have their own.
                if !benilla_app::live::var(bolts::ER_FX_BOLTS, false) {
                    super::catalyst::wand_glow(&mut commands, entity, wand_bolt);
                }
                return;
            };
            // A bow's draw held when the wand took its place, or a wind-up a roll ended: given up.
            if acting || !super::catalyst::wand_winding() {
                end_draw(&mut commands, entity, time.elapsed_secs());
                return;
            }
            draw.let_go |= !input.down(light);
            if t < draw.full_at || !draw.let_go {
                benilla_app::live::set_var(DRAW, draw);
                return;
            }
            let Some((release, next)) = super::catalyst::wand_loose(t) else {
                end_draw(&mut commands, entity, t);
                return;
            };
            super::catalyst::wand_unglow(&mut commands, entity, true);
            release_in = Some(release);
            benilla_app::live::set_var(
                DRAW,
                BowDraw {
                    loosed: Some(t),
                    cancel_at: t + next,
                    over_at: t + next,
                    ..default()
                },
            );
            drawn = Some(1.0);
        } else {
            let load_length = clips
                .and_then(|(load, ..)| clip_times(anims, load))
                .map_or(CLIP_FALLBACK_SECONDS, |(length, _)| length);
            let load_secs = load_length / rate;
            let Some(since) = draw.since else {
                if !begins {
                    return;
                }
                if !volley
                    && playback
                        .engine
                        .as_ref()
                        .is_some_and(|engine| engine.stamina() < cost)
                {
                    souls.refused_until = t + REFUSAL_FLASH_SECONDS;
                    return;
                }
                let art = if volley {
                    art
                } else {
                    super::bow_art::begin(offered)
                };
                if art.id != 0 && !volley {
                    info!("souls ranged: {}", super::bow_art::name(art.id));
                    link.art(super::bow_art::name(art.id));
                }
                let boost = super::bow_art::start_draw(art.id, load_length, own_rate, t);
                let rate = own_rate * boost;
                bolts::pace_draw(Some(entity), rate);
                let load_secs = load_length / rate;
                // The rest of the roll makes way.
                if rolled_out {
                    let now = playback.ticks_at();
                    if let Some(engine) = playback.engine.as_mut() {
                        if let Err(error) = engine.release(now) {
                            warn!("souls ranged: the roll could not be ended: {error}");
                        }
                    }
                }
                benilla_app::live::set_var(
                    DRAW,
                    BowDraw {
                        since: Some(t),
                        hold_at: t + HOLD_CLIP_SECONDS,
                        full_at: t + config.live_number("full_draw_seconds", FULL_DRAW_SECONDS)
                            / rate,
                        ..default()
                    },
                );
                super::bow_motion::with(|bow| bow.draw(t, t + load_secs, rate));
                // The Load plays over the hold, which takes the pose when it ends.
                if let Some((load, hold, _)) = clips {
                    play(load);
                    bolts::hold_draw(&mut commands, entity, hold);
                }
                // The weapon's own pull (a bow's creak, a gun's cock).
                bolts::shot_sound(&mut commands, entity, bolts::ShotSound::Draw);
                if wielded.ranged == Some((ITEM_CLASS_WEAPON, BOW)) {
                    bolts::nock(&mut commands, entity, &store.0, &items);
                }
                return;
            };
            // A roll during the draw gives it up: no arrow.
            if acting {
                end_draw(&mut commands, entity, time.elapsed_secs());
                return;
            }
            // The draw is complete when the Load clip has run out: the driver showed it and shows it
            // no more, or its own length has passed.
            if draw.ready.is_none() {
                let showing = clips.is_some_and(|(load, ..)| shows(load));
                draw.shown |= showing;
                // Elden Ring's draw is timed to the clip's length, so it needs no such wait.
                let slack = if draw.shown && er_bow.is_none() {
                    PHASE_SLACK_SECONDS
                } else {
                    0.0
                };
                // A flinch in the Load's place does not finish it either.
                let ran_out = er_bow.is_none() && draw.shown && !showing;
                if ran_out || t - since >= load_secs + slack {
                    draw.ready = Some(t);
                }
            }
            // The draw as it stood with the button still held.
            let held = draw.clone();
            draw.let_go |= match art.id {
                id if super::bow_art::volley(id) => true,
                super::bow_art::MIGHTY => t >= draw.full_at && !input.raw_down(skill_key),
                _ => !input.down(light),
            };
            if t >= draw.hold_at {
                if let Some((_, hold, _)) = clips {
                    bolts::hold_draw(&mut commands, entity, hold);
                }
                draw.hold_at = t + HOLD_CLIP_SECONDS;
            }
            if draw.ready.is_none() || !draw.let_go {
                benilla_app::live::set_var(DRAW, draw);
                return;
            }
            // Loosed: the fire clip plays whether or not anything is there to hit, its release key
            // takes the arrow off the string and sends the one arrow off, and the recovery runs.
            loosed_art = art.id;
            let more = super::bow_art::take() > 0;
            // The hurry of a volley, or of a draw out of a roll, ends with its last arrow.
            let fire_rate = if more {
                rate
            } else {
                super::bow_art::settle();
                bolts::pace_draw(Some(entity), own_rate);
                own_rate
            };
            let fire_times = clips.and_then(|(.., fire)| clip_times(anims, fire));
            // The arrow leaves at the clip's release key; a clip without one lets it go as it
            // ends (`entities::missile`).
            release_in = fire_times.map(|(length, release)| {
                release.map_or(length, |at| at.clamp(0.0, length)) / fire_rate
            });
            let (length, release) = fire_times.unwrap_or((CLIP_FALLBACK_SECONDS, None));
            let cancel_from = dodge_cancel_from(
                length,
                release,
                config.live_number("dodge_cancel_shot", DODGE_CANCEL_SHOT),
            );
            let (over_at, cancel_at) = match er_bow {
                // Elden Ring's release begins as the arrow leaves.
                Some(set) => {
                    let leaves = t + release_in.unwrap_or(0.0);
                    super::bow_motion::with(|bow| bow.loose(leaves, fire_rate));
                    set.recovery(leaves, fire_rate)
                }
                None => (
                    t + length / fire_rate + PHASE_SLACK_SECONDS,
                    t + cancel_from / fire_rate,
                ),
            };
            // More of a volley to come: the next draw begins as soon as this shot is gone.
            let (over_at, cancel_at) = if more {
                let next = t + release_in.unwrap_or(0.0) + super::bow_art::VOLLEY_GAP_SECONDS;
                (next, next)
            } else {
                (over_at, cancel_at)
            };
            benilla_app::live::set_var(
                DRAW,
                BowDraw {
                    loosed: Some(t),
                    cancel_at,
                    over_at,
                    ..default()
                },
            );
            bolts::release_draw(&mut commands, entity);
            if let Some((.., fire)) = clips {
                play(fire);
            }
            // The weapon's own release (the bowstring, the gunshot).
            bolts::shot_sound(&mut commands, entity, bolts::ShotSound::Loose);
            // The strength counts from the press, the draw's own clip included, at the
            // weapon's attack speed (which that clip plays at).
            drawn = Some(if super::bow_art::volley(loosed_art) {
                BASE_DRAW
            } else {
                draw_progress(
                    (t - since) * rate,
                    config.live_number("full_draw_seconds", FULL_DRAW_SECONDS),
                )
            });
            perfect = loosed_art == 0 && perfect_at(&held, t);
            if perfect {
                drawn = Some(1.0);
                super::bow_art::mark_perfect(t);
            }
        }
    } else if !input.just_pressed(light) || t - *last_shot < pace || super::catalyst::casting() {
        return;
    }
    let (units, relations, selection) = aim;
    let camera = world_camera.single().ok();
    // Where the shot starts: the ranged hand, the chest when the body carries no such point.
    let (transforms, anchors, poses, globals) = rig;
    let shot_at =
        me.single()
            .ok()
            .map_or(player.pos + Vec3::Y * CHEST_YARDS, |(unit, wielded, ..)| {
                shot_origin(
                    unit,
                    transforms.get(unit).ok(),
                    &anchors,
                    &poses,
                    &globals,
                    wielded.ranged,
                    player.pos,
                )
            });
    // Manual aim reaches past the weapon's base range; the hip and a chosen enemy do not.
    let aimed = crosshair_aims(&souls, &er);
    let base = config.live_number("shot_range", RANGE_YARDS);
    let reach = if aimed { base * AIM_RANGE_FACTOR } else { base };
    let bodies = aim_bodies(&units, &relations, player.pos, reach);
    let target = if aimed {
        // The crosshair aims alone.
        camera.and_then(|cam| {
            crosshair_pick(
                cam.translation(),
                *cam.forward(),
                config.live_number("aim_assist", AIM_ASSIST_DEGREES),
                bodies.iter().copied(),
            )
        })
    } else {
        let guid_of = |entity: Entity| units.get(entity).ok().map(|(_, guid, ..)| guid.0);
        hip_target(
            souls.lock.and_then(guid_of),
            selection.target.and_then(guid_of),
            camera.map(|cam| (cam.translation(), cam.rotation())),
            hip_zone(&config),
            &bodies,
            |centre| scenery.struck(shot_at, centre).is_none(),
        )
    };
    let Some(strength) = drawn else {
        // The stock spell needs a unit.
        let Some(target) = target else {
            info!("souls ranged: nothing to shoot");
            return;
        };
        let now = playback.ticks_at();
        if let Some(engine) = playback.engine.as_mut() {
            let stamina = engine.stamina();
            if stamina < cost {
                souls.refused_until = t + REFUSAL_FLASH_SECONDS;
                return;
            }
            engine.set_stamina(stamina - cost, now);
        }
        *last_shot = t;
        info!("souls ranged: shot {spell} at {target:#x}");
        send(ClientCommand::CastSpell {
            spell_id: spell,
            target: Some(target),
            trace: None,
        });
        return;
    };
    // The script's shot: an arrow is loosed whether or not anything is there to take it. The
    // press that began the cycle found the stamina for it; by now the fire clip is playing, so
    // the shot goes and takes what is left (refused here, the bow let go and loosed nothing).
    let now = playback.ticks_at();
    let cost = if super::bow_art::volley(loosed_art) {
        cost / 2
    } else {
        cost
    };
    if let Some(engine) = playback.engine.as_mut() {
        let stamina = engine.stamina();
        engine.set_stamina(stamina.saturating_sub(cost), now);
    }
    *last_shot = t;
    // What flies: its launch speed and its gravity, and what it looks like.
    let (speed, gravity) = launch(&config, wielded.ranged, store, &items, strength);
    let (speed, gravity) = if loosed_art == super::bow_art::MIGHTY {
        let (faster, fall) = super::bow_art::MIGHTY_FLIGHT;
        (speed * faster, gravity * fall)
    } else {
        (speed, gravity)
    };
    let display = match wielded.ranged {
        Some((_, THROWN)) => bolts::thrown_display(&store.0, &items),
        Some((_, GUN)) => Some(bolts::bullet_display(&store.0, &items)),
        _ => Some(bolts::arrow_display(&store.0, &items)),
    };
    // A wand casts its school's bolt; everything else flies its ammunition.
    let fly = |commands: &mut Commands, aim: bolts::ArrowAim, token: u32| {
        if wand {
            // With `er_wand_bolts` on, its Elden Ring spell's bullet rides the bolt, whose own
            // model then flies unseen.
            let spell = super::er_fx::wand_spell(&store.0, &items);
            super::er_fx::fly_bolt(spell, aim, token, speed, release_in.unwrap_or(0.0));
            bolts::fly_wand_bolt(
                commands,
                entity,
                wand_bolt,
                aim,
                speed,
                token,
                release_in.unwrap_or(0.0),
                // The cast motion is the look; the stock clip only where there is none.
                !config.features.retarget,
            );
        } else {
            bolts::fly_arrow(commands, entity, display, aim, speed, token, spell);
        }
    };
    // An arrow or a bolt stays where it strikes. A bullet and a wand's bolt leave nothing, and
    // a thrown weapon's model tumbles for as long as it is shown.
    let sticks = matches!(wielded.ranged, Some((ITEM_CLASS_WEAPON, BOW | CROSSBOW)))
        && config.live_flag("arrows_stick", true);
    benilla_app::live::set_var(bolts::ARROW_STICKS, sticks);
    // An unguided flight toward a point, for at most the reach ([`arrow_flight`] flies it).
    let loose_toward = |commands: &mut Commands, toward: Vec3| {
        // It lands with the stock shot's impact, the weapon's own hit sound; a wand's with its
        // bolt's.
        let token = claim_arrow(bolts::Arrow {
            born: t,
            toward,
            speed,
            gravity,
            reach,
            impact: if wand { wand_bolt } else { spell },
            sticks,
            ..default()
        });
        fly(commands, bolts::ArrowAim::Point(toward), token);
        // The flight's token names the shot to the script too (`LOOSE`, then `ARROW`).
        token
    };
    // Manual aim is unguided: the arrow leaves toward the point the reticle is on (the first
    // scenery or enemy body on the camera's line, else the end of the reach) and flies its own
    // way from there.
    if let Some(cam) = camera.filter(|_| aimed) {
        let (origin, dir) = (cam.translation(), *cam.forward());
        let from = sight_from(origin, dir, shot_at);
        let far = from + dir * reach;
        let scenery_at = scenery
            .first_hit(from, far, 0.05, 0.0)
            .map(|point| point.distance(from));
        let body_at = target
            .and_then(|guid| bodies.iter().find(|body| body.0 == guid))
            .map(|&(_, feet, radius)| (body_centre(feet, radius) - from).dot(dir));
        let toward = aim_toward(from, dir, reach, [scenery_at, body_at]);
        let token = loose_toward(&mut commands, toward);
        info!("souls ranged: loosed along the aim, drawn {strength:.2}, {speed:.0} yd/s");
        link.loose(strength, token, perfect);
        return;
    }
    // A chosen enemy or the hip's pick, in sight: the arrow homes on the unit.
    let body = target.and_then(|guid| {
        let (unit, ..) = units.iter().find(|(_, id, ..)| id.0 == guid)?;
        let &(_, feet, radius) = bodies.iter().find(|body| body.0 == guid)?;
        Some((unit, guid, body_centre(feet, radius)))
    });
    if let Some((unit, guid, centre)) = body {
        if scenery.struck(shot_at, centre).is_none() {
            fly(&mut commands, bolts::ArrowAim::Unit(unit), 0);
            // It homes, so it lands: marked on the reticle when its flight is over, which
            // begins when the fire clip lets the arrow go.
            let release = release_in.unwrap_or(RELEASE_GUESS_SECONDS);
            mark_hit(t + release + shot_at.distance(centre) / speed);
            info!("souls ranged: shot at {guid:#x}, drawn {strength:.2}, {speed:.0} yd/s");
            link.shot(guid, strength, false, false, speed, release_in, perfect);
            return;
        }
    }
    // Nothing to home on: scenery stands before the unit, or the hip found none. The arrow is
    // loosed unguided, at that unit or level along the camera's line, and strikes what is in its
    // way (and so can stay there).
    let toward = match body {
        Some((.., centre)) => centre,
        None => {
            let yaw = match cams.single() {
                Ok(cam) if er.free_camera => cam.yaw(),
                _ => player.facing(),
            };
            shot_at + yaw_dir(yaw) * reach
        }
    };
    let token = loose_toward(&mut commands, toward);
    info!(
        "souls ranged: an arrow loosed at {}, drawn {strength:.2}",
        if body.is_some() {
            "scenery in the way"
        } else {
            "nothing"
        }
    );
    link.loose(strength, token, perfect);
}

/// Put `arrow` in the air: a free slot, else the one whose arrow has been out longest, and a new
/// token for it, which it is given and which is returned. [`arrow_flight`] flies it.
pub(super) fn claim_arrow(arrow: bolts::Arrow) -> u32 {
    let slot = (0..bolts::ARROW_SLOTS)
        .map(|slot| {
            let arrow = benilla_app::live::var(&bolts::arrow_key(slot), bolts::Arrow::default());
            (arrow.token != 0, arrow.born, slot)
        })
        .min_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)))
        .map_or(0, |(.., slot)| slot);
    let count = benilla_app::live::var(ARROW_COUNT, 0_u32).wrapping_add(1);
    benilla_app::live::set_var(ARROW_COUNT, count);
    let token = bolts::arrow_token(slot, count);
    benilla_app::live::set_var(&bolts::arrow_key(slot), bolts::Arrow { token, ..arrow });
    token
}

/// The unguided arrows in flight ([`bolts::Arrow`], one a slot). Each waits for the bow to let
/// it go (the mover says where), leaves toward the point the reticle was on, and is stepped
/// under its gravity. The first thing in a step's way takes it: an enemy's body (an upright
/// capsule from its feet to its overhead anchor), reported to the script as `ARROW`, with the
/// head or not; or the scenery. It also ends at the end of its reach.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn arrow_flight(
    time: Res<Time>,
    config: Res<SoulsConfig>,
    player: Res<Player>,
    mut commands: Commands,
    me: Query<Entity, With<SelfPlayer>>,
    aim: (Units, RelationWorld),
    scenery: bolts::Scenery,
    heads: (
        Query<&Transform>,
        Query<&BoneAttach>,
        Query<&benilla_world::rig_anim::RigPose>,
        Query<&OverheadFallback>,
        Query<(), With<crate::entities::mount::MountChild>>,
        Query<&GlobalTransform>,
    ),
    mut link: ResMut<SoulsLink>,
) {
    let (t, dt) = (time.elapsed_secs(), time.delta_secs());
    let (units, relations) = aim;
    let (transforms, attach, poses, fallbacks, mounts, globals) = heads;
    let thick = config.live_number("shot_body", SHOT_BODY_YARDS);
    for slot in 0..bolts::ARROW_SLOTS {
        let key = bolts::arrow_key(slot);
        let before = benilla_app::live::var(&key, bolts::Arrow::default());
        if before.token == 0 {
            continue;
        }
        let mut arrow = before.clone();
        if let Some(landed) = arrow.landed {
            if t - landed > ARROW_LINGER_SECONDS {
                arrow = bolts::Arrow::default();
            }
        } else if !arrow.flying {
            // Not let go yet: the mover names the place, or the chest does after a while.
            let from = arrow.launched.or_else(|| {
                (t - arrow.born > ARROW_LAUNCH_WAIT_SECONDS)
                    .then(|| player.pos + Vec3::Y * CHEST_YARDS)
            });
            if let Some(from) = from {
                let dir = (arrow.toward - from)
                    .try_normalize()
                    .unwrap_or_else(|| yaw_dir(player.facing()));
                arrow.launched = Some(from);
                arrow.at = from;
                arrow.velocity = dir * arrow.speed;
                arrow.flying = true;
            }
        } else if dt > 0.0 {
            let (mut to, velocity) = arrow_step(arrow.at, arrow.velocity, arrow.gravity, dt);
            let mut step = to - arrow.at;
            let mut length = step.length();
            // The last of its reach.
            let spent = length >= arrow.reach;
            if spent && length > 0.0 {
                step *= arrow.reach / length;
                length = arrow.reach;
                to = arrow.at + step;
            }
            // A hull the bow itself stands in is passed over, on the first step alone.
            let start_slack = if arrow.launched == Some(arrow.at) {
                0.05
            } else {
                0.0
            };
            let wall = scenery
                .first_hit(arrow.at, to, start_slack, 0.0)
                .map(|point| (point.distance(arrow.at) / length.max(f32::EPSILON), point));
            let body = units
                .iter()
                .filter(|(_, _, _, at)| at.translation().distance(arrow.at) <= length + 15.0)
                .filter(|(_, guid, store, _)| attackable(&relations, guid.0, store))
                .filter_map(|(unit, guid, store, at)| {
                    let feet = at.translation();
                    let top = transforms.get(unit).ok().map(|tf| {
                        overhead_anchor(unit, tf, &attach, &poses, &fallbacks, &globals, &mounts)
                    })?;
                    let radius = store.0.unit_bounding_radius().max(thick);
                    let along = step_strikes_body(arrow.at, to, feet, top.y - feet.y, radius)?;
                    Some((along, guid.0, feet, top, unit))
                })
                .min_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
            match (body, wall) {
                (Some((along, guid, feet, top, unit)), wall)
                    if wall.is_none_or(|(at, _)| along <= at) =>
                {
                    let head = step
                        .try_normalize()
                        .is_some_and(|dir| headshot(arrow.at, dir, feet, top));
                    arrow.at += step * along;
                    arrow.landed = Some(t);
                    arrow.struck = Some(unit);
                    arrow.hit = true;
                    if let Some(spell) = super::catalyst::spell_bolt(arrow.token) {
                        // A catalyst's spell bolt: the server casts the spell on the unit.
                        info!("souls cast: spell {spell} struck {guid:#x}");
                        super::catalyst::bolt_struck(arrow.token, guid);
                        if let Ok(shooter) = me.single() {
                            bolts::await_spell_bolt_go(shooter, spell, t);
                        }
                    } else {
                        info!(
                            "souls ranged: the arrow struck {guid:#x}{}",
                            if head { ", in the head" } else { "" }
                        );
                        link.arrow(guid, head, arrow.token);
                    }
                    benilla_app::live::set_var(HIT_MARK, HitMark { at: Some(t), head });
                }
                (_, Some((_, point))) => {
                    arrow.at = point;
                    arrow.landed = Some(t);
                    arrow.hit = true;
                    // A spell bolt, a catalyst's or a wand's, plays its spell's impact there; a
                    // shot rings its weapon's hit. (With `er_wand_bolts` on, the Elden Ring
                    // bullet's hit is the look.)
                    let er_bolts = benilla_app::live::var(bolts::ER_FX_BOLTS, false);
                    let wands =
                        Some(arrow.impact).filter(|&spell| !er_bolts && bolts::is_wand_bolt(spell));
                    let spell_bolt = super::catalyst::spell_bolt(arrow.token).or(wands);
                    if let Some(spell) = spell_bolt {
                        bolts::spell_impact_at(&mut commands, point, spell);
                    }
                    let spell_bolt = spell_bolt.is_some();
                    // The weapon's own hit sound, where it struck.
                    if let (false, Ok(shooter)) = (spell_bolt, me.single()) {
                        bolts::impact_sound_at(&mut commands, shooter, point);
                    }
                }
                _ => {
                    arrow.at = to;
                    arrow.velocity = velocity;
                    arrow.reach -= length;
                    if spent || t - arrow.born > ARROW_LIFE_SECONDS {
                        arrow.landed = Some(t);
                    }
                }
            }
        }
        if arrow != before {
            benilla_app::live::set_var(&key, arrow);
        }
    }
}

/// The arrows left where they struck ([`bolts::StuckArrow`]). On its first pass here an arrow is
/// made a little shorter and placed by its tip, a share of its length in: its model is measured
/// off its parts' bounds (the origin of the stock arrows is the tail), and its model's clips are
/// paused. One in scenery then stays. One in a unit is drawn onto the body's surface about the
/// bone nearest its line and made a child of that bone's anchor, at its place and
/// angle in that bone's frame, so the rig carries it from then on as it carries a held weapon,
/// through every clip and the fall of its death, and it goes when the unit does. An arrow also
/// goes after its time, far from the player, or as the oldest past the cap.
#[allow(clippy::too_many_arguments, clippy::type_complexity)]
pub(super) fn stuck_arrows(
    time: Res<Time>,
    config: Res<SoulsConfig>,
    player: Res<Player>,
    mut commands: Commands,
    mut arrows: Query<(Entity, &mut Transform, &mut bolts::StuckArrow)>,
    mut hosts: Query<(
        &GlobalTransform,
        Option<&mut benilla_world::rig_anim::RigPose>,
        Option<&ObjectStore>,
    )>,
    frames: Query<&GlobalTransform>,
    parts: Query<&Children>,
    bounds: Query<&Aabb>,
    mut link: ResMut<SoulsLink>,
    mut animators: Query<&mut AnimationPlayer>,
) {
    let now = time.elapsed_secs();
    let life = config.live_number("arrow_stuck_seconds", STUCK_SECONDS);
    let cap = config.live_number("arrows_stuck", STUCK_CAP).max(0.0) as usize;
    let pickup = config.live_number("arrow_pickup_yards", PICKUP_YARDS);
    let mut picked = 0_u32;
    let mut kept: Vec<(f32, Entity)> = Vec::new();
    for (entity, mut tf, mut stuck) in &mut arrows {
        // Where it is in the world: its own transform until it rides a bone, which makes that
        // a place in the bone's frame.
        let at = frames
            .get(entity)
            .map_or(tf.translation, |global| global.translation());
        if now - stuck.born > life || at.distance(player.pos) > STUCK_FAR_YARDS {
            commands.entity(entity).despawn();
            continue;
        }
        if stuck.local.is_some() {
            // Placed already. One in a unit is carried by the rig, and goes with the unit.
            if stuck.host.is_some_and(|host| !hosts.contains(host)) {
                commands.entity(entity).despawn();
                continue;
            }
            // Walked over: picked up (owner, 2026-12-09: shots spend ammunition now), from
            // scenery or from a body that has died. The script gives some of them back.
            let free = stuck.host.is_none_or(|host| {
                hosts
                    .get(host)
                    .ok()
                    .and_then(|(_, _, store)| store)
                    .is_some_and(|store| store.0.unit_health() == Some(0))
            });
            if free && within_pickup(at, player.pos, pickup) {
                commands.entity(entity).despawn();
                picked += 1;
                continue;
            }
            kept.push((stuck.born, entity));
            continue;
        }
        // The first pass: shorter, and placed by its tip. `tip` is how far ahead of the model's
        // origin its tip is, `embed` the length of it that is to be in.
        let dir = tf.rotation * ARROW_FORWARD;
        let scale = config
            .live_number("arrow_stuck_scale", STUCK_SCALE)
            .clamp(0.2, 2.0);
        // Measured in the arrow's own frame, off last frame's transforms: the arrow and its
        // parts moved together, so their offsets hold.
        let corners: Vec<Vec3> = frames
            .get(entity)
            .ok()
            .map(|own| {
                let to_own = own.affine().inverse();
                let mut corners: Vec<Vec3> = Vec::new();
                for part in parts.iter_descendants(entity) {
                    let (Ok(aabb), Ok(global)) = (bounds.get(part), frames.get(part)) else {
                        continue;
                    };
                    let to_own = to_own * global.affine();
                    for corner in 0..8 {
                        let sign = Vec3A::new(
                            if corner & 1 == 0 { -1.0 } else { 1.0 },
                            if corner & 2 == 0 { -1.0 } else { 1.0 },
                            if corner & 4 == 0 { -1.0 } else { 1.0 },
                        );
                        let corner =
                            to_own.transform_point3a(aabb.center + aabb.half_extents * sign);
                        corners.push(Vec3::from(corner));
                    }
                }
                corners
            })
            .unwrap_or_default();
        let measured = model_extent(corners.iter().copied());
        // It stops: a thrown weapon's in-flight spin (and any other clip of the missile's model)
        // is frozen where it is (owner, 2026-12-11: "axes stuck in character keep spinning").
        for part in std::iter::once(entity).chain(parts.iter_descendants(entity)) {
            if let Ok(mut player) = animators.get_mut(part) {
                player.pause_all();
            }
        }
        let fallback = config.live_number("arrow_length", ARROW_LENGTH_YARDS);
        let (length, tip) = measured.unwrap_or((fallback, fallback));
        let (length, tip) = (length * scale, tip * scale);
        let embed = length
            * config
                .live_number("arrow_embed", STUCK_EMBED)
                .clamp(0.0, 1.0);
        tf.scale *= scale;
        let Some(host) = stuck.host else {
            // In scenery: placed once, then left.
            tf.translation += dir * (tip_depth(embed, 0.0, None) - tip);
            stuck.local = Some(Affine3A::IDENTITY);
            info!(
                "souls ranged: an arrow stuck in scenery, {length:.2} yd long{}",
                if measured.is_some() {
                    ""
                } else {
                    " (not measured)"
                }
            );
            kept.push((stuck.born, entity));
            continue;
        };
        let Ok((whole, pose, store)) = hosts.get_mut(host) else {
            commands.entity(entity).despawn();
            continue;
        };
        // Where its model leads along the flight now (shortened), and its run along the flight:
        // off its parts' bounds, else the arrow fallback (`tip` ahead of its origin).
        let mut placed = tf.compute_affine();
        let (lead, run) = if measured.is_some() && !corners.is_empty() {
            let world: Vec<Vec3> = corners
                .iter()
                .map(|corner| placed.transform_point3(*corner))
                .collect();
            let (lo, hi) = world.iter().fold(
                (Vec3::splat(f32::INFINITY), Vec3::splat(f32::NEG_INFINITY)),
                |(lo, hi), p| (lo.min(*p), hi.max(*p)),
            );
            let centre = (lo + hi) * 0.5;
            let (back, front) =
                world
                    .iter()
                    .fold((f32::INFINITY, f32::NEG_INFINITY), |(back, front), p| {
                        let along = (*p - centre).dot(dir);
                        (back.min(along), front.max(along))
                    });
            (centre + dir * front, front - back)
        } else {
            (tf.translation + dir * tip, length)
        };
        // The nearest surface of the model (owner, 2026-12-11: "stick stuck projectiles to the
        // nearest model surface"): the rig's bones as segments (each pivot to its parent's), a
        // body `stuck_flesh_yards` thick around them (scaled with the model). The rig's per-bone
        // transform has its origin at the bone, in the model's frame.
        let mut rig =
            pose.and_then(|pose| Some((frames.get(pose.joints_root).ok()?.affine(), pose)));
        let surface = rig.as_ref().and_then(|(root, pose)| {
            let flesh = config
                .live_number("stuck_flesh_yards", STUCK_FLESH_YARDS)
                .clamp(0.0, 1.0)
                * Vec3::from(root.matrix3.x_axis).length();
            let pivots: Vec<Vec3> = pose
                .model
                .iter()
                .map(|model| root.transform_point3(Vec3::from(model.translation)))
                .collect();
            let segments = pose.parents.iter().enumerate().map(|(bone, &parent)| {
                let at = pivots[bone];
                let to = usize::try_from(parent)
                    .ok()
                    .and_then(|parent| pivots.get(parent).copied())
                    .unwrap_or(at);
                (bone, at, to)
            });
            body_surface(lead, dir, segments, flesh).map(|(bone, entry)| (bone, entry, flesh))
        });
        let (pick, depth) = match surface {
            Some((bone, entry, flesh)) => {
                // Its leading edge a share of its run in, never more than a hair past the bone.
                let sink = (run * embed / length.max(0.01))
                    .min(flesh + STUCK_PAST_BONE_YARDS)
                    .max(0.0);
                placed.translation += Vec3A::from(entry + dir * sink - lead);
                (Some(bone), sink)
            }
            None => {
                // No rig: the flight struck the body's capsule, no thinner than `shot_body`; the
                // body's own surface is taken to lie a little inside it.
                let radius = store
                    .map_or(0.0, |store| store.0.unit_bounding_radius())
                    .max(config.live_number("shot_body", SHOT_BODY_YARDS));
                let slack = (radius * STUCK_BODY_SLACK_SHARE)
                    .min(config.live_number("arrow_body_slack", STUCK_BODY_SLACK_YARDS));
                let depth = tip_depth(embed, slack, None);
                placed.translation += Vec3A::from(dir * (depth - tip));
                (None, depth)
            }
        };
        // Onto the bone's anchor, which the rig seats on the bone every frame; a host with no
        // rig carries it whole.
        let bone = pick.and_then(|bone| u16::try_from(bone).ok());
        let seat = bone.zip(rig.as_mut()).and_then(|(bone, (root, pose))| {
            let frame = *root * *pose.model.get(usize::from(bone))?;
            Some((pose.anchor_for(&mut commands, host, bone)?, frame))
        });
        let (parent, frame) = seat.unwrap_or((host, whole.affine()));
        let local = frame.inverse() * placed;
        if !local.is_finite() {
            commands.entity(entity).despawn();
            continue;
        }
        *tf = Transform::from_matrix(Mat4::from(local));
        commands.entity(parent).add_child(entity);
        stuck.bone = bone.filter(|_| seat.is_some());
        stuck.local = Some(local);
        info!(
            "souls ranged: an arrow stuck in {host:?}, bone {:?}, {length:.2} yd long{}, tip {depth:.2} yd in",
            stuck.bone,
            if measured.is_some() {
                ""
            } else {
                " (not measured)"
            }
        );
        kept.push((stuck.born, entity));
    }
    // The cap: the oldest go first.
    if kept.len() > cap {
        kept.sort_by(|a, b| a.0.total_cmp(&b.0));
        for &(_, entity) in &kept[..kept.len() - cap] {
            commands.entity(entity).despawn();
        }
    }
    if picked > 0 {
        info!("souls ranged: picked up {picked} arrow(s)");
        link.pickup(picked);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The hip's assist takes the enemy nearest the screen's centre among those inside its zone,
    /// and none outside it or behind the camera.
    #[test]
    fn the_hip_picks_the_enemy_nearest_the_screens_centre_inside_its_zone() {
        // A camera at the origin looking down -Z; the zone 14 degrees across, 10 up.
        let origin = Vec3::ZERO;
        let zone = Vec2::new(14_f32.to_radians().tan(), 10_f32.to_radians().tan());
        let pick = |bodies: &[(u64, Vec3, f32)]| {
            hip_pick(origin, Quat::IDENTITY, zone, bodies.iter().copied())
        };
        // Feet a yard under the aim point, so the points below are the aim points less a yard.
        let at = |x: f32, y: f32, z: f32| Vec3::new(x, y - AIM_CENTRE_YARDS, z);
        let near_centre = (1_u64, at(1.0, 0.0, -20.0), 0.5);
        let off_centre = (2_u64, at(4.0, 0.0, -20.0), 0.5);
        let outside = (3_u64, at(8.0, 0.0, -20.0), 0.5);
        let too_high = (4_u64, at(0.0, 6.0, -20.0), 0.5);
        let behind = (5_u64, at(0.0, 0.0, 10.0), 0.5);
        assert_eq!(pick(&[off_centre, near_centre, outside]), Some(1));
        assert_eq!(pick(&[off_centre, outside]), Some(2));
        assert_eq!(pick(&[outside, too_high, behind]), None);
        // Nearest on the screen, not nearest in the world: a far one dead ahead beats a near
        // one off to the side.
        let far_ahead = (6_u64, at(0.5, 0.0, -34.0), 0.5);
        let near_aside = (7_u64, at(1.5, 0.0, -8.0), 0.5);
        assert_eq!(pick(&[near_aside, far_ahead]), Some(6));
        // The camera turned: the zone turns with it.
        let turned = Quat::from_rotation_y(std::f32::consts::FRAC_PI_2);
        let left = (8_u64, at(-20.0, 0.0, 0.0), 0.5);
        assert_eq!(
            hip_pick(origin, turned, zone, [left, near_centre].into_iter()),
            Some(8)
        );
        assert_eq!(yaw_dir(0.0), Vec3::NEG_Z);
        assert!((yaw_dir(std::f32::consts::FRAC_PI_2) - Vec3::NEG_X).length() < 1e-6);
    }

    /// A shot from the hip goes to the lock, else to whom the reticle is on and in sight, and only
    /// then to the selected enemy: the last one struck is selected by itself (owner, 2026-12-12).
    #[test]
    fn a_hip_shot_goes_to_whom_the_reticle_is_on() {
        let zone = Vec2::new(14_f32.to_radians().tan(), 10_f32.to_radians().tan());
        let at = |x: f32, z: f32| Vec3::new(x, -AIM_CENTRE_YARDS, z);
        let bodies = [
            (1_u64, at(0.5, -20.0), 0.5),
            (2_u64, at(3.0, -20.0), 0.5),
            (3_u64, at(30.0, -5.0), 0.5),
        ];
        let view = Some((Vec3::ZERO, Quat::IDENTITY));
        let pick = |lock, selected, sees: &dyn Fn(Vec3) -> bool| {
            hip_target(lock, selected, view, zone, &bodies, sees)
        };
        let clear = |_: Vec3| true;
        assert_eq!(pick(None, Some(3), &clear), Some(1), "not the selected one");
        assert_eq!(pick(Some(3), Some(2), &clear), Some(3), "the lock first");
        assert_eq!(pick(Some(9), Some(3), &clear), Some(1), "a lock too far");
        // The nearest behind a wall: the next one in the zone, then the selected one.
        assert_eq!(pick(None, Some(3), &|to| to.x > 1.0), Some(2));
        assert_eq!(pick(None, Some(3), &|_| false), Some(3));
        assert_eq!(pick(None, Some(9), &|_| false), None);
    }

    /// The reticle sights a shot to a point on the camera's own line, and marks its fall under it.
    #[test]
    fn an_aimed_shot_is_sighted_on_the_cameras_line() {
        let (origin, dir) = (Vec3::new(0.0, 2.0, 5.0), Vec3::NEG_Z);
        let hand = Vec3::new(0.8, 1.2, 0.0);
        let from = sight_from(origin, dir, hand);
        assert_eq!(from, Vec3::new(0.0, 2.0, 0.0));
        let toward = aim_toward(from, dir, 350.0, [Some(40.0), None]);
        assert!((toward - origin).cross(dir).length() < 1e-4, "{toward}");
        let gravity = THROWN_FLIGHT.1 * GRAVITY_YARDS;
        let falls = falls_to(hand, toward, THROWN_FLIGHT.0, gravity);
        assert!((2.5..3.1).contains(&(toward.y - falls.y)), "{falls}");
        assert_eq!(falls_to(hand, toward, BULLET_FLIGHT.0, 0.0), toward);
    }

    /// The crosshair takes the unit its line passes nearest by angle, within a body's width and
    /// whatever assist it is given; nothing off the line, and nothing behind the camera.
    #[test]
    fn the_crosshair_picks_the_unit_on_its_line() {
        let origin = Vec3::new(0.0, 1.0, 0.0);
        let dir = Vec3::NEG_Z;
        let near = (1_u64, Vec3::new(0.3, 0.0, -10.0), 0.5);
        let far_dead_on = (2_u64, Vec3::new(0.0, 0.0, -30.0), 0.5);
        let wide = (3_u64, Vec3::new(6.0, 0.0, -20.0), 0.5);
        let behind = (4_u64, Vec3::new(0.0, 0.0, 12.0), 0.5);
        let pick = |bodies: &[(u64, Vec3, f32)]| {
            crosshair_pick(origin, dir, AIM_ASSIST_DEGREES, bodies.iter().copied())
        };
        assert_eq!(pick(&[near]), Some(1), "within a body's width");
        // Assist widens the line with distance: 1.2 yards off at 30 is outside a body's width
        // and inside two degrees.
        let beside = (6_u64, Vec3::new(1.2, 0.0, -30.0), 0.5);
        assert_eq!(pick(&[beside]), None, "no assist: beside the body");
        assert_eq!(
            crosshair_pick(origin, dir, 2.0, [beside].into_iter()),
            Some(6)
        );
        assert_eq!(
            pick(&[near, far_dead_on]),
            Some(2),
            "the better aligned one"
        );
        assert_eq!(pick(&[wide]), None, "six yards off the line");
        assert_eq!(pick(&[behind]), None, "behind the camera");
        assert_eq!(pick(&[]), None);
        // A big body is a big target: eight yards wide, its centre (four yards up its feet, level
        // with the line here) three off the line.
        assert_eq!(pick(&[(5, Vec3::new(3.0, -3.0, -20.0), 4.0)]), Some(5));
    }

    /// Each weapon looses its own projectile.
    #[test]
    fn each_weapon_has_its_own_projectile() {
        assert_eq!(projectile(Some((2, BOW))), Some(("arrow", 85.0, 0.6)));
        assert_eq!(projectile(Some((2, CROSSBOW))), Some(("bolt", 110.0, 0.4)));
        assert_eq!(projectile(Some((2, THROWN))), Some(("thrown", 55.0, 1.0)));
        // A gun: the speed every shot had before, and flat.
        assert_eq!(projectile(Some((2, GUN))), Some(("bullet", 220.0, 0.0)));
        // A wand's bolt has no gravity.
        assert_eq!(projectile(Some((2, WAND))), Some(("wand", 45.0, 0.0)));
        assert_eq!(projectile(None), None);
    }

    /// Strength adds to a bow's speed in proportion, up to the cap; a wand's bolt is as fast
    /// as the spell at the level's expected Intelligence, and a bounded little faster or
    /// slower around it.
    #[test]
    fn stats_move_the_launch_speed_a_little() {
        assert_eq!(strength_bonus(0, 80, 0.2), 0.0);
        assert!(
            (strength_bonus(400, 80, 0.2) - 0.1).abs() < 1e-6,
            "half of full"
        );
        assert!((strength_bonus(800, 80, 0.2) - 0.2).abs() < 1e-6, "full");
        assert!((strength_bonus(5000, 80, 0.2) - 0.2).abs() < 1e-6, "capped");
        assert!((strength_bonus(50, 10, 0.2) - 0.1).abs() < 1e-6, "by level");
        assert_eq!(strength_bonus(500, 0, 0.2), 0.2, "level 0 reads as 1");
        assert_eq!(expected_intellect(80), 740.0);
        assert_eq!(wand_speed(740, 80, 0.15), 1.0);
        assert!(
            (wand_speed(1036, 80, 0.15) - 1.1).abs() < 1e-5,
            "40 % over: a tenth faster"
        );
        assert!(
            (wand_speed(444, 80, 0.15) - 0.9).abs() < 1e-5,
            "40 % under: a tenth slower"
        );
        assert!(
            (wand_speed(9000, 80, 0.15) - 1.15).abs() < 1e-6,
            "bounded above"
        );
        assert!(
            (wand_speed(0, 80, 0.15) - 0.85).abs() < 1e-6,
            "bounded below"
        );
        assert_eq!(wand_speed(5, 80, 0.0), 1.0, "no span, no change");
    }

    /// A fuller draw falls less, and more so with Strength and better ammunition.
    #[test]
    fn a_full_draw_flies_flatter() {
        assert_eq!(
            draw_lift(0.0, 1.0, 1.0, 0.4),
            1.0,
            "a snap shot falls as it did"
        );
        assert!(
            (draw_lift(1.0, 0.0, 0.0, 0.4) - 0.8).abs() < 1e-6,
            "a bare full draw"
        );
        assert!(
            (draw_lift(1.0, 1.0, 1.0, 0.4) - 0.6).abs() < 1e-6,
            "all of it"
        );
        assert!((draw_lift(1.0, 5.0, 3.0, 0.4) - 0.6).abs() < 1e-6, "capped");
        assert!(
            (draw_lift(0.5, 0.0, 0.0, 0.4) - 0.9).abs() < 1e-6,
            "half a draw"
        );
    }

    /// An unguided arrow falls under its gravity and flies straight with none.
    #[test]
    fn an_arrow_falls_as_it_flies() {
        let (mut at, mut velocity) = (Vec3::ZERO, Vec3::new(0.0, 0.0, -80.0));
        for _ in 0..100 {
            (at, velocity) = arrow_step(at, velocity, 6.0, 0.01);
        }
        // A second of flight: 80 yards out, and half of 6 yd/s² down.
        assert!(
            (at.z + 80.0).abs() < 1e-3 && (at.y + 3.0).abs() < 1e-3,
            "{at}"
        );
        assert!((velocity.y + 6.0).abs() < 1e-3);
        let (flat, same) = arrow_step(Vec3::ZERO, Vec3::new(0.0, 0.0, -90.0), 0.0, 0.5);
        assert_eq!(
            (flat, same),
            (Vec3::new(0.0, 0.0, -45.0), Vec3::new(0.0, 0.0, -90.0))
        );
    }

    /// A step strikes a body it passes through, where it meets its surface; not one it passes
    /// beside or over, nor one beyond the step's end.
    #[test]
    fn a_flights_step_strikes_the_body_in_its_way() {
        // A two-yard body, half a yard thick, ten yards down -Z.
        let feet = Vec3::new(0.0, 0.0, -10.0);
        let strikes = |from: Vec3, to: Vec3| step_strikes_body(from, to, feet, 2.0, 0.5);
        let chest = |x: f32, z: f32| Vec3::new(x, 1.0, z);
        let along = strikes(chest(0.0, -8.0), chest(0.0, -12.0)).expect("through the middle");
        assert!(
            (along - 0.375).abs() < 1e-4,
            "met at its front, 1.5 of 4 yards in: {along}"
        );
        assert!(
            strikes(chest(0.4, -8.0), chest(0.4, -12.0)).is_some(),
            "a graze"
        );
        assert_eq!(
            strikes(chest(0.6, -8.0), chest(0.6, -12.0)),
            None,
            "beside it"
        );
        assert_eq!(
            strikes(chest(0.0, -5.0), chest(0.0, -9.0)),
            None,
            "short of it"
        );
        let over = |z: f32| Vec3::new(0.0, 2.6, z);
        assert_eq!(strikes(over(-8.0), over(-12.0)), None, "over its head");
        let head = |z: f32| Vec3::new(0.0, 1.9, z);
        assert!(
            strikes(head(-8.0), head(-12.0)).is_some(),
            "the head is part of it"
        );
        // Falling onto it from above.
        assert!(strikes(Vec3::new(0.0, 4.0, -10.0), Vec3::new(0.0, 1.0, -10.0)).is_some());
        // A step that begins inside it strikes at once.
        assert_eq!(strikes(chest(0.0, -10.0), chest(0.0, -12.0)), Some(0.0));
        // The nearest points of two crossing segments are where they cross.
        let (s, t) = nearest_on_segments(
            Vec3::new(-1.0, 0.0, 0.0),
            Vec3::new(1.0, 0.0, 0.0),
            Vec3::new(0.0, -1.0, 0.0),
            Vec3::new(0.0, 3.0, 0.0),
        );
        assert!((s - 0.5).abs() < 1e-6 && (t - 0.25).abs() < 1e-6);
    }

    /// Attack speed is the weapon's delay over its attack time now, inside its bounds; with
    /// either unknown the clips keep their authored speed.
    #[test]
    fn attack_speed_is_the_rate_of_the_shots_clips() {
        assert_eq!(shot_rate(Some(2800), Some(2800), 1.0), 1.0);
        assert!(
            (shot_rate(Some(2800), Some(2000), 1.0) - 1.4).abs() < 1e-4,
            "hasted"
        );
        assert!(
            (shot_rate(Some(2000), Some(2500), 1.0) - 0.8).abs() < 1e-4,
            "slowed"
        );
        assert!(
            (shot_rate(Some(2800), Some(2000), 0.5) - 1.2).abs() < 1e-4,
            "half of it"
        );
        assert_eq!(shot_rate(Some(3000), Some(500), 1.0), SHOT_RATE_MAX);
        assert_eq!(shot_rate(Some(1000), Some(9000), 1.0), SHOT_RATE_MIN);
        assert_eq!(shot_rate(None, Some(2000), 1.0), 1.0);
        assert_eq!(shot_rate(Some(2000), Some(0), 1.0), 1.0);
    }

    /// A dodge may end the recovery a share of the way from the arrow's release to the fire
    /// clip's end; a clip with no release key is taken to loose three tenths in.
    #[test]
    fn the_dodge_cancel_opens_after_the_release() {
        assert!((dodge_cancel_from(1.0, Some(0.2), 0.5) - 0.6).abs() < 1e-6);
        assert!(
            (dodge_cancel_from(1.0, Some(0.2), 0.0) - 0.2).abs() < 1e-6,
            "at the release"
        );
        assert!(
            (dodge_cancel_from(1.0, Some(0.2), 1.0) - 1.0).abs() < 1e-6,
            "never early"
        );
        assert!(
            (dodge_cancel_from(2.0, None, 0.5) - 1.3).abs() < 1e-6,
            "no key"
        );
        assert!(
            (dodge_cancel_from(1.0, Some(3.0), 0.5) - 1.0).abs() < 1e-6,
            "a key past the end"
        );
        assert_eq!(clip_times(None, 46), None);
    }

    /// A stuck arrow is placed by its tip: the model is measured along its flight, and the tip
    /// goes a share of the length in, never past the bone it rides.
    #[test]
    fn a_stuck_arrow_is_placed_by_its_tip() {
        // A stock arrow: its origin at the tail, a yard and a fifth of shaft ahead (-Z).
        let arrow = [Vec3::new(-0.05, -0.05, 0.0), Vec3::new(0.05, 0.05, -1.2)];
        let (length, tip) = model_extent(arrow.into_iter()).expect("an arrow");
        assert!((length - 1.2).abs() < 1e-6 && (tip - 1.2).abs() < 1e-6);
        // One whose origin is its middle: the tip is half its length ahead.
        let centred = [Vec3::new(0.0, 0.0, 0.5), Vec3::new(0.0, 0.0, -0.5)];
        assert_eq!(model_extent(centred.into_iter()), Some((1.0, 0.5)));
        // Nothing to measure, or a thing no arrow is.
        assert_eq!(model_extent(std::iter::empty()), None);
        let speck = [Vec3::ZERO, Vec3::new(0.0, 0.0, -0.01)];
        assert_eq!(model_extent(speck.into_iter()), None);
        let trail = [Vec3::ZERO, Vec3::new(0.0, 0.0, -30.0)];
        assert_eq!(model_extent(trail.into_iter()), None);
        // In scenery the tip goes the embedded length in. With the tip 0.9 ahead of the origin
        // and 0.36 to be in, the origin sits 0.54 back from where it struck.
        assert!((tip_depth(0.36, 0.0, None) - 0.9 + 0.54).abs() < 1e-6);
        // In a body: past the padding of a thin body's capsule, and no further than the bone.
        assert!((tip_depth(0.36, 0.11, Some(2.0)) - 0.47).abs() < 1e-6);
        assert!(
            (tip_depth(0.36, 0.11, Some(0.3)) - 0.35).abs() < 1e-6,
            "the bone stops it"
        );
        // A shot that homed struck at the bone already: the tip stays there.
        assert!((tip_depth(0.36, 0.0, Some(0.0)) - 0.05).abs() < 1e-6);
        assert_eq!(
            tip_depth(0.36, -3.0, Some(-0.3)),
            0.0,
            "never out of the back"
        );
    }

    /// A stuck projectile is drawn onto the body's surface about the bone nearest its line: where
    /// its line enters the flesh, or the nearest point of it for a line that passes beside.
    #[test]
    fn a_stuck_projectile_meets_the_surface_about_the_nearest_bone() {
        // A spine from the root to a yard up, and an arm half a yard out from its top.
        let segments = [
            (0_usize, Vec3::ZERO, Vec3::ZERO),
            (1, Vec3::Y, Vec3::ZERO),
            (2, Vec3::new(0.5, 1.0, 0.0), Vec3::Y),
        ];
        let flesh = 0.15;
        // Led a yard before the chest, flying down -Z: it enters the chest's front.
        let (bone, entry) = body_surface(
            Vec3::new(0.0, 0.8, 1.0),
            Vec3::NEG_Z,
            segments.into_iter(),
            flesh,
        )
        .expect("a bone");
        assert_eq!(bone, 1, "the spine is on its line");
        assert!(
            entry.distance(Vec3::new(0.0, 0.8, flesh)) < 1e-4,
            "{entry:?}"
        );
        // Passing a yard to the side of the spine: drawn in onto its side.
        let (_, entry) = body_surface(
            Vec3::new(-1.0, 0.5, 0.0),
            Vec3::NEG_Z,
            segments.into_iter(),
            flesh,
        )
        .expect("a bone");
        assert!(
            entry.distance(Vec3::new(-flesh, 0.5, 0.0)) < 1e-4,
            "{entry:?}"
        );
        assert_eq!(
            body_surface(Vec3::ZERO, Vec3::NEG_Z, std::iter::empty(), flesh),
            None
        );
    }

    /// The reticle goes by where the camera is this frame, not by the pose Bevy propagated for the
    /// last one: a yard from the eye, the difference while running is degrees of view.
    #[test]
    fn the_reticle_follows_the_camera_of_this_frame() {
        use bevy::ecs::system::RunSystemOnce;
        let mut world = World::new();
        let (last, now) = (Vec3::new(10.0, 2.0, 5.0), Vec3::new(10.0, 2.0, 5.12));
        world.spawn((
            WorldCamera,
            Transform::from_translation(now),
            GlobalTransform::from_translation(last),
        ));
        let seen = world
            .run_system_once(|camera: ReticleCamera| reticle_pose(&camera))
            .expect("the system runs");
        assert_eq!(seen.map(|pose| pose.translation), Some(now));
    }

    /// The reticle's ticks stand wide for an undrawn bow and close in evenly to their place at
    /// a full draw; with no draw held they are at that place.
    #[test]
    fn the_reticle_closes_in_as_the_draw_fills() {
        assert_eq!(reticle_spread(None), 1.0);
        assert_eq!(reticle_spread(Some(0.0)), RETICLE_SLACK);
        assert_eq!(reticle_spread(Some(1.0)), 1.0);
        assert!((reticle_spread(Some(0.5)) - (1.0 + RETICLE_SLACK) / 2.0).abs() < 1e-6);
        assert_eq!(reticle_spread(Some(4.0)), 1.0, "held on, it stays closed");
        assert_eq!(reticle_spread(Some(-1.0)), RETICLE_SLACK);
        // A draw held past its full strength and let go at once is a perfect release; one let go
        // early, which only waited for its clip, is not.
        let mut draw = BowDraw {
            since: Some(0.0),
            full_at: 1.0,
            ..default()
        };
        assert!(!perfect_at(&draw, 1.0), "its clip still plays");
        draw.ready = Some(1.4);
        assert!(!perfect_at(&draw, 1.1) && perfect_at(&draw, 1.5));
        assert!(!perfect_at(&draw, 1.9));
        draw.let_go = true;
        assert!(!perfect_at(&draw, 1.5));
        // Every hit in the air is marked as it lands, the next cast's too.
        let mut marks = vec![1.0, 1.5];
        assert!(!hit_shows(&mut marks, 0.9));
        assert!(hit_shows(&mut marks, 1.1));
        assert!(!hit_shows(&mut marks, 1.4) && marks == [1.5]);
        assert!(hit_shows(&mut marks, 1.5));
        assert!(!hit_shows(&mut marks, 1.8) && marks.is_empty());
    }

    /// A draw's progress is the share of a full draw held, and stays full when held on; each
    /// weapon draws with its own stock clips, a wand with none.
    #[test]
    fn a_draw_grows_from_a_snap_shot_to_a_full_draw() {
        assert_eq!(draw_progress(0.0, 1.0), 0.0);
        assert!(
            (draw_progress(0.8, 1.0) - 0.8).abs() < 1e-6,
            "the roll itself"
        );
        assert!((draw_progress(0.6, 1.2) - 0.5).abs() < 1e-6);
        assert_eq!(draw_progress(FULL_DRAW_SECONDS, FULL_DRAW_SECONDS), 1.0);
        assert_eq!(draw_progress(9.0, 1.0), 1.0, "held on, it stays full");
        assert_eq!(
            draw_progress(1.0, 0.0),
            1.0,
            "no full length is a full draw"
        );
        assert_eq!(draw_clips(Some((2, BOW))), Some((105, 109, 46)));
        assert_eq!(draw_clips(Some((2, GUN))), Some((106, 110, 49)));
        assert_eq!(draw_clips(Some((2, CROSSBOW))), Some((106, 110, 49)));
        assert_eq!(draw_clips(Some((2, THROWN))), Some((112, 111, 107)));
        assert_eq!(draw_clips(Some((2, WAND))), None);
        assert_eq!(draw_clips(None), None);
    }

    /// Every clip of a draw is one the retarget keeps its legs under, and no gait, ready stance
    /// or melee swing is.
    #[test]
    fn a_draws_clips_are_known_to_the_retarget() {
        for sub in [BOW, GUN, CROSSBOW, THROWN] {
            let (load, hold, fire) = draw_clips(Some((2, sub))).expect("a drawn weapon");
            assert!(draw_clip(load) && draw_clip(hold) && draw_clip(fire));
        }
        for other in [0_u16, 4, 5, 16, 17, 29, 48, 108, 113] {
            assert!(!draw_clip(other), "{other}");
        }
    }

    /// A line through the head is a headshot; one through the chest, over the head or pointing
    /// away is not.
    #[test]
    fn a_line_through_the_head_is_a_headshot() {
        // A two-yard body ten yards ahead: its head sits about 1.76 yd up.
        let (feet, top) = (Vec3::new(0.0, 0.0, -10.0), Vec3::new(0.0, 2.0, -10.0));
        let at = |height: f32| Vec3::new(0.0, height, 0.0);
        assert!(headshot(at(1.76), Vec3::NEG_Z, feet, top));
        assert!(headshot(at(1.6), Vec3::NEG_Z, feet, top), "the chin");
        assert!(!headshot(at(1.0), Vec3::NEG_Z, feet, top), "the chest");
        assert!(!headshot(at(2.4), Vec3::NEG_Z, feet, top), "over the head");
        assert!(!headshot(at(1.76), Vec3::Z, feet, top), "pointing away");
    }

    /// Shots come at a share of the weapon's attack time, never faster than the floor; an
    /// unknown attack time reads as two seconds.
    #[test]
    fn the_shot_pace_follows_the_weapons_speed() {
        assert!((shot_pace(Some(2800), 0.6) - 1.68).abs() < 1e-4);
        assert_eq!(shot_pace(Some(500), 0.6), SHOT_PACE_FLOOR_SECONDS);
        assert!((shot_pace(None, 0.6) - 1.2).abs() < 1e-4);
        assert!((shot_pace(Some(0), 0.6) - 1.2).abs() < 1e-4);
    }

    /// Each ranged weapon shoots with its own stock spell; a hunter's bow, gun or crossbow is Auto
    /// Shot, and a melee weapon or an empty slot shoots nothing.
    #[test]
    fn each_ranged_weapon_picks_its_stock_shot() {
        let warrior = Some(1);
        let hunter = Some(CLASS_HUNTER);
        assert_eq!(shot_spell(Some((2, WAND)), Some(8)), Some(SPELL_WAND_SHOOT));
        assert_eq!(shot_spell(Some((2, THROWN)), warrior), Some(SPELL_THROW));
        for bow in [BOW, GUN, CROSSBOW] {
            assert_eq!(shot_spell(Some((2, bow)), warrior), Some(SPELL_SHOOT));
            assert_eq!(shot_spell(Some((2, bow)), hunter), Some(SPELL_AUTO_SHOT));
        }
        assert_eq!(shot_spell(Some((2, 7)), warrior), None, "a sword");
        assert_eq!(shot_spell(Some((4, 1)), warrior), None, "armour");
        assert_eq!(shot_spell(None, hunter), None);
    }

    /// A manually aimed shot is sent at the nearest thing the reticle is on, else at the end
    /// of its reach, and never at a point right in front of the bow.
    #[test]
    fn an_aimed_shot_is_sent_at_what_the_reticle_is_on() {
        let (from, dir) = (Vec3::new(1.0, 2.0, 3.0), Vec3::NEG_Z);
        let along = |nearer| (aim_toward(from, dir, 175.0, nearer) - from).dot(dir);
        assert!((along([None, None]) - 175.0).abs() < 1e-3, "the reach");
        assert!((along([Some(60.0), Some(40.0)]) - 40.0).abs() < 1e-3);
        assert!((along([Some(60.0), None]) - 60.0).abs() < 1e-3);
        assert!((along([None, Some(1.0)]) - AIM_CONVERGE_MIN_YARDS).abs() < 1e-3);
    }

    /// The reticle's sight of a flat shot: the nearer of the bodies on its line, struck at its
    /// surface, with the path to it; nothing past the reach, and nothing with no speed or no
    /// way to go.
    #[test]
    fn a_flat_shot_is_sighted_to_the_first_body_on_its_line() {
        let from = Vec3::new(0.0, 1.0, 0.0);
        let toward = Vec3::new(0.0, 1.0, -100.0);
        let body = |z: f32| (Vec3::new(0.0, 0.0, z), 2.0, 0.5);
        let bodies = [body(-50.0), body(-30.0)];
        let (struck, path) =
            flight_strike(from, toward, 90.0, 0.0, 175.0, &bodies).expect("a body on the line");
        assert_eq!(struck, 1, "the nearer one");
        assert_eq!(path.first(), Some(&from));
        let at = *path.last().expect("the strike");
        assert!(
            (at.z + 29.5).abs() < 0.25 && (at.y - 1.0).abs() < 1e-3,
            "{at}"
        );
        assert!(path.len() > 2, "a point every few steps on the way");
        assert!(path.windows(2).all(|ends| ends[1].z < ends[0].z));
        let far = [body(-200.0)];
        assert!(flight_strike(from, toward, 90.0, 0.0, 175.0, &far).is_none());
        assert!(flight_strike(from, toward, 90.0, 0.0, 250.0, &far).is_some());
        assert!(flight_strike(from, toward, 0.0, 0.0, 175.0, &bodies).is_none());
        assert!(flight_strike(from, from, 90.0, 0.0, 175.0, &bodies).is_none());
        assert!(flight_strike(from, toward, 90.0, 0.0, 175.0, &[]).is_none());
    }

    /// An arrow falls: sighted straight at a body a hundred yards off it lands short, and held
    /// over by its drop it strikes.
    #[test]
    fn an_arrow_is_sighted_along_its_fall() {
        let from = Vec3::new(0.0, 1.0, 0.0);
        let bodies = [(Vec3::new(0.0, 0.0, -100.0), 2.0, 0.5)];
        let gravity = ARROW_FLIGHT.1 * GRAVITY_YARDS;
        let sight = |up: f32| {
            let toward = Vec3::new(0.0, 1.0 + up, -100.0);
            flight_strike(from, toward, ARROW_FLIGHT.0, gravity, 175.0, &bodies)
        };
        assert!(sight(0.0).is_none(), "straight at it falls short");
        let (struck, path) = sight(4.6).expect("held over, it strikes");
        assert_eq!(struck, 0);
        let at = *path.last().expect("the strike");
        assert!(
            (0.0..=2.0).contains(&at.y) && (at.z + 99.5).abs() < 0.3,
            "{at}"
        );
        // A flat shot at the same body strikes it straight on.
        let flat = flight_strike(
            from,
            Vec3::new(0.0, 1.0, -100.0),
            BULLET_FLIGHT.0,
            0.0,
            175.0,
            &bodies,
        );
        assert!(flat.is_some());
    }

    /// A shot starts at the hand when the body carries that attachment, else at the chest
    /// above the feet: the choice the sight and the arrival mark share.
    #[test]
    fn a_shot_starts_at_the_hand_else_the_chest() {
        let feet = Vec3::new(3.0, 4.0, 5.0);
        let hand = Vec3::new(3.4, 5.1, 5.2);
        assert_eq!(shot_start(Some(hand), feet), hand);
        assert_eq!(shot_start(None, feet), feet + Vec3::Y * CHEST_YARDS);
    }

    /// A bow hangs in the left hand, every other ranged weapon in the right (`0x611e10`); an
    /// empty slot asks for the right one, which the chest falls back from anyway.
    #[test]
    fn the_bow_hand_is_the_left_one() {
        assert_eq!(ranged_hand(Some((ITEM_CLASS_WEAPON, BOW))), HAND_LEFT);
        for ranged in [GUN, THROWN, CROSSBOW, WAND] {
            assert_eq!(ranged_hand(Some((ITEM_CLASS_WEAPON, ranged))), HAND_RIGHT);
        }
        assert_eq!(ranged_hand(None), HAND_RIGHT);
    }
}
