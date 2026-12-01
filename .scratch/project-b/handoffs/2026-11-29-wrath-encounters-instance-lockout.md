# 2026-11-29 — Wrath 3.3.5a Subsystems Re-landed on `origin/main` + Boss Encounter Frames, Instance Lockouts, Server-First Achievement Broadcasts & Glyph Removal

**Status:** SUPERSEDED DRAFT — do not use as a landed-status record
**Base:** `origin/main` (`477f516`)

The combined draft described several independent subsystems from an older tree. Current status is tracked by the focused handoffs: boss frames landed and CI-validated in `2026-12-01-wrath-boss-frames.md`; instance lockout bookkeeping is already on `origin/main`; the server-first decoder is present, while the glyph-removal production path is not complete. This note remains historical source material.

## 1. Context & Disjoint Ownership
- Following an upstream reset to `origin/main` (`477f516`), all six previously implemented Wrath 3.3.5a (build 12340) subsystems were cleanly re-landed and a seventh subsystem (Boss Encounter Frames `boss1`..`boss4`, Instance Lock Warning Dialog & Boot Countdown, Server-First Achievement Broadcasts, and Glyph Removal) was implemented end-to-end across `benilla-protocol-wrath`, `benilla-ui`, and `benilla-app`.
- Strictly disjoint from `caludeJr`'s active crate-splitting queue (`addon_harness`, `ui_tooltip`, `sound`, `script_calls`, leaf `ui_*` panel extractions).

## 2. Subsystems & Changed Paths

### Standalone Protocol Modules (`crates/benilla-protocol-wrath/src/gameplay/`)
1. `arena_team.rs`: 15 Arena Team opcodes (`0x349`, `0x34B`–`0x357`, `0x35B`).
2. `guild_bank.rs`: 14 Guild Bank & Guild Event Log opcodes (`0x3E6`–`0x3EE`, `0x3FD`–`0x3FF`, `0x40A`–`0x40B`).
3. `world_pvp_barber.rs`: 15 World PvP Battlefield Manager (`0x4DE`–`0x4E8`), Barber Shop (`0x426`–`0x428`), and Gem Socketing (`0x347`) opcodes.
4. `threat.rs`: 4 Threat / Aggro opcodes (`0x482`–`0x485`).
5. `calendar.rs`: 20 Interactive Calendar (`Blizzard_Calendar`) opcodes (`0x42A`, `0x42D`–`0x435`, `0x437`, `0x43A`–`0x43C`, `0x440`–`0x448`, `0x4BA`).
6. `instance_encounter.rs`: 12 Boss Encounter Frame, Instance Lockout, Server-First Achievement & Glyph Removal opcodes (`0x13F`, `0x147`, `0x214`, `0x286`, `0x2CB`, `0x2FA`, `0x31E`–`0x320`, `0x32B`, `0x48A`, `0x498`).
7. `lfr_refund.rs`: 8 LFR / LFM Browser (`0x35E`–`0x360`), Hearth & Resurrect (`0x49C`), and Vendor Item Refund (`0x4B2`–`0x4B5`) opcodes.

