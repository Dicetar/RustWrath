# The two battlefield-manager messages AzerothCore never sends

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-battlefield-mgr-rest
Issue: none
Next: none; dormant until a server writes the two messages
Files: crates/benilla-protocol-wrath/src/gameplay/battlefield_mgr.rs, crates/benilla-protocol-wrath/src/gameplay.rs, crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-wintergrasp-mgr`. The 12340 client handles seven
`BATTLEFIELD_MGR` messages; AzerothCore writes five, so the earlier slice left
`SMSG_BATTLEFIELD_MGR_EJECT_PENDING` and `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` out.

## Survey

- `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (0x4E5), `Packet_SMSG_BATTLEFIELD_MGR_EJECT_PENDING`
  (`BattlefieldInfo.cpp:1123`): `u32 queueID, u8 remove`; signals
  `BATTLEFIELD_MGR_EJECT_PENDING(queueID, remove != 0)`. No other state.
- `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` (0x4E8), `:1145`: `u32 oldState, u32 newState`; signals
  `BATTLEFIELD_MGR_STATE_CHANGE(oldState, newState)`. No state.
- Both are registered handlers in the client (`:773-779`); AzerothCore's `Opcodes.cpp` marks
  them `STATUS_NEVER` and no writer exists, so they will not arrive on our server.

## Change

- **Protocol**: the two opcodes and the two decoders (`BattlefieldEjectPending`,
  `BattlefieldStateChange`), routed in `gameplay.rs` and added to the opcode list; one protocol
  test reads both layouts.
- **Owner**: two more `WrathBattlefieldMgrEvent` kinds; the queue row is untouched (the reference
  writes nothing for either).
- **Feed**: `BATTLEFIELD_MGR_EJECT_PENDING(queueID, remove)` and
  `BATTLEFIELD_MGR_STATE_CHANGE(oldState, newState)`, appended to the existing feed test.

## Not modelled

- Nothing beyond the earlier notes; these two paths stay dormant until a server writes them.

## Tests (two)

- `battlefield_mgr::tests::the_unwritten_messages_read_their_client_layouts` — the two decoders.
- The battlefield-manager feed test extended to the two new signals and their arguments.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile.

## Owner checks

None new: no server sends these two messages, so the feed's arms are dormant until one does.

## Landing

Landed on `main` as `46fdfc520`. CI 46867167206 was **cancelled** by the LFR landing's push
(`46871486984`, which failed at a barber-shop compile error before this slice's tests ran). The
next green run, `46875404488` (the barber visibility fix, on main with this commit), ran the
feed test green in `test`, `player-tests` and `windows`. The protocol test compiled there but
its crate was not in that push's changed set, so it has not been executed by a green run.
