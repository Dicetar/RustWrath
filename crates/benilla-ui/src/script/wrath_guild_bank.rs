//! Build 12340 GuildBankFrame_Scripts and GuildInfo_Scripts.
use mlua::{IntoLuaMulti, Lua, MultiValue, Value};

use super::{
    binding_abi::{self, flag},
    cursor::{self, CursorItem, CursorMerchantItem, CursorPayload, VaultHold},
    host,
    tick::verb,
    Model, UiScript, WrathScopedCommand,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BankAction {
    Activate(u64),
    Permissions,
    WithdrawMoney,
    Query {
        banker: u64,
        tab: u8,
    },
    /// `QueryGuildBankLog`: `MSG_GUILD_BANK_LOG_QUERY` with the 0-based tab; 6 is the money log.
    QueryLog {
        tab: u8,
    },
    /// `QueryGuildBankText`: `MSG_QUERY_GUILD_BANK_TEXT` with the 0-based tab.
    QueryText {
        tab: u8,
    },
    /// A clean tab's `QueryGuildBankText`: the reference signals `GUILDBANK_UPDATE_TEXT` without
    /// a round trip, so this action becomes an event in the feed and sends nothing.
    SignalText {
        tab: u8,
    },
    /// `SetGuildBankText`: `CMSG_SET_GUILD_BANK_TEXT` with the 0-based tab and the tab's text.
    SetText {
        tab: u8,
        text: String,
    },
    Close(u64),
    /// `QueryGuildEventLog` (`GuildInfo_Scripts.cpp:336`): `MSG_GUILD_EVENT_LOG_QUERY` with no
    /// body, from the guild frame; it needs a guild, not an open vault.
    QueryEventLog,
}

/// One `MSG_GUILD_EVENT_LOG_QUERY` row as `CGGuildInfo::m_eventLog` keeps it
/// (`GuildInfo.h:41`): no second player is 0, and a row with no rank word is rank 0.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GuildEventRow {
    /// `GuildEventLogTypes` (AzerothCore `Guild.h:208-216`).
    pub kind: u8,
    pub player: u64,
    pub other: u64,
    pub rank: u8,
    /// Seconds before the reply.
    pub seconds_ago: u32,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct BankPermissions {
    pub rank: u32,
    pub rights: i32,
    pub money_limit: i32,
    /// View, deposit and edit bits, followed by the daily stack limit.
    pub tabs: [(i32, i32); 6],
}

/// One `MSG_GUILD_BANK_LOG_QUERY` row as the frame reads it: `kind` selects whether the
/// detail words are an item (and, for a move, the other tab) or copper.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BankLogEntry {
    /// `GuildBankEventLogTypes` (`Guild.h:195-206`).
    pub kind: u8,
    /// The acting player's guid.
    pub player: u64,
    pub item_id: u32,
    pub count: u32,
    /// The other tab of a move, 0-based.
    pub other_tab: u8,
    /// Copper of a money row.
    pub money: u32,
    /// Seconds before the reply.
    pub seconds_ago: u32,
}

#[derive(Clone, Default, PartialEq, Eq, Debug)]
pub struct BankSnapshot {
    pub banker: Option<u64>,
    pub tabs: Vec<(String, String)>,
    pub permissions: Option<BankPermissions>,
    pub money: u64,
    pub withdraw_money: i32,
    pub remaining: i32,
    /// `m_log[tab]`, the last reply per tab; index 6 is the money log.
    pub logs: [Vec<BankLogEntry>; 7],
    /// `m_guildBankTabInfo[tab].m_text`, as last answered.
    pub texts: [String; 6],
}

pub struct BankItemReading {
    pub icon: Option<String>,
    pub count: i32,
    pub link: String,
}

/// One rank's bank rights as the roster carries them (12340 `GuildRankInfo`): what the guild
/// control window reads, edits and saves.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RankBankRights {
    /// Copper a day; -1 is the leader's, without limit.
    pub money: i32,
    /// Per tab, the view (1), deposit (2) and edit-text (4) bits.
    pub rights: [u32; 6],
    /// Per tab, the stacks a day; -1 is without limit.
    pub stacks: [i32; 6],
}

/// `CGGuildInfo::m_rankInfo`'s bank half, and the four rank flags past the donor's thirteen as
/// `GuildControlSetRankFlag` staged them. App data of its own, beside the model, so a live patch
/// adds it at the next `/reload`.
#[derive(Default)]
struct RankStore {
    /// The roster's count the rows came with, 0 before the first.
    revision: u64,
    ranks: Vec<RankBankRights>,
    staged: [Option<bool>; 4],
}

/// The rank flags 14 to 17 of 12340's `s_guildRankFlags`: the leader's standing, bank repair,
/// withdrawing gold and guild events. The stock window shows the last three.
pub(super) const WRATH_RANK_BITS: [u32; 4] = [0x2_0000, 0x4_0000, 0x8_0000, 0x10_0000];

/// The selected rank's row, 0-based, when the roster has named it.
fn selected_rank(lua: &Lua) -> Option<usize> {
    let model = lua.app_data_ref::<Model>().expect("model");
    (model.guild_cells.rank_control.rank as usize).checked_sub(1)
}

/// The selected rank's bank rights, `None` with no rank selected or before its roster.
pub(super) fn selected_rights(lua: &Lua) -> Option<RankBankRights> {
    let rank = selected_rank(lua)?;
    lua.app_data_ref::<RankStore>()?.ranks.get(rank).copied()
}

/// Write the selected rank's record, as the setters do: the window's save sends it, and the next
/// roster overwrites it.
fn edit_rights(lua: &Lua, edit: impl FnOnce(&mut RankBankRights)) {
    let Some(rank) = selected_rank(lua) else {
        return;
    };
    if let Some(mut store) = lua.app_data_mut::<RankStore>() {
        if let Some(row) = store.ranks.get_mut(rank) {
            edit(row);
        }
    }
}

/// The staged value of flag `14 + index`; `None` while untouched since the rank was loaded.
pub(super) fn staged_flag(lua: &Lua, index: usize) -> Option<bool> {
    lua.app_data_ref::<RankStore>()?
        .staged
        .get(index)
        .copied()?
}

/// Stage flag `14 + index`.
pub(super) fn stage_flag(lua: &Lua, index: usize, on: bool) {
    if let Some(mut store) = lua.app_data_mut::<RankStore>() {
        if let Some(slot) = store.staged.get_mut(index) {
            *slot = Some(on);
        }
    }
}

/// Loading a rank drops what was staged for the last one.
pub(super) fn unstage_flags(lua: &Lua) {
    if let Some(mut store) = lua.app_data_mut::<RankStore>() {
        store.staged = [None; 4];
    }
}

impl UiScript {
    /// The roster the rank rights held here came with; 0 for none.
    pub fn rank_bank_revision(&self) -> u64 {
        self.lua
            .app_data_ref::<RankStore>()
            .map_or(0, |store| store.revision)
    }

    /// Seat a roster's rank rights, over whatever the window had written.
    pub fn set_rank_bank_rights(&mut self, revision: u64, ranks: Vec<RankBankRights>) {
        if let Some(mut store) = self.lua.app_data_mut::<RankStore>() {
            store.revision = revision;
            store.ranks = ranks;
        }
    }

    pub fn set_guild_bank(&mut self, snapshot: BankSnapshot) {
        let mut m = self.model_mut();
        let now = m.now;
        let opened = m.guild_bank.banker.is_none() && snapshot.banker.is_some();
        if m.guild_bank.banker != snapshot.banker {
            m.guild_bank_tab = 0;
        }
        if opened {
            // `CGGuildBankInfo` marks every tab's text dirty when the vault opens, and
            // `QueryGuildBankText` clears one when it asks.
            m.guild_bank_text_dirty = [true; 6];
        }
        let changed_logs: [bool; 7] =
            std::array::from_fn(|tab| m.guild_bank.logs[tab] != snapshot.logs[tab]);
        for (tab, changed) in changed_logs.into_iter().enumerate() {
            if changed {
                m.guild_bank_log_at[tab] = now;
            }
        }
        m.guild_bank = snapshot;
    }

