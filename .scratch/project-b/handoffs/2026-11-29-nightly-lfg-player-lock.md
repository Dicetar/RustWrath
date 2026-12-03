# LFG player lock request and player info

Status: landed on main (e46f0838f)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-player-lock
Issue: none
Next: one final CI run; the reward getters remain a follow-up

Base: `origin/main` `6a50cdccb20b97d642fb255c16f1b13d24aeeabe` (code `9ab834625`).

## Problem

`RequestLFDPlayerLockInfo` was a stub returning false, `SMSG_LFG_PLAYER_INFO` (`0x36F`) was
not decoded, and `GetLFDLockInfo(dungeonID, 1)` could not answer the player's own lock reason.

## Change

- Protocol: `CMSG_LFG_PLAYER_LOCK_INFO_REQUEST` (`0x36E`) and `SMSG_LFG_PLAYER_INFO` (`0x36F`);
  `read_lfg_player_info` decodes the `u8` dungeon count, each dungeon's slot/reward-done/
  money/XP/items and the trailing player `ParseBlackList` block. The per-member and player
  blacklist readers share one helper.
- `ServerEvent::LfgPlayerInfo` → app `WrathGameplayEvent`/`WrathFeedEvent` →
  `WrathWorldView::lfg_player_info`; the UI feed projects the lock rows into
  `WrathLfgState.player_lock` with a `player_lock_valid` flag (the reference's `m_valid`).
- `ClientCommand::LfgPlayerLockInfo` is a scoped, bodyless send through the Wrath tap.
- `RequestLFDPlayerLockInfo` queues it with the reference's two-per-ten-seconds throttle and
  answers true/false.
- `GetLFDLockInfo(..., 1)` reads the player lock rows once a reply is valid; no reply still
  returns no values.
- Tests: the protocol decoder (rewards, locks, empty answer, prefix/trailing rejection); an app
  integration test through `decode_server`; the UI request/throttle test; and the player-index 1
  lock answer in the existing `GetLFDLockInfo` test.

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46309835724 (main e46f0838f): **success**, `gates` and `windows`. All four focused tests
  ran in both jobs: `lfg_player_info_reads_rewards_and_the_player_lock_block`,
  `smsg_lfg_player_info_reaches_the_app_event`,
  `get_lfd_lock_info_reads_party_rows_and_names` and
  `request_lfd_player_lock_info_queues_and_throttles`.

## Boundaries

The decoded dungeon reward rows are retained on `WrathWorldView::lfg_player_info`; the
`GetLFGDungeonRewards` getters are still not wired. The player name for index 1 falls back to
the stock UNKNOWN text because the UI model has no self-name cache.
