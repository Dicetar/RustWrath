//! 3.3.5a Boss Encounter unit frames (`SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` `0x214`) and
//! Instance Lockout Warning (`SMSG_INSTANCE_LOCK_WARNING_QUERY` `0x147` /
//! `CMSG_INSTANCE_LOCK_RESPONSE` `0x13F`) UI state and Lua bindings.
//!
//! Installed in-game for `UiTarget::Wrath335` (`IsEncounterInProgress`,
//! `GetInstanceLockTimeRemaining`, `GetInstanceLockTimeRemainingEncounter`,
//! `RespondInstanceLock`) without touching the 1.12 donor surface.

use mlua::{Lua, MultiValue, Value};

use super::model::{Model, WrathScopedCommand};
use super::UiScript;

/// One active encounter objective pushed by `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct WrathEncounterObjectiveView {
    pub objective_id: u8,
    pub value: u8,
}

/// Pending instance lockout warning state projected from `SMSG_INSTANCE_LOCK_WARNING_QUERY`
/// (`0x147`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct WrathInstanceLockView {
    pub active: bool,
    /// UI clock (`GetTime()`) instant when the pending lock warning expires.
    pub expires_at: f64,
    /// Bitmask of completed encounters in the bound instance.
    pub completed_encounter_mask: u32,
    /// Whether the instance save is already locked (versus pending bind).
    pub locked: bool,
    pub revision: u64,
}

/// VM-side 3.3.5a boss encounter & instance lockout cache on [`Model`].
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathEncounterUiState {
    pub boss_guids: [u64; 4],
    pub objectives: Vec<WrathEncounterObjectiveView>,
    pub active_timers: Vec<u8>,
    pub encounter_revision: u64,
    pub instance_lock: WrathInstanceLockView,
}

fn value_as_bool(v: Option<&Value>) -> bool {
    match v {
        None | Some(Value::Nil) | Some(Value::Boolean(false)) => false,
        Some(Value::Integer(0)) => false,
        Some(Value::Number(n)) if *n == 0.0 => false,
        _ => true,
    }
}

