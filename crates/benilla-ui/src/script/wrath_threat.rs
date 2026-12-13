//! The 3.3.5 threat natives, answered by the host's threat owner (`CallHost::threat_situation`,
//! `CallHost::unit_threat`). Reference: `wowdecomp-reference` `ScriptEvents_Scripts.cpp`,
//! `Script_UnitThreatSituation` (`0x613a60`) and `Script_UnitDetailedThreatSituation`
//! (`0x613b40`). With no host lent, or no threat owner behind it, both answer nothing, the
//! client's answer for a unit on no list.

use mlua::{Lua, MultiValue, Value};

use super::{host, Model};

/// `CalculateThreat` (`0x7374c0`) for one victim on one unit's list, as the host reads it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WrathThreatReading {
    /// The client's entry status: 0 off the list, 1 below the top, 2 over the top without being
    /// it, 3 the top while contested, 4 the top alone. Lua sees `status - 1`.
    pub status: u8,
    /// Whether the victim is the unit's current top (`m_highestThreatGuid`).
    pub tanking: bool,
    /// The range-scaled percent: 100 for the top, the raw percent over 1.1 inside melee range and
    /// over 1.3 outside it.
    pub scaled_percent: f32,
    /// `m_percent`: threat as a percentage of the top's, capped at 250; 255 before any rescale.
    pub raw_percent: u8,
    /// The wire threat, the server's float threat times 100.
    pub threat: i32,
}

const SITUATION_USAGE: &str = r#"Usage: UnitThreatSituation("unit" [, "mob"])"#;
const DETAILED_USAGE: &str = r#"Usage: UnitDetailedThreatSituation("unit" [, "mob"])"#;

/// `Script_GetGUIDFromToken` with `defaultToTarget` false: a missing, empty or unknown token is
/// the usage error; a known token naming nobody is `None`.
fn guid_from_token(
    lua: &Lua,
    value: Option<&Value>,
    usage: &'static str,
) -> mlua::Result<Option<u64>> {
    let Some(token) = value.and_then(|value| super::binding_abi::optional_string(lua, value))
    else {
        return Err(mlua::Error::runtime(usage));
    };
    if token.is_empty() {
        return Err(mlua::Error::runtime(usage));
    }
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    model
        .unit_guids
        .guid_of(&token)
        .map(|guid| guid.filter(|&guid| guid != 0))
        .map_err(|_| mlua::Error::runtime(usage))
}

/// `UnitThreatSituation(unit [, mob])` (`0x613a60`): with a mob, the unit's status on that mob's
/// list; without, the highest over every list holding the unit (`GetThreatSituation`). 0..3, or
/// nothing at status 0.
pub(super) fn unit_threat_situation(lua: &Lua, args: MultiValue) -> mlua::Result<MultiValue> {
    let Some(unit) = guid_from_token(lua, args.front(), SITUATION_USAGE)? else {
        return Ok(MultiValue::new());
    };
    // `lua_isstring`: a string or a number names the mob.
    let mob = match args.get(1) {
        Some(value @ (Value::String(_) | Value::Integer(_) | Value::Number(_))) => {
            Some(guid_from_token(lua, Some(value), SITUATION_USAGE)?)
        }
        _ => None,
    };
    let status = match mob {
        Some(None) => 0,
        Some(Some(mob)) => host::with_host(lua, |host| host.unit_threat(unit, mob))
            .flatten()
            .map_or(0, |reading| reading.status),
        None => host::with_host(lua, |host| host.threat_situation(unit))
            .flatten()
            .unwrap_or(0),
    };
    if status == 0 {
        return Ok(MultiValue::new());
    }
    Ok(MultiValue::from_vec(vec![Value::Integer(i64::from(
        status - 1,
    ))]))
}

/// `IsThreatWarningEnabled()` (`Script_IsThreatWarningEnabled`, `GameUI_Scripts.cpp`,
/// `0x517d30`): 1 while the host's warning gate is on, nil otherwise, as with no host lent.
pub(super) fn is_threat_warning_enabled(lua: &Lua, _: MultiValue) -> mlua::Result<Value> {
    Ok(
        if host::with_host(lua, |host| host.threat_warning_enabled()).flatten() == Some(true) {
            Value::Number(1.0)
        } else {
            Value::Nil
        },
    )
}

/// The client's colour for each entry status, off the list first (`s_threatStatusColors`,
/// `Tooltip.cpp`).
const STATUS_COLORS: [u32; 5] = [0xFF_FFFF, 0xB0_B0B0, 0xFF_FF77, 0xFF_9900, 0xFF_0000];

/// `GetThreatStatusColor(status)` (`Script_GetThreatStatusColor`, `GameUI_Scripts.cpp`,
/// `0x511fe0`): the red, green and blue of a Lua status (0..3), white for -1. A status past the
/// table takes 0's, as does a missing one, which reads as the number 0.
pub(super) fn get_threat_status_color(
    lua: &Lua,
    args: MultiValue,
) -> mlua::Result<(f64, f64, f64)> {
    let status = super::binding_abi::coerced_number(lua, args.front().cloned()) + 1.0;
    let color = usize::try_from(status as i64)
        .ok()
        .and_then(|status| STATUS_COLORS.get(status))
        .copied()
        .unwrap_or(STATUS_COLORS[1]);
    let part = |shift: u32| f64::from((color >> shift) & 0xFF) / 255.0;
    Ok((part(16), part(8), part(0)))
}

