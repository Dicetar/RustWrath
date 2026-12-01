//! 3.3.5a Looking For Raid / LFG Browser (`LFRFrame.lua`, `SMSG_LFG_LFR_LIST` `0x360`,
//! `CMSG_LFG_LFR_JOIN` `0x35E`, `CMSG_LFG_LFR_LEAVE` `0x35F`), Vendor Item Refund
//! (`ContainerFrame.lua` / `MerchantFrame.lua`, `0x4B2`–`0x4B5`), Wintergrasp Hearth & Resurrect
//! (`BattlefieldFrame.lua`, `CMSG_HEARTH_AND_RESURRECT` `0x49C`), Group Member LFG Roles
//! (`UnitGroupRolesAssigned`), Ready Check Status (`GetReadyCheckStatus`, `GetReadyCheckTimeLeft`),
//! XP User Disabled (`IsXPUserDisabled`), and Random BG Honor Currency Bonuses
//! (`GetRandomBGHonorCurrencyBonuses`).
//!
//! Installed in-game for `UiTarget::Wrath335` without touching the 1.12 donor surface.

use std::collections::{HashMap, HashSet};

use mlua::{Lua, MultiValue, Value};

use super::model::{Model, WrathScopedCommand};
use super::UiScript;

/// `ITEM_FLAG_REFUNDABLE` (`0x0000_0080` in 3.3.5a `ItemPrototype.h`).
pub const ITEM_FLAG_REFUNDABLE: u32 = 0x0000_0080;

/// One member inside a multi-member LFR group entry (`SearchLFGGetPartyResults`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathLfrPartyMemberView {
    pub guid: u64,
    pub name: String,
    pub level: u8,
    pub class_name: String,
    pub class_file: String,
    pub area_name: String,
    pub comment: String,
    pub is_leader: bool,
    pub roles: u8,
    pub encounter_mask: u32,
    pub talents: [u8; 3],
}

/// One top-level row in the LFR browser (`SearchLFGGetResults`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathLfrSearchEntryView {
    pub guid: u64,
    pub name: String,
    pub level: u8,
    pub area_name: String,
    pub class_name: String,
    pub class_file: String,
    pub comment: String,
    /// `0` for an individual player, `> 0` for a group entry.
    pub party_members_count: u32,
    pub status: u8,
    pub encounters_total: u32,
    pub encounters_complete: u32,
    pub encounter_mask: u32,
    pub is_leader: bool,
    /// `PLAYER_ROLE_*` mask (`0x02` tank, `0x04` healer, `0x08` damage).
    pub roles: u8,
    pub talents: [u8; 3],
    pub armor: u32,
    pub spell_damage: u32,
    pub spell_heal: u32,
    pub crit_melee: u32,
    pub crit_ranged: u32,
    pub crit_spell: u32,
    pub mp5: f32,
    pub mp5_combat: f32,
    pub attack_power: u32,
    pub agility: u32,
    pub max_health: u32,
    pub max_power: u32,
    pub avg_item_level: f32,
    pub defense_rating: u32,
    pub dodge_rating: u32,
    pub block_rating: u32,
    pub parry_rating: u32,
    pub haste_rating: u32,
    pub expertise_rating: f32,
    pub party_members: Vec<WrathLfrPartyMemberView>,
}

/// One extended-cost item requirement on a refundable vendor purchase.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct WrathRefundExtendedItemView {
    pub item_id: u32,
    pub count: u32,
}

/// Cached `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`) state for one item GUID.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathItemRefundView {
    pub item_guid: u64,
    pub money_cost: u32,
    pub honor_point_cost: u32,
    pub arena_point_cost: u32,
    pub extended_items: Vec<WrathRefundExtendedItemView>,
    /// UI clock (`GetTime()`) instant when the 2-hour refund window expires.
    pub expires_at: f64,
    pub revision: u64,
}

/// Random Battleground daily honor/arena bonus snapshot for `GetRandomBGHonorCurrencyBonuses()`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WrathRandomBgBonusView {
    pub has_won_today: bool,
    pub win_honor_amount: u32,
    pub win_arena_amount: u32,
    pub loss_honor_amount: u32,
}

impl Default for WrathRandomBgBonusView {
    fn default() -> Self {
        Self {
            has_won_today: false,
            win_honor_amount: 3720,
            win_arena_amount: 25,
            loss_honor_amount: 620,
        }
    }
}

/// VM-side 3.3.5a LFR Browser, LFD/LFR Choice Tree, Vendor Item Refund, Group Roles, Ready Check,
/// XP-Disabled, PaperDoll Expertise/ShieldBlock, and Player Facing state.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathLfrRefundUiState {
    pub joined_type_id: Option<u32>,
    pub joined_lfg_id: Option<u32>,
    pub entries: Vec<WrathLfrSearchEntryView>,
    pub lfr_revision: u64,
    pub refunds_by_guid: HashMap<u64, WrathItemRefundView>,
    pub requested_refund_guids: HashSet<u64>,
    pub member_roles: HashMap<u64, u8>,
    pub ready_check_answers: HashMap<u64, bool>,
    pub xp_user_disabled: bool,
    pub random_bg_bonus: WrathRandomBgBonusView,
    pub collapsed_headers: HashSet<i64>,
    pub enabled_dungeons: HashSet<u32>,
    pub player_expertise: (u32, u32),
    pub player_shield_block: u32,
    pub player_facing: f32,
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

fn value_as_string(v: Option<&Value>) -> Option<String> {
    match v {
        Some(Value::String(s)) => Some(s.to_string_lossy().into_owned()),
        Some(Value::Integer(n)) => Some(n.to_string()),
        Some(Value::Number(n)) => Some(n.to_string()),
        _ => None,
    }
}

/// Resolve a unit token (`"player"`, `"party1"`..`"party4"`, `"raid1"`..`"raid40"`, `"target"`, etc.)
/// to its GUID using [`Model`].
fn resolve_unit_guid(model: &Model, token: &str) -> Option<u64> {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return None;
    }
    if trimmed.eq_ignore_ascii_case("player") {
        let g = if model.party.own_guid != 0 {
            model.party.own_guid
        } else {
            model.unit_guids.player
        };
        return (g != 0).then_some(g);
    }
    if let Some(rest) = trimmed
        .strip_prefix("party")
        .or_else(|| trimmed.strip_prefix("PARTY"))
    {
        if let Ok(idx) = rest.parse::<usize>() {
            if (1..=4).contains(&idx) {
                if let Some(m) = model.party.members.get(idx - 1) {
                    if m.guid != 0 {
                        return Some(m.guid);
                    }
                }
            }
        }
    }
    if let Some(rest) = trimmed
        .strip_prefix("raid")
        .or_else(|| trimmed.strip_prefix("RAID"))
    {
        if let Ok(idx) = rest.parse::<usize>() {
            if idx >= 1 {
                if let Some(m) = model.party.raid.get(idx - 1) {
                    if m.guid != 0 {
                        return Some(m.guid);
                    }
                }
            }
        }
    }
    if let Some(u) = model.unit(trimmed) {
        if u.guid != 0 {
            return Some(u.guid);
        }
    }
    if let Some(u) = model.unit_named(trimmed) {
        if u.guid != 0 {
            return Some(u.guid);
        }
    }
    if let Some(m) = model
        .party
        .raid
        .iter()
        .find(|m| m.name.eq_ignore_ascii_case(trimmed))
    {
        if m.guid != 0 {
            return Some(m.guid);
        }
    }
    if let Some(m) = model
        .party
        .members
        .iter()
        .find(|m| m.name.eq_ignore_ascii_case(trimmed))
    {
        if m.guid != 0 {
            return Some(m.guid);
        }
    }
    None
}

/// Resolve `(bag, slot, is_equipped)` from the `ContainerFrame.lua` / `PaperDollFrame.lua`
/// refund native arguments to `(item_guid, item_flags, has_enchants)`.
fn resolve_refund_target(
    model: &Model,
    bag: i64,
    slot: i64,
    is_equipped: bool,
) -> Option<(u64, u32, bool)> {
    if is_equipped || bag < 0 {
        let inv_slot = if is_equipped && slot > 0 {
            slot as usize
        } else {
            bag.unsigned_abs() as usize
        };
        let view = model.inventory_slots.get(inv_slot)?.as_ref()?;
        if view.guid == 0 {
            return None;
        }
        return Some((view.guid, view.flags, !view.enchants.is_empty()));
    }
    let container = model.containers.get(&bag)?;
    let slot_u32 = u32::try_from(slot).ok()?;
    let view = container.slots.get(&slot_u32)?;
    if view.guid == 0 {
        return None;
    }
    Some((view.guid, view.flags, !view.enchants.is_empty()))
}

