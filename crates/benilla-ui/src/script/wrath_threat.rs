//! 3.3.5a Threat / Aggro UI state and Lua bindings (`UnitThreatSituation`,
//! `UnitDetailedThreatSituation`, `GetThreatStatusColor`).
//!
//! Installed in-game for `UiTarget::Wrath335` after `unit::install` and `wrath_world::install`
//! so live threat tables from `SMSG_HIGHEST_THREAT_UPDATE` (`0x482`), `SMSG_THREAT_UPDATE`
//! (`0x483`), `SMSG_THREAT_REMOVE` (`0x484`), and `SMSG_THREAT_CLEAR` (`0x485`) supersede the
//! empty fallbacks while keeping the 1.12 donor surface untouched.

use std::collections::HashMap;

use mlua::{Lua, MultiValue, Value};

use super::model::Model;
use super::UiScript;

/// One hostile mob's projected threat table on [`WrathThreatUiState`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathMobThreatView {
    pub highest_target_guid: u64,
    /// `(target_guid, threat_value)` pairs.
    pub entries: Vec<(u64, u32)>,
}

/// VM-side 3.3.5a threat table cache on [`Model`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WrathThreatUiState {
    pub mobs: HashMap<u64, WrathMobThreatView>,
    pub revision: u64,
}

/// Computed 3.3.5a detailed threat tuple for `(unit_guid, mob_guid)`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DetailedThreat {
    pub is_tanking: bool,
    /// `0` = low threat, `1` = over-tank threat (not tanking), `2` = insecurely tanking, `3` = securely tanking.
    pub status: u8,
    pub scaled_pct: f64,
    pub raw_pct: f64,
    pub threat_value: u32,
}

/// Compute 3.3.5a threat status & percentages for `unit_guid` against `mob`.
pub fn compute_detailed_threat(unit_guid: u64, mob: &WrathMobThreatView) -> Option<DetailedThreat> {
    if unit_guid == 0 {
        return None;
    }
    let my_threat = mob
        .entries
        .iter()
        .find(|&&(g, _)| g == unit_guid)
        .map(|&(_, v)| v)?;

    let highest_guid = mob.highest_target_guid;
    let is_tanking = highest_guid != 0 && highest_guid == unit_guid;

    let tank_threat = if highest_guid != 0 {
        mob.entries
            .iter()
            .find(|&&(g, _)| g == highest_guid)
            .map(|&(_, v)| v)
            .unwrap_or(0)
    } else {
        mob.entries.iter().map(|&(_, v)| v).max().unwrap_or(0)
    };

    let raw_pct = if tank_threat == 0 {
        if is_tanking { 100.0 } else { 0.0 }
    } else {
        (f64::from(my_threat) / f64::from(tank_threat)) * 100.0
    };
    let scaled_pct = if is_tanking {
        100.0
    } else {
        raw_pct.min(100.0)
    };

    let status = if is_tanking {
        let other_highest = mob
            .entries
            .iter()
            .filter(|&&(g, _)| g != unit_guid)
            .map(|&(_, v)| v)
            .max()
            .unwrap_or(0);
        // 3.3.5a: status 2 (insecurely tanking) when another unit has reached or exceeded the
        // tank's threat (within aggro pull window), status 3 (securely tanking) otherwise.
        if other_highest > 0 && other_highest >= my_threat {
            2
        } else {
            3
        }
    } else if tank_threat > 0 && my_threat >= tank_threat {
        1
    } else {
        0
    };

    Some(DetailedThreat {
        is_tanking,
        status,
        scaled_pct,
        raw_pct,
        threat_value: my_threat,
    })
}