    /// Seat the last event-log reply. `Packet_MSG_GUILD_EVENT_LOG_QUERY` (`GuildInfo.cpp:126`)
    /// keeps at most 100 rows and stamps each with its receipt, so the age keeps counting.
    pub fn set_guild_event_log(&mut self, rows: &[GuildEventRow]) {
        let mut m = self.model_mut();
        m.guild_event_log = rows.iter().take(100).copied().collect();
        m.guild_event_log_at = m.now;
    }
}

fn index(value: i32, limit: u8) -> Option<u8> {
    (1..=i32::from(limit))
        .contains(&value)
        .then(|| (value - 1) as u8)
}

fn row(bank: &BankSnapshot, tab: i32) -> (i32, i32) {
    bank.permissions
        .and_then(|p| Some(p.tabs[usize::from(index(tab, 6)?)]))
        .unwrap_or_default()
}

fn log_entry(bank: &BankSnapshot, tab: i32, row: i32) -> Option<(usize, &BankLogEntry)> {
    let tab = usize::from(index(tab, 7)?);
    let row = usize::from(index(row, 25)?);
    bank.logs.get(tab)?.get(row).map(|entry| (tab, entry))
}

/// The reference's coarse age split (`GuildBankFrame_Scripts.cpp:776-786`): 8760-hour years,
/// 720-hour months, then days and hours, from the receipt's seconds-ago plus the time the frame
/// has kept them.
fn age_parts(seconds_ago: u32, since_receipt: f64) -> (i64, i64, i64, i64) {
    let age = i64::from(seconds_ago) + since_receipt.max(0.0) as i64;
    let years = age / 3600 / 8760;
    let hours = age / 3600 % 8760;
    let months = hours / 720;
    let hours = hours % 720;
    let days = hours / 24;
    (years, months, days, hours % 24)
}

fn item(lua: &Lua, tab: i32, slot: i32) -> Option<BankItemReading> {
    let tab = index(tab, 6)?;
    let slot = index(slot, 98)?;
    host::with_host(lua, |h| h.guild_bank_item(tab, slot)).flatten()
}

fn send(lua: &Lua, action: impl FnOnce(u64) -> BankAction) {
    let mut m = lua.app_data_mut::<Model>().expect("model");
    if let (Some(scope), Some(banker)) = (m.wrath_scope, m.guild_bank.banker) {
        m.wrath_scoped_commands
            .push_back(WrathScopedCommand::GuildBank {
                scope,
                action: action(banker),
            });
    }
}

pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.set_app_data(RankStore::default());
    let g = lua.globals();
    g.set(
        "GetNumGuildBankTabs",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_bank
                .tabs
                .len())
        })?,
    )?;
    g.set(
        "GetCurrentGuildBankTab",
        lua.create_function(|lua, ()| {
            Ok(lua.app_data_ref::<Model>().expect("model").guild_bank_tab + 1)
        })?,
    )?;
    g.set(
        "SetCurrentGuildBankTab",
        lua.create_function(|lua, tab: i32| {
            if let Some(tab) = index(tab, 6) {
                lua.app_data_mut::<Model>().expect("model").guild_bank_tab = tab.into();
            }
            Ok(())
        })?,
    )?;
    g.set(
        "GetGuildBankMoney",
        lua.create_function(|lua, ()| {
            Ok(lua.app_data_ref::<Model>().expect("model").guild_bank.money)
        })?,
    )?;
    g.set(
        "GetGuildBankWithdrawMoney",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_bank
                .withdraw_money)
        })?,
    )?;
    g.set(
        "GetGuildBankTabInfo",
        lua.create_function(|lua, tab: i32| {
            let m = lua.app_data_ref::<Model>().expect("model");
            if m.unit_guids.player == 0 {
                return Ok(MultiValue::new());
            }
            let bank = &m.guild_bank;
            let Some((name, icon)) = index(tab, 6).and_then(|i| bank.tabs.get(usize::from(i)))
            else {
                return (Value::Nil, Value::Nil, Value::Nil, Value::Nil, 0, 0).into_lua_multi(lua);
            };
            let name = if name.is_empty() {
                lua.globals()
                    .get::<Option<String>>("GUILDBANK_TAB_NUMBER")?
                    .unwrap_or_else(|| "Tab %d".into())
                    .replace("%d", &tab.to_string())
            } else {
                name.clone()
            };
            let icon = if icon.is_empty() {
                "INV_Misc_QuestionMark"
            } else {
                icon.as_str()
            };
            let (rights, stacks) = row(bank, tab);
            (
                name,
                format!("Interface\\Icons\\{icon}"),
                flag(rights & 1 != 0),
                flag(rights & 2 != 0),
                stacks,
                bank.remaining,
            )
                .into_lua_multi(lua)
        })?,
    )?;
    g.set(
        "GetGuildBankTabPermissions",
        lua.create_function(|lua, tab: Value| {
            let tab = binding_abi::number_arg(lua, tab, "Usage: GetGuildBankTabPermissions(tab)")?;
            let (rights, stacks) = match (selected_rights(lua), index(tab, 6)) {
                (Some(rank), Some(tab)) => {
                    let tab = usize::from(tab);
                    (rank.rights[tab] as i32, rank.stacks[tab])
                }
                // Before the roster, the player's own rank is known from its permissions.
                _ => {
                    let m = lua.app_data_ref::<Model>().expect("model");
                    let selected = m.guild_cells.rank_control.rank.checked_sub(1);
                    match m.guild_bank.permissions {
                        Some(own) if Some(own.rank) == selected => row(&m.guild_bank, tab),
                        _ => (0, 0),
                    }
                }
            };
            Ok((
                flag(rights & 1 != 0),
                flag(rights & 2 != 0),
                flag(rights & 4 != 0),
                stacks,
            ))
        })?,
    )?;
    g.set(
        "CanEditGuildTabInfo",
        lua.create_function(|lua, tab: i32| {
            Ok(flag(
                row(&lua.app_data_ref::<Model>().expect("model").guild_bank, tab).0 & 4 != 0,
            ))
        })?,
    )?;
    g.set(
        "CanWithdrawGuildBankMoney",
        lua.create_function(|lua, ()| {
            Ok(flag(
                lua.app_data_ref::<Model>()
                    .expect("model")
                    .guild_bank
                    .permissions
                    .is_some_and(|p| p.rights & 0x80000 != 0 && p.money_limit != 0),
            ))
        })?,
    )?;
    g.set(
        "GetGuildBankTabCost",
        lua.create_function(|lua, ()| {
            let m = lua.app_data_ref::<Model>().expect("model");
            if m.unit_guids.player == 0 {
                return Ok(MultiValue::new());
            }
            [
                1_000_000, 2_500_000, 5_000_000, 10_000_000, 25_000_000, 50_000_000,
            ]
            .get(m.guild_bank.tabs.len())
            .copied()
            .into_lua_multi(lua)
        })?,
    )?;
    g.set(
        "GetGuildTabardFileNames",
        lua.create_function(|lua, ()| {
            let m = lua.app_data_ref::<Model>().expect("model");
            if m.unit_guids.player == 0 {
                return Ok(MultiValue::new());
            }
            let Some([emblem, color, border, trim, bg]) = m
                .tabard_host
                .guild_record
                .filter(|r| r[0] != -1 && r[2] != -1 && r[4] != -1)
            else {
                return (
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                )
                    .into_lua_multi(lua);
            };
            let mut files = MultiValue::new();
            for layer in [
                format!("Background_{bg:02}"),
                format!("Emblem_{emblem:02}_{color:02}"),
                format!("Border_{border:02}_{trim:02}"),
            ] {
                for half in ["TU", "TL"] {
                    files.push_back(Value::String(
                        lua.create_string(format!("Textures\\GuildEmblems\\{layer}_{half}_U"))?,
                    ));
                }
            }
            Ok(files)
        })?,
    )?;
    g.set(
        "GetGuildBankItemInfo",
        lua.create_function(|lua, (tab, slot): (i32, i32)| {
            let reading = item(lua, tab, slot);
            let count = reading
                .as_ref()
                .filter(|r| r.icon.is_some())
                .map_or(0, |r| r.count);
            // The seat's lock is the cursor's hold on it.
            let held = match held_item(lua) {
                Some(held) => Some((held.tab, held.slot)) == index(tab, 6).zip(index(slot, 98)),
                None => false,
            };
            Ok((reading.and_then(|r| r.icon), count, flag(held)))
        })?,
    )?;
    g.set(
        "GetGuildBankItemLink",
        lua.create_function(|lua, (tab, slot): (i32, i32)| match item(lua, tab, slot) {
            Some(r) => r.link.into_lua_multi(lua),
            None => Ok(MultiValue::new()),
        })?,
    )?;
    g.set(
        "QueryGuildBankTab",
        lua.create_function(|lua, tab: i32| {
            if let Some(tab) = index(tab, 6) {
                send(lua, |banker| BankAction::Query { banker, tab });
            }
            Ok(())
        })?,
    )?;
    g.set(
        "GetNumGuildBankTransactions",
        lua.create_function(|lua, tab: i32| {
            let m = lua.app_data_ref::<Model>().expect("model");
            let count = index(tab, 7)
                .and_then(|tab| m.guild_bank.logs.get(usize::from(tab)))
                .map_or(0, Vec::len);
            Ok(count as i64)
        })?,
    )?;
    // `GetNumGuildBankMoneyTransactions()` (`GuildBankFrame_Scripts.cpp:59`): the money log's
    // rows, tab 6.
    g.set(
        "GetNumGuildBankMoneyTransactions",
        lua.create_function(|lua, ()| {
            Ok(lua.app_data_ref::<Model>().expect("model").guild_bank.logs[6].len() as i64)
        })?,
    )?;
    // `QueryGuildBankLog(tab)` (`GuildBankFrame_Scripts.cpp:701`): the frame asks for the
    // current tab's rows; tab 7 is the money log.
    g.set(
        "QueryGuildBankLog",
        lua.create_function(|lua, tab: i32| {
            if let Some(tab) = index(tab, 7) {
                send(lua, |_| BankAction::QueryLog { tab });
            }
            Ok(())
        })?,
    )?;
    // `GetGuildBankTransaction(tab, index)` (`GuildBankFrame_Scripts.cpp:713`): ten values, in
    // the reference's order, with its coarse age split. No active player answers nothing.
    g.set(
        "GetGuildBankTransaction",
        lua.create_function(|lua, (tab, row): (i32, i32)| {
            let (kind, player, item_id, count, other_tab, seconds_ago, target, since, tab1) = {
                let m = lua.app_data_ref::<Model>().expect("model");
                if m.unit_guids.player == 0 {
                    return Ok(MultiValue::new());
                }
                let Some((tab, entry)) = log_entry(&m.guild_bank, tab, row) else {
                    return Ok(MultiValue::new());
                };
                (
                    entry.kind,
                    entry.player,
                    entry.item_id,
                    entry.count,
                    entry.other_tab,
                    entry.seconds_ago,
                    m.target,
                    (m.now - m.guild_bank_log_at[tab]).max(0.0),
                    tab as i64 + 1,
                )
            };
            let (name, item) = host::with_host(lua, |h| {
                (
                    h.guild_bank_log_name(player),
                    h.guild_bank_log_item(item_id),
                )
            })
            .unwrap_or_default();
            let link = item.map_or_else(String::new, |(name, quality)| {
                super::item_stats::item_link_for_target(target, item_id, &name, quality)
            });
            let kind_label = match kind {
                1 => "deposit",
                2 => "withdraw",
                3 | 7 => "move",
                _ => "unknown",
            };
            let (years, months, days, hours) = age_parts(seconds_ago, since);
            let (from, to) = match kind {
                3 => (Some(tab1), Some(i64::from(other_tab) + 1)),
                7 => (Some(i64::from(other_tab) + 1), Some(tab1)),
                _ => (None, None),
            };
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(kind_label)?));
            out.push_back(match name {
                Some(name) => Value::String(lua.create_string(name)?),
                None => Value::Nil,
            });
            out.push_back(Value::String(lua.create_string(link)?));
            out.push_back(Value::Integer(i64::from(count)));
            out.push_back(from.map_or(Value::Nil, Value::Integer));
            out.push_back(to.map_or(Value::Nil, Value::Integer));
            out.push_back(Value::Integer(years));
            out.push_back(Value::Integer(months));
            out.push_back(Value::Integer(days));
            out.push_back(Value::Integer(hours));
            Ok(out)
        })?,
    )?;
    // `QueryGuildBankText(tab)` (`GuildBankFrame_Scripts.cpp:791`): a dirty tab asks and clears
    // the flag; a clean one signals the cached text with no round trip.
    g.set(
        "QueryGuildBankText",
        lua.create_function(|lua, tab: i32| {
            let Some(tab) = index(tab, 6) else {
                return Ok(());
            };
            let dirty = lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_bank_text_dirty[usize::from(tab)];
            if dirty {
                send(lua, |_| BankAction::QueryText { tab });
                lua.app_data_mut::<Model>()
                    .expect("model")
                    .guild_bank_text_dirty[usize::from(tab)] = false;
            } else {
                send(lua, |_| BankAction::SignalText { tab });
            }
            Ok(())
        })?,
    )?;
    // `GetGuildBankText(tab)` (`GuildBankFrame_Scripts.cpp:166`): a purchased tab answers its
    // last text, empty before the first reply; any other tab is nil.
    g.set(
        "GetGuildBankText",
        lua.create_function(|lua, tab: i32| {
            let m = lua.app_data_ref::<Model>().expect("model");
            let Some(tab) = index(tab, 6) else {
                return Ok(Value::Nil);
            };
            if usize::from(tab) >= m.guild_bank.tabs.len() {
                return Ok(Value::Nil);
            }
            Ok(Value::String(lua.create_string(
                m.guild_bank.texts[usize::from(tab)].as_str(),
            )?))
        })?,
    )?;
    // `SetGuildBankText(tab, text)` (`GuildBankFrame_Scripts.cpp:803`): the server broadcasts
    // the stored text back, so the local copy waits for that reply.
    g.set(
        "SetGuildBankText",
        lua.create_function(|lua, (tab, text): (i32, String)| {
            let Some(tab) = index(tab, 6) else {
                return Ok(());
            };
            let allowed = {
                let m = lua.app_data_ref::<Model>().expect("model");
                m.guild_bank.banker.is_some() && usize::from(tab) < m.guild_bank.tabs.len()
            };
            if !allowed {
                return Ok(());
            }
            let text: String = text.chars().take(2048).collect();
            send(lua, move |_| BankAction::SetText { tab, text });
            Ok(())
        })?,
    )?;
    // `GetGuildBankMoneyTransaction(index)` (`GuildBankFrame_Scripts.cpp:220`): type, actor,
    // copper and the coarse age, seven values.
    g.set(
        "GetGuildBankMoneyTransaction",
        lua.create_function(|lua, row: i32| {
            let (kind, player, money, seconds_ago, since) = {
                let m = lua.app_data_ref::<Model>().expect("model");
                let Some((tab, entry)) = log_entry(&m.guild_bank, 7, row) else {
                    return Ok(MultiValue::new());
                };
                (
                    entry.kind,
                    entry.player,
                    entry.money,
                    entry.seconds_ago,
                    (m.now - m.guild_bank_log_at[tab]).max(0.0),
                )
            };
            let name = host::with_host(lua, |h| h.guild_bank_log_name(player)).flatten();
            let kind = match kind {
                4 => "deposit",
                5 => "withdraw",
                8 => "withdrawForTab",
                9 => "buyTab",
                _ => "repair",
            };
            let (years, months, days, hours) = age_parts(seconds_ago, since);
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(kind)?));
            out.push_back(match name {
                Some(name) => Value::String(lua.create_string(name)?),
                None => Value::Nil,
            });
            out.push_back(Value::Integer(i64::from(money)));
            out.push_back(Value::Integer(years));
            out.push_back(Value::Integer(months));
            out.push_back(Value::Integer(days));
            out.push_back(Value::Integer(hours));
            Ok(out)
        })?,
    )?;
    // `QueryGuildEventLog()` (`GuildInfo_Scripts.cpp:336`): an active player in a guild asks;
    // AzerothCore answers only a guild member (`HandleGuildEventLogQueryOpcode`).
    g.set(
        "QueryGuildEventLog",
        lua.create_function(|lua, ()| {
            let mut m = lua.app_data_mut::<Model>().expect("model");
            if m.unit_guids.player == 0 || !m.guild.in_guild {
                return Ok(());
            }
            if let Some(scope) = m.wrath_scope {
                m.wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBank {
                        scope,
                        action: BankAction::QueryEventLog,
                    });
            }
            Ok(())
        })?,
    )?;
    // `GetNumGuildEvents()` (`GuildInfo_Scripts.cpp:59`): the last reply's row count.
    g.set(
        "GetNumGuildEvents",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_event_log
                .len() as i64)
        })?,
    )?;
    // `GetGuildEventInfo(index)` (`GuildInfo_Scripts.cpp:885`): type, both players' cached
    // names, the row's rank name and the coarse age, eight values; an index outside the rows
    // answers four nils and four zeros.
    g.set(
        "GetGuildEventInfo",
        lua.create_function(|lua, index: Value| {
            let index = binding_abi::number_arg(lua, index, "Usage: GetGuildEventInfo(index)")?;
            let (row, since, rank) = {
                let m = lua.app_data_ref::<Model>().expect("model");
                let row = usize::try_from(index)
                    .ok()
                    .and_then(|i| i.checked_sub(1))
                    .and_then(|i| m.guild_event_log.get(i))
                    .copied();
                let Some(row) = row else {
                    return (Value::Nil, Value::Nil, Value::Nil, Value::Nil, 0, 0, 0, 0)
                        .into_lua_multi(lua);
                };
                // The guild record's rank names, read for every row: a row without a rank word
                // reads rank 0's name, as the reference does.
                let rank = if m.unit_guids.player != 0 {
                    m.guild
                        .ranks
                        .get(usize::from(row.rank))
                        .map(|r| r.name.clone())
                        // An unnamed rank is a guild record not yet answered: nil.
                        .filter(|name| !name.is_empty())
                } else {
                    None
                };
                (row, (m.now - m.guild_event_log_at).max(0.0), rank)
            };
            let (first, second) = host::with_host(lua, |h| {
                (
                    h.guild_bank_log_name(row.player),
                    h.guild_bank_log_name(row.other),
                )
            })
            .unwrap_or_default();
            let kind = match row.kind {
                1 => "invite",
                2 => "join",
                3 => "promote",
                4 => "demote",
                5 => "remove",
                6 => "quit",
                _ => "none",
            };
            let (years, months, days, hours) = age_parts(row.seconds_ago, since);
            (kind, first, second, rank, years, months, days, hours).into_lua_multi(lua)
        })?,
    )?;
    g.set(
        "CloseGuildBankFrame",
        lua.create_function(|lua, ()| {
            send(lua, BankAction::Close);
            Ok(())
        })?,
    )?;
    Ok(())
}

