# Ranged first impact from the bow hand

Status: in progress
Owner: OpenCode / SubQ Savant
Branch: fix/ranged-bow-hand-origin
Issue: none
Next: start the reticle sight and the lock/hip arrival mark at the ranged hand's attachment.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 1, revalidated against `origin/main`
(`4dfb17b14`): still open. `ranged::crosshair` sights the shot from `CHEST_YARDS`, and
`ranged_stance` marks the arrival at `chest.distance(centre) / speed`, while the arrow the mover
flies leaves the shooter's hand.

## Plan

- One origin helper: the hand holding the ranged weapon (a bow in the left hand, every other
  ranged weapon in the right), posed through `BoneAttach`/`RigPose`/`GlobalTransform`, with
  the chest above the feet as fallback.
- `crosshair`'s `flight_strike` sight and `ranged_stance`'s `HIT_MARK` arrival time use it.
- Focused test: the hand when the body carries it, the chest when not, and which hand each
  ranged weapon asks for.

Nothing is compiled or run here (no Cargo in the loop): every changed line is checked against
`origin/main` by source review.
