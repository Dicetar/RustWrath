//! 3.3.5a Guild Bank (`Blizzard_GuildBankUI`) and Guild Event Log Lua bindings and UI state.
//!
//! Pure UI VM layer: depends only on `Model` and queues outbound `WrathScopedCommand::GuildBank*`
//! / `QueryGuildEventLog` commands for `wrath_rune_calendar_feed` to drain.

use std::collections::HashMap;

use mlua::{Lua, MultiValue, Value};

use super::model::{Model, WrathScopedCommand};
use super::UiScript;

/// Standard 3.3.5a guild bank tab unlock costs in copper (100g, 250g, 500g, 1000g, 2500g, 5000g).
const TAB_COSTS_COPPER: [u64; 6] = [
    1_000_000,
    2_500_000,
    5_000_000,
    10_000_000,
    25_000_000,
    50_000_000,
];

/// One item occupying a guild bank slot (`1..=98` in Lua, `0..98` on the wire).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankSlotView {
    pub item_id: u32,
    pub name: String,
    pub texture: String,
    pub count: u32,
    pub locked: bool,
    pub quality: u8,
    pub random_property_id: i32,
    pub suffix_factor: u32,
}

/// One purchased guild bank tab (`1..=6` in Lua).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankTabView {
    pub name: String,
    pub icon: String,
    pub can_view: bool,
    pub can_deposit: bool,
    pub num_withdrawals: i32,
    pub remaining_withdrawals: i32,
    pub text: String,
    /// Keyed by 0-based wire slot index (`0..98`).
    pub slots: HashMap<u8, WrathGuildBankSlotView>,
}

/// One item transaction log entry for `GetGuildBankTransaction(tab, index)`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankLogEntryView {
    /// `"deposit"`, `"withdraw"`, or `"move"`.
    pub tx_type: String,
    pub name: String,
    pub item_link: String,
    pub count: u32,
    /// 1-based source/dest tab indices for move rows.
    pub tab1: u32,
    pub tab2: u32,
    pub years: u32,
    pub months: u32,
    pub days: u32,
    pub hours: u32,
}

/// One money transaction log entry for `GetGuildBankMoneyTransaction(index)`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankMoneyLogEntryView {
    /// `"deposit"`, `"withdraw"`, `"repair"`, `"withdrawForTab"`, or `"buyTab"`.
    pub tx_type: String,
    pub name: String,
    pub amount: u32,
    pub years: u32,
    pub months: u32,
    pub days: u32,
    pub hours: u32,
}

/// One guild roster event log entry for `GetGuildEventInfo(index)`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildEventLogEntryView {
    /// `"invite"`, `"join"`, `"promote"`, `"demote"`, `"remove"`, or `"quit"`.
    pub event_type: String,
    pub player1: String,
    pub player2: String,
    pub rank: String,
    pub years: u32,
    pub months: u32,
    pub days: u32,
    pub hours: u32,
}

/// One tab's permission flags from `MSG_GUILD_PERMISSIONS` (`0x3FD`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankTabPermView {
    pub can_view: bool,
    pub can_deposit: bool,
    pub can_update_text: bool,
    pub slots_per_day: i32,
}

/// VM-side Guild Bank and Guild Event Log state on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathGuildBankUiState {
    pub open: bool,
    pub banker_guid: u64,
    pub money: u64,
    pub withdraw_money_remaining: u32,
    pub withdraw_limit_gold: i32,
    pub can_withdraw_money: bool,
    pub can_edit_tab_info: bool,
    /// 1-based selected tab (`1..=6`), defaults to 1.
    pub current_tab: u8,
    pub tabs: Vec<WrathGuildBankTabView>,
    pub tab_permissions: [WrathGuildBankTabPermView; 6],
    /// Pending picked-up guild bank slot `(0-based tab, 0-based slot, split_amount)` for click-to-swap.
    pub cursor_slot: Option<(u8, u8, u32)>,
    /// Keyed by 0-based tab id (`0..6`).
    pub item_logs: HashMap<u8, Vec<WrathGuildBankLogEntryView>>,
    pub money_log: Vec<WrathGuildBankMoneyLogEntryView>,
    pub guild_events: Vec<WrathGuildEventLogEntryView>,
    pub list_revision: u64,
    pub tabs_revision: u64,
    pub money_revision: u64,
    pub withdraw_revision: u64,
    pub log_revision: u64,
    pub text_revision: u64,
    pub event_log_revision: u64,
}

