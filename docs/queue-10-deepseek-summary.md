# Queue 10 - DeepSeek (OpenCode) summary: ticket 24

Repo: `D:/Projects/wow/client`. Source-only run: no Cargo, rustc, client, server or database
command was run; `rustfmt 1.9.0-stable --edition 2021 --check` passes on every changed Rust file.
No compilation, focused test execution or live result is claimed - each code branch's single CI
push is the compile/test check, read by the integrator. Branches are cut from `origin/main` at
`4ad3299c1`, each pushed once and not watched.

## Branches

| Branch | Ticket 24 item | State |
|---|---|---|
| `fix/24-session-scope-boundaries` | Acceptance 3/4 - world scope boundaries: loading tail, queued teleport orders, lifecycle at reconnect | pushed (`26b45686a`) |
| `fix/24-reconnect-realm-list` | Acceptance 3 - one realm dial per reconnect | pushed (`84404a0e6`) |
| `docs/queue-10-deepseek-summary` | Ticket status, ledger R02/R03/R05, handoffs, this summary | pushed |

## What was found

The 2026-11-21 gap list says the remaining acceptance is owner-run, and that stays true: the
ten-minute route, the water/structure/entity/selection/chat exercise, a real disconnect/return
and a server map change need the live client and server. The source-internal gaps left were at
the world-scope boundary, where the session owner already had the policy but two paths still
crossed it:

- `SessionState::reduce` discards the old world's update/aura/destroy tail while `Phase::Loading`
  (between `SMSG_NEW_WORLD` and the worldport ack), but `MSG_MOVE_TELEPORT` and
  `MSG_MOVE_TELEPORT_ACK` still ran `WorldState::apply_movement`, which creates an entry: an
  old-world relay could recreate an old entity in the new scope, and our own order was queued for
  acknowledgment after the transfer.
- A near-teleport order accepted before `SMSG_NEW_WORLD` stayed queued across it, so the app or
  driver would move and acknowledge it in the new world.
- `SessionState::start_session` did not clear `pending_lifecycle`, so a `WorldTransfer`
  retirement queued before a reconnect could take down the new session's publisher.
- `answer_reconnect` dialled once per `RealmListMessage`; two lists in a frame queued two
  `Enter`s, and the park services the second on the new link as a realm change, dropping the
  session.

## fix/24-session-scope-boundaries

`crates/benilla-protocol-wrath/src/session.rs`:

- The Loading window now also discards `MSG_MOVE_TELEPORT` and `MSG_MOVE_TELEPORT_ACK`.
- `SMSG_NEW_WORLD` clears queued near-teleport orders.
- `start_session` clears pending lifecycle retirements.

`crates/benilla-protocol-wrath/tests/session.rs` adds
`the_loading_tail_cannot_teleport_the_new_world`,
`new_world_drops_a_teleport_order_queued_before_it` and
`a_reconnect_starts_with_no_old_scope_retirement`.
Handoff: `.scratch/project-b/handoffs/2026-12-10-24-session-scope-boundaries.md`.

## fix/24-reconnect-realm-list

`crates/benilla-app/src/glue_session/reconnect.rs` answers only the newest realm list in a
frame; `only_the_newest_realm_list_dials` covers two lists producing one dial and no roster ask.
Handoff: `.scratch/project-b/handoffs/2026-12-10-24-reconnect-realm-list.md`.

## Ledger corrections (docs branch)

- R02: a retirement queued in the old epoch is dropped at `start_session`.
- R03: one realm dial per list frame on the reconnect.
- R05: the Loading tail includes teleport relays and queued orders.
- A dated paragraph under the R table records the branches and case names; every acceptance stays
  UNKNOWN.

## What is left (owner-run)

- The ten-minute walk/stops/turns/jumps route with tile streaming and the recorded discrepancy
  tolerance.
- Water/structure transitions, entity streaming and selection/chat in one route run.
- A real disconnect/return and a supported map transition, with the WM publisher scope retired,
  old entities gone and no parser/session failure.
- Client/server/profile identity and raw scenario evidence; route completion recorded separately
  from full movement-family compatibility.
