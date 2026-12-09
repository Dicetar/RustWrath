# Manual aim while locked: a decision for the owner

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: docs/aim-while-locked
Issue: none
Next: owner picks keep it off, or free aim with the lock's ranged role redefined.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 5, revalidated against `origin/main`
(`5788a3648`): no decision note existed and `ranged::may_aim` still refuses aim under a lock.
No code: this note is the deliverable.

## Today

`may_aim` = ranged stance, **no lock**, ER controls active, free camera on, cursor hidden
(`crates/benilla-souls/src/ranged.rs`). Under a lock, in the ranged stance:

- Holding the guard bind does nothing: no reticle, no aim, no over-the-shoulder camera.
- Light shoots the locked unit (or the WoW target) with the homing shot, at the base range,
  wherever the camera and body look. `ranged_lock_steers` (off) also leaves the camera alone.
- The lock turns the body to the target only while a draw is held, so the arrow leaves the way
  the body faces (`drive.rs`).
- A roll still goes where the keys point, and the lock survives it.

So a lock today means "the game picks the target and the shot homes": a coarse but reliable
shot, with no way to lead a moving target, aim at a different part of the body, or shoot
something else without dropping the lock.

## The two options

**A. Keep it off (the current behavior).** Lock is the aimed shot; manual aim is the stance
without a lock. Nothing changes. Simple and predictable, and the lock stays a distinct mode.
Cost: a player who likes the lock's target naming cannot use the reticle; they must unlock,
aim, and re-lock.

**B. Allow free aim while locked.** Drop `souls.lock.is_none()` from `may_aim`. Then, with the
guard bind held under a lock, the reticle appears and the shot is the unguided, camera-aimed
one; the lock's target stops being what the shot goes to (aimed shots already ignore it,
`ranged_stance`'s `chosen`). What the lock would still do, unless changed too:

- `drive.rs` forces the body to the target while a draw is held, so the body and the reticle
  would disagree (the shot follows the camera; the hand that launches it swings to the target).
  A clean B would change that condition to `drawing && !aiming`, so the aim's own body turn
  (`drive.rs`'s aiming arm) takes over.
- The lock would keep the target named for nothing in the shot itself: no homing, no assist
  (the hip's assist zone is skipped while aiming). It would be a camera/target bookmark only.
  If that is not wanted, B means "aiming suspends the lock" instead, and the lock comes back on
  release.

## Recommendation

Keep A until the ranged lock has a job of its own. B is one `may_aim` line plus one `drive.rs`
condition (`drawing && !aiming`), but it leaves the lock doing nothing for the shot, and the
owner should say what the lock should mean in the ranged stance first (camera follow, aim
assist, or nothing). If the owner wants B now, the second option above (aim suspends the lock,
restored on release) is the least surprising.

## What it costs

- A: nothing.
- B: `may_aim` loses one condition, `drive.rs` stops forcing the body to the target while
  aiming, and the note/roadmap line "manual aim is unavailable while a lock is held" is retired.
  No new fields, so it stays hot-patchable.
