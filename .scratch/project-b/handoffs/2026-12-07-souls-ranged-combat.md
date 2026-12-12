# Souls ranged combat, stealth and alchemy looks: session handoff

Status: landed
Owner: Claude Code / Fable 5.2
Branch: none open (everything below is on `main`, last commit `506f3d1e6`)
Issue: none
Next: Play the bow in game against the "not checked in game" list, then take the first item of "Not done".

This note covers one long session (2026-12-05 to 2026-12-07). Everything named here is on
`main` and passed the push CI. Almost none of it has been confirmed in game by the owner
beyond the reports quoted below; treat "landed" as source that compiles and passes its tests.

## What landed

Ranged stance (`crates/benilla-souls/src/ranged.rs`, `crates/benilla-app/src/souls/bolts.rs`,
`integrations/ale/rustwrath_souls.lua`):

- **The cycle** (`486780da4`). A shot is a whole draw, release and recovery. The Load clip
  plays out, a held button holds the draw, the fire clip plays out, and the next draw begins
  only when the driver stops showing that clip. Presses inside the cycle are dropped. The
  weapon's attack speed (its delay over its attack time now) is the rate of all three clips.
- **The draw on the move** (`0b35912f7`). The hold sits in the driver's cast-hold slot; the
  retarget keeps its Elden Ring legs under the stock upper body.
- **Targeting** (`3ac506e77`, `ddb15980d`). From the hip an assist zone at the screen's centre
  picks; a lock (else the WoW target) comes first and no longer steers the camera in this
  stance; manual aim (right mouse) is unguided.
- **Unguided flight** (`ddb15980d`). `ranged::arrow_flight` steps each arrow under its own
  speed and gravity and resolves the first body or scenery in its way. The missile mover only
  shows it (`bolts::arrow_place`). The script: `LOOSE` at the release, `ARROW` at the hit.
- **What flies**. Arrow 85 yd/s at 0.6 of gravity, bolt 110 at 0.4, thrown 55 at 1.0, bullet
  90 and flat, wand bolt 45 and flat. Strength adds up to a fifth to a bow's speed; a wand's
  speed follows Intelligence against the level's expected, bounded at 15 %.
- **Wands** (`11e791846`). A wand is the script's shot: no draw, its own cast clip and bolt
  (`bolts::fly_wand_bolt`), its own roll in its own school through `DealDamage`.
  2026-12-11: with the ER bake's `spells.txt` loaded, a wand's and a catalyst's bolt fly as
  their Elden Ring spell's bullet (`er_fx::fly_bolt`, called beside `fly_wand_bolt` and
  `fly_spell_bolt`), riding the bolt's own flight; the WoW model then flies unseen
  (`bolts::ER_FX_BOLTS`). Wand school: fire Flame Sling, nature/holy Lightning Spear, else
  Glintstone Pebble.
- **Stuck arrows** (`48cbc129d`, `6f98ba4bf`, `506f3d1e6`). An arrow or bolt that strikes is
  left there (`bolts::StuckArrow`): placed by its tip, at 0.75 size with 0.4 of its length in,
  fixed in scenery, a child of the struck bone's anchor in a unit. Five minutes, a cap of 40.
- **Draw damage** (`48cbc129d`). The client sends the draw's progress; the script's
  `draw_multiplier` makes 0.8 of a draw exactly the ranged roll and a full draw 1.7.
- **Sounds and reticle** (2026-12-07). The weapon's own pull, release, flight loop and hit
  sounds, read off its visual row (`bolts::shot_sound`, `fly_arrow`, `impact_sound_at`); the
  reticle shows the draw filling and marks a hit. Unheard and unseen in game.
