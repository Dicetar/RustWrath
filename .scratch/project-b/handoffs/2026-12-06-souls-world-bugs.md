# Souls combat and world effects

Status: landed
Owner: Codex
Branch: fix/souls-world-bugs
Issue: none
Next: Verify the three repaired paths in game.

Landed on main as `0da4386b3`, which contains `bbe110ced`.

- Consume Souls and world-effect control messages on the self-addon-whisper path.
- Use the current lock-on target if the stance-break marker falls outside the viewport.
- Drop unread effects and clear rendered effects when the world unloads.

Source review and `git diff --check` passed. No local build, tests, or client launch.

- Branch CI `47598089506`: Windows build and tests passed. Linux formatting and Clippy passed. The hosted runner lost communication during the Linux test build, before tests ran.
- Landing CI `47635457901`: the next main push cancelled both jobs. Runs `47635894278` and `47638448769` also contained the landing and were cancelled on both platforms by newer pushes.
- Replacement main run `47639013425` at `5ddc836ec`: Windows and Linux compiled. On both platforms `ranged::tests::the_crosshair_picks_the_unit_on_its_line` failed in `crates/benilla-souls/src/ranged.rs`. The bow failure is outside this task.

In-game checks are open.

- Confirm lock-on verdicts, the sneak flash, and world effects still reach the client.
- With a stance-broken target off-screen and no active riposte prompt, confirm the marker stays red and on the locked target.
- Confirm old world effects disappear after a teleport to another map and after logout and login.
