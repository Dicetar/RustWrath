# Elden Ring Casting and Archery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Spells and bow shots play Elden Ring's motions, chain like swings, loop instead of freezing, and wear down stance.

**Architecture:** One pure state machine (`cast_action.rs`) runs every cast motion: start, loop, quick or charged cast. It
decides what the body shows and when the spell leaves. The combat engine runs a matching kit row beside it, which supplies
cancels, buffering, root motion and staggers. The server scripts take a damage share per cast and apply stance damage.

**Tech Stack:** Rust (Bevy client, `benilla-souls`, `benilla-app`, `benilla-combat-core`), ALE Lua, Python bake scripts.

**Spec:** `docs/superpowers/specs/2026-12-12-er-ranged-casting-design.md`

## Global Constraints

- **No stopped motion:** a cast is never paused and never slowed to fill time. It loops, then plays its release at the
  clip's own speed. Only a bow at the end of its draw may stand still.
- Tap and hold cost **the same mana**.
- Hot-patchable only: state in `live_state!` / the live store, settings in `[live]`, systems as `live::run` lines in
  `combat_pass`. No new fields on existing held types. New modules are fine (`docs/agents/live-code.md`).
- Agents run **no Cargo** and launch no client. Rust tests are written here and run in CI once, at the end. In between, read
  the editor's rust-analyzer diagnostics; they do not prove a build.
- Lua tests run through lupa only: `souls_catalysts_test.py` and `run_lua_test.py`. Never `run_lua.py` or `lua_syntax.py`.
- Never commit clips, kits or `extracted.rs`. The donor's tools stay unedited.
- The repo allows 20 targeted cases a task. This plan names exactly 20 new ones; add an assertion to one of them, not a new case.
- Push the task note alone when work starts (Markdown only, no CI run). One code push and one CI run, in Task 9. Commit locally after every task, ending the message with the `Co-Authored-By` line.
- Work only in `D:\Projects\wow\worktrees\er-ranged-casting`. Frames are 30 a second everywhere.
- The bow's aim, draw curve, flight, hip assist, headshots, stuck arrows and ammunition do not change.

## Review Focus

1. The heavy is tapped and released inside one frame, or before the press is read: it is a tap, not a hold. (Task 4)
2. The target dies or leaves while the cast loops: the spell still leaves, along the aim, and nothing hangs. (Task 6)
3. A hitch skips past a stage's end: the machine passes through every stage it missed, and the spell leaves once. (Task 4)
4. The server pushes back a cast from the bar after its release began: the body returns to the loop. (Task 4)
5. The catalyst is unequipped, the player mounts, dies or zones mid-loop: the motion and the engine row both end. (Task 6)

## Files

| File | Responsibility |
|---|---|
| `integrations/ale/rustwrath_souls.lua` | `spend_stance`; stance from shots |
| `integrations/ale/rustwrath_souls_catalysts.lua` | cast share, heals, ground, stance from spells |
| `scripts/er-skill-arts.py`, `scripts/er_vfx/bake.py` | the new clips, rows and effect cues |
| `crates/benilla-combat-core/src/kit_import.rs` | `Cast…` rows |
| `crates/benilla-souls/src/cast_motion.rs` (new) | the motion table, loops, shares: data and arithmetic only |
| `crates/benilla-souls/src/cast_action.rs` (new) | the state machine, and the system that runs its engine rows |
| `crates/benilla-souls/src/catalyst.rs` | presses, targets, sending; loses `ErCast` and `charge_step` |
| `crates/benilla-souls/src/{input,drive,retarget}.rs` | gates, movement, posing |
| `crates/benilla-souls/src/bow_motion.rs` (new) | bow clips and cancel frames |
| `crates/benilla-souls/src/ranged.rs` | bow rhythm; wand onto the state machine |

---

### Task 1: Shots and spells do stance damage (server)

**Files:** Modify `integrations/ale/rustwrath_souls.lua` (`land_attack` ~1908, `land_shot` ~2299). Test:
`integrations/ale/audit/souls_shot_test.lua`.