- **Review fixes** (2026-12-07, after `19bfaddd4`). `LOOSE` and `ARROW` name the flight's
  token, so an arrow lands its own shot (it took the oldest kept: after a miss, the missed
  arrow's draw). `SHOT` names the fire clip's release time, so a homing hit lands with the
  arrow shown. The reticle goes red only when the shot as it would fly strikes an enemy (its
  fall and scenery count). The dead and ghosts loose nothing. A shot whose stamina ran out
  during the draw still goes (it played its release and loosed nothing). The script's check
  of a draw against the time since the last shot allows a hasted draw. Unseen in game.
- **Dodge cancel** (`486780da4`). After the arrow's release a dodge ends the shot's recovery
  0.35 of the way through the rest of the fire clip; a swing keeps the kit's own cancel frame
  unless `dodge_cancel_melee` sets one.

Stealth (`3ac506e77`): hiding breaks on the first hit that lands, a swing's or an arrow's, not
on the wind-up, the swing, the draw, the release or the flight. The client keeps the crouch
through a swing and stands when its hit lands.

Earlier in the session: all 677 alchemy effects audited and tuned, automatic looks for every
effect, per-brew cooldowns, script-side strike crits, projectile seek halved with target
leading, Show Helm/Cloak fixed and per-slot hiding, the Taste for Blood/Overpower fix.

Added 2026-12-08 and 12-09 (later sessions), none seen in game yet:

- Hip shots reach 70 yd and aimed ones 350; a full draw flies flatter, more with Strength and
  better ammunition (`ranged::draw_lift`, `[live]` `draw_lift`).
- Bows fly arrows, crossbows arrows (no bolt model exists), guns bullets at 220 yd/s with no
  drop (`bolts::bullet_display`).
- A bullet or thrown weapon striking scenery shows nothing, only the weapon's own hit sound if
  it has one: the Multi-Shot flash it burst in was removed (owner, 2026-12-12, "blop").
  It blinked twice because a one-pass effect outlived its clip by a frame and replayed its
  opening burst; `one_pass_expiry` (`entities/spell_fx/lifecycle.rs`) ends every such effect in time.
- A bow, crossbow or gun shot spends one selected arrow or bullet (script `spend_ammo`,
  `K.SHOT_SPENDS_AMMO`); with none left it still flies unless `K.SHOT_NEEDS_AMMO`.
- Walking over a stuck arrow in scenery or a dead body picks it up (`[live]`
  `arrow_pickup_yards`, `PICKUP`); each gives one back at `K.AMMO_RECOVER_CHANCE`, never more
  than were spent since login.
- Ranged creatures caught in melee hop back out of it (script `kite`, `K.KITE_*`), and are
  let off the pacify past their reach so they shoot (`K.RANGED_FREE_YARDS`).

## Not checked in game

The owner reported on these and they were fixed in turn; the last fix of each is unconfirmed:

- Stuck arrows after `506f3d1e6`: that an arrow sits in the part it hit and stays there when
  the creature falls. Three screenshots drove three fixes; the third is unseen.
- Bow damage after `6888d5511`: a draw held about a second should arrive `drawn 1.00` in
  `Server.log`. Note the curve changed again after that (`48cbc129d`): 0.8 is now exactly 1x.

Never reported on at all:

- The full cycle's feel, attack speed on the clips, the dodge cancel window.
- Unguided manual aim: holdover at range, body hits, headshots off the impact.
- Scripted wands: the cast clip, the bolt's look, school damage in the log.
- Hip-fire assist zone size, the lock's free camera in the ranged stance.
- Stealth kept through a swing that misses; a sneak attack from a crouched swing.
- Overpower under Taste for Blood, the Hide Equipment window (`/hideslots`), automatic
  alchemy looks, projectile lead.

## Not done

Asked for and not built:

- **Arrows in moving props.** Server-spawned GameObjects (doors, transports) are not in the
  flight's scenery set (`bolts::Scenery` reads `PickOccluder`: terrain, WMO faces, static
  doodad hulls). Arrows pass through them and nothing sticks. It needs their hulls in the ray
  first; then `StuckArrow` can be parented to the struck collider's entity.

Known gaps I left:

- The arrow model's length is measured off its parts' bounds (`ranged::model_extent`) and has
  never been seen: the client's stdout is not captured under the dx launch, so the
  `an arrow stuck ... yd long` line cannot be read. If arrows sit wrong in scenery, check
  that number first (`[live]` `arrow_length` is the fallback).
- A thrown weapon does not stick: its model tumbles for as long as it is shown.
- A wand's dodge-cancel window and recovery deadline use a one-second fallback: the cast
  clip's id is only known a frame after the bolt is sent (`bolts::WAND_CAST_ANIM`).
- A scripted wand hit is direct school damage, not the stock Shoot: nothing that procs on
  that spell fires. mod-ale's `DealDamage` with a spell id deals 0 (its branch never fills the
  damage in), so the school form without a spell is used.
