# Handoff: Wrath World-State Live Updates, Arena Seasons, LFG Party Locks & 3.3.5a Achievements

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

- **Date:** 2026-11-27
- **Scope:** Two disjoint Wrath 3.3.5a (build 12340) client reimplementation slices that stay clear of `caludeJr`'s leaf crate-splitting targets (`addon_harness`, `ui_tooltip`, `sound`, leaf UI panel extractions):
  1. **Slice 1 — Live World-State Deltas, Arena Seasons, Battlefield Arena & LFG Party-Lock Wire + Natives**
  2. **Slice 2 — Full 3.3.5a Achievements Wire Codecs, DBC Catalog, Scoped Host State & `Blizzard_AchievementUI` Native Surface**
- **Verification status:** **SOURCE-OBSERVED ONLY.** No `cargo`, `rustc`, `clippy`, client, server, or database command was run in this environment (toolchain is not present in the container). Compilation, unit tests, and live gameplay remain **UNVERIFIED** until run on the workstation or in CI.

---

## Slice 1: World-State Live Updates, Arena Seasons, Battlefield Arena & LFG Party Locks

### Wire & Protocol (`benilla-protocol-wrath`)
- `crates/benilla-protocol-wrath/src/opcode.rs`
  - Added `CMSG_LFG_GET_PARTY_LOCK = 0x371` and `SMSG_LFG_PARTY_INFO = 0x372` (plus opcode test assertions).
- `crates/benilla-protocol-wrath/src/gameplay/social.rs`
  - Added `pub const GROUP_TYPE_LFG_RESTRICTED: u8 = 0x04;`.
- `crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs`
  - Added `encode_lfg_get_party_lock()` (empty body), shared `read_party_lock_block(&mut Reader<'_>, allow_empty: bool)`, `read_lfg_party_info(&[u8]) -> Result<Vec<LfgPartyLock>>`, and unit test `lfg_party_info_decodes_empty_and_populated_blocks_and_rejects_bad_frames`.
- `crates/benilla-protocol-wrath/src/gameplay.rs`
  - Added `ServerEvent::LfgPartyInfo(Vec<LfgPartyLock>)` (`0x372`, `DecoderFamily::WrathSystems`) and `ServerEvent::UpdateWorldState { id: u32, value: u32 }` (`0x2C3` via `read_update_world_state`), with unit tests for exact bounds, truncation, and trailing-byte rejection.

### App State & Feeds (`benilla-app`)
- `crates/benilla-app/src/net.rs`, `crates/benilla-app/src/net/io.rs`
  - Added `ClientCommand::LfgGetPartyLock { session_epoch, world_generation }` (ignored by donor IO loop).
- `crates/benilla-app/src/wrath.rs`
  - Bridged `ServerEvent::UpdateWorldState { id, value }` → `SessionEvent::WorldStates { scope: None, states: vec![(id, value)] }`.
  - Bridged `ServerEvent::LfgPartyInfo` → `WrathFeedEvent::LfgPartyInfo` → `WrathWorldView::{lfg_party_locks, lfg_party_locks_revision}` (increment clamped with `.wrapping_add(1).max(1)` and reset on session/world clear).
  - Wired `ClientCommand::LfgGetPartyLock` in `wrath_tap_commands` → `CMSG_LFG_GET_PARTY_LOCK`.
