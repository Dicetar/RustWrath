# Souls combat: the Elden Ring feature set (roadmap and status)

The Souls mode ([RFC](rfc-modular-souls-combat.md), [profiles](souls-combat-action-profiles.md),
[authority](souls-combat-client-authority.md)) runs the owner's ER kit
(`benilla-config/combat/player.kit`) in the client's playback engine. This page lists every ER
combat feature, where it lives, and what still needs the server.

## The toggle

- **Global, at runtime.** `F10` flips the client's *requested* mode. On, every Souls system runs;
  off, each resets its own state the same frame, so stock movement, facing, targeting and
  combat return. Turning it on re-reads `player.kit` and `souls.toml`, so a changed kit or
  switch applies without a restart.
- **Per feature.** `benilla-config/combat/souls.toml` has one switch per feature and the binds.
  A missing file means every feature on and the default binds; a file that does not parse is
  ignored, with a warning naming the problem, and the previous configuration stays.

```toml
[features]
root_motion = true
turn_lock = true
lock_on = true
lock_targets = true  # the lock is the WoW target; Tab or a click onto a foe moves the lock
heavy = true
charge = true
sprint = true
running_attacks = true
guard = true
guard_counter = true
iframes = true
hits = true
hit_stop = true
hit_shake = false
engage_on_hit = true
hud = true
turn_rate = true
poise = true
crouch = true
jump_attacks = true
left_hand = true
parry = true
server = true
enemy_strikes = true
retarget = true
retarget_locomotion = true
er_controls = true   # the Elden Ring layout below overrides the WoW bindings it names
free_camera = true   # the camera orbits freely, movement is camera-relative

[binds]  # A-Z, 0-9, F1-F12 (not F10), Space, Tab, Backquote, Escape, Enter, LeftShift,
         # LeftCtrl, LeftAlt, CapsLock, MouseLeft, MouseRight, MouseMiddle, Mouse4, Mouse5;
         # the combat binds (light to parry) take a "Shift+" prefix
light = "MouseLeft"
heavy = "Shift+MouseLeft"
guard = "MouseRight"
parry = "Shift+MouseRight"
left = "Mouse5"
dodge = "Space"
lock_on = "Q"
lock_on_alt = "MouseMiddle"
crouch = "X"
jump = "F"           # runs JUMP
interact = "E"       # the selection in reach, else the nearest usable thing in front
use_item = "R"       # runs [controls] quick_item
walk = "LeftAlt"     # hold to walk
cursor = "LeftCtrl"  # tap: cursor up for the action bars and panels; tap again: back

[controls]
quick_item = "ACTIONBUTTON12"
cursor_keys = ["Escape", "B", "C", "P", "M", "L", "N", "O", "I", "K", "U", "H", "J"]
```

## The Elden Ring layout (`er_controls`)

- **Orbit.** With the mode on the cursor is hidden and the mouse orbits the camera. Left click is
  the light attack, Shift+left the heavy, right click the guard, Shift+right the parry. The world
  neither selects nor turns with those buttons while the camera orbits.
- **Cursor.** A tap of `LeftCtrl` alone brings the cursor up: both buttons are the stock ones
  again, so the action bars, the panels and world clicks work as ever. Another tap puts it away.
  A panel key (`cursor_keys`) or an interaction that opens a window brings it up too, and the
  next movement key puts it away.
- **Keys.** A key the layout names runs no WoW binding of its own (Space no longer jumps, Q and E
  no longer strafe). `F`, `R` and `LeftAlt` run `JUMP`, the quick item and `TOGGLERUN` instead.
  Every other key keeps its binding, so `1`-`=` cast from the hotbar without the cursor.
- **Free camera** (`free_camera`). Movement is camera-relative: W/A/S/D and the turn keys name a
  bearing off the camera, the body turns toward it at 720°/s and runs. An action's first 3 kit
  frames snap to the held bearing (a roll or a swing goes where the stick points). Lock-on picks
  what the camera looks at and swings the camera behind the body toward the target. Off, the
  orbit turns the body as right-button mouselook does.
- **F10 off**, or `er_controls = false`: nothing is claimed, and the cursor, the buttons and every
  binding are stock.

