# 2026-11-27 Wrath RAID Aura Filter, Tracked Achievements, and Display Channel Selection

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

## Scope

Disjoint `benilla-ui` + minimal `benilla-app` query-hub Wrath 3.3.5a slice (non-overlapping with `docs/architecture/crate-splitting-hotpatch-plan.md` leaf crate extractions):

1. **Wrath `RAID` aura filter** (`UnitAura`, `UnitBuff`, `UnitDebuff`, `GameTooltip:SetUnitAura`/`SetUnitBuff`/`SetUnitDebuff`):
   - `crates/benilla-ui/src/script/wrath_aura.rs`: Added `pub raid_listed: bool` to `WrathAuraView`; parsed `"RAID"` in `Filter::parse` instead of raising `"Wrath RAID aura filtering requires the native raid policy"`; enforced `(!filter.raid || aura.raid_listed)` in `find`. Added focused unit test `wrath_raid_filter_selects_castable_buffs_dispellable_debuffs_and_tooltips`.
   - `crates/benilla-app/src/ui_aura.rs`: Made `RaidFilter` and `RaidFilter::build` `pub(crate)`; extracted `RaidFilter::keeps_helpful(&self, catalog, helpful, spell_id)` (checking `d.dispel != 0 && self.dispels.contains(&d.dispel)` on harmful auras and castable buff policy on helpful auras) and delegated `RaidFilter::keeps` to it.
   - `crates/benilla-app/src/ui_script/wrath_queries.rs`: Built `RaidFilter` in `SpellQueries::unit_auras` from `self.known` and `self.pet` (gated on `pet.has_bar()` and `d.in_pet_book()`, matching `ui_aura.rs`) and populated `WrathAuraView::raid_listed`.

2. **Tracked achievements** (`GetTrackedAchievements`, `GetNumTrackedAchievements`, `AddTrackedAchievement`, `RemoveTrackedAchievement`, `IsTrackedAchievement`, `UiScript::set_wrath_tracked_achievements`):
   - `crates/benilla-ui/src/script/model.rs`: Added `wrath_tracked_achievements: Vec<u32>`.
   - `crates/benilla-ui/src/script/wrath_natives.rs`: Replaced empty/zero stubs with model-backed state (deduplicated, capped at 10 per 12340 WatchFrame, firing `TRACKED_ACHIEVEMENT_UPDATE` with the achievement ID, cleared in `clear_wrath_scoped_ui`). Added `wrath_tracked_achievements_add_remove_cap_and_fire_update` and updated the two existing `WrathAuraView` test literals with `raid_listed: false`.

3. **Display channel selection** (`GetSelectedDisplayChannel`, `SetSelectedDisplayChannel`):
   - `crates/benilla-ui/src/script/model.rs`: Added `selected_display_channel: Option<u32>`.
   - `crates/benilla-ui/src/script/wrath_natives.rs`: Backed `GetSelectedDisplayChannel` and added `SetSelectedDisplayChannel(index)` validated against `3 + confirmed_channel_count`, firing `CHANNEL_UI_UPDATE` on change, hiding stale out-of-range selections, and clearing in `clear_wrath_scoped_ui`. Added `wrath_display_channel_selection_tracks_confirmed_channels_and_fires_update`.

4. **Inventory reconciliation**:
   - `.scratch/project-b/issues/18-stock-replacement-inventory.md`: Updated the tracked achievements, display channel selection, and Wrath `RAID` aura rows (marked `SOURCE-OBSERVED`).

## Verification Status

- **SOURCE-OBSERVED only** — compilation and tests were **not run** in this environment (no `cargo`/`rustc`/`sccache` available).
- `1.12` `reference_surface.rs` was not modified; all new globals live strictly under `UiTarget::Wrath335` in `wrath_natives.rs`.

## Recommended Targeted Verification

```bash
cargo test -p benilla-ui wrath_aura::tests
cargo test -p benilla-ui wrath_tracked_achievements
cargo test -p benilla-ui wrath_display_channel_selection
cargo test -p benilla-ui wrath_lfg_
cargo test -p benilla-app ui_aura::tests::the_raid_filter
```
