# Elden Ring casting and archery (design)

Status: approved by the owner (2026-12-12), with the rule under "No stopped motion" added by them.
Builds on `2026-12-09-souls-catalysts-spellcasting-design.md` and
`.scratch/project-b/handoffs/2026-12-07-souls-ranged-combat.md`. Changes both where it says so.

## Intent

The warrior feels right in Souls mode because it plays Elden Ring's own movesets. Casters and archers
do not. Owner, 2026-12-12: "animation, attack sequences and in general how it feels - right now it
janky, unsatisfying and not really up to ER baseline". This design gives casting and archery the same
footing as the sword.

## What is wrong today

Read from the code and the unpacked Elden Ring files. Nothing here was checked in game.

- **Bow clips.** Bows play WoW's Load, Hold and Fire clips. No Elden Ring bow or crossbow clip is in
  `player_anims.bin`. `kits/bow.kit` is a two-handed Curved Sword (`scripts/combat-kits.csv`).
- **Bow stance.** With the ranged weapon drawn the main hand reads as empty, so `retarget.rs` picks
  locomotion bank 0: the empty-handed run.
- **Bow rhythm.** The next draw waits for the whole fire clip. A press before that is dropped.
- **Cast clips.** Eight cast clips are baked, of 661 in the spell files. Each kind of spell repeats one
  motion, on the upper body only.
- **The wrong clip.** 22 spell files have both a quick cast (`045011`) and a charged one (`045010`); the
  quick one releases earlier in all 22. We play the charged one for Flame Sling, Lightning Spear, Cometshard and
  Wrath of Gold, and for every spell we skip the start clip that leads into it.
- **The frozen hold.** A WoW cast time longer than the clip's wind-up freezes the body at the release
  frame until the cast ends.
- **No combat action.** A cast is an overlay beside the action engine. It has no buffered press, cancel
  frames, steps or stamina, and it cannot chain.
- **No impact.** `land_shot` and the catalysts' `HIT` deal health damage only: no stance damage,
  flinch or stance break.

## Goals

1. A cast is a combat action like a swing: Elden Ring's clip, timing, step, cancel frames and a
   remembered press.
2. Tap or hold for spells with a cast time (below).
3. Bows, then crossbows and guns, play Elden Ring's clips, stance and rhythm.
4. Arrows, bolts and spells wear down stance, cause flinches and can break a creature.

## Non-goals

- The bow's systems. The owner is happy with them and they stay: right-mouse aiming, draw strength and
  its damage curve, arrow flight and gravity, the hip assist, headshots, stuck arrows, ammunition.
- Running, rolling and jumping shots. Left out unless the owner asks.
- Weapon skills or attunements on ranged weapons.
- Spell visuals. The ER effects engine session (`feat/er-fxr-engine`) owns them.
- New spells. Thrown weapons, which keep their WoW clips.

## Anti-goals

- A body frozen in a pose, or slowed down, while it waits for a timer ("No stopped motion").
- A press that is silently dropped.
- Quick crowd control: a tap must never make Polymorph or Fear near-instant.

## Constraints

- Client code is written to hot-patch (`docs/agents/live-code.md`): no new fields on types in memory,
  no new plugin registrations, state in the live store, settings in `[live]`.
- Agents run no Cargo and launch no client. The owner builds, imports and bakes.
- Game-derived data (clips, kits, extracted tables) stays on the owner's machine, never committed.
- Server rules are ALE Lua, live without a rebuild. Nothing here needs server C++.
- The donor's tools stay unedited. `scripts/er-skill-arts.py` wraps them.
- CI runs once, at the end of the task.

## Approaches

- **A. Full Elden Ring actions. Chosen for casting.** Casts become rows of the kit and run in the action
  engine, as weapon skills do. Most work; it is the only one that gives chains, steps and cancels.
- **B. Elden Ring clips on today's logic, plus rhythm. Chosen for bows**, because the owner wants the bow
  systems kept. The shot cycle in `ranged.rs` stays and takes its clips and its times from Elden Ring.
- **C. Tune the WoW clips.** Cheapest. Rejected: it cannot reach the baseline the owner asked for.

## Casting

### How Elden Ring builds a cast

Measured from the clips by comparing joint positions where one clip ends and the next begins:

- `045000` is the **start**: from the idle pose to the raised catalyst. It ends exactly where `045010` begins,
  and within 0.12 m of where `045011` begins.
- `045010` is the charged cast and `045011` the quick one. Files without `045011` have one cast for both.
- `045020`/`045021` and `045030`/`045031` are the repeats. Pebble's quick cast, at its next-cast frame, is
  0.20 m from where `045020` begins, so a repeat needs no start.

Today we skip the start and play only the charged cast. (Comet Azur is a channel and differs: see its loop below.)

### Tap or hold (owner, 2026-12-12)

The owner decided: a tap casts at Elden Ring speed, a hold builds to the full spell over its WoW cast
time, and **both cost the same mana**. The rest of this section is the design's proposal.

A cast goes through these steps. `C` is the spell's cast time now, with haste and talents, counted from the press.

1. **Press.** The start plays. A repeat in a chain has no start and goes straight to step 2.
2. **The start ends.** If the button is up, it is a **tap**: the quick cast plays and the spell leaves at its
   release frame. If it is down, it is a **hold**: the motion's loop plays, for as long as it is held.
3. **Let go.** The body goes from the loop into the quick cast, and the spell leaves at that cast's release frame,
   0.1 to 0.7 s later. Something always comes out.
4. **Held on past `C`.** The charged cast plays out of the loop, timed so that the spell leaves 1 s past `C`, at
   150 %: today's full charge, kept. From the moment it begins, letting go changes nothing.

Where there is no charged cast (Pebble, Grant Me Strength, Heal), step 4 plays the quick one.

The share counts from when the spell **leaves**, so letting go a little before `C` is not punished:

| The spell | Share of its damage or healing |
|---|---|
| tapped | the tap share |
| leaves between a tap's time and `C` | rises in a straight line from the tap share to 100 % |
| leaves at `C` or later | 100 % |
| held to the full charge | 150 % |

- **Tap share:** `cycle / C`, held between 35 % and 80 %, where `cycle` is the time between two spells leaving
  in a chain of taps. If a first tap would take longer than `C`, the start is sped up to fit and the spell is
  whole.
- **What that does.** A 3 s Frostbolt tapped leaves 1.2 s after the first press and every 0.9 s after that, each
  at 35 %. A chain of taps deals about 1.3 times the damage per second of holding, for nearly three times the
  mana per point of damage. Taps are a burst that empties the mana bar; holds are the efficient way to fight.
- **Periodic damage and healing** that the cast leaves behind is scaled by the same share, until the effect ends
  or is replaced.
- **Mana** is taken when the spell leaves the hand, as now. A cast ended before that costs nothing.
- **Global cooldown:** these casts neither wait for it nor start it. The clip's cancel frame is the pace.
  Spells cast from the action bar keep it.
- **Stamina:** 10 points per cast, taken at the press, tap or hold alike; a bow shot costs the same. Too little
  refuses the press and flashes the bar.

**Which spells.** Those cast with the catalyst's heavy that have a cast time, do damage or healing (direct or
periodic), are aimed at an enemy, a friend or a spot on the ground, and do not take control of the target (root,
stun, fear, charm, confuse, sleep, silence). A slow does not count as control. The client decides this from its
spell data, as it already supplies the cost and cooldown. The rest:

- **Control spells** (Polymorph, Fear, Entangling Roots), summons, resurrection and cast-time spells with no
  target have no tap. They take their full cast time.
- **Instants** stay instant and whole. They play the quick cast without the start.
- **Channels** keep their length and today's stock cast, with the channel loop below.
- **Casts from the action bar** keep WoW's rules. They only gain the better motions and the loop.

### No stopped motion (owner, 2026-12-12)

The owner: "never just stop animation in the middle of an action". A cast is never paused, and never slowed down to fill
its cast time: "we must loop this animation and play release at the end". The only still pose allowed is a true
hold state, such as a bow at the end of its draw.

Every cast that must wait plays a loop, then its release at the clip's own speed. This covers holds, spells with
no tap, casts from the action bar, channels and a wand held at the ready.