const CMSG_GUILD_BANK_SWAP_ITEMS: u16 = 0x3E9;
const CMSG_GUILD_BANK_BUY_TAB: u16 = 0x3EA;
const CMSG_GUILD_BANK_UPDATE_TAB: u16 = 0x3EB;
const CMSG_GUILD_BANK_DEPOSIT_MONEY: u16 = 0x3EC;
const CMSG_GUILD_BANK_WITHDRAW_MONEY: u16 = 0x3ED;

/// `s_guildBankTabCosts`, in copper.
const TAB_COSTS: [u64; 6] = [
    1_000_000, 2_500_000, 5_000_000, 10_000_000, 25_000_000, 50_000_000,
];

/// The server's "any seat": a right-click deposit names no seat of the tab.
const ANY_SEAT: u8 = 0xFF;
/// The tab right to put items in.
const DEPOSIT: i32 = 2;

/// A vault item on the cursor.
#[derive(Clone, Copy)]
struct HeldItem {
    tab: u8,
    slot: u8,
    /// How many of it, 0 for the whole stack.
    split: u32,
    item_id: u32,
}

fn held_item(lua: &Lua) -> Option<HeldItem> {
    let model = lua.app_data_ref::<Model>().expect("model");
    let Some(CursorPayload::Merchant(held)) = &model.cursor else {
        return None;
    };
    match held.vault()? {
        VaultHold::Item { tab, slot, split } => Some(HeldItem {
            tab,
            slot,
            split,
            item_id: held.item_id,
        }),
        VaultHold::Coins(_) => None,
    }
}

/// What a 0-based seat holds: the entry, the stack and the icon.
fn seat(lua: &Lua, tab: u8, slot: u8) -> Option<(u32, u32, Option<String>)> {
    let reading = host::with_host(lua, |h| h.guild_bank_item(tab, slot)).flatten()?;
    let id = super::item_stats::wrath_link_id(&reading.link)?;
    Some((id, reading.count.max(0) as u32, reading.icon))
}

/// The entry's stack size, 0 for one that does not stack; `None` while its record is not known.
fn stack_size(lua: &Lua, item_id: u32) -> Option<u32> {
    let model = lua.app_data_ref::<Model>().expect("model");
    model.item_templates.get(&item_id).map(|t| t.stackable)
}

/// The count a move carries, 0 for the whole stack: a split onto an empty seat is itself, and one
/// onto the same item fills what room its stack has. Anything else trades places whole.
fn moved(stackable: u32, item_id: u32, split: u32, stack: u32, dest: Option<(u32, u32)>) -> u32 {
    match dest {
        _ if stackable == 0 => 0,
        None => split,
        Some((id, held)) if id == item_id => {
            let carried = if split != 0 { split } else { stack };
            carried.min(stackable.saturating_sub(held))
        }
        Some(_) => 0,
    }
}

fn banker(lua: &Lua) -> Option<u64> {
    lua.app_data_ref::<Model>()
        .expect("model")
        .guild_bank
        .banker
}

/// Whether the player's rank may put items in the 0-based tab. A vault whose rights have not
/// answered yet leaves the refusal to the server.
fn may_deposit(lua: &Lua, tab: u8) -> bool {
    let model = lua.app_data_ref::<Model>().expect("model");
    let bank = &model.guild_bank;
    bank.permissions.is_none() || row(bank, i32::from(tab) + 1).0 & DEPOSIT != 0
}

/// Whether the player's rank has any withdrawals from the 0-based tab, as [`may_deposit`].
fn may_withdraw(lua: &Lua, tab: u8) -> bool {
    let model = lua.app_data_ref::<Model>().expect("model");
    let bank = &model.guild_bank;
    bank.permissions.is_none() || row(bank, i32::from(tab) + 1).1 != 0
}

/// The player's own pack and slot bytes of a Lua bag seat (`CGPlayer_C::GetPackAndSlot`): the
/// backpack, the bank, the keyring and the doll are the player's own array, pack 255; a bag is the
/// array seat it sits in.
fn pack_and_slot(bag: i64, slot: u32) -> Option<(u8, u8)> {
    const PLAYER: u8 = 0xFF;
    let seat = u8::try_from(slot.checked_sub(1)?).ok()?;
    match bag {
        0 if seat < 16 => Some((PLAYER, 23 + seat)),
        1..=4 if seat < 36 => Some((18 + bag as u8, seat)),
        super::char_stats::BANK_CONTAINER if seat < 28 => Some((PLAYER, 39 + seat)),
        5..=11 if seat < 36 => Some((62 + bag as u8, seat)),
        super::char_stats::KEYRING_CONTAINER if seat < 32 => Some((PLAYER, 86 + seat)),
        cursor::EQUIPMENT_BAG => Some((PLAYER, seat)),
        _ => None,
    }
}

