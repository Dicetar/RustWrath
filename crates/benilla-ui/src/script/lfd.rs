//! The 3.3.5 Dungeon Finder's list and queue natives (`LFGInfo_Scripts.cpp`, `LFGInfo.cpp`;
//! reference pin `e67b6ffe`): the choice list `LFDFrame.lua` builds its dungeon tree from, the
//! random-dungeon list, the per-dungeon lock state, the selection verbs, and the queue, proposal
//! and party getters in the shapes the stock frames unpack.
//!
//! The reference keeps two sorted entry lists built from the DBCs at world entry
//! (`UpdateLFDEntries` `0x558350`, `UpdateLFREntries` `0x558520`): a positive id is an
//! `LFGDungeons.dbc` row, a negative one an `LFGDungeonGroup.dbc` header. They are rebuilt here at
//! each call from the pushed tables, which do not change in a session.
//!
//! Deviations, named:
//! - The selection and collapse sets live in the model, not in the `lfdSelectedDungeons` and
//!   `lfdCollapsedHeaders` CVar arrays, so they do not survive a client restart.
//! - `GetLFGProposal`'s encounter count reads no `DungeonEncounter.dbc` (no producer): a specific
//!   dungeon reports no encounters, and `GetLFGProposalEncounter` answers nothing.
//! - `GetLFGInfoServer`/`GetLFGInfoLocal`'s three trailing role numbers (`LFGInfo::m_roles`) have
//!   no field in the decoded updates and read 0.

use std::cmp::Ordering;

use mlua::{Lua, MultiValue, Table, Value};

use super::lfg::{LfgDungeon, LfgDungeonExpansion};
use super::model::WrathScopedCommand;
use super::Model;

impl super::UiScript {
    /// Push `SMSG_GROUP_LIST`'s LFG tail: the party's Dungeon Finder slot and state byte.
    ///
    /// `LFG_UPDATE` when the slot changes (`CGPartyInfo::SetLfgSlot`, `0x0052C0A0`), and when
    /// `IsInLFGDungeon`'s answer does: the reference knows the new map and difficulty before
    /// `PLAYER_ENTERING_WORLD`, this host learns them a frame or more after, and the minimap eye
    /// asks on events alone.
    pub fn set_wrath_lfg_group_slot(&mut self, slot: u32, status: u8) {
        let now = {
            let mut model = self.model_mut();
            if model.wrath_lfg.group_slot != slot || model.wrath_lfg.group_status != status {
                model.wrath_lfg.group_slot = slot;
                model.wrath_lfg.group_status = status;
            }
            EyeState(slot, in_lfg_dungeon(&model) == Some(true))
        };
        let before = self
            .lua()
            .app_data_ref::<EyeState>()
            .map_or(EyeState(0, false), |held| *held);
        if now != before {
            self.lua().set_app_data(now);
            self.fire_event("LFG_UPDATE", Vec::new());
        }
    }
}

/// The party's dungeon slot and whether we stand in it, as `LFG_UPDATE` last announced them.
/// App data beside [`Model`], so a live patch moves no field of a running VM.
#[derive(Clone, Copy, PartialEq, Eq)]
struct EyeState(u32, bool);

/// `IsInLFGDungeon`'s answer (`0x555660`): standing in the party's LFG dungeon at its difficulty,
/// `None` with no slot or no row for it.
fn in_lfg_dungeon(model: &Model) -> Option<bool> {
    let slot = model.wrath_lfg.group_slot;
    if slot == 0 {
        return None;
    }
    let d = dungeon(model, i64::from(slot & 0x00FF_FFFF))?;
    let here = model.instance_info.as_ref().map(|i| i.map_id);
    Some(here == Some(d.map_id) && d.difficulty == model.difficulty.instance)
}

/// `LFG_TYPE_RANDOM_DUNGEON`.
const TYPE_RANDOM: u32 = 6;
/// `LFG_TYPE_RAID`.
const TYPE_RAID: u32 = 2;
/// `m_flags`: listed in the Dungeon Finder.
const FLAG_LISTED: u32 = 0x2;
/// `m_flags`: a seasonal (holiday) dungeon.
const FLAG_SEASONAL: u32 = 0x4;

fn dungeon(model: &Model, id: i64) -> Option<&LfgDungeon> {
    if id <= 0 {
        return None;
    }
    model.lfg_dungeons.iter().find(|d| i64::from(d.id) == id)
}

fn slot_of(d: &LfgDungeon) -> u32 {
    (d.id & 0x00FF_FFFF) | (d.kind << 24)
}

/// `GetLfgDungeonExpansionRec` (`0x5539A0`): the row for the dungeon and the account expansion.
fn expansion<'a>(model: &'a Model, d: &LfgDungeon) -> Option<&'a LfgDungeonExpansion> {
    let level = u32::from(model.glue.account_expansion);
    model
        .lfg_dungeon_expansions
        .iter()
        .find(|e| e.lfg_id == d.id && e.expansion_level == level)
}

/// `(hardMin, hardMax, targetMin, targetMax)` with the expansion row's override.
fn levels(model: &Model, d: &LfgDungeon) -> (u32, u32, u32, u32) {
    match expansion(model, d) {
        Some(e) => (
            e.hard_level_min,
            e.hard_level_max,
            e.target_level_min,
            e.target_level_max,
        ),
        None => (
            d.min_level,
            d.max_level,
            d.target_level_min,
            d.target_level_max,
        ),
    }
}