| Motion | Loop | Moves |
|---|---|---|
| Heal | `045012`, Elden Ring's own, 75 frames | 0.02 m |
| Comet Azur (channel) | `045010` once, then `045012`, 70 frames; `045011` ends it | 0.06 m |
| Cometshard, Flame Sling, Wrath of Gold | frames 0 to 16 of the charged cast, there and back | 0.11 to 0.18 m |
| Lightning Spear | frames 0 to 10 of the charged cast, there and back | up to 0.15 m |
| Pebble | the last 12 frames of the start, there and back | about 0.1 m |
| Grant Me Strength | the last 20 frames of the start, there and back | 0.07 m |

- Those stretches are where Elden Ring itself lets the raised catalyst hover. Played there and back with an eased
  turn they have no jump, and any point of them is within 0.17 m of the release's first frame, so the body can leave
  the loop at any moment.
- **A cast that ends by itself** (no tap, or from the bar) leaves the loop early enough for the release frame to land on
  the end of the cast. If the server pushes the cast back after that, the body blends back into the loop.
- **A cast that is cut short** (a roll, a stagger, a step the server refuses) blends into what comes next.

### The action

- Each cast motion is imported as kit rows through the path the Ashes use (`er-skill-arts.py` →
  `kit_import.rs`). The client looks them up by name. They are windowless `pose` rows: the spell does the
  hitting, and the 10 stamina is taken by the cast code, since a pose costs nothing.
- **One action, standing or walking.** Only the legs differ. Standing, the whole body plays the clip with its
  root motion; Lightning Spear steps about 1.1 m. Once a movement key is down, the legs blend to the walk and
  the root motion stops. Movement is never locked: walk-casting was the owner's decision, and it stays.
- **Chaining.** A cast or swing pressed during the recovery is remembered and starts at the clip's next-cast
  frame. A chain plays the repeats where the file has them, then wraps to the first quick cast. Other files
  blend back into their quick cast. For Heal that join is 0.10 m; for the rest it is wide (0.7 to 1.1 m) and
  needs checking by eye.
- **Dodging.** Before the spell leaves, a roll cancels the cast at once, as now. After it, a roll waits for the
  clip's dodge frame. This is stricter than today and is what Elden Ring does.
- **Being staggered** ends the cast, as it ends a swing. An ordinary hit only costs poise.
- **Left click on a staff** still swings its pole moveset. A wand still shoots on left click, with Pebble's
  motion; that shot gains the remembered press and the chain.

Times of today's eight motions, in frames at 30 a second. Quick and charged count from the end of the start:

| Motion | Used for | Start | Quick: leaves / next cast | Charged: leaves | First tap leaves |
|---|---|---|---|---|---|
| Pebble `a401` | frost, arcane, shadow | 25 | 12 / 22, repeats 17 / 27 | the same clip | 1.2 s |
| Flame Sling `a417` | fire | 33 | 18 / 35 | 46 | 1.7 s |
| Lightning Spear `a436` | nature, holy | 25 | 15 / 37 | 44 | 1.3 s |
| Cometshard `a402` | ground | 35 | 15 / 27, repeats 12 / 24 | 37 | 1.7 s |
| Wrath of Gold `a429` | around the caster | 25 | 3 / 33 | 31 | 0.9 s |
| Grant Me Strength `a431` | blessings | 55 | 15 / 32 | the same clip | 2.3 s |
| Heal `a434` | heals | 35 | 20 / 62 | the same clip | 1.8 s |
| Comet Azur `a407` | channels | 81 | loop, see above | none | at the server's time |

The start's speed is a `[live]` setting, at the clip's own speed to begin with. It is the first thing to turn if
the opening cast feels slow. A heal's cycle is long (2.07 s), so its tap share is usually the 80 % cap, and the
body is busy for 1.4 s after the heal leaves; that is Elden Ring's price for healing in a fight.

### Server

In `rustwrath_souls_catalysts.lua`:

- `FREE` carries the share, in per mille, in place of the charged flag. The server clamps it to 350–1500.
  It accepts an older client's `0` and `1` as 1000 and 1500.
- The client sends `FREE` when the spell leaves, so the share is final by then.
- `FREE` and `HIT` also accept friendly spells (a friendly target, else the caster) and ground spells.
  Healing is scaled through the existing heal event.
- Frost, curses and other riders land whole on a tap.
- Bolts that "found nobody": the live log has six. A target that died in flight is dropped quietly. The
  other cases are traced to their cause and fixed as part of this work.

## Archery

The shot cycle stays. Three things change.