pub(crate) fn install(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();

    // ── LFR / Raid Browser (`LFRFrame.lua` / `LFGFrame.lua`) ──

    g.set(
        "IsListedInLFR",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_lfr_refund.joined_lfg_id.is_some())
        })?,
    )?;

    g.set(
        "GetLFGTypes",
        lua.create_function(|lua, ()| {
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string("Dungeon")?),
                Value::String(lua.create_string("Raid")?),
                Value::String(lua.create_string("Quest")?),
                Value::String(lua.create_string("Zone")?),
                Value::String(lua.create_string("Heroic Dungeon")?),
            ]))
        })?,
    )?;

    g.set(
        "CanSendLFGQuery",
        lua.create_function(|_, _: MultiValue| Ok(true))?,
    )?;

    g.set(
        "SearchLFGJoin",
        lua.create_function(|lua, args: MultiValue| {
            let type_id = value_as_i64(args.get(0)).unwrap_or(2).max(0) as u32;
            let Some(lfg_id) = value_as_i64(args.get(1)).filter(|&id| id > 0) else {
                return Ok(());
            };
            let dungeon_id = lfg_id as u32;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_lfr_refund.joined_type_id = Some(type_id);
            model.wrath_lfr_refund.joined_lfg_id = Some(dungeon_id);
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::LfgLfrJoin {
                        dungeon_id,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    g.set(
        "SearchLFGLeave",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let prev_id = model.wrath_lfr_refund.joined_lfg_id.take().unwrap_or(0);
            model.wrath_lfr_refund.joined_type_id = None;
            model.wrath_lfr_refund.entries.clear();
            if prev_id != 0 {
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::LfgLfrLeave {
                            dungeon_id: prev_id,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "SearchLFGGetJoinedID",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            match (
                model.wrath_lfr_refund.joined_type_id,
                model.wrath_lfr_refund.joined_lfg_id,
            ) {
                (Some(type_id), Some(lfg_id)) => Ok(MultiValue::from_vec(vec![
                    Value::Integer(i64::from(type_id)),
                    Value::Integer(i64::from(lfg_id)),
                ])),
                _ => Ok(MultiValue::new()),
            }
        })?,
    )?;

    g.set(
        "RefreshLFGList",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(dungeon_id) = model.wrath_lfr_refund.joined_lfg_id {
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::LfgLfrJoin {
                            dungeon_id,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(())
        })?,
    )?;

    g.set(
        "SearchLFGGetNumResults",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let count = model.wrath_lfr_refund.entries.len() as i64;
            Ok((count, count))
        })?,
    )?;

    // `SearchLFGGetResults(index)` (`LFRFrame.lua:270`, `:304`):
    // returns `(name, level, areaName, className, comment, partyMembers, status, class,
    // encountersTotal, encountersComplete, isLeader, isTank, isHealer, isDamage, bossKills,
    // spec1, spec2, spec3, armor, spellDamage, spellHeal, critMelee, critRanged, critSpell,
    // mp5, mp5Combat, attackPower, agility, maxHealth, maxPower, avgItemLevel, defenseRating,
    // dodgeRating, blockRating, parryRating, hasteRating, expertiseRating)`.
    g.set(
        "SearchLFGGetResults",
        lua.create_function(|lua, args: MultiValue| {
            let Some(index) = value_as_i64(args.front()) else {
                return Ok(MultiValue::new());
            };
            let entry = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                usize::try_from(index.wrapping_sub(1))
                    .ok()
                    .and_then(|i| model.wrath_lfr_refund.entries.get(i))
                    .cloned()
            };
            let Some(e) = entry else {
                return Ok(MultiValue::new());
            };
            let is_tank = (e.roles & 0x02) != 0;
            let is_healer = (e.roles & 0x04) != 0;
            let is_damage = (e.roles & 0x08) != 0;
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&e.name)?),
                Value::Integer(i64::from(e.level)),
                Value::String(lua.create_string(&e.area_name)?),
                Value::String(lua.create_string(&e.class_name)?),
                Value::String(lua.create_string(&e.comment)?),
                Value::Integer(i64::from(e.party_members_count)),
                Value::Integer(i64::from(e.status)),
                Value::String(lua.create_string(&e.class_file)?),
                Value::Integer(i64::from(e.encounters_total)),
                Value::Integer(i64::from(e.encounters_complete)),
                Value::Boolean(e.is_leader),
                Value::Boolean(is_tank),
                Value::Boolean(is_healer),
                Value::Boolean(is_damage),
                Value::Integer(i64::from(e.encounters_complete)),
                Value::Integer(i64::from(e.talents[0])),
                Value::Integer(i64::from(e.talents[1])),
                Value::Integer(i64::from(e.talents[2])),
                Value::Integer(i64::from(e.armor)),
                Value::Integer(i64::from(e.spell_damage)),
                Value::Integer(i64::from(e.spell_heal)),
                Value::Integer(i64::from(e.crit_melee)),
                Value::Integer(i64::from(e.crit_ranged)),
                Value::Integer(i64::from(e.crit_spell)),
                Value::Number(f64::from(e.mp5)),
                Value::Number(f64::from(e.mp5_combat)),
                Value::Integer(i64::from(e.attack_power)),
                Value::Integer(i64::from(e.agility)),
                Value::Integer(i64::from(e.max_health)),
                Value::Integer(i64::from(e.max_power)),
                Value::Number(f64::from(e.avg_item_level)),
                Value::Integer(i64::from(e.defense_rating)),
                Value::Integer(i64::from(e.dodge_rating)),
                Value::Integer(i64::from(e.block_rating)),
                Value::Integer(i64::from(e.parry_rating)),
                Value::Integer(i64::from(e.haste_rating)),
                Value::Number(f64::from(e.expertise_rating)),
            ]))
        })?,
    )?;

    // `SearchLFGGetPartyResults(index, memberIndex)` (`LFRFrame.lua:343`):
    // returns `(name, level, relationship, className, areaName, comment, isLeader, isTank,
    // isHealer, isDamage, bossKills, spec1, spec2, spec3, classFile)`.
    g.set(
        "SearchLFGGetPartyResults",
        lua.create_function(|lua, args: MultiValue| {
            let Some(index) = value_as_i64(args.get(0)) else {
                return Ok(MultiValue::new());
            };
            let Some(member_index) = value_as_i64(args.get(1)) else {
                return Ok(MultiValue::new());
            };
            let member = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                usize::try_from(index.wrapping_sub(1))
                    .ok()
                    .and_then(|i| model.wrath_lfr_refund.entries.get(i))
                    .and_then(|e| {
                        usize::try_from(member_index.wrapping_sub(1))
                            .ok()
                            .and_then(|m_idx| e.party_members.get(m_idx))
                    })
                    .cloned()
            };
            let Some(m) = member else {
                return Ok(MultiValue::new());
            };
            let is_tank = (m.roles & 0x02) != 0;
            let is_healer = (m.roles & 0x04) != 0;
            let is_damage = (m.roles & 0x08) != 0;
            let boss_kills = i64::from(m.encounter_mask.count_ones());
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&m.name)?),
                Value::Integer(i64::from(m.level)),
                Value::Nil,
                Value::String(lua.create_string(&m.class_name)?),
                Value::String(lua.create_string(&m.area_name)?),
                Value::String(lua.create_string(&m.comment)?),
                Value::Boolean(m.is_leader),
                Value::Boolean(is_tank),
                Value::Boolean(is_healer),
                Value::Boolean(is_damage),
                Value::Integer(boss_kills),
                Value::Integer(i64::from(m.talents[0])),
                Value::Integer(i64::from(m.talents[1])),
                Value::Integer(i64::from(m.talents[2])),
                Value::String(lua.create_string(&m.class_file)?),
            ]))
        })?,
    )?;

    // `SearchLFGGetEncounterResults(index, encounterIndex)` (`LFRFrame.lua:332`):
    // returns `(bossName, texture, isKilled, isIneligible)`.
    g.set(
        "SearchLFGGetEncounterResults",
        lua.create_function(|lua, args: MultiValue| {
            let Some(index) = value_as_i64(args.get(0)) else {
                return Ok(MultiValue::new());
            };
            let Some(enc_index) = value_as_i64(args.get(1)) else {
                return Ok(MultiValue::new());
            };
            if !(1..=32).contains(&enc_index) {
                return Ok(MultiValue::new());
            }
            let mask = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                usize::try_from(index.wrapping_sub(1))
                    .ok()
                    .and_then(|i| model.wrath_lfr_refund.entries.get(i))
                    .map(|e| e.encounter_mask)
            };
            let Some(mask) = mask else {
                return Ok(MultiValue::new());
            };
            let bit = 1u32 << ((enc_index - 1) as u32);
            let is_killed = (mask & bit) != 0;
            let boss_name = format!("Encounter {enc_index}");
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&boss_name)?),
                Value::Nil,
                Value::Boolean(is_killed),
                Value::Boolean(false),
            ]))
        })?,
    )?;

    g.set(
        "SearchLFGSort",
        lua.create_function(|lua, args: MultiValue| {
            let sort_key = value_as_string(args.front()).unwrap_or_default();
            {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                match sort_key.to_ascii_lowercase().as_str() {
                    "name" => model
                        .wrath_lfr_refund
                        .entries
                        .sort_by(|a, b| a.name.cmp(&b.name)),
                    "level" => model
                        .wrath_lfr_refund
                        .entries
                        .sort_by(|a, b| b.level.cmp(&a.level).then_with(|| a.name.cmp(&b.name))),
                    "class" => model.wrath_lfr_refund.entries.sort_by(|a, b| {
                        a.class_name
                            .cmp(&b.class_name)
                            .then_with(|| a.name.cmp(&b.name))
                    }),
                    "role" | "roles" => model
                        .wrath_lfr_refund
                        .entries
                        .sort_by(|a, b| b.roles.cmp(&a.roles).then_with(|| a.name.cmp(&b.name))),
                    "area" | "zone" => model.wrath_lfr_refund.entries.sort_by(|a, b| {
                        a.area_name
                            .cmp(&b.area_name)
                            .then_with(|| a.name.cmp(&b.name))
                    }),
                    _ => {}
                }
            }
            super::tick::verb(lua, |model| {
                model.raise("UPDATE_LFG_LIST", Vec::new());
                Ok(())
            })
        })?,
    )?;

    // ── Vendor Item Refund (`ContainerFrame.lua` / `MerchantFrame.lua`) ──

    // `ContainerRefundItemPurchase(bag, slot[, isEquipped])` (`0x4B4` `CMSG_ITEM_REFUND`).
    g.set(
        "ContainerRefundItemPurchase",
        lua.create_function(|lua, args: MultiValue| {
            let Some(bag) = value_as_i64(args.get(0)) else {
                return Ok(());
            };
            let slot = value_as_i64(args.get(1)).unwrap_or(0);
            let is_equipped = value_as_bool(args.get(2));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((guid, _, _)) = resolve_refund_target(&model, bag, slot, is_equipped) else {
                return Ok(());
            };
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::ItemRefund {
                        item_guid: guid,
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    // `GetContainerItemPurchaseInfo(bag, slot[, isEquipped])` (`ContainerFrame.lua:931`,
    // `MerchantFrame.lua:576`):
    // returns `(money, itemCount, refundSec, currencyCount, hasEnchants)` when an active refund
    // window is known for the slot, or 0 values (`MultiValue::new()`) otherwise.
    g.set(
        "GetContainerItemPurchaseInfo",
        lua.create_function(|lua, args: MultiValue| {
            let Some(bag) = value_as_i64(args.get(0)) else {
                return Ok(MultiValue::new());
            };
            let slot = value_as_i64(args.get(1)).unwrap_or(0);
            let is_equipped = value_as_bool(args.get(2));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((guid, flags, has_enchants)) =
                resolve_refund_target(&model, bag, slot, is_equipped)
            else {
                return Ok(MultiValue::new());
            };
            let now = model.now;
            if let Some(refund) = model.wrath_lfr_refund.refunds_by_guid.get(&guid) {
                let remaining = (refund.expires_at - now).max(0.0).floor() as i64;
                if remaining > 0 {
                    let item_count = refund
                        .extended_items
                        .iter()
                        .filter(|it| it.item_id != 0 && it.count != 0)
                        .count() as i64;
                    let currency_count = i64::from(refund.honor_point_cost > 0)
                        + i64::from(refund.arena_point_cost > 0);
                    return Ok(MultiValue::from_vec(vec![
                        Value::Integer(i64::from(refund.money_cost)),
                        Value::Integer(item_count),
                        Value::Integer(remaining),
                        Value::Integer(currency_count),
                        Value::Integer(i64::from(has_enchants)),
                    ]));
                }
            }
            if (flags & ITEM_FLAG_REFUNDABLE) != 0
                && model.wrath_lfr_refund.requested_refund_guids.insert(guid)
            {
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    model
                        .wrath_scoped_commands
                        .push_back(WrathScopedCommand::ItemRefundInfo {
                            item_guid: guid,
                            session_epoch,
                            world_generation,
                        });
                }
            }
            Ok(MultiValue::new())
        })?,
    )?;

    // `GetContainerItemPurchaseItem(bag, slot, itemIndex[, isEquipped])` (`ContainerFrame.lua`):
    // returns `(texture, itemQuantity, itemLink)`.
    g.set(
        "GetContainerItemPurchaseItem",
        lua.create_function(|lua, args: MultiValue| {
            let Some(bag) = value_as_i64(args.get(0)) else {
                return Ok(MultiValue::new());
            };
            let slot = value_as_i64(args.get(1)).unwrap_or(0);
            let Some(item_index) = value_as_i64(args.get(2)) else {
                return Ok(MultiValue::new());
            };
            let is_equipped = value_as_bool(args.get(3));
            let resolved = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some((guid, _, _)) = resolve_refund_target(&model, bag, slot, is_equipped)
                else {
                    return Ok(MultiValue::new());
                };
                let Some(refund) = model.wrath_lfr_refund.refunds_by_guid.get(&guid) else {
                    return Ok(MultiValue::new());
                };
                let idx = usize::try_from(item_index.wrapping_sub(1)).ok();
                let Some(ext) = idx.and_then(|i| {
                    refund
                        .extended_items
                        .iter()
                        .filter(|it| it.item_id != 0 && it.count != 0)
                        .nth(i)
                        .copied()
                }) else {
                    return Ok(MultiValue::new());
                };
                let (icon, link) = match model.item_templates.get(&ext.item_id) {
                    Some(tpl) => {
                        let icon = tpl
                            .icon
                            .clone()
                            .unwrap_or_else(|| "Interface\\Icons\\INV_Misc_QuestionMark".into());
                        let link = format!(
                            "|cffffffff|Hitem:{}:0:0:0:0:0:0:0:80|h[{}]|h|r",
                            ext.item_id, tpl.name
                        );
                        (icon, link)
                    }
                    None => (
                        "Interface\\Icons\\INV_Misc_QuestionMark".to_string(),
                        format!(
                            "|cffffffff|Hitem:{}:0:0:0:0:0:0:0:80|h[Item {}]|h|r",
                            ext.item_id, ext.item_id
                        ),
                    ),
                };
                (icon, ext.count, link)
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&resolved.0)?),
                Value::Integer(i64::from(resolved.1)),
                Value::String(lua.create_string(&resolved.2)?),
            ]))
        })?,
    )?;

    // `GetContainerItemPurchaseCurrency(bag, slot, currencyIndex[, isEquipped])`
    // (`ContainerFrame.lua`): returns `(texture, currencyQuantity, currencyName)`.
    g.set(
        "GetContainerItemPurchaseCurrency",
        lua.create_function(|lua, args: MultiValue| {
            let Some(bag) = value_as_i64(args.get(0)) else {
                return Ok(MultiValue::new());
            };
            let slot = value_as_i64(args.get(1)).unwrap_or(0);
            let Some(curr_index) = value_as_i64(args.get(2)) else {
                return Ok(MultiValue::new());
            };
            let is_equipped = value_as_bool(args.get(3));
            let resolved = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some((guid, _, _)) = resolve_refund_target(&model, bag, slot, is_equipped)
                else {
                    return Ok(MultiValue::new());
                };
                let Some(refund) = model.wrath_lfr_refund.refunds_by_guid.get(&guid) else {
                    return Ok(MultiValue::new());
                };
                let mut currencies: Vec<(&'static str, u32, &'static str)> = Vec::with_capacity(2);
                if refund.honor_point_cost > 0 {
                    currencies.push((
                        "Interface\\TargetingFrame\\UI-PVP-Honor",
                        refund.honor_point_cost,
                        "Honor Points",
                    ));
                }
                if refund.arena_point_cost > 0 {
                    currencies.push((
                        "Interface\\PVPFrame\\PVP-ArenaPoints-Icon",
                        refund.arena_point_cost,
                        "Arena Points",
                    ));
                }
                usize::try_from(curr_index.wrapping_sub(1))
                    .ok()
                    .and_then(|i| currencies.get(i).copied())
            };
            let Some((tex, count, name)) = resolved else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(tex)?),
                Value::Integer(i64::from(count)),
                Value::String(lua.create_string(name)?),
            ]))
        })?,
    )?;

    // ── Wintergrasp Hearth & Resurrect (`BattlefieldFrame.lua:758`) ──

    g.set(
        "CanHearthAndResurrectFromArea",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_battlefield_mgr.in_battle
                || model.wrath_battlefield_mgr.active_battle_id != 0)
        })?,
    )?;

    g.set(
        "HearthAndResurrectFromArea",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::HearthAndResurrect {
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    // ── Group Member LFG Roles (`UnitGroupRolesAssigned`), Ready Check (`GetReadyCheckStatus`,
    // `GetReadyCheckTimeLeft`), XP User Disabled (`IsXPUserDisabled`), and Random BG Bonuses ──

    // `UnitGroupRolesAssigned(unit)` (`0x0052C220`, `PartyMemberFrame.lua`, `UnitFrame.lua`):
    // returns `"TANK"`, `"HEALER"`, `"DAMAGER"`, or `"NONE"`.
    g.set(
        "UnitGroupRolesAssigned",
        lua.create_function(|lua, args: MultiValue| {
            let Some(token) = value_as_string(args.front()) else {
                return Ok("NONE");
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let roles = if let Some(guid) = resolve_unit_guid(&model, &token) {
                model
                    .wrath_lfr_refund
                    .member_roles
                    .get(&guid)
                    .copied()
                    .unwrap_or_else(|| {
                        if guid == model.party.own_guid || guid == model.unit_guids.player {
                            model.wrath_lfg.roles
                        } else {
                            0
                        }
                    })
            } else if token.trim().eq_ignore_ascii_case("player") {
                model.wrath_lfg.roles
            } else {
                0
            };
            let label = if (roles & 0x02) != 0 {
                "TANK"
            } else if (roles & 0x04) != 0 {
                "HEALER"
            } else if (roles & 0x08) != 0 {
                "DAMAGER"
            } else {
                "NONE"
            };
            Ok(label)
        })?,
    )?;

    // `GetReadyCheckStatus(unit)` (`0x0052B460`, `PartyMemberFrame.lua:289`, `RaidFrame.lua`):
    // returns `"ready"`, `"notready"`, `"waiting"`, or `nil` when no ready check is active.
    g.set(
        "GetReadyCheckStatus",
        lua.create_function(|lua, args: MultiValue| {
            let Some(token) = value_as_string(args.front()) else {
                return Ok(Value::Nil);
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let active = model
                .ready_check
                .deadline
                .is_some_and(|deadline| model.now < deadline)
                || !model.wrath_lfr_refund.ready_check_answers.is_empty();
            if !active {
                return Ok(Value::Nil);
            }
            let Some(guid) = resolve_unit_guid(&model, &token) else {
                return Ok(Value::Nil);
            };
            let in_group = guid == model.party.own_guid
                || guid == model.unit_guids.player
                || model.party.members.iter().any(|m| m.guid == guid)
                || model.party.raid.iter().any(|m| m.guid == guid);
            if !in_group {
                return Ok(Value::Nil);
            }
            let status = if let Some(&ready) = model.wrath_lfr_refund.ready_check_answers.get(&guid)
            {
                if ready { "ready" } else { "notready" }
            } else if model.ready_check.unanswered.contains(&guid) {
                "waiting"
            } else if guid == model.party.leader_guid {
                "ready"
            } else {
                "waiting"
            };
            Ok(Value::String(lua.create_string(status)?))
        })?,
    )?;

    // `GetReadyCheckTimeLeft()` (`ReadyCheck.lua`): remaining seconds on the active ready check.
    g.set(
        "GetReadyCheckTimeLeft",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let remaining = model
                .ready_check
                .deadline
                .map_or(0.0, |deadline| (deadline - model.now).max(0.0));
            Ok(remaining)
        })?,
    )?;

    // `IsXPUserDisabled()` (`0x0060F240`, `MainMenuBar.lua`, `ReputationFrame.lua`):
    // checks `PLAYER_FLAGS & 0x0100_0000` (`PLAYER_FLAGS_NO_XP_GAIN`) projected from the player.
    g.set(
        "IsXPUserDisabled",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_lfr_refund.xp_user_disabled)
        })?,
    )?;

    // `GetRandomBGHonorCurrencyBonuses()` (`PVPFrame.lua:606`):
    // `GetRandomBGHonorCurrencyBonuses()` (`PVPFrame.lua:606`):
    // returns `(hasWon, winHonorAmount, winArenaAmount, lossHonorAmount)`.
    g.set(
        "GetRandomBGHonorCurrencyBonuses",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let b = model.wrath_lfr_refund.random_bg_bonus;
            Ok((
                b.has_won_today,
                i64::from(b.win_honor_amount),
                i64::from(b.win_arena_amount),
                i64::from(b.loss_honor_amount),
            ))
        })?,
    )?;

    // ── LFD / LFR Queue Choice Tree, Random Dungeons, Backfill, & Role-Check Completion ──

    // `GetNumRandomDungeons()` (`LFDFrame.lua:206`): count of random dungeons (`kind == 6` in
    // `lfg_dungeons`, falling back to `player_dungeons` with `(slot >> 24) == 6`).
    g.set(
        "GetNumRandomDungeons",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let dbc_count = model.lfg_dungeons.iter().filter(|d| d.kind == 6).count();
            if dbc_count > 0 {
                return Ok(dbc_count as i64);
            }
            let reward_count = model
                .wrath_lfg
                .player_dungeons
                .iter()
                .filter(|d| (d.slot >> 24) == 6)
                .count();
            Ok(reward_count as i64)
        })?,
    )?;

    // `GetLFGRandomDungeonInfo(index)` (`LFDFrame.lua:207`): returns `(id, name)` for the
    // 1-based random dungeon entry.
    g.set(
        "GetLFGRandomDungeonInfo",
        lua.create_function(|lua, args: MultiValue| {
            let Some(index) = value_as_i64(args.front()).filter(|&n| n >= 1) else {
                return Ok(MultiValue::new());
            };
            let idx = (index - 1) as usize;
            let resolved = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                if let Some(d) = model.lfg_dungeons.iter().filter(|d| d.kind == 6).nth(idx) {
                    Some((d.id, d.name.clone()))
                } else {
                    model
                        .wrath_lfg
                        .player_dungeons
                        .iter()
                        .filter(|d| (d.slot >> 24) == 6)
                        .nth(idx)
                        .map(|d| {
                            let id = d.slot & 0x00FF_FFFF;
                            (id, format!("Random Dungeon #{id}"))
                        })
                }
            };
            let Some((id, name)) = resolved else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::Integer(i64::from(id)),
                Value::String(lua.create_string(&name)?),
            ]))
        })?,
    )?;

    // `GetLFDChoiceOrder([table])` (`LFDFrame.lua:513`) and `GetLFRChoiceOrder([table])`
    // (`LFRFrame.lua:128`): fills `table` with negative category header IDs followed by positive
    // dungeon IDs from `model.lfg_dungeons`.
    for (verb, is_raid) in [("GetLFDChoiceOrder", false), ("GetLFRChoiceOrder", true)] {
        g.set(
            verb,
            lua.create_function(move |lua, arg: Option<Value>| {
                let tbl = match arg {
                    Some(Value::Table(t)) => {
                        t.clear()?;
                        t
                    }
                    _ => lua.create_table()?,
                };
                let rows: Vec<(u32, u32)> = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    model
                        .lfg_dungeons
                        .iter()
                        .filter(|d| {
                            if is_raid {
                                d.kind == 2
                            } else {
                                d.kind != 2 && d.kind != 6
                            }
                        })
                        .map(|d| (d.kind.max(1), d.id))
                        .collect()
                };
                let mut pos = 1i64;
                let mut seen_groups: Vec<u32> = Vec::new();
                for &(group_id, _) in &rows {
                    if !seen_groups.contains(&group_id) {
                        seen_groups.push(group_id);
                    }
                }
                for group_id in seen_groups {
                    tbl.set(pos, -i64::from(group_id))?;
                    pos += 1;
                    for &(g_id, d_id) in &rows {
                        if g_id == group_id {
                            tbl.set(pos, i64::from(d_id))?;
                            pos += 1;
                        }
                    }
                }
                Ok(Value::Table(tbl))
            })?,
        )?;
    }

    // `GetLFDChoiceInfo([table])` (`LFDFrame.lua:514`) and `GetLFRChoiceInfo([table])`
    // (`LFRFrame.lua:129`): populates `table[id]` with the 14-element `LFG_RETURN_VALUES` array
    // (`LFGFrame.lua:19-34`): `{ name, typeID, minLevel, maxLevel, recLevel, minRecLevel,
    // maxRecLevel, expansionLevel, groupID, textureFilename, difficulty, maxPlayers,
    // description, isHoliday }`.
    for (verb, is_raid) in [("GetLFDChoiceInfo", false), ("GetLFRChoiceInfo", true)] {
        g.set(
            verb,
            lua.create_function(move |lua, arg: Option<Value>| {
                let tbl = match arg {
                    Some(Value::Table(t)) => t,
                    _ => lua.create_table()?,
                };
                let rows = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    model
                        .lfg_dungeons
                        .iter()
                        .filter(|d| {
                            if is_raid {
                                d.kind == 2
                            } else {
                                d.kind != 2 && d.kind != 6
                            }
                        })
                        .cloned()
                        .collect::<Vec<_>>()
                };
                let mut seen_groups: HashSet<u32> = HashSet::new();
                for d in rows {
                    let group_id = d.kind.max(1);
                    if seen_groups.insert(group_id) {
                        let hdr_name = match group_id {
                            2 => "Wrath of the Lich King Raids",
                            5 => "Wrath of the Lich King Heroic",
                            _ => "Dungeons",
                        };
                        let hdr = lua.create_table()?;
                        hdr.set(1, hdr_name)?;
                        hdr.set(2, i64::from(group_id))?;
                        hdr.set(3, 1i64)?;
                        hdr.set(4, 80i64)?;
                        hdr.set(5, 80i64)?;
                        hdr.set(6, 1i64)?;
                        hdr.set(7, 80i64)?;
                        hdr.set(8, 2i64)?;
                        hdr.set(9, 0i64)?;
                        hdr.set(10, "")?;
                        hdr.set(11, 0i64)?;
                        hdr.set(12, 0i64)?;
                        hdr.set(13, "")?;
                        hdr.set(14, false)?;
                        tbl.set(-i64::from(group_id), hdr)?;
                    }
                    let rec_level = (d.min_level + d.max_level) / 2;
                    let expansion = if d.max_level > 70 {
                        2i64
                    } else if d.max_level > 60 {
                        1i64
                    } else {
                        0i64
                    };
                    let difficulty = i64::from(d.kind == 5);
                    let max_players = if d.kind == 2 { 25i64 } else { 5i64 };
                    let info = lua.create_table()?;
                    info.set(1, d.name.as_str())?;
                    info.set(2, i64::from(group_id))?;
                    info.set(3, i64::from(d.min_level))?;
                    info.set(4, i64::from(d.max_level))?;
                    info.set(5, i64::from(rec_level))?;
                    info.set(6, i64::from(d.min_level))?;
                    info.set(7, i64::from(d.max_level))?;
                    info.set(8, expansion)?;
                    info.set(9, i64::from(group_id))?;
                    info.set(10, d.texture.as_str())?;
                    info.set(11, difficulty)?;
                    info.set(12, max_players)?;
                    info.set(13, "")?;
                    info.set(14, false)?;
                    tbl.set(i64::from(d.id), info)?;
                }
                Ok(Value::Table(tbl))
            })?,
        )?;
    }

    // `GetLFDChoiceCollapseState([table])` (`LFDFrame.lua:515`) and
    // `GetLFRChoiceCollapseState([table])` (`LFRFrame.lua:130`).
    for verb in ["GetLFDChoiceCollapseState", "GetLFRChoiceCollapseState"] {
        g.set(
            verb,
            lua.create_function(|lua, arg: Option<Value>| {
                let tbl = match arg {
                    Some(Value::Table(t)) => t,
                    _ => lua.create_table()?,
                };
                let (collapsed, ids): (HashSet<i64>, Vec<(u32, u32)>) = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    (
                        model.wrath_lfr_refund.collapsed_headers.clone(),
                        model
                            .lfg_dungeons
                            .iter()
                            .map(|d| (d.kind.max(1), d.id))
                            .collect(),
                    )
                };
                for (group_id, dungeon_id) in ids {
                    let h_id = -i64::from(group_id);
                    tbl.set(h_id, collapsed.contains(&h_id))?;
                    let d_id = i64::from(dungeon_id);
                    tbl.set(d_id, collapsed.contains(&d_id))?;
                }
                for &h_id in &collapsed {
                    tbl.set(h_id, true)?;
                }
                Ok(Value::Table(tbl))
            })?,
        )?;
    }

    // `SetLFGHeaderCollapsed(headerID, isCollapsed)` (`LFDFrame.lua:687`, `LFRFrame.lua:206`).
    g.set(
        "SetLFGHeaderCollapsed",
        lua.create_function(|lua, args: MultiValue| {
            let Some(header_id) = value_as_i64(args.get(0)) else {
                return Ok(());
            };
            let is_collapsed = value_as_bool(args.get(1));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if is_collapsed {
                model.wrath_lfr_refund.collapsed_headers.insert(header_id);
            } else {
                model.wrath_lfr_refund.collapsed_headers.remove(&header_id);
            }
            Ok(())
        })?,
    )?;

    // `GetLFDChoiceEnabledState([table])` (`LFDFrame.lua:516`) and
    // `GetLFRChoiceEnabledState([table])` (`LFRFrame.lua:131`).
    for verb in ["GetLFDChoiceEnabledState", "GetLFRChoiceEnabledState"] {
        g.set(
            verb,
            lua.create_function(|lua, arg: Option<Value>| {
                let tbl = match arg {
                    Some(Value::Table(t)) => t,
                    _ => lua.create_table()?,
                };
                let (enabled, selected, all_ids): (HashSet<u32>, Vec<u32>, Vec<u32>) = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    (
                        model.wrath_lfr_refund.enabled_dungeons.clone(),
                        model.wrath_lfg.selected_slots.clone(),
                        model.lfg_dungeons.iter().map(|d| d.id).collect(),
                    )
                };
                for id in all_ids {
                    let is_on = enabled.contains(&id)
                        || selected.iter().any(|&s| (s & 0x00FF_FFFF) == id);
                    tbl.set(i64::from(id), is_on)?;
                }
                for &id in &enabled {
                    tbl.set(i64::from(id), true)?;
                }
                Ok(Value::Table(tbl))
            })?,
        )?;
    }

    // `SetLFGDungeonEnabled(dungeonID, isEnabled)` (`LFDFrame.lua:695`, `LFRFrame.lua:213`).
    g.set(
        "SetLFGDungeonEnabled",
        lua.create_function(|lua, args: MultiValue| {
            let Some(raw_id) = value_as_i64(args.get(0)) else {
                return Ok(());
            };
            let is_enabled = value_as_bool(args.get(1));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let target_ids: Vec<(u32, u32)> = if raw_id < 0 {
                let group_id = (-raw_id) as u32;
                model
                    .lfg_dungeons
                    .iter()
                    .filter(|d| d.kind.max(1) == group_id)
                    .map(|d| (d.kind.max(1), d.id))
                    .collect()
            } else if raw_id > 0 {
                let id = raw_id as u32;
                let kind = model
                    .lfg_dungeons
                    .iter()
                    .find(|d| d.id == id)
                    .map_or(1, |d| d.kind.max(1));
                vec![(kind, id)]
            } else {
                Vec::new()
            };
            for (kind, id) in target_ids {
                if is_enabled {
                    model.wrath_lfr_refund.enabled_dungeons.insert(id);
                    let slot = (id & 0x00FF_FFFF) | ((kind & 0xFF) << 24);
                    if !model
                        .wrath_lfg
                        .selected_slots
                        .iter()
                        .any(|&s| (s & 0x00FF_FFFF) == id)
                        && model.wrath_lfg.selected_slots.len() < 50
                    {
                        model.wrath_lfg.selected_slots.push(slot);
                    }
                } else {
                    model.wrath_lfr_refund.enabled_dungeons.remove(&id);
                    model
                        .wrath_lfg
                        .selected_slots
                        .retain(|&s| (s & 0x00FF_FFFF) != id);
                }
            }
            Ok(())
        })?,
    )?;

    // `GetLFDChoiceLockedState([table])` (`LFDFrame.lua:517`) and
    // `GetLFRChoiceLockedState([table])` (`LFRFrame.lua:132`).
    for verb in ["GetLFDChoiceLockedState", "GetLFRChoiceLockedState"] {
        g.set(
            verb,
            lua.create_function(|lua, arg: Option<Value>| {
                let tbl = match arg {
                    Some(Value::Table(t)) => {
                        t.clear()?;
                        t
                    }
                    _ => lua.create_table()?,
                };
                let locks: Vec<(u32, u32)> = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    let mut out = model.wrath_lfg.player_lock.clone();
                    for member in &model.wrath_lfg.party_lock {
                        for &(slot, reason) in &member.locks {
                            if reason != 0 {
                                out.push((slot, reason));
                            }
                        }
                    }
                    out
                };
                for (slot, reason) in locks {
                    if reason != 0 {
                        let id = slot & 0x00FF_FFFF;
                        tbl.set(i64::from(id), i64::from(reason))?;
                    }
                }
                Ok(Value::Table(tbl))
            })?,
        )?;
    }

    // `GetLFDLockPlayerCount()` (`LFDFrame.lua:618`): 1 (local player) + party_lock rows when
    // player lock info has been received, matching `GetLFDLockInfo(dungeonID, playerIndex)`.
    g.set(
        "GetLFDLockPlayerCount",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if !model.wrath_lfg.player_lock_valid {
                return Ok(0i64);
            }
            Ok(1 + model.wrath_lfg.party_lock.len() as i64)
        })?,
    )?;

    // `CompleteLFGRoleCheck(isReady)` (`LFGFrame.lua:258`): confirms the local player's role
    // selection (`CMSG_LFG_SET_ROLES`) when `isReady` is true, or cancels the role check
    // (`CMSG_LFG_LEAVE`) when `isReady` is false.
    g.set(
        "CompleteLFGRoleCheck",
        lua.create_function(|lua, args: MultiValue| {
            let is_ready = value_as_bool(args.front());
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if is_ready {
                let roles = model.wrath_lfg.roles;
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::LfgSetRoles {
                        roles,
                        session_epoch,
                        world_generation,
                    });
            } else {
                model
                    .wrath_scoped_commands
                    .push_back(WrathScopedCommand::LfgLeave {
                        session_epoch,
                        world_generation,
                    });
            }
            Ok(())
        })?,
    )?;

    // `CanPartyLFGBackfill()` (`LFDFrame.lua:1022`): true when in an active LFD dungeon group
    // (`lfg_joined`), not currently queued, and the party has fewer than 4 other members.
    g.set(
        "CanPartyLFGBackfill",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_lfg.lfg_joined
                && !model.wrath_lfg.queued
                && model.party.members.len() < 4)
        })?,
    )?;

    // `GetPartyLFGBackfillInfo()` (`LFDFrame.lua:1032`): returns `(dungeonName, lfgID, typeID)`
    // for the current LFD instance.
    g.set(
        "GetPartyLFGBackfillInfo",
        lua.create_function(|lua, ()| {
            let (name, lfg_id, type_id) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let raw_slot = model
                    .wrath_lfg
                    .queued_dungeons
                    .first()
                    .or_else(|| model.wrath_lfg.selected_slots.first())
                    .copied()
                    .unwrap_or(0);
                let lfg_id = raw_slot & 0x00FF_FFFF;
                let slot_type = (raw_slot >> 24).max(1);
                if let Some(d) = model.lfg_dungeons.iter().find(|d| d.id == lfg_id) {
                    (d.name.clone(), d.id, d.kind.max(1))
                } else {
                    (format!("Dungeon #{lfg_id}"), lfg_id, slot_type)
                }
            };
            Ok((name, i64::from(lfg_id), i64::from(type_id)))
        })?,
    )?;

    // `PartyLFGStartBackfill()` (`LFDFrame.lua:1027`): queues the active LFD party for
    // replacement members via `WrathScopedCommand::LfgJoin`.
    g.set(
        "PartyLFGStartBackfill",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            let mut slots = model.wrath_lfg.queued_dungeons.clone();
            if slots.is_empty() {
                slots = model.wrath_lfg.selected_slots.clone();
            }
            let comment = model.wrath_lfg.comment.clone();
            let roles = model.wrath_lfg.roles;
            let no_partial_clear = model.wrath_lfg.no_partial_clear;
            let achievements = model.wrath_lfg.achievements;
            model
                .wrath_scoped_commands
                .push_back(WrathScopedCommand::LfgJoin {
                    slots,
                    comment,
                    roles,
                    no_partial_clear,
                    achievements,
                    needs: [0, 0, 0],
                    session_epoch,
                    world_generation,
                });
            Ok(())
        })?,
    )?;

    // ── PaperDoll Combat Stats (`GetExpertise`, `GetExpertisePercent`, `GetShieldBlock`,
    // `GetDodgeBlockParryChanceFromDefense`, `GetAttackPowerForStat`) & `GetPlayerFacing` ──

    // `GetExpertise()` (`PaperDollFrame.lua:1026`): returns `(expertise, offhandExpertise)`
    // projected from `PLAYER_EXPERTISE` (`1027`) and `PLAYER_OFFHAND_EXPERTISE` (`1028`).
    g.set(
        "GetExpertise",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let (mh, oh) = model.wrath_lfr_refund.player_expertise;
            Ok((i64::from(mh), i64::from(oh)))
        })?,
    )?;

    // `GetExpertisePercent()` (`PaperDollFrame.lua:1027`): returns
    // `(expertisePercent, offhandExpertisePercent)` (`0.25%` dodge/parry reduction per point).
    g.set(
        "GetExpertisePercent",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let (mh, oh) = model.wrath_lfr_refund.player_expertise;
            Ok((f64::from(mh) * 0.25, f64::from(oh) * 0.25))
        })?,
    )?;

    // `GetShieldBlock()` (`PaperDollFrame.lua:938`): returns the player's shield block value
    // projected from `PLAYER_SHIELD_BLOCK` (`1039`).
    g.set(
        "GetShieldBlock",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(model.wrath_lfr_refund.player_shield_block))
        })?,
    )?;

    // `GetDodgeBlockParryChanceFromDefense()` (`PaperDollFrame.lua:892`): in 3.3.5a, each point
    // of effective Defense skill above base (`level * 5`) adds `0.04%` to Dodge, Block, and Parry.
    g.set(
        "GetDodgeBlockParryChanceFromDefense",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let level = model.unit("player").map_or(0, |u| u.level as i32);
            let (base_plus_perm, temp) = model
                .player_combat_stats
                .as_ref()
                .or_else(|| model.unit("player").map(|u| &u.combat))
                .map_or((0, 0), |c| c.defense_skill);
            let effective = base_plus_perm + temp;
            let base_defense = level * 5;
            if effective <= 0 || base_defense <= 0 {
                return Ok(0.0f64);
            }
            Ok(f64::from((effective - base_defense).max(0)) * 0.04)
        })?,
    )?;

    // `GetAttackPowerForStat(statIndex, effectiveStat)` (`PaperDollFrame.lua:272`):
    // computes melee Attack Power granted by `effectiveStat` for `statIndex` (`1 = Strength`,
    // `2 = Agility`) according to the player's 3.3.5a class formula.
    g.set(
        "GetAttackPowerForStat",
        lua.create_function(|lua, args: MultiValue| {
            let stat_index = value_as_i64(args.get(0)).unwrap_or(0);
            let effective_stat = value_as_i64(args.get(1)).unwrap_or(0).max(0);
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let class_id = if model.player_req.class_id != 0 {
                model.player_req.class_id
            } else {
                match model
                    .unit("player")
                    .and_then(|u| u.class_file.as_deref())
                {
                    Some("WARRIOR") => 1,
                    Some("PALADIN") => 2,
                    Some("HUNTER") => 3,
                    Some("ROGUE") => 4,
                    Some("PRIEST") => 5,
                    Some("DEATHKNIGHT") => 6,
                    Some("SHAMAN") => 7,
                    Some("MAGE") => 8,
                    Some("WARLOCK") => 9,
                    Some("DRUID") => 11,
                    _ => 1,
                }
            };
            let ap = match stat_index {
                // Strength (1): Warrior(1), Paladin(2), DeathKnight(6), Druid(11) -> 2*stat - 20;
                // others -> 1*stat - 10.
                1 => match class_id {
                    1 | 2 | 6 | 11 => (effective_stat * 2 - 20).max(0),
                    _ => (effective_stat - 10).max(0),
                },
                // Agility (2): Hunter(3), Rogue(4), Shaman(7) -> 1*stat - 10; others -> 0.
                2 => match class_id {
                    3 | 4 | 7 => (effective_stat - 10).max(0),
                    _ => 0,
                },
                _ => 0,
            };
            Ok(ap)
        })?,
    )?;

    // `GetPlayerFacing()` (`Minimap.lua`, `WorldMapFrame.lua`): player world yaw orientation in
    // radians `[0, 2*PI)`.
    g.set(
        "GetPlayerFacing",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(f64::from(model.wrath_lfr_refund.player_facing))
        })?,
    )?;

    Ok(())
}