/// Highest threat status (`0..=3`) for `unit_guid` across all tracked mobs.
pub fn max_threat_situation(unit_guid: u64, state: &WrathThreatUiState) -> Option<u8> {
    if unit_guid == 0 {
        return None;
    }
    state
        .mobs
        .values()
        .filter_map(|mob| compute_detailed_threat(unit_guid, mob).map(|d| d.status))
        .max()
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // `UnitThreatSituation(unit [, mob])` (`UnitFrame.lua:434`, `0x613a80`):
    // returns `0..=3` when `unit` is on `mob`'s threat list (or max across all mobs if `mob`
    // is omitted), or `nil` when not on any threat list.
    g.set(
        "UnitThreatSituation",
        lua.create_function(|lua, args: MultiValue| {
            let Some(unit_val) = args.iter().next().cloned() else {
                return Ok(Value::Nil);
            };
            let Some(unit_str) = lua.coerce_string(unit_val)? else {
                return Ok(Value::Nil);
            };
            let mob_str = match args.get(1) {
                Some(v) if !matches!(v, Value::Nil) => {
                    lua.coerce_string(v.clone())?.map(|s| s.to_string_lossy())
                }
                _ => None,
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(unit_guid) = model
                .unit_guids
                .resolve(&unit_str.to_string_lossy())
                .ok()
                .flatten()
            else {
                return Ok(Value::Nil);
            };
            let status = if let Some(mob_token) = mob_str {
                let Some(mob_guid) = model.unit_guids.resolve(&mob_token).ok().flatten() else {
                    return Ok(Value::Nil);
                };
                model
                    .wrath_threat
                    .mobs
                    .get(&mob_guid)
                    .and_then(|m| compute_detailed_threat(unit_guid, m))
                    .map(|d| d.status)
            } else {
                max_threat_situation(unit_guid, &model.wrath_threat)
            };
            match status {
                Some(s) => Ok(Value::Integer(i64::from(s))),
                None => Ok(Value::Nil),
            }
        })?,
    )?;

    // `UnitDetailedThreatSituation(unit [, mob])` (`0x613b40`):
    // returns `(isTanking, status, scaledPercent, rawPercent, threatValue)` when `unit` has
    // threat on `mob` (or highest-status mob if `mob` omitted), or empty `MultiValue` otherwise.
    g.set(
        "UnitDetailedThreatSituation",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<MultiValue> {
            let unit = args.iter().next().cloned().unwrap_or(Value::Nil);
            let unit = super::binding_abi::string_arg(
                lua,
                unit,
                r#"Usage: UnitDetailedThreatSituation("unit" [, "mob"])"#,
            )?;
            let mob = match args.get(1) {
                Some(v) if !matches!(v, Value::Nil) => Some(super::binding_abi::string_arg(
                    lua,
                    v.clone(),
                    r#"Usage: UnitDetailedThreatSituation("unit" [, "mob"])"#,
                )?),
                _ => None,
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(unit_guid) = model.unit_guids.resolve(&unit).ok().flatten() else {
                return Ok(MultiValue::new());
            };
            let detail = if let Some(mob_token) = mob {
                let Some(mob_guid) = model.unit_guids.resolve(&mob_token).ok().flatten() else {
                    return Ok(MultiValue::new());
                };
                model
                    .wrath_threat
                    .mobs
                    .get(&mob_guid)
                    .and_then(|m| compute_detailed_threat(unit_guid, m))
            } else {
                model
                    .wrath_threat
                    .mobs
                    .values()
                    .filter_map(|m| compute_detailed_threat(unit_guid, m))
                    .max_by_key(|d| (d.status, d.threat_value))
            };
            let Some(d) = detail else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(d.is_tanking),
                Value::Integer(i64::from(d.status)),
                Value::Number(d.scaled_pct),
                Value::Number(d.raw_pct),
                Value::Integer(i64::from(d.threat_value)),
            ]))
        })?,
    )?;

    // `GetThreatStatusColor(status)` (`UnitFrame.lua` / `Script_GetThreatStatusColor`):
    // returns `(r, g, b)` for statuses `0..=3`.
    g.set(
        "GetThreatStatusColor",
        lua.create_function(|lua, status: Value| {
            let code = lua.coerce_integer(status)?.unwrap_or(0);
            let (r, g, b) = match code {
                1 => (1.0_f64, 1.0_f64, 0.47_f64),
                2 => (1.0_f64, 0.6_f64, 0.0_f64),
                3 => (1.0_f64, 0.0_f64, 0.0_f64),
                _ => (0.69_f64, 0.69_f64, 0.69_f64),
            };
            Ok((r, g, b))
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Synchronize projected 3.3.5a threat tables into the VM model. Returns `true` when
    /// `revision` changed.
    pub fn set_wrath_threat_state(
        &mut self,
        mobs: HashMap<u64, WrathMobThreatView>,
        revision: u64,
    ) -> bool {
        let mut model = self.model_mut();
        if model.wrath_threat.revision == revision && revision != 0 {
            return false;
        }
        model.wrath_threat.mobs = mobs;
        model.wrath_threat.revision = revision;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::{UiTarget, UnitGuids};

    #[test]
    fn wrath_threat_situation_detailed_and_colors_compute_accurately() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let tank = 0x101u64;
        let dps = 0x202u64;
        let mob = 0xF130_0042u64;
        s.set_unit_guids(&UnitGuids {
            player: tank,
            target: mob,
            wrath: true,
            party: [dps, 0, 0, 0],
            ..UnitGuids::default()
        });

        let mut mobs = HashMap::new();
        mobs.insert(
            mob,
            WrathMobThreatView {
                highest_target_guid: tank,
                entries: vec![(tank, 10_000), (dps, 8_000)],
            },
        );
        assert!(s.set_wrath_threat_state(mobs, 1));

        // Tank is securely tanking (status 3), party1 is low threat (status 0).
        assert_eq!(
            s.eval::<i64>("return UnitThreatSituation('player', 'target')")
                .unwrap(),
            3
        );
        assert_eq!(
            s.eval::<i64>("return UnitThreatSituation('player')")
                .unwrap(),
            3
        );
        assert_eq!(
            s.eval::<i64>("return UnitThreatSituation('party1', 'target')")
                .unwrap(),
            0
        );
        let (is_tanking, status, scaled, raw, val): (bool, i64, f64, f64, i64) = s
            .eval("return UnitDetailedThreatSituation('party1', 'target')")
            .unwrap();
        assert!(!is_tanking);
        assert_eq!(status, 0);
        assert!((scaled - 80.0).abs() < 1e-6);
        assert!((raw - 80.0).abs() < 1e-6);
        assert_eq!(val, 8_000);

        // DPS overtakes tank threat while tank still holds aggro -> tank = 2, dps = 1.
        let mut mobs2 = HashMap::new();
        mobs2.insert(
            mob,
            WrathMobThreatView {
                highest_target_guid: tank,
                entries: vec![(tank, 10_000), (dps, 10_500)],
            },
        );
        assert!(s.set_wrath_threat_state(mobs2, 2));
        assert_eq!(
            s.eval::<i64>("return UnitThreatSituation('player', 'target')")
                .unwrap(),
            2
        );
        assert_eq!(
            s.eval::<i64>("return UnitThreatSituation('party1', 'target')")
                .unwrap(),
            1
        );

        let (r, g, b): (f64, f64, f64) = s.eval("return GetThreatStatusColor(3)").unwrap();
        assert_eq!((r, g, b), (1.0, 0.0, 0.0));
        assert!(s.eval::<bool>("return pcall(UnitDetailedThreatSituation) == false").unwrap());
    }
}