- **Clips.** Draw, hold and release come from Elden Ring. The upper body plays them over the legs while
  moving, through the layer the casts use today. The draw, hold and release join within 0.06 m:

  | Role | Clip (longbow `a044`, shortbow `a051`) | Frames, long / short |
  |---|---|---|
  | first draw, from the bow's idle | `036010` | 30 / 22 |
  | hold, a clean loop | `036020` | 60 / 60 |
  | release (the arrow leaves on frame 0) and recovery | `036000` | 50 / 35 |
  | next draw in a chain (joins within 0.23 m / 0.03 m) | `036011` | 30 / 22 |

  A second set, `0365xx`, has the same shape and may be the aimed one. It must be looked at before it is used.

- **Which bow.** WoW has one bow type. A bow with a delay of 2.4 s or less uses the shortbow set, a slower
  one the longbow set.
- **Stance.** With a ranged weapon drawn, locomotion uses its Elden Ring bank: 14 for bows, 16 for
  crossbows and guns. Both must be added to the bake.
- **Rhythm.** The next draw may start at the release clip's cancel frame: 20 (0.67 s) for the longbow, 13
  (0.43 s) for the shortbow. A dodge may start at 26 and 21. A press during the recovery is remembered.
  Attack speed still scales all of it, and the script's `SHOT_PACE` floor still applies.
- **Damage does not change.** Draw progress and its curve stay; a full draw still takes 1 s.

**Crossbows and guns** use the crossbow set (`a046`: fire `037000`, reload `037030` and `037040`). Elden
Ring has no guns. They follow once the bow has been accepted in game.

## Impact

In `rustwrath_souls.lua`, the stance part of `land_attack` becomes one function that shots and spells also
call, so charms, enchants, alchemy and the stance guard apply equally. A light swing is 10 stance damage.

| Hit | Stance damage |
|---|---|
| arrow, bolt or bullet | 3 × the draw's damage multiplier (0.7 to 1.7) |
| headshot | × 1.5 |
| wand bolt | 3 |
| instant, channel tick, action-bar cast, or a tap | 5 |
| held spell | rises from 5 to 15 with the hold |
| full charge (150 %) | 25 |
| damage over time, heals | none |

- Spells are counted from the server script's spell-damage event (`PLAYER_SPELL_DAMAGE`), which the charge
  bonus already uses. One spell counts on one target at most once a second, so a multi-hit cast does not
  multiply.
- Shots and spells also gain the 35 % bonus on a creature whose stance is broken.
- The riposte stays a melee attack. A caster can break a creature from range and walk in for it.

Every number in this document is a starting guess with a `[live]` setting or a script constant.

## Order of work

1. **Impact.** Server script only; live without a build.
2. **Casting.** Import and bake, the cast action, tap or hold, the server's share, heals and ground spells.
3. **Bows.** Clips, stance, rhythm.
4. **Crossbows and guns**, after the owner accepts the bow in game.

Steps 2 and 3 share one import and bake, so the owner runs those once.

## Without the new data

Until the owner re-runs the import and the bake, a missing clip or row falls back to today's behaviour: WoW's
bow clips, and the cast clips already baked. Tap or hold still works on the timings above, and the loops that lie
inside clips already baked are used.

## What success looks like

- Tapping Frostbolt three times gives three flowing casts with varied motion: the first after about 1.2 s, then
  one every 0.9 s.
- Holding Fireball, or channelling, never shows a still or slowed body, and letting go early always looses something.
- Walking in the middle of a cast neither stops it nor snaps the legs.
- Rolling right after a cast comes out at the clip's dodge frame, never lost.
- The character stands and runs like an archer with a bow out, and shots chain without dead time.
- Sustained fire from range visibly lowers the stance bar and can break a creature.

## Left to the builder

- How a hold of variable length is represented in the kit and engine.
- Previewing the clips and their blends before wiring them, above all the loops and letting go early in a hold.
- How the WoW bowstring follows the hand under an Elden Ring draw.
- Further spell motions beyond these eight; the mapping by school stays until then.
- Trace lines, setting names and tests: Lua audit tests for the share and stance, Rust unit tests for the tap
  share, the release rule, the variant chain and the buffered press.

## Owner's steps

1. Re-run the extract, the kit import and the clip bake (the plan will give exact commands).
2. Build and launch from dx.
3. Play it: casting first, then the bow.
