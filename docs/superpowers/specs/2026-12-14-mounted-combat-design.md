# Mounted combat

Owner, 2026-12-14: "mounted combat?", then "Yes, build it" to the four parts below, in this order.
Elden Ring is the reference; the owner's approval wins where the two differ.

## What it does

1. **Melee.** Light swings down the right side, heavy down the left. Heavy held drags the weapon
   alongside and ends in a charged blow. The upper body swings; the legs stay in the saddle and the
   mount keeps running where it is steered.
2. **Speed.** A hit at a sprint does more damage and wears down more stance.
3. **Bow, staff, wand.** Aimed and cast as on foot, while riding. The mount is not turned to the
   aim: the rider's chest turns to it.
4. **Risk.** The mount has health of its own. Empty, the rider is thrown off and knocked down.

Any ground mount. Not in the air on a flyer (the old rules stay there). No guard and no roll in the
saddle.

## Approaches

- **Elden Ring's own horseback clips, over WoW's seated pose** (chosen). Every weapon type's TAE has
  them: 038000/010/020 right light chain, 038100 dragged heavy, 038110 its quick version; 039xxx the
  same down the left, with the same right-hand weapon. Right timing, hits and stamina come with them.
- WoW's one-handed attack clips on the torso: nothing to bake, but no reach to the ground, no side,
  no drag.
- The on-foot Souls swings on the torso: they face ahead and strike at standing height.

## How

- **Kit rows** (game-derived, generated on the owner's machine): `RideLight1..3`, `RideHeavyCharge`,
  `RideHeavy`, `RideLeft1..3`, `RideLeftHeavyCharge`, `RideLeftHeavy`, last in every kit so no other
  id moves. `fn ride` in the donor's `extracted.rs` is written by `scripts/er-skill-arts.py`.
- **`riding`** (`crates/benilla-souls/src/riding.rs`): mounted and not flying. It lifts the mounted
  ban on swings, shots and casts; everything else the ban covered stays off.
- **Drive**: an action in the saddle asks nothing of the body: no root motion, no turn lock, no
  release by movement, no turn to an aim.
- **Pose**: the seated stock pose, with the swing, the bow or the cast laid over the upper body.
- **Hits**: the blade's reach plus the lean (`[live]` `ride_reach`, 1.5 yd), from 25 degrees past the
  nose on the far side round to 135 degrees on the swing's own side. Height is tested from the ground
  under the mount, so a tall mount reaches what a low one does.
- **Server**: mounted hits land through the same `HIT`; the damage and stance bonus need the rider's
  sprint. Shots and the strike spell are cast triggered from the saddle, as the core refuses others.
- **Mount health**: half the rider's maximum. What the rider loses, the mount loses too. It refills
  out of danger. `MOUNT <hp> <max>` draws it under the stamina bar.

## Ours, not the owner's (ESTIMATE, to tune in play)

Sprint bonus 1.3 damage and 1.5 stance; mount health half of the rider's; refill 8 s after the last
blow, 10 % a second; thrown: 2 s down. The guard key swings the left light chain, which Elden Ring
has and the owner did not ask for. `[live]` `ride_heavy_right` puts the heavy on the right.

## Not in it

Jousting, jump attacks from the saddle, fighting from a flying mount, weapon skills while riding,
calling the mount in combat, mounted enemies.
