# Wrath threat presentation: warning gate, sounds, world text, tutorial 53
Status: landed on main (`5aa91a887`, merge `40fc36625`, clippy fix `2dccfba06`); CI 46716009710 passed
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-threat-presentation
Issue: none
Next: owner live check of the threat sound, orange world-text warning, and `IsThreatWarningEnabled()` gate
Files: crates/benilla-app/src/wrath_threat.rs, crates/benilla-app/src/wrath_threat_presentation.rs, crates/benilla-ui/src/script/wrath_natives.rs (IsThreatWarningEnabled), crates/benilla-app/src/ui_script/wrath_threat_feed.rs

Review area 5, task 2 (ClaudeJR's lane, item 5). Claude Code took it because it extends the threat
meter it landed (`2026-12-01-wrath-threat-meter.md`). ClaudeJR: skip it.

Base: `origin/main` `c36074e28`.

## Reference

wowdecomp-reference `e67b6ffef2`:

| Behaviour | Where |
|---|---|
| Fresh flag `m_clientFlags & 0x8` set when the active player's entry is created | `Unit_C.cpp` `CreateThreatEntry` `0x7416f0` |
| 1 to 2 for the player: `PlayUISound(15262)` under `threatPlaySounds`; world text unless fresh; the rescale clears the flag | `UpdateThreatEntry` `0x71c3b0` |
| The player's change as the top (3/4): world text and `PlayUISound(15263)`, both unless fresh; clears the flag | `UpdateThreatStatus` `0x737620` |
| World text: gated by the warning and `threatWorldText`; silent for 2 to 1 and 3 to 4; `COMBAT_THREAT_<INCREASE/DECREASE>_<new>` replaces the mob's `WT_THREAT` text | `AddWorldThreatUpdateText` `0x719220`; `PlayerName.cpp` `PlayerNameDeleteText`/`CreateText` |
| `WT_THREAT` row: rise 2, in 150, out 760, life 1500 ms, normal size, orange `0xFFFF9900` | `WorldText.cpp:43` row 10 |
| Warning gate: `threatWarning` 0 off, 1 dungeon/raid map (`InstanceType` 1 or 2), 2 grouped, else on; signals both threat events with no unit | `GameUI.cpp` `UpdateThreatWarningEnabled` `0x519df0`; callers `GameUI_CVar.cpp:450`, `GameUI.cpp:3808`, `Player_C.cpp:11740` |
| `IsThreatWarningEnabled`: 1 or nil | `GameUI_Scripts.cpp` `Script_IsThreatWarningEnabled` `0x517d30` |
| Tutorial 53 when the player lands on a list, warning on, level 14 or more | `GameUI.cpp` `ThreatMapAdd` `0x52b370` |
| CVars: `threatWarning` "3", `threatWorldText` "1", `threatPlaySounds` "1" | `GameUI_CVar.cpp:642`, `:643`, `:645` |

## What changed

| Piece | Where |
|---|---|
| The owner queues `ThreatCue`s (listed, sound, world text) for the active player, with the fresh flag; `apply` takes the player guid | `crates/benilla-app/src/wrath_threat.rs`, drain in `wrath.rs` |
| Gate (`ThreatWarning`), recomputed when an input changes; cue player: sounds, world text, tutorial | `crates/benilla-app/src/wrath_threat_presentation.rs` (plugin in `game_plugins.rs`) |
| `UiSoundKit` message: `PlayUISound` by kit id, 2D SFX | `crates/benilla-app/src/sound/ui.rs` |
| Threat world-text row and the replace-on-spawn rule | `crates/benilla-app/src/combat_text/law.rs`, `mod.rs` |
| Bare `UNIT_THREAT_*` events at each gate recompute | `crates/benilla-app/src/ui_script/wrath_threat_feed.rs` |
| `IsThreatWarningEnabled` from the host (was the constant `true`) | `benilla-ui` `script/wrath_threat.rs`, `host.rs`, `wrath_natives.rs`; `script_calls.rs` |
| `threatWorldText` registered ("1"), beside `threatPlaySounds` | `cvars/table.rs`, `ui_script/lifecycle.rs` |

`wrath.rs` changed only at the threat drain arm (two lines).

## Not modelled

- The gate is recomputed when an input changes (setting, map, world scope, grouped or not).
  The client recomputes it on every group list, so a group list that changes nothing fires no
  bare threat events here.
- `PlayerNameCreateText`'s first-person-camera and player-type skips: they never apply to a mob in
  normal play.
- The tooltip refresh (`UnitTooltipUpdate`).
- Whether the 3.3.5a `GlobalStrings.lua` defines every `COMBAT_THREAT_*` key: no client data was
  read. A missing or empty key floats nothing, as in the client.
- The world text rides the 1.12 floating-text engine (`combat_text`), with the Wrath row added.
  Its seat and anchor rules are that engine's.

## Verification

- Source and reference review only. No local Cargo, client or server run (owner rule).
- `rustfmt --edition 2021 --check` clean on every touched file.
- Focused tests: 5 new, 2 extended.
  - `wrath_threat.rs`: `the_players_transitions_queue_sounds_text_and_the_tutorial`.
  - `wrath_threat_presentation.rs`: gate table, world-text keys.
  - `wrath_threat_feed.rs`: `a_warning_recompute_fires_both_events_with_no_unit`.
  - `combat_text/mod.rs`: `a_threat_text_replaces_the_units_last_one`.
  - Extended: `config_rows_match_the_byte_table` and the `benilla-ui` native test (gate nil
    without a host, 1 with one).
- CI 46711770210 on `40fc36625`: compiled; the `test` step passed (benilla-app and benilla-ui,
  every new test included, the benilla-ui native test too) and `windows` passed. `player-clippy`
  failed: `type_complexity` on the feed's `VmWith` tuple, so `player-tests` did not run.
- CI 46716009710 on `2dccfba06` (a type alias): **success**, `gates` and `windows`; the
  benilla-app tests, `player-clippy` and `player-tests` all passed.
- Not verified in game.

## Owner checks

1. In a party or a dungeon, out-threat the tank on a mob. Expected: a sound plays, and an orange
   threat line floats over the mob.
2. `/dump IsThreatWarningEnabled()` prints 1 with the default `threatWarning` 3. After
   `/console threatWarning 0`, it prints nil and no threat glow shows.
