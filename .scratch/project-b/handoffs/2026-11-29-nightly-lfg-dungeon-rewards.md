# LFG dungeon rewards from the player rows

Status: landed on main (01cc44741)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/lfg-dungeon-rewards
Issue: none
Next: one final CI run; the LFG DBC's reward-eligibility gate remains out of the UI model

Base: `origin/main` `0fa7f20d6cdc053fcfdbc37cd7af9ad86c4d3762` (code `e46f0838f`).

## Problem

`SMSG_LFG_PLAYER_INFO` decodes the player's per-dungeon reward rows into
`WrathWorldView::lfg_player_info`, but the UI model kept only the lock rows; the stock
`GetLFGDungeonRewards` and `GetLFGDungeonRewardInfo` getters had nothing to read.

## Change

- `WrathLfgPlayerDungeon`/`WrathLfgRewardItem` and `WrathLfgState.player_dungeons`; the party
  feed projects the decoded rows into the UI state.
- `GetLFGDungeonRewards(dungeonID)` answers the reference's six values
  (rewardDone, baseMoney, variableMoney, baseXP, variableXP, reward-item count); a missing row
  answers the same six zeros.
- `GetLFGDungeonRewardInfo(dungeonID, lootIndex)` answers the 1-based reward row's name, icon and
  quantity. The name/icon come from the UI's existing `GetItemInfo` path; a missing row or item
  answers no values.
- Tests: the UI test covers a reward row, a missing row, the reward-info name/icon/quantity, an
  out-of-range loot index and the usage error.

## Verification

- `rustfmt --edition 2021 --check` on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46313374121 (first push 01cc44741): **failed** E0599 — `coerce_string` returns
  `LuaString`, not `Cow<str>`, so `.into_owned()` did not exist.
- CI 46313937521 (fix e6c37aa61): **failed** E0599 on `String` — this mlua's
  `to_string_lossy()` already returns `String`.
- CI 46314485660 (main adc1887cc): **success**, `gates` and `windows`; the focused test ran:
  `script::wrath_natives::tests::lfg_dungeon_rewards_read_the_player_rows ... ok`.

## Boundaries

The decoded slot is matched by its low 24 bits; the reference rebuilds the slot from
`LfgDungeons.dbc`'s type id and gates the info getter on that row's type/flags. The UI model has
no LFG DBC, so that gate is not applied here. `GetLFGDungeonRewardInfo` uses the item icon from
`GetItemInfo` rather than constructing the reference's inventory-art path from `display_id`.
