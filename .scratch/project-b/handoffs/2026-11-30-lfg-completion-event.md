# LFG completion reward event bridge

Status: landed on main (640faece9)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-completion-event
Issue: none
Next: one final CI run; `LFG_LOCK_INFO_RECEIVED` / `LFG_UPDATE_RANDOM_INFO` remain unfired

Base: `origin/main` `3227bda8ef4e76105668c9b83beee113abcc4cf5` (code `495404725`).

## Problem

`SMSG_LFG_PLAYER_REWARD` updated the UI completion state, but the reference's
`SCRIPT_EVENT_LFG_COMPLETION_REWARD` frame-script event was never fired, so the stock completion
frame never opened from the packet.

## Change

- `WrathWorldView::lfg_reward_serial` counts decoded completion packets;
  `WrathWorldView::apply_lfg_player_reward` bumps it with the snapshot, and
  `clear_rune_calendar` resets it with the scope.
- The rune/calendar UI feed tracks `(session_epoch, world_generation, serial)` in a `Local`.
  It posts one `LFG_COMPLETION_REWARD` per undelivered packet through `VmWith::feed`, so the
  signals run after the state push with the host lent; an unchanged serial posts nothing, and a
  new scope starts a new generation.
- `WRATH_LFG_REWARD_EVENT_CAPACITY` caps one frame's burst at 8 signals; a larger burst signals
  8 times, all reading the latest row.
- Tests: the producer test covers the serial bump and scope reset; two feed tests cover
  once-per-packet signalling, no re-fire on an unchanged serial, a later packet firing again, and
  a pre-world packet waiting for the first in-world frame.

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46321731174 (first push 640faece9): **failed** the `private_interfaces` lint — `feed` is
  reachable at `pub(in crate::wrath)`, so its `Local<LfgRewardDelivered>` type must share that
  visibility.
- CI 46322333215 (main 92abaf000): **success**, `gates` and `windows`; the changed package was
  `benilla-app` and the three focused tests ran in `gates`, `player-tests` and `windows`:
  `wrath::tests::lfg_reward_serial_counts_packets_and_clears_with_the_scope`,
  `wrath::wrath_rune_calendar_feed::tests::completion_rewards_signal_once_per_packet`,
  `wrath::wrath_rune_calendar_feed::tests::completion_rewards_wait_for_the_world`.

## Boundaries

The signals run after the feed's engine turn, so a one-frame burst signals once per packet but
every handler reads the latest reward row; the reference signals from inside each packet handler.
The reference also signals `LFG_LOCK_INFO_RECEIVED` and `LFG_UPDATE_RANDOM_INFO` after the
player/party info packets; those events are still not bridged.
