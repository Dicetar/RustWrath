# LFG lock-info and random-dungeon events

Status: landed on main (55775060e)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-lock-info-events
Issue: none
Next: the remaining native gaps are `GetVoiceStatus`/`VoiceChat_Animate`,
`GetRandomBGHonorCurrencyBonuses` and `BNGetNumFriendInvites`

Base: `origin/main` `4d3c851a710bfdc2601418c46028dbbac3d8ea6c` (code `92abaf000`).

## Problem

`SMSG_LFG_PLAYER_INFO` and `SMSG_LFG_PARTY_INFO` updated the UI lock rows but never fired the
reference's `SCRIPT_EVENT_LFG_LOCK_INFO_RECEIVED` and `SCRIPT_EVENT_LFG_UPDATE_RANDOM_INFO`
(`LFGInfo.cpp:1270-1271` and `1281-1282`), so the stock LFG frames did not refresh when lock
info arrived.

## Change

- `WrathWorldView::lfg_lock_info_serial` counts both packets; `apply_lfg_player_info` and
  `apply_lfg_party_info` replace their snapshot and bump it, and `clear_rune_calendar` resets it
  with the scope.
- The rune/calendar UI feed tracks the serial in its own scope-keyed `Local` and posts
  `LFG_LOCK_INFO_RECEIVED` then `LFG_UPDATE_RANDOM_INFO` once per undelivered packet, after the
  state push with the host lent. An unchanged serial posts nothing; a new scope starts a new
  generation.
- The per-frame burst cap is now `WRATH_LFG_EVENT_CAPACITY`: a completion packet posts one
  signal, a player/party info packet two.
- Tests: the producer test covers both snapshots and the scope reset; the feed test covers two
  packets, no re-fire, a third packet, per-packet lock→random order, and independence from the
  completion-reward serial.

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46325353523 (push 55775060e): **cancelled** — a concurrent merge of
  `fix/rustwrath-p0-session-entry-reconnect` (`ade4b6e00`) landed on top and the workflow's
  concurrency group cancelled the in-flight run.
- CI 46326211051 (combined `ade4b6e00`): **failed** on the merged `benilla-ui` test
  `script::wrath_natives::focus_tests::wrath_pvp_currency_battleground_types_world_pvp_and_arena_getters_read_real_state`
  (an `IsBattlefieldArena` expectation from the other branch, fixed upstream in `731eef65`).
  This slice's tests ran in `gates` and `windows` and passed:
  `wrath::tests::lfg_lock_info_serial_counts_player_and_party_packets` and
  `wrath::wrath_rune_calendar_feed::tests::lock_info_packets_signal_lock_and_random_once_per_packet`,
  plus the completion-reward feed tests.
- CI 46328306082 (tip `731eef65`, which includes `55775060e`): **success**, `gates` and
  `windows`; the changed package was `benilla-ui` for the test fix, and the previously failing
  test is ok.

## Boundaries

The signals are posted after the feed's engine turn, so a burst signals once per packet but the
handlers read the latest snapshots; the reference signals from inside each packet handler. When a
completion reward and a lock packet land in the same frame, the feed posts the reward signal
before the lock pair, which need not match wire arrival order.