- Manual aim is unavailable while a lock is held (`ranged::may_aim`).
- A jump from standing shows the jump alone, without the draw.
- The reticle's sight of a shot (`ranged::flight_strike`) starts at the chest, not at the bow
  hand the mover launches from, and a wand's release time is not sent (the script's 120 ms).
- Ammunition is spent (2026-12-09), but with none left a shot still flies: the client looses
  the arrow before the script answers, so refusing it needs the client to check first.
- Spell casts are no action of the Souls engine, so the dodge cancel does nothing for them: a
  dodge already goes at any time.

Open from before this session:

- Training dummies refuse the strike spell (raw damage, no procs).
- Enchant procs have no looks.
- `rw_native`'s PostProcess does not compute a live-loaded spell's crit-capable mark; the
  script rolls crits itself until a server restart (`CONTRACT.md`, "Not computed").
- The Wrath aura translation writes `flags & 0x7` where `unit_aura()` tests `& 0x0E`
  (documented in a code comment, not fixed).
- The client froze once after a live patch of `d29b5ff4e` (the server received nothing);
  the cause is unproven. Later patches with changed system parameters applied without it.
- The roadmap's own list: `docs/architecture/souls-er-combat-roadmap.md`, "Still open".

## Numbers that are guesses

Every one has a `[live]` setting in `souls.toml` or a constant in the script:

- Client: `<arrow|bolt|bullet|thrown>_speed`, `<...>_gravity`, `wand_speed`,
  `wand_speed_span`, `wand_release` (2026-12-10: the share of the cast clip a wand bolt leaves at, 0.4), `bow_strength_bonus`, `hip_zone_across`, `hip_zone_up`, `shot_range`,
  `shot_body`, `full_draw_seconds`, `dodge_cancel_shot`, `dodge_cancel_melee`,
  `shot_haste_share`, `arrow_embed`, `arrow_stuck_scale`, `arrow_length`, `arrow_body_slack`,
  `arrows_stuck`, `arrow_stuck_seconds`. Switches: `arrows_stick`, `wand_script`,
  `crouch_swings`, `ranged_lock_steers`, `aim_hold`, `crosshair`.
- Script (`rustwrath_souls.lua`): `K.WAND_DAMAGE` (2026-12-10, 1.5), `K.SHOT_QUICK`, `K.SHOT_BASE_DRAW`, `K.SHOT_FULL`,
  `K.SHOT_DRAW_CURVE`, `K.SHOT_OVERDRAW_CURVE`, `K.SHOT_HEAD`, `K.SNEAK_MULTIPLIER`,
  `K.SHOT_PACE`, `K.SHOT_HIP_RANGE_YARDS`, `K.SHOT_RANGE_YARDS`.
- The expected Intelligence for a level (`ranged::expected_intellect`): 20 + level + level
  squared over 10.

## Checks that exist

- Rust: unit tests in `ranged.rs` and `input.rs` for every pure piece (picks, flight step,
  capsule test, curve inputs, cycle windows, tip placement). The push CI runs them.
- Script: `integrations/ale/audit/souls_shot_test.lua`, a mock world for swings, shots,
  `LOOSE`/`ARROW`, wands and hiding. Run it before putting the script live:
  `python integrations/ale/audit/run_lua_test.py integrations/ale/audit/souls_shot_test.lua integrations/ale/rustwrath_souls.lua`
  (lupa; it must print `souls shot: all ok`).
- The push CI is the short Windows job: format, `cargo check`, library tests. Clippy, the
  full tests, doc links and the live-code check are skipped on push and sit behind the manual
  dispatch. None of this session's code has been through clippy.

## How this was worked

- Edits in a worktree, one push of `HEAD:main` per task, then the client checkout is
  fast-forwarded so dx patches the running client. Script changes are copied to the server's
  `lua_scripts` after checking the live file equals `HEAD`; the reload shows in `Server.log`.
- Everything is written to hot-patch: no new fields on types held in memory, new systems as
  a line in a Souls dispatcher (`combat_pass` in `benilla-souls/src/lib.rs`), new state in the
  live store. A changed `live_state!` struct resets itself by its layout.
- A loaded spell row cannot change: 857604 and 857605 are retired shot rows, 857606 is the
  current one. Souls owns 857600 to 857609; 857607 to 857609 are free.
- There is no compiler in the loop (the owner builds). The rig's per-bone transform
  (`RigPose::model`) has its origin at the bone; reading it as a skinning matrix cost a round.
