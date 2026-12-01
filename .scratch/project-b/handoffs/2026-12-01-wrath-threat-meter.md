# Wrath threat meter: owner, natives and events; revert of the broken b91d3a9c1 drop

Status: landed on main (`b9d0c248d`, test fix `234b5ad5b`)
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-threat-meter
Issue: none
Next: owner live check of the threat glow; next families are assigned in D:/Projects/wow/docs/prompts/2026-12-01

Base: `origin/main` `b91d3a9c1`.

## 1. Main was red: revert of `b91d3a9c1`

`b91d3a9c1` ("push", 2026-12-01 12:20 +0300) put a stale Gemini working tree on `main`: 65 files,
+13k lines. CI 46615406251 failed on `fmt` (seven files) and on compile:

```
error[E0428]: the name `achievements` is defined multiple times
error[E0252]: the name `load_achievement_catalog` is defined multiple times
error[E0252]: the name `AchievementCatalog` is defined multiple times
error[E0432]: unresolved imports `achievements::parse_achievement_catalog`, ...
error: could not compile `benilla-formats` (lib) due to 4 previous errors
```

Compilation stopped at `benilla-formats`, so later crates never compiled. Reading the source also
showed: `opcode.rs` declared about ten opcodes a second time (the system-decoder change had already
added them); `Cargo.lock` dropped `benilla-client`, `benilla-dev` and `benilla-souls`; and the app
feeds (`wrath_*_feed.rs`) used decoder types that do not exist on `main` (`HighestThreatUpdate`,
`ThreatClear { unit_guid }`) and were not declared as modules.

The owner chose to revert the code and keep the notes. Commit `685403608` reverts everything under
`crates/`, `Cargo.lock`, `bun.lock`, the scripts' file modes and the issue-18 edit. It keeps the
seven `.scratch/project-b/handoffs/2026-11-2*` notes the drop added. Those notes describe code that
is no longer on `main`. The code tree is now the green state of CI 46551964426.

The drop's UI modules (`wrath_calendar.rs`, `wrath_guild_bank.rs`, `wrath_arena_team.rs` and
others) remain in history at `b91d3a9c1`. A later family task can read them as source material.
They were not reviewed against the reference.

## 2. The threat meter

The four threat decoders from `1302e39a0` previously translated to nothing.

| Piece | Where |
|---|---|
| Owner: per-unit lists (status 1..4, stored percent, threat), victim map, signals | `crates/benilla-app/src/wrath_threat.rs` (`WrathThreat`, on `WrathWorldView::threat`) |
| IO thread → `WrathFeedEvent::Threat` → drain (scope check, unit must be held) | `crates/benilla-app/src/wrath.rs` |
| Clears: world scope (`clear_rune_calendar`), a unit leaving the digest | `wrath.rs` |
| Host queries `threat_situation`, `unit_threat` (melee-range scaled percent) | `benilla-ui/src/script/host.rs`, `ThreatQueries` in `wrath_threat.rs`, `script_calls.rs` |
| `UnitThreatSituation`, `UnitDetailedThreatSituation` | `crates/benilla-ui/src/script/wrath_threat.rs` (installed from `wrath_world.rs` and `unit/bindings.rs`) |
| `UNIT_THREAT_SITUATION_UPDATE`, `UNIT_THREAT_LIST_UPDATE` | `crates/benilla-app/src/ui_script/wrath_threat_feed.rs` |

Reference anchors (wowdecomp-reference `e67b6ffef2`): `Unit_C.cpp` `CalculateThreat` `0x7374c0`,
`ClearThreatList` `0x7345c0`, `CreateThreatEntry` `0x7416f0`, `UpdateThreatEntry` `0x71c3b0`,
`UpdateThreatStatus` `0x737620`, `UpdateThreat` `0x7417a0`, `RemoveThreat` `0x737750`, the
`Packet_*` handlers; `GameUI.cpp` `ComputeMaxThreatLevel` `0x519d50`, `GetThreatSituation`
`0x52a1a0`; `ScriptEvents_Scripts.cpp` `0x613a60`, `0x613b40`; `ScriptEvents.cpp:209`
`Script_SendUniqueSignal`; `Unit.cpp` `GetMeleeRange` `0x4f5f40`.

Behaviour notes:

- Signals are stamped from one monotonic counter. The feed fires everything newer than its memo,
  in order, once per guid and event, to every token that names the guid now. This matches the
  client's per-frame unique-signal queue.
- `UnitDetailedThreatSituation` with no mob token raises the usage error. The reference resolves
  both tokens, and the old stub accepted one.
- A message for a unit the view does not hold is dropped, as in the client.

Not modelled (named, no owner yet): the threat sounds (`PlayUISound` 15262/15263), the world-text
threat warnings (`AddWorldThreatUpdateText`, gated by `threatWarning`/`threatWorldText`), the
tooltip refresh and tutorial 53.

## 3. Verification

- Source and reference review only. No local Cargo, client or server run (owner rule).
- `rustfmt --edition 2021 --check` is clean over `benilla-app` and `benilla-ui`.
- Focused tests added (6): 4 in `wrath_threat.rs` (status states, cross-mob fold, signals and
  clear, no-top status), 1 in `wrath_threat_feed.rs` (events once, in order, to the right
  tokens), 1 in `benilla-ui` `wrath_threat.rs` (natives against a stub host, usage error).
- CI 46667864903 on `d84e5923a`: cancelled by the fix push. Rust-analyzer had flagged an E0451
  in the feed test (struct-update syntax on `WrathWorldView`, which has a private field).
- CI 46668685405 on `234b5ad5b`: **success**, `gates` and `windows`; compiles. The tested package
  was `benilla-app` only, because that push changed only `benilla-app`. Its five threat tests
  passed in `gates`, `player-tests` and `windows`. The `benilla-ui` native test
  (`the_natives_answer_from_the_hosts_threat_lists`) compiled but **did not run**. It runs the
  next time a push changes `benilla-ui`.
- Not verified in game: no threat meter or unit-frame glow has been observed live.

## 4. Next

1. Live check when the owner next plays: target a mob in a group or with a pet. The target frame's
   threat glow (`UnitFrame.lua:434`) should appear, and `/dump UnitDetailedThreatSituation("player",
   "target")` should return five values.
2. Next family from the 2026-12-01 session handout §4.2: guild bank.
