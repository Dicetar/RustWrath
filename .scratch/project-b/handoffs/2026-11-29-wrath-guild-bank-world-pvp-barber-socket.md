# Handoff — Wrath 3.3.5a Overnight Reconciliation, Guild Bank + Event Log, World PvP / Battlefield Manager, Barber Shop, and Gem Socketing (2026-11-29)

**Status:** SUPERSEDED DRAFT — code reverted from main in `685403608`; draft only.

**Evidence level:** **SOURCE-OBSERVED ONLY** — static source audit completed in a container without `cargo`, `rustc`, or `.git`. Not compiled, not test-executed, not receiver-verified, and not live-client verified.

## Scope & Conflict Avoidance

All changes stay strictly disjoint from `caludeJr`'s crate-splitting targets in `docs/architecture/crate-splitting-hotpatch-plan.md` (`addon_harness`, `ui_tooltip`, `sound`, `script_calls`, leaf `ui_*` panel extractions).

## 1. Overnight Merge / Drift Reconciliation

Upstream landed its own canonical Achievements stack (`benilla-formats/src/achievements.rs`, `benilla-protocol-wrath/src/gameplay/achievements.rs`, `benilla-ui/src/script/achievements.rs`, `benilla-app/src/achievements.rs`) and Arena Season world-state getters. Reconciled all collisions:

- Removed duplicate achievement opcode constants in `crates/benilla-protocol-wrath/src/opcode.rs`.
- Deleted shadowed duplicate files `crates/benilla-ui/src/script/wrath_achievements.rs` and `crates/benilla-app/src/ui_script/wrath_achievement_feed.rs`, and removed all duplicate `WrathAchievement*` / `AllAchievementData` wiring from `benilla-ui` and `benilla-app` so upstream's canonical stack is the sole owner.
- Restored Slice 3 & 4 Extended LFD (`SMSG_LFG_PARTY_INFO`, `SMSG_LFG_ROLE_CHECK_UPDATE`, `SMSG_LFG_BOOT_PROPOSAL_UPDATE`, `SMSG_LFG_PLAYER_INFO`, `SMSG_LFG_TELEPORT_DENIED`) and Arena Teams (`gameplay/arena_team.rs`, `SMSG_ARENA_TEAM_*`) protocol dispatch in `crates/benilla-protocol-wrath/src/gameplay.rs` and UI VM wiring in `crates/benilla-ui/src/script/{wrath_natives.rs, mod.rs}`.
- Moved `wrath_arena_team::install`, `wrath_guild_bank::install`, and `wrath_world_pvp_barber::install` into `crates/benilla-ui/src/script/mod.rs::install_in_game`'s `UiTarget::Wrath335` block (after `worldmap::install`) so live `GetWintergraspWaitTime` supersedes the `worldmap.rs` nil fallback and Glue VM stays clean.

## 2. Slice 5 — Guild Bank (`Blizzard_GuildBankUI`) + Guild Event Log

### Protocol (`benilla-protocol-wrath`)
- `crates/benilla-protocol-wrath/src/opcode.rs`: Added all 14 opcodes (`CMSG_GUILD_BANKER_ACTIVATE = 0x3E6`, `CMSG_GUILD_BANK_QUERY_TAB = 0x3E7`, `SMSG_GUILD_BANK_LIST = 0x3E8`, `CMSG_GUILD_BANK_SWAP_ITEMS = 0x3E9`, `CMSG_GUILD_BANK_BUY_TAB = 0x3EA`, `CMSG_GUILD_BANK_UPDATE_TAB = 0x3EB`, `CMSG_GUILD_BANK_DEPOSIT_MONEY = 0x3EC`, `CMSG_GUILD_BANK_WITHDRAW_MONEY = 0x3ED`, `MSG_GUILD_BANK_LOG_QUERY_{CLIENT,SERVER} = 0x3EE`, `MSG_GUILD_PERMISSIONS_{CLIENT,SERVER} = 0x3FD`, `MSG_GUILD_BANK_MONEY_WITHDRAWN_{CLIENT,SERVER} = 0x3FE`, `MSG_GUILD_EVENT_LOG_QUERY_{CLIENT,SERVER} = 0x3FF`, `MSG_QUERY_GUILD_BANK_TEXT_{CLIENT,SERVER} = 0x40A`, `CMSG_SET_GUILD_BANK_TEXT = 0x40B`).
- `crates/benilla-protocol-wrath/src/gameplay/guild_bank.rs` (NEW): Bounded decoders (`read_bank_list`, `read_bank_log`, `read_permissions`, `read_money_withdrawn`, `read_event_log`, `read_bank_text`), all 14 client encoders, and unit tests.
- `crates/benilla-protocol-wrath/src/gameplay.rs`: Added `Reader::finish(&self) -> Result<()>`, `pub mod guild_bank;`, `DecoderFamily::WrathSystems` classification, `ServerEvent` variants, and `decode_server_event` dispatch.

