# 04 — B-002: opcode ledger + wrath codec coverage inventory

**Status (2026-12-14 pass-2 decoders/fixtures):** the five remaining pass-2 bodies are decoded/fixtured in source (branch `feat/pass2-opcode-decoders`, CI 49406664909 green: benilla-app 7094 passed/52 ignored, benilla-protocol-wrath 191 passed/1 ignored): `read_feature_system_status`, `read_send_unlearn_spells`, `read_learned_dance_moves` (wired through `parse`/`decoder_family`, no app consumer yet), `move_fall_reset` and `move_chng_transport`, with fixtures named in ledger §5. Still owner-run: the compile probe of `wow_world_messages` 0.3 for messages without local decoders, live movement-ack captures, and the full AfterAddToMap conditional send list once captures exist. No Cargo, so nothing was compiled or run locally.

**Status (2026-12-07 pass-2 probes):** Partly done — the pass-2 wire ids are pinned in `crates/benilla-protocol-wrath/src/opcode.rs` with `pass2_opcode_probes_match_the_azerothcore_table`, `SMSG_INSTANCE_DIFFICULTY` has a decode fixture, and addon-chat (LANG_ADDON) is handled at source. Still open: decoders/fixtures for the remaining login-burst messages, the full AfterAddToMap send list, and the owner-run compile/capture probe. No Cargo in this loop, so nothing was compiled or run.

**Status (2026-12-04 audit):** Partly done — pass 1 is complete in `docs/baseline/opcode-ledger-v0.md` (24 structs + MovementInfo, extension ledger, risk register), but the pass-2 probe list in §5 (lines 84–87) is still unchecked: SMSG_FEATURE_SYSTEM_STATUS, LEARNED_DANCE_MOVES, INSTANCE_DIFFICULTY, SEND_UNLEARN_SPELLS, the remaining MSG_MOVE family and addon-chat handling remain outstanding.

**What to build:** for each message in the P1 minimum transcript (auth→world session→initial updates→movement), a table row: local AC handler owner; gtker wow_world_messages 0.3.x wrath codec present y/n; adoption status (adopt / adopt+verify / rewrite); fixture status. Owner map corrections already fixed in (WorldSocket HandlePing :734, LOGIN_VERIFY_WORLD CharacterHandler :806, authserver AuthSession.cpp). Extension-ID ledger from 01 cross-checked. Inventory precedes any hand-written codec.

**Blocked by:** 01.

**Status:** pass 1 done 2026-10-24 (see docs/baseline/opcode-ledger-v0.md); pass-2 items listed there, run during B-003

- [x] Minimum-transcript message list from source-observed session path
- [x] Per-message coverage/adoption table filled (24 structs + MovementInfo compile-probed)
- [x] UpdateObject/MovementInfo representation verified (per-message structs; both resolve) (docs listing was truncated)
- [x] Adopted-codec risk register (compression, update fields, local extensions)
