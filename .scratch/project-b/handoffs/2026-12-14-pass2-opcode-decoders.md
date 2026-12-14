# Ticket 04 pass-2 decoders and fixtures

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: feat/pass2-opcode-decoders
Issue: none
Next: Integrator reads the diff and lands it; the remaining compile probe and live captures stay owner-run.

## What this is

Queue item 5 of the 2026-12-07 DeepSeek ticket loop, revalidated against `origin/main`
`d65264c2c` on 2026-12-14. The 2026-12-07 pass (`feat/pass2-opcode-probes`, CI 47735746323)
pinned the pass-2 wire ids, added the `SMSG_INSTANCE_DIFFICULTY` fixture and left the ledger §5
decoders/fixtures box unchecked for five messages. This slice finishes those source-side
decoders/fixtures, marks the compile/capture probe as owner-run, and leaves the conditional
AfterAddToMap list open until captures exist.

## What changed

- `crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs`: added
  `FeatureSystemStatus` + `read_feature_system_status` (two bytes: complaints, voice chat),
  `read_send_unlearn_spells` (u32 count + spell ids, bounded by the packet), and
  `read_learned_dance_moves` (u64 mask). Each cites its AzerothCore writer and 12340 reference
  handler. The bodies were read in the local AC source at
  `CharacterHandler.cpp:818,856,1140,1156` and `Player.cpp:11693`, and the reference at
  `Player_C.cpp:5773,9771` and `DanceStudio.cpp:112`.
- `crates/benilla-protocol-wrath/src/gameplay.rs`: added the three `ServerEvent` variants,
  wired them through `parse` and `DecoderFamily::WrathSystems`; added
  `move_fall_reset` and `move_chng_transport` (`packed_guid, MovementInfo`, matching
  `HandleMovementOpcodes` in `MovementHandler.cpp:344` and client `Unit_C.cpp:2357`).
  The client does not send either movement opcode yet, and no app owner consumes the three
  login-burst notices yet; `translate_gameplay` maps them to the existing no-consumer group.
- Tests added: `login_burst_status_unlearn_and_dance_decode_their_bodies`,
  `pass2_login_burst_decoders_dispatch_through_parse`, and
  `fall_reset_and_transport_change_match_the_movement_layout`.
- `docs/baseline/opcode-ledger-v0.md` §5: checked the decoders/fixtures box and recorded the
  remaining owner-run items; `.scratch/project-b/issues/04-b002-opcode-codec-inventory.md`: dated
  2026-12-14 status line.

## Checks run

- Read the reference handlers and the AzerothCore writers named above for each layout.
- Read every changed line against the existing `ServerEvent`, `parse`, `decoder_family`,
  `translate_gameplay` and `write_movement_info` code; confirmed only the exhaustive
  `translate_gameplay` match needed the new arms (`wrath_native.rs` has a wildcard).
- `rustfmt --edition 2021 --check` on all changed Rust files passed after formatting.
- Not compiled and not run locally: no Cargo, rustc, client, server or database command.
- CI 49406664909: compiles; tests pass. benilla-app 7094 passed, 52 ignored;
  benilla-protocol-wrath 191 passed, 1 ignored. All three new fixtures passed
  (`fall_reset_and_transport_change_match_the_movement_layout`,
  `pass2_login_burst_decoders_dispatch_through_parse`,
  `login_burst_status_unlearn_and_dance_decode_their_bodies`).

## What is left

- Owner-run compile probe of `wow_world_messages` 0.3 for messages with no local decoder,
  and a live capture of the movement acks (`CMSG_MOVE_TIME_SKIPPED`,
  `CMSG_MOVE_NOT_ACTIVE_MOVER`, the collision-height pair).
- The full AfterAddToMap conditional send list, which needs captures.
- No acceptance box in ticket 04 changes: these are source/codec fixtures, not a live capture.
