# Flyers play their fly animation, not the ground one

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-flying-anim
Issue: none
Next: survey the 12340 flying-flag animation choice and the swim family in select.rs
Files: crates/benilla-app/src/creature_anim/select.rs, crates/benilla-app/src/creature_anim/driver.rs

Review area 4, task 1 (P1): "A flyer plays its ground animations, because the pose word carries
`FLYING` where the selector expects `SWIMMING`." The fix is a `move_flags::FLYING` arm in
`creature_anim/select.rs` that picks the fly animation ids (the same family as swim), and the
mount's fly ids for a mounted rider. Claimed before any code.