**Interfaces — Produces:**
- `RUSTWRATH_SOULS.spend_stance(player, unit, points) -> boolean`: spends `points` through every modifier `land_attack` uses
  today (charms, enchants, refill, stance guard, alchemy poise), sends the poise text, then breaks the stance or calls
  `react_to_hit`. False for an unmanaged, dead or already broken creature.
- `RUSTWRATH_SOULS.broken_bonus(unit) -> number`: `K.BROKEN_MULTIPLIER` while broken, else 1.
- Constants `K.SHOT_STANCE = 3`, `K.WAND_STANCE = 3`.

- [ ] **Step 1: Write the failing case** `shots_wear_down_stance` in `souls_shot_test.lua`, with its existing managed-creature
  helpers. It asserts:
  - a full draw (1.7) costs the creature 5.1 stance; a headshot 7.65; a wand bolt 3; a wand headshot 4.5
  - five full-draw headshots on a 32-stance creature send `BROKEN` once, and a sixth shot deals 1.35 times the fifth's damage
  - a swing at 100 % motion value still costs exactly 10
- [ ] **Step 2: Run, expect FAIL.** In `integrations/ale/audit`: `python run_lua_test.py souls_shot_test.lua ../rustwrath_souls.lua`
- [ ] **Step 3: Implement.** Move the stance block out of `land_attack` into `spend_stance`. `land_attack` still computes its own
  base cost (motion value, cleave, riposte, skill, parry, `buff.stance_pct`). `land_shot` multiplies its roll by
  `broken_bonus`, and after the damage spends `K.SHOT_STANCE * draw_multiplier(draw)` or `K.WAND_STANCE`, times
  `K.SHOT_HEAD` on a headshot.
- [ ] **Step 4: Run, expect** `souls shot: all ok`.
- [ ] **Step 5: Commit** `feat(souls): shots wear down stance`.

### Task 2: Cast share, heals, ground spells and spell stance (server)

**Files:** Modify `integrations/ale/rustwrath_souls_catalysts.lua` (`charge_of`, events 70, 68 and 71, `C.free`, `C.hit`,
`on_addon`). Test: `integrations/ale/audit/souls_catalysts_test.lua`.

**Interfaces — Consumes:** `RUSTWRATH_SOULS.spend_stance`, `broken_bonus`. **Produces** the wire (prefix `RWCAST`):
- `FREE <spell> <token> <cost> <power> <cooldown ms> <share> <hold>`: share in per mille, clamped to 350–1500; hold 0–1000.
  An older client's share field reads: absent or `0` is 1000, `1` is 1500; hold absent is 1000.
- `HIT <token> <guid>`: an enemy, a friend, or the caster.
- `LAND <token> <x> <y> <z>`: a ground spell, in WoW coordinates, within 60 yards.

- [ ] **Step 1: Write the failing cases:**
  - `a_cast_lands_its_share`: share 350 turns 100 damage into 35 (no catalyst bonus), 1500 into 150; 5000 is taken as 1500 and 10 as 350;
    an older line's `0` gives 100 and its `1` gives 150
  - `a_tap_scales_its_ticks`: ticks (event 68) on the target hit at 350 are scaled 0.35, on another target not at all, and not at all
    once the same spell lands whole
  - `friends_and_ground_take_their_spells`: `HIT` casts 2062 on the friend, then on the caster, and event 71 scales the heal by the share; a
    heal aimed at an enemy casts nothing; `LAND` calls `CastSpellAoF(x, y, z, spell, true)` once, and not at 61 yards
  - `spells_wear_down_stance`: points sent to `spend_stance` are 5 (hold 0), 10 (hold 500), 15 (hold 1000), 25 (share 1500), and 5 for a
    spell with no cast record; a second hit on that target inside 1000 ms sends none; ticks and heals send none; on a broken target
    event 70 returns 1.35 times as much
  - `a_lost_bolt_says_why` (Step 4)
