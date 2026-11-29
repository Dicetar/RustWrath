# LFG party lock request and SMA

Status: ready to merge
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
- No Cargo, client, server or game data run locally. CI compiles the protocol/app/UI crates and
  runs their tests.

## Boundaries

The stored party lock rows are not yet read by `GetLFDLockInfo` (the client has no getter); this
slice implements the request and the state path the reviewer asked for. It does not invent the
player's own lock info (`SMSG_LFG_PLAYER_INFO`), which remains a separate request/decoder.