/// `PushDungeonInfo` (`0x5553F0`)'s fourteen values, in order.
fn dungeon_values(lua: &Lua, model: &Model, d: &LfgDungeon) -> mlua::Result<Vec<Value>> {
    let (min, max, tmin, tmax) = levels(model, d);
    Ok(vec![
        Value::String(lua.create_string(&d.name)?),
        Value::Integer(i64::from(d.kind)),
        Value::Integer(i64::from(min)),
        Value::Integer(i64::from(max)),
        Value::Integer(i64::from(d.target_level)),
        Value::Integer(i64::from(tmin)),
        Value::Integer(i64::from(tmax)),
        Value::Integer(i64::from(d.expansion_level)),
        Value::Integer(i64::from(d.group_id)),
        Value::String(lua.create_string(&d.texture)?),
        Value::Integer(i64::from(d.difficulty)),
        d.max_players
            .map_or(Value::Nil, |n| Value::Integer(i64::from(n))),
        Value::String(lua.create_string(&d.description)?),
        Value::Boolean(d.flags & FLAG_SEASONAL != 0),
    ])
}

/// One entry: `(id, order)`, the reference's `LFGEntryInfo`.
type Entry = (i64, u32);

/// `QSortLFGDungeons` (`0x5536A0`).
fn compare(model: &Model, left: &Entry, right: &Entry) -> Ordering {
    let group_order = |gid: i64| -> i64 {
        if gid == 0 {
            return -1;
        }
        model
            .lfg_dungeon_groups
            .iter()
            .find(|g| i64::from(g.id) == gid)
            .map_or(0, |g| i64::from(g.order_index))
    };
    let left_group = if left.0 < 0 {
        -left.0
    } else {
        i64::from(left.1)
    };
    let right_group = if right.0 < 0 {
        -right.0
    } else {
        i64::from(right.1)
    };
    if left_group != right_group {
        let ordering = group_order(left_group).cmp(&group_order(right_group));
        if ordering != Ordering::Equal {
            return ordering;
        }
    }
    let (left_is_group, right_is_group) = (left.0 < 0, right.0 < 0);
    if left_is_group != right_is_group {
        // A header sorts before its rows.
        return if left_is_group {
            Ordering::Less
        } else {
            Ordering::Greater
        };
    }
    if left_is_group {
        return Ordering::Equal;
    }
    let (Some(l), Some(r)) = (dungeon(model, left.0), dungeon(model, right.0)) else {
        return Ordering::Equal;
    };
    if l.order_index != r.order_index {
        return l.order_index.cmp(&r.order_index);
    }
    let mid = |d: &LfgDungeon| {
        let (min, max, _, _) = levels(model, d);
        (min + max) / 2
    };
    mid(l)
        .cmp(&mid(r))
        .then_with(|| l.name.to_lowercase().cmp(&r.name.to_lowercase()))
}

/// `UpdateLFDEntries` (`0x558350`) or `UpdateLFREntries` (`0x558520`), sorted.
fn entries(model: &Model, raid: bool) -> Vec<Entry> {
    let mut out: Vec<Entry> = model
        .lfg_dungeons
        .iter()
        .filter(|d| {
            if raid {
                d.kind == TYPE_RAID
            } else {
                d.flags & FLAG_LISTED != 0 && d.kind != TYPE_RANDOM && d.flags & FLAG_SEASONAL == 0
            }
        })
        .map(|d| (i64::from(d.id), d.group_id))
        .collect();
    out.extend(
        model
            .lfg_dungeon_groups
            .iter()
            .filter(|g| raid || g.kind != 0)
            .map(|g| (-i64::from(g.id), g.parent_group_id)),
    );
    out.sort_by(|a, b| compare(model, a, b));
    out
}

/// The player's lock row for a full slot: `Some(true)` locked, `Some(false)` offered (a reward
/// row), `None` not listed. The reference's one list holds the reward rows first.
fn player_entry(model: &Model, slot: u32) -> Option<bool> {
    let lfg = &model.wrath_lfg;
    if !lfg.player_lock_valid {
        return None;
    }
    if lfg.player_dungeons.iter().any(|d| d.slot == slot) {
        return Some(false);
    }
    lfg.player_lock
        .iter()
        .any(|(s, _)| *s == slot)
        .then_some(true)
}

/// `IsSlotValidForAll` (`0x559C90`).
fn valid_for_all(model: &Model, slot: u32) -> bool {
    if player_entry(model, slot) == Some(true) {
        return false;
    }
    if slot >> 24 != TYPE_RAID {
        for member in &model.wrath_lfg.party_lock {
            if member.locks.iter().any(|(s, _)| *s == slot) {
                return false;
            }
        }
    }
    true
}

/// `UpdateRandomDungeons` (`0x55AAF0`): every random-type row, and each seasonal row the server
/// offered, as full slots in file order.
fn random_dungeons(model: &Model) -> Vec<u32> {
    model
        .lfg_dungeons
        .iter()
        .filter(|d| {
            d.kind == TYPE_RANDOM
                || (d.flags & FLAG_SEASONAL != 0 && player_entry(model, slot_of(d)) == Some(false))
        })
        .map(slot_of)
        .collect()
}