- [ ] **Step 2: Run, expect FAIL:** `python integrations/ale/audit/souls_catalysts_test.py`
- [ ] **Step 3: Implement.** `C.casts[low]` replaces `C.charges`: `{ address, share, hold, until_ }`, window `K.CHARGE_WINDOW_MS`.
  `C.dots[low][target guid .. address] = share` is set when a partial cast hits and removed when a whole one does; entries expire after
  60 s. Stance applies only where `C.multiplier`'s conditions hold (Souls mode, a known spell). Friendly units come from
  `GetFriendlyUnitsInRange(K.BOLT_REACH)`.
- [ ] **Step 4: Trace lost bolts.** When `C.hit` finds nobody, look the creature up alive or dead. A dead one is dropped without a log line;
  otherwise log `out of range <yards>` or `not there`. Raise `K.BOLT_REACH` from 50 to 60: the client aims to 45, and a target can run while
  the bolt flies. What the log then shows in play decides any further fix.
- [ ] **Step 5: Run, expect** no `FAIL` line. Run Task 1's test again.
- [ ] **Step 6: Commit** `feat(souls): casts carry a share, heal, strike the ground and wear down stance`.

### Task 3: Import and bake the new clips

**Files:** Modify `scripts/er-skill-arts.py`, `scripts/er_vfx/bake.py:70` (`SPELL_CAST_ANIMS`),
`crates/benilla-combat-core/src/kit_import.rs`. Create `scripts/test-er-cast-clips.py` (beside `test-addon-host.py`). Test: `kit_import.rs` tests.

**Interfaces — Produces:**
- Kit rows, kind `pose`, in every kit: `CastHold`, `Cast<file>Quick1`, `Quick2`, `Quick3`, `Cast<file>Charged` (`Cast401Quick1`).
- A generated `pub fn cast(file: u32, step: u32) -> Option<ActionDef>`, between its own BEGIN/END markers; steps 1, 2 and 3 are the
  quick casts and 10 the charged one.
- Baked clips, named `a<file>_<anim>` as today:

| File | Clips |
|---|---|
| 401 | 45000, 45010, 45020, 45030 |
| 402 | 45000, 45010, 45011, 45021, 45031 |
| 417, 429, 436 | 45000, 45010, 45011 |
| 431 | 45000, 45010 |
| 434 | 45000, 45011, 45012 |
| 407 | 45010, 45011, 45012 |
| 44, 51 | 36000, 36010, 36011, 36020 |
| 46 | 37000, 37010, 37020, 37030, 37040 |
| 14, 16 | 0, 100, 20000–20003, 20100–20103, 20200, 22100–22103 |

- [ ] **Step 1: Write the failing cases.**
  - Python `the_tables_hold_every_clip`: `CAST_CLIPS` holds every row above; `CAST_STEPS` maps `(401, 2)` to 45020, `(402, 3)` to 45031,
    `(417, 1)` to 45011 and `(417, 10)` to 45010, and has no `(401, 10)`.
  - Rust `spell_casts_become_pose_rows`: a sample with a `cast` table gives `Cast401Quick1`, kind `Guard`, no hits, `cancel.light == 22`,
    in both grips; `CastHold` has `total == 1800`, every cancel and input `None`, and no motion. No other action's id changes. The same
    sample without the table has no `Cast…` row, `CastHold` included.
- [ ] **Step 2: Run the Python test, expect FAIL:** `python scripts/test-er-cast-clips.py`, with the two variables under "Owner's steps".
- [ ] **Step 3: Implement.** `run_extract` writes `fn cast` beside `fn skill`, through `extract.action_def` with any weapon's variation
  (the rows have no hits). The importer authors `CastHold` as it authors `parry`. Casts are numbered last.
- [ ] **Step 4: Effect cues.** Set `SPELL_CAST_ANIMS = (45000, 45010, 45011, 45020, 45021, 45030, 45031)`. `main()` gives every clip of a file
  that file's one release (`cast[1]`), which is the charged cast's. Give each clip its own: the releases in Task 4's table, and for
  45000 the start's length. Change nothing else there: the effects session owns that script.
