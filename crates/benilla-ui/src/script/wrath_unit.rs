//! Wrath resource getters over the current unit projection and the existing raw-field owner.

use mlua::{Lua, Value};

use super::{host, unit, Model};

fn power(
    lua: &Lua,
    token: Value,
    kind: Value,
    raw: Option<bool>,
    maximum: bool,
) -> mlua::Result<u32> {
    let token = super::binding_abi::string_arg(
        lua,
        token,
        "Usage: UnitPower(unit [, powerType [, unmodified]])",
    )?;
    let guid = {
        let model = lua.app_data_ref::<Model>().expect("model");
        let Some(unit) = model.unit(&token).or_else(|| model.unit_named(&token)) else {
            return Ok(0);
        };
        unit.guid
    };
    let kind = if matches!(kind, Value::Nil) {
        let Some(active) = host::with_host(lua, |host| host.unit_power_type(guid)).flatten() else {
            return Ok(0);
        };
        active
    } else {
        let kind = lua
            .coerce_number(kind)?
            .filter(|kind| kind.is_finite() && *kind >= 0.0 && *kind <= 6.0)
            .ok_or_else(|| mlua::Error::runtime("Invalid Wrath power type"))?;
        kind as u8
    };
    if let Some(value) = host::with_host(lua, |host| host.unit_power(guid, kind, maximum)).flatten()
    {
        let scale = match kind {
            1 | 6 => 10,
            4 => 1000,
            _ => 1,
        };
        return Ok(if raw.unwrap_or(false) {
            value
        } else {
            value / scale
        });
    }
    // Do not fall back to a retained UI amount after the owner refused a scope/field read.
    // Nor can a rounded display amount reconstruct the unmodified protocol value.
    Ok(0)
}

pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    let globals = lua.globals();
    // `UnitGUID(unit)`: the 16-digit 0x-prefixed guid string the 3.3.5 addon surface expects;
    // nil for a token that names nobody.
    globals.set(
        "UnitGUID",
        lua.create_function(|lua, token: Value| {
            let token = super::binding_abi::string_arg(lua, token, "Usage: UnitGUID(unit)")?;
            // A token resolves through the client state; a name the unit feed carries resolves
            // through its snapshot, as Script_GetGUIDFromToken (0x60abf0) does. A miss is nil.
            let guid = {
                let model = lua.app_data_ref::<Model>().expect("model");
                // A token keeps the resolver's identity, the one `UnitGUID` answers even before a
                // snapshot arrives; text that matches no token falls back to a unit's name.
                match unit::parse_unit_token_for(&token, true) {
                    unit::UnitTokenParse::Unit { base, hops } => {
                        model.unit_guids.resolve_unit(base, hops).unwrap_or(0)
                    }
                    _ => model
                        .unit(&token)
                        .or_else(|| model.unit_named(&token))
                        .map_or(0, |unit| unit.guid),
                }
            };
            if guid == 0 {
                Ok(Value::Nil)
            } else {
                Ok(Value::String(lua.create_string(format!("0x{guid:016X}"))?))
            }
        })?,
    )?;
    globals.set(
        "UnitPower",
        lua.create_function(|lua, (token, kind, raw): (Value, Value, Option<bool>)| {
            power(lua, token, kind, raw, false)
        })?,
    )?;
    globals.set(
        "UnitPowerMax",
        lua.create_function(|lua, (token, kind, raw): (Value, Value, Option<bool>)| {
            power(lua, token, kind, raw, true)
        })?,
    )?;
    globals.set(
        "UnitPowerType",
        lua.create_function(|lua, token: Value| {
            let token = super::binding_abi::string_arg(lua, token, "Usage: UnitPowerType(unit)")?;
            let guid = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model
                    .unit(&token)
                    .or_else(|| model.unit_named(&token))
                    .map_or(0, |unit| unit.guid)
            };
            let kind = host::with_host(lua, |host| host.unit_power_type(guid))
                .flatten()
                .unwrap_or(0);
            let name = match kind {
                0 => "MANA",
                1 => "RAGE",
                2 => "FOCUS",
                3 => "ENERGY",
                4 => "HAPPINESS",
                5 => "RUNES",
                6 => "RUNIC_POWER",
                _ => "MANA",
            };
            Ok((u32::from(kind), name))
        })?,
    )?;
    Ok(())
}