fn value_as_i64(v: Option<&Value>) -> Option<i64> {
    match v {
        Some(Value::Integer(n)) => Some(*n),
        Some(Value::Number(n)) => Some(*n as i64),
        Some(Value::String(s)) => s.to_string_lossy().trim().parse::<i64>().ok(),
        _ => None,
    }
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // `IsEncounterInProgress()` (`Unit_C` / `BossTargetFrame.lua`): true when any `boss1..boss4`
    // encounter slot holds a live boss unit GUID.
    g.set(
        "IsEncounterInProgress",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let in_progress = model
                .wrath_encounter
                .boss_guids
                .iter()
                .any(|&guid| guid != 0)
                || model.unit_guids.boss.iter().any(|&guid| guid != 0);
            Ok(in_progress)
        })?,
    )?;

    // `GetInstanceLockTimeRemaining()` (`StaticPopup.lua` `INSTANCE_LOCK` / `INSTANCE_LOCK_TIMER`):
    // returns `(secondsRemaining, totalEncounters, completedEncounters)`.
    g.set(
        "GetInstanceLockTimeRemaining",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lock = model.wrath_encounter.instance_lock;
            if !lock.active {
                return Ok(MultiValue::from_vec(vec![
                    Value::Number(0.0),
                    Value::Integer(0),
                    Value::Integer(0),
                ]));
            }
            let remaining = (lock.expires_at - model.now).max(0.0);
            let completed = i64::from(lock.completed_encounter_mask.count_ones());
            let total = if lock.completed_encounter_mask == 0 {
                0
            } else {
                i64::from(32 - lock.completed_encounter_mask.leading_zeros()).max(completed)
            };
            Ok(MultiValue::from_vec(vec![
                Value::Number(remaining),
                Value::Integer(total),
                Value::Integer(completed),
            ]))
        })?,
    )?;

    // `GetInstanceLockTimeRemainingEncounter(index)` (`StaticPopup.lua`):
    // returns `(encounterName, texture, isKilled)` for 1-based bit `index` in the completed mask.
    g.set(
        "GetInstanceLockTimeRemainingEncounter",
        lua.create_function(|lua, args: MultiValue| {
            let Some(index) = value_as_i64(args.front()) else {
                return Ok(MultiValue::new());
            };
            if !(1..=32).contains(&index) {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lock = model.wrath_encounter.instance_lock;
            if !lock.active {
                return Ok(MultiValue::new());
            }
            let bit = 1u32 << ((index - 1) as u32);
            let is_killed = (lock.completed_encounter_mask & bit) != 0;
            let name = format!("Encounter {index}");
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&name)?),
                Value::Nil,
                Value::Boolean(is_killed),
            ]))
        })?,
    )?;

    // `RespondInstanceLock(accept)` (`StaticPopup.lua`): sends `CMSG_INSTANCE_LOCK_RESPONSE`
    // (`0x13F`) and closes the local pending prompt.
    g.set(
        "RespondInstanceLock",
        lua.create_function(|lua, args: MultiValue| {
            let accept = value_as_bool(args.front());
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_encounter.instance_lock.active = false;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::RespondInstanceLock {
                        accept,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Update the VM's 3.3.5a encounter unit-frame snapshot. Returns `true` when the revision
    /// advanced so the feed fires `INSTANCE_ENCOUNTER_ENGAGE_UNIT`.
    pub fn set_wrath_encounter_state(
        &mut self,
        boss_guids: [u64; 4],
        objectives: Vec<WrathEncounterObjectiveView>,
        active_timers: Vec<u8>,
        revision: u64,
    ) -> bool {
        let mut model = self.model_mut();
        if model.wrath_encounter.encounter_revision == revision
            && model.wrath_encounter.boss_guids == boss_guids
            && model.wrath_encounter.objectives == objectives
            && model.wrath_encounter.active_timers == active_timers
        {
            return false;
        }
        model.wrath_encounter.boss_guids = boss_guids;
        model.wrath_encounter.objectives = objectives;
        model.wrath_encounter.active_timers = active_timers;
        model.wrath_encounter.encounter_revision = revision;
        true
    }

    /// Update the VM's pending instance lockout warning snapshot.
    ///
    /// Returns `Some(true)` on a newly active lock (`INSTANCE_LOCK_START`), `Some(false)` when a
    /// previously active lock clears (`INSTANCE_LOCK_STOP`), or `None` when unchanged.
    pub fn set_wrath_instance_lock(&mut self, lock: WrathInstanceLockView) -> Option<bool> {
        let mut model = self.model_mut();
        let prev = model.wrath_encounter.instance_lock;
        if prev.revision == lock.revision && prev.active == lock.active {
            return None;
        }
        model.wrath_encounter.instance_lock = lock;
        if lock.active {
            Some(true)
        } else if prev.active {
            Some(false)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::UiTarget;

    #[test]
    fn encounter_progress_and_instance_lock_natives_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(11, 22);
        assert!(!s.eval::<bool>("return IsEncounterInProgress()").unwrap());

        let boss = 0xF130_008F_6300_0001u64;
        assert!(s.set_wrath_encounter_state([boss, 0, 0, 0], vec![], vec![], 1));
        assert!(s.eval::<bool>("return IsEncounterInProgress()").unwrap());

        assert!(s.set_wrath_encounter_state([0; 4], vec![], vec![], 2));
        assert!(!s.eval::<bool>("return IsEncounterInProgress()").unwrap());

        assert_eq!(
            s.set_wrath_instance_lock(WrathInstanceLockView {
                active: true,
                expires_at: 60.0,
                completed_encounter_mask: 0b0101,
                locked: false,
                revision: 1,
            }),
            Some(true)
        );
        let (rem, total, done): (f64, i64, i64) = s
            .eval("return GetInstanceLockTimeRemaining()")
            .unwrap();
        assert!((rem - 60.0).abs() < 0.01);
        assert_eq!(total, 3);
        assert_eq!(done, 2);

        let (name1, killed1): (String, bool) = s
            .eval("local n, _, k = GetInstanceLockTimeRemainingEncounter(1) return n, k")
            .unwrap();
        assert_eq!(name1, "Encounter 1");
        assert!(killed1);
        let killed2: bool = s
            .eval("local _, _, k = GetInstanceLockTimeRemainingEncounter(2) return k")
            .unwrap();
        assert!(!killed2);

        s.run("RespondInstanceLock(true)").unwrap();
        s.run("RemoveGlyphFromSocket(4)").unwrap();

        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(
            cmds,
            vec![
                WrathScopedCommand::RespondInstanceLock {
                    accept: true,
                    session_epoch: 11,
                    world_generation: 22,
                },
                WrathScopedCommand::RemoveGlyph {
                    glyph_slot: 3,
                    session_epoch: 11,
                    world_generation: 22,
                },
            ]
        );
        let (rem_after, _, _): (f64, i64, i64) = s
            .eval("return GetInstanceLockTimeRemaining()")
            .unwrap();
        assert_eq!(rem_after, 0.0);
    }
}
