# Issue 27 source audit and combat reconnect tests

Status: docs on `docs/queue-9-deepseek-summary`; the test branch `fix/27-combat-reconnect-tests`
is pushed (`094cfb677`).
Owner: DeepSeek (OpenCode), SubQ Savant 1.4 Free
Issue: 27
Branches: `fix/27-combat-reconnect-tests` (source tests), `docs/queue-9-deepseek-summary`
(ticket, ledger, this note, summary)
Base: `origin/main` at `7bee21b69`
Next: the integrator lands both branches; the owner runs the live checks.

## What changed

- `crates/benilla-combat-core/tests/reconnect.rs` (new, 211 lines): behavioural tests through
  the crate's public surface, because the ticket named `core.rs` as owned by another agent.
  `reconnect_clears_buffer_pending_and_gesture` proves a newer epoch clears the one-slot dodge
  buffer, the deferred input queue and the half-finished press gesture, restores player and enemy,
  drops the old sequence and carries the new epoch/session/player in `Reconnected`.
  `reconnect_rejects_stale_epoch` proves an equal or older epoch is `SessionNotAdvanced`, a newer
  epoch cannot move time backwards, and the same tick succeeds.
- `.scratch/project-b/issues/27-death-and-recovery.md`: 2026-12-10 status; acceptance-2 row
  (corpse ask source-covered), acceptance-4 row (reconnect tests), acceptance-5 row (recorded);
  small-ticket states; a 2026-12-10 evidence refresh.
- `.scratch/project-b/compatibility/first-loop-behaviors.md`: D05 corrected
  (`SMSG_RESURRECT_FAILED` is a reference no-op and never sent by AzerothCore), D08's T case
  corrected (the server handler is a stub), D09 added (transport-bound corpse).
- `docs/queue-9-deepseek-summary.md`: the run summary.

## Evidence

- `rustfmt 1.9.0-stable` on the new test file.
- The smallest local check, not Cargo: `rustc 1.99.1` compiled
  `benilla-combat-core/src/lib.rs` and then the test, and `reconnect.exe --test-threads=1`
  reported `2 passed; 0 failed`. No Cargo, client, server or database command was run.
- `git merge-base --is-ancestor 5cd462cc3 origin/main` succeeds: the dead-reconnect corpse ask is
  in main, with `reconnect_while_dead_resends_corpse_query` and
  `no_duplicate_corpse_query_after_reconnect` in `death/mod.rs`.
- Reference checks: `Packet_SMSG_RESURRECT_FAILED` (`0x006CE470`) only calls
  `CGGameUI::UpdateActivePlayer`; `CGGameUI::GetCorpsePosition` (`0x0051F430`) reads the transport
  guid and can send `CMSG_CORPSE_MAP_POSITION_QUERY`. AzerothCore's `HandleStableRevivePet`
  (`NPCHandler.cpp:634-637`) logs "Not implemented".

## Not run

- No CI run was watched or re-run; each branch is pushed once.
- No live client+server: no death, release, resurrect, dead reconnect, instance corpse, transport
  corpse or dead-pet revive was exercised.

## What is left

- Owner-run: live death→release→resurrect or corpse reclaim; corpse position/range after a dead
  reconnect; health/durability/soulstone/cooldown outcomes around a rejected action across a
  transition; the instance-bound corpse marker/route; a real dead-pet revive.
- Transport-bound corpse support (D09): parse and carry the transport guid, add the
  `CMSG_CORPSE_MAP_POSITION_QUERY` writer, and apply the transport matrix; the reference has the
  behavior, this client does not.
- If the `core.rs` owner prefers their own in-file versions of the two reconnect tests, they can
  replace the new integration file; it adds no production code.