impl UiScript {
    /// Update the VM's 3.3.5a LFR / Raid Browser search list from `SMSG_LFG_LFR_LIST` (`0x360`).
    /// Returns `true` when the revision advanced so the feed fires `UPDATE_LFG_LIST`.
    pub fn set_wrath_lfr_list(
        &mut self,
        entries: Vec<WrathLfrSearchEntryView>,
        revision: u64,
    ) -> bool {
        let mut model = self.model_mut();
        if model.wrath_lfr_refund.lfr_revision == revision
            && model.wrath_lfr_refund.entries == entries
        {
            return false;
        }
        model.wrath_lfr_refund.entries = entries;
        model.wrath_lfr_refund.lfr_revision = revision;
        true
    }

    /// Seat or refresh one item's 2-hour vendor refund info from `SMSG_ITEM_REFUND_INFO_RESPONSE` (`0x4B2`).
    pub fn set_wrath_item_refund_info(&mut self, view: WrathItemRefundView) {
        let mut model = self.model_mut();
        model
            .wrath_lfr_refund
            .requested_refund_guids
            .insert(view.item_guid);
        model
            .wrath_lfr_refund
            .refunds_by_guid
            .insert(view.item_guid, view);
    }

    /// Clear a refunded item's cached refund entry on `SMSG_ITEM_REFUND_RESULT` (`0x4B5`).
    pub fn clear_wrath_item_refund_info(&mut self, item_guid: u64) {
        let mut model = self.model_mut();
        model.wrath_lfr_refund.refunds_by_guid.remove(&item_guid);
        model
            .wrath_lfr_refund
            .requested_refund_guids
            .remove(&item_guid);
    }

