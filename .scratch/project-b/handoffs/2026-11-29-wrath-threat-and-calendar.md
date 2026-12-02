# Handoff — 3.3.5a Threat / Aggro & Full Interactive Calendar (`Blizzard_Calendar`)

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

- **Date:** 2026-11-29
- **Verification status:** **SOURCE-OBSERVED ONLY** (neither `cargo` nor `rustc` is installed in this container; no build, unit test, client, or live server check was executed here).
- **Disjointness:** Strictly disjoint from `caludeJr` crate-splitting targets (`addon_harness`, `ui_tooltip`, `sound`, `script_calls`, leaf `ui_*` panel extractions).

## What Was Implemented

### 1. Slice 7 — 3.3.5a Threat / Aggro Subsystem
- **Protocol (`crates/benilla-protocol-wrath`)**:
  - `src/opcode.rs`: Added `SMSG_HIGHEST_THREAT_UPDATE` (`0x482`), `SMSG_THREAT_UPDATE` (`0x483`), `SMSG_THREAT_REMOVE` (`0x484`), `SMSG_THREAT_CLEAR` (`0x485`) + assertions.
  - `src/gameplay/threat.rs` (NEW): Bounded decoders (`MAX_THREAT_ENTRIES = 256`), `ThreatEntry`, `HighestThreatUpdate`, `ThreatUpdate`, `ThreatRemove`, `ThreatClear`, and unit tests.
  - `src/gameplay.rs`: Registered `pub mod threat`, `DecoderFamily::WrathSystems`, 4 `ServerEvent` variants, and decode dispatch arms.
- **UI VM (`crates/benilla-ui`)**:
  - `src/script/wrath_threat.rs` (NEW): `WrathMobThreatView`, `WrathThreatUiState`, `DetailedThreat`, `compute_detailed_threat`, `max_threat_situation`, live `UnitThreatSituation`, `UnitDetailedThreatSituation` (preserving stock `Usage:` check), `GetThreatStatusColor`, `UiScript::set_wrath_threat_state`, and unit tests.
  - Installed in `src/script/mod.rs::install_in_game` (`UiTarget::Wrath335`) after `unit::install` and `wrath_world::install` so live threat tables cleanly supersede fallback stubs while keeping Glue VM untouched.
  - Reset in `src/script/wrath_natives.rs` (`set_wrath_scope`, `clear_wrath_scoped_ui`).
- **App (`crates/benilla-app`)**:
  - `src/wrath.rs`: Added `WrathMobThreatRecord`, `WrathThreatState`, `WrathWorldView::threat`, `WrathFeedEvent::HighestThreatUpdate`/`ThreatUpdate`/`ThreatRemove`/`ThreatClear`, `translate_live` passthrough, recv loop forwarding, `apply_wrath_feed` state updates, `clear_rune_calendar` reset, and `wrath_threat_feed::feed` scheduling.
  - `src/ui_script/wrath_threat_feed.rs` (NEW): Projects `world.threat` into `UiScript::set_wrath_threat_state`, fires `UNIT_THREAT_LIST_UPDATE` for every unit token naming the affected mob and `UNIT_THREAT_SITUATION_UPDATE` for `"player"` and affected group members, plus Bevy `run_system_once` unit test.

### 2. Slice 8 — 3.3.5a Full Interactive Calendar (`Blizzard_Calendar`)
- **Protocol (`crates/benilla-protocol-wrath`)**:
  - `src/opcode.rs`: Added 20 interactive Calendar opcodes (`0x42A`, `0x42D`–`0x431`, `0x433`–`0x435`, `0x437`, `0x43A`–`0x43C`, `0x440`–`0x443`, `0x445`, `0x447`–`0x448`, complementing existing `0x429`, `0x432`, `0x436`, `0x43D`, `0x4BA`) + assertions.
  - `src/gameplay/calendar.rs` (NEW): `pack_wow_time`/`unpack_wow_time`, 10 server decoders (`read_send_event` through `read_send_num_pending`), 12 client encoders (`encode_get_event` through `encode_event_signup`), and unit tests.
  - `src/gameplay.rs`: Registered `pub mod calendar`, `DecoderFamily::WrathSystems`, 10 `ServerEvent` variants, and decode dispatch arms.