### UI VM (`benilla-ui`)
- `crates/benilla-ui/src/script/wrath_guild_bank.rs` (NEW): `WrathGuildBankUiState`, `split_elapsed_ymd_hours`, 30+ `Blizzard_GuildBankUI` & Guild Event Log natives (`GetNumGuildBankTabs`, `GetGuildBankTabInfo`, `GetGuildBankTabCost`, `GetGuildBankItemInfo`, `GetGuildBankItemLink`, `GetGuildBankMoney`, `GetGuildBankWithdrawMoney`, `GetGuildBankWithdrawLimit`, `GetCurrentGuildBankTab`, `SetCurrentGuildBankTab`, `QueryGuildBankTab`, `BuyGuildBankTab`, `SetGuildBankTabInfo`, `DepositGuildBankMoney`, `WithdrawGuildBankMoney`, `PickupGuildBankItem`, `SplitGuildBankItem`, `AutoStoreGuildBankItem`, `CloseGuildBankFrame`, `QueryGuildBankLog`, `GetNumGuildBankTransactions`, `GetGuildBankTransaction`, `GetNumGuildBankMoneyTransactions`, `GetGuildBankMoneyTransaction`, `QueryGuildBankText`, `GetGuildBankText`, `SetGuildBankText`, `CanEditGuildBankTabInfo`, `CanWithdrawGuildBankMoney`, `GetGuildBankTabPermissions`, `QueryGuildEventLog`, `GetNumGuildEvents`, `GetGuildEventInfo`), `UiScript::set_wrath_guild_bank_state`, and unit tests.
- `crates/benilla-ui/src/script/{model.rs, mod.rs, wrath_natives.rs}`: Added `WrathScopedCommand::GuildBank*` + `QueryGuildEventLog`, `Model.wrath_guild_bank`, re-exports, in-game installation, and scope resets.

### App State & Feeds (`benilla-app`)
- `crates/benilla-app/src/{net.rs, net/io.rs, wrath.rs}`: Added `ClientCommand::GuildBank*` + `QueryGuildEventLog`, `WrathGuildBankState`, `WrathFeedEvent`, inbound recv routing, `apply_wrath_feed`, scope resets, and `wrath_tap_commands` encoders.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: Single-owner scoped command drain forwards all new `WrathScopedCommand::GuildBank*` / `QueryGuildEventLog` commands.
- `crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs` (NEW): Read-only projector firing `GUILDBANKFRAME_OPENED`/`CLOSED`, `GUILDBANK_UPDATE_TABS`, `GUILDBANKBAGSLOTS_CHANGED`, `GUILDBANK_UPDATE_MONEY`/`WITHDRAWMONEY`, `GUILDBANKLOG_UPDATE`, `GUILDBANK_UPDATE_TEXT`, `GUILD_EVENT_LOG_UPDATE` + Bevy `run_system_once` test.

## 3. Slice 6 — World PvP / Battlefield Manager (Wintergrasp), Barber Shop & Gem Socketing

