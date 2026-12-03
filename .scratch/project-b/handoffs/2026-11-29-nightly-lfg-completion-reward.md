# LFG dungeon completion reward

Status: landed on main (fd85157af)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-completion-reward
Issue: none
Next: one final CI run; the `LFG_COMPLETION_REWARD` script event is not fired

Base: `origin/main` `666c288e1a4bcf494607feef2c4068b1f45b9bd8` (code `4bd517ed3`).

## Problem

`SMSG_LFG_PLAYER_REWARD` (opcode `0x1ff`) was unhandled, so the stock completion frame's
`GetLFGCompletionReward` and `GetLFGCompletionRewardItem` getters had no state to read. The
player-info reward item quantity was also decoded as a `u8`, while the 12340 server writes
`uint32` quantities for both reward packets.

## Change

- `LfgPlayerReward` and `read_lfg_player_reward` decode the packet's random/actual slot, first,
  strangers, money/XP ranges and reward items; `ServerEvent::LfgPlayerReward` carries it.
- The app's `WrathWorldView::lfg_player_reward` and `WrathFeedEvent::LfgPlayerReward` keep the
  last decoded reward per scope, and the party feed projects it into
  `WrathLfgState::completion_reward`.
- `GetLFGCompletionReward()` answers the reference's nine values: dungeon name, type, texture,
  base money, variable money, base XP, variable XP, strangers and item count. A zero actual slot
  or an unknown dungeon answers no values.
- `GetLFGCompletionRewardItem(index)` answers the 1-based item's icon and quantity, using the
  UI's `GetItemInfo` path; a missing row or item answers no values and a non-number raises the
  usage error.
- `LFGDungeons.dbc` now keeps its id and `TextureFilename` in the UI row, so the completion
  getter matches the actual slot's low 24 bits and returns the dungeon art.
- `SMSG_LFG_PLAYER_INFO` and `SMSG_LFG_PLAYER_REWARD` item quantities are `u32` in the
  decoder, the UI model and the tests, matching `LFGHandler.cpp`'s writers.
- Tests: the protocol decoder test covers the reward packet and the widened quantity; the app
  test covers `SMSG_LFG_PLAYER_REWARD` reaching `ServerEvent`; the UI test covers the nine
  completion values, the item icon/quantity, the out-of-range index and the usage error.

## Verification

- `rustfmt --edition 2021` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46318468681 (first push fd85157af): **failed** E0308 in `benilla-formats` —
  `loc_str` takes a `Locale`, and `TextureFilename` is a plain string column.
- CI 46319025677 (main 495404725): **success**, `gates` and `windows`. The changed-package
  selection ran only `benilla-formats` (`lfg_dungeons::tests::the_shipped_table_is_sixty_seven_rows_in_type_runs ... ok`);
  workspace clippy (`--all-targets`) compiled the new UI, protocol and app test targets, which
  were not executed in this run because the fix commit touched only `benilla-formats`.

## Boundaries

The reference signals `SCRIPT_EVENT_LFG_COMPLETION_REWARD` after the packet; benilla does not
fire that frame-script event yet, so a live client will not open the stock completion frame from
this packet until that event bridge exists. The item texture comes from `GetItemInfo` rather
than the reference's inventory-art path from `display_id`. The dungeon match uses the low 24
bits of the actual slot without the reference's full DBC type/flags gate.