- `crates/benilla-app/src/world_state_ui.rs`
  - Projects world states `3191` (`WORLD_STATE_CURRENT_ARENA_SEASON`) and `3901` (`WORLD_STATE_PREVIOUS_ARENA_SEASON`) into `UiScript::set_wrath_arena_seasons(...)` and fires `ARENA_SEASON_WORLD_STATE` on change, running even when `WorldStateUI.dbc` is absent.
  - Added unit test `arena_season_world_states_project_and_fire_event_without_catalog`.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`
  - Reads `Option<Res<GroupState>>` and `Option<Res<NameCache>>` (`Ask::Read`), projects `GROUP_TYPE_LFG` & `GROUP_TYPE_LFG_RESTRICTED` via `set_wrath_lfg_group_flags`, resolves member names and projects `lfg_party_locks` via `set_wrath_lfg_party_locks` (firing `LFG_LOCK_INFO_RECEIVED`), and drains `WrathScopedCommand::LfgGetPartyLock`.

### UI Model & Lua Natives (`benilla-ui`)
- `crates/benilla-ui/src/script/model.rs`, `crates/benilla-ui/src/script/mod.rs`
  - Added `WrathLfgPartyLockState`, fields on `WrathLfgState` (`in_lfg_group`, `restrictions`, `party_locks`, `party_locks_revision`), `WrathScopedCommand::LfgGetPartyLock`, and `Model::{wrath_arena_season, wrath_previous_arena_season}`.
- `crates/benilla-ui/src/script/wrath_natives.rs`
  - Replaced stubs with state-backed natives: `GetCurrentArenaSeason`, `GetPreviousArenaSeason`, `IsBattlefieldArena`, `HasLFGRestrictions`, `RequestLFDPartyLockInfo`, `GetLFDLockPlayerCount`, `GetLFDLockInfo(dungeonID, index)`, and updated `IsPartyLFG` to read `GroupState` LFG flag as well as queue state.
  - Added `UiScript::set_wrath_arena_seasons`, `set_wrath_lfg_group_flags`, `set_wrath_lfg_party_locks`, cleared arena seasons in `clear_wrath_scoped_ui`, updated `unsupported_wrath_natives_validate_bounds_and_warn_once`, and added `arena_season_battlefield_arena_and_lfg_party_lock_natives_read_host_state`.

---

## Slice 2: Wrath 3.3.5a Achievements Protocol, DBC Catalog, State Owner & `Blizzard_AchievementUI`

### Wire & Protocol (`benilla-protocol-wrath`)
- `crates/benilla-protocol-wrath/src/opcode.rs`
  - Added `SMSG_ACHIEVEMENT_EARNED = 0x468`, `SMSG_CRITERIA_UPDATE = 0x46A`, `CMSG_QUERY_INSPECT_ACHIEVEMENTS = 0x46B`, `SMSG_RESPOND_INSPECT_ACHIEVEMENTS = 0x46C`, `SMSG_ALL_ACHIEVEMENT_DATA = 0x47D`, `SMSG_CRITERIA_DELETED = 0x49E`, `SMSG_ACHIEVEMENT_DELETED = 0x49F`, plus unit test assertions.
- `crates/benilla-protocol-wrath/src/gameplay/achievements.rs` *(new)*
  - Bounded decoders for all 6 server packets (`MAX_ACHIEVEMENTS = 4096`, `MAX_CRITERIA = 32_768`, `LIST_SENTINEL = u32::MAX`, packed-u64 criteria counters, exact trailing-byte checks) and `encode_query_inspect_achievements(guid)` using `pack_guid`.
  - Unit tests covering empty/populated snapshots, >32-bit counters, inspect query/response, earned/criteria/delete packets, prefix truncation, trailing bytes, and oversize list `DecodeFailure::InvalidCount`.
- `crates/benilla-protocol-wrath/src/gameplay.rs`
  - Exported `pub mod achievements`, added all 6 `ServerEvent` variants under `DecoderFamily::WrathSystems`, wired `parse()` arms, and added dispatch test coverage.

### DBC Loaders (`benilla-formats`)
- `crates/benilla-formats/src/achievements.rs` *(new)* & `crates/benilla-formats/src/lib.rs`
  - Added 3.3.5a loaders for `Achievement.dbc` (62 cols), `Achievement_Category.dbc` (20 cols), and `Achievement_Criteria.dbc` (31 cols), reading 9-locale Wrath strings via `loc_str_index(..., locale.wrath_index())` and joining `SpellIcon.dbc` paths.
  - Added synthetic WDBC unit test `parses_synthetic_wrath_achievement_dbcs`.

### UI Catalog, State & Lua Natives (`benilla-ui`)
- `crates/benilla-ui/src/script/wrath_achievements.rs` *(new)*
  - Engine-free catalog structs (`WrathAchievementEntry`, `WrathAchievementCategoryEntry`, `WrathAchievementCriteriaEntry`, indexed `WrathAchievementCatalog`), `WrathAchievementUiState`, `unpack_wow_date` (`Util.cpp::secsToTimeBitFields`), and 22 core 12340 `Blizzard_AchievementUI` Lua natives:
    - `CanShowAchievementUI`, `HasCompletedAnyAchievement`, `GetTotalAchievementPoints`
    - `GetAchievementInfo` (both 1-arg ID and 2-arg `(categoryID, index)` overloads), `GetAchievementInfoFromCriteria`, `GetAchievementCategory`, `GetAchievementLink`
    - `GetAchievementNumCriteria`, `GetAchievementCriteriaInfo` (including `shares_criteria` indirection and copper/silver/gold formatting for `CRITERIA_FLAG_MONEY`)
    - `GetCategoryList`, `GetStatisticsCategoryList`, `GetCategoryInfo`, `GetCategoryNumAchievements`
    - `GetLatestCompletedAchievements`, `GetPreviousAchievement`, `GetNextAchievement`, `GetStatistic`
    - `SetAchievementComparisonUnit`, `ClearAchievementComparisonUnit`, `GetAchievementComparisonInfo`, `GetComparisonAchievementPoints`, `GetComparisonCategoryNumAchievements`
  - Added `UiScript::set_wrath_achievement_catalog`, `set_wrath_achievements_state`, `set_wrath_comparison_achievements`, and comprehensive unit test `achievement_natives_read_catalog_progress_chains_and_comparison`.
- `crates/benilla-ui/src/script/{model.rs, mod.rs, wrath_natives.rs}`
  - Added `WrathScopedCommand::QueryInspectAchievements`, `Model::wrath_achievements`, re-exports, replaced `CanShowAchievementUI` & `HasCompletedAnyAchievement` stubs with `super::wrath_achievements::install(lua)?`, and cleared session data (keeping the immutable DBC catalog) in `clear_wrath_scoped_ui()`.

### App State, Startup Load & UI Feed (`benilla-app`)
- `crates/benilla-app/src/net.rs`, `crates/benilla-app/src/net/io.rs`
  - Added `ClientCommand::QueryInspectAchievements { target_guid, session_epoch, world_generation }`.
- `crates/benilla-app/src/entities.rs`
  - Loads `benilla_formats::load_achievement_catalog(&mut chain)` when `crate::wrath::selected_from_env()` is true and inserts `WrathAchievementCatalogRes`.
- `crates/benilla-app/src/ui_script/wrath_achievement_feed.rs` *(new)*
  - Read-only `VmWith<(Option<Res<WrathWorldView>>, Option<Res<WrathAchievementCatalogRes>>)>` feed with `Local<VmMemo<AchievementFeedMemo>>` that installs the catalog once per VM, syncs progress revisions, and fires `RECEIVED_ACHIEVEMENT_LIST`, `ACHIEVEMENT_EARNED`, `CRITERIA_UPDATE`, and `INSPECT_ACHIEVEMENT_READY`.
  - Added unit test `achievement_feed_projects_catalog_progress_and_fires_events`.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`
  - Drains `WrathScopedCommand::QueryInspectAchievements` into `ClientCommand::QueryInspectAchievements`.