- [ ] **Step 5: Run the Python test, expect PASS.**
- [ ] **Step 6: Commit** `feat(souls): import and bake Elden Ring's cast and bow clips`.

### Task 4: The cast motions and their state machine

**Files:** Create `crates/benilla-souls/src/cast_motion.rs`, `crates/benilla-souls/src/cast_action.rs`. Modify `lib.rs` (two `mod` lines).
Tests in each file.

**Interfaces — Produces** (`pub(super)`):

```rust
// cast_motion.rs
struct Beat { anim: u32, release: f32, next: f32, total: f32 }
enum Loop { Clip { anim: u32, frames: f32 }, Sway { anim: u32, from: f32, to: f32 } }
struct Motion { file: u32, start: (u32, f32), hold: Loop, quick: &'static [Beat], charged: Option<Beat> }
fn loop_frame(hold: &Loop, secs: f32) -> f32;
fn first_tap_secs(m: &Motion, start_rate: f32) -> f32; // (start / start_rate + first quick release) / 30
fn tap_share(m: &Motion, cast: f32) -> f32;          // cycle / cast, clamped to 0.35..=0.80
fn share_at(leaves: f32, tap_at: f32, cast: f32, tap: f32) -> f32;
fn baked(clip: u32, frame: f32, has: impl Fn(u32) -> bool) -> Option<(u32, f32)>;
fn motion_for(kind: Kind, shape: SpellCastShape) -> &'static Motion;   // today's er_cast_clip mapping
// cast_action.rs
enum Mode { Tap, Whole, Instant, Channel, Wand }
enum Stage { Idle, Start, Loop, Quick, Charged }
enum Step { Wait, Enter(Stage), Leave { share: u16, hold: u16 }, Done }
struct Cast { .. }                                   // live_state!, stored as "souls.cast.motion"
fn begin(motion: &'static Motion, mode: Mode, spell: u32, cast: f32, start_rate: f32,
         after: Option<&Cast>, now: f32) -> Cast;
impl Cast {
    fn step(&mut self, held: bool, now: f32) -> Step; // at most one change per call; call until Wait or Done
    fn push_back(&mut self, secs: f32);
    fn winding(&self) -> bool;                        // begun, and the spell has not left
    fn open(&self, now: f32) -> bool;                 // the spell left and the next-cast frame has come
    fn layers(&self, now: f32) -> [Option<Layer>; 2]; // what the body shows: fading out, then current
    fn cue(&self, now: f32) -> Option<(u32, f32)>;    // clip and frame for the effects; None in a loop
}
struct Layer { clip: u32, frame: f32, weight: f32 }   // clip = file * 1_000_000 + anim
```

The motion table, as `Beat(anim, release, next, total)`:

| Const | File | Start | Loop | Quick | Charged |
|---|---|---|---|---|---|
| `PEBBLE` | 401 | 45000, 25 | Sway 45000, 25→13 | (45010,12,22,45) (45020,17,27,55) (45030,17,27,50) | none |
| `FLAME_SLING` | 417 | 45000, 33 | Sway 45010, 0→16 | (45011,18,35,62) | (45010,46,63,92) |
| `LIGHTNING_SPEAR` | 436 | 45000, 25 | Sway 45010, 0→10 | (45011,15,37,56) | (45010,44,68,85) |
| `COMETSHARD` | 402 | 45000, 35 | Sway 45010, 0→16 | (45011,15,27,48) (45021,12,24,50) (45031,12,24,45) | (45010,37,52,70) |
| `WRATH_OF_GOLD` | 429 | 45000, 25 | Sway 45010, 0→16 | (45011,3,33,58) | (45010,31,65,80) |
| `BLESSING` | 431 | 45000, 55 | Sway 45000, 55→35 | (45010,15,32,60) | none |
| `HEAL` | 434 | 45000, 35 | Clip 45012, 75 | (45011,20,62,100) | none |
| `COMET_AZUR` | 407 | 45010, 35 | Clip 45012, 70 | (45011,0,25,37) | none |