/// `CGGuildBankInfo::SwapItems`' refusals of an item of ours, in its order.
fn deposit_refusal(model: &Model, item: &CursorItem) -> Option<&'static str> {
    let (bound, flags, duration) = if item.bag == cursor::EQUIPMENT_BAG {
        let s = model
            .player_slot_object(item.slot as usize)
            .filter(|s| s.guid == item.guid)?;
        (s.already_bound, s.flags, s.field_duration)
    } else {
        let s = model
            .bag_slot(item.bag, item.slot)
            .filter(|s| s.guid == item.guid)?;
        (s.already_bound, s.flags, s.field_duration)
    };
    let record = model.item_templates.get(&item.item_id)?;
    /// `BIND_QUEST_ITEM`.
    const QUEST_BONDING: u32 = 4;
    /// `ITEM_FLAG_CONJURED`.
    const CONJURED: u32 = 0x2;
    /// `ITEM_DFLAG_WRAPPED`, of the item itself.
    const WRAPPED: u32 = 0x8;
    if bound {
        return Some(if record.bonding == QUEST_BONDING {
            "ERR_GUILD_BANK_QUEST_ITEM"
        } else {
            "ERR_GUILD_BANK_BOUND_ITEM"
        });
    }
    if record.flags & CONJURED != 0 || duration != 0 || record.area != 0 || record.map != 0 {
        return Some("ERR_GUILD_BANK_CONJURED_ITEM");
    }
    if flags & WRAPPED != 0 {
        return Some("ERR_GUILD_BANK_WRAPPED_ITEM");
    }
    (item.bag == cursor::EQUIPMENT_BAG && item.slot <= 23).then_some("ERR_GUILD_BANK_EQUIPPED_ITEM")
}

/// A send's end: `ClearCursor(1,1)`, then the slots repaint.
fn finish_move(lua: &Lua) {
    verb(lua, cursor::clear_cursor);
    verb(lua, |model| {
        model.raise("GUILDBANKBAGSLOTS_CHANGED", Vec::new());
    });
}

/// `CGGuildBankInfo::SwapItems` (`0x5A50C0`): an item of ours into a seat, or into any seat of the
/// tab. The item's record must be known.
fn deposit(lua: &Lua, item: &CursorItem, tab: u8, slot: u8) -> mlua::Result<()> {
    let (Some(banker), Some(stackable)) = (banker(lua), stack_size(lua, item.item_id)) else {
        return Ok(());
    };
    let (refusal, stack) = {
        let model = lua.app_data_ref::<Model>().expect("model");
        let whole = CursorItem {
            count: None,
            ..item.clone()
        };
        (
            deposit_refusal(&model, item),
            cursor::held_count(&model, &whole),
        )
    };
    if let Some(key) = refusal {
        return super::calls::display_error(lua, key);
    }
    if !may_deposit(lua, tab) {
        return super::calls::display_error(lua, "ERR_GUILD_PERMISSIONS");
    }
    let Some((pack, pack_slot)) = pack_and_slot(item.bag, item.slot) else {
        return Ok(());
    };
    let dest = (slot != ANY_SEAT)
        .then(|| seat(lua, tab, slot))
        .flatten()
        .map(|(id, count, _)| (id, count));
    let split = item.count.unwrap_or(0);
    let count = moved(stackable, item.item_id, split, stack, dest);
    let mut body = banker.to_le_bytes().to_vec();
    body.extend([0, tab, slot]);
    body.extend(dest.map_or(0, |(id, _)| id).to_le_bytes());
    body.extend([0, pack, pack_slot, 0]);
    body.extend(count.to_le_bytes());
    super::wrath_outbox::send(lua, CMSG_GUILD_BANK_SWAP_ITEMS, body);
    finish_move(lua);
    Ok(())
}

/// `CGGuildBankInfo::SwapBankItems` (`0x5A5410`): the held vault item onto another seat.
/// Deviation: its own seat puts it back with no message, where 12340 sends a move onto itself,
/// which the server drops.
fn move_within(lua: &Lua, held: HeldItem, tab: u8, slot: u8) -> mlua::Result<()> {
    let Some(banker) = banker(lua) else {
        return Ok(());
    };
    if (held.tab, held.slot) == (tab, slot) {
        verb(lua, cursor::clear_cursor);
        return Ok(());
    }
    if !may_deposit(lua, tab) {
        return super::calls::display_error(lua, "ERR_GUILD_PERMISSIONS");
    }
    let dest = seat(lua, tab, slot).map(|(id, count, _)| (id, count));
    let stackable = stack_size(lua, held.item_id).unwrap_or(0);
    if stackable == 0 && dest.is_some_and(|(id, _)| id == held.item_id) {
        verb(lua, cursor::clear_cursor);
        return Ok(());
    }
    let refused = !may_withdraw(lua, held.tab) || (dest.is_some() && !may_withdraw(lua, tab));
    if held.tab != tab && refused {
        return super::calls::display_error(lua, "ERR_GUILD_PERMISSIONS");
    }
    let stack = seat(lua, held.tab, held.slot).map_or(0, |(_, count, _)| count);
    let count = moved(stackable, held.item_id, held.split, stack, dest);
    let mut body = banker.to_le_bytes().to_vec();
    body.extend([1, tab, slot]);
    body.extend(dest.map_or(0, |(id, _)| id).to_le_bytes());
    body.extend([held.tab, held.slot]);
    body.extend(held.item_id.to_le_bytes());
    body.push(0);
    body.extend(count.to_le_bytes());
    super::wrath_outbox::send(lua, CMSG_GUILD_BANK_SWAP_ITEMS, body);
    finish_move(lua);
    Ok(())
}

/// The bag click with a vault item held (12340 `PickupContainerItem`'s virtual-item arm): it goes
/// into that bag seat. Whether the click was the vault's.
pub(super) fn withdraw_held(lua: &Lua, bag: i64, slot: u32) -> mlua::Result<bool> {
    let Some(held) = held_item(lua) else {
        return Ok(false);
    };
    let dest = {
        let model = lua.app_data_ref::<Model>().expect("model");
        model
            .bag_slot(bag, slot)
            .filter(|s| s.item_id != 0)
            .map(|s| (s.item_id, s.count))
    };
    let (Some(banker), Some((pack, pack_slot))) = (banker(lua), pack_and_slot(bag, slot)) else {
        return Ok(true);
    };
    let stackable = stack_size(lua, held.item_id).unwrap_or(0);
    if stackable == 0 && dest.is_some_and(|(id, _)| id == held.item_id) {
        verb(lua, cursor::clear_cursor);
        return Ok(true);
    }
    if !may_withdraw(lua, held.tab) {
        super::calls::display_error(lua, "ERR_GUILD_PERMISSIONS")?;
        return Ok(true);
    }
    let stack = seat(lua, held.tab, held.slot).map_or(0, |(_, count, _)| count);
    let count = moved(stackable, held.item_id, held.split, stack, dest);
    let mut body = banker.to_le_bytes().to_vec();
    body.extend([0, held.tab, held.slot]);
    body.extend(held.item_id.to_le_bytes());
    body.extend([0, pack, pack_slot, 1]);
    body.extend(count.to_le_bytes());
    super::wrath_outbox::send(lua, CMSG_GUILD_BANK_SWAP_ITEMS, body);
    verb(lua, cursor::clear_cursor);
    Ok(true)
}