- `crates/benilla-app/src/wrath.rs`
  - Added `WrathAchievementsState` on `WrathWorldView`, `WrathAchievementCatalogRes`, all 6 achievement `WrathFeedEvent` variants, `ClientCommand::QueryInspectAchievements` tap handling (`CMSG_QUERY_INSPECT_ACHIEVEMENTS`), recv-loop forwarding, `apply_wrath_feed` state updates (filtering `AchievementEarned` to `earned.guid == view.player_guid`), `clear_rune_calendar()` reset, and `wrath_achievement_feed::feed` registration in `WrathPlugin::build`.

---

## Remaining Gaps / Next Dependent Slices
- Secondary `Blizzard_AchievementUI` helpers (`GetComparisonStatistic`, `GetCategoryAchievementPoints`, `GetAchievementCriteriaInfo` comparison mode, guild/server-first chat toast formatting for other players' `SMSG_ACHIEVEMENT_EARNED`) can be added incrementally on top of `WrathAchievementsState`.
- Remaining warn-once / empty-shape Wrath natives in `wrath_natives.rs`: `GetArenaTeam` (needs arena team roster packets), `GetRandomBGHonorCurrencyBonuses`, `GetCombatRatingBonus` fallback when `gtCombatRatings.dbc` is absent, and disabled-subsystem stubs (`GetVoiceStatus`, `VoiceChat_Animate`, `BNGetNumFriendInvites`).
- Live AzerothCore server verification for `SMSG_ALL_ACHIEVEMENT_DATA`, `SMSG_UPDATE_WORLD_STATE` Arena Seasons, `SMSG_LFG_PARTY_INFO`, and opening stock `Blizzard_AchievementUI`.

## Targeted Workstation Verification Commands
```powershell
cargo test -p benilla-protocol-wrath
cargo test -p benilla-formats achievements
cargo test -p benilla-ui wrath
cargo test -p benilla-app world_state_ui
cargo test -p benilla-app wrath_achievement_feed
cargo check -p benilla-client --no-default-features
cargo clippy --workspace --all-targets -- -D warnings
```