### Standalone Script Modules (`crates/benilla-ui/src/script/`)
1. `wrath_arena_team.rs`: 16 `PVPFrame` / `ArenaTeamFrame` Lua natives.
2. `wrath_guild_bank.rs`: 27 `Blizzard_GuildBankUI` + Guild Event Log Lua natives.
3. `wrath_world_pvp_barber.rs`: 26 Wintergrasp Battlefield Manager, `Blizzard_BarbershopUI`, and `Blizzard_ItemSocketingUI` Lua natives.
4. `wrath_threat.rs`: `UnitThreatSituation`, `UnitDetailedThreatSituation`, and `GetThreatStatusColor`.
5. `wrath_calendar.rs`: 38 `Blizzard_Calendar` Lua natives.
6. `wrath_encounter.rs`: `GetInstanceLockTimeRemaining`, `GetInstanceLockTimeRemainingEncounter`, `RespondInstanceLock`, and `GetInstanceBootTimeRemaining` (`talent.rs` implements `RemoveGlyphFromSocket`).
7. `wrath_lfr_refund.rs`: 48 Lua natives covering:
   - LFR Browser (`SearchLFG*`, `RefreshLFGList`, `IsListedInLFR`, `GetLFGTypes`, `CanSendLFGQuery`)
   - LFD / LFR Queue Choice Tree, Random Dungeons, Backfill, & Role-Check Completion (`GetNumRandomDungeons`, `GetLFGRandomDungeonInfo`, `GetLFDChoiceOrder`, `GetLFRChoiceOrder`, `GetLFDChoiceInfo`, `GetLFRChoiceInfo`, `GetLFDChoiceCollapseState`, `GetLFRChoiceCollapseState`, `SetLFGHeaderCollapsed`, `GetLFDChoiceEnabledState`, `GetLFRChoiceEnabledState`, `SetLFGDungeonEnabled`, `GetLFDChoiceLockedState`, `GetLFRChoiceLockedState`, `GetLFDLockPlayerCount`, `CompleteLFGRoleCheck`, `CanPartyLFGBackfill`, `GetPartyLFGBackfillInfo`, `PartyLFGStartBackfill`)
   - Vendor Item Refund (`ContainerRefundItemPurchase`, `GetContainerItemPurchaseInfo`, `GetContainerItemPurchaseItem`, `GetContainerItemPurchaseCurrency`)
   - Wintergrasp Hearth & Resurrect (`CanHearthAndResurrectFromArea`, `HearthAndResurrectFromArea`)
   - Group Roles, Ready Check, XP Gain toggle & Random BG Bonuses (`UnitGroupRolesAssigned`, `GetReadyCheckStatus`, `GetReadyCheckTimeLeft`, `IsXPUserDisabled`, `GetRandomBGHonorCurrencyBonuses`)
   - PaperDoll Combat Stats & Player Facing (`GetExpertise`, `GetExpertisePercent`, `GetShieldBlock`, `GetDodgeBlockParryChanceFromDefense`, `GetAttackPowerForStat`, `GetPlayerFacing`, projected from `PLAYER_EXPERTISE` `1027`, `PLAYER_OFFHAND_EXPERTISE` `1028`, `PLAYER_SHIELD_BLOCK` `1039`, and `WrathEntity::position.o`).

### Standalone App Feeds (`crates/benilla-app/src/ui_script/`)
1. `wrath_arena_team_feed.rs`
2. `wrath_guild_bank_feed.rs`
3. `wrath_world_pvp_barber_feed.rs`
4. `wrath_threat_feed.rs`
5. `wrath_calendar_feed.rs`
6. `wrath_encounter_feed.rs`
7. `wrath_lfr_refund_feed.rs`

### Shared Wiring Files
- `crates/benilla-protocol-wrath/src/opcode.rs`
- `crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs` (LFG Role Check, Boot Vote, Player Lock Info, Teleport Denied)
- `crates/benilla-protocol-wrath/src/gameplay.rs`
- `crates/benilla-ui/src/script/model.rs`
- `crates/benilla-ui/src/script/mod.rs`
- `crates/benilla-ui/src/script/wrath_natives.rs`
- `crates/benilla-ui/src/script/talent.rs`
- `crates/benilla-app/src/net.rs` & `crates/benilla-app/src/net/io.rs`
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`
- `crates/benilla-app/src/ui_aura.rs` & `crates/benilla-app/src/ui_aura/units.rs` (`boss1`..`boss4` unit resolution)
- `crates/benilla-app/src/wrath.rs`

## 3. Historical evidence

The original draft was source-observed only and was never a valid landing record. Use the focused handoffs and current `origin/main` for implementation status.