fn format_item_link(item: &WrathGuildBankSlotView) -> String {
    let color = match item.quality {
        0 => "ff9d9d9d",
        1 => "ffffffff",
        2 => "ff1eff00",
        3 => "ff0070dd",
        4 => "ffa335ee",
        5 => "ffff8000",
        6 | 7 => "ffe6cc80",
        _ => "ffffffff",
    };
    let label = if item.name.is_empty() {
        format!("Item #{}", item.item_id)
    } else {
        item.name.clone()
    };
    format!(
        "|c{color}|Hitem:{}:0:0:0:0:0:{}:{}:80|h[{label}]|h|r",
        item.item_id, item.random_property_id, item.suffix_factor
    )
}

/// Split elapsed seconds into `(years, months, days, hours)` matching Blizzard's
/// `GetGuildBankTransaction` / `GetGuildEventInfo` return contract.
pub fn split_elapsed_ymd_hours(secs_ago: u32) -> (u32, u32, u32, u32) {
    let total_hours = secs_ago / 3600;
    let years = total_hours / (365 * 24);
    let rem_y = total_hours % (365 * 24);
    let months = rem_y / (30 * 24);
    let rem_m = rem_y % (30 * 24);
    let days = rem_m / 24;
    let hours = rem_m % 24;
    (years, months, days, hours)
}