    /// Update the per-GUID LFG role assignments from `SMSG_GROUP_LIST` (`0x07D`).
    pub fn set_wrath_group_member_roles(&mut self, roles: HashMap<u64, u8>) -> bool {
        let mut model = self.model_mut();
        if model.wrath_lfr_refund.member_roles == roles {
            return false;
        }
        model.wrath_lfr_refund.member_roles = roles;
        true
    }

    /// Record a ready-check start or member response for 3.3.5a `GetReadyCheckStatus(unit)`.
    pub fn set_wrath_ready_check_answers(&mut self, answers: HashMap<u64, bool>) {
        self.model_mut().wrath_lfr_refund.ready_check_answers = answers;
    }

    /// Project `PLAYER_FLAGS & 0x0100_0000 != 0` (`PLAYER_FLAGS_NO_XP_GAIN`) for `IsXPUserDisabled()`.
    pub fn set_wrath_xp_user_disabled(&mut self, disabled: bool) -> bool {
        let mut model = self.model_mut();
        if model.wrath_lfr_refund.xp_user_disabled == disabled {
            return false;
        }
        model.wrath_lfr_refund.xp_user_disabled = disabled;
        true
    }

    /// Project `PLAYER_EXPERTISE` (`1027`) and `PLAYER_OFFHAND_EXPERTISE` (`1028`) for
    /// `GetExpertise()` and `GetExpertisePercent()`.
    pub fn set_wrath_player_expertise(&mut self, mainhand: u32, offhand: u32) -> bool {
        let mut model = self.model_mut();
        if model.wrath_lfr_refund.player_expertise == (mainhand, offhand) {
            return false;
        }
        model.wrath_lfr_refund.player_expertise = (mainhand, offhand);
        true
    }

