# Ticket 04 pass-2 opcode probes

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: feat/pass2-opcode-probes
Issue: none
Next: Integrator lands it after reading CI; the compile/capture probe stays owner-run.

## What this is

Queue item 7 of the 2026-12-07 ticket run: ticket 04's pass-2 probe list, written as source and
fixtures. The list had sat unchecked since 2026-10-24 because the original probe was a compile of
the external `wow_world_messages` crate, which no agent in this loop can run.

## What changed

- `crates/benilla-protocol-wrath/src/opcode.rs`: six pinned constants that had no wire id —
  SMSG_FEATURE_SYSTEM_STATUS 0x3C9, SMSG_SEND_UNLEARN_SPELLS 0x41E, SMSG_LEARNED_DANCE_MOVES
  0x455, CMSG_MOVE_FALL_RESET 0x2CA, CMSG_MOVE_CHNG_TRANSPORT 0x38D, MSG_MOVE_SET_COLLISION_HGT
  0x518 — each with its AC `Opcodes.h` line. New test
  `pass2_opcode_probes_match_the_azerothcore_table` asserts those plus the already-pinned
  INSTANCE_DIFFICULTY, TIME_SKIPPED, NOT_ACTIVE_MOVER and the SMSG/CMSG collision-height pair,
  and that no probe shares an id with its neighbour.
- `crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs`: new fixture test
  `instance_difficulty_reads_both_words_and_refuses_a_short_body` — the eight-byte
  `u32 difficulty, u32 dynamic` body parses and a seven-byte body is refused.
- `docs/baseline/opcode-ledger-v0.md` §5: the pass-2 list now records what is pinned, what is
  decoded, the addon-chat finding, and what remains owner-run.
- `issues/04-b002-opcode-codec-inventory.md`: dated status line.

## Checks run

- Every number was read from the local AC `Opcodes.h`
  (`D:/Projects/wow/server/WM_BridgeLab/.../Server/Protocol/Opcodes.h`, read-only) and cited with
  its line in the code comment and the test.
- `read_instance_difficulty` and `InstanceDifficulty` read directly before writing the fixture;
  the test module's `u32b` helper and the derive set confirmed.
- Not compiled locally and not run: no local `cargo`, no client, no server. CI run
  `47735746323` (the final push) compiles and passes `benilla-protocol-wrath`'s library tests:
  176 passed, 0 failed, 1 ignored, including `opcode::tests::pass2_opcode_probes_match_the_azerothcore_table`
  and `gameplay::wrath_systems::tests::instance_difficulty_reads_both_words_and_refuses_a_short_body`.
  The first two runs failed on rustfmt and on a `u16`/`u32` compare in the new test; both were
  fixed on this branch (runs `47734930761` and `47735174579`, kept as history).

## What is left

- The owner-run compile probe of `wow_world_messages` 0.3 for the five messages with no local
  decoder, and a live capture of the movement acks; both are named in §5.
- The full AfterAddToMap conditional send list, which needs captures.