/// `IsBetterRandomDungeon` (`0x559DA0`).
fn better(model: &Model, candidate: &LfgDungeon, best: Option<&LfgDungeon>) -> bool {
    if candidate.kind != TYPE_RANDOM
        || !valid_for_all(model, (candidate.id & 0x00FF_FFFF) | (TYPE_RANDOM << 24))
    {
        return false;
    }
    let Some(best) = best else {
        return true;
    };
    if candidate.expansion_level != best.expansion_level {
        return candidate.expansion_level > best.expansion_level;
    }
    let (best_min, _, best_tmin, best_tmax) = levels(model, best);
    let (cand_min, _, cand_tmin, cand_tmax) = levels(model, candidate);
    let (best_level, cand_level) = ((best_tmin + best_tmax) / 2, (cand_tmin + cand_tmax) / 2);
    if cand_level != best_level {
        return cand_level > best_level;
    }
    cand_min > best_min
}

/// `UpdateRandomDungeonBestChoice` (`0x559EA0`): the dungeon id, 0 for none.
fn best_random(model: &Model) -> u32 {
    let mut best: Option<&LfgDungeon> = None;
    for slot in random_dungeons(model) {
        if let Some(d) = dungeon(model, i64::from(slot & 0x00FF_FFFF)) {
            if better(model, d, best) {
                best = Some(d);
            }
        }
    }
    best.map_or(0, |d| d.id & 0x00FF_FFFF)
}

/// The `([table])` argument the list getters take: cleared and refilled when given, else new.
fn out_table(lua: &Lua, arg: Value, usage: &str) -> mlua::Result<Table> {
    match arg {
        Value::Table(t) => {
            let keys: Vec<Value> = t
                .clone()
                .pairs::<Value, Value>()
                .filter_map(|kv| kv.ok().map(|(k, _)| k))
                .collect();
            for key in keys {
                t.raw_set(key, Value::Nil)?;
            }
            Ok(t)
        }
        Value::Nil => lua.create_table(),
        _ => Err(mlua::Error::RuntimeError(usage.to_string())),
    }
}

fn in_party(model: &Model) -> bool {
    !model.party.members.is_empty() || !model.party.raid.is_empty()
}

/// `CanPartyLFGBackfill`'s terms (`0x553170`): a party of two to four in an unfinished LFG
/// dungeon.
fn can_backfill(model: &Model) -> bool {
    let others = model.party.members.len();
    others > 0
        && others < 4
        && model.wrath_lfg.group_slot != 0
        && model.wrath_lfg.group_status & 0x2 == 0
}

/// `CGLookingForGroup::SetLFGDungeon` (`0x559B70`): types 1 and 5 share a selection, a raid
/// (type 2) only alone and solo, any other type replaces the list.
fn select_slot(model: &mut Model, slot: u32) {
    let kind = slot >> 24;
    let party = !model.party.members.is_empty();
    let selected = &model.wrath_lfg.selected_slots;
    let clear = if kind == 1 || kind == 5 {
        selected.iter().any(|s| s >> 24 != 1 && s >> 24 != 5)
    } else if kind != TYPE_RAID || party {
        true
    } else {
        selected.iter().any(|s| s >> 24 != TYPE_RAID)
    };
    if clear {
        model.wrath_lfg.selected_slots.clear();
    }
    if !model.wrath_lfg.selected_slots.contains(&slot) && model.wrath_lfg.selected_slots.len() < 50
    {
        model.wrath_lfg.selected_slots.push(slot);
    }
}

/// `CGLookingForGroup::JoinLFG`: queue `CMSG_LFG_JOIN` with the selection.
fn queue_join(model: &mut Model) {
    let Some((session_epoch, world_generation)) = model.wrath_scope else {
        return;
    };
    if model.wrath_scoped_commands.len() >= 16 {
        return;
    }
    let command = WrathScopedCommand::LfgJoin {
        slots: model.wrath_lfg.selected_slots.clone(),
        comment: model.wrath_lfg.comment.clone(),
        roles: model.wrath_lfg.roles,
        no_partial_clear: model.wrath_lfg.no_partial_clear,
        achievements: model.wrath_lfg.achievements,
        needs: [0, 0, 0],
        session_epoch,
        world_generation,
    };
    model.wrath_scoped_commands.push_back(command);
}

fn role_token(roles: u32) -> &'static str {
    if roles & 0x02 != 0 {
        "TANK"
    } else if roles & 0x04 != 0 {
        "HEALER"
    } else if roles & 0x08 != 0 {
        "DAMAGER"
    } else {
        "UNKNOWN"
    }
}

fn number(lua: &Lua, value: Value, usage: &str) -> mlua::Result<i64> {
    match lua.coerce_number(value)? {
        Some(n) => Ok(n as i64),
        None => Err(mlua::Error::RuntimeError(usage.to_string())),
    }
}

/// `StringToBOOL(L, index, default)`: nil reads as the default, false and 0 and "0" as false.
fn truthy(value: Option<Value>, default: bool) -> bool {
    match value {
        None | Some(Value::Nil) => default,
        Some(Value::Boolean(b)) => b,
        Some(Value::Integer(n)) => n != 0,
        Some(Value::Number(n)) => n != 0.0,
        Some(Value::String(s)) => {
            let s = s.to_string_lossy();
            !(s.is_empty() || s == "0" || s.eq_ignore_ascii_case("false"))
        }
        Some(_) => true,
    }
}

