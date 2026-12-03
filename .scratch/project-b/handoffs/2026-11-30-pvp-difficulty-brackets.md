# PvPDifficulty brackets for the Wrath battlefield info

Status: landed on main (e63c67f06)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/pvp-difficulty-brackets
Issue: none
Next: the remaining release work is owner-gated on the package run

Base: origin/main 6a49106baeda10f6f9962a44869832b3260c0c1a (code 9132d5ca2).

## Problem

Wrath GetBattlefieldInfo canEnter was approximated by the BattlemasterList row's own min/max
levels. The 12340 reference calls GetBracketForLevel: for BattlemasterList 32 (random BG) it
accepts exactly level 80, and for every other row it walks PvPDifficulty.dbc for the row's first
map and returns true when the player's level falls in one of that map's bracket ranges.

## Change

- benilla-formats loads PvPDifficulty.dbc into MapCatalog as PvpDifficultyRow rows keyed by map
  id in file order: bracket, min level, max level and difficulty. pvp_difficulty() exposes the
  rows and with_pvp_difficulty() seeds fixtures.
- BattlemasterInfo carries the first map's level ranges as brackets; ui_battlefield::list_view
  fills them from the resolved battlemaster map.
- Wrath GetBattlefieldInfo now computes canEnter as the reference does: id 32 accepts level 80
  exactly; any other id accepts a level inside one of the row's bracket ranges. The donor
  nine-value shape is unchanged.
- Tests: formats row mapping (pure fixture and shipped PvPDifficulty rows when data is present),
  the app list view checks the resolved brackets, and the UI native covers level 80/5, the
  random id 32 at 79/80 and the six-value shape.

## Verification

- rustfmt --edition 2021 --check on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46342514599 (main e63c67f06): **success**, gates and windows; benilla-app, benilla-formats
  and benilla-ui were the changed packages. These ran in both jobs:
  maps::tests::pvp_difficulty_rows_keep_the_map_and_bracket_range,
  maps::tests::the_shipped_pvp_difficulty_has_warsong_brackets,
  ui_battlefield::tests::the_wrath_list_resolves_its_battlemaster_row and
  script::battlefield_queue::tests::wrath_battlefield_info_reads_the_battlemaster_row.

## Boundaries

The reference's GetBracketForLevel also stops at the first row of a different map after it has
seen the selected map (its foundMap flag); the view reads the selected map's rows directly, which
is equivalent for well-formed contiguous DBC data. The bracket id itself is not exposed to Lua by
this native, only the canEnter answer.