/// A bag item used with the vault open (12340 `CGGuildBankInfo::AutoStoreItem`, `0x5A56B0`): it
/// goes into the shown tab, behind a personal bank or a vendor. Whether the use was the vault's.
pub(super) fn store_used(lua: &Lua, bag: i64, slot: u32) -> mlua::Result<bool> {
    let (item, tab) = {
        let model = lua.app_data_ref::<Model>().expect("model");
        let vault = model.guild_bank.banker.is_some()
            && model.bank.is_none()
            && model.merchant.is_none()
            && !model.repair_mode;
        // The bags and the keyring; a bank bag's item is the personal bank's.
        let ours = bag <= 4 && bag != super::char_stats::BANK_CONTAINER;
        let item = model
            .bag_slot(bag, slot)
            .filter(|s| vault && ours && s.item_id != 0 && !cursor::item_locked(&model, s.guid))
            .map(|s| s.cursor_item(bag, slot));
        (item, model.guild_bank_tab)
    };
    let (Some(item), Ok(tab)) = (item, u8::try_from(tab)) else {
        return Ok(false);
    };
    deposit(lua, &item, tab, ANY_SEAT)?;
    Ok(true)
}

/// Put a seat's item on the cursor, whole or `split` of it: the setter's clear, its
/// `CURSOR_UPDATE`, then the seat's lock. An armed spell's targeting ends first.
fn grab(lua: &Lua, tab: u8, slot: u8, split: u32) -> mlua::Result<()> {
    let Some((item_id, _, icon)) = seat(lua, tab, slot) else {
        return Ok(());
    };
    let targeting = lua.app_data_ref::<Model>().expect("model").spell_targeting;
    if targeting {
        super::calls::submit(lua, super::ScriptCall::SpellStopTargeting)?;
    }
    cursor::set_cursor(lua, true, |_| {
        Some(CursorPayload::Merchant(CursorMerchantItem::vault_item(
            (tab, slot),
            split,
            item_id,
            icon,
        )))
    });
    Ok(())
}

/// `ScrubString`: no pipes, one line, at most `most` characters.
pub(super) fn scrubbed(text: &str, most: usize) -> String {
    text.split(['\r', '\n', '\0'])
        .next()
        .unwrap_or_default()
        .chars()
        .filter(|c| *c != '|')
        .take(most)
        .collect()
}

/// `CMSG_GUILD_RANK`'s body (12340 `GuildControlSaveRank`, `0x5CB170`): the rank, its rights and
/// name, then the bank rights whole, since the server stores every one it reads.
pub(super) fn rank_body(rank: u32, rights: u32, name: &str, bank: &RankBankRights) -> Vec<u8> {
    let mut body = rank.to_le_bytes().to_vec();
    body.extend(rights.to_le_bytes());
    body.extend(name.as_bytes());
    body.push(0);
    body.extend(bank.money.to_le_bytes());
    for (rights, stacks) in bank.rights.iter().zip(bank.stacks) {
        body.extend(rights.to_le_bytes());
        body.extend(stacks.to_le_bytes());
    }
    body
}

/// Moving the vault's items, and the rank and tab editing (`GuildBankFrame_Scripts.cpp`,
/// `GuildInfo_Scripts.cpp`).
fn install_moves(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // PickupGuildBankItem(tab, slot) (`0x5A6200`): what is held goes into the seat, else the
    // seat's item goes on the cursor.
    g.set(
        "PickupGuildBankItem",
        lua.create_function(|lua, (tab, slot): (Value, Value)| {
            const USAGE: &str = "Usage: PickupGuildBankItem(tab, slot)";
            let tab = index(binding_abi::number_arg(lua, tab, USAGE)?, 6);
            let slot = index(binding_abi::number_arg(lua, slot, USAGE)?, 98);
            let (Some(tab), Some(slot)) = (tab, slot) else {
                return Ok(());
            };
            let ours = match &lua.app_data_ref::<Model>().expect("model").cursor {
                Some(CursorPayload::Item(item)) => Some(item.clone()),
                _ => None,
            };
            if let Some(item) = ours {
                return deposit(lua, &item, tab, slot);
            }
            match held_item(lua) {
                Some(held) => move_within(lua, held, tab, slot),
                None => grab(lua, tab, slot, 0),
            }
        })?,
    )?;
    // SplitGuildBankItem(tab, slot, amount) (`0x5A6600`).
    g.set(
        "SplitGuildBankItem",
        lua.create_function(|lua, (tab, slot, amount): (Value, Value, Value)| {
            const USAGE: &str = "Usage: SplitGuildBankItem(tab, slot, amount)";
            let tab = index(binding_abi::number_arg(lua, tab, USAGE)?, 6);
            let slot = index(binding_abi::number_arg(lua, slot, USAGE)?, 98);
            let amount = binding_abi::number_arg(lua, amount, USAGE)?;
            let (Some(tab), Some(slot)) = (tab, slot) else {
                return Ok(());
            };
            if !lua.app_data_ref::<Model>().expect("model").player_control
                || held_item(lua).is_some_and(|held| (held.tab, held.slot) == (tab, slot))
            {
                return Ok(());
            }
            let Some((item_id, stack, _)) = seat(lua, tab, slot) else {
                return Ok(());
            };
            let most = stack_size(lua, item_id).unwrap_or(0).min(stack);
            match u32::try_from(amount) {
                // All of it is the plain pickup, as a bag's split is.
                Ok(n) if n == stack => grab(lua, tab, slot, 0),
                Ok(n) if (1..=most).contains(&n) => grab(lua, tab, slot, n),
                _ => Ok(()),
            }
        })?,
    )?;
    // PickupGuildBankMoney(amount): the vault's coins on the cursor, nothing sent until they land.
    g.set(
        "PickupGuildBankMoney",
        lua.create_function(|lua, amount: Value| {
            let amount =
                binding_abi::index_arg32(lua, amount, "Usage: PickupGuildBankMoney(amount)")?;
            let allowed = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model.player_control && amount != 0 && u64::from(amount) <= model.guild_bank.money
            };
            if allowed {
                cursor::set_cursor(lua, true, |_| {
                    Some(CursorPayload::Merchant(CursorMerchantItem::vault_coins(
                        amount,
                    )))
                });
            }
            Ok(())
        })?,
    )?;
    // SetGuildBankTabInfo(tab, name, iconIndex) (`0x5A6A00`): the icon is the popup's, its file
    // name alone. An empty name is refused here, as the server drops it.
    g.set(
        "SetGuildBankTabInfo",
        lua.create_function(|lua, (tab, name, icon): (Value, Value, Value)| {
            const USAGE: &str = "Usage: SetGuildBankTabInfo(tab, name, iconIndex)";
            let tab = index(binding_abi::number_arg(lua, tab, USAGE)?, 6);
            let name = binding_abi::text_arg(lua, Some(name))?
                .ok_or_else(|| mlua::Error::runtime(USAGE))?;
            let icon = binding_abi::index_arg32(lua, icon, USAGE)?;
            let name = scrubbed(&name, 15);
            let tabs = lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_bank
                .tabs
                .len();
            let (Some(banker), Some(tab), Some(icon)) =
                (banker(lua), tab, super::macros::item_icon(lua, icon))
            else {
                return Ok(());
            };
            if name.trim().is_empty() || usize::from(tab) >= tabs {
                return Ok(());
            }
            let icon = icon.rsplit('\\').next().unwrap_or_default();
            let mut body = banker.to_le_bytes().to_vec();
            body.push(tab);
            for text in [name.as_str(), icon] {
                body.extend(text.as_bytes());
                body.push(0);
            }
            super::wrath_outbox::send(lua, CMSG_GUILD_BANK_UPDATE_TAB, body);
            Ok(())
        })?,
    )?;
    // SetGuildBankWithdrawLimit(gold) (`0x5CB6A0`) and GetGuildBankWithdrawLimit() (`0x5CB700`).
    // The record stays copper here, where 12340 leaves gold in it until the next roster.
    g.set(
        "SetGuildBankWithdrawLimit",
        lua.create_function(|lua, gold: Value| {
            const USAGE: &str = "Usage: Script_SetGuildBankWithdrawLimit(amount)";
            let gold = binding_abi::number_arg(lua, gold, USAGE)?;
            let money = gold.max(0).saturating_mul(10_000);
            edit_rights(lua, |rank| rank.money = money);
            Ok(())
        })?,
    )?;
    g.set(
        "GetGuildBankWithdrawLimit",
        lua.create_function(|lua, ()| {
            let money = selected_rights(lua).map_or(0, |rank| rank.money);
            Ok(if money < 0 { money } else { money / 10_000 })
        })?,
    )?;
    // SetGuildBankTabWithdraw(tab, stacks) (`0x5CB760`): at most 100000 a day.
    g.set(
        "SetGuildBankTabWithdraw",
        lua.create_function(|lua, (tab, stacks): (Value, Value)| {
            const USAGE: &str = "Usage: SetGuildBankTabWithdraw(tab, amount)";
            let tab = index(binding_abi::number_arg(lua, tab, USAGE)?, 6);
            let stacks = binding_abi::index_arg32(lua, stacks, USAGE)?.min(100_000);
            if let Some(tab) = tab {
                edit_rights(lua, |rank| rank.stacks[usize::from(tab)] = stacks as i32);
            }
            Ok(())
        })?,
    )?;
    // SetGuildBankTabPermissions(tab, index, enabled) (`0x5CB470`): view, deposit, edit text.
    g.set(
        "SetGuildBankTabPermissions",
        lua.create_function(
            |lua, (tab, right, enabled): (Value, Value, Option<Value>)| {
                const USAGE: &str = "Usage: SetGuildTabPermissions(tab, index, enabled)";
                let tab = index(binding_abi::number_arg(lua, tab, USAGE)?, 6);
                let right = index(binding_abi::number_arg(lua, right, USAGE)?, 3);
                let enabled = binding_abi::bool_or_default(enabled.as_ref(), false);
                if let (Some(tab), Some(right)) = (tab, right) {
                    edit_rights(lua, |rank| {
                        let rights = &mut rank.rights[usize::from(tab)];
                        if enabled {
                            *rights |= 1 << right;
                        } else {
                            *rights &= !(1 << right);
                        }
                    });
                }
                Ok(())
            },
        )?,
    )?;
    Ok(())
}