/// `UNIT_FIELD_CHARM`, its low word and its high word.
const UNIT_FIELD_CHARM: u16 = 6;
/// The high word of a vehicle's guid (`HIGHGUID_VEHICLE`).
const VEHICLE_GUID: u32 = 0xF150;
/// `UNIT_FLAG_STUNNED`, `UNIT_FLAG_CONFUSED` and `UNIT_FLAG_FLEEING`.
const UNIT_FLAGS_NO_TELEPORT: u32 = 0x0004_0000 | 0x0040_0000 | 0x0080_0000;
/// `UNIT_FLAG_TAXI_FLIGHT`.
const UNIT_FLAG_TAXI_FLIGHT: u32 = 0x0010_0000;
/// `UNIT_DYNFLAG_TAPPED_BY_ALL_THREAT_LIST`.
const DYNFLAG_TAPPED_BY_ALL: u32 = 0x80;
/// `PLAYER_FLAGS_IN_PVP`, the player's own choice rather than the state it leads to.
const PLAYER_FLAGS_IN_PVP: u32 = 0x200;
/// `VehicleSeatRec::m_flags`: the seat steers the vehicle.
const SEAT_CONTROLS: u32 = 0x800;

/// The guid a unit argument names, 0 for nobody.
fn unit_arg(lua: &Lua, unit: &Value) -> u64 {
    let token = super::binding_abi::optional_string(lua, unit);
    let model = lua.app_data_ref::<Model>().expect("model");
    model
        .wrath_guid(token.as_deref(), false)
        .unwrap_or_default()
}

/// Whether `guid` steers a vehicle: ours by its seat, another's by the vehicle it charms.
fn steers_vehicle(lua: &Lua, guid: u64) -> bool {
    {
        let model = lua.app_data_ref::<Model>().expect("model");
        if guid == model.unit_guids.player {
            return model.vehicle_guid.is_some()
                && model
                    .vehicle_seat_flags
                    .is_some_and(|flags| flags & SEAT_CONTROLS != 0);
        }
    }
    let high = host::with_host(lua, |host| host.unit_field(guid, UNIT_FIELD_CHARM + 1));
    high.flatten()
        .is_some_and(|high| high >> 16 == VEHICLE_GUID)
}

