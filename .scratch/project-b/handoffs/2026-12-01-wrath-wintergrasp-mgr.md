# Wintergrasp battlefield manager: the five signals and four sends

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-wintergrasp-mgr
Issue: none
Next: none; the owner checks below need a Wintergrasp queue
Files: crates/benilla-protocol-wrath/src/gameplay/battlefield_mgr.rs, crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/mod.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Review area 7, task 10b (P2). The `BattlefieldMgr*` messages are decoded in
`gameplay/battlefield_mgr.rs` (five of the seven) and mapped to `Vec::new()`; the stock
`BattlefieldFrame.lua` dialogs need their `BATTLEFIELD_MGR_*` signals and the four
`BattlefieldMgr*` send verbs, which did not exist.

## Survey (12340 client, `WoW/Source/Ui/BattlefieldInfo.cpp`)

| packet | handler | stored | signal |
|---|---|---|---|
| `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE` (`:1084`) | `u32 queueID, areaID, expireTime` | `SetWorldPvPQueue(queueID, 2, areaID, expireTime)` | `BATTLEFIELD_MGR_ENTRY_INVITE(queueID)` |
| `SMSG_BATTLEFIELD_MGR_ENTERED` (`:1219`) | `u32 queueID, u8 invited, onOffense, clearedAFK` | queue status 0; `CLEARED_AFK` chat when set | `BATTLEFIELD_MGR_ENTERED(queueID, invited, onOffense)` |
| `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE` (`:1134`) | `u32 queueID, u8 warmup` | — | `BATTLEFIELD_MGR_QUEUE_INVITE(queueID, warmup == 1)` |
| `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` (`:1098`) | `u32 queueID, areaID; u8 accepted, loggingIn, warmup` | `SetWorldPvPQueue(queueID, accepted, areaID, 0)` | `…(queueID, accepted, warmup == 1, inArea, loggingIn)`, `inArea` the player's area or its parent against `areaID` |
| `SMSG_BATTLEFIELD_MGR_EJECTED` (`:1246`) | `u32 queueID; u8 reason, battleStatus, relocated` | queue status 0 for reasons 1,2,4,5,7,8,9,10,11 | `…(queueID, reason == 8, relocated, battleStatus == 2, reason == 10)` |

`SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (`:1123`) and `_STATE_CHANGE` (`:1145`) are the other
two; AzerothCore never writes them, so they have no decoder or opcode and are left out.

Sends (`CGBattlefieldInfo::BattlefieldMgr*`, `:1698-1750`), each first checking the active
player object: `u32 battleId` (+ `u8 accept` for the two invite responses).

| verb | opcode (AzerothCore `Opcodes.cpp`) |
|---|---|
| `BattlefieldMgrEntryInviteResponse(battleId, accept)` | `CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE` 0x4DF |
| `BattlefieldMgrQueueRequest(battleId)` | `CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST` 0x4E3 (server `Handle_NULL`) |
| `BattlefieldMgrQueueInviteResponse(battleId, accept)` | `CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE` 0x4E2 |
| `BattlefieldMgrExitRequest(battleId)` | `CMSG_BATTLEFIELD_MGR_EXIT_REQUEST` 0x4E7 |

## Change

- **Protocol**: the four encoders in `gameplay/battlefield_mgr.rs` and the four `CMSG` constants
  (the block held only the five `SMSG`s).
- **Owner**: `WrathWorldView::{battlefield_mgr, battlefield_mgr_serial}` and
  `WrathBattlefieldMgrEvent` (one kind per decoded message); `WrathFeedEvent::BattlefieldMgr`
  next to my other families; cleared with the scope. The five events leave the "no owner" list for
  the LFG `Vec::new()` group.
- **UI**: `WrathBattlefieldRequest` (four kinds) and one `WrathScopedCommand::BattlefieldMgr`;
  the four natives read bare `lua_tonumber` arguments (missing reads 0, no usage line) and queue
  the request while a scope is live.
- **Feed**: one signal per packet with the reference's arguments; `ENTERED` with the clear-AFK
  flag also posts `CLEARED_AFK` as a system line, before the signal as the handler does.
- **Commands**: `ClientCommand::BattlefieldMgr` → the four `CMSG`s, scope-checked.

## Not modelled

- `SetWorldPvPQueue`: the queue-slot row the handlers write (and `GetWorldPVPQueueStatus` reads)
  still has no producer. Its `status` string and area name need the area store; the frame's
  dialogs are event-driven, so they work without it.
- The `inArea` argument of `BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` is always false: the
  player's current area id has no app-side owner reachable from the UI feed (the reference compares
  `CGGameUI::m_areaID`, or its parent, with the packet's `areaID`).
- `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` and `_STATE_CHANGE`: no decoder, no opcode, no event;
  AzerothCore never sends them.
- The `BG_MGR`-era popups themselves are FrameXML; the signals above are what they listen to.

## Tests (two)

- `wrath::wrath_rune_calendar_feed::tests::battlefield_manager_signals_carry_the_reference_arguments`
  — all five signals with their arguments in order, once per packet, and nothing on an unchanged
  serial.
- `wrath_natives::tests::battlefield_manager_verbs_queue_their_sends` — the four requests with
  their arguments, a non-numeric argument reading 0, and nothing queued without a scope.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean; CI is the first
compile.

## Owner checks

1. In Wintergrasp (or its queue window), open the Battlefield frame: the status line and the queue
   dialog follow `BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE` (accepted → queued; not accepted → the
   "cannot queue" wording from the stock Lua).
2. When the battle starts, the entry-invite dialog appears; accepting sends the response and the
   "entered" event lands you in the battle.
3. Leaving the battle prints the stock ejected lines for the reason the server sends.

## Landing

Landed on `main` as `fe5ca46e1`. CI 46762139180 (first push): **failed** both jobs at
`test` — my native test passed `true` for the invite response's accept byte, which
`lua_tonumber` reads as 0 (the stock Lua passes numbers); every other test in both jobs passed,
including this task's feed test. CI 46768009901 (fix `fe5ca46e1`): **success**, `gates` and
`windows`, with the native test green in both.
