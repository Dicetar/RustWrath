# GetLFDLockInfo for the party lock rows

Status: landed on main (9ab834625)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/get-lfd-lock-info
Issue: none
Next: one final CI run; the player's own lock info remains separate

Base: `origin/main` `a26f1e0f0ddd6f956eace9f16b4d3eb097c35a1c` (code `6597c1c9e`).

## Problem

`SMSG_LFG_PARTY_INFO` now decodes into `WrathLfgState.party_lock`, but nothing reads it:
`GetLFDLockInfo` was absent, so the stock Dungeon Finder frame could not show a party member's
dungeon lock reason.

## Change

- `GetLFDLockInfo(dungeonID, playerIndex)` follows the reference `Script_GetLFDLockInfo`:
  - both arguments go through the usage-checked number ABI;
  - a negative dungeon or a player index below 2 returns no values;
  - `playerIndex 2` is the first party row, 3 the second, and so on;
  - the name comes from the roster member with that GUID, else the stock `UNKNOWN` global, else
    `"Unknown"`;
  - a lock whose `slot & 0xFFFFFF` matches the dungeon returns its reason, otherwise 0.
- The UI test covers a named member's locked and unlocked slots, an out-of-range index, a
  negative dungeon, the usage error and the unknown-name fallback.

## Verification

- `rustfmt --edition 2021 --check crates/benilla-ui/src/script/wrath_natives.rs`: clean.
- No Cargo, client, server or game data run locally.
- CI 46307817558 (main 9ab834625): **success**, `gates` and `windows`; the focused test ran:
  `script::wrath_natives::tests::get_lfd_lock_info_reads_party_rows_and_names ... ok`.

## Boundaries

`playerIndex 1` is the player's own `SMSG_LFG_PLAYER_INFO` lock table, which is still not
decoded; it returns no values like an invalid index. `RequestLFDPlayerLockInfo` remains a stub.