## Features

| ER feature | Status | Where | Switch |
|---|---|---|---|
| Equipped main-hand kit (dagger, swords, axes, maces, polearm, staff, fist, spear), re-picked on weapon change; missing file → player.kit → stock | done; owner runs `scripts/import-kits.ps1` | `combat_kit.rs`, `scripts/combat-kits.csv` | — |
| Light chain (Light1–5), roll/backstep follow-ups | done (kit slice) | `combat_kit::resolve_press` | — |
| Dodge on release, direction from held keys, backstep standing | done | `souls/input.rs` | — |
| Late-recovery dodge cancel (owner, 2026-12-06). A swing: the kit's own cancel frame, read from the game's data per attack, with the press held from the kit's dodge-input frame; `dodge_cancel_melee` sets one share of the recovery after the last hit for every swing instead (0 at the hit's end, 1 at the action's; unset or negative keeps the kit's). The frames are the action's own, which attack speed runs faster, so the window keeps its place. A shot: after the arrow's release (the ranged row). A dodge pressed up to 0.4 s before a tuned window waits for it. A spell: before it leaves a dodge goes at any time and ends the cast; after, from the motion's next-cast frame | done, not checked in game | `souls/input.rs` (`late_dodge`, `melee_cancel_open`), `souls/ranged.rs` (`dodge_gate`) | `[live]` `dodge_cancel_melee`, `dodge_cancel_shot` |
| Sprint (hold dodge while moving), stamina drain | done; ×1.4 run speed from the server script | `souls/input.rs` | `sprint` |
| Running light/heavy (RunLight/RunHeavy) | done | `souls/input.rs` | `running_attacks` |
| Heavy chain (Heavy1→Heavy2) | done | `souls/input.rs` | `heavy` |
| Charged heavy: hold charges, release in the window swaps to the uncharged swing (refunded) | done | `souls/input.rs` | `charge` |
| Root motion (rolls, steps, lunges move the body) | done, chased by the controller at stock speeds | `souls/drive.rs` | `root_motion` |
| Movement cancel of recovery | done | `souls/drive.rs` | `root_motion` |
| Turn lock in no-turn windows | done | `souls/drive.rs` | `turn_lock` |
| Lock-on (toggle, auto-pick, break at range/death), A/D circle | done | `souls/targets.rs`, `souls/drive.rs` | `lock_on` |
| Under a lock (and the ranged aim) a sprint and a roll go where the held keys point, in any of eight directions, the camera staying on the target; a roll with no key is the backstep. Before 2026-12-06 the body stayed on the target: a sprint strafed or back-pedalled and a roll was one of four side rolls | done, not checked in game | `souls/drive.rs` (`ROLL_YAW`), `souls/input.rs` | `lock_on` |
| Ranged stance: the ranged key draws the ranged weapon, light shoots it. Without a lock, holding the guard bind (right mouse) aims: the body turns to the camera's line and strafes, the camera moves over the shoulder, and a crosshair at the screen's centre aims the shot (red on a unit it would take). The target (owner, 2026-12-06): manual aim is unguided (owner, 2026-12-06): no target is picked. The arrow leaves the bow toward the point the reticle is on, at its own launch speed, falls with its own gravity, and the first thing in its way takes it, an enemy's body (an upright capsule, feet to overhead anchor, at least half a yard thick) or the scenery, within five times the weapon's base range (35 yd, so 175). The client steps the flight (`ranged::arrow_flight`; the missile mover shows it) and reports a body struck (`LOOSE` at the release, `ARROW` at the hit, with the head or not). What flies: an arrow 85 yd/s at 0.6 of gravity, a crossbow's bolt 110 at 0.4, a thrown weapon 55 at 1.0, a bullet 90 and flat (every shot's speed before); Strength adds up to a fifth to a bow's speed (all of it at 10 Strength a level). A wand is the script's shot too (owner, 2026-12-06), so its manual aim is unguided like the rest: it has no draw, the press casts it, `bolts::fly_wand_bolt` plays the wand's own cast clip and flies its own bolt (the look the stock Shoot borrows from the wand's visual row), that clip is the cycle's recovery, and the script lands the wand's roll in the wand's school. Its bolt flies 45 yd/s with no gravity, and the speed follows Intelligence against the level's expected (20 + level + level squared over 10): a quarter of the difference, never more than 15 % either way. `[live]` `wand_script` off, a wand casts the stock Shoot again (aiming, at the unit under the crosshair; the Intelligence speed is then only shown, the server landing the damage on the spell's own clock). A lock (or, with none, the WoW target) is the enemy chosen outright: it comes before the hip's assist and is shot at the base range wherever the body and the camera look; in this stance the lock turns neither the camera nor the body, except that a held draw turns the body to the target. From the hip an assist zone at the screen's centre (14 degrees either side, 10 up and down) picks, of the enemies in sight within the base range and inside the zone, the one whose aim point is nearest the centre; with none the arrow flies level along the camera's line and strikes nothing. Scenery between the bow and the target takes the arrow. A shot is a whole cycle (owner, 2026-12-06): pressing light plays the weapon's stock Load clip to its end and nocks an arrow on a bow (the string bends to the hand); a tap looses at the Load's end, a held button holds the draw; the fire clip then plays out, one arrow leaves at its release key, and the next draw may begin only when the driver stops showing that clip. Presses inside the cycle are dropped. The weapon's attack speed (its own delay over its attack time now) is the rate all three clips play at, so haste shortens the whole cycle (`[live]` `shot_haste_share`, 1). A roll during the draw gives it up with no arrow; after the arrow has left, 0.35 of the rest of the fire clip in, a dodge ends the recovery (`[live]` `dodge_cancel_shot`), and one pressed up to 0.4 s sooner waits for that moment. A clip the driver never showed is not waited for and each phase has a deadline off its clip's length, so nothing leaves the bow locked. The draw's progress is sampled at the release (owner, 2026-12-06): the time held from the press, at the weapon's attack speed, over a full draw's second (`[live]` `full_draw_seconds`), the Load clip's own time included (a tap is held as long as that clip runs); held on, it stays at 100 %. The script's curve makes the damage of it: 80 % of a draw is exactly the ranged roll, a full draw the full-draw bonus (1.7), no draw 0.7, with a power of its own on each stretch (`K.SHOT_BASE_DRAW`, `K.SHOT_FULL`, `K.SHOT_QUICK`, `K.SHOT_DRAW_CURVE`, `K.SHOT_OVERDRAW_CURVE`). An arrow or a bolt that strikes stays there (`bolts::StuckArrow`, the missile's own model with its flight taken off), at 0.75 of its flying size and with 0.4 of its length in. It is placed by its tip: the stock arrows' origin is the tail, so one planted by its origin went through whole and stood out the far side (owner, 2026-12-06); the model is measured off its parts' bounds (1.2 yd when it cannot be). In scenery it is fixed; in a unit the tip goes no further than the bone nearest its line, and it rides that bone as a child of its anchor (`ranged::stuck_arrows`, `RigPose::anchor_for`: the rig seats the anchor on the bone every frame, as it does a held weapon's), at its place and angle in the bone's frame; the body's own surface is taken to lie up to a quarter yard inside the flight's capsule (`[live]` `arrow_body_slack`), so it moves with the model through its clips and its death. It goes with its host, after five minutes, 300 yd from the player, or as the oldest past 40. Sounds (owner, 2026-12-07): the Souls shot is no spell packet, so none of a stock shot's sounds rang; they now come off the weapon's own visual row, as the stock shot's do: the pull at the draw and the release at the loose (`bolts::shot_sound`; BowPrecastOneshot and BowRelease for a bow, GunPrecastOneShot and GunRelease for a gun), the flight loop (ArrowLoop) and the hit on a unit (ArrowThrowHit, with its flinch) through `bolts::fly_arrow`, the same hit sound where an unguided arrow strikes scenery, and a wand's launch. The reticle shows the draw from the hip as well as aiming: its ticks close in as the draw fills, gold from 0.8 of a draw and bright at a full one, and a hit is marked with a cross, red for the head. A shot that cannot home (scenery before the unit, or the hip finding none) is loosed unguided too, so it can strike and stay. A bullet, a thrown weapon and a wand's bolt leave nothing; server-spawned objects (doors, transports) are not in the flight's scenery, so nothing sticks in them yet. Aimed with the crosshair on the head it is a headshot (x1.5); from hiding on an unaware creature a sneak attack (x2.5). The client flies the arrow (`bolts::fly_arrow`, 90 yd/s, the ammunition's model or Rough Arrow's; a thrown weapon flies itself, a gun only its chosen ammunition) and the script lands the hit when the arrow would arrive (`SHOT`, spell 857606, instant), so the shooter walks, strafes and rolls between shots and stays hidden through the draw, the release and the flight; a new draw may begin 0.35 of the weapon's attack time after the last shot. Standing, the draw clips are whole-body stock clips. On the move the draw stays: the hold sits in the animation driver's cast-hold slot (`bolts::hold_draw`), which plays it on the torso over the gait and carries it across a start and a stop, and the retarget keeps its Elden Ring legs under that stock upper body (`ranged::draw_clip`). A jump from standing still shows the jump alone. No ammunition is spent. A server without the script gets the stock ranged spell | done, not checked in game | `souls/ranged.rs`, `rustwrath_souls.lua` (`on_shot`) | `ranged`; `[live]` `aim_hold`, `aim_shoulder`, `aim_rise`, `crosshair`, `shot_pace`, `shot_range`, `aim_assist`, `hip_zone_across`, `hip_zone_up`, `ranged_lock_steers`, `shot_haste_share`, `dodge_cancel_shot`, `<arrow|bolt|bullet|thrown>_speed`, `<arrow|bolt|bullet|thrown>_gravity`, `bow_strength_bonus`, `wand_speed`, `wand_speed_span`, `wand_script`, `shot_body`, `full_draw_seconds`, `arrows_stick`, `arrows_stuck`, `arrow_stuck_seconds`, `arrow_stuck_scale`, `arrow_embed`, `arrow_length` |
| Lock-on is the WoW target: a lock selects its unit (target frame, server selection); Tab or a click onto an attackable unit moves the lock, onto anything else releases it | done | `souls/targets.rs` (`lock_follows_target`), `target/by_name.rs` | `lock_targets` |
| I-frames: an incoming hit in a dodge's i-frames does not stagger | done; with the server script a strike in them is a dodge (no damage) | `combat_playback.rs` | `iframes` |
| Stagger: an incoming hit interrupts until the attack's first hit | done (kit slice) | `combat_playback.rs` | — |
| Guard: hold to block, stamina per guarded hit, guard break at zero | done; with the server script a guarded strike deals 30 % | `souls/input.rs` | `guard` |
| Guard counter: heavy right after a guarded hit; the window is 1 s from the guarded hit (`[live]` `guard_counter_seconds`, 0.2..3, owner tuning 2026-12-07) | done | `souls/input.rs` | `guard_counter`; `[live]` `guard_counter_seconds` |
| Hit detection from the kit's blade (reach, arc, per-hit windows) | done (client test) | `souls/targets.rs` | `hits` |
| Hit-stop; the player's clips pause for the stop. The kit's own freeze per hit, times `[live]` `hit_stop_scale` (1) and at least `[live]` `hit_stop_min_ms` (0), so a hit the kit gives no freeze can still be felt (2026-12-07) | done | `souls/targets.rs` | `hit_stop`; `[live]` `hit_stop_scale`, `hit_stop_min_ms` |
| Camera jolt on a landed hit, for the length of the hit-stop | done; off by default (a jolt on every hit read as a stuttering camera in a melee) | `souls/targets.rs`, `camera_shake.rs` | `hit_shake` |
| Attack steps at the clip's pace | done, not yet checked in game: an attack's root motion moves the body at the pace its clip moves, no faster than a run (`drive::step_pace`). It was chased at run speed past a quarter-yard deadband, so every stepping swing moved in jolts and the camera with it | `souls/drive.rs` | `root_motion` |
| Damage: weapon roll × motion value, cleave falloff, blob share | done by the server script; without it a landed hit starts stock melee | `souls/targets.rs`, `souls/server.rs`, `integrations/ale/rustwrath_souls.lua` | `server` (`engage_on_hit` without it) |
| Stock auto-attack off while the mode is on | done by the server script (blocks `CMSG_ATTACKSWING`) | `rustwrath_souls.lua` | `server` |
| Enemy telegraphs: sweep (90° half-cone), thrust (20°, +1 yd; reach is centre to centre, the stock melee range + 0.3 yd), slam (circle, ×1.5 windup), orange/blue/purple bars; model-authored attack sequences scaled to land their impact at windup end; creatures stop melee and wind up strikes (40 % of attack time, 0.6–1.5 s), a windup bar over them, the client judges reach/cone/i-frames/parry/guard | done (server script + client) | `souls/server.rs`, `souls/hud.rs`, `rustwrath_souls.lua` | `enemy_strikes`, `server` |
| Enemy stance break: hits cost the creature stance (30 + 2/level, ×2 elite; 10 per 100 % motion value), at zero it is stunned 3 s, its strike and casts cancelled, and a ×3 riposte opens | done (server script; the client shows the gold riposte marker) | `rustwrath_souls.lua`, `souls/server.rs` | `server` |
| Stance-break critical | light from the front in melee range plays Critical or Heavy1; the server consumes the opening once and applies defended critical damage | `souls/targets.rs`, `souls/server.rs`, `rustwrath_souls.lua` | `server` |
| Weapon skills and attunements (Ashes of War and affinities; spec `docs/superpowers/specs/2026-12-09-weapon-skills-attunements-design.md`). Every grouped weapon rolls one skill (13: 5 common, 8 named) and one attunement (Standard, Heavy, Keen, Quality, Magic, Cold, Fire, Sacred, Lightning, Blood, Poison). The skill key (`[live]` `skill`, Mouse4) sends `SKILL_START`; the server checks the weapon, the cooldown and the mana (8 % of max mana + 1 + level/5, charms off it), then lands one `SKILL_HIT` with its own motion value, area and element (+1 % damage per 100 mana spent). An attunement splits each hit at damage calculation: an elemental part skips armour, and Blood and Poison build bursts. Stones change them: Common Skill/Attunement Stones (861020/861021, sold by weapon merchants), named stones (861022/861023) dropped by promoted creatures (elite 4 %, boss 25 %), and leads; the stone-lore NPC (entry 20369, beside each bounty innkeeper) breaks weapons into stones. HUD chip by the stamina bar, tooltip lines | built 2026-12-10, not checked in game; client needs a full rebuild | `rustwrath_weapon_skills.lua`, `rustwrath_souls.lua` (`land_attack`), `rustwrath_souls_bounties.lua` (leads), `benilla-app/src/weapon_skills.rs`, `benilla-souls/src/skill.rs` | `[live]` `skill` |
| Backstab | light in melee reach from the rear 90° of a creature not targeting the player; server rechecks the opening | `souls/targets.rs`, `rustwrath_souls.lua` | `server` |
| Creature hit reactions: light flinches, heavy stance damage interrupts a windup, stance break takes priority | per-creature cooldowns; interrupted strikes deal no damage | `rustwrath_souls.lua` | `server` |
| Other Souls players' swings, parries and dodges use the local kit's ER clips; unknown ids or missing bake/rig fall back to generic | done; at most 16 bodies, 512 bones each | `souls/server.rs`, `souls/retarget.rs` | `server` |
| Stamina bar, mode chip (teal while the server answers), lock-on marker (gold while a riposte is open) | done | `souls/hud.rs` | `hud` |
| Turn-rate caps (`turn` windows, degrees a second) | done | `souls/drive.rs`, `player/controller.rs` | `turn_rate` |
| Poise: each hit taken costs poise and does not interrupt; at zero it breaks and staggers; refills 30 s after the last hit | done (prediction only, authored numbers) | `souls/input.rs`, `combat_playback.rs` | `poise` |
| Hyperarmor: inside a heavy's windup and swing a hit costs half the poise | done (prediction only) | `souls/input.rs` | `poise` |
| Crouch (toggle) and the crouch attack (light from a crouch) | done; the stealth crouch pose (StealthStand/StealthWalk) on our body, ×0.5 run speed and the pose for others from the server script | `souls/input.rs` | `crouch` |
| Crouch stealth: hidden while crouched out of combat; per-creature suspicion from sight (cone, line of sight, light, stillness) and noise (movement, armour past leather); look at 30, investigate at 65, attack at 100; broken by the first of the player's hits that lands (a swing's or an arrow's; owner, 2026-12-06: not by the wind-up, the swing, the draw, the release or the flight, and not by a swing or an arrow that strikes nothing or only scenery; the body stays crouched through a swing and stands when its hit lands, `[live]` `crouch_swings`), damage taken, combat, sprint, roll or mount, back 4 s later; a ×2.5 sneak attack on an unaware creature, judged as the hit lands; rogues also get their Stealth (no slow) and are noticed at half; the HUD's eye meter | done in source and live on the server; client not yet built; numbers are estimates | `integrations/ale/rustwrath_souls.lua`, `souls/server.rs`, `souls/hud.rs` | `crouch`, `hud` |
| Jump attacks (light/heavy in the air) | imports authored `JumpLightLand`/`JumpHeavyLand` rows where present | `souls/input.rs` | `jump_attacks` |
| Left-hand chain | done; needs `LeftLight1…` or `PairedLight1…` rows (the importer's opt-in) | `souls/input.rs` | `left_hand` |
| Dual wield | done: with a weapon in each hand (main held in one hand) the guard bind swings the left hand instead of guarding (a shield still guards); two types take the off weapon's `LeftLight…` chain (`combat_kit::with_left_hand`), the same type is power stance (`PairedLight…` first; the importer takes paired rows for every one-handed weapon, so re-run `import-kits.ps1`); off-hand hits report `off` and land through 857603 with the off hand's roll | `combat_kit.rs`, `souls/input.rs`, `souls/server.rs`, `rustwrath_souls.lua` | `left_hand` |
| Grip: any weapon in one hand or both | done, not yet checked in game: the grip key (`G`) or held interact + `grip_right` switches the right-hand weapon between one hand and both (a one-handed weapon's `-twohand` kit with the server's two-hand bonus; a two-handed weapon's `-onehand` kit, which `import-kits.ps1` now writes, so re-run it); held interact + `grip_left` takes the left-hand weapon in both hands (its kit, every hit the off hand's, the bonus by the off weapon). The other hand's item is put away where its sheath is and a left-hand weapon so held moves to the right hand (`entities::GripStow`, a local pose the server is not told of). A shield is taken in both hands too: the reference's Shield moveset (`shield-twohand.kit`, a new row of `combat-kits.csv`, so re-run `import-kits.ps1`), it stays strapped to its forearm, and its bash is the shield's own roll on the server (block value plus a share of Strength, landed raw). With a weapon in both hands the left wrist is put where ER's is from the right one, so both hands are on the hilt (`retarget::RigMap::join_hands`) | `combat_kit.rs`, `souls/input.rs`, `entities/equipment` | `two_hand` |
| Shield guard | done, not yet checked in game: ER grips its shield in the fist, 29 degrees off the forearm, so on WoW's forearm mount the guard pose turned the board 45 degrees aside and 22 down. In a shield guard the left forearm takes the ER shield's facing, stood upright, and lies flat behind the board (`retarget::Pose::shield_face`). Held while moving, the guard's upper body keeps the facing it stands with over the gait's legs, and a blended head always keeps its model-space direction (`retarget::blend_upper`) | `souls/retarget.rs` | `retarget_locomotion` |
| Pose dump | done: the `pose_dump` key (`F9`) writes the local player's posed rig to `benilla-config/combat/pose-dump.txt`: every bone's model-space position and rotation, the attachment points, the held items, which bones the retarget drives and the ER pose it drove them from. For checking a pose from its numbers, without a screenshot | `souls/retarget/dump.rs` | — |
| Parry: the `Parry` row's `iframes` window deflects a hit | done; needs a `Parry` row; with the server script a parried strike opens a ×3 riposte on that creature for 1.5 s | `souls/input.rs` | `parry` |
| Clip retarget: each kit action plays the ER clip it was read from on our own rig (spine, head, arms, legs by role; pelvis height) | done (local and relayed player actions); needs `benilla-config/combat/player_anims.bin` | `souls/retarget.rs` | `retarget` |
| ER locomotion: idle, guard, walk/run/sprint by direction, crouch idle/walk/run, airborne | done (nearby Souls peers also use idle/walk/run/sprint; clip rates are estimates) | `souls/retarget.rs` | `retarget_locomotion` |
| ER control layout: hidden-cursor orbit, mouse attacks and guard, `LeftCtrl` cursor toggle, claimed keys override their WoW bindings, jump/use item/walk remaps | done | `souls/controls.rs`, `bindings.rs`, `player/camera.rs`, `ui_script/input.rs` | `er_controls` |
| Attack speed | done, not yet checked in game: while a melee swing is the running action the playback clock runs faster, so the swing, its hit, its chain window and its recovery come sooner together. Rage gives +0.15 % a point (as before, but it used to scale the frames alone). The server's melee haste (Slice and Dice, Flurry, Bloodlust, haste rating, a slow) gives a quarter of itself, read off the body as the weapon's delay over its current attack time, inside −15 %..+30 % (`souls/haste.rs`; `[live]` `haste_share`, `haste_cap`, `haste_floor`). All of it together is held inside 0.7×..1.5× | `souls/haste.rs`, `combat_playback.rs` | — |
| Camera framing | done, not yet checked in game: with the ER controls on, the arrow keys (`cam_up`, `cam_down`, `cam_left`, `cam_right`) move the camera's orbit centre off the body in the camera's own plane, so the character sits lower, higher or to a side of the screen; an opposite pair held together puts that axis back. The offset is kept in `benilla-config/combat/camera-offset.txt`. The arrows stop being WoW's second movement keys while the layout is on | `souls/controls.rs`, `player/camera.rs` | `er_controls` |
| Interact key: the selection in reach, else the nearest usable thing in front (corpse loot, chest, door, mailbox, friendly NPC) | done | `souls/controls.rs` | `er_controls` |
| Free camera: camera-relative movement, the body faces where it runs, actions snap to the held bearing, camera-picked lock-on | done | `souls/drive.rs`, `player/controller.rs` | `free_camera` |
| Catalysts and spell slots: a staff (or a wand in the ranged stance) is a catalyst; the heavy casts the selected slot's spell; `T` cycles filled slots (`[live]` `spell_cycle_key`; Mouse4 is the weapon skill); a roll cancels the cast; the feet stay planted until the server holds a walking cast (S03-01), then the player walks. Spell damage and heals gain up to +40 % from the catalyst's stat. Slots (2, up to 10 with Memory Stones) are memorized at an innkeeper with `.memorize`. | done in source, not checked in game | `souls/catalyst.rs`, `souls/retarget.rs`, `player/walk.rs`, `assets/ui/SpellSlots.xml`, `integrations/ale/rustwrath_souls_catalysts.lua` | `[live]` `spell_cycle_key` |
| Casting as in Elden Ring (owner, 2026-12-12; design `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`): a cast is one action with a start, a loop while it waits and a release at the clip's own speed, never paused or slowed to fill time. A spell with a cast time that damages or heals is tapped or held for the same mana: a tap leaves at the end of the start with a share of the spell (0.35 to 0.80, its chain pace over its cast time), a hold rises to the whole spell at its cast time and to 150 % one second later, when it leaves charged. Taps chain through the file's quick casts. The client looses the spell and the server script lands the share (`FREE` with the share and hold, then `HIT`, or `LAND` for a spot on the ground). Control spells, summons, channels and instants stay whole. A cast costs 10 kit points of stamina at the press, a press during a cast is kept for 1 s, a roll goes from the clip's next-cast frame, and before the spell leaves a roll or a stagger ends the cast for no mana. With a movement key held the legs walk and only the upper body casts; standing, the whole body does. Casts from the action bar play the same motions on the server's time. Spells wear down stance: 5 for a tap, an instant or a channel's tick, up to 15 held, 25 charged, at most once a second on one target. Motions by the spell's kind and school: Glintstone Pebble, Flame Sling, Lightning Spear, Cometshard, Wrath of Gold, Flame Grant Me Strength, Heal, Comet Azur; needs `er-skill-arts.py extract` and `bake` and `import-kits.ps1` (an older bake shows stand-ins that still move) | done in source, not checked in game | `souls/cast_motion.rs`, `souls/cast_action.rs`, `souls/catalyst.rs`, `souls/retarget.rs`, `kit_import.rs`, `integrations/ale/rustwrath_souls_catalysts.lua` | `[live]` `cast_start_speed` (1.35) |
| The bow as in Elden Ring (owner, 2026-12-12): with its clips in the bake a bow's draw, hold and release are Elden Ring's, the longbow's, or the shortbow's for a bow of 2.4 s or less. The next draw may begin 20 (13) frames after the arrow leaves and a roll 26 (21), and a press before that is kept for 1 s; the draw's strength, the damage and the `shot_pace` floor are as before. WoW's clips run on unseen for the string and the arrow. A drawn bow stands and walks in stance bank 14, a crossbow or a gun in 16; their shots keep WoW's clips until the bow is accepted in game. Arrows, bolts and bullets wear down stance by 3 times the draw's multiplier, a headshot by half as much again, a wand bolt by 3 | done in source, not checked in game | `souls/bow_motion.rs`, `souls/ranged.rs`, `souls/retarget.rs`, `integrations/ale/rustwrath_souls.lua` | `[live]` `er_bow` (on) |
| Arts and perfect releases for archers and casters (owner, 2026-12-12: "bring new features"): the weapon skill's key with the ranged weapon drawn looses its Art, never the melee weapon's skill: Mighty Shot (a bow slower than 2.4 s, a crossbow, a gun) is one flat, fast shot at ×1.6 damage and ×4 stance, Barrage (a faster bow) five quick arrows at ×0.6. A catalyst whose weapon has no skill lays Terra Magica, a sigil that gives its caster 25 % more spell damage within 5 yd for 20 s. All cost mana as a weapon skill does (`ART <name>`, `SIGIL`; answered as `SKILL <9001-9003> OK\|NO`). A shot let go within 0.25 s of its full draw deals ×1.15, a spell let go as close behind its cast time ×1.25. The reticle shows a cast too: the ticks close over the cast time, green for the perfect moment, gold when whole, orange when charged, the dot red with a unit to home on. Out of a roll a draw begins at the roll's cancel frame, and draws and cast starts run ×1.5. The numbers are estimates | live, not checked in game | `souls/bow_art.rs`, `souls/ranged.rs`, `souls/cast_action.rs`, `souls/catalyst.rs`, `integrations/ale/rustwrath_souls.lua`, `rustwrath_souls_catalysts.lua` | the features above |

## The server half (ALE Lua, no rebuild)

`integrations/ale/rustwrath_souls.lua`, copied into the server's `run\lua_scripts` (ALE reloads it
by itself; deleting it turns it off). The client talks to it over addon self-whispers with the
prefix `RWSOULS` (`souls/server.rs`): `HELLO`, `MODE 1|0` every 10 s while F10 is on, `SPRINT`,
`CROUCH`, `HIT <mv%> <guids> <hands> [off]`, `SWING <action>`, `VERDICT <id> <outcome>`; the server answers
`STRIKE <id> <creature> <windup-ms> <base-reach> <mine> [sweep|thrust|slam]`, `RESOLVE`, `PARRIED`, `BROKEN`, `SWING`, and for the crouch stealth `EYE <0 standing|1 hidden|2 seen> <suspicion> <creature>` and `SNEAK <creature>`. The optional trailing shape preserves old-client parsing; absent or unknown means the legacy 60° half-cone. Entry policy is in `STRIKE_KIND_BY_ENTRY`; unspecified creatures sweep. F10 off sends `MODE 0` and the server hands every creature back to
stock AI. Without the script the client stays on the stock-melee fallback (`engage_on_hit`).
Install and side effects: `.scratch/project-b/server-rebuild-batch.md` item 2.

## Still open

- Retarget checks in game: the bone roles are found from the bind pivots and attachments, not
  checked against the HumanMale skeleton; hand roll and the weapon's angle come from the forearm
  aim; the locomotion clip speeds are estimates. Remote swim, mounts and airborne locomotion stay stock.
- Gameplay tuning of imported jumps, left-hand attacks and one-handed parries.
