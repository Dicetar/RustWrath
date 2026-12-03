# LFG party lock request and SMA

Status: landed on main (4a2f6d745)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-party-lock
Issue: none
Next: one final CI run; the GetLFDLockInfo getter remains a follow-up

Base: `origin/main` `69f79f0b30f4b20084db18c1f8570fe4bac3e638` (code `e0d72d68f`).

## Problem

`RequestLFDPartyLockInfo` was a stub that answered nothing and recorded an unsupported-native
warning. `SMSG_LFG_PARTY_INFO` (`0x372`) was not decoded, so the party lock rows had no route
into the client, and `CMSG_LFG_PARTY_LOCK_INFO_REQUEST` (`0x371`) was never sent.

## Change

- Protocol: new opcode constants; `read_lfg_party_info` decodes the `u8` member count, each
  `u64 guid` and the `ParseBlackList` block (`u32 count, (u32 dungeon, u32 reason)[..]`). The
  join-result tail shares the same block reader; a zero-member party is valid for party info.
- `ServerEvent::LfgPartyInfo`, the app `WrathGameplayEvent`/`WrathFeedEvent` path and
  `WrathWorldView::lfg_party_lock` store the latest rows in scope; a session reset clears them.
- `ClientCommand::LfgPartyLockInfo` is a bodyless, scoped send through the Wrath tap.
- The UI model carries `WrathLfgPartyLock` rows; the party feed pushes them into
  `wrath_lfg.party_lock` on change.
- `RequestLFDPartyLockInfo` queues the scoped request, throttled to two sends per ten seconds as
  the reference does, and answers true/false.
- Focused tests: the protocol decoder (two members, an empty list, trailing/prefix rejection, a
  six-member count), and the UI native (two queued requests, the third throttled false, the
  throttle reopening after ten seconds).

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46303047439 (first push 4a2f6d745): **failed** E0596 — `model_mut` needs a mutable binding
  in `set_wrath_lfg_party_lock`; fixed in 648314af0.
- CI 46303611080 (main 648314af0): **success**; `request_lfd_party_lock_info_queues_and_throttles`
  ran in `gates` and `windows`.
- The protocol-wrath unit test is compiled but the changed-package selection did not execute
  that test binary. Added `crates/benilla-app/tests/lfg_party_info.rs` to route the synthetic
  packet through `decode_server`; CI 46305116002 (main 6597c1c9e): **success**, and
  `smsg_lfg_party_info_reaches_the_app_event` ran in `gates` and `windows`.

## Boundaries

The stored party lock rows are not yet read by `GetLFDLockInfo` (the client has no getter); this
slice implements the request and the state path the reviewer asked for. It does not invent the
player's own lock info (`SMSG_LFG_PLAYER_INFO`), which remains a separate request/decoder.
