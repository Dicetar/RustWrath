# Queue 9 - DeepSeek (OpenCode) summary: ticket 27

Repo: `D:/Projects/wow/client`. Source-only run: no Cargo, client, server or database command was
run. `rustfmt 1.9.0-stable` passed on the new Rust file, and the smallest local check was a direct
`rustc 1.99.1` compile and run of the touched crate and its test (2 passed) - not Cargo. Branches
are cut from `origin/main` at `7bee21b69`, each pushed once and not watched; the integrator lands
them.

## Branches

| Branch | Ticket 27 item | State |
|---|---|---|
| `fix/27-combat-reconnect-tests` | Acceptance 4 - combat-core reconnect intent clearing tests | pushed (`094cfb677`) |
| `docs/queue-9-deepseek-summary` | Ticket status, ledger rows, handoff, this summary | pushed |

## Ticket 27 audit: what was actually left

The ticket's 2026-12-04 status is stale in two places. First, the dead-reconnect corpse ask is
already in `origin/main` (`5cd462cc3`, merged `a047d4119`): `feed_death` sends one
`MSG_CORPSE_QUERY` when a returning self body is dead or a ghost with no mirror, latched by
`DeathFeedState::mirror`, with the named tests `reconnect_while_dead_resends_corpse_query` and
`no_duplicate_corpse_query_after_reconnect`. Second, `SMSG_RESURRECT_FAILED` is not a real source
gap: the reference handler (`0x006CE470`) only calls `CGGameUI::UpdateActivePlayer()`, whose
alive/dead state the descriptor-driven death feed already derives, and AzerothCore registers the
opcode `STATUS_NEVER`. The pet revive command is likewise not actionable: AzerothCore's
`HandleStableRevivePet` only logs "Not implemented".

So the only remaining source-testable item was acceptance 4's combat-core reconnect behavior. The
ticket says `core.rs` is owned by another agent and must not be edited, so the tests were added as a
new integration test file instead of touching that file.

## Combat-core reconnect tests

`crates/benilla-combat-core/tests/reconnect.rs` uses only the public surface:

- `reconnect_clears_buffer_pending_and_gesture`: starts a dodge, buffers a second request, defers a
  future input, then reconnects with a newer epoch. The buffer, pending queue and gesture are
  cleared; session/player/clock and both actors are restored; the old sequence is dropped; a later
  release is `IgnoredRelease`.
- `reconnect_rejects_stale_epoch`: equal and older epochs return `SessionNotAdvanced`, a newer
  epoch with an earlier tick returns `TimeWentBackwards`, and the same tick succeeds with the new
  epoch, session and player in `Reconnected`.

No production code changed. `core.rs` is untouched.

## Ledger corrections (docs branch)

- D05: `SMSG_RESURRECT_FAILED` is a reference no-op and never sent by AzerothCore; the row no
  longer reads as an open client gap.
- D08: the T case now records that the server's `CMSG_STABLE_REVIVE_PET` handler is a stub.
- D09 (new): transport-bound corpse. The corpse-query parsers drop the packet's transport guid,
  and there is no `CMSG_CORPSE_MAP_POSITION_QUERY` writer; the reference transforms the corpse by
  the transport matrix or asks for the transport-relative position. Source-only, live-only proof.

## What is left (owner-run or a later source slice)

- Live death to release to resurrect/reclaim, and corpse position/range after a dead reconnect.
- Health/durability/soulstone/cooldown outcomes around a rejected action before and after a
  transition.
- Instance-bound corpse marker/route, and a real dead-pet revive.
- Transport-bound corpse support (D09): carry the transport guid, add the map-position query
  writer, apply the transport matrix.