fn active_tab_or(model: &Model) -> u8 {
    let t = model.wrath_guild_bank.current_tab;
    if (1..=6).contains(&t) {
        t
    } else {
        1
    }
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.globals().set(
        "GetNumGuildBankTabs",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_guild_bank.tabs.len() as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankTabInfo",
        lua.create_function(|lua, tab: Value| -> mlua::Result<MultiValue> {
            let Some(tab_idx) = lua.coerce_integer(tab)? else {
                return Ok(MultiValue::new());
            };
            if !(1..=6).contains(&tab_idx) {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(t) = model.wrath_guild_bank.tabs.get((tab_idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&t.name)?),
                Value::String(lua.create_string(&t.icon)?),
                Value::Boolean(t.can_view),
                Value::Boolean(t.can_deposit),
                Value::Integer(i64::from(t.num_withdrawals)),
                Value::Integer(i64::from(t.remaining_withdrawals)),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankTabCost",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let owned = model.wrath_guild_bank.tabs.len();
            let cost = TAB_COSTS_COPPER.get(owned).copied().unwrap_or(0);
            Ok(cost as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankItemInfo",
        lua.create_function(|lua, (tab, slot): (Value, Value)| -> mlua::Result<MultiValue> {
            let (Some(tab_idx), Some(slot_idx)) =
                (lua.coerce_integer(tab)?, lua.coerce_integer(slot)?)
            else {
                return Ok(MultiValue::new());
            };
            if !(1..=6).contains(&tab_idx) || !(1..=98).contains(&slot_idx) {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(t) = model.wrath_guild_bank.tabs.get((tab_idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            let Some(item) = t.slots.get(&((slot_idx - 1) as u8)) else {
                return Ok(MultiValue::new());
            };
            if item.item_id == 0 {
                return Ok(MultiValue::new());
            }
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&item.texture)?),
                Value::Integer(i64::from(item.count)),
                Value::Boolean(item.locked),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankItemLink",
        lua.create_function(|lua, (tab, slot): (Value, Value)| {
            let (Some(tab_idx), Some(slot_idx)) =
                (lua.coerce_integer(tab)?, lua.coerce_integer(slot)?)
            else {
                return Ok(Value::Nil);
            };
            if !(1..=6).contains(&tab_idx) || !(1..=98).contains(&slot_idx) {
                return Ok(Value::Nil);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(t) = model.wrath_guild_bank.tabs.get((tab_idx - 1) as usize) else {
                return Ok(Value::Nil);
            };
            let Some(item) = t.slots.get(&((slot_idx - 1) as u8)) else {
                return Ok(Value::Nil);
            };
            if item.item_id == 0 {
                return Ok(Value::Nil);
            }
            Ok(Value::String(lua.create_string(&format_item_link(item))?))
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankMoney",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_guild_bank.money as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankWithdrawMoney",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let rem = model.wrath_guild_bank.withdraw_money_remaining;
            if rem == u32::MAX {
                Ok(-1i64)
            } else {
                Ok(i64::from(rem))
            }
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankWithdrawLimit",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(model.wrath_guild_bank.withdraw_limit_gold))
        })?,
    )?;

    lua.globals().set(
        "GetCurrentGuildBankTab",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(active_tab_or(&model)))
        })?,
    )?;

    lua.globals().set(
        "SetCurrentGuildBankTab",
        lua.create_function(|lua, tab: Value| {
            if let Some(idx) = lua.coerce_integer(tab)? {
                if (1..=6).contains(&idx) {
                    lua.app_data_mut::<Model>()
                        .expect("model app_data")
                        .wrath_guild_bank
                        .current_tab = idx as u8;
                }
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "QueryGuildBankTab",
        lua.create_function(|lua, tab: Value| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(());
            };
            if !(1..=6).contains(&idx) {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankQueryTab {
                        banker_guid,
                        tab_id: (idx - 1) as u8,
                        full_update: idx == 1,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "BuyGuildBankTab",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let next_tab = model.wrath_guild_bank.tabs.len();
            if next_tab >= 6 {
                return Ok(());
            }
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankBuyTab {
                        banker_guid,
                        tab_id: next_tab as u8,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "SetGuildBankTabInfo",
        lua.create_function(|lua, (tab, name, icon): (Value, Value, Value)| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(());
            };
            if !(1..=6).contains(&idx) {
                return Ok(());
            }
            let name_s = match name {
                Value::String(s) => s.to_string_lossy(),
                _ => return Ok(()),
            };
            let icon_s = match icon {
                Value::String(s) => s.to_string_lossy(),
                _ => String::new(),
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankUpdateTab {
                        banker_guid,
                        tab_id: (idx - 1) as u8,
                        name: name_s,
                        icon: icon_s,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "DepositGuildBankMoney",
        lua.create_function(|lua, amount: Value| {
            let Some(amt) = lua.coerce_integer(amount)? else {
                return Ok(());
            };
            if amt <= 0 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankDepositMoney {
                        banker_guid,
                        money: amt.min(i64::from(u32::MAX)) as u32,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "WithdrawGuildBankMoney",
        lua.create_function(|lua, amount: Value| {
            let Some(amt) = lua.coerce_integer(amount)? else {
                return Ok(());
            };
            if amt <= 0 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankWithdrawMoney {
                        banker_guid,
                        money: amt.min(i64::from(u32::MAX)) as u32,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "PickupGuildBankItem",
        lua.create_function(|lua, (tab, slot): (Value, Value)| {
            let (Some(tab_idx), Some(slot_idx)) =
                (lua.coerce_integer(tab)?, lua.coerce_integer(slot)?)
            else {
                return Ok(());
            };
            if !(1..=6).contains(&tab_idx) || !(1..=98).contains(&slot_idx) {
                return Ok(());
            }
            let dest_tab = (tab_idx - 1) as u8;
            let dest_slot = (slot_idx - 1) as u8;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((src_tab, src_slot, split_amount)) = model.wrath_guild_bank.cursor_slot.take()
            {
                if src_tab != dest_tab || src_slot != dest_slot {
                    let banker_guid = model.wrath_guild_bank.banker_guid;
                    if let Some((session_epoch, world_generation)) = model.wrath_scope {
                        model.wrath_scoped_commands.push_back(
                            WrathScopedCommand::GuildBankSwapItemsBank {
                                banker_guid,
                                dest_tab,
                                dest_slot,
                                src_tab,
                                src_slot,
                                split_amount,
                                session_epoch,
                                world_generation,
                            },
                        );
                    }
                }
            } else {
                model.wrath_guild_bank.cursor_slot = Some((dest_tab, dest_slot, 0));
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "SplitGuildBankItem",
        lua.create_function(|lua, (tab, slot, amount): (Value, Value, Value)| {
            let (Some(tab_idx), Some(slot_idx), Some(amt)) = (
                lua.coerce_integer(tab)?,
                lua.coerce_integer(slot)?,
                lua.coerce_integer(amount)?,
            ) else {
                return Ok(());
            };
            if !(1..=6).contains(&tab_idx) || !(1..=98).contains(&slot_idx) || amt <= 0 {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_guild_bank.cursor_slot = Some((
                (tab_idx - 1) as u8,
                (slot_idx - 1) as u8,
                amt.min(i64::from(u32::MAX)) as u32,
            ));
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "AutoStoreGuildBankItem",
        lua.create_function(|lua, (tab, slot): (Value, Value)| {
            let (Some(tab_idx), Some(slot_idx)) =
                (lua.coerce_integer(tab)?, lua.coerce_integer(slot)?)
            else {
                return Ok(());
            };
            if !(1..=6).contains(&tab_idx) || !(1..=98).contains(&slot_idx) {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let banker_guid = model.wrath_guild_bank.banker_guid;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankAutoStore {
                        banker_guid,
                        bank_tab: (tab_idx - 1) as u8,
                        bank_slot: (slot_idx - 1) as u8,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "CloseGuildBankFrame",
        lua.create_function(|lua, ()| {
            let was_open = {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                model.wrath_guild_bank.cursor_slot = None;
                let prev = model.wrath_guild_bank.open;
                model.wrath_guild_bank.open = false;
                prev
            };
            if was_open {
                super::event::fire_global(lua, "GUILDBANKFRAME_CLOSED", &[]);
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "QueryGuildBankLog",
        lua.create_function(|lua, tab: Value| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(());
            };
            // Stock Blizzard_GuildBankUI passes 1..=6 for item tabs, or 7 (MAX_GUILDBANK_TABS + 1)
            // for money log -> wire tab 0..=5 or 6.
            if !(1..=7).contains(&idx) {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankLogQuery {
                        tab_id: (idx - 1) as u8,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetNumGuildBankTransactions",
        lua.create_function(|lua, tab: Value| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(0i64);
            };
            if !(1..=6).contains(&idx) {
                return Ok(0i64);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let count = model
                .wrath_guild_bank
                .item_logs
                .get(&((idx - 1) as u8))
                .map_or(0, Vec::len);
            Ok(count as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankTransaction",
        lua.create_function(|lua, (tab, index): (Value, Value)| -> mlua::Result<MultiValue> {
            let (Some(tab_idx), Some(row_idx)) =
                (lua.coerce_integer(tab)?, lua.coerce_integer(index)?)
            else {
                return Ok(MultiValue::new());
            };
            if !(1..=6).contains(&tab_idx) || row_idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(rows) = model.wrath_guild_bank.item_logs.get(&((tab_idx - 1) as u8)) else {
                return Ok(MultiValue::new());
            };
            let Some(row) = rows.get((row_idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&row.tx_type)?),
                Value::String(lua.create_string(&row.name)?),
                Value::String(lua.create_string(&row.item_link)?),
                Value::Integer(i64::from(row.count)),
                Value::Integer(i64::from(row.tab1)),
                Value::Integer(i64::from(row.tab2)),
                Value::Integer(i64::from(row.years)),
                Value::Integer(i64::from(row.months)),
                Value::Integer(i64::from(row.days)),
                Value::Integer(i64::from(row.hours)),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetNumGuildBankMoneyTransactions",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_guild_bank.money_log.len() as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankMoneyTransaction",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let Some(row_idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            if row_idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(row) = model.wrath_guild_bank.money_log.get((row_idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&row.tx_type)?),
                Value::String(lua.create_string(&row.name)?),
                Value::Integer(i64::from(row.amount)),
                Value::Integer(i64::from(row.years)),
                Value::Integer(i64::from(row.months)),
                Value::Integer(i64::from(row.days)),
                Value::Integer(i64::from(row.hours)),
            ]))
        })?,
    )?;

    lua.globals().set(
        "QueryGuildBankText",
        lua.create_function(|lua, tab: Value| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(());
            };
            if !(1..=6).contains(&idx) {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankQueryText {
                        tab_id: (idx - 1) as u8,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankText",
        lua.create_function(|lua, tab: Value| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(Value::String(lua.create_string("")?));
            };
            if !(1..=6).contains(&idx) {
                return Ok(Value::String(lua.create_string("")?));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let text = model
                .wrath_guild_bank
                .tabs
                .get((idx - 1) as usize)
                .map_or("", |t| t.text.as_str());
            Ok(Value::String(lua.create_string(text)?))
        })?,
    )?;

    lua.globals().set(
        "SetGuildBankText",
        lua.create_function(|lua, (tab, text): (Value, Value)| {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(());
            };
            if !(1..=6).contains(&idx) {
                return Ok(());
            }
            let text_s = match text {
                Value::String(s) => s.to_string_lossy(),
                _ => String::new(),
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::GuildBankSetText {
                        tab_id: (idx - 1) as u8,
                        text: text_s,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "CanEditGuildBankTabInfo",
        lua.create_function(|lua, tab: Option<Value>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if let Some(v) = tab {
                if let Some(idx) = lua.coerce_integer(v)? {
                    if (1..=6).contains(&idx) {
                        return Ok(model.wrath_guild_bank.can_edit_tab_info
                            || model.wrath_guild_bank.tab_permissions[(idx - 1) as usize]
                                .can_update_text);
                    }
                }
            }
            Ok(model.wrath_guild_bank.can_edit_tab_info)
        })?,
    )?;

    lua.globals().set(
        "CanWithdrawGuildBankMoney",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_guild_bank.can_withdraw_money)
        })?,
    )?;

    lua.globals().set(
        "GetGuildBankTabPermissions",
        lua.create_function(|lua, tab: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(tab)? else {
                return Ok(MultiValue::new());
            };
            if !(1..=6).contains(&idx) {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let p = model.wrath_guild_bank.tab_permissions[(idx - 1) as usize];
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(p.can_view),
                Value::Boolean(p.can_deposit),
                Value::Boolean(p.can_update_text),
                Value::Integer(i64::from(p.slots_per_day)),
            ]))
        })?,
    )?;

    // Guild Event Log (`MSG_GUILD_EVENT_LOG_QUERY` `0x3FF`, `GuildFrame.lua`).
    lua.globals().set(
        "QueryGuildEventLog",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::QueryGuildEventLog {
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetNumGuildEvents",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_guild_bank.guild_events.len() as i64)
        })?,
    )?;

    lua.globals().set(
        "GetGuildEventInfo",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(ev) = model.wrath_guild_bank.guild_events.get((idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&ev.event_type)?),
                Value::String(lua.create_string(&ev.player1)?),
                Value::String(lua.create_string(&ev.player2)?),
                Value::String(lua.create_string(&ev.rank)?),
                Value::Integer(i64::from(ev.years)),
                Value::Integer(i64::from(ev.months)),
                Value::Integer(i64::from(ev.days)),
                Value::Integer(i64::from(ev.hours)),
            ]))
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Synchronize projected Guild Bank snapshot into the VM model. Returns the list of stock
    /// `GUILDBANK*` / `GUILD_EVENT_LOG_UPDATE` events to fire based on revision deltas.
    #[allow(clippy::too_many_arguments)]
    pub fn set_wrath_guild_bank_state(
        &mut self,
        open: bool,
        banker_guid: u64,
        money: u64,
        withdraw_money_remaining: u32,
        withdraw_limit_gold: i32,
        can_withdraw_money: bool,
        can_edit_tab_info: bool,
        tabs: Vec<WrathGuildBankTabView>,
        tab_permissions: [WrathGuildBankTabPermView; 6],
        item_logs: HashMap<u8, Vec<WrathGuildBankLogEntryView>>,
        money_log: Vec<WrathGuildBankMoneyLogEntryView>,
        guild_events: Vec<WrathGuildEventLogEntryView>,
        list_revision: u64,
        tabs_revision: u64,
        money_revision: u64,
        withdraw_revision: u64,
        log_revision: u64,
        text_revision: u64,
        event_log_revision: u64,
    ) -> Vec<&'static str> {
        let mut model = self.model_mut();
        let gb = &mut model.wrath_guild_bank;
        let mut events = Vec::new();
        let was_open = gb.open;
        if open && !was_open {
            events.push("GUILDBANKFRAME_OPENED");
        } else if !open && was_open {
            events.push("GUILDBANKFRAME_CLOSED");
        }
        gb.open = open;
        gb.banker_guid = banker_guid;
        gb.money = money;
        gb.withdraw_money_remaining = withdraw_money_remaining;
        gb.withdraw_limit_gold = withdraw_limit_gold;
        gb.can_withdraw_money = can_withdraw_money;
        gb.can_edit_tab_info = can_edit_tab_info;
        gb.tabs = tabs;
        gb.tab_permissions = tab_permissions;
        gb.item_logs = item_logs;
        gb.money_log = money_log;
        gb.guild_events = guild_events;

        if gb.tabs_revision != tabs_revision {
            gb.tabs_revision = tabs_revision;
            if tabs_revision != 0 {
                events.push("GUILDBANK_UPDATE_TABS");
            }
        }
        if gb.list_revision != list_revision {
            gb.list_revision = list_revision;
            if list_revision != 0 {
                events.push("GUILDBANKBAGSLOTS_CHANGED");
            }
        }
        if gb.money_revision != money_revision {
            gb.money_revision = money_revision;
            if money_revision != 0 {
                events.push("GUILDBANK_UPDATE_MONEY");
            }
        }
        if gb.withdraw_revision != withdraw_revision {
            gb.withdraw_revision = withdraw_revision;
            if withdraw_revision != 0 {
                events.push("GUILDBANK_UPDATE_WITHDRAWMONEY");
            }
        }
        if gb.log_revision != log_revision {
            gb.log_revision = log_revision;
            if log_revision != 0 {
                events.push("GUILDBANKLOG_UPDATE");
            }
        }
        if gb.text_revision != text_revision {
            gb.text_revision = text_revision;
            if text_revision != 0 {
                events.push("GUILDBANK_UPDATE_TEXT");
            }
        }
        if gb.event_log_revision != event_log_revision {
            gb.event_log_revision = event_log_revision;
            if event_log_revision != 0 {
                events.push("GUILD_EVENT_LOG_UPDATE");
            }
        }
        events
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::UiTarget;

    #[test]
    fn guild_bank_getters_and_commands_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 2);

        let mut slots = HashMap::new();
        slots.insert(
            0,
            WrathGuildBankSlotView {
                item_id: 40085,
                name: "Flask of Endless Rage".into(),
                texture: "Interface\\Icons\\INV_Alchemy_EndlessFlask_06".into(),
                count: 10,
                locked: false,
                quality: 1,
                random_property_id: 0,
                suffix_factor: 0,
            },
        );
        let tabs = vec![WrathGuildBankTabView {
            name: "Raid".into(),
            icon: "INV_Potion_54".into(),
            can_view: true,
            can_deposit: true,
            num_withdrawals: 5,
            remaining_withdrawals: 3,
            text: "Bring flasks".into(),
            slots,
        }];
        let mut perms = [WrathGuildBankTabPermView::default(); 6];
        perms[0] = WrathGuildBankTabPermView {
            can_view: true,
            can_deposit: true,
            can_update_text: true,
            slots_per_day: 5,
        };
        let mut item_logs = HashMap::new();
        item_logs.insert(
            0,
            vec![WrathGuildBankLogEntryView {
                tx_type: "deposit".into(),
                name: "Firna".into(),
                item_link: "|cffffffff|Hitem:40085|h[Flask]|h|r".into(),
                count: 5,
                tab1: 1,
                tab2: 0,
                years: 0,
                months: 0,
                days: 1,
                hours: 2,
            }],
        );
        let money_log = vec![WrathGuildBankMoneyLogEntryView {
            tx_type: "deposit".into(),
            name: "Firna".into(),
            amount: 10_000,
            years: 0,
            months: 0,
            days: 0,
            hours: 1,
        }];
        let guild_events = vec![WrathGuildEventLogEntryView {
            event_type: "promote".into(),
            player1: "Leader".into(),
            player2: "Firna".into(),
            rank: "Officer".into(),
            years: 0,
            months: 0,
            days: 2,
            hours: 4,
        }];

        let evs = s.set_wrath_guild_bank_state(
            true,
            0xF130_0001,
            500_000,
            25_000,
            500,
            true,
            true,
            tabs,
            perms,
            item_logs,
            money_log,
            guild_events,
            1,
            1,
            1,
            1,
            1,
            1,
            1,
        );
        assert!(evs.contains(&"GUILDBANKFRAME_OPENED"));
        assert!(evs.contains(&"GUILDBANK_UPDATE_TABS"));
        assert!(evs.contains(&"GUILD_EVENT_LOG_UPDATE"));

        assert_eq!(s.eval::<i64>("return GetNumGuildBankTabs()").unwrap(), 1);
        assert_eq!(
            s.eval::<String>("return (GetGuildBankTabInfo(1))").unwrap(),
            "Raid"
        );
        assert_eq!(s.eval::<i64>("return GetGuildBankTabCost()").unwrap(), 2_500_000);
        assert_eq!(s.eval::<i64>("return GetGuildBankMoney()").unwrap(), 500_000);
        assert_eq!(
            s.eval::<i64>("return GetGuildBankWithdrawMoney()").unwrap(),
            25_000
        );
        let (tex, cnt, locked): (String, i64, bool) =
            s.eval("return GetGuildBankItemInfo(1, 1)").unwrap();
        assert_eq!(tex, "Interface\\Icons\\INV_Alchemy_EndlessFlask_06");
        assert_eq!(cnt, 10);
        assert!(!locked);
        assert!(s
            .eval::<String>("return GetGuildBankItemLink(1, 1)")
            .unwrap()
            .contains("Hitem:40085:"));
        assert_eq!(s.eval::<String>("return GetGuildBankText(1)").unwrap(), "Bring flasks");
        assert_eq!(s.eval::<i64>("return GetNumGuildBankTransactions(1)").unwrap(), 1);
        assert_eq!(s.eval::<i64>("return GetNumGuildBankMoneyTransactions()").unwrap(), 1);
        assert_eq!(s.eval::<i64>("return GetNumGuildEvents()").unwrap(), 1);
        let (ev_type, p1, p2, rank): (String, String, String, String) =
            s.eval("return GetGuildEventInfo(1)").unwrap();
        assert_eq!((ev_type.as_str(), p1.as_str(), p2.as_str(), rank.as_str()), ("promote", "Leader", "Firna", "Officer"));

        s.run("QueryGuildBankTab(1); DepositGuildBankMoney(1000); WithdrawGuildBankMoney(500); PickupGuildBankItem(1, 1); PickupGuildBankItem(1, 2); AutoStoreGuildBankItem(1, 3); QueryGuildBankLog(7); QueryGuildEventLog(); SetGuildBankText(1, 'Updated')").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 8);
    }
}
