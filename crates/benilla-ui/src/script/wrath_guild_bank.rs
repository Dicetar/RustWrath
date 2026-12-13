//! Build 12340 GuildBankFrame_Scripts and GuildInfo_Scripts.
use mlua::{IntoLuaMulti, Lua, MultiValue, Value};

use super::{
    binding_abi::{self, flag},
    host, Model, UiScript, WrathScopedCommand,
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

impl UiScript {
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
        lua.create_function(|lua, tab: i32| {
            let m = lua.app_data_ref::<Model>().expect("model");
            let selected = m.guild_cells.rank_control.rank.checked_sub(1);
            let (rights, stacks) = if m
                .guild_bank
                .permissions
                .is_some_and(|p| Some(p.rank) == selected)
            {
                row(&m.guild_bank, tab)
            } else {
                (0, 0)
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
            Ok((reading.and_then(|r| r.icon), count, Value::Nil))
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
const CMSG_GUILD_BANK_DEPOSIT_MONEY: u16 = 0x3EC;
const CMSG_GUILD_BANK_WITHDRAW_MONEY: u16 = 0x3ED;

/// `s_guildBankTabCosts`, in copper.
const TAB_COSTS: [u64; 6] = [
    1_000_000, 2_500_000, 5_000_000, 10_000_000, 25_000_000, 50_000_000,
];

/// The vault's money, tab purchase and right-click withdrawal (`GuildBankFrame_Scripts.cpp`). Each
/// is one message to the banker whose window is open; the server's list answers it.
pub(super) fn install_verbs(lua: &Lua) -> mlua::Result<()> {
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
            let mut body = banker.to_le_bytes().to_vec();
            body.extend([0, tab, slot]);
            body.extend(item_id.to_le_bytes());
            body.push(1);
            body.extend(item.count.to_le_bytes());
            body.push(1);
            body.extend(0u32.to_le_bytes());
            super::wrath_outbox::send(lua, CMSG_GUILD_BANK_SWAP_ITEMS, body);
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
