# LFG dungeon reward link

Status: landed on main (4bd517ed3)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-reward-link
Issue: none
Next: one final CI run; the completion-reward getters remain

Base: `origin/main` `34db5615f55f36f46660fb1c8fb7fcfd6b93fe9e` (code `adc1887cc`).

## Problem

The player reward rows decoded from `SMSG_LFG_PLAYER_INFO` answer the reward summary and info
getters, but `GetLFGDungeonRewardLink` was still missing, so the stock frame could not build the
reward item's hyperlink.

## Change

- `GetLFGDungeonRewardLink(dungeonID, lootIndex)` finds the same 1-based reward row as
  `GetLFGDungeonRewardInfo`, calls the UI's `GetItemInfo` for that item and returns its hyperlink
  (the second return, the `|Hitem:...|h[...]|h|r` string).
- A missing row, out-of-range index, uncached item or empty link answers no values, matching the
  reference's no-value paths.
- The existing reward test now covers the link, its item id/name, the out-of-range index and the
  usage error.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-ui/src/script/wrath_natives.rs`: clean.
- No Cargo, client, server or game data run locally.
- CI 46316167706 (main 4bd517ed3): **success**, `gates` and `windows`; the focused test ran:
  `script::wrath_natives::tests::lfg_dungeon_rewards_read_the_player_rows ... ok`.

## Boundaries

The link comes from `GetItemInfo`'s hyperlink path; the reference builds it from the item DBC and
quality. An item template the UI has not cached answers no values here.