/// Register the Dungeon Finder natives (Wrath only; after `wrath_natives`, whose LFG queue
/// getters these replace).
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // GetLFDChoiceOrder([table]) / GetLFRChoiceOrder([table]) (`0x554BE0`, `0x554D20`): the
    // sorted entry ids, 1-based.
    for (name, raid) in [("GetLFDChoiceOrder", false), ("GetLFRChoiceOrder", true)] {
        let usage = format!("Usage: {name}([table])");
        g.set(
            name,
            lua.create_function(move |lua, arg: Value| {
                let t = out_table(lua, arg, &usage)?;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                for (i, (id, _)) in entries(&model, raid).iter().enumerate() {
                    t.raw_set(i as i64 + 1, *id)?;
                }
                Ok(t)
            })?,
        )?;
    }

    // GetLFDChoiceInfo([table]) (`0x5551E0`): `id -> {name, type, ...}` for every entry of both
    // lists; a header holds `{name, type}`, a dungeon `PushDungeonInfo`'s fourteen with the group
    // negated.
    g.set(
        "GetLFDChoiceInfo",
        lua.create_function(|lua, arg: Value| {
            let t = out_table(lua, arg, "Usage: GetLFDChoiceInfo([table])")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let mut all = entries(&model, false);
            all.extend(entries(&model, true));
            for (id, _) in all {
                if t.raw_get::<Value>(id)? != Value::Nil {
                    continue;
                }
                let row = lua.create_table()?;
                if id < 0 {
                    let Some(group) = model
                        .lfg_dungeon_groups
                        .iter()
                        .find(|g| -i64::from(g.id) == id)
                    else {
                        continue;
                    };
                    row.raw_set(1, group.name.as_str())?;
                    row.raw_set(2, i64::from(group.kind))?;
                } else if let Some(d) = dungeon(&model, id) {
                    for (i, v) in dungeon_values(lua, &model, d)?.into_iter().enumerate() {
                        row.raw_set(i as i64 + 1, v)?;
                    }
                    row.raw_set(9, -i64::from(d.group_id))?;
                }
                t.raw_set(id, row)?;
            }
            Ok(t)
        })?,
    )?;

    // GetLFDChoiceCollapseState([table]) (`0x5564D0`): `id -> collapsed`, a dungeon by its
    // header's state.
    g.set(
        "GetLFDChoiceCollapseState",
        lua.create_function(|lua, arg: Value| {
            let t = out_table(lua, arg, "Usage: GetLFDChoiceCollapseState([table])")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let collapsed = &model.wrath_lfg.collapsed_headers;
            let mut all = entries(&model, false);
            all.extend(entries(&model, true));
            for (id, _) in all {
                let header = if id < 0 {
                    (-id) as u32
                } else {
                    dungeon(&model, id).map_or(0, |d| d.group_id)
                };
                t.raw_set(id, collapsed.contains(&header))?;
            }
            Ok(t)
        })?,
    )?;

    // GetLFDChoiceEnabledState([table]) (`0x5567E0`): `id -> true` for each ticked dungeon.
    g.set(
        "GetLFDChoiceEnabledState",
        lua.create_function(|lua, arg: Value| {
            let t = out_table(lua, arg, "Usage: GetLFDChoiceEnabledState([table])")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let mut all = entries(&model, false);
            all.extend(entries(&model, true));
            for (id, _) in all {
                if id > 0 && model.wrath_lfg.enabled_dungeons.contains(&(id as u32)) {
                    t.raw_set(id, true)?;
                }
            }
            Ok(t)
        })?,
    )?;

    // GetLFDChoiceLockedState([table]) (`0x5576B0`): `dungeonID -> lock reason` from the party's
    // non-raid locks, then the player's own.
    g.set(
        "GetLFDChoiceLockedState",
        lua.create_function(|lua, arg: Value| {
            let t = out_table(lua, arg, "Usage: GetLFDChoiceLockedState([table])")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            for member in &model.wrath_lfg.party_lock {
                for (slot, reason) in &member.locks {
                    if slot >> 24 != TYPE_RAID {
                        t.raw_set(i64::from(slot & 0x00FF_FFFF), i64::from(*reason))?;
                    }
                }
            }
            if model.wrath_lfg.player_lock_valid {
                for (slot, reason) in &model.wrath_lfg.player_lock {
                    t.raw_set(i64::from(slot & 0x00FF_FFFF), i64::from(*reason))?;
                }
            }
            Ok(t)
        })?,
    )?;

    // GetLFGDungeonInfo(dungeonID) (`0x555590`): `PushDungeonInfo`'s fourteen, nothing for an
    // unknown id.
    g.set(
        "GetLFGDungeonInfo",
        lua.create_function(|lua, id: Value| {
            let id = number(lua, id, "Usage: GetLFGDungeonInfo(dungeonID)")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            match dungeon(&model, id) {
                Some(d) => Ok(MultiValue::from_vec(dungeon_values(lua, &model, d)?)),
                None => Ok(MultiValue::new()),
            }
        })?,
    )?;

    // GetNumRandomDungeons() (`0x5553B0`) and GetLFGRandomDungeonInfo(index) (`0x5555D0`): the
    // random list; an entry is its id and `PushDungeonInfo`'s fourteen.
    g.set(
        "GetNumRandomDungeons",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(random_dungeons(&model).len() as i64)
        })?,
    )?;
    g.set(
        "GetLFGRandomDungeonInfo",
        lua.create_function(|lua, index: Value| {
            let index = number(lua, index, "Usage: GetLFGRandomDungeonInfo(index)")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let list = random_dungeons(&model);
            let Some(slot) = usize::try_from(index - 1).ok().and_then(|i| list.get(i)) else {
                return Ok(MultiValue::new());
            };
            let id = i64::from(slot & 0x00FF_FFFF);
            let mut out = vec![Value::Integer(id)];
            if let Some(d) = dungeon(&model, id) {
                out.extend(dungeon_values(lua, &model, d)?);
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;

    // GetRandomDungeonBestChoice() (`0x553120`): the best joinable random dungeon, nothing
    // without one.
    g.set(
        "GetRandomDungeonBestChoice",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let best = best_random(&model);
            Ok((best != 0).then_some(i64::from(best)))
        })?,
    )?;

    // IsLFGDungeonJoinable(dungeonID) (`0x55A040`): no lock for the player or, outside raids, a
    // party member.
    g.set(
        "IsLFGDungeonJoinable",
        lua.create_function(|lua, id: Value| {
            let id = number(lua, id, "Usage: IsLFGDungeonJoinable(dungeonID)")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(dungeon(&model, id).map(|d| valid_for_all(&model, slot_of(d))))
        })?,
    )?;

    // GetLFDLockPlayerCount() (`0x557890`): 0 before the player's lock info, 1 before the
    // party's, else one plus the party's rows.
    g.set(
        "GetLFDLockPlayerCount",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfg = &model.wrath_lfg;
            Ok(if !lfg.player_lock_valid {
                0
            } else {
                1 + lfg.party_lock.len() as i64
            })
        })?,
    )?;

    // SetLFGDungeonEnabled(dungeonID, isEnabled) (`0x556B60`), SetLFGHeaderCollapsed(headerID,
    // isCollapsed) (`0x556AD0`).
    g.set(
        "SetLFGDungeonEnabled",
        lua.create_function(|lua, (id, enabled): (Value, Option<Value>)| {
            let id = number(lua, id, "Usage: SetLFGDungeonEnabled(dungeonID, isEnabled)")?;
            if id > 0 {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if truthy(enabled, true) {
                    model.wrath_lfg.enabled_dungeons.insert(id as u32);
                } else {
                    model.wrath_lfg.enabled_dungeons.remove(&(id as u32));
                }
            }
            Ok(())
        })?,
    )?;
    g.set(
        "SetLFGHeaderCollapsed",
        lua.create_function(|lua, (header, collapsed): (Value, Option<Value>)| {
            let header = number(
                lua,
                header,
                "Usage: SetLFGHeaderCollapsed(headerID, isCollapsed)",
            )?;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let known = model
                .lfg_dungeon_groups
                .iter()
                .any(|g| -i64::from(g.id) == header);
            if header < 0 && known {
                if truthy(collapsed, false) {
                    model.wrath_lfg.collapsed_headers.insert((-header) as u32);
                } else {
                    model
                        .wrath_lfg
                        .collapsed_headers
                        .remove(&((-header) as u32));
                }
            }
            Ok(())
        })?,
    )?;

    // SetLFGDungeon(dungeonID) (`0x559F50`): the row's full slot, through the type rules. The
    // two-argument `(type, id)` form is kept for callers that pass the slot's parts.
    g.set(
        "SetLFGDungeon",
        lua.create_function(|lua, args: MultiValue| {
            let first = args.front().cloned().unwrap_or(Value::Nil);
            let id = number(lua, first, "Usage: SetLFGDungeon(type)")?;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let slot = match args.get(1).cloned() {
                Some(second) if second != Value::Nil => {
                    let dungeon_id = lua.coerce_integer(second)?.unwrap_or(0) as u32;
                    (dungeon_id & 0x00FF_FFFF) | (((id as u32) & 0xFF) << 24)
                }
                _ => match dungeon(&model, id) {
                    Some(d) => slot_of(d),
                    None => return Ok(()),
                },
            };
            if slot & 0x00FF_FFFF != 0 {
                select_slot(&mut model, slot);
            }
            Ok(())
        })?,
    )?;

    // ClearLFGDungeon(type, id) (`0x559500`).
    g.set(
        "ClearLFGDungeon",
        lua.create_function(|lua, (kind, id): (Value, Value)| {
            let kind = lua.coerce_number(kind)?;
            let id = lua.coerce_number(id)?;
            let (Some(kind), Some(id)) = (kind, id) else {
                return Err(mlua::Error::RuntimeError(
                    "Usage: ClearLFGDungeon(type, id)".to_string(),
                ));
            };
            let (kind, id) = (kind as i64, id as i64);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if (0..7).contains(&kind) && dungeon(&model, id).is_some() {
                let slot = ((kind as u32) << 24) | (id as u32 & 0x00FF_FFFF);
                model.wrath_lfg.selected_slots.retain(|s| *s != slot);
            }
            Ok(())
        })?,
    )?;

    // JoinLFG() (`0x557660`): a selection and a role past leader, else the errors.
    g.set(
        "JoinLFG",
        lua.create_function(|lua, _: MultiValue| {
            let (empty, roles) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                (
                    model.wrath_lfg.selected_slots.is_empty(),
                    model.wrath_lfg.roles,
                )
            };
            if empty {
                return super::calls::display_error(lua, "ERR_LFG_NO_SLOTS_SELECTED");
            }
            if roles & !0x01 == 0 {
                return super::calls::display_error(lua, "ERR_LFG_NO_ROLES_SELECTED");
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            queue_join(&mut model);
            Ok(())
        })?,
    )?;

    // CanPartyLFGBackfill() (`0x553170`), GetPartyLFGBackfillInfo() (`0x5556D0`): the party's
    // unfinished LFG dungeon as `name, id, type`.
    g.set(
        "CanPartyLFGBackfill",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(can_backfill(&model))
        })?,
    )?;
    g.set(
        "GetPartyLFGBackfillInfo",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if !can_backfill(&model) {
                return Ok(MultiValue::new());
            }
            let id = i64::from(model.wrath_lfg.group_slot & 0x00FF_FFFF);
            let Some(d) = dungeon(&model, id) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&d.name)?),
                Value::Integer(i64::from(d.id)),
                Value::Integer(i64::from(d.kind)),
            ]))
        })?,
    )?;

    // PartyLFGStartBackfill() (`0x55A0C0`): requeue the party for its own dungeon.
    g.set(
        "PartyLFGStartBackfill",
        lua.create_function(|lua, ()| {
            let (roles, can, slot) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                (
                    model.wrath_lfg.roles,
                    can_backfill(&model),
                    model.wrath_lfg.group_slot,
                )
            };
            if roles & !0x01 == 0 {
                super::calls::display_error(lua, "ERR_LFG_NO_ROLES_SELECTED")?;
                return Ok(None);
            }
            if !can {
                return Ok(None);
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_lfg.selected_slots.clear();
            select_slot(&mut model, slot);
            queue_join(&mut model);
            Ok(Some(true))
        })?,
    )?;

    // IsInLFGDungeon() (`0x555660`): standing in the party's LFG dungeon at its difficulty.
    g.set(
        "IsInLFGDungeon",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(in_lfg_dungeon(&model))
        })?,
    )?;

    // GetLFGInfoServer() (`0x552F30`): `inParty, joined, queued, noPartialClear, achievements,
    // comment, numDungeons` and the three role numbers.
    g.set(
        "GetLFGInfoServer",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfg = &model.wrath_lfg;
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(in_party(&model)),
                Value::Boolean(lfg.joined),
                Value::Boolean(lfg.queued),
                Value::Boolean(lfg.no_partial_clear),
                Value::Boolean(lfg.achievements),
                Value::String(lua.create_string(&lfg.comment)?),
                Value::Integer(lfg.queued_dungeons.len() as i64),
                Value::Integer(0),
                Value::Integer(0),
                Value::Integer(0),
            ]))
        })?,
    )?;

    // GetLFGInfoLocal() (`0x552E90`): the unsent selection's `joined, noPartial, achievements,
    // comment, numDungeons` and three role numbers.
    g.set(
        "GetLFGInfoLocal",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfg = &model.wrath_lfg;
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(lfg.joined),
                Value::Boolean(lfg.no_partial_clear),
                Value::Boolean(lfg.achievements),
                Value::String(lua.create_string(&lfg.comment)?),
                Value::Integer(lfg.selected_slots.len() as i64),
                Value::Integer(0),
                Value::Integer(0),
                Value::Integer(0),
            ]))
        })?,
    )?;

    // GetLFGQueueStats() (`0x553F90`): nothing unless joined, queued and a status has arrived;
    // else thirteen values, the dungeon's type and name from the DBC.
    g.set(
        "GetLFGQueueStats",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfg = &model.wrath_lfg;
            let Some(stats) = lfg.queue_status.filter(|s| s.dungeon_id & 0x00FF_FFFF != 0) else {
                return Ok(MultiValue::new());
            };
            if !lfg.joined || !lfg.queued {
                return Ok(MultiValue::new());
            }
            let mut out = vec![
                Value::Boolean(true),
                Value::Integer(0),
                Value::Integer(i64::from(stats.tanks_needed)),
                Value::Integer(i64::from(stats.healers_needed)),
                Value::Integer(i64::from(stats.dps_needed)),
            ];
            match dungeon(&model, i64::from(stats.dungeon_id & 0x00FF_FFFF)) {
                Some(d) => out.extend([
                    Value::Integer(i64::from(d.kind)),
                    Value::String(lua.create_string(&d.name)?),
                    Value::Integer(i64::from(stats.wait_time_tank)),
                    Value::Integer(i64::from(stats.wait_time_healer)),
                    Value::Integer(i64::from(stats.wait_time_dps)),
                    Value::Integer(i64::from(stats.wait_time)),
                    Value::Integer(i64::from(stats.wait_time_avg)),
                    Value::Number(lfg.queued_at),
                ]),
                None => out.extend(std::iter::repeat_n(Value::Nil, 8)),
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;

    // GetLastQueueStatusIndex() (`0x559FF0`): the one Dungeon Finder queue while it has a status.
    g.set(
        "GetLastQueueStatusIndex",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_lfg.queue_status.is_some().then_some(1i64))
        })?,
    )?;

    // GetLFGProposal() (`PushLFGProposalInfo`, `0x554170`): `true, typeID, id, name, texture,
    // role, hasResponded, totalEncounters, completedEncounters, 5, isLeader, isHoliday`.
    g.set(
        "GetLFGProposal",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(proposal) = model.wrath_lfg.proposal.as_ref().filter(|p| !p.silent) else {
                return Ok(MultiValue::new());
            };
            let Some(d) = dungeon(&model, i64::from(proposal.dungeon_id & 0x00FF_FFFF)) else {
                return Ok(MultiValue::new());
            };
            let local = proposal.players.iter().find(|p| p.is_local);
            let roles = local.map_or(0, |p| p.role);
            let responded = local.is_some_and(|p| p.responded);
            let done = proposal.completed_mask != 0;
            let (total, completed) = if d.kind == TYPE_RANDOM {
                (0, i64::from(done))
            } else if d.flags & FLAG_SEASONAL != 0 {
                (1, i64::from(done))
            } else {
                // `DungeonEncounterCountMatchingRows` reads `DungeonEncounter.dbc`, not loaded.
                (0, 0)
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(true),
                Value::Integer(i64::from(proposal.dungeon_id >> 24)),
                Value::Integer(i64::from(proposal.dungeon_id & 0x00FF_FFFF)),
                Value::String(lua.create_string(&d.name)?),
                Value::String(lua.create_string(&d.texture)?),
                Value::String(lua.create_string(role_token(roles))?),
                Value::Boolean(responded),
                Value::Integer(total),
                Value::Integer(completed),
                Value::Integer(5),
                Value::Boolean(roles & 0x01 != 0),
                Value::Boolean(d.flags & FLAG_SEASONAL != 0),
            ]))
        })?,
    )?;

    // GetLFGProposalMember(index) (`0x553000`): `isLeader, role, level (0), hasResponded,
    // accepted` and two nils.
    g.set(
        "GetLFGProposalMember",
        lua.create_function(|lua, index: Value| {
            let index = number(lua, index, "Usage: GetLFGProposalMember(index)")?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(member) = model
                .wrath_lfg
                .proposal
                .as_ref()
                .filter(|_| (1..=5).contains(&index))
                .and_then(|p| p.players.get(index as usize - 1))
            else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(member.role & 0x01 != 0),
                Value::String(lua.create_string(role_token(member.role))?),
                Value::Integer(0),
                Value::Boolean(member.responded),
                Value::Boolean(member.accepted),
                Value::Nil,
                Value::Nil,
            ]))
        })?,
    )?;

    // GetLFGProposalEncounter(index) (`0x554380`): needs `DungeonEncounter.dbc`, which no
    // producer loads; answers nothing (and `GetLFGProposal` reports no encounters to ask for).
    g.set(
        "GetLFGProposalEncounter",
        lua.create_function(|lua, index: Value| {
            number(lua, index, "Usage: GetLFGProposalEncounter(index)")?;
            Ok(MultiValue::new())
        })?,
    )?;

    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::script::model::{
        WrathLfgPlayerDungeon, WrathLfgQueueStatusState, WrathScopedCommand,
    };
    use crate::script::{LfgDungeon, LfgDungeonGroup, UiScript, UiTarget};

    fn row(id: u32, name: &str, kind: u32, flags: u32, group: u32) -> LfgDungeon {
        LfgDungeon {
            id,
            name: name.to_string(),
            min_level: 15,
            max_level: 80,
            target_level_min: 70,
            target_level_max: 80,
            kind,
            side: -1,
            flags,
            group_id: group,
            ..Default::default()
        }
    }

    /// The choice list, the random list and its best pick, the lock state and the join path, as
    /// `LFDFrame.lua` drives them.
    #[test]
    fn dungeon_finder_lists_locks_and_joins_from_the_dbc_rows() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(2, 3);
        s.set_lfg_dungeons(vec![
            row(206, "Utgarde Keep", 1, 0x2, 2),
            row(205, "Utgarde Pinnacle", 1, 0x2, 2),
            row(261, "Random Lich King Dungeon", 6, 0, 0),
            row(288, "The Headless Horseman", 1, 0x6, 0),
        ]);
        s.set_lfg_dungeon_tables(
            vec![LfgDungeonGroup {
                id: 2,
                name: "Wrath of the Lich King".to_string(),
                order_index: 1,
                parent_group_id: 0,
                kind: 1,
            }],
            Vec::new(),
        );
        // Header first, then its rows by name; random and seasonal rows are not listed.
        let order: Vec<i64> = s
            .eval("local t = GetLFDChoiceOrder() return t")
            .map(|t: mlua::Table| t.sequence_values::<i64>().map(Result::unwrap).collect())
            .unwrap();
        assert_eq!(order, vec![-2, 206, 205]);
        assert_eq!(
            s.eval::<(String, i64)>("local t = GetLFDChoiceInfo() return t[206][1], t[206][9]")
                .unwrap(),
            ("Utgarde Keep".to_string(), -2)
        );

        // Before lock info only the random row is offered; a server reward row adds the
        // seasonal one, and a lock removes the random pick.
        assert_eq!(s.eval::<i64>("return GetNumRandomDungeons()").unwrap(), 1);
        assert_eq!(
            s.eval::<i64>("return GetRandomDungeonBestChoice()")
                .unwrap(),
            261
        );
        s.set_wrath_lfg_player_dungeons(vec![WrathLfgPlayerDungeon {
            slot: 288 | (1 << 24),
            ..Default::default()
        }]);
        s.set_wrath_lfg_player_lock(Some(vec![(205 | (1 << 24), 2), (261 | (6 << 24), 1)]));
        assert_eq!(s.eval::<i64>("return GetNumRandomDungeons()").unwrap(), 2);
        assert!(s
            .eval::<bool>("return GetRandomDungeonBestChoice() == nil")
            .unwrap());
        assert_eq!(
            s.eval::<i64>("return GetLFDChoiceLockedState()[205]")
                .unwrap(),
            2
        );
        assert!(!s.eval::<bool>("return IsLFGDungeonJoinable(205)").unwrap());
        assert!(s.eval::<bool>("return IsLFGDungeonJoinable(206)").unwrap());

        // No roles: refused. With a role the slot carries the row's type.
        s.run("SetLFGDungeon(206) JoinLFG()").unwrap();
        assert!(s.take_wrath_scoped_commands().is_empty());
        s.run("SetLFGRoles(false, true, false, false) JoinLFG()")
            .unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert!(cmds.iter().any(|c| matches!(
            c,
            WrathScopedCommand::LfgJoin { slots, .. } if slots == &[206 | (1 << 24)]
        )));

        // The group list's LFG slot, not the queue, makes the party an LFG party: it holds after
        // the queue ends, inside the dungeon.
        assert!(!s.eval::<bool>("return IsPartyLFG()").unwrap());
        s.set_wrath_lfg_group_slot(206 | (1 << 24), 0);
        assert!(s.eval::<bool>("return IsPartyLFG() == 1").unwrap());
    }

    /// `LFDSearchStatus` shows `GetTime() - queuedTime`: the packet's seconds-in-queue become a
    /// start time when the status lands, and the feed's repeated pushes of it do not move it.
    #[test]
    fn queue_stats_answer_the_queue_start_on_the_get_time_clock() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_lfg_dungeons(vec![row(261, "Random Lich King Dungeon", 6, 0, 0)]);
        s.set_now(1000.0);
        let status = WrathLfgQueueStatusState {
            dungeon_id: 261 | (6 << 24),
            queued_time: 90,
            ..Default::default()
        };
        let push = |s: &mut UiScript, status: WrathLfgQueueStatusState| {
            s.set_wrath_lfg_server_state(
                true,
                true,
                true,
                false,
                false,
                vec![261],
                None,
                None,
                Some(status),
                None,
            );
        };
        push(&mut s, status);
        s.set_now(1030.0);
        push(&mut s, status);
        let (name, elapsed): (String, f64) = s
            .eval("local t = {GetLFGQueueStats()} return t[7], GetTime() - t[13]")
            .unwrap();
        assert_eq!(name, "Random Lich King Dungeon");
        assert!((elapsed - 120.0).abs() < 1e-6, "elapsed {elapsed}");
    }

    /// The minimap eye asks `IsPartyLFG` and `IsInLFGDungeon` on `LFG_UPDATE`: a lone player's
    /// shows once the map they stand in is the party's dungeon, whichever fact lands last, and
    /// goes when they leave it. Repeated pushes of the same state say nothing.
    #[test]
    fn a_lone_player_in_the_dungeon_hears_lfg_update_when_the_eye_should_change() {
        use crate::script::InstanceInfo;
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let mut gnomeregan = row(14, "Gnomeregan", 1, 0x2, 0);
        gnomeregan.map_id = 90;
        gnomeregan.difficulty = 0;
        s.set_lfg_dungeons(vec![gnomeregan]);
        s.run(
            r#"
            Heard, Eye = 0, false
            local f = CreateFrame("Frame")
            f:RegisterEvent("LFG_UPDATE")
            f:SetScript("OnEvent", function()
                Heard = Heard + 1
                Eye = (IsPartyLFG() and IsInLFGDungeon()) and true or false
            end)
            "#,
        )
        .unwrap();
        let eye = |s: &UiScript| s.eval::<(i64, bool)>("return Heard, Eye").unwrap();
        let on_map = |s: &mut UiScript, map_id: u32| {
            s.set_instance_info(Some(InstanceInfo {
                map_id,
                ..Default::default()
            }));
        };

        on_map(&mut s, 0);
        s.set_wrath_lfg_group_slot(0, 0);
        assert_eq!(eye(&s), (0, false), "no dungeon, nothing to say");
        s.set_wrath_lfg_group_slot(14, 0);
        assert_eq!(eye(&s), (1, false), "the slot, still outside");
        on_map(&mut s, 90);
        s.set_wrath_lfg_group_slot(14, 0);
        assert_eq!(eye(&s), (2, true), "inside: the eye shows");
        s.set_wrath_lfg_group_slot(14, 2);
        assert_eq!(eye(&s), (2, true), "the finished dungeon changes neither");
        on_map(&mut s, 0);
        s.set_wrath_lfg_group_slot(14, 2);
        assert_eq!(eye(&s), (3, false), "teleported out");
    }
}
