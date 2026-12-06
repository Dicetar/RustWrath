# Souls combat and world effects

Status: in progress
Owner: Codex
Branch: fix/souls-world-bugs
Issue: none
Next: Verify the three repaired paths in the native client.

- Consume Souls and world-effect control messages on the self-addon-whisper path.
- Use the current lock-on target if the stance-break marker falls outside the viewport.
- Drop unread effects and clear rendered effects when the world unloads.

Verification: source review and `git diff --check`. Local builds, tests, and live checks were not run.