`Sway`, in full, because its shape is the owner's rule (no jump, no stop, never faster than the clip itself):

```rust
let span = (to - from).abs();
let period = std::f32::consts::PI * span / 30.0;
from + (to - from) * 0.5 * (1.0 - (std::f32::consts::TAU * secs / period).cos())
```

Rules of `step`:
- `pressed` is when the cast begins; for a remembered press that is when the body was free. `cast` counts from it.
- **Start** lasts `start / start_rate / 30` s; `start_rate` is `[live]` `cast_start_speed`, default 1. In `Tap` and `Whole`, if `cast < first_tap_secs`, it is shortened so the release lands on `cast`.
  A chained cast (`after` is the same motion and `open`) has no start and takes the next quick beat, wrapping.
- At the start's end, or a chained cast's first step: held goes to `Loop`, let go goes to `Quick`.
- **Loop**: let go goes to `Quick`. In `Tap`, still held when `now >= pressed + cast + 1.0 - release / 30` (the charged beat, or the
  first quick one without it) goes to `Charged`, and letting go no longer matters.
- `Whole` ignores `held` and enters `Quick` when `now >= pressed + cast - release / 30`. `push_back` moves `cast`; if `Quick` has not
  left and its time has moved away, it re-enters `Loop`.
- `Channel` and `Wand` use `held` only, with no charge. `Wand` plays its quick beat at double speed, and its start in the given wind-up.
- `Instant` leaves on its first step and shows the quick beat from 6 frames before its release.
- `Leave` comes once, at the beat's release. Share is 1.5 for `Charged`, `share_at(..)` for `Tap`, else 1. `hold` is how far the leave time
  lies between the first tap's and `cast`, 0 to 1000.
- A change of clip crossfades over 0.15 s with both clips still advancing. The motion fades in and out over 0.18 s.

`baked` is what shows before the owner's new bake. It must keep moving too:

| Missing clip | Shown instead |
|---|---|
| a start | the file's first cast, frames 0 to 10, at the start's own progress |
| a `Sway` over a start, or Heal's 45012 | the file's first cast, the `Sway` 0 to 10 |
| 45011 of 402, 417, 429, 436 | 45010, its frame scaled so both release at the same moment |
| a repeat | the file's first quick cast |

The first cast is 45011 for Heal, else 45010. With that missing too, `None`: the stock cast clip plays.

- [ ] **Step 1: Write the failing cases.**
  - `shares_follow_the_leave_time`: `tap_share(PEBBLE, 3.0) == 0.35`, `tap_share(HEAL, 2.5) == 0.80`, `first_tap_secs(PEBBLE, 1.0)` is 37/30;
    `share_at` gives the tap share at or before the tap, 1.0 at `cast` and after, and the midpoint halfway
  - `loops_never_jump_or_outrun_the_clip`: for every motion, sampled at 120 Hz over 10 s, `Sway` stays in its range and moves at most
    0.26 frames a sample; it begins at `from`, the pose the start ends on
  - `taps_chain`: Pebble, cast 3 s, tapped, and tapped again in each recovery: leaves at 37/30 s, then every 27/30 s, share 350 each,
    beats 45010, 45020, 45030
  - `a_hold_loops_then_releases`: Frostbolt, 3 s: let go at 2.0 s it leaves at 2.4 s; let go at 2.6 s it leaves at 3.0 s with share 1000. No
    0.1 s window of `layers` stands still, and every quick frame advances at 30 a second. Flame Sling, 3.5 s, held, leaves at 4.5 s with
    1500, and letting go at 4.0 s changes nothing
  - `a_tap_survives_one_frame_and_a_hitch`: pressed and let go in one frame is a tap; one 5 s gap after it gives exactly one `Leave`; Flash
    Heal, 1.5 s, tapped, leaves at 1.5 s with share 1000
  - `a_server_cast_loops_until_its_end`: `Whole`, 2.5 s, pushed 0.5 s after the quick beat began, is back in `Loop` and leaves at 3.0 s; a
    `Channel` loops until let go; `cue` is `None` in `Loop`
