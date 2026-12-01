//! Build 12340 GuildBankFrame_Scripts and GuildInfo_Scripts.
use mlua::{IntoLuaMulti, Lua, MultiValue, Value};

use super::{binding_abi::flag, host, Model, UiScript, WrathScopedCommand};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BankAction {
    Activate(u64),
    Permissions,
    WithdrawMoney,
    Query { banker: u64, tab: u8 },
    Close(u64),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct BankPermissions {
    pub rank: u32,
    pub rights: i32,
    pub money_limit: i32,
    /// View, deposit and edit bits, followed by the daily stack limit.
    pub tabs: [(i32, i32); 6],
}

#[derive(Clone, Default, PartialEq, Eq, Debug)]
pub struct BankSnapshot {
    pub banker: Option<u64>,
    pub tabs: Vec<(String, String)>,
    pub permissions: Option<BankPermissions>,
    pub money: u64,
    pub withdraw_money: i32,
    pub remaining: i32,
}

pub struct BankItemReading {
    pub icon: Option<String>,
    pub count: i32,
    pub link: String,
}

impl UiScript {
    pub fn set_guild_bank(&mut self, snapshot: BankSnapshot) {
        let mut m = self.model_mut();
        if m.guild_bank.banker != snapshot.banker {
            m.guild_bank_tab = 0;
        }
        m.guild_bank = snapshot;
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
        "CloseGuildBankFrame",
        lua.create_function(|lua, ()| {
            send(lua, BankAction::Close);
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