    /// Project `PLAYER_SHIELD_BLOCK` (`1039`) for `GetShieldBlock()`.
    pub fn set_wrath_player_shield_block(&mut self, block_value: u32) -> bool {
        let mut model = self.model_mut();
        if model.wrath_lfr_refund.player_shield_block == block_value {
            return false;
        }
        model.wrath_lfr_refund.player_shield_block = block_value;
        true
    }

    /// Project the player's world yaw orientation in radians for `GetPlayerFacing()`.
    pub fn set_wrath_player_facing(&mut self, facing: f32) {
        self.model_mut().wrath_lfr_refund.player_facing = facing;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::script::{
        ContainerSlot, ContainerState, LfgDungeon, PartyMemberInfo, PartyState, UiTarget,
        UnitCombatStats, UnitState,
    };

    #[test]
    fn lfr_browser_join_results_sort_and_leave_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 1);

        assert!(!s.eval::<bool>("return IsListedInLFR()").unwrap());
        let (t1, t2): (String, String) = s.eval("return GetLFGTypes()").unwrap();
        assert_eq!(t1, "Dungeon");
        assert_eq!(t2, "Raid");

        s.run("SearchLFGJoin(2, 279)").unwrap();
        assert!(s.eval::<bool>("return IsListedInLFR()").unwrap());
        let (jt, jid): (i64, i64) = s.eval("return SearchLFGGetJoinedID()").unwrap();
        assert_eq!((jt, jid), (2, 279));