- [ ] **Step 2: Implement both files** to the signatures and rules above.
- [ ] **Step 3: Read the rust-analyzer diagnostics** for both files. Expected: none. CI runs the tests in Task 9.
- [ ] **Step 4: Commit** `feat(souls): a cast's motion loops and then releases`.

### Task 5: The engine rows, input and movement

**Files:** Modify `cast_action.rs`, `lib.rs` (`combat_pass`: `live::run(world, cast_action::cast_rows);` after `cast_slots`), `input.rs`
(1141–1220), `drive.rs` (269–420). Tests in `cast_action.rs` and `input.rs`.

**Interfaces — Consumes:** Task 3's rows, Task 4's `Cast`. **Produces:**
- `fn cast_rows(..)`, a system: keeps the engine on the row the cast's stage calls for.
- `fn row_name(cast: &Cast) -> Option<String>`: `CastHold` in `Start` and `Loop`, `Cast401Quick2`, `Cast417Charged`; `None` for a wand, a cast
  from the bar, and `Idle`.
- `fn is_cast_row(name: &str) -> bool`.
- Live vars `souls.cast.broken: bool` (the engine ended the row early) and `souls.cast.points: bool` (stamina for a cast is there).

- [ ] **Step 1: Write the failing case** `a_row_cut_short_breaks_the_cast`: the expected row gone before its stage's end breaks the cast,
  and one that ran out does not; `row_name` gives `CastHold`, `Cast401Quick2`, `Cast417Charged` and `None` as above.
- [ ] **Step 2: Implement `cast_rows`.** On a stage change it calls `engine.release` then `submit_and_play`, the pair the stance strike in
  `input.rs` uses. A new cast spends `10 * STAMINA_SCALE` with `take_stamina`. A kit without the row runs the cast with no engine action.
- [ ] **Step 3: Input.**
  - `catalyst::casting()` becomes "`winding()`, or a server cast or channel": swings stay blocked until the spell leaves, then the engine
    buffers them against the quick row's cancels
  - a heavy press in a cast's recovery, or during a swing or roll, is kept for up to 1 s and begins at `open()`, or at the running
    action's `cancel.heavy`
  - a roll while `winding()` sets `ROLLED` and `late_cancel`, so it starts at once; afterwards the row's dodge frame decides
- [ ] **Step 4: Movement.** For a cast row the keys keep walking the body: no axis lock, no root-motion debt while a movement key is
  held, root motion as today when none is. `WALKCAST 0` still plants the feet while `winding()`.
- [ ] **Step 5: Read diagnostics, then commit** `feat(souls): casts run as engine actions`.

### Task 6: Casting on the new motion

**Files:** Modify `catalyst.rs`, `ranged.rs` (the wand branch), `er_fx/mod.rs` (`cast_cues`), `crates/benilla-app/src/souls/bolts.rs`,
`crates/benilla-app/src/spell/net.rs` (`spell_delayed`). Tests in `catalyst.rs` and `bolts.rs`.

**Interfaces — Produces:**
- `SpellBoltData::tappable(&self, spell_id: u32) -> bool`, over a pure `fn tappable(def: &SpellDisplay) -> bool`.
- `fn mode_of(tappable: bool, cast_ms: u32, channel: bool) -> Mode`.
- Live var `spell.pushback_ms: u32`, which `spell_delayed` adds to and `cast_slots` takes.

`tappable` is true for a spell that is no channel, has a damaging or healing effect, and has no control aura:
- effects 2, 9, 10, 67, 136; or auras 3, 8, 53, 89 under effect 6, 27 or 35
- control auras 2, 5, 6, 7, 12, 25, 26, 27, 60

- [ ] **Step 1: Write the failing cases:**
  - `spells_that_tap`: true for Frostbolt (effect 2 with aura 33), Immolate (2 with aura 3), Vampiric Touch (aura 3 only), Flash Heal (10) and
    Flamestrike (2 with effect 27, aura 3); false for Entangling Roots (26 with 3), Polymorph (5), Fear (7), a resurrection (effect 18) and
    Arcane Missiles; and `mode_of` for each mode
  - `a_cast_ends_or_looses`: `cast_ends` for each cause below; with no cause and no target left, the route still gives a bolt along the aim, and
    `free_line` writes `FREE\t116\t7\t30\t0\t0\t350\t0`

  The existing `the_bake_holds_every_er_cast_clip` now walks the new motion table.