### Protocol (`benilla-protocol-wrath`)
- `crates/benilla-protocol-wrath/src/opcode.rs`: Added all 15 opcodes (`CMSG_SOCKET_GEMS = 0x347`, `CMSG_ALTER_APPEARANCE = 0x426`, `SMSG_ENABLE_BARBER_SHOP = 0x427`, `SMSG_BARBER_SHOP_RESULT = 0x428`, `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE = 0x4DE`, `CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE = 0x4DF`, `SMSG_BATTLEFIELD_MGR_ENTERED = 0x4E0`, `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE = 0x4E1`, `CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE = 0x4E2`, `CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST = 0x4E3`, `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE = 0x4E4`, `SMSG_BATTLEFIELD_MGR_EJECT_PENDING = 0x4E5`, `SMSG_BATTLEFIELD_MGR_EJECTED = 0x4E6`, `CMSG_BATTLEFIELD_MGR_EXIT_REQUEST = 0x4E7`, `SMSG_BATTLEFIELD_MGR_STATE_CHANGE = 0x4E8`).
- `crates/benilla-protocol-wrath/src/gameplay/world_pvp_barber.rs` (NEW): All 9 server decoders, all 6 client encoders, and unit tests.
- `crates/benilla-protocol-wrath/src/gameplay.rs`: Added `pub mod world_pvp_barber;`, `DecoderFamily::WrathSystems` entries, `ServerEvent` variants, and `decode_server_event` dispatch.

### UI VM (`benilla-ui`)
- `crates/benilla-ui/src/script/wrath_world_pvp_barber.rs` (NEW): `WrathBattlefieldMgrUiState`, `WrathBarberShopUiState`, `WrathSocketSlotView`, `WrathSocketUiState`, 6 Battlefield Manager natives (also projecting `wrath_world_pvp_queues[0]` for `GetWorldPVPQueueStatus(1)`), 9 Barber Shop natives, 11 Gem Socketing natives, `UiScript` setters, and unit tests.
- `crates/benilla-ui/src/script/{model.rs, mod.rs, wrath_natives.rs}`: Added all 6 `WrathScopedCommand` variants, `Model` fields, re-exports, in-game installation, and scope resets.

### App State & Feeds (`benilla-app`)
- `crates/benilla-app/src/{net.rs, net/io.rs, wrath.rs}`: Added `ClientCommand::BattlefieldMgr*`/`AlterAppearance`/`SocketGems`, `WrathBattlefieldMgrState` + `WrathBarberShopState` + `WrathBattlefieldMgrEventKind`, `WrathFeedEvent`, inbound recv routing, `apply_wrath_feed`, scope resets, and `wrath_tap_commands` encoders.
- `crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs`: Single-owner drain forwards all 6 commands.
- `crates/benilla-app/src/ui_script/wrath_world_pvp_barber_feed.rs` (NEW): Read-only projector firing `BATTLEFIELD_MGR_*` and `BARBER_SHOP_*` events + Bevy `run_system_once` test.

## 4. Static Audit Fixes Applied Before Handoff

1. Removed erroneous `.into_owned()` after `mlua::String::to_string_lossy()` in `crates/benilla-ui/src/script/wrath_guild_bank.rs` (`benilla-mlua` returns `String`, not `Cow<str>`).
2. Fixed `Ask` import path in `crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs` (`crate::query_cache::Ask`, not `crate::names::Ask`).
3. Replaced `ScriptValue::Num` with `ScriptValue::Int(i64::from(...))` in `crates/benilla-app/src/ui_script/wrath_world_pvp_barber_feed.rs`.
4. Moved `wrath_arena_team::install`, `wrath_guild_bank::install`, and `wrath_world_pvp_barber::install` into `script/mod.rs::install_in_game` after `worldmap::install` so `GetWintergraspWaitTime` is not overwritten by the nil stub and Glue VM is untouched.

## 5. Workstation Verification Commands

Run on the Windows workstation (with `sccache` configured per `AGENTS.md`):

```powershell
cargo test -p benilla-protocol-wrath guild_bank world_pvp_barber arena_team opcode
cargo test -p benilla-ui wrath_guild_bank wrath_world_pvp_barber wrath_arena_team wrath_natives
cargo test -p benilla-app wrath_guild_bank_feed wrath_world_pvp_barber_feed wrath_arena_team_feed
```