        assert!(s.set_wrath_lfr_list(
            vec![
                WrathLfrSearchEntryView {
                    guid: 0x101,
                    name: "Zuljin".into(),
                    level: 80,
                    area_name: "Dalaran".into(),
                    class_name: "Paladin".into(),
                    class_file: "PALADIN".into(),
                    comment: "Tank LFG".into(),
                    party_members_count: 0,
                    status: 1,
                    encounters_total: 12,
                    encounters_complete: 4,
                    encounter_mask: 0b1111,
                    is_leader: true,
                    roles: 0x02,
                    ..Default::default()
                },
                WrathLfrSearchEntryView {
                    guid: 0x102,
                    name: "Arthas".into(),
                    level: 80,
                    area_name: "Icecrown".into(),
                    class_name: "Death Knight".into(),
                    class_file: "DEATHKNIGHT".into(),
                    comment: "DPS".into(),
                    party_members_count: 0,
                    status: 1,
                    encounters_total: 12,
                    encounters_complete: 0,
                    encounter_mask: 0,
                    is_leader: false,
                    roles: 0x08,
                    ..Default::default()
                },
            ],
            1,
        ));

        let (total, shown): (i64, i64) = s.eval("return SearchLFGGetNumResults()").unwrap();
        assert_eq!((total, shown), (2, 2));