- [ ] **Step 2: Route the press.**

| The spell | Route |
|---|---|
| tappable, with a cast time, at an enemy, a friend or the ground | `Tap`, sent as `FREE` when it leaves |
| any other harmful spell with a cast time | `Whole`, also `FREE` |
| a harmful instant with nobody targeted | `Instant`, `FREE` at once, as today |
| everything else | the stock cast at the press, as today, with `Whole`, `Instant` or `Channel` motion |

  A harmful bolt sends `HIT` when it lands. A friend or the caster gets `FREE` then `HIT` at once. A ground spell gets `FREE` then `LAND`
  with the spot chosen at the press.
- [ ] **Step 3: Pace.** A `FREE` cast neither reads nor sets `GCD_UNTIL`. Power, cooldown and reach are checked at the press as now; power again
  as the spell leaves, where a shortfall flashes the bar and sends nothing.
- [ ] **Step 4: Delete** `ErCast`, the `ER_*` consts, `charge_step`, `Charge.chargeable` / `let_go` and their tests. `default_er_cast` becomes a
  `begin(..)` in `Whole`, `Instant` or `Channel` mode.
- [ ] **Step 5: The wand.** `wand_windup` begins a `Wand` cast. Letting go enters its quick beat, and the bolt leaves at that beat's release: pass
  0.2 s as `release_in`. The next shot may begin at the beat's next frame, and a press in the recovery is kept for up to 1 s.
- [ ] **Step 6: Ends.** The motion, the pending bolt and the engine row are all dropped when the catalyst leaves the hand, the player mounts, dies,
  leaves Souls mode or the world, or `souls.cast.broken` is set. A target that is gone when the spell leaves sends the bolt along the aim, as
  a cast with no target. The rule is a pure
  `fn cast_ends(catalyst: bool, in_world: bool, mounted: bool, alive: bool, broken: bool, rolled: bool) -> bool`.
- [ ] **Step 7: Effects.** `cast_cues` reads `Cast::cue`.
- [ ] **Step 8: Read diagnostics, then commit** `feat(souls): tap or hold to cast`.

### Task 7: Posing the casts

**Files:** Modify `retarget.rs` (2277–2345, 2543–2556). Tests there.

**Interfaces — Consumes:** `Cast::layers`, `is_cast_row`. **Produces:**
`fn blend_body(work: &mut [Transform], other: &[Transform], map: &RigMap, parents: &[i16], upper: f32, legs: f32)`, which the bow also uses.

- [ ] **Step 1: Write the failing cases:**
  - `legs_follow_the_keys`: `blend_body` with `legs == 0` equals `blend_upper(.., keep_facing = true)`, and with both 1 it equals `other`;
    `cast_legs(moving, weight, dt)` goes from 1 to 0 in 0.18 s once moving, and back
  - `an_old_bake_still_moves` (in `cast_motion.rs`): with only today's eight clips, each motion's start, loop and release give a frame that moves
    in every 0.1 s window, and the quick cast's release falls on its time
- [ ] **Step 2: Implement.** A running cast row is no body action here: locomotion stays the base, and the cast's one or two layers are laid over
  it in order with `blend_body`. Leg weight follows `cast_legs`, kept in the live store.
- [ ] **Step 3: Missing clips.** Every layer goes through `baked` (Task 4) with the loaded clip names.
- [ ] **Step 4: Read diagnostics, then commit** `feat(souls): casts move the whole body`.

### Task 8: The bow

**Files:** Create `crates/benilla-souls/src/bow_motion.rs`. Modify `lib.rs`, `ranged.rs` (the bow branch of `ranged_stance`), `retarget.rs`
(stance bank, draw layer). Tests in `bow_motion.rs`.

