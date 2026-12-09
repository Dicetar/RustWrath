# Ranged first impact from the bow hand

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: fix/ranged-bow-hand-origin
Issue: none
Next: owner review; nothing left on this branch.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 1, revalidated against `origin/main`
(`4dfb17b14`): it was still open. `ranged::crosshair` sighted the shot from `CHEST_YARDS`, and
`ranged_stance` marked the arrival at `chest.distance(centre) / speed`, while the arrow the mover
flies leaves the shooter's hand.

## What changed

`crates/benilla-souls/src/ranged.rs` only.

- `ranged_hand`: the hand a ranged weapon hangs in, from `equipment::resolve`'s placement
  (`0x611e10`): a bow in the left hand (attach id 2), every other ranged weapon in the right
  (id 1). The ids are the `entities::equipment::attach_id` values, restated here because that
  module is crate-private.
- `attach_point`: a unit's attachment world point, posed through `BoneAttach`'s bone and
  offset with `RigPose::posed_point`, reading `Transform` for a rig rooted on the unit itself
  (as `overhead_anchor` does, since the propagated `GlobalTransform` is a frame late).
- `shot_origin`: that hand point, or the chest above the feet (`CHEST_YARDS`) when the body
  carries no such point (or no pose/transform).
- `crosshair` uses it for the `flight_strike` sight (`from`), and `ranged_stance` uses it for
  the shot's start (`shot_at`): the arrival mark `shot_at.distance(centre) / speed`, and the
  hip pick, homing line of sight, manual-aim line and unguided fallback that shared the same
  chest point.

## Checks

- `rustfmt --edition 2021 --check crates/benilla-souls/src/ranged.rs`: clean after formatting.
- Source review against `origin/main`: `BoneAttach::points` is `HashMap<u16, (u16, Vec3)>`,
  `RigPose::posed_point(&GlobalTransform, u16, Vec3) -> Option<Vec3>`, and `attach_id` has
  `HAND_RIGHT = 1`, `HAND_LEFT = 2`.
- Focused tests added: `a_shot_starts_at_the_hand_else_the_chest` (the origin choice) and
  `the_bow_hand_is_the_left_one` (which hand each ranged weapon asks for).
- Not compiled, not run: no Cargo, client or server in this loop.
- CI 48286542784: compiles; tests pass (benilla-souls: 73 passed, 1 ignored; `a_shot_starts_at_the_hand_else_the_chest` and `the_bow_hand_is_the_left_one` among them).