        s.run("SearchLFGSort('name')").unwrap();
        let (first_name, is_tank, is_dps): (String, bool, bool) = s
            .eval("local n, _, _, _, _, _, _, _, _, _, _, t, _, d = SearchLFGGetResults(1) return n, t, d")
            .unwrap();
        assert_eq!(first_name, "Arthas");
        assert!(!is_tank);
        assert!(is_dps);

        s.run("SearchLFGLeave()").unwrap();
        assert!(!s.eval::<bool>("return IsListedInLFR()").unwrap());
    }

    #[test]
    fn item_refund_group_roles_and_ready_check_natives_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 1);

        // Empty slot returns 0 values
        assert_eq!(
            s.eval::<i64>("return select('#', GetContainerItemPurchaseInfo(0, 1))")
                .unwrap(),
            0
        );

        // Bag 0 slot 1 with ITEM_FLAG_REFUNDABLE
        let item_guid = 0x4000_0000_0000_9999u64;
        let mut slots = HashMap::new();
        slots.insert(
            1,
            ContainerSlot {
                guid: item_guid,
                item_id: 50000,
                flags: ITEM_FLAG_REFUNDABLE,
                ..Default::default()
            },
        );
        s.set_container(
            0,
            ContainerState {
                name: None,
                num_slots: 16,
                slots,
            },
        );

        s.set_wrath_item_refund_info(WrathItemRefundView {
            item_guid,
            money_cost: 25_0000,
            honor_point_cost: 1200,
            arena_point_cost: 0,
            extended_items: vec![WrathRefundExtendedItemView {
                item_id: 49426,
                count: 60,
            }],
            expires_at: 3600.0,
            revision: 1,
        });

        let (money, item_cnt, sec, curr_cnt, ench): (i64, i64, i64, i64, i64) = s
            .eval("return GetContainerItemPurchaseInfo(0, 1)")
            .unwrap();
        assert_eq!(money, 25_0000);
        assert_eq!(item_cnt, 1);
        assert_eq!(sec, 3600);
        assert_eq!(curr_cnt, 1);
        assert_eq!(ench, 0);

        let (_, qty): (String, i64) = s
            .eval("local t, q = GetContainerItemPurchaseItem(0, 1, 1) return t, q")
            .unwrap();
        assert_eq!(qty, 60);

        let (_, cqty, cname): (String, i64, String) = s
            .eval("return GetContainerItemPurchaseCurrency(0, 1, 1)")
            .unwrap();
        assert_eq!(cqty, 1200);
        assert_eq!(cname, "Honor Points");

        // Group roles and ready check status
        s.set_party(PartyState {
            own_guid: 0x10,
            leader_guid: 0x10,
            members: vec![PartyMemberInfo {
                name: "Bob".into(),
                guid: 0x20,
            }],
            ..Default::default()
        });
        let mut roles = HashMap::new();
        roles.insert(0x10, 0x02); // TANK
        roles.insert(0x20, 0x04); // HEALER
        s.set_wrath_group_member_roles(roles);

        assert_eq!(
            s.eval::<String>("return UnitGroupRolesAssigned('player')")
                .unwrap(),
            "TANK"
        );
        assert_eq!(
            s.eval::<String>("return UnitGroupRolesAssigned('party1')")
                .unwrap(),
            "HEALER"
        );

        let mut answers = HashMap::new();
        answers.insert(0x10, true);
        answers.insert(0x20, false);
        s.set_wrath_ready_check_answers(answers);
        assert_eq!(
            s.eval::<String>("return GetReadyCheckStatus('player')")
                .unwrap(),
            "ready"
        );
        assert_eq!(
            s.eval::<String>("return GetReadyCheckStatus('party1')")
                .unwrap(),
            "notready"
        );

        assert!(!s.eval::<bool>("return IsXPUserDisabled()").unwrap());
        s.set_wrath_xp_user_disabled(true);
        assert!(s.eval::<bool>("return IsXPUserDisabled()").unwrap());
    }

    #[test]
    fn lfd_choice_tree_random_dungeons_backfill_and_paperdoll_combat_stats_roundtrip() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 1);

        s.set_lfg_dungeons(vec![
            LfgDungeon {
                id: 204,
                name: "Utgarde Keep".into(),
                texture: "UtgardeKeep".into(),
                min_level: 68,
                max_level: 72,
                kind: 1,
                side: -1,
            },
            LfgDungeon {
                id: 279,
                name: "Icecrown Citadel (10)".into(),
                texture: "IcecrownCitadel".into(),
                min_level: 80,
                max_level: 80,
                kind: 2,
                side: -1,
            },
            LfgDungeon {
                id: 262,
                name: "Random Lich King Heroic".into(),
                texture: "RandomLKHeroic".into(),
                min_level: 80,
                max_level: 80,
                kind: 6,
                side: -1,
            },
        ]);

        assert_eq!(s.eval::<i64>("return GetNumRandomDungeons()").unwrap(), 1);
        let (rid, rname): (i64, String) = s.eval("return GetLFGRandomDungeonInfo(1)").unwrap();
        assert_eq!((rid, rname.as_str()), (262, "Random Lich King Heroic"));

        let (hdr_id, d_id, d_name): (i64, i64, String) = s
            .eval(
                r#"
                local ord = GetLFDChoiceOrder()
                local info = GetLFDChoiceInfo()
                return ord[1], ord[2], info[204][1]
                "#,
            )
            .unwrap();
        assert_eq!(hdr_id, -1);
        assert_eq!(d_id, 204);
        assert_eq!(d_name, "Utgarde Keep");

        s.run("SetLFGHeaderCollapsed(-1, true) SetLFGDungeonEnabled(204, true)")
            .unwrap();
        let (is_col, is_en): (bool, bool) = s
            .eval(
                r#"
                local col = GetLFDChoiceCollapseState()
                local en = GetLFDChoiceEnabledState()
                return col[-1], en[204]
                "#,
            )
            .unwrap();
        assert!(is_col);
        assert!(is_en);

        s.set_wrath_lfg_player_lock(Some(vec![(204, 1001)]));
        assert_eq!(s.eval::<i64>("return GetLFDLockPlayerCount()").unwrap(), 1);
        assert_eq!(
            s.eval::<i64>("local l = GetLFDChoiceLockedState() return l[204]")
                .unwrap(),
            1001
        );

        s.set_wrath_player_expertise(26, 24);
        s.set_wrath_player_shield_block(1850);
        s.set_wrath_player_facing(1.57);
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                level: 80,
                class_file: Some("PALADIN".into()),
                combat: UnitCombatStats {
                    defense_skill: (400, 140),
                    ..Default::default()
                },
                ..Default::default()
            }),
        );

        let (mh_exp, oh_exp): (i64, i64) = s.eval("return GetExpertise()").unwrap();
        assert_eq!((mh_exp, oh_exp), (26, 24));
        let (mh_pct, oh_pct): (f64, f64) = s.eval("return GetExpertisePercent()").unwrap();
        assert!((mh_pct - 6.5).abs() < 1e-5);
        assert!((oh_pct - 6.0).abs() < 1e-5);
        assert_eq!(s.eval::<i64>("return GetShieldBlock()").unwrap(), 1850);
        let def_bonus: f64 = s
            .eval("return GetDodgeBlockParryChanceFromDefense()")
            .unwrap();
        assert!((def_bonus - 5.6).abs() < 1e-5);
        assert_eq!(
            s.eval::<i64>("return GetAttackPowerForStat(1, 1000)")
                .unwrap(),
            1980
        );
        let facing: f64 = s.eval("return GetPlayerFacing()").unwrap();
        assert!((facing - 1.57).abs() < 1e-3);
    }
}