/// The unit, vehicle and PvP verbs the unit menus, the player frame and the chat commands of
/// 3.3.5a call (`ScriptEvents_Scripts.cpp`, `GameUI_Scripts.cpp`).
pub(super) fn install_verbs(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // UnitClassBase("unit") (`0x610040`): the class name and token, one spelling for both sexes.
    g.set(
        "UnitClassBase",
        lua.create_function(|lua, unit: Value| {
            let token =
                super::binding_abi::string_arg(lua, unit, "Usage: UnitClassBase(\"unit\")")?;
            let class = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model
                    .unit(&token)
                    .or_else(|| model.unit_named(&token))
                    .and_then(|unit| unit.class.clone().zip(unit.class_file.clone()))
            };
            Ok(match class {
                Some((name, file)) => (
                    Value::String(lua.create_string(&name)?),
                    Value::String(lua.create_string(&file)?),
                ),
                None => (Value::Nil, Value::Nil),
            })
        })?,
    )?;
    // UnitIsSameServer("unit", "otherUnit") (`0x612670`): 1 unless the two names carry different
    // realms.
    g.set(
        "UnitIsSameServer",
        lua.create_function(|lua, (first, second): (Value, Value)| {
            const USAGE: &str = "Usage: UnitIsSameServer(\"unit\", \"otherUnit\")";
            let first = super::binding_abi::string_arg(lua, first, USAGE)?;
            let second = super::binding_abi::string_arg(lua, second, USAGE)?;
            let model = lua.app_data_ref::<Model>().expect("model");
            let realm = |token: &str| {
                let unit = model.unit(token).or_else(|| model.unit_named(token))?;
                let name = unit.name.as_deref()?;
                Some(
                    name.split_once('-')
                        .map_or("", |(_, realm)| realm)
                        .to_owned(),
                )
            };
            let same = first.eq_ignore_ascii_case(&second)
                || realm(&first)
                    .zip(realm(&second))
                    .is_some_and(|(a, b)| a == b);
            Ok(super::binding_abi::flag(same))
        })?,
    )?;
    // UnitIsTappedByAllThreatList("unit") (`0x611230`).
    g.set(
        "UnitIsTappedByAllThreatList",
        lua.create_function(|lua, unit: Value| {
            let token = super::binding_abi::string_arg(
                lua,
                unit,
                "Usage: UnitIsTappedByAllThreatList(\"unit\")",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model");
            Ok(super::binding_abi::flag(
                model
                    .unit(&token)
                    .or_else(|| model.unit_named(&token))
                    .is_some_and(|unit| unit.dynamic_flags & DYNFLAG_TAPPED_BY_ALL != 0),
            ))
        })?,
    )?;
    // PlayerCanTeleport() (`0x60D8F0`): the summon dialog's Accept button.
    g.set(
        "PlayerCanTeleport",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model");
            Ok(model
                .unit("player")
                .is_none_or(|unit| unit.flags & UNIT_FLAGS_NO_TELEPORT == 0))
        })?,
    )?;

    // UnitControllingVehicle("unit") (`0x613570`) and UnitUsingVehicle("unit") (`0x6134A0`). For
    // another player only the seat that steers shows in the descriptor, so a passenger's reads
    // false; the player's own seat is exact.
    g.set(
        "UnitControllingVehicle",
        lua.create_function(|lua, unit: Value| {
            let guid = unit_arg(lua, &unit);
            Ok(guid != 0 && steers_vehicle(lua, guid))
        })?,
    )?;
    g.set(
        "UnitUsingVehicle",
        lua.create_function(|lua, unit: Value| {
            super::binding_abi::string_arg(lua, unit.clone(), "Usage: UnitUsingVehicle(\"unit\")")?;
            let guid = unit_arg(lua, &unit);
            let seated = {
                let model = lua.app_data_ref::<Model>().expect("model");
                guid == model.unit_guids.player && model.vehicle_guid.is_some()
            };
            Ok(super::binding_abi::flag(
                guid != 0 && (seated || steers_vehicle(lua, guid)),
            ))
        })?,
    )?;
    // UnitVehicleSkin("unit") (`0x6137D0`): the player frame's art for the seat, nothing outside
    // one. Only our own seat is known.
    g.set(
        "UnitVehicleSkin",
        lua.create_function(|lua, unit: Value| {
            let guid = unit_arg(lua, &unit);
            let seat = host::with_host(lua, |host| host.vehicle_seat(guid)).flatten();
            let Some((vehicle, seat)) = seat else {
                return Ok(mlua::MultiValue::new());
            };
            let skin = super::wrath_outbox::table_value(
                lua,
                "VehicleSeatSkin",
                vehicle as usize * 8 + usize::from(seat),
            );
            let name = match skin.map(|skin| skin as u32) {
                Some(0) => "Natural",
                Some(1) => "Mechanical",
                _ => "",
            };
            Ok(mlua::MultiValue::from_vec(vec![Value::String(
                lua.create_string(name)?,
            )]))
        })?,
    )?;
    // VehicleCameraZoomIn and VehicleCameraZoomOut are the camera's own zoom, bound to other keys.
    for (name, camera) in [
        ("VehicleCameraZoomIn", "CameraZoomIn"),
        ("VehicleCameraZoomOut", "CameraZoomOut"),
    ] {
        g.set(name, g.get::<Value>(camera)?)?;
    }

    // Dismount() (`0x51D170`): `CMSG_CANCEL_MOUNT_AURA`, not while dead or on a taxi.
    g.set(
        "Dismount",
        lua.create_function(|lua, ()| {
            let refused = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model.unit("player").is_none_or(|unit| {
                    unit.dead || unit.ghost || unit.flags & UNIT_FLAG_TAXI_FLIGHT != 0
                })
            };
            if !refused {
                super::wrath_outbox::send(
                    lua,
                    super::wrath_outbox::CMSG_CANCEL_MOUNT_AURA,
                    Vec::new(),
                );
            }
            Ok(())
        })?,
    )?;

    // GetPVPDesired() (`0x51BCA0`) and SetPVP(on) (`0x5168B0`): the menu's two PvP choices.
    g.set(
        "GetPVPDesired",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model");
            Ok(i64::from(model.unit("player").is_some_and(|unit| {
                unit.player_flags & PLAYER_FLAGS_IN_PVP != 0
            })))
        })?,
    )?;
    g.set(
        "SetPVP",
        lua.create_function(|lua, on: Option<Value>| {
            let on = super::binding_abi::bool_or_default(on.as_ref(), false);
            super::wrath_outbox::send(
                lua,
                super::wrath_outbox::CMSG_TOGGLE_PVP,
                vec![u8::from(on)],
            );
            Ok(())
        })?,
    )?;
    // ReportPlayerIsPVPAFK("unit") (`0x612D50`): a group member other than us.
    g.set(
        "ReportPlayerIsPVPAFK",
        lua.create_function(|lua, unit: Value| {
            let token =
                super::binding_abi::string_arg(lua, unit, "Usage: ReportPlayerIsPVPAFK(\"unit\")")?;
            let guid = {
                let model = lua.app_data_ref::<Model>().expect("model");
                model
                    .wrath_guid(Some(&token), false)
                    .filter(|&guid| guid != 0 && guid != model.unit_guids.player)
                    .filter(|&guid| model.group_rows().any(|(held, _)| held == guid))
            };
            let Some(guid) = guid else {
                return Ok(());
            };
            super::wrath_outbox::send(
                lua,
                super::wrath_outbox::CMSG_REPORT_PVP_PLAYER_AFK,
                guid.to_le_bytes().to_vec(),
            );
            if let Some(line) = crate::strings::global(lua, "REPORT_PVP_AFK_SENT") {
                super::tick::show_chat_line_into(lua, "REPORT_PVP_AFK_SENT", line);
            }
            Ok(())
        })?,
    )?;
    // HearthAndResurrectFromArea() (`0x54C7A0`): the battlefield's leave button in an open zone.
    g.set(
        "HearthAndResurrectFromArea",
        lua.create_function(|lua, ()| {
            super::wrath_outbox::send(
                lua,
                super::wrath_outbox::CMSG_HEARTH_AND_RESURRECT,
                Vec::new(),
            );
            Ok(())
        })?,
    )?;
    // IsSubZonePVPPOI() (`0x5167E0`) and CanQueueForWintergrasp() (`0x543600`).
    g.set(
        "IsSubZonePVPPOI",
        lua.create_function(|lua, ()| {
            Ok(super::binding_abi::flag(super::wrath_outbox::facts(
                lua,
                |facts| facts.subzone_pvp_poi,
            )))
        })?,
    )?;
    g.set(
        "CanQueueForWintergrasp",
        lua.create_function(|lua, ()| {
            Ok(super::binding_abi::flag(super::wrath_outbox::facts(
                lua,
                |facts| facts.wintergrasp_queue,
            )))
        })?,
    )?;

    // SendSystemMessage("message") (`0x50D8A0`): a system line of our own chat, sent to nobody.
    g.set(
        "SendSystemMessage",
        lua.create_function(|lua, text: Value| {
            let text =
                super::binding_abi::string_arg(lua, text, "Usage: SendSystemMessage(\"message\")")?;
            super::tick::show_chat_line_into(lua, "", text);
            Ok(())
        })?,
    )?;
    // strlenutf8("text") (`0x817C70`): characters, not bytes.
    g.set(
        "strlenutf8",
        lua.create_function(|lua, text: Value| {
            let text = lua
                .coerce_string(text)
                .ok()
                .flatten()
                .ok_or_else(|| mlua::Error::runtime("Usage: strlenutf8(string)"))?;
            let bytes = text.as_bytes();
            Ok(bytes.iter().filter(|&&byte| byte & 0xC0 != 0x80).count() as i64)
        })?,
    )?;
    // GetCoinText(copper [, separator]) (`0x510C60`): the parts that are not zero.
    g.set(
        "GetCoinText",
        lua.create_function(|lua, (amount, separator): (Value, Option<Value>)| {
            let amount = super::binding_abi::index_arg32(
                lua,
                amount,
                "Usage: GetCoinText(amount [,separator])",
            )?;
            let separator = separator
                .and_then(|text| super::binding_abi::optional_string(lua, &text))
                .unwrap_or_else(|| ", ".to_string());
            let parts: Vec<String> = [
                ("GOLD_AMOUNT", amount / 10_000),
                ("SILVER_AMOUNT", amount / 100 % 100),
                ("COPPER_AMOUNT", amount % 100),
            ]
            .into_iter()
            .filter(|&(_, count)| count != 0)
            .filter_map(|(key, count)| {
                let template = crate::strings::global(lua, key)?;
                Some(crate::strings::fill(
                    &template,
                    &[crate::strings::Arg::D(i64::from(count))],
                ))
            })
            .collect();
            Ok(parts.join(&separator))
        })?,
    )?;
    Ok(())
}
