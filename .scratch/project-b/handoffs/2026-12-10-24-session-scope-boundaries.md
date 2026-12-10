# Issue 24: session world-scope boundaries

Status: source complete on its branch, pushed once; owner-run acceptance unchanged
Owner: DeepSeek (OpenCode)
Branch: `fix/24-session-scope-boundaries` (from `origin/main` `4ad3299c1`)
Issue: 24
Next: the integrator lands it; the route/disconnect acceptance still needs the owner's live run

Base: `4ad3299c1`. Source-only run: no Cargo, rustc, client, server or database command.
`rustfmt --edition 2021 --check` passes on both changed files. No compilation or test
execution is claimed; the branch's one CI push is the compile/test check.

## What changed

`crates/benilla-protocol-wrath/src/session.rs`:

- The Loading window (between `SMSG_NEW_WORLD` and our `MSG_MOVE_WORLDPORT_ACK`) is the old
  world's in-flight tail. It already discarded update/aura/destroy traffic, but
  `MSG_MOVE_TELEPORT` and `MSG_MOVE_TELEPORT_ACK` still ran: `WorldState::apply_movement`
  creates an entry, so an old-world relay could recreate an old entity in the new scope, and
  our own teleport order was queued for acknowledgment into the new scope. Both are now
  discarded there.
- `SMSG_NEW_WORLD` clears queued near-teleport orders: an order accepted before the far
  transfer belongs to the old world and must not be acknowledged after it.
- `SessionState::start_session` clears `pending_lifecycle`: a `WorldTransfer` retirement
  queued in the previous epoch must not retire the new session's publisher.

`crates/benilla-protocol-wrath/tests/session.rs` adds three focused cases:

- `the_loading_tail_cannot_teleport_the_new_world`: a self teleport ack and an observer
  teleport relay in the Loading window create no entries, owe no order, and the post-ack
  export is `SMSG_NEW_WORLD`'s destination with empty visibility.
- `new_world_drops_a_teleport_order_queued_before_it`: a drained order is gone at NEW_WORLD.
- `a_reconnect_starts_with_no_old_scope_retirement`: lifecycle events queued before
  `finish_session`/`start_session` are not delivered to the new epoch.

## Unresolved

The ticket's live acceptance (ten-minute route, water/structure/entity/selection/chat
exercise, real disconnect/return, a server map change, raw scenario identity) remains
owner-run; this branch only removes old-scope leakage in the session owner and covers it with
focused cases.
