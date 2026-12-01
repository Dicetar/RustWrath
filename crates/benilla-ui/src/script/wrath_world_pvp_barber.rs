//! 3.3.5a World PvP / Battlefield Manager (Wintergrasp), Barber Shop (`Blizzard_BarbershopUI`),
//! and Gem Socketing (`Blizzard_ItemSocketingUI`) Lua bindings and UI state.

use mlua::{Lua, MultiValue, Value};

use super::model::{Model, WrathScopedCommand};
use super::UiScript;

/// Projected World PvP / Battlefield Manager state on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathBattlefieldMgrUiState {
    pub battle_id: u32,
    pub zone_id: u32,
    pub map_name: String,
    pub status: String,
    pub warmup: bool,
    pub in_battle: bool,
    pub accept_time: u32,
    pub eject_pending: bool,
    pub state: u32,
    pub wintergrasp_wait_time: Option<u32>,
    pub can_queue_wintergrasp: bool,
    pub revision: u64,
}

/// Projected Barber Shop state (`Blizzard_BarbershopUI`) on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathBarberShopUiState {
    pub open: bool,
    pub hair_style: u32,
    pub hair_color: u32,
    pub facial_hair: u32,
    pub skin_color: u32,
    pub initial_hair_style: u32,
    pub initial_hair_color: u32,
    pub initial_facial_hair: u32,
    pub initial_skin_color: u32,
    pub total_cost: u32,
    pub can_alter_skin: bool,
    pub last_result: Option<u32>,
    pub open_revision: u64,
    pub result_revision: u64,
}

/// One socket slot inside `Blizzard_ItemSocketingUI`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathSocketSlotView {
    /// `"Meta"`, `"Red"`, `"Yellow"`, `"Blue"`, or `"Socket"`.
    pub color: String,
    pub existing_name: String,
    pub existing_icon: String,
    pub existing_matches: bool,
    pub existing_link: String,
    pub new_gem_guid: u64,
    pub new_name: String,
    pub new_icon: String,
    pub new_matches: bool,
    pub new_link: String,
}

/// Active item socketing session (`Blizzard_ItemSocketingUI`) on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathSocketUiState {
    pub open: bool,
    pub item_guid: u64,
    pub item_name: String,
    pub item_icon: String,
    pub item_quality: u8,
    pub bound_tradeable: bool,
    pub sockets: Vec<WrathSocketSlotView>,
}