/// The vault's money, tab purchase and right-click withdrawal (`GuildBankFrame_Scripts.cpp`). Each
/// is one message to the banker whose window is open; the server's list answers it.
pub(super) fn install_verbs(lua: &Lua) -> mlua::Result<()> {
    install_moves(lua)?;
    let g = lua.globals();
    // DepositGuildBankMoney(copper) (`0x5A5E20`), WithdrawGuildBankMoney(copper) (`0x5A5EF0`).
    for (name, usage, opcode) in [
        (
            "DepositGuildBankMoney",
            "Usage: DepositGuildBankMoney(money)",
            CMSG_GUILD_BANK_DEPOSIT_MONEY,
        ),
        (
            "WithdrawGuildBankMoney",
            "Usage: WithdrawGuildBankMoney(money)",
            CMSG_GUILD_BANK_WITHDRAW_MONEY,
        ),
    ] {
        g.set(
            name,
            lua.create_function(move |lua, money: Value| {
                let money = super::binding_abi::index_arg32(lua, money, usage)?;
                let (held, banker) = {
                    let model = lua.app_data_ref::<Model>().expect("model");
                    (model.money, model.guild_bank.banker)
                };
                if opcode == CMSG_GUILD_BANK_DEPOSIT_MONEY && held < u64::from(money) {
                    return super::calls::display_error(lua, "ERR_NOT_ENOUGH_MONEY");
                }
                if let Some(banker) = banker {
                    let mut body = banker.to_le_bytes().to_vec();
                    body.extend(money.to_le_bytes());
                    super::wrath_outbox::send(lua, opcode, body);
                }
                Ok(())
            })?,
        )?;
    }
    // BuyGuildBankTab() (`0x5A5D30`): the next tab, against the purse and the vault together.
    g.set(
        "BuyGuildBankTab",
        lua.create_function(|lua, ()| {
            let (tab, funds, banker) = {
                let model = lua.app_data_ref::<Model>().expect("model");
                let bank = &model.guild_bank;
                (bank.tabs.len(), model.money + bank.money, bank.banker)
            };
            let (Some(banker), Some(&cost)) = (banker, TAB_COSTS.get(tab)) else {
                return Ok(());
            };
            if cost > funds {
                return super::calls::display_error(lua, "ERR_BANKSLOT_INSUFFICIENT_FUNDS");
            }
            let mut body = banker.to_le_bytes().to_vec();
            body.push(tab as u8);
            super::wrath_outbox::send(lua, CMSG_GUILD_BANK_BUY_TAB, body);
            Ok(())
        })?,
    )?;
    // AutoStoreGuildBankItem(tab, slot) (`0x5A63F0`): the whole stack into the first free bag seat
    // the server picks.
    g.set(
        "AutoStoreGuildBankItem",
        lua.create_function(|lua, (tab, slot): (Value, Value)| {
            const USAGE: &str = "Usage: AutoStoreGuildBankItem(tab, slot)";
            let tab = index(super::binding_abi::number_arg(lua, tab, USAGE)?, 6);
            let slot = index(super::binding_abi::number_arg(lua, slot, USAGE)?, 98);
            let (Some(tab), Some(slot)) = (tab, slot) else {
                return Ok(());
            };
            let banker = lua
                .app_data_ref::<Model>()
                .expect("model")
                .guild_bank
                .banker;
            let item = super::host::with_host(lua, |host| host.guild_bank_item(tab, slot));
            let (Some(banker), Some(item)) = (banker, item.flatten()) else {
                return Ok(());
            };
            let Some(item_id) = super::item_stats::wrath_link_id(&item.link) else {
                return Ok(());
            };
            if !may_withdraw(lua, tab) {
                return super::calls::display_error(lua, "ERR_GUILD_PERMISSIONS");
            }
            let mut body = banker.to_le_bytes().to_vec();
            body.extend([0, tab, slot]);
            body.extend(item_id.to_le_bytes());
            body.push(1);
            body.extend(item.count.to_le_bytes());
            body.push(1);
            body.extend(0u32.to_le_bytes());
            super::wrath_outbox::send(lua, CMSG_GUILD_BANK_SWAP_ITEMS, body);
            finish_move(lua);
            Ok(())
        })?,
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::{CallHost, CallTail, ScriptCall, UiTarget, UnitGuids};

    struct Host;
    impl CallHost for Host {
        fn guild_bank_item(&mut self, tab: u8, slot: u8) -> Option<BankItemReading> {
            ((tab, slot) == (5, 97)).then(|| BankItemReading {
                icon: Some("herb".into()),
                count: 16,
                link: "linked herb".into(),
            })
        }
        fn guild_bank_log_name(&mut self, guid: u64) -> Option<String> {
            (guid == 7).then(|| "Aldric".into())
        }
        fn guild_bank_log_item(&mut self, item_id: u32) -> Option<(String, u32)> {
            (item_id == 2589).then(|| ("Linen Cloth".into(), 1))
        }
        fn apply(&mut self, _: &mut UiScript, _: ScriptCall) -> Option<CallTail> {
            None
        }
    }

    #[test]
    fn item_natives_query_zero_based_seats_and_keep_empty_arity() {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.hosted(&mut Host, |s| {
            assert_eq!(
                s.eval::<(String, i32, Option<i32>)>("return GetGuildBankItemInfo(6,98)")
                    .unwrap(),
                ("herb".into(), 16, None)
            );
            assert_eq!(
                s.eval::<String>("return GetGuildBankItemLink(6,98)")
                    .unwrap(),
                "linked herb"
            );
            assert_eq!(s.arity("GetGuildBankItemLink(6,99)").unwrap(), 0);
            assert_eq!(
                s.eval::<(Option<String>, i32, Option<i32>)>("return GetGuildBankItemInfo(0,0)")
                    .unwrap(),
                (None, 0, None)
            );
        });
    }

    /// The Log tab and the tab-text box: the two reply families are read with the reference's
    /// 1-based tabs, ten/six value arity, coarse age split and one-query text dirty flag.
    #[test]
    fn log_and_text_natives_read_the_open_vault() {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_unit_guids(&UnitGuids {
            player: 3,
            wrath: true,
            ..Default::default()
        });
        script.set_wrath_scope(4, 5);
        let mut snapshot = BankSnapshot {
            banker: Some(19),
            tabs: vec![("Herbs".into(), "Leaf".into())],
            ..Default::default()
        };
        snapshot.logs[0] = vec![BankLogEntry {
            kind: 1,
            player: 7,
            item_id: 2589,
            count: 20,
            seconds_ago: 172_800, // two days, the reference's 24-hour day
            ..Default::default()
        }];
        snapshot.logs[6] = vec![BankLogEntry {
            kind: 5,
            player: 7,
            money: 1_250,
            seconds_ago: 3_600,
            ..Default::default()
        }];
        snapshot.texts[0] = "bank note".into();
        script.set_guild_bank(snapshot);

        script.hosted(&mut Host, |s| {
            assert_eq!(
                s.eval::<i64>("return GetNumGuildBankTransactions(1)")
                    .unwrap(),
                1
            );
            assert_eq!(
                s.eval::<i64>("return GetNumGuildBankTransactions(2)")
                    .unwrap(),
                0
            );
            assert_eq!(
                s.eval::<i64>("return GetNumGuildBankTransactions(8)")
                    .unwrap(),
                0
            );
            assert_eq!(
                s.eval::<i64>("return GetNumGuildBankMoneyTransactions()")
                    .unwrap(),
                1
            );
            assert_eq!(
                s.eval::<String>("local t = GetGuildBankTransaction(1, 1) return t")
                    .unwrap(),
                "deposit"
            );
            assert_eq!(
                s.eval::<String>("local _, n = GetGuildBankTransaction(1, 1) return n")
                    .unwrap(),
                "Aldric"
            );
            assert!(s
                .eval::<String>("local _, _, l = GetGuildBankTransaction(1, 1) return l")
                .unwrap()
                .contains("Linen Cloth"));
            assert_eq!(
                s.eval::<(i64, Option<i64>, Option<i64>, i64, i64, i64, i64)>(
                    "local _,_,_,c,a,b,y,m,d,h = GetGuildBankTransaction(1, 1) return c,a,b,y,m,d,h"
                )
                .unwrap(),
                (20, None, None, 0, 0, 2, 0)
            );
            assert_eq!(
                s.eval::<(String, String, i64, i64, i64, i64, i64)>(
                    "return GetGuildBankMoneyTransaction(1)"
                )
                .unwrap(),
                (
                    "withdraw".into(),
                    "Aldric".into(),
                    1_250,
                    0,
                    0,
                    0,
                    1
                )
            );
            assert_eq!(
                s.eval::<String>("return GetGuildBankText(1)").unwrap(),
                "bank note"
            );
            assert!(s.eval::<bool>("return GetGuildBankText(2) == nil").unwrap());
            assert!(s
                .eval::<bool>("return GetGuildBankText(7) == nil")
                .unwrap());

            s.run("QueryGuildBankLog(1) QueryGuildBankText(1) QueryGuildBankText(1) SetGuildBankText(1, 'new') SetGuildBankText(2, 'no')")
                .unwrap();
        });
        let actions = script.take_wrath_scoped_commands();
        assert_eq!(
            actions,
            [
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::QueryLog { tab: 0 }
                },
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::QueryText { tab: 0 }
                },
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::SignalText { tab: 0 }
                },
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::SetText {
                        tab: 0,
                        text: "new".into()
                    }
                },
            ]
        );
    }

    /// The guild frame's event log (`GuildInfo_Scripts.cpp:59`, `:336`, `:885`): eight values per
    /// row, the cached names and rank name, the empty-row shape, the usage error, and a query
    /// that needs a guild but no vault.
    #[test]
    fn event_log_natives_read_the_last_reply_without_a_vault() {
        use crate::script::{GuildRankInfo, GuildState};
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_unit_guids(&UnitGuids {
            player: 3,
            wrath: true,
            ..Default::default()
        });
        script.set_wrath_scope(4, 5);
        let rank = |name: &str| GuildRankInfo {
            name: name.into(),
            rights: 0,
        };
        script.set_guild(GuildState {
            in_guild: true,
            ranks: vec![rank("Master"), rank("Officer"), rank("Member")],
            ..Default::default()
        });
        script.set_guild_event_log(&[
            GuildEventRow {
                kind: 3,
                player: 7,
                other: 8,
                rank: 1,
                seconds_ago: 90_000, // one day, one hour
            },
            GuildEventRow {
                kind: 2,
                player: 7,
                ..Default::default()
            },
        ]);
        script.hosted(&mut Host, |s| {
            assert_eq!(s.eval::<i64>("return GetNumGuildEvents()").unwrap(), 2);
            assert_eq!(
                s.eval::<(String, String, Option<String>, String, i64, i64, i64, i64)>(
                    "return GetGuildEventInfo(1)"
                )
                .unwrap(),
                (
                    "promote".into(),
                    "Aldric".into(),
                    None,
                    "Officer".into(),
                    0,
                    0,
                    1,
                    1
                )
            );
            // A join has no second player; its missing rank word reads rank 0's name.
            assert_eq!(
                s.eval::<(String, Option<String>, String)>(
                    "local t, _, b, r = GetGuildEventInfo('2') return t, b, r"
                )
                .unwrap(),
                ("join".into(), None, "Master".into())
            );
            assert_eq!(s.arity("GetGuildEventInfo(3)").unwrap(), 8);
            assert!(s
                .eval::<bool>(
                    "local a,b,c,d,y,m,dd,h = GetGuildEventInfo(0) \
                     return a == nil and d == nil and y == 0 and h == 0"
                )
                .unwrap());
            assert!(s
                .run("GetGuildEventInfo()")
                .unwrap_err()
                .to_string()
                .contains("Usage: GetGuildEventInfo(index)"));
            s.run("QueryGuildEventLog()").unwrap();
        });
        assert_eq!(
            script.take_wrath_scoped_commands(),
            [WrathScopedCommand::GuildBank {
                scope: (4, 5),
                action: BankAction::QueryEventLog
            }]
        );
        script.set_guild(GuildState::default());
        script.run("QueryGuildEventLog()").unwrap();
        assert!(script.take_wrath_scoped_commands().is_empty());
    }

    #[test]
    fn tab_information_selection_and_queries_use_the_open_vault() {
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.set_unit_guids(&UnitGuids {
            player: 3,
            wrath: true,
            ..Default::default()
        });
        script.model_mut().guild_cells.rank_control.rank = 1;
        script.set_wrath_scope(4, 5);
        script.set_guild_bank(BankSnapshot {
            banker: Some(19),
            tabs: vec![("Herbs".into(), "Leaf".into())],
            permissions: Some(BankPermissions {
                rank: 0,
                rights: 0x80000,
                money_limit: 300,
                tabs: [(5, 7); 6],
            }),
            remaining: 3,
            ..Default::default()
        });
        script.hosted(&mut Host, |s| {
            assert_eq!(s.eval::<(String,String,i32,Option<i32>,i32,i32)>("return GetGuildBankTabInfo(1)").unwrap(),
                ("Herbs".into(), r"Interface\Icons\Leaf".into(),1,None,7,3));
            assert_eq!(s.eval::<(i32,Option<i32>,i32,i32)>("return GetGuildBankTabPermissions(1)").unwrap(), (1,None,1,7));
            s.run("SetCurrentGuildBankTab(6) SetCurrentGuildBankTab(7) QueryGuildBankTab(6) QueryGuildBankTab(0) CloseGuildBankFrame()").unwrap();
            assert_eq!(s.eval::<i32>("return GetCurrentGuildBankTab()").unwrap(), 6);
        });
        let actions = script.take_wrath_scoped_commands();
        assert_eq!(
            actions,
            [
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::Query { banker: 19, tab: 5 }
                },
                WrathScopedCommand::GuildBank {
                    scope: (4, 5),
                    action: BankAction::Close(19)
                },
            ]
        );
    }
}