**Interfaces — Produces:**

```rust
struct BowSet { file: u32, draw: f32, release: f32, light: f32, dodge: f32 }
const LONGBOW: BowSet  = BowSet { file: 44, draw: 30.0, release: 50.0, light: 20.0, dodge: 26.0 };
const SHORTBOW: BowSet = BowSet { file: 51, draw: 22.0, release: 35.0, light: 13.0, dodge: 21.0 };
fn bow_set(delay_ms: u32) -> &'static BowSet;                 // 2400 or less: SHORTBOW
struct BowMotion { .. }                                        // live_state!: set, chained, drawn_at, ready_at, loosed_at, rate
fn layers(motion: &BowMotion, now: f32) -> [Option<Layer>; 2];
fn ranged_bank(ranged: Option<(u8, u8)>) -> u8;                // bow 14, crossbow or gun 16, else 0
```

- [ ] **Step 1: Write the failing case** `a_bow_draws_holds_and_chains`: `bow_set(2400)` is the shortbow and `bow_set(2500)` the longbow; the
  draw (36010, or 36011 chained) reaches its last frame as the draw becomes ready; 36020 loops from there; 36000 starts at frame 0 at
  `loosed_at`; a press in the recovery is kept for 1 s and begins the next draw at `light`, as a tap if its button is already up.
- [ ] **Step 2: Rhythm.** The stock Load, Hold and fire clips keep driving the string, the nocked arrow and the release key. The ER release starts
  when the arrow leaves (`loosed + release_in`). Set `over_at = that + light / 30 / rate` and `cancel_at = that + dodge / 30 / rate`.
  `shot_pace`, the minimum draw and the draw's damage are untouched.
- [ ] **Step 3: Pose.** Lay the bow's layers with `blend_body` in place of the stock draw layer. Use `ranged_bank` for locomotion while the ranged weapon
  is out.
- [ ] **Step 4: Fallback.** Without the bow clips in the bake, the old recovery and the stock draw layer stay. `[live]` `er_bow = false` forces that.
- [ ] **Step 5: Read diagnostics, then commit** `feat(souls): the bow draws, stands and recovers as in Elden Ring`.

### Task 9: Document, land and hand over

- [ ] **Step 1:** Add to `docs/architecture/souls-er-combat-roadmap.md` a casting row and the bow's changes, with the `[live]` names. Write the handoff
  `.scratch/project-b/handoffs/2026-12-12-er-ranged-casting.md`: what landed, what nobody has seen in game, the owner's steps below.
- [ ] **Step 2:** Run both Lua tests and the Python test. Read every changed Rust file's diagnostics.
- [ ] **Step 3:** Rebase on `origin/main`. Check for conflict markers, then run the Lua tests again.
- [ ] **Step 4:** Push `HEAD:main` once and read that one CI run. A failure is fixed and pushed, never explored.
- [ ] **Step 5:** Copy the two Lua files to `D:\WOW\WM_BridgeLab\run\lua_scripts` and confirm in `Server.log` that both load. The server goes live before the
  new client plays; it still understands the old one.

## Owner's steps, after landing

Run from the client folder, one after another:

```powershell
$env:ER_GAME_DIR = "D:\SteamLibrary\steamapps\common\ELDEN RING\Game"
$env:ER_FILES = "D:\Projects\elden-ring-combat-rewrite-reference\er-files"
python scripts/er-skill-arts.py extract
python scripts/er-skill-arts.py bake
python scripts/er_vfx/bake.py
Copy-Item D:\Projects\elden-ring-combat-rewrite-reference\assets\player_anims.bin benilla-config\combat\player_anims.bin
cargo build -p benilla-combat-core --bin import_kit
pwsh scripts/import-kits.ps1
```

Then launch from dx and play: casting first, then the bow. Before these steps the casts already tap, hold and loop on the clips baked today.

## Not in this plan

Crossbows and guns, which the design puts after the owner accepts the bow in game. Their clips are in Task 3's bake, so no second bake is needed.