/// `UnitDetailedThreatSituation(unit, mob)` (`0x613b40`): `isTanking` (1 or nil), the status
/// (0..3), the scaled percent, the raw percent and the threat value; nothing when the mob holds
/// no list or the unit is not on it.
pub(super) fn unit_detailed_threat_situation(
    lua: &Lua,
    args: MultiValue,
) -> mlua::Result<MultiValue> {
    let unit = guid_from_token(lua, args.front(), DETAILED_USAGE)?;
    let mob = guid_from_token(lua, args.get(1), DETAILED_USAGE)?;
    let (Some(unit), Some(mob)) = (unit, mob) else {
        return Ok(MultiValue::new());
    };
    let Some(reading) = host::with_host(lua, |host| host.unit_threat(unit, mob))
        .flatten()
        .filter(|reading| reading.status != 0)
    else {
        return Ok(MultiValue::new());
    };
    Ok(MultiValue::from_vec(vec![
        if reading.tanking {
            Value::Number(1.0)
        } else {
            Value::Nil
        },
        Value::Integer(i64::from(reading.status - 1)),
        Value::Number(f64::from(reading.scaled_percent)),
        Value::Integer(i64::from(reading.raw_percent)),
        Value::Integer(i64::from(reading.threat)),
    ]))
}

#[cfg(test)]
mod tests {
    use super::super::{CallHost, CallTail, ScriptCall, UiScript, UiTarget, UnitGuids};
    use super::WrathThreatReading;

    const TANK: u64 = 0x101;
    const MOB: u64 = 0xF130_0000_0000_0042;

    /// One mob whose list has the tank at the top, contested (client status 3).
    struct OneList;

    impl CallHost for OneList {
        fn threat_situation(&mut self, victim: u64) -> Option<u8> {
            Some(if victim == TANK { 3 } else { 0 })
        }

        fn unit_threat(&mut self, victim: u64, unit: u64) -> Option<WrathThreatReading> {
            (unit == MOB).then_some(WrathThreatReading {
                status: if victim == TANK { 3 } else { 0 },
                tanking: victim == TANK,
                scaled_percent: 100.0,
                raw_percent: 255,
                threat: 12_345,
            })
        }

        fn threat_warning_enabled(&mut self) -> Option<bool> {
            Some(true)
        }

        fn apply(&mut self, _: &mut UiScript, _: ScriptCall) -> Option<CallTail> {
            None
        }
    }

    #[test]
    fn a_threat_status_has_the_clients_colour() {
        let s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let color = |args: &str| {
            let (r, g, b) = s
                .eval::<(f64, f64, f64)>(&format!("return GetThreatStatusColor({args})"))
                .unwrap();
            [r, g, b].map(|part| (part * 255.0).round() as u8)
        };
        assert_eq!(color("0"), [0xB0, 0xB0, 0xB0]);
        assert_eq!(color("1"), [0xFF, 0xFF, 0x77]);
        assert_eq!(color("2"), [0xFF, 0x99, 0x00]);
        assert_eq!(color("3"), [0xFF, 0x00, 0x00]);
        assert_eq!(color("-1"), [0xFF, 0xFF, 0xFF]);
        // No status, and those outside the table.
        for args in ["", "nil", "4", "-5"] {
            assert_eq!(color(args), [0xB0, 0xB0, 0xB0], "{args}");
        }
    }

    #[test]
    fn the_natives_answer_from_the_hosts_threat_lists() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_unit_guids(&UnitGuids {
            player: TANK,
            target: MOB,
            wrath: true,
            ..UnitGuids::default()
        });
        // No host lent: the answer for a unit on no list, and the gate off.
        assert_eq!(
            s.eval::<Option<i64>>("return UnitThreatSituation('player')")
                .unwrap(),
            None
        );
        assert_eq!(
            s.eval::<Option<f64>>("return IsThreatWarningEnabled()")
                .unwrap(),
            None
        );

        let mut host = OneList;
        s.hosted(&mut host, |s| {
            assert_eq!(
                s.eval::<Option<f64>>("return IsThreatWarningEnabled()")
                    .unwrap(),
                Some(1.0)
            );
            assert_eq!(
                s.eval::<i64>("return UnitThreatSituation('player')")
                    .unwrap(),
                2
            );
            assert_eq!(
                s.eval::<i64>("return UnitThreatSituation('player', 'target')")
                    .unwrap(),
                2
            );
            // `focus` names nobody: nothing, not an error.
            assert_eq!(
                s.eval::<Option<i64>>("return UnitThreatSituation('focus')")
                    .unwrap(),
                None
            );
            assert_eq!(
                s.eval::<(Option<f64>, i64, f64, i64, i64)>(
                    "return UnitDetailedThreatSituation('player', 'target')"
                )
                .unwrap(),
                (Some(1.0), 2, 100.0, 255, 12_345)
            );
            // The mob is not on its own list.
            assert_eq!(
                s.eval::<Option<i64>>(
                    "return select('#', UnitDetailedThreatSituation('target', 'target'))"
                )
                .unwrap(),
                Some(0)
            );
            // The reference reads both tokens: a missing mob is the usage error.
            assert!(s
                .eval::<()>("UnitDetailedThreatSituation('player')")
                .is_err());
        });
    }
}