- **UI VM (`crates/benilla-ui`)**:
  - `src/script/wrath_calendar.rs` (NEW): `WrathCalendarEventSummaryView`, `WrathCalendarInviteView`, `WrathCalendarOpenEventView`, `WrathCalendarHolidayView`, `WrathCalendarRaidLockoutView`, `WrathCalendarUiState`, 38 `Blizzard_Calendar` Lua bindings (month/day navigation, day events, holidays, raid lockouts, open/close event, invite roster, RSVP, signup, moderator status, create/update/remove/copy event, pending count), `UiScript::set_wrath_calendar_detail`, and unit tests.
  - `src/script/model.rs`: Added 12 `WrathScopedCommand::Calendar*` variants and `Model.wrath_calendar_detail`.
  - Installed in `src/script/mod.rs::install_in_game` (`UiTarget::Wrath335`); reset in `src/script/wrath_natives.rs`.
- **App (`crates/benilla-app`)**:
  - `src/net.rs` & `src/net/io.rs`: Added the 12 `ClientCommand::Calendar*` variants (ignored cleanly in 1.12 donor `io.rs`).
  - `src/ui_script/wrath_rune_calendar_feed.rs`: Forwarded all 12 `WrathScopedCommand::Calendar*` variants to `ClientCommand::Calendar*` inside the single-owner command drain.
  - `src/wrath.rs`: Added `WrathCalendarEventSummaryRecord`, `WrathCalendarDetailState`, `WrathWorldView::calendar_detail` (synced inside `apply_calendar` using packed `calendar.zone_time` as well as all 10 `WrathFeedEvent::Calendar*` handlers), 12 `wrath_tap_commands` encoders, `clear_rune_calendar` reset, and `wrath_calendar_feed::feed` scheduling.
  - `src/ui_script/wrath_calendar_feed.rs` (NEW): Projects `world.calendar_detail` (resolving player names via `NameCache` + `crate::query_cache::Ask::Read`) into `UiScript::set_wrath_calendar_detail`, fires `CALENDAR_UPDATE_EVENT_LIST`/`OPEN_EVENT`/`UPDATE_EVENT`/`CLOSE_EVENT`/`UPDATE_INVITE_LIST`/`UPDATE_PENDING_INVITES`, plus Bevy `run_system_once` unit test.

## Static Audit Fixes Caught Before Handoff
- `crates/benilla-ui/src/script/wrath_threat.rs`: Switched `UnitGuids` test initialization from `Vec<u64>` to `[u64; 4]`, passed `&UnitGuids` to `set_unit_guids`, and switched token lookups to `UnitGuids::resolve` so unknown unit tokens return `nil` cleanly.
- `crates/benilla-app/src/wrath.rs`: Passed `calendar.zone_time` (packed `WowTime` `u32`, not Unix `server_time`) into `WrathCalendarDetailState::server_time` so `CalendarGetMonth(0)` unpacks the real Gregorian month/year.
- Verified zero duplicate opcode constants, exhaustive `ServerEvent`/`WrathGameplayEvent`/`WrathFeedEvent`/`ClientCommand`/`WrathScopedCommand` coverage, valid `Reader` methods, valid `super::event::fire_global` signatures, and zero `.to_string_lossy().into_owned()` or `ScriptValue::Num` occurrences.

## Workstation Verification Commands (Not Yet Run)
```powershell
cargo test -p benilla-protocol-wrath gameplay::threat::tests gameplay::calendar::tests opcode::tests
cargo test -p benilla-ui script::wrath_threat::tests script::wrath_calendar::tests
cargo test -p benilla-app wrath_threat_feed::tests wrath_calendar_feed::tests
```
