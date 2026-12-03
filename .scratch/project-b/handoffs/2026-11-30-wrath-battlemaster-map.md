# Wrath battlemaster list mapping and the battlefield info shape

Status: landed on main (76df89748)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-battlemaster-map
Issue: none
Next: the remaining release work is owner-gated on the package run

Base: origin/main 8fcf4d45fd80b6b58784d46fd16c81cba806a9b4 (code 227664a0b).

## Problem

A Wrath SMSG_BATTLEFIELD_LIST id is a BattlemasterList id, but the battlefield view passed it to
the Map.dbc catalogue as a map id, so the window's name and levels stayed unresolved. The Wrath
GetBattlefieldInfo also answered the donor nine-value Map.dbc tuple while the 12340 FrameXML reads
six values (name, description, maxGroup, canEnter, isHoliday, isRandom).

## Change

- benilla-formats loads BattlemasterList.dbc into MapCatalog: the eight map ids, instance type,
  group flag, localized name, max group size, holiday world state and level range, keyed by the
  list packet's bgTypeId. battlemaster() and battlemaster_map() expose it, and with_battlemasters
  seeds fixtures.
- benilla-protocol's battlefield list event carries bg_type_id for the Wrath packet (the donor
  packet leaves it None).
- ui_battlefield::list_view resolves the battlemaster's first map for the description and Map.dbc
  columns and carries a BattlemasterInfo (id, name, group cap, holiday state, levels) into the UI
  view.
- Wrath GetBattlefieldInfo now returns the reference's six values: the battlemaster name, the map
  description, the group cap, the level gate (1.0/nil), the holiday state (1.0/nil) and the id-32
  random flag (1.0/nil). The donor target keeps its nine-value shape.
- Tests: the formats mapping (pure fixture and shipped BattlemasterList.dbc row), the app list view
  resolving BattlemasterList 1 to Warsong Gulch, and the UI six-value Wrath native with
  level/holiday/random cases.

## Verification

- rustfmt --edition 2021 --check on the touched files: clean.
- No Cargo, client, server or game data run locally.
- CI 46339772996 (first push 76df89748): **failed** E0433 — the production module imports
  UiTarget only in its test module; the branch now uses super::UiTarget.
- CI 46340404896 (main 9132d5ca2): **success**, gates and windows; benilla-ui was the changed
  package and the Wrath GetBattlefieldInfo test ran in both jobs. The fix commit touched only
  benilla-ui, so the formats mapping and app list-view tests were compiled by workspace clippy
  but not executed in this run; the data-backed ones skip without an install.

## Boundaries

The reference's canEnter reads PvPDifficulty.dbc through GetBracketForLevel; benilla does not hold
that table, so the row's own min/max levels are the gate. The view uses the battlemaster's first
map for the description and map columns; a row with no map or no Map.dbc row therefore answers no
values, as the reference's missing-record arm does.
