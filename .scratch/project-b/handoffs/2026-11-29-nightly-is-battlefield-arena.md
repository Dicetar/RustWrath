# IsBattlefieldArena from the listed map's instance type

Status: landed on main (e0d72d68f)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/is-battlefield-arena
Issue: none
Next: one final CI run; the arena queue source remains separate

Base: `origin/main` `4aa2555bd039ff3c778e8eb18e1cb37e8d303f0f` (code `81da6fa74`).

## Problem

`IsBattlefieldArena` was a false stub with an unsupported-native warning. The reference
(`Script_IsBattlefieldArena`, `0x54BAE0`) reads the selected `BattlemasterList` row's
`m_instanceType` and returns **1.0** for arena (4), **nil** otherwise. The client's
`BattlefieldListView` carries the listed battlemaster map but no arena flag.

## Change

- `BattlefieldListView.is_arena` is set from the listed map's `Map.dbc` `InstanceType == 4`.
  The battlemaster's map carries the same instance type as its `BattlemasterList` row, and
  `Map.dbc` is the catalog the app already holds; this avoids adding a second DBC loader.
- `list_view` fills it from `MapCatalog::instance_type(map_id)`.
- `IsBattlefieldArena` returns `1.0` or `nil`, matching the reference's number/nil shape, instead
  of `false`.
- Tests:
  - `battlefield_queue::tests::is_battlefield_arena_reads_the_listed_map_type` checks 1.0 and nil;
  - `ui_battlefield::tests::the_list_view_resolves_the_listed_map_or_map_zero` now checks a
    battleground map (529, false) and Nagrand Arena (559, true) through the real `Map.dbc`.

## Verification

- `rustfmt --edition 2021 --check` on the four files: clean.
- No Cargo, client, server or game data run locally.
- CI 46299780605 (main e0d72d68f): **success**, `gates` and `windows`. Both focused tests ran:
  `script::battlefield_queue::tests::is_battlefield_arena_reads_the_listed_map_type` and
  `ui_battlefield::tests::the_list_view_resolves_the_listed_map_or_map_zero` (the latter with
  Nagrand Arena 559).

## Boundaries

The value is the listed battlemaster map's instance type, not a separately loaded
`BattlemasterList.dbc`; the two carry the same type. It does not invent arena queue state where
the 1.12-shaped `BattlefieldStatus` has none.