fn truthy(v: &Value) -> bool {
    !matches!(v, Value::Nil | Value::Boolean(false))
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    // ── World PvP / Battlefield Manager (Wintergrasp) ──
    lua.globals().set(
        "BattlefieldMgrEntryInviteResponse",
        lua.create_function(|lua, (queue_id, accepted): (Value, Option<Value>)| {
            let battle_id = lua
                .coerce_integer(queue_id)?
                .map(|v| v.max(0) as u32)
                .unwrap_or(1);
            let accept = accepted.map(|v| truthy(&v)).unwrap_or(false);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model.wrath_scoped_commands.push_back(
                    WrathScopedCommand::BattlefieldMgrEntryInviteResponse {
                        battle_id,
                        accepted: accept,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "BattlefieldMgrQueueInviteResponse",
        lua.create_function(|lua, (queue_id, accepted): (Value, Option<Value>)| {
            let battle_id = lua
                .coerce_integer(queue_id)?
                .map(|v| v.max(0) as u32)
                .unwrap_or(1);
            let accept = accepted.map(|v| truthy(&v)).unwrap_or(false);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model.wrath_scoped_commands.push_back(
                    WrathScopedCommand::BattlefieldMgrQueueInviteResponse {
                        battle_id,
                        accepted: accept,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "BattlefieldMgrQueueRequest",
        lua.create_function(|lua, queue_id: Option<Value>| {
            let battle_id = queue_id
                .and_then(|v| lua.coerce_integer(v).ok().flatten())
                .map(|v| v.max(0) as u32)
                .unwrap_or(1);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::BattlefieldMgrQueueRequest {
                        battle_id,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "BattlefieldMgrExitRequest",
        lua.create_function(|lua, queue_id: Option<Value>| {
            let battle_id = queue_id
                .and_then(|v| lua.coerce_integer(v).ok().flatten())
                .map(|v| v.max(0) as u32)
                .unwrap_or(1);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::BattlefieldMgrExitRequest {
                        battle_id,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetWintergraspWaitTime",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            match model.wrath_battlefield_mgr.wintergrasp_wait_time {
                Some(secs) => Ok(Value::Integer(i64::from(secs))),
                None => Ok(Value::Nil),
            }
        })?,
    )?;

    lua.globals().set(
        "CanQueueForWintergrasp",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_battlefield_mgr.can_queue_wintergrasp)
        })?,
    )?;

    // ── Barber Shop (`Blizzard_BarbershopUI`) ──
    lua.globals().set(
        "ApplyBarberShopStyle",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let b = model.wrath_barber_shop.clone();
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::AlterAppearance {
                        hair_style: b.hair_style,
                        hair_color: b.hair_color,
                        facial_hair: b.facial_hair,
                        skin_color: b.skin_color,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "BarberShopReset",
        lua.create_function(|lua, ()| {
            {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let b = &mut model.wrath_barber_shop;
                b.hair_style = b.initial_hair_style;
                b.hair_color = b.initial_hair_color;
                b.facial_hair = b.initial_facial_hair;
                b.skin_color = b.initial_skin_color;
                b.total_cost = 0;
            }
            super::event::fire_global(lua, "BARBER_SHOP_APPEARANCE_APPLIED", &[]);
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "CancelBarberShop",
        lua.create_function(|lua, ()| {
            let was_open = {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let prev = model.wrath_barber_shop.open;
                model.wrath_barber_shop.open = false;
                prev
            };
            if was_open {
                super::event::fire_global(lua, "BARBER_SHOP_CLOSE", &[]);
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetBarberShopStyleInfo",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(MultiValue::new());
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let b = &model.wrath_barber_shop;
            let (style_id, initial, label) = match idx {
                1 => (b.hair_style, b.initial_hair_style, format!("Style {}", b.hair_style)),
                2 => (b.hair_color, b.initial_hair_color, format!("Color {}", b.hair_color)),
                3 => (b.facial_hair, b.initial_facial_hair, format!("Feature {}", b.facial_hair)),
                4 => (b.skin_color, b.initial_skin_color, format!("Skin {}", b.skin_color)),
                _ => return Ok(MultiValue::new()),
            };
            let cost = if style_id == initial { 0 } else { b.total_cost };
            let is_current = style_id == initial;
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&label)?),
                Value::String(lua.create_string("")?),
                Value::Integer(i64::from(cost)),
                Value::Boolean(is_current),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetBarberShopTotalCost",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(model.wrath_barber_shop.total_cost))
        })?,
    )?;

    lua.globals().set(
        "GetHairCustomization",
        lua.create_function(|lua, ()| Ok(Value::String(lua.create_string("HAIR")?)))?,
    )?;

    lua.globals().set(
        "GetFacialHairCustomization",
        lua.create_function(|lua, ()| Ok(Value::String(lua.create_string("FACIAL_HAIR")?)))?,
    )?;

    lua.globals().set(
        "CanAlterSkin",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_barber_shop.can_alter_skin)
        })?,
    )?;

    lua.globals().set(
        "SetNextBarberShopStyle",
        lua.create_function(|lua, (index, reverse): (Value, Option<Value>)| {
            let Some(idx) = lua.coerce_integer(index)? else {
                return Ok(());
            };
            let rev = reverse.map(|v| truthy(&v)).unwrap_or(false);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let b = &mut model.wrath_barber_shop;
            let step = |val: &mut u32, max: u32| {
                if rev {
                    *val = if *val == 0 { max } else { *val - 1 };
                } else {
                    *val = if *val >= max { 0 } else { *val + 1 };
                }
            };
            match idx {
                1 => step(&mut b.hair_style, 24),
                2 => step(&mut b.hair_color, 15),
                3 => step(&mut b.facial_hair, 15),
                4 if b.can_alter_skin => step(&mut b.skin_color, 15),
                _ => return Ok(()),
            }
            let changed = b.hair_style != b.initial_hair_style
                || b.hair_color != b.initial_hair_color
                || b.facial_hair != b.initial_facial_hair
                || b.skin_color != b.initial_skin_color;
            b.total_cost = if changed { 10_000 } else { 0 };
            Ok(())
        })?,
    )?;

    // ── Gem Socketing (`Blizzard_ItemSocketingUI`, `CMSG_SOCKET_GEMS` `0x347`) ──
    lua.globals().set(
        "CloseSocketInfo",
        lua.create_function(|lua, ()| {
            let was_open = {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let prev = model.wrath_socket.open;
                model.wrath_socket = WrathSocketUiState::default();
                prev
            };
            if was_open {
                super::event::fire_global(lua, "SOCKET_INFO_CLOSE", &[]);
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "AcceptSockets",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !model.wrath_socket.open || model.wrath_socket.item_guid == 0 {
                return Ok(());
            }
            let item_guid = model.wrath_socket.item_guid;
            let mut gem_guids = [0u64; 3];
            for (slot, dest) in model.wrath_socket.sockets.iter().zip(gem_guids.iter_mut()) {
                *dest = slot.new_gem_guid;
            }
            if gem_guids.iter().all(|&g| g == 0) {
                return Ok(());
            }
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::SocketGems {
                        item_guid,
                        gem_guids,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "ClickSocketButton",
        lua.create_function(|lua, id: Value| {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(());
            };
            if !(1..=3).contains(&idx) {
                return Ok(());
            }
            let changed = {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if let Some(slot) = model.wrath_socket.sockets.get_mut((idx - 1) as usize) {
                    if slot.new_gem_guid != 0 {
                        slot.new_gem_guid = 0;
                        slot.new_name.clear();
                        slot.new_icon.clear();
                        slot.new_matches = false;
                        slot.new_link.clear();
                        true
                    } else {
                        false
                    }
                } else {
                    false
                }
            };
            if changed {
                super::event::fire_global(lua, "SOCKET_INFO_UPDATE", &[]);
            }
            Ok(())
        })?,
    )?;

    lua.globals().set(
        "GetSocketItemInfo",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let sk = &model.wrath_socket;
            if !sk.open || sk.item_guid == 0 {
                return Ok(MultiValue::new());
            }
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&sk.item_name)?),
                Value::String(lua.create_string(&sk.item_icon)?),
                Value::Integer(i64::from(sk.item_quality)),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetNumSockets",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_socket.sockets.len() as i64)
        })?,
    )?;

    lua.globals().set(
        "GetSocketTypes",
        lua.create_function(|lua, id: Value| {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(Value::Nil);
            };
            if idx < 1 {
                return Ok(Value::Nil);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            match model.wrath_socket.sockets.get((idx - 1) as usize) {
                Some(slot) => Ok(Value::String(lua.create_string(&slot.color)?)),
                None => Ok(Value::Nil),
            }
        })?,
    )?;

    lua.globals().set(
        "GetExistingSocketInfo",
        lua.create_function(|lua, id: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(slot) = model.wrath_socket.sockets.get((idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            if slot.existing_name.is_empty() {
                return Ok(MultiValue::new());
            }
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&slot.existing_name)?),
                Value::String(lua.create_string(&slot.existing_icon)?),
                Value::Boolean(slot.existing_matches),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetExistingSocketLink",
        lua.create_function(|lua, id: Value| {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(Value::Nil);
            };
            if idx < 1 {
                return Ok(Value::Nil);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(slot) = model.wrath_socket.sockets.get((idx - 1) as usize) else {
                return Ok(Value::Nil);
            };
            if slot.existing_link.is_empty() {
                return Ok(Value::Nil);
            }
            Ok(Value::String(lua.create_string(&slot.existing_link)?))
        })?,
    )?;

    lua.globals().set(
        "GetNewSocketInfo",
        lua.create_function(|lua, id: Value| -> mlua::Result<MultiValue> {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(MultiValue::new());
            };
            if idx < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(slot) = model.wrath_socket.sockets.get((idx - 1) as usize) else {
                return Ok(MultiValue::new());
            };
            if slot.new_gem_guid == 0 {
                return Ok(MultiValue::new());
            }
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&slot.new_name)?),
                Value::String(lua.create_string(&slot.new_icon)?),
                Value::Boolean(slot.new_matches),
            ]))
        })?,
    )?;

    lua.globals().set(
        "GetNewSocketLink",
        lua.create_function(|lua, id: Value| {
            let Some(idx) = lua.coerce_integer(id)? else {
                return Ok(Value::Nil);
            };
            if idx < 1 {
                return Ok(Value::Nil);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(slot) = model.wrath_socket.sockets.get((idx - 1) as usize) else {
                return Ok(Value::Nil);
            };
            if slot.new_link.is_empty() {
                return Ok(Value::Nil);
            }
            Ok(Value::String(lua.create_string(&slot.new_link)?))
        })?,
    )?;

    lua.globals().set(
        "GetSocketItemBoundTradeable",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_socket.bound_tradeable)
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Synchronize World PvP / Battlefield Manager state into the VM and also project slot 0
    /// of `wrath_world_pvp_queues` (`GetWorldPVPQueueStatus(1)`).
    pub fn set_wrath_battlefield_mgr_state(&mut self, state: WrathBattlefieldMgrUiState) -> bool {
        let mut model = self.model_mut();
        if model.wrath_battlefield_mgr.revision == state.revision && state.revision != 0 {
            return false;
        }
        let queue_slot = if state.status.is_empty() || state.status == "none" {
            None
        } else {
            Some(super::model::WrathWorldPvpQueueSlot {
                status: state.status.clone(),
                map_name: (!state.map_name.is_empty()).then(|| state.map_name.clone()),
                queue_id: (state.battle_id != 0).then_some(state.battle_id),
            })
        };
        model.wrath_world_pvp_queues[0] = queue_slot;
        model.wrath_battlefield_mgr = state;
        true
    }

    /// Synchronize Barber Shop server open/result state. Returns stock FrameXML events to fire.
    pub fn set_wrath_barber_shop_state(
        &mut self,
        open: bool,
        can_alter_skin: bool,
        last_result: Option<u32>,
        open_revision: u64,
        result_revision: u64,
    ) -> Vec<&'static str> {
        let mut model = self.model_mut();
        let b = &mut model.wrath_barber_shop;
        let mut events = Vec::new();
        b.can_alter_skin = can_alter_skin;
        if b.open_revision != open_revision && open_revision != 0 {
            b.open_revision = open_revision;
            b.open = open;
            if open {
                b.total_cost = 0;
                events.push("BARBER_SHOP_OPEN");
            }
        }
        if b.result_revision != result_revision && result_revision != 0 {
            b.result_revision = result_revision;
            b.last_result = last_result;
            if last_result == Some(0) {
                b.initial_hair_style = b.hair_style;
                b.initial_hair_color = b.hair_color;
                b.initial_facial_hair = b.facial_hair;
                b.initial_skin_color = b.skin_color;
                b.total_cost = 0;
                events.push("BARBER_SHOP_SUCCESS");
                events.push("BARBER_SHOP_APPEARANCE_APPLIED");
            }
        }
        events
    }

    /// Open or update the item socketing UI session (`Blizzard_ItemSocketingUI`).
    pub fn set_wrath_socket_state(&mut self, state: WrathSocketUiState) {
        self.model_mut().wrath_socket = state;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::UiTarget;

    #[test]
    fn world_pvp_barber_and_socket_natives_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 4);

        assert!(s.set_wrath_battlefield_mgr_state(WrathBattlefieldMgrUiState {
            battle_id: 1,
            zone_id: 4197,
            map_name: "Wintergrasp".into(),
            status: "queued".into(),
            warmup: true,
            in_battle: false,
            accept_time: 0,
            eject_pending: false,
            state: 1,
            wintergrasp_wait_time: Some(300),
            can_queue_wintergrasp: true,
            revision: 1,
        }));
        assert_eq!(s.eval::<i64>("return GetWintergraspWaitTime()").unwrap(), 300);
        assert!(s.eval::<bool>("return CanQueueForWintergrasp()").unwrap());
        let (st, map, qid): (String, Option<String>, Option<i64>) =
            s.eval("return GetWorldPVPQueueStatus(1)").unwrap();
        assert_eq!(st, "queued");
        assert_eq!(map.as_deref(), Some("Wintergrasp"));
        assert_eq!(qid, Some(1));

        let evs = s.set_wrath_barber_shop_state(true, false, None, 1, 0);
        assert_eq!(evs, vec!["BARBER_SHOP_OPEN"]);
        s.run("SetNextBarberShopStyle(1); ApplyBarberShopStyle()").unwrap();
        assert_eq!(s.eval::<i64>("return GetBarberShopTotalCost()").unwrap(), 10_000);
        let evs2 = s.set_wrath_barber_shop_state(true, false, Some(0), 1, 1);
        assert!(evs2.contains(&"BARBER_SHOP_SUCCESS"));

        s.set_wrath_socket_state(WrathSocketUiState {
            open: true,
            item_guid: 0x1000,
            item_name: "Sanctified Helm".into(),
            item_icon: "Interface\\Icons\\INV_Helmet_150".into(),
            item_quality: 4,
            bound_tradeable: false,
            sockets: vec![WrathSocketSlotView {
                color: "Red".into(),
                new_gem_guid: 0x2000,
                new_name: "Bold Cardinal Ruby".into(),
                new_icon: "Interface\\Icons\\inv_jewelcrafting_gem_37".into(),
                new_matches: true,
                new_link: "|cff0070dd|Hitem:40111|h[Bold Cardinal Ruby]|h|r".into(),
                ..Default::default()
            }],
        });
        assert_eq!(s.eval::<i64>("return GetNumSockets()").unwrap(), 1);
        assert_eq!(s.eval::<String>("return GetSocketTypes(1)").unwrap(), "Red");
        s.run("AcceptSockets(); BattlefieldMgrQueueRequest(1); BattlefieldMgrEntryInviteResponse(1, true); BattlefieldMgrExitRequest(1)").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 5);
    }
}
