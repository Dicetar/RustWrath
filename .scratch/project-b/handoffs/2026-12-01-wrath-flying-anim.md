# Flyers play their fly animation, not the ground one

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-flying-anim
Issue: none
Next: none; the owner checks below are what proves the mount animates
Files: crates/benilla-app/src/creature_anim/select.rs, crates/benilla-app/src/creature_anim/select/tests.rs

Review area 4, task 1 (P1): "A flyer plays its ground animations, because the pose word carries
`FLYING` where the selector expects `SWIMMING`."

## Survey (12340 client)

`CGUnit_C::ChooseMovementAnim` (`WoW/Source/Object/ObjectClient/Unit_C.cpp:7903`,
`0x717050`), in its order:

1. no `FORWARD | BACKWARD | STRAFE_LEFT | STRAFE_RIGHT` → no gaits (the idle resolvers answer);
2. a state-emote gate (`m_animationState & 0x70`, the `0x4` bit, not `0x800000`/`0x2000000`);
3. **`moveFlags & (SWIMMING | FLYING)`** → `SWIM_RIGHT`/`SWIM_LEFT` on a strafe, else
   `SWIM_BACKWARDS`/`SWIM`;
4. `IsOnFlyingSpline()` → `ANIM_FLY` (135 here) — **after** the swim test;
5. backward → `WALKBACKWARDS`, stealth → `STEALTH_WALK`, speed ≥ 11 → `SPRINT`,
   two walk speeds → `RUN`, else `WALK`.

So the client never tests FLYING separately for the gait family: it asks for SWIMMING *or* FLYING,
and a flying mount's model answers the swim slots with its fly animations.

## The bug and the fix (`crates/benilla-app/src/creature_anim/select.rs`)

`unify` already granted `SWIMMING` for `FLYING`, but only on the relayed-player leg
(`RemoteMotion`). The local rider's controller state and a creature's server grant
(`SMSG_SPLINE_MOVE_SET_FLYING`, folded in as `UnitMoveModes`) carried `FLYING` into
`claimed_candidates`, which tests `SWIMMING` only — so both fell through to the ground gaits.

- `flying_as_swim(flags)` is now a named helper and every `unify` leg applies it: the self leg,
  the remote leg (unchanged behaviour) and the spline leg's granted modes. The pose word then holds
  `SWIMMING` for every flyer, as the reference's test expects.
- The existing arms keep the reference's precedence: the swim row answers first, and a *flying
  spline without the fly bit* (a taxi) still plays Fly 135.
- A mounted rider needs no separate mount ids: the mount draws the rider's pose flags, and the
  client's own choice for that pose is the swim family, which the flying mount's model supplies as
  its fly animation.

## Tests (two)

- `a_flyer_plays_the_swim_family_on_every_leg` — the self leg (rider on a flying mount), a
  hovering flyer's swim idle, a creature's `UnitMoveModes(FLYING)` on a grounded path, and a
  relayed player: each grants `SWIMMING` and the swim row answers [42, 41, 0] / [41, 0].
- `a_flying_spline_keeps_fly_and_the_fly_bit_wins_over_it` — a taxi still plays [135, 0]; a unit
  holding the fly bit **and** a flying spline answers the swim family first, the reference's order.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile.

## Owner checks

1. Mount a flying mount and take off (Northrend, or a flying mount anywhere with the
   `*.fly` GM mode): the mount plays its fly animation while moving and hovers with its fly idle,
   not a ground run.
2. Watch a taxi gryphon: it still plays Fly 135 along the route (the flying-spline arm, unchanged).
3. Watch another player take off: their mount plays the fly animation, not the run.

## Landing

Landed on `main` as `f277311c2`. CI 46752183667: **success**, `gates` and `windows`; the changed
crate was `benilla-app`, and both tests ran green in `test`, `player-tests` and the Windows job.
No fix push was needed.
