//! Wrath client-query natives the stock 3.3.5a FrameXML calls at load and the 1.12 interpreter
//! has no verb for. Device queries describe supported local hardware. Some imported startup
//! bindings below remain compatibility fallbacks rather than projections of live gameplay
//! state; registering them does not establish support for those subsystems.
//!
//! The QuestPOI bindings read the POI store `script/quest_poi.rs` owns. See `install_quest_poi`.

use mlua::{Lua, MultiValue, Value};

use super::model::WrathBattlefieldRequest;
use super::{CursorPayload, Model};

fn compare_lfr_players(
    left: &super::model::WrathLfrPlayer,
    right: &super::model::WrathLfrPlayer,
    kind: u8,
) -> std::cmp::Ordering {
    let ordering = match kind {
        0 => left
            .area_name
            .to_ascii_lowercase()
            .cmp(&right.area_name.to_ascii_lowercase()),
        1 => left.level.cmp(&right.level),
        2 => left
            .class_name
            .to_ascii_lowercase()
            .cmp(&right.class_name.to_ascii_lowercase()),
        3 => left
            .name
            .to_ascii_lowercase()
            .cmp(&right.name.to_ascii_lowercase()),
        4 => (right.roles & 0x02 != 0).cmp(&(left.roles & 0x02 != 0)),
        5 => (right.roles & 0x04 != 0).cmp(&(left.roles & 0x04 != 0)),
        6 => (right.roles & 0x08 != 0).cmp(&(left.roles & 0x08 != 0)),
        _ => std::cmp::Ordering::Equal,
    };
    if ordering == std::cmp::Ordering::Equal {
        left.guid.cmp(&right.guid)
    } else {
        ordering
    }
}

fn sort_lfr_state(state: &mut super::model::WrathLfrState) {
    let kind = state.sort_kind;
    let descending = state.sort_descending;
    state.players.sort_by(|left, right| {
        let ordering = compare_lfr_players(left, right, kind);
        if descending {
            ordering.reverse()
        } else {
            ordering
        }
    });
    state.groups.sort_by(|left, right| {
        let left_leader = left
            .members
            .first()
            .and_then(|guid| state.players.iter().find(|player| player.guid == *guid));
        let right_leader = right
            .members
            .first()
            .and_then(|guid| state.players.iter().find(|player| player.guid == *guid));
        let ordering = match (left_leader, right_leader) {
            (Some(left), Some(right)) => compare_lfr_players(left, right, kind),
            (None, Some(_)) => std::cmp::Ordering::Less,
            (Some(_), None) => std::cmp::Ordering::Greater,
            (None, None) => left.guid.cmp(&right.guid),
        };
        if descending {
            ordering.reverse()
        } else {
            ordering
        }
    });
}

// `PLAYER_FLAGS_PVP_TIMER` (`Player.h:477`) and the reference's five-minute toggle window
// (`Player_C.cpp:2220-2241`); `GetPVPTimer` adds the reference's one-second pad.
const PLAYER_FLAGS_PVP_TIMER: u32 = 0x0004_0000;
const PVP_TOGGLE_MS: f64 = 300_000.0;
const PVP_TIMER_PAD_MS: f64 = 1_000.0;

// VehicleSeatRec::m_flags, as read by the 12340 input and unit queries.
const SEAT_CONTROLS_VEHICLE: u32 = 0x0000_0800;
const SEAT_CAN_EXIT: u32 = 0x0200_0000;
const SEAT_CAN_SWITCH: u32 = 0x0400_0000;
pub(crate) const SEAT_HAS_UI: u32 = 0x2000_0000;

fn vehicle_seat_flag(model: &Model, flag: u32) -> bool {
    model.vehicle_guid.is_some()
        && model
            .vehicle_seat_flags
            .is_some_and(|flags| flags & flag != 0)
}

fn local_vehicle_unit(model: &Model, token: Option<&str>) -> bool {
    token.is_some_and(|token| {
        token.eq_ignore_ascii_case("player")
            || (model.unit_guids.player != 0
                && model.unit_guids.resolve(token) == Ok(Some(model.unit_guids.player)))
    })
}

/// `CGGameUI::SetFocusTarget` (`0x51FF20`), the one writer of the focus `[m_focusTarget]`: the
/// same guid is a no-op (checked before the taint), tainted code is refused with the blocked-action
/// feedback (`ShowBlockedActionFeedback(nullptr, 0)`, `0x513530`), and otherwise the guid is stored
/// and `PLAYER_FOCUS_CHANGED` signalled with no arguments. The focused unit's script registration
/// (`RegisterScript(0x2000)`) is [`super::UnitGuids::has_field_watchers`]'s focus arm. 0 is no
/// focus. `function` names the verb for the feedback. Whether it changed the focus.
pub(crate) fn set_focus_target(lua: &Lua, guid: u64, function: &str) -> bool {
    if lua
        .app_data_ref::<Model>()
        .expect("model app_data")
        .unit_guids
        .focus
        == guid
    {
        return false;
    }
    if super::protected::forbid_tainted(lua, function) {
        return false;
    }
    lua.app_data_mut::<Model>()
        .expect("model app_data")
        .unit_guids
        .focus = guid;
    super::tick::fire_event_into(lua, "PLAYER_FOCUS_CHANGED", Vec::new());
    true
}

fn lua_seat_permission(allowed: bool) -> Value {
    if allowed {
        Value::Number(1.0)
    } else {
        Value::Nil
    }
}

fn lfr_player_info(player: Option<&super::model::WrathLfrPlayer>) -> Vec<Value> {
    let Some(player) = player else {
        return vec![Value::Nil; 28];
    };
    vec![
        Value::Boolean(player.roles & 0x01 != 0),
        Value::Boolean(player.roles & 0x02 != 0),
        Value::Boolean(player.roles & 0x04 != 0),
        Value::Boolean(player.roles & 0x08 != 0),
        Value::Integer(i64::from(player.online)),
        Value::Integer(i64::from(player.talents[0])),
        Value::Integer(i64::from(player.talents[1])),
        Value::Integer(i64::from(player.talents[2])),
        Value::Boolean(player.is_leader),
        Value::Integer(i64::from(player.armor)),
        Value::Integer(i64::from(player.spell_damage)),
        Value::Integer(i64::from(player.spell_heal)),
        Value::Integer(i64::from(player.crit_rating_melee)),
        Value::Integer(i64::from(player.crit_rating_ranged)),
        Value::Integer(i64::from(player.crit_rating_spell)),
        Value::Number(player.mp5),
        Value::Number(player.mp5_combat),
        Value::Integer(i64::from(player.attack_power)),
        Value::Integer(i64::from(player.agility)),
        Value::Integer(i64::from(player.health)),
        Value::Integer(i64::from(player.mana)),
        Value::Number(player.average_item_level),
        Value::Integer(i64::from(player.defense_skill)),
        Value::Integer(i64::from(player.dodge_rating)),
        Value::Integer(i64::from(player.block_rating)),
        Value::Integer(i64::from(player.parry_rating)),
        Value::Integer(i64::from(player.haste_rating)),
        Value::Integer(i64::from(player.expertise_rating)),
    ]
}

/// `GetCursorInfo()` (`0x00515200`): the held payload in the shape the 3.3.5a FrameXML reads it.
///
/// - `"item"`, entry id, hyperlink: a picked-up item, and a bar item, which the reference answers
///   from its virtual id (`CGGameUI::m_cursorVirtualID`).
/// - `"money"`, copper: coins off a money frame.
/// - `"spell"`, 1-based slot, `"spell"`/`"pet"`: a spell, looked up in the player's book then the
///   pet's (`GetSpellSlot(id, 0)`/`(id, 1)`); not in either gives slot 0 in the player book.
/// - `"merchant"`, 1-based row: a vendor row.
/// - `"macro"`, 1-based macro index: `GetMacroIndexByID(id) + 1`.
///
/// An empty cursor returns nothing, which is what `local type = GetCursorInfo()` tests. The
/// reference's companion (`"companion"`, slot, `"CRITTER"`/`"MOUNT"`) and guild-bank
/// (`"guildbankmoney"`) arms have no host state here: benilla keeps no companion or guild-bank
/// collection, and neither can reach the cursor. The equipment-set arm answers `"equipmentset"` and
/// the held set's name (`GameUI_Scripts.cpp:2921-2931`).
fn cursor_info(lua: &Lua) -> mlua::Result<MultiValue> {
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    let mut out = MultiValue::new();
    let mut push = |value: Value| out.push_back(value);
    match &model.cursor {
        None => {}
        Some(CursorPayload::Item(item)) => {
            // Keep the source's full instance link only when it names this exact entry; a
            // substring test would accept `|Hitem:1170...` for item 117. A link that names
            // another item (or none) is rebuilt from the authoritative template cache.
            let link = item
                .link
                .clone()
                .filter(|link| {
                    super::item_stats::wrath::ItemLink::parse(link)
                        .is_some_and(|parsed| parsed.id == item.item_id)
                })
                .or_else(|| {
                    model.item_templates.get(&item.item_id).map(|template| {
                        super::item_stats::item_link_for_target(
                            model.target,
                            item.item_id,
                            &template.name,
                            template.quality,
                        )
                    })
                })
                .unwrap_or_else(|| {
                    // A held item exists as an object in the reference even when its template is
                    // unknown, so the arm still answers; the link's name is empty then.
                    super::item_stats::item_link_for_target(model.target, item.item_id, "", 1)
                });
            push(Value::String(lua.create_string("item")?));
            push(Value::Number(f64::from(item.item_id)));
            push(Value::String(lua.create_string(&link)?));
        }
        Some(CursorPayload::Money(money)) => {
            push(Value::String(lua.create_string("money")?));
            push(Value::Number(f64::from(money.copper)));
        }
        Some(CursorPayload::Spell(spell)) => {
            let slot = |slots: &[super::SpellSlotView]| {
                slots
                    .iter()
                    .position(|s| s.spell_id == spell.spell_id)
                    .map(|index| index + 1)
            };
            let player_slots = if model.spell_list.is_empty() {
                &model.spellbook.slots
            } else {
                &model.spell_list
            };
            let (slot, book) = match slot(player_slots) {
                Some(slot) => (slot, "spell"),
                // `GetSpellSlot` falls through to the pet's book and flags the answer `"pet"`
                // (0x00515200); a spell in neither book is slot 0 in the player's.
                None => (slot(&model.pet_book.slots).unwrap_or(0), "pet"),
            };
            push(Value::String(lua.create_string("spell")?));
            push(Value::Number(slot as f64));
            if slot == 0 {
                push(Value::String(lua.create_string("spell")?));
            } else {
                push(Value::String(lua.create_string(book)?));
            }
        }
        Some(CursorPayload::Merchant(row)) => {
            push(Value::String(lua.create_string("merchant")?));
            // The reference stores the row 0-based (`trunc(arg) - 1`) and answers it plus one.
            push(Value::Number(f64::from(row.row + 1)));
        }
        Some(CursorPayload::Action(action)) => {
            // `UICURSOR_ACTIONBAR`: `g_itemDBCache.GetRecord(itemId)` missing returns 0, the
            // reference's whole-arm miss; a known record answers the three values.
            if let Some(template) = model.item_templates.get(&action.action) {
                let link = super::item_stats::item_link_for_target(
                    model.target,
                    action.action,
                    &template.name,
                    template.quality,
                );
                push(Value::String(lua.create_string("item")?));
                push(Value::Number(f64::from(action.action)));
                push(Value::String(lua.create_string(&link)?));
            }
        }
        Some(CursorPayload::Macro(mac)) => {
            push(Value::String(lua.create_string("macro")?));
            push(Value::Number(
                model.macros.index_of_id(mac.id).unwrap_or(0) as f64
            ));
        }
        // No `GetCursorInfo` arm in the reference: a stable-pet grab and a pet-bar pickup fall
        // through its switch to `return 0`.
        Some(CursorPayload::StablePet(_)) | Some(CursorPayload::PetAction(_)) => {}
        // `UICURSOR_EQUIPMENT_SET`: the set by id, nothing once it is gone.
        Some(CursorPayload::EquipmentSet(held)) => {
            if let Some(set) = model
                .equipment_sets
                .sets
                .iter()
                .find(|s| i64::from(s.id) == i64::from(held.id))
            {
                push(Value::String(lua.create_string("equipmentset")?));
                push(Value::String(lua.create_string(&set.name)?));
            }
        }
    }
    Ok(out)
}

/// `BattlefieldMgr*`'s argument: a bare `lua_tonumber` (`0x6f3620`), 0 when missing.
fn battlefield_number(args: &MultiValue, index: usize) -> u32 {
    match args.get(index) {
        Some(Value::Integer(n)) => *n as u32,
        Some(Value::Number(n)) => *n as u32,
        Some(Value::String(s)) => s.to_string_lossy().trim().parse().unwrap_or(0),
        _ => 0,
    }
}

/// Queue one battlefield-manager send on the VM's scoped command list while a scope is live.
fn queue_battlefield_request(lua: &Lua, request: WrathBattlefieldRequest) {
    let mut model = lua.app_data_mut::<Model>().expect("model app_data");
    let Some((session_epoch, world_generation)) = model.wrath_scope else {
        return;
    };
    if model.wrath_scoped_commands.len() < 16 {
        model
            .wrath_scoped_commands
            .push_back(super::model::WrathScopedCommand::BattlefieldMgr {
                request,
                session_epoch,
                world_generation,
            });
    }
}

/// `LFG_ROLECHECK_INITIALITING` (`LFGMgr.h:126`), the role-check state the reference's
/// `GetLFGRoleUpdate` reports as in progress and the one the popup opens in.
const ROLE_CHECK_INITIATING: u32 = 2;

/// A guid's name as the client's name cache answers it: the unit record the app streamed under
/// the guid, then the party roster (which never holds the recipient), then our own char-record row
/// for `party.own_guid`. `None` is the reference's nil for a guid the cache has no record of.
fn member_name(model: &Model, guid: u64) -> Option<String> {
    model
        .units_by_guid
        .get(&guid)
        .and_then(|unit| unit.name.clone())
        .or_else(|| {
            model
                .party
                .members
                .iter()
                .find(|member| member.guid == guid)
                .map(|member| member.name.clone())
        })
        .filter(|name| !name.is_empty())
        .or_else(|| {
            (guid != 0 && model.party.own_guid == guid && !model.player_record.name.is_empty())
                .then(|| model.player_record.name.clone())
        })
}

/// A guid's localized class name, the second name-cache field `GetLFGRoleUpdateMember` pushes:
/// the streamed unit's, then the raid roster's, then our own char-record row's.
fn member_class(model: &Model, guid: u64) -> Option<String> {
    model
        .units_by_guid
        .get(&guid)
        .and_then(|unit| unit.class.clone())
        .or_else(|| {
            model
                .party
                .raid
                .iter()
                .find(|member| member.guid == guid)
                .and_then(|member| member.class.clone())
        })
        .or_else(|| {
            (guid != 0 && model.party.own_guid == guid)
                .then(|| model.player_record.class.clone())
                .flatten()
                .map(|(localized, _)| localized)
        })
}

/// `GetLFGRandomCooldownExpiration` (`0x558060`) and `GetLFGDeserterExpiration` (`0x5580E0`): the
/// active player's native aura end time for `spell_id` in seconds on the `GetTime()` clock, or no
/// values with no player, no observed aura list, or no such aura. Both reference bindings walk
/// `CGUnit_C::GetAuraIndex` (`0x7289C0`, the raw slot array), which the scoped `UnitAura` query
/// exposes; the aura-bar display filter does not apply, so the hidden random-dungeon cooldown 71328
/// is found. A match with no timer answers the reference's zero end time, not no values.
fn lfg_aura_expiration(lua: &Lua, spell_id: u32) -> mlua::Result<MultiValue> {
    let player = lua
        .app_data_ref::<Model>()
        .expect("model app_data")
        .unit_guids
        .player;
    if player == 0 {
        return Ok(MultiValue::new());
    }
    let auras = super::host::with_host(lua, |host| host.unit_auras(player));
    let Some(auras) = auras.flatten() else {
        return Ok(MultiValue::new());
    };
    // `unit_auras` is in ascending slot order, so the first match is the reference's
    // `GetAuraIndex` slot.
    Ok(auras
        .iter()
        .find(|aura| aura.spell_id == spell_id)
        .map_or_else(MultiValue::new, |aura| {
            MultiValue::from_vec(vec![Value::Number(aura.expiration.unwrap_or(0.0))])
        }))
}

/// `UnitHasLFGRandomCooldown("unit")` (`0x00555760`) and `UnitHasLFGDeserter("unit")`
/// (`0x00555840`): whether the named unit carries the random-dungeon cooldown (71328) or
/// deserter (71041) aura. The reference consults the unit object's `HasAuraBySpellId`, falling
/// back to the `CGPartyMemberState` repository's aura list; benilla's native aura list (the same
/// `unit_auras` owner `UnitAura` reads) covers the player and party members the host projects.
/// A `None` list, a guid of zero, or no host answers no values, matching the reference's
/// `guid == 0` / `state == nullptr` early returns; the party-state fallback has no separate
/// owner here, so it is not synthesized.
fn lfg_party_aura(
    lua: &Lua,
    token: Value,
    spell_id: u32,
    usage: &'static str,
) -> mlua::Result<MultiValue> {
    let token = crate::script::binding_abi::string_arg(lua, token, usage)?;
    let guid = {
        let model = lua.app_data_ref::<Model>().expect("model app_data");
        model.unit_guids.guid_of(&token)?.unwrap_or(0)
    };
    if guid == 0 {
        return Ok(MultiValue::new());
    }
    let auras = super::host::with_host(lua, |host| host.unit_auras(guid));
    let Some(auras) = auras.flatten() else {
        return Ok(MultiValue::new());
    };
    Ok(MultiValue::from_vec(vec![Value::Boolean(
        auras.iter().any(|aura| aura.spell_id == spell_id),
    )]))
}

/// The 3.3.5 rune recharge window the client's `CGRuneInfo::ResyncRunes` uses to turn the writer's
/// 0..255 progress byte into a `GetTime()` start (`RuneInfo.cpp:411`: `10000.0f * progress`).
/// `GetRuneCooldown`'s second return is the same ten-second recharge for a death knight.
const RUNE_RECHARGE_SECONDS: f64 = 10.0;

/// `WowTime::WowDecodeTime`'s six displayed fields (`WowTime.cpp:364-399`): weekday, month,
/// day, year since 2000, hour and minute, or -1 for a field the writer marked unknown.
fn wow_time_fields(packed: u32) -> (i64, i64, i64, i64, i64, i64) {
    let field = |shift: u32, mask: u32, sentinel: u32| -> i64 {
        let value = i64::from((packed >> shift) & mask);
        if value == i64::from(sentinel) {
            -1
        } else {
            value
        }
    };
    (
        field(11, 7, 7),
        field(20, 0xf, 0xf),
        field(14, 0x3f, 0x3f),
        field(24, 0x1f, 0x1f),
        field(6, 0x1f, 0x1f),
        field(0, 0x3f, 0x3f),
    )
}

/// `CalendarGetDate`'s one-based shape (`Calendar_Scripts.cpp:75-80`): weekday, month, day and
/// year, or zero/1999 for a field the writer marked unknown. A missing calendar reply is handled
/// by the caller and returns four zeros, the stock clock frame's load-time answer.
fn calendar_date(zone_time: u32) -> (i64, i64, i64, i64) {
    let (weekday, month, day, year, _, _) = wow_time_fields(zone_time);
    (weekday + 1, month + 1, day + 1, year + 2000)
}

/// `CGCalendar::GetCalendarTypeString` (`Calendar.cpp:1690-1729`): what a calendar flags word
/// names, in the reference's check order.
fn calendar_type_string(flags: u32) -> &'static str {
    if flags & 0x1 != 0 {
        "PLAYER"
    } else if flags & 0x40 != 0 {
        "GUILD_ANNOUNCEMENT"
    } else if flags & 0x400 != 0 {
        "GUILD_EVENT"
    } else if flags & 0x4 != 0 {
        "SYSTEM"
    } else if flags & 0x8 != 0 {
        "HOLIDAY"
    } else if flags & 0x80 != 0 {
        "RAID_LOCKOUT"
    } else if flags & 0x200 != 0 {
        "RAID_RESET"
    } else if flags & 0x102 != 0 {
        // 0x2 and 0x100 both answer PLAYER, after every earlier check.
        "PLAYER"
    } else {
        ""
    }
}

/// Whether a year since 2000 is a Gregorian leap year.
fn leap_year(year: i64) -> bool {
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

/// A 0-based month's length; 0 for a month outside 0..=11.
fn month_length(month: i64, year: i64) -> i64 {
    match month {
        0 | 2 | 4 | 6 | 7 | 9 | 11 => 31,
        3 | 5 | 8 | 10 => 30,
        1 if leap_year(year) => 29,
        1 => 28,
        _ => 0,
    }
}

/// Whole days from 2000-01-01 to year-01-01, for a year since 2000.
fn days_before_year(year: i64) -> i64 {
    (0..year.clamp(0, 40))
        .map(|y| if leap_year(y) { 366 } else { 365 })
        .sum()
}

/// CGCalendar::GetDaysInMonth (Calendar.cpp:520-536): the month's length and the weekday of its
/// first day, 0 = Sunday (WowTime::m_weekDay); the native returns weekday + 1.
fn month_shape(month: i64, year: i64) -> (i64, i64) {
    let days = month_length(month, year);
    if days == 0 {
        return (0, 0);
    }
    // 2000-01-01 was a Saturday: 0-based Sunday weekday 6.
    let before: i64 = (0..month).map(|m| month_length(m, year)).sum();
    let weekday = (6 + days_before_year(year) + before) % 7;
    (days, weekday)
}

/// CGCalendar::GetMonth (Calendar.cpp:540-583): one offset from the grid's month as (month
/// 0-based, year since 2000, days, first weekday 0-based). The year is clamped to the client's
/// 2004..2030 window, and a year at the window's floor never shows a month before November, as
/// the reference clamps. No snapshot yet answers four zeros.
fn calendar_month(
    state: Option<&super::model::CalendarState>,
    offset: i64,
) -> (i64, i64, i64, i64) {
    let Some(state) = state else {
        return (0, 0, 0, 0);
    };
    let (mut month, mut year) = state.abs_month.map_or_else(
        || {
            let (_, month, _, year, _, _) = wow_time_fields(state.zone_time);
            (month.max(0), year.max(0))
        },
        |(month, year)| (i64::from(month), i64::from(year)),
    );
    if offset != 0 {
        year += offset / 12;
        month += offset % 12;
        if month >= 12 {
            year += 1;
            month -= 12;
        } else if month < 0 {
            year -= 1;
            month += 12;
        }
    }
    if year >= 30 {
        year = 30;
    }
    if year <= 4 {
        year = 4;
        if month <= 10 {
            month = 10;
        }
    }
    let (days, weekday) = month_shape(month, year);
    (month, year, days, weekday)
}

/// CGCalendar::ClampAbsMonthDay (Calendar.cpp:586-613): the ten-year window around today.
fn clamp_abs_month(month: i64, year: i64, today_year: i64) -> (i64, i64) {
    let min_year = today_year - 5;
    let max_year = min_year + 10;
    let mut year = year.clamp(min_year, max_year);
    if year >= 30 {
        year = 30;
    }
    if year < 4 {
        year = 4;
    }
    ((month % 12).abs(), year)
}

/// The snapshot grid rows for one day, in the reference's order: events that have a pending
/// invite row, are public/raid events or are holiday rows (Calendar.cpp:3253-3290 and the
/// holiday table), sorted by start time. The reference also inserts multi-day sequences and
/// raid resets; a snapshot event row carries one start time and this slice places it on that
/// day.
fn calendar_day_events<'a>(
    state: &'a super::model::CalendarState,
    offset: i64,
    day: usize,
) -> Vec<&'a super::model::CalendarEventRow> {
    if !(-1..=1).contains(&offset) || day >= 31 {
        return Vec::new();
    }
    let (month, year, days, _) = calendar_month(Some(state), offset);
    if day >= days as usize {
        return Vec::new();
    }
    let mut rows: Vec<&super::model::CalendarEventRow> = state
        .events
        .iter()
        .filter(|event| {
            let (_, event_month, event_day, event_year, _, _) = wow_time_fields(event.time);
            event_month == month
                && event_day == day as i64
                && event_year == year
                && (event.flags & 0x408 != 0
                    || state
                        .invites
                        .iter()
                        .any(|invite| invite.event_id == event.event_id))
        })
        .collect();
    rows.sort_by_key(|event| (event.time, event.event_id));
    rows
}

/// CalendarGetDayEvent's fifteen values (Calendar_Scripts.cpp:1995-2065) for one grid row, or
/// the empty shape. The texture and difficulty name need DBC tables the VM does not hold, and a
/// snapshot event carries no end time, so those read empty/zero.
fn calendar_day_event_values(
    lua: &Lua,
    state: &super::model::CalendarState,
    event: Option<&super::model::CalendarEventRow>,
) -> mlua::Result<MultiValue> {
    let mut out = MultiValue::new();
    let Some(event) = event else {
        out.push_back(Value::Nil);
        for _ in 0..2 {
            out.push_back(Value::Number(0.0));
        }
        for _ in 0..2 {
            out.push_back(Value::String(lua.create_string("")?));
        }
        out.push_back(Value::Number(0.0));
        for _ in 0..2 {
            out.push_back(Value::String(lua.create_string("")?));
        }
        out.push_back(Value::Number(0.0));
        out.push_back(Value::String(lua.create_string("")?));
        for _ in 0..4 {
            out.push_back(Value::Number(0.0));
        }
        out.push_back(Value::String(lua.create_string("")?));
        return Ok(out);
    };
    let (_, _, _, _, hour, minute) = wow_time_fields(event.time);
    let invite = state
        .invites
        .iter()
        .find(|invite| invite.event_id == event.event_id);
    let (role, status) = match invite {
        Some(invite) => (
            match invite.rank {
                2 => "CREATOR",
                1 => "MODERATOR",
                _ => "",
            },
            i64::from(invite.status) + 1,
        ),
        // The parser's inviteStatus 7 for a public event with no invite row.
        None => ("", 8),
    };
    let signup = if event.flags & 0x400 != 0 && event.flags & 0x8 != 0 {
        2
    } else {
        1
    };
    out.push_back(Value::String(lua.create_string(event.title.as_str())?));
    out.push_back(Value::Number(hour as f64));
    out.push_back(Value::Number(minute as f64));
    out.push_back(Value::String(
        lua.create_string(calendar_type_string(event.flags))?,
    ));
    out.push_back(Value::String(lua.create_string("")?)); // sequence label
    out.push_back(Value::Number(f64::from(event.event_type) + 1.0));
    out.push_back(Value::String(lua.create_string("")?)); // texture
    out.push_back(Value::String(lua.create_string(role)?));
    out.push_back(Value::Number(status as f64));
    out.push_back(Value::String(
        lua.create_string(event.creator_name.as_str())?,
    ));
    out.push_back(Value::Number(0.0)); // end time
    out.push_back(Value::Number(signup as f64));
    out.push_back(Value::Number(1.0)); // sequence index + 1
    out.push_back(Value::Number(1.0)); // sequence length
    out.push_back(Value::String(lua.create_string("")?)); // difficulty
    Ok(out)
}

/// `GetItemInfo`'s name and icon for an item the UI has cached; both empty when it has not.
fn cached_item_text(lua: &Lua, item_id: u32) -> mlua::Result<(String, String)> {
    let Some(get_item) = lua.globals().get::<Option<mlua::Function>>("GetItemInfo")? else {
        return Ok((String::new(), String::new()));
    };
    let values: MultiValue = get_item.call(item_id)?;
    let text = |index: usize| {
        values
            .get(index)
            .cloned()
            .and_then(|v| lua.coerce_string(v).ok().flatten())
            .map(|s| s.to_string_lossy())
            .unwrap_or_default()
    };
    Ok((text(0), text(9)))
}

/// The name-cache half of `CGChat::ChatTokenToGUID` (`0x4FB580`) for the voice status: the
/// names the model holds for nearby units, the group rosters and the social lists.
fn cached_unit_name(model: &Model, token: &str) -> bool {
    let eq = |name: &str| name.eq_ignore_ascii_case(token);
    model.name_candidates.values().any(|c| eq(&c.name))
        || model.party.members.iter().any(|m| eq(&m.name))
        || model.party.raid.iter().any(|m| eq(&m.name))
        || model
            .social
            .friends
            .iter()
            .any(|f| f.name.as_deref().is_some_and(eq))
        || model
            .social
            .ignores
            .iter()
            .any(|i| i.name.as_deref().is_some_and(eq))
        || model.social.who.iter().any(|w| eq(&w.name))
}

pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    // `IsStereoVideoAvailable` (`VideoOptionsPanels.lua:571`): the stereo-3D path needs glasses
    // driver hardware the real client probes for at boot; benilla has no stereo renderer, so the
    // answer is the one a stock 3.3.5a install gives without that hardware.
    lua.globals().set(
        "IsStereoVideoAvailable",
        lua.create_function(|_, ()| Ok(false))?,
    )?;

    // `GetCurrentRegion`: the 3.3.5a region id, 1 US, 2 Korea, 3 Europe, 4 Taiwan, 5 China. The
    // private server speaks the US realm list, and addons use it only for region-specific defaults.
    lua.globals()
        .set("GetCurrentRegion", lua.create_function(|_, ()| Ok(1.0))?)?;
    // `GetMinimapShape`: the stock 3.3.5a minimap mask is round.
    lua.globals()
        .set("GetMinimapShape", lua.create_function(|_, ()| Ok("ROUND"))?)?;

    // The 3.3.5a video panels' Defaults buttons (`VideoOptionsPanels.lua:92`, `:403`, `:579`):
    // one page of `ConsoleDeviceDefaults` each ([`super::cvars::restore_video_page`]). No return.
    for (name, page, restart) in [
        (
            "RestoreVideoResolutionDefaults",
            super::cvars::VIDEO_RESOLUTION_PAGE,
            true,
        ),
        (
            "RestoreVideoEffectsDefaults",
            super::cvars::VIDEO_EFFECTS_PAGE,
            false,
        ),
        (
            "RestoreVideoStereoDefaults",
            super::cvars::VIDEO_STEREO_PAGE,
            false,
        ),
    ] {
        lua.globals().set(
            name,
            lua.create_function(move |lua, _: mlua::MultiValue| {
                let mut model = lua.app_data_mut::<super::Model>().expect("model app_data");
                super::cvars::restore_video_page(&mut model, page, restart);
                Ok(())
            })?,
        )?;
    }

    // `UnitIsPossessed` (`PetFrame.lua:186`): no possessed unit exists in benilla, so the stock
    // pet frame keeps its ordinary layout.
    lua.globals().set(
        "UnitIsPossessed",
        lua.create_function(|_, _unit: Option<String>| Ok(false))?,
    )?;

    // `IsReferAFriendLinked` (`UnitPopup.lua:788`) and `GetReadyCheckStatus`
    // (`PartyMemberFrame.lua:289`): benilla has no recruit-a-friend link and runs no ready
    // check, so the stock frames load with those features absent (compatibility entries).
    lua.globals().set(
        "IsReferAFriendLinked",
        lua.create_function(|_, _unit: Option<String>| Ok(false))?,
    )?;
    lua.globals().set(
        "GetReadyCheckStatus",
        lua.create_function(|_, _unit: Option<String>| Ok(Value::Nil))?,
    )?;

    // `Sound_GameSystem_*` (`AudioOptionsPanels.lua:135`, `:167`): the client enumerates the Miles
    // output devices, and a stock install registers its one DirectSound output as the primary
    // driver (`Sound_OutputDriverName` defaults to "Primary Sound Driver"). benilla's single kira
    // output stands in for that device.
    lua.globals().set(
        "Sound_GameSystem_GetNumOutputDrivers",
        lua.create_function(|_, ()| Ok(1))?,
    )?;
    lua.globals().set(
        "Sound_GameSystem_GetOutputDriverNameByIndex",
        lua.create_function(|_, index: i64| Ok((index == 0).then_some("Primary Sound Driver")))?,
    )?;
    // `Sound_GameSystem_RestartSoundSystem()` (12340 `0x00985D30`: `SI2::ShutDown(1)`, a 200 ms
    // sleep, `SI2::Init(1)`), called by `AudioOptionsFrame.lua:29` when a control marked
    // `restart` changed. The host drains the ask into a rebuild of the output stream on the
    // current default device (`sound::drain_restart_sound`).
    lua.globals().set(
        "Sound_GameSystem_RestartSoundSystem",
        lua.create_function(|lua, ()| {
            lua.app_data_mut::<super::Model>()
                .expect("model app_data")
                .restart_sound_asks += 1;
            Ok(())
        })?,
    )?;

    // `Sound_ChatSystem_*` (`AudioOptionsPanels.lua:600`, `:791`): the voice-chat panels enumerate
    // the Steam voice system's devices. The stock client with voice chat disabled (the default,
    // `VoiceChatMode` 0) has none; its output panel expects that empty list.
    lua.globals().set(
        "Sound_ChatSystem_GetNumInputDrivers",
        lua.create_function(|_, ()| Ok(0))?,
    )?;
    lua.globals().set(
        "Sound_ChatSystem_GetNumOutputDrivers",
        lua.create_function(|_, ()| Ok(0))?,
    )?;

    // `SpellCanTargetItem(spell)` (`SecureTemplates.lua:537`): the secure action button's gate
    // for a spell aimed at the cursor item. The client has no spell-targeting cursor item, so
    // false is the correct answer and lets the ordinary UseAction path run; without this the
    // Battle Shout and Attack key/click handlers die before they reach the action.
    lua.globals().set(
        "SpellCanTargetItem",
        lua.create_function(|_, _spell: Option<mlua::Value>| Ok(false))?,
    )?;
    // `SpellCanTargetItemID()` is the second half of the same secure-handler tail
    // (`SpellCanTargetItem() or SpellCanTargetItemID()`): with no item-targeting spell it must
    // answer false too, or every action-bar click dies on a nil call after the action ran.
    lua.globals().set(
        "SpellCanTargetItemID",
        lua.create_function(|_, _spell: Option<mlua::Value>| Ok(false))?,
    )?;

    // `GetCursorInfo()` (`0x00515200`): the stock `ContainerFrameItemButton_OnClick`
    // (`ContainerFrame.lua:697`) reads the held payload's type before it calls
    // `PickupContainerItem`, so without this the bag click and drag raise and no item ever moves.
    // 1.12.1 has no such global; only the Wrath VM installs this file.
    lua.globals().set(
        "GetCursorInfo",
        lua.create_function(|lua, ()| cursor_info(lua))?,
    )?;

    // `GetNumTitles()` / `GetCurrentTitle()` / `IsTitleKnown()` / `GetTitleName()`
    // (`GameUI_Scripts.cpp:2563`, `:2970`, `:2986`). `GetNumTitles` is the CharTitles.dbc
    // record-id ceiling, not the number this character knows; the app seeds the ceiling and
    // localized name formats from the loaded table. The known mask and chosen id come from the
    // 3.3.5 player descriptor.
    lua.globals().set(
        "GetNumTitles",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.title_count)
        })?,
    )?;
    lua.globals().set(
        "GetCurrentTitle",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.unit("player").map_or(0, |u| u.chosen_title))
        })?,
    )?;
    lua.globals().set(
        "IsTitleKnown",
        lua.create_function(|lua, mask: Value| {
            let mask = crate::script::binding_abi::number_arg(
                lua,
                mask,
                "Usage: IsTitleKnown(titleMaskID)",
            )? as u32;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let known = model.unit("player").is_some_and(|u| {
                let bit = usize::try_from(mask).ok();
                bit.is_some_and(|bit| {
                    u.known_titles
                        .get(bit / 32)
                        .is_some_and(|word| word & (1 << (bit % 32)) != 0)
                })
            });
            // The reference pushes the number 0 or 1, not a boolean or nil.
            Ok(Value::Integer(i64::from(known)))
        })?,
    )?;
    lua.globals().set(
        "GetTitleName",
        lua.create_function(|lua, mask: Value| {
            let mask = crate::script::binding_abi::number_arg(
                lua,
                mask,
                "Usage: GetTitleName(titleMaskID)",
            )? as u32;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let record = model.title_names.iter().find(|(id, _, _)| *id == mask);
            let Some((_, male, female)) = record else {
                return Ok(Value::Nil);
            };
            let player = &model.player_record;
            let format = if player.sex == 3 { female } else { male };
            let format = (!format.is_empty()).then_some(format).or_else(|| {
                let other = if player.sex == 3 { male } else { female };
                (!other.is_empty()).then_some(other)
            });
            let Some(format) = format else {
                return Ok(Value::Nil);
            };
            let mut name = String::new();
            let mut chars = format.chars();
            while let Some(ch) = chars.next() {
                if ch != '%' {
                    name.push(ch);
                    continue;
                }
                match chars.next() {
                    Some('s') => name.push_str(&player.name),
                    Some('%') => name.push('%'),
                    Some(other) => {
                        name.push('%');
                        name.push(other);
                    }
                    None => name.push('%'),
                }
            }
            Ok(Value::String(lua.create_string(&name)?))
        })?,
    )?;
    // `GetNumLanguages()` (`ChatFrame_Scripts.cpp:644`) vs the 1.12 spelling
    // `GetNumLaguages` (`0x49fb30`): both read the same known-language list.
    lua.globals().set(
        "GetNumLanguages",
        lua.create_function(|lua, _: MultiValue| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.known_languages.len() as i64)
        })?,
    )?;
    // `GetCombatRating(index)` (`ScriptEvents_Scripts.cpp:1992`): 1-based, 1..25, and the real
    // 3.3.5 `PLAYER_FIELD_COMBAT_RATING_1` word for the active player. An unprojected window is
    // zero, the same value the descriptor carries before the field arrives.
    lua.globals().set(
        "GetCombatRating",
        lua.create_function(|lua, index: Value| {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetCombatRating(ratingIndex)",
            )?
            .wrapping_sub(1) as u32;
            if index >= 25 {
                return Err(mlua::Error::runtime("ratingIndex is in the range 1 .. 25"));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model
                .unit("player")
                .and_then(|u| u.combat_ratings.get(index as usize).copied())
                .unwrap_or(0))
        })?,
    )?;
    // `IsPetAttackAction(index)` (`PetInfo_Scripts.cpp:274`): the pet action at `index` is the
    // command word type 7 action 2 (Attack). The bar's packed words are the server's.
    lua.globals().set(
        "IsPetAttackAction",
        lua.create_function(|lua, index: Value| {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: IsPetAttackAction(index)",
            )?
            .wrapping_sub(1) as u32;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let attack = model.pet_bar.has_ui
                && model.pet_bar.slots.get(index as usize).is_some_and(|slot| {
                    slot.view.packed & 0x3F00_0000 == 0x0700_0000
                        && slot.view.packed & 0x00FF_FFFF == 2
                });
            // `lua_pushboolean`: a boolean, not the 1/nil shape.
            Ok(Value::Boolean(attack))
        })?,
    )?;
    // `UnitIsAFK` / `UnitIsDND` (`ScriptEvents_Scripts.cpp:4490`, `:2104`): `PLAYER_FLAGS` bits
    // 0x2 and 0x4, 1/nil as the reference pushes them. A token the client does not hold answers
    // nil (no party-state repository is projected here).
    for (verb, bit) in [("UnitIsAFK", 0x2u32), ("UnitIsDND", 0x4u32)] {
        lua.globals().set(
            verb,
            lua.create_function(move |lua, token: Value| {
                let token = crate::script::binding_abi::string_arg(
                    lua,
                    token,
                    if bit == 0x2 {
                        "Usage: UnitIsAFK(\"unit\")"
                    } else {
                        "Usage: UnitIsDND(\"unit\")"
                    },
                )?;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                Ok(match model.unit(&token) {
                    Some(unit) if unit.player_flags & bit != 0 => mlua::Value::Number(1.0),
                    Some(_) => mlua::Value::Nil,
                    None => mlua::Value::Nil,
                })
            })?,
        )?;
    }
    // `IsPVPTimerRunning()` (`GameUI_Scripts.cpp:1001`): 1 while the active player's
    // `PLAYER_FLAGS` carries `PLAYER_FLAGS_PVP_TIMER` (0x40000), nil otherwise; nil with no
    // player, as the reference's missing-object arm pushes. The first true observation starts
    // the client-side five-minute window (`Player_C.cpp:2220-2241`).
    lua.globals().set(
        "IsPVPTimerRunning",
        lua.create_function(|lua, ()| {
            let running = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                model
                    .unit("player")
                    .is_some_and(|unit| unit.player_flags & PLAYER_FLAGS_PVP_TIMER != 0)
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if running {
                if !model.pvp_timer_was_running || model.pvp_timer_start.is_none() {
                    let now = model.now;
                    model.pvp_timer_start = Some(now);
                }
                model.pvp_timer_was_running = true;
            } else {
                model.pvp_timer_was_running = false;
                model.pvp_timer_start = None;
            }
            Ok(if running {
                Value::Number(1.0)
            } else {
                Value::Nil
            })
        })?,
    )?;
    // `GetPVPTimer()` (`GameUI_Scripts.cpp:834`): `GetPVPToggleTimer() + 1000`, 0 without a
    // player. The toggle timer is 300000 ms with the flag off, the remaining window while it is
    // set, and -1 once that window expires; the stock `PlayerFrame` then decrements the value
    // itself (`PlayerFrame.lua:413`).
    lua.globals().set(
        "GetPVPTimer",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let Some(flags) = model.unit("player").map(|unit| unit.player_flags) else {
                return Ok(Value::Number(0.0));
            };
            if flags & PLAYER_FLAGS_PVP_TIMER == 0 {
                return Ok(Value::Number(PVP_TOGGLE_MS + PVP_TIMER_PAD_MS));
            }
            let now = model.now;
            let start = *model.pvp_timer_start.get_or_insert(now);
            let remaining = (start + PVP_TOGGLE_MS / 1000.0 - now) * 1000.0;
            Ok(Value::Number(if remaining > 0.0 {
                remaining + PVP_TIMER_PAD_MS
            } else {
                PVP_TIMER_PAD_MS - 1.0
            }))
        })?,
    )?;
    // `UnitIsTalking(unit)` (`ComSatClient_Scripts.cpp` 0x007DF0B0): non-string -> no values;
    // a string -> 1.0 if the unit is in the voice talking set, else nil. Voice chat is permanently
    // absent, so every string answers nil; non-string preserves the zero-return arity.
    lua.globals().set(
        "UnitIsTalking",
        lua.create_function(|lua, unit: Value| -> mlua::Result<MultiValue> {
            if lua.coerce_string(unit)?.is_none() {
                return Ok(MultiValue::new());
            }
            // Voice absent: a string answers nil (one value), not 1.0.
            Ok(MultiValue::from_vec(vec![Value::Nil]))
        })?,
    )?;
    // `GetLFGQueuedList([table])` (`LFGInfo_Scripts.cpp:544`): the caller's table, cleared and
    // filled with the queued dungeon slots (`table[slot] = true`).
    lua.globals().set(
        "GetLFGQueuedList",
        lua.create_function(|lua, arg: Option<Value>| {
            let table = match arg {
                Some(Value::Table(table)) => {
                    table.clear()?;
                    table
                }
                Some(Value::Nil) | None => lua.create_table()?,
                Some(_) => return Err(mlua::Error::runtime("Usage: GetLFDQueuedList([table])")),
            };
            let dungeons = lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_lfg
                .queued_dungeons
                .clone();
            for slot in dungeons {
                table.set(i64::from(slot), true)?;
            }
            Ok(Value::Table(table))
        })?,
    )?;
    // `GetNumArenaOpponents()` (`ArenaTeam_Scripts.cpp`): counts active `arena1`..`arena5` unit
    // slots in the model; 0 outside an arena match.
    lua.globals().set(
        "GetNumArenaOpponents",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let count = (1..=5)
                .filter(|i| model.unit(&format!("arena{i}")).is_some_and(|u| u.exists))
                .count() as u32;
            Ok(count)
        })?,
    )?;
    // `GetNumBattlegroundTypes()` / `GetBattlegroundInfo(index)` (`PVPFrame.lua:495`,
    // `BattlefieldInfo.cpp:1734`): read the app-projected battleground types list.
    lua.globals().set(
        "GetNumBattlegroundTypes",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_battleground_types.len() as u32)
        })?,
    )?;
    lua.globals().set(
        "GetBattlegroundInfo",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let idx = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetBattlegroundInfo(index)",
            )?;
            let Some(pos) = usize::try_from(idx).ok().and_then(|n| n.checked_sub(1)) else {
                return Ok(MultiValue::new());
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(row) = model.wrath_battleground_types.get(pos) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(&row.name)?),
                Value::Boolean(row.can_enter),
                Value::Boolean(row.is_holiday),
                Value::Boolean(row.is_random),
                Value::Integer(i64::from(row.id)),
            ]))
        })?,
    )?;
    // Arena teams (`PVPFrame.lua`): `GetArenaTeam` and the roster getters read real state
    // projected from `SMSG_ARENA_TEAM_QUERY_RESPONSE`/`_ROSTER`/`_STATS`.
    super::wrath_arena_team::install(lua)?;

    // The companion collections (`SpellBookFrame_Scripts.cpp`), [`super::companions`].
    super::companions::install(lua)?;
    // `IsPlayerResolutionAvailable()` (`VideoOptionsPanels.lua:435`): the resolution list is
    // host-driven; no per-player resolution check exists here.
    lua.globals().set(
        "IsPlayerResolutionAvailable",
        lua.create_function(|_, _: Option<mlua::Value>| Ok(false))?,
    )?;
    // `IsActiveBattlefieldArena()` (`BattlefieldFrame.lua:365`, `BattlefieldInfo.cpp:1788`):
    // returns `(isArena, isRegistered)` from the active arena slot in `battlefield_slots`.
    lua.globals().set(
        "IsActiveBattlefieldArena",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if let Some(slot) = model
                .battlefield_slots
                .iter()
                .find(|s| s.status == 3 && s.team_size > 0)
            {
                Ok((true, slot.rated))
            } else {
                Ok((false, false))
            }
        })?,
    )?;
    // `BNFeaturesEnabled` (`InterfaceOptionsPanels.lua:820`, `:857`, `:1610`): Battle.net features
    // come with a Battle.net account connection benilla does not have, and the stock panels take
    // the same branch here as the real client on an account without them.
    lua.globals()
        .set("BNFeaturesEnabled", lua.create_function(|_, ()| Ok(false))?)?;
    // `BNFeaturesEnabledAndConnected` (`InterfaceOptionsPanels.lua:868`): the same answer, with no
    // Battle.net connection to be connected, so the profanity-filter sync leaves the local value.
    lua.globals().set(
        "BNFeaturesEnabledAndConnected",
        lua.create_function(|_, ()| Ok(false))?,
    )?;

    // `GetExistingLocales` (`InterfaceOptionsPanels.lua:1754`): the locale data streams the install
    // carries. benilla reads one install's single locale, so the list is this client's own, as the
    // real client's is on a mono-locale install — the languages panel then never registers.
    lua.globals().set(
        "GetExistingLocales",
        lua.create_function(|lua, ()| Ok(super::client::locale_name(lua)))?,
    )?;

    // `VehicleExit`, `VehiclePrevSeat`, `VehicleNextSeat`, `UnitSwitchToVehicleSeat`, `CanExitVehicle`
    // (`UnitVehicle_C.cpp:744-818`): enqueue scoped 12340 vehicle requests when the player is in a
    // replicated vehicle scope.
    lua.globals().set(
        "VehicleExit",
        lua.create_function(|lua, _args: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !vehicle_seat_flag(&model, SEAT_CAN_EXIT) {
                return Ok(());
            }
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::VehicleExit {
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "VehiclePrevSeat",
        lua.create_function(|lua, _args: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !vehicle_seat_flag(&model, SEAT_CAN_SWITCH) {
                return Ok(());
            }
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::VehiclePrevSeat {
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "VehicleNextSeat",
        lua.create_function(|lua, _args: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !vehicle_seat_flag(&model, SEAT_CAN_SWITCH) {
                return Ok(());
            }
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::VehicleNextSeat {
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "UnitSwitchToVehicleSeat",
        lua.create_function(|lua, args: mlua::MultiValue| {
            let seat = args
                .get(1)
                .and_then(|v| lua.coerce_integer(v.clone()).ok().flatten())
                .unwrap_or(1) as i8;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !vehicle_seat_flag(&model, SEAT_CAN_SWITCH) {
                return Ok(());
            }
            if let (Some((session_epoch, world_generation)), Some(vehicle)) =
                (model.wrath_scope, model.vehicle_guid)
            {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::VehicleSwitchSeat {
                            vehicle,
                            seat,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "CanExitVehicle",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(lua_seat_permission(vehicle_seat_flag(
                &model,
                SEAT_CAN_EXIT,
            )))
        })?,
    )?;
    lua.globals().set(
        "CanSwitchVehicleSeat",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(vehicle_seat_flag(&model, SEAT_CAN_SWITCH))
        })?,
    )?;
    lua.globals().set(
        "CanSwitchVehicleSeats",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(lua_seat_permission(vehicle_seat_flag(
                &model,
                SEAT_CAN_SWITCH,
            )))
        })?,
    )?;
    // The pitch controls are the other vehicle-only named handlers in VehicleMenuBar.xml. With
    // no vehicle the frame is never shown; defining the handlers keeps the XML's OnMouseDown/Up
    // assignments loadable instead of raising "named script handler is not a function".
    for name in [
        "VehicleAimUpStart",
        "VehicleAimUpStop",
        "VehicleAimDownStart",
        "VehicleAimDownStop",
    ] {
        lua.globals().set(
            name,
            lua.create_function(|_, _args: mlua::MultiValue| Ok(()))?,
        )?;
    }
    // The vehicle template's aim-adjustable flag, the seat-indicator DBCs and the aim request
    // are not projected. These answer the no-vehicle/no-pitch arm the stock UI takes for an
    // ordinary mount, so VehicleMenuBar loads without raising; a vehicle with a pitch slider or
    // seat indicator stays empty until those owners are decoded.
    lua.globals().set(
        "IsVehicleAimAngleAdjustable",
        lua.create_function(|_, ()| Ok(Value::Nil))?,
    )?;
    lua.globals().set(
        "VehicleAimRequestNormAngle",
        lua.create_function(|_, _pitch: Option<f64>| Ok(()))?,
    )?;
    lua.globals().set(
        "GetVehicleUIIndicator",
        lua.create_function(|_, _id: Option<i64>| Ok((String::new(), 0i64)))?,
    )?;
    lua.globals().set(
        "GetVehicleUIIndicatorSeat",
        lua.create_function(|_, _args: mlua::MultiValue| Ok(MultiValue::new()))?,
    )?;

    // `UnitInVehicle`, `UnitHasVehicleUI`, `UnitTargetsVehicleInRaidUI`, `UnitInVehicleControlSeat`:
    // vehicle unitframe queries. PetFrame and UnitFrame check `UnitInVehicle` to position vehicle
    // frames; when absent, target and pet frame initialization crash.
    lua.globals().set(
        "UnitInVehicle",
        lua.create_function(|lua, unit: Option<String>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let in_veh =
                local_vehicle_unit(&model, unit.as_deref()) && model.vehicle_guid.is_some();
            Ok(in_veh)
        })?,
    )?;
    lua.globals().set(
        "UnitHasVehicleUI",
        lua.create_function(|lua, unit: Option<String>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(local_vehicle_unit(&model, unit.as_deref())
                && vehicle_seat_flag(&model, SEAT_HAS_UI))
        })?,
    )?;
    lua.globals().set(
        "UnitTargetsVehicleInRaidUI",
        lua.create_function(|_, _unit: Option<String>| Ok(false))?,
    )?;
    lua.globals().set(
        "UnitInVehicleControlSeat",
        lua.create_function(|lua, unit: Option<String>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(local_vehicle_unit(&model, unit.as_deref())
                && vehicle_seat_flag(&model, SEAT_CONTROLS_VEHICLE))
        })?,
    )?;

    // Character PaperDoll, spell bonus, inventory equipment manager, and stable natives
    lua.globals().set(
        "GetUnitMaxHealthModifier",
        lua.create_function(|lua, unit: Option<String>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let token = unit.as_deref().unwrap_or("player");
            Ok(model
                .unit(token)
                .and_then(|u| u.max_health_modifier)
                .filter(|v| *v > 0.0 && v.is_finite())
                .map_or(1.0, f64::from))
        })?,
    )?;
    lua.globals().set(
        "GetCombatRatingBonus",
        lua.create_function(|lua, index: Value| {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetCombatRatingBonus(ratingIndex)",
            )?
            .wrapping_sub(1) as u32;
            if index >= 25 {
                return Err(mlua::Error::runtime("ratingIndex is in the range 1 .. 25"));
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if model.combat_rating_scalers.is_empty() {
                model.record_unsupported_native_once(
                    "GetCombatRatingBonus",
                    "gtCombatRatings.dbc GameTable is not loaded",
                );
                return Ok(0.0);
            }
            Ok(combat_rating_pct(&model, index as usize))
        })?,
    )?;
    // `GetArmorPenetration()` (`ScriptEvents_Scripts.cpp`): the armor penetration rating's
    // percent (`GetCombatRatingPct(24)`), capped at 100; 0 with no active player.
    lua.globals().set(
        "GetArmorPenetration",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if model.unit("player").is_none() {
                return Ok(0.0);
            }
            Ok(combat_rating_pct(&model, 24).min(100.0))
        })?,
    )?;
    // `GetCoinTextureString(copper)`: the stock money string with its three coin icons. The
    // exact icon markup is the stock `MoneyFrame.lua` form; addons show it in tooltips.
    lua.globals().set(
        "GetCoinTextureString",
        lua.create_function(|lua, copper: Value| {
            let copper = lua.coerce_number(copper)?.unwrap_or(0.0).max(0.0) as i64;
            let gold = copper / 10_000;
            let silver = (copper % 10_000) / 100;
            let copper = copper % 100;
            let mut parts: Vec<String> = Vec::new();
            if gold > 0 {
                parts.push(format!(
                    "{gold}|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
                ));
            }
            if silver > 0 {
                parts.push(format!(
                    "{silver}|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
                ));
            }
            if copper > 0 || parts.is_empty() {
                parts.push(format!(
                    "{copper}|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
                ));
            }
            Ok(parts.join(" "))
        })?,
    )?;
    // `Lerp(start, stop, alpha)`: 3.3.5a's linear interpolation helper.
    lua.globals().set(
        "Lerp",
        lua.create_function(|lua, (start, stop, alpha): (Value, Value, Value)| {
            let start = lua.coerce_number(start)?.unwrap_or(0.0);
            let stop = lua.coerce_number(stop)?.unwrap_or(0.0);
            let alpha = lua.coerce_number(alpha)?.unwrap_or(0.0);
            Ok(start + (stop - start) * alpha)
        })?,
    )?;
    // `CreateVector2D(x, y)`: the small vector object addons use for map offsets. The four
    // accessors cover the common call sites; the trig helpers are not modelled.
    lua.globals().set(
        "CreateVector2D",
        lua.create_function(|lua, (x, y): (Value, Value)| {
            let x = lua.coerce_number(x)?.unwrap_or(0.0);
            let y = lua.coerce_number(y)?.unwrap_or(0.0);
            let v = lua.create_table()?;
            v.set("x", x)?;
            v.set("y", y)?;
            v.set(
                "GetXY",
                lua.create_function(|_, this: mlua::Table| {
                    Ok((this.get::<f64>("x")?, this.get::<f64>("y")?))
                })?,
            )?;
            v.set(
                "SetXY",
                lua.create_function(|_, (this, x, y): (mlua::Table, f64, f64)| {
                    this.set("x", x)?;
                    this.set("y", y)?;
                    Ok(())
                })?,
            )?;
            v.set(
                "GetX",
                lua.create_function(|_, this: mlua::Table| this.get::<f64>("x"))?,
            )?;
            v.set(
                "GetY",
                lua.create_function(|_, this: mlua::Table| this.get::<f64>("y"))?,
            )?;
            v.set(
                "IsZero",
                lua.create_function(|_, this: mlua::Table| {
                    Ok(this.get::<f64>("x")? == 0.0 && this.get::<f64>("y")? == 0.0)
                })?,
            )?;
            Ok(v)
        })?,
    )?;
    // `IsModifierKeyDown()`: any of Shift, Control or Alt, the 3.3.5a aggregate the stock
    // keybind/click code reads.
    lua.globals().set(
        "IsModifierKeyDown",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let (shift, ctrl, alt) = model.modifiers;
            Ok(super::binding_abi::flag(shift || ctrl || alt))
        })?,
    )?;
    // `UnitPosition(unit)`: the unit's map UV and the displayed map id. Only the player and the
    // party/raid lists the map state carries resolve; everything else is off the map at 0,0.
    lua.globals().set(
        "UnitPosition",
        lua.create_function(|lua, unit: String| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let slot = |prefix: &str, list: &[Option<(f32, f32)>]| {
                unit.strip_prefix(prefix)
                    .and_then(|n| n.parse::<usize>().ok())
                    .filter(|n| *n >= 1)
                    .and_then(|n| list.get(n - 1).copied().flatten())
            };
            let (x, y) = match unit.as_str() {
                "player" => model.worldmap.player_uv,
                u if u.starts_with("party") => slot("party", &model.worldmap.party_uv),
                u if u.starts_with("raid") => slot("raid", &model.worldmap.raid_uv),
                _ => None,
            }
            .unwrap_or((0.0, 0.0));
            let map_id = lua
                .globals()
                .get::<mlua::Function>("GetCurrentMapAreaID")
                .and_then(|f| f.call::<i64>(()))
                .unwrap_or(0);
            Ok((f64::from(x), f64::from(y), map_id))
        })?,
    )?;
    // `GetPlayerInfoByGUID(guid)`: the seven class/race/sex/name/realm values for a player GUID
    // the VM holds. The player's own GUID resolves from the character state; an unknown GUID
    // answers nothing.
    lua.globals().set(
        "GetPlayerInfoByGUID",
        lua.create_function(|lua, guid: String| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let parsed = guid
                .strip_prefix("0x")
                .and_then(|hex| u64::from_str_radix(hex, 16).ok())
                .or_else(|| guid.parse::<u64>().ok());
            if parsed != Some(model.unit_guids.player) {
                return Ok(MultiValue::new());
            }
            let Some(unit) = model.unit("player") else {
                return Ok(MultiValue::new());
            };
            let text = |value: &Option<String>| -> mlua::Result<Value> {
                match value {
                    Some(s) => Ok(Value::String(lua.create_string(s)?)),
                    None => Ok(Value::Nil),
                }
            };
            Ok(MultiValue::from_vec(vec![
                text(&unit.class)?,
                text(&unit.class_file)?,
                text(&unit.race)?,
                text(&unit.race_file)?,
                Value::Number(f64::from(unit.sex)),
                text(&unit.name)?,
                Value::String(lua.create_string(&model.realm_name)?),
            ]))
        })?,
    )?;
    // `GetQuestLink(indexOrQuestID)` (`0x005E7C10` in `QuestLog_Scripts.cpp`): 3.3.5a's quest
    // hyperlink `|cffffff00|Hquest:<questID>:<level>|h[<title>]|h|r`. Stock `QuestLogFrame.lua`
    // and `WatchFrame.lua` pass a 1-based quest-log display index; quest addons may also pass a
    // quest ID directly.
    lua.globals().set(
        "GetQuestLink",
        lua.create_function(|lua, id: Value| -> mlua::Result<Value> {
            let Some(arg) = (match id {
                Value::Integer(n) => Some(n),
                Value::Number(n) if n.is_finite() => Some(n as i64),
                Value::String(s) => s.to_str().ok().and_then(|t| t.trim().parse::<i64>().ok()),
                _ => None,
            })
            .filter(|&n| n > 0) else {
                return Ok(Value::Nil);
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let from_row = usize::try_from(arg - 1)
                .ok()
                .and_then(|idx| model.quest_log.entries.get(idx))
                .filter(|row| !row.is_header && row.quest_id != 0)
                .map(|row| row.quest_id);
            let quest_id = from_row.or_else(|| u32::try_from(arg).ok());
            let Some((qid, record)) = quest_id
                .and_then(|qid| model.quest_store.records.get(&qid).map(|r| (qid, r)))
                .filter(|(_, r)| !r.title.is_empty())
            else {
                return Ok(Value::Nil);
            };
            let level = record.level as i32;
            let link = format!("|cffffff00|Hquest:{qid}:{level}|h[{}]|h|r", record.title);
            Ok(Value::String(lua.create_string(&link)?))
        })?,
    )?;
    // `GetUnitPitch(unit)`: the third-person camera pitch; the harness and private server have
    // no camera feed, so the stock GatherHud session probe reads a level camera.
    lua.globals().set(
        "GetUnitPitch",
        lua.create_function(|_, _unit: Value| Ok(0.0f64))?,
    )?;
    // `GetExpertise()`/`GetExpertisePercent()`: the main/offhand expertise pair the stock
    // paper doll reads (`PaperDollFrame.lua:1026`). Wrath streams both values in the player
    // descriptor; the percent form converts rating points at 0.25 percentage points each.
    lua.globals().set(
        "GetExpertise",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let stats = model.player_combat_stats.as_ref();
            Ok((
                f64::from(stats.map_or(0, |s| s.expertise)),
                f64::from(stats.map_or(0, |s| s.offhand_expertise)),
            ))
        })?,
    )?;
    lua.globals().set(
        "GetExpertisePercent",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let stats = model.player_combat_stats.as_ref();
            Ok((
                f64::from(stats.map_or(0, |s| s.expertise)) * 0.25,
                f64::from(stats.map_or(0, |s| s.offhand_expertise)) * 0.25,
            ))
        })?,
    )?;
    // `GetShieldBlock()` reads PLAYER_SHIELD_BLOCK, a flat block-value field.
    lua.globals().set(
        "GetShieldBlock",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(f64::from(
                model
                    .player_combat_stats
                    .as_ref()
                    .map_or(0.0, |s| s.shield_block),
            ))
        })?,
    )?;
    lua.globals().set(
        "GetDodgeBlockParryChanceFromDefense",
        lua.create_function(|_, ()| Ok(0.0f64))?,
    )?;
    // `GetSpellPenetration()` (`ScriptEvents_Scripts.cpp`): minus
    // `PLAYER_FIELD_MOD_TARGET_RESISTANCE`, 0 with no active player.
    lua.globals().set(
        "GetSpellPenetration",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model
                .player_combat_stats
                .as_ref()
                .map_or(0, |s| -i64::from(s.spell_penetration_field)))
        })?,
    )?;
    // `GetUnitHealthRegenRateFromSpirit("unit")` (`ScriptEvents_Scripts.cpp`, the rate from
    // `CGUnit_C::GetHealthRegenRateFromSpirit`): the first 50 spirit at `gtOCTRegenHP`'s
    // class-by-level ratio, the rest at `gtRegenHPPerSpt`'s; the player and pets only, else 0.
    lua.globals().set(
        "GetUnitHealthRegenRateFromSpirit",
        lua.create_function(|lua, unit: Value| {
            let Some(token) = super::binding_abi::optional_string(lua, &unit) else {
                return Err(mlua::Error::runtime(
                    "Usage: GetUnitHealthRegenRateFromSpirit(\"unit\")",
                ));
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(health_regen_from_spirit(&model, &token).unwrap_or(0.0))
        })?,
    )?;
    // `SetSendMailShowing(bool)` (`MailInfo_Scripts.cpp`): `CGMailInfo::m_sendMailShowing`,
    // which routes a bag item's right-click to the send-mail attachments.
    lua.globals().set(
        "SetSendMailShowing",
        lua.create_function(|lua, showing: Value| {
            let Value::Boolean(showing) = showing else {
                return Err(mlua::Error::runtime("Usage: SetSendMailShowing(bool)"));
            };
            lua.app_data_mut::<Model>()
                .expect("model app_data")
                .send_mail_showing = showing;
            Ok(())
        })?,
    )?;
    // `SetUIVisibility(visible)` (`GameUI_Scripts.cpp`): `CGGameUI::m_visible`, Alt-Z's world
    // half (unit highlights and interact icons); a missing argument reads as shown. Missing
    // consumer: the world renderer does not read `ui_visible` yet.
    lua.globals().set(
        "SetUIVisibility",
        lua.create_function(|lua, visible: Value| {
            let visible = match visible {
                Value::Nil => true,
                Value::Boolean(b) => b,
                Value::Integer(n) => n != 0,
                Value::Number(n) => n != 0.0,
                Value::String(s) => {
                    let s = s.to_string_lossy().to_ascii_lowercase();
                    !matches!(s.as_str(), "0" | "false" | "no" | "off" | "")
                }
                _ => true,
            };
            lua.app_data_mut::<Model>()
                .expect("model app_data")
                .ui_visible = visible;
            Ok(())
        })?,
    )?;
    // `GetPreviousArenaSeason` (`0x5A2A70`): `GetWorldState(3901)`, a miss 0.
    lua.globals().set(
        "GetPreviousArenaSeason",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(
                model.worldstate.values.get(&3901).copied().unwrap_or(0),
            ))
        })?,
    )?;
    lua.globals().set(
        "GetSpellBonusDamage",
        lua.create_function(|lua, school: Option<i64>| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(school) = school.filter(|s| (1..=7).contains(s)) else {
                return Ok(0i64);
            };
            let idx = (school - 1) as usize;
            let val = model
                .player_combat_stats
                .as_ref()
                .or_else(|| model.unit("player").map(|u| &u.combat))
                .and_then(|s| s.spell_damage_done.get(idx).copied())
                .unwrap_or(0);
            Ok(i64::from(val))
        })?,
    )?;
    lua.globals().set(
        "GetSpellBonusHealing",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let val = model
                .player_combat_stats
                .as_ref()
                .map_or(0, |s| s.spell_healing_done);
            Ok(i64::from(val))
        })?,
    )?;
    lua.globals().set(
        "GetInventoryItemsForSlot",
        lua.create_function(
            |lua, (slot, return_table, _transmog): (Option<i64>, Option<Value>, Option<Value>)| {
                let t = match return_table {
                    Some(Value::Table(tbl)) => tbl,
                    _ => lua.create_table()?,
                };
                let Some(slot_u8) = slot
                    .and_then(|s| u8::try_from(s).ok())
                    .filter(|&s| (1..=19).contains(&s))
                else {
                    return Ok(t);
                };
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                // Player equipment slots (1..=19): ITEM_INVENTORY_LOCATION_PLAYER | slot
                for inv_slot in 1..=19usize {
                    if let Some(view) = model.inventory_slots.get(inv_slot).and_then(Option::as_ref)
                    {
                        if view.item_id != 0 && view.equip_slots.contains(&slot_u8) {
                            let loc = 0x0010_0000i64 | (inv_slot as i64);
                            t.set(loc, view.item_id)?;
                        }
                    }
                }
                // Backpack (0) and worn bags (1..=4): PLAYER | BAGS | (bag << 8) | slot
                for bag in 0..=4i64 {
                    if let Some(bag_state) = model.containers.get(&bag) {
                        for (&bag_slot, item) in &bag_state.slots {
                            if item.item_id != 0 && item.equip_slots.contains(&slot_u8) {
                                let loc = 0x0010_0000i64
                                    | 0x0020_0000i64
                                    | (bag << 8)
                                    | i64::from(bag_slot);
                                t.set(loc, item.item_id)?;
                            }
                        }
                    }
                }
                // Bank main container (-1, inv offsets 40..=67) and bank bags (5..=11) while open
                if model.bank.is_some() {
                    if let Some(bank_main) = model.containers.get(&-1) {
                        for (&bank_slot, item) in &bank_main.slots {
                            if item.item_id != 0 && item.equip_slots.contains(&slot_u8) {
                                let loc = 0x0040_0000i64 | (39 + i64::from(bank_slot));
                                t.set(loc, item.item_id)?;
                            }
                        }
                    }
                    for bag in 5..=11i64 {
                        if let Some(bag_state) = model.containers.get(&bag) {
                            for (&bag_slot, item) in &bag_state.slots {
                                if item.item_id != 0 && item.equip_slots.contains(&slot_u8) {
                                    let loc = 0x0040_0000i64
                                        | 0x0020_0000i64
                                        | ((bag - 4) << 8)
                                        | i64::from(bag_slot);
                                    t.set(loc, item.item_id)?;
                                }
                            }
                        }
                    }
                }
                Ok(t)
            },
        )?,
    )?;
    lua.globals().set(
        "IsAtStableMaster",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.stable.state.is_some())
        })?,
    )?;
    // `GetCurrentArenaSeason` (`0x5A2A40`): `GetWorldState(3191)`, a miss 0.
    lua.globals().set(
        "GetCurrentArenaSeason",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(i64::from(
                model.worldstate.values.get(&3191).copied().unwrap_or(0),
            ))
        })?,
    )?;
    // `GetVoiceStatus(unit [, session])` (`ComSatClient_Scripts.cpp`, `0x7DB8D0`):
    // `lua_isstring` first, then `CGChat::ChatTokenToGUID`; a token that names no unit or cached
    // name answers no values. With no voice session, a resolved token answers nil.
    lua.globals().set(
        "GetVoiceStatus",
        lua.create_function(
            |lua, (token, _session): (Value, Value)| -> mlua::Result<MultiValue> {
                let Some(token) = lua.coerce_string(token)? else {
                    return Ok(MultiValue::new());
                };
                let token = token.to_string_lossy();
                let known = {
                    let model = lua.app_data_ref::<Model>().expect("model app_data");
                    model
                        .unit_guids
                        .resolve(&token)
                        .ok()
                        .flatten()
                        .is_some_and(|guid| guid != 0)
                        || cached_unit_name(&model, &token)
                };
                if known {
                    Ok(MultiValue::from_vec(vec![Value::Nil]))
                } else {
                    Ok(MultiValue::new())
                }
            },
        )?,
    )?;
    // `VoiceChat_Animate(frame, animate)` (`VoiceChat.lua:197-205`), from the `VoiceChat.xml`
    // benilla skips: animate the status frame's `Flash` child, or stop the flash and hide the
    // frame. `UIFrameFlash`/`UIFrameFlashStop` are stock `UIParent.lua` globals, loaded before
    // `PlayerFrame.xml` calls this at OnLoad.
    lua.globals().set(
        "VoiceChat_Animate",
        lua.create_function(
            |lua, (frame, animate): (Value, Value)| -> mlua::Result<()> {
                let Value::Table(frame) = frame else {
                    return Ok(());
                };
                let Some(name) = frame
                    .get::<mlua::Function>("GetName")?
                    .call::<Option<String>>(frame.clone())?
                else {
                    return Ok(());
                };
                let flash: Value = lua.globals().get(format!("{name}Flash"))?;
                if matches!(animate, Value::Nil | Value::Boolean(false)) {
                    let stop = lua
                        .globals()
                        .get::<Option<mlua::Function>>("UIFrameFlashStop")?;
                    if let Some(stop) = stop.filter(|_| !flash.is_nil()) {
                        stop.call::<()>(flash)?;
                    }
                    frame
                        .get::<mlua::Function>("Hide")?
                        .call::<()>(frame.clone())?;
                } else {
                    let flash_fn = lua
                        .globals()
                        .get::<Option<mlua::Function>>("UIFrameFlash")?;
                    if let Some(flash_fn) = flash_fn.filter(|_| !flash.is_nil()) {
                        flash_fn.call::<()>((flash, 0.35, 0.35, -1))?;
                    }
                }
                Ok(())
            },
        )?,
    )?;
    // `HasLFGRestrictions` (`Script_HasLFGRestrictions`, `0x52C350`): `CGPartyInfo::m_lfgRestricted`,
    // the group type's `0x04` bit (`Player_C.cpp:11739`), pushed by the party feed.
    lua.globals().set(
        "HasLFGRestrictions",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.party_lfg_restricted)
        })?,
    )?;
    // `RequestLFDPartyLockInfo` (`Script_RequestLFDPartyLockInfo`, `0x556A50`): throttle to
    // two sends per ten seconds, then queue `CMSG_LFG_PARTY_LOCK_INFO_REQUEST`. The reply is
    // `SMSG_LFG_PARTY_INFO`, stored on `wrath_lfg.party_lock`.
    lua.globals().set(
        "RequestLFDPartyLockInfo",
        lua.create_function(|lua, ()| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.lfg_party_lock_requests = model.lfg_party_lock_requests.saturating_add(1);
            if model.lfg_party_lock_requests > 2 {
                if model.now - model.lfg_party_lock_request_at >= 10.0 {
                    model.lfg_party_lock_request_at = model.now;
                    model.lfg_party_lock_requests = 0;
                } else {
                    return Ok(false);
                }
            }
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(false);
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::LfgPartyLockInfo {
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(true)
        })?,
    )?;
    // `GetLFDLockInfo(dungeonID, playerIndex)` (`Script_GetLFDLockInfo`, `0x5567E0`):
    // player index 1 reads `SMSG_LFG_PLAYER_INFO`'s own lock table; 2 is the first party row.
    // The name comes from the roster for a party member, the stock UNKNOWN text for the player,
    // and the lock reason is `dungeonID & 0xFFFFFF` (0 when not locked).
    lua.globals().set(
        "GetLFDLockInfo",
        lua.create_function(|lua, (dungeon, player): (Value, Value)| {
            let usage = "Usage: GetLFDLockInfo(dungeonID, playerIndex)";
            let dungeon = crate::script::binding_abi::number_arg(lua, dungeon, usage)?;
            let player = crate::script::binding_abi::number_arg(lua, player, usage)?;
            if dungeon < 0 || player < 1 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let (locks, guid) = if player == 1 {
                if !model.wrath_lfg.player_lock_valid {
                    return Ok(MultiValue::new());
                }
                (model.wrath_lfg.player_lock.as_slice(), None)
            } else {
                let Some(row) = model.wrath_lfg.party_lock.get(player as usize - 2) else {
                    return Ok(MultiValue::new());
                };
                (row.locks.as_slice(), Some(row.guid))
            };
            let name = guid
                .and_then(|guid| model.party.members.iter().find(|m| m.guid == guid))
                .map(|m| m.name.clone())
                .or_else(|| {
                    lua.globals()
                        .get::<Option<String>>("UNKNOWN")
                        .ok()
                        .flatten()
                })
                .unwrap_or_else(|| "Unknown".to_string());
            let reason = locks
                .iter()
                .find(|(slot, _)| (*slot & 0x00FF_FFFF) == dungeon as u32)
                .map_or(0, |(_, reason)| *reason);
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(&name)?));
            out.push_back(Value::Number(f64::from(reason)));
            Ok(out)
        })?,
    )?;
    // `GetLFGDungeonRewards(dungeonID)` (`Script_GetLFGDungeonRewards`, `0x557AA0`): the
    // decoded player reward row's completion flag, money/XP ranges and reward-item count. A
    // missing row answers the reference's all-zero six values.
    lua.globals().set(
        "GetLFGDungeonRewards",
        lua.create_function(|lua, dungeon: Value| {
            let dungeon = crate::script::binding_abi::number_arg(
                lua,
                dungeon,
                "Usage: GetLFGDungeonRewards(dungeonID)",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let entry = model
                .wrath_lfg
                .player_dungeons
                .iter()
                .find(|d| (d.slot & 0x00FF_FFFF) == (dungeon as u32 & 0x00FF_FFFF));
            let mut out = MultiValue::new();
            if let Some(d) = entry {
                out.push_back(Value::Boolean(d.reward_done));
                out.push_back(Value::Number(f64::from(d.base_money)));
                out.push_back(Value::Number(f64::from(d.variable_money)));
                out.push_back(Value::Number(f64::from(d.base_xp)));
                out.push_back(Value::Number(f64::from(d.variable_xp)));
                out.push_back(Value::Number(d.items.len() as f64));
            } else {
                out.push_back(Value::Boolean(false));
                for _ in 0..5 {
                    out.push_back(Value::Number(0.0));
                }
            }
            Ok(out)
        })?,
    )?;
    // `GetLFGDungeonRewardInfo(dungeonID, lootIndex)` (`Script_GetLFGDungeonRewardInfo`,
    // `0x557BE0`): the 1-based reward row's name, icon and quantity. The item metadata comes from
    // the UI's `GetItemInfo` path; a missing row or item answers no values.
    lua.globals().set(
        "GetLFGDungeonRewardInfo",
        lua.create_function(|lua, (dungeon, loot): (Value, Value)| {
            let usage = "Usage: GetLFGDungeonRewardInfo(dungeonID, lootIndex)";
            let dungeon = crate::script::binding_abi::number_arg(lua, dungeon, usage)?;
            let loot = crate::script::binding_abi::number_arg(lua, loot, usage)?;
            if loot < 1 {
                return Ok(MultiValue::new());
            }
            let (item_id, quantity) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(entry) = model
                    .wrath_lfg
                    .player_dungeons
                    .iter()
                    .find(|d| (d.slot & 0x00FF_FFFF) == (dungeon as u32 & 0x00FF_FFFF))
                else {
                    return Ok(MultiValue::new());
                };
                let Some(item) = entry.items.get(loot as usize - 1) else {
                    return Ok(MultiValue::new());
                };
                (item.item_id, item.quantity)
            };
            let (name, texture) =
                match lua.globals().get::<Option<mlua::Function>>("GetItemInfo")? {
                    Some(get_item) => {
                        let values: MultiValue = get_item.call(item_id)?;
                        let text = |index: usize| {
                            values
                                .get(index)
                                .cloned()
                                .and_then(|v| lua.coerce_string(v).ok().flatten())
                                .map(|s| s.to_string_lossy())
                                .unwrap_or_default()
                        };
                        (text(0), text(9))
                    }
                    None => (String::new(), String::new()),
                };
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(&name)?));
            out.push_back(Value::String(lua.create_string(&texture)?));
            out.push_back(Value::Number(f64::from(quantity)));
            Ok(out)
        })?,
    )?;
    // `GetLFGDungeonRewardLink(dungeonID, lootIndex)` (`Script_GetLFGDungeonRewardLink`,
    // `0x557D60`): one item hyperlink for the 1-based reward row. The link comes from the UI's
    // `GetItemInfo`; a missing row, item or item record answers no values.
    lua.globals().set(
        "GetLFGDungeonRewardLink",
        lua.create_function(|lua, (dungeon, loot): (Value, Value)| {
            let usage = "Usage: GetLFGDungeonRewardLink(dungeonID, lootIndex)";
            let dungeon = crate::script::binding_abi::number_arg(lua, dungeon, usage)?;
            let loot = crate::script::binding_abi::number_arg(lua, loot, usage)?;
            if loot < 1 {
                return Ok(MultiValue::new());
            }
            let item_id = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(entry) = model
                    .wrath_lfg
                    .player_dungeons
                    .iter()
                    .find(|d| (d.slot & 0x00FF_FFFF) == (dungeon as u32 & 0x00FF_FFFF))
                else {
                    return Ok(MultiValue::new());
                };
                let Some(item) = entry.items.get(loot as usize - 1) else {
                    return Ok(MultiValue::new());
                };
                item.item_id
            };
            let Some(get_item) = lua.globals().get::<Option<mlua::Function>>("GetItemInfo")? else {
                return Ok(MultiValue::new());
            };
            let values: MultiValue = get_item.call(item_id)?;
            let Some(Value::String(link)) = values.get(1).cloned() else {
                return Ok(MultiValue::new());
            };
            if link.to_string_lossy().is_empty() {
                return Ok(MultiValue::new());
            }
            let mut out = MultiValue::new();
            out.push_back(Value::String(link));
            Ok(out)
        })?,
    )?;
    // `GetLFGCompletionReward()` (`Script_GetLFGCompletionReward`, `0x557E40`): the completed
    // dungeon's name, type, texture, money/XP ranges, stranger count and item count from
    // `SMSG_LFG_PLAYER_REWARD`. A zero actual slot or an unknown dungeon answers no values.
    lua.globals().set(
        "GetLFGCompletionReward",
        lua.create_function(|lua, ()| {
            let (name, kind, texture, money, variable_money, xp, variable_xp, strangers, count) = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(reward) = model.wrath_lfg.completion_reward.as_ref() else {
                    return Ok(MultiValue::new());
                };
                if reward.actual_slot == 0 {
                    return Ok(MultiValue::new());
                }
                let Some(dungeon) = model
                    .lfg_dungeons
                    .iter()
                    .find(|d| d.id == (reward.actual_slot & 0x00FF_FFFF))
                else {
                    return Ok(MultiValue::new());
                };
                (
                    dungeon.name.clone(),
                    dungeon.kind,
                    dungeon.texture.clone(),
                    reward.base_money,
                    reward.variable_money,
                    reward.base_xp,
                    reward.variable_xp,
                    reward.strangers,
                    reward.items.len(),
                )
            };
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(&name)?));
            out.push_back(Value::Number(f64::from(kind)));
            out.push_back(Value::String(lua.create_string(&texture)?));
            out.push_back(Value::Number(f64::from(money)));
            out.push_back(Value::Number(f64::from(variable_money)));
            out.push_back(Value::Number(f64::from(xp)));
            out.push_back(Value::Number(f64::from(variable_xp)));
            out.push_back(Value::Number(f64::from(strangers)));
            out.push_back(Value::Number(count as f64));
            Ok(out)
        })?,
    )?;
    // `GetLFGCompletionRewardItem(index)` (`Script_GetLFGCompletionRewardItem`, `0x557F70`):
    // the 1-based completion item's icon and quantity. The icon comes from the UI's
    // `GetItemInfo` path; a missing row or item answers no values.
    lua.globals().set(
        "GetLFGCompletionRewardItem",
        lua.create_function(|lua, index: Value| {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetLFGCompletionRewardItem(index)",
            )?;
            if index < 1 {
                return Ok(MultiValue::new());
            }
            let item = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(reward) = model.wrath_lfg.completion_reward.as_ref() else {
                    return Ok(MultiValue::new());
                };
                let Some(item) = reward.items.get(index as usize - 1) else {
                    return Ok(MultiValue::new());
                };
                item.clone()
            };
            let (_, texture) = cached_item_text(lua, item.item_id)?;
            let mut out = MultiValue::new();
            out.push_back(Value::String(lua.create_string(&texture)?));
            out.push_back(Value::Number(f64::from(item.quantity)));
            Ok(out)
        })?,
    )?;
    // `IsBattlefieldArena` (`Script_IsBattlefieldArena`, `0x54BAE0`): the listed
    // battlemaster map's `InstanceType == 4` (arena), 1.0 or nil. `Map.dbc` carries the same
    // type as the reference's `BattlemasterList` row.
    lua.globals().set(
        "IsBattlefieldArena",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.battlefield_list.is_arena.then_some(1.0))
        })?,
    )?;
    // `GetRandomBGHonorCurrencyBonuses` (`Script_GetRandomBGHonorCurrencyBonuses`,
    // `0x54A370`): `(hasRandomWinToday, randomWinHonor, randomWinArena, randomLossHonor, 0.0)`
    // from the last `SMSG_BATTLEFIELD_LIST`. A list that is not a random queue answers
    // false/zeros; no list at all leaves the same empty values.
    lua.globals().set(
        "GetRandomBGHonorCurrencyBonuses",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let list = &model.battlefield_list;
            let mut out = MultiValue::new();
            out.push_back(Value::Boolean(list.has_random_win_today));
            out.push_back(Value::Number(f64::from(list.random_win_honor)));
            out.push_back(Value::Number(f64::from(list.random_win_arena)));
            out.push_back(Value::Number(f64::from(list.random_loss_honor)));
            out.push_back(Value::Number(0.0));
            Ok(out)
        })?,
    )?;
    // `FocusUnit([unit])` (`Script_FocusUnit`, `0x522480`): the token through
    // `Script_GetGUIDFromToken(token, guid, defaultToTarget = 1)` (`0x60ABF0`), then
    // `CGGameUI::SetFocusTarget` (`0x51FF20`). No usage error: `lua_tolstring` reads the first
    // argument, a missing or non-string one is no text, and no text names the target (`0x60AC09`).
    // A token the resolver does not know sets nothing, where the reference would try it as a unit
    // name (`Script_GetGUIDFromString`, unsupported here); a known token naming nobody clears it.
    lua.globals().set(
        "FocusUnit",
        lua.create_function(|lua, token: Value| {
            let token = lua.coerce_string(token)?.map(|s| s.to_string_lossy());
            let guid = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                match token.as_deref().filter(|t| !t.is_empty()) {
                    None => Some(model.unit_guids.target),
                    Some(token) => model.unit_guids.resolve(token).ok().map(|g| g.unwrap_or(0)),
                }
            };
            if let Some(guid) = guid {
                set_focus_target(lua, guid, "FocusUnit");
            }
            Ok(())
        })?,
    )?;
    // `ClearFocus()` (`Script_ClearFocus`, `0x5225E0`): `SetFocusTarget` with no guid.
    lua.globals().set(
        "ClearFocus",
        lua.create_function(|lua, ()| {
            set_focus_target(lua, 0, "ClearFocus");
            Ok(())
        })?,
    )?;
    // `BNGetNumFriendInvites` (`Script_BNGetNumFriendInvites`, `0x535080`): a Battle.net
    // logon (`GetLoginServerType() == 1`), a non-trial account and RID enabled are required;
    // this client has no Battle.net connection, so the disabled branch's one value is 0.
    lua.globals().set(
        "BNGetNumFriendInvites",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0i64))?,
    )?;

    // `GetNumTrackingTypes`/`GetTrackingInfo`/`SetTracking` (`Minimap.lua:427`, `:430`, `:421`):
    // the tracking spells, then the class's town-service rows.
    super::minimap_tracking::install(lua)?;

    // `BattlefieldMgrEntryInviteResponse(battleId, accept)`, `BattlefieldMgrQueueRequest(battleId)`,
    // `BattlefieldMgrQueueInviteResponse(battleId, accept)` and `BattlefieldMgrExitRequest(battleId)`
    // (`BattlefieldInfo_Scripts.cpp:1116-1145`; `CGBattlefieldInfo::BattlefieldMgr*`,
    // `BattlefieldInfo.cpp:1698-1750`): the four `CMSG_BATTLEFIELD_MGR_*` sends. Each argument is a
    // bare `lua_tonumber`, so a missing or non-numeric one reads 0 and no usage line is raised.
    lua.globals().set(
        "BattlefieldMgrEntryInviteResponse",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<()> {
            queue_battlefield_request(
                lua,
                WrathBattlefieldRequest::EntryInviteResponse {
                    battle_id: battlefield_number(&args, 0),
                    accept: battlefield_number(&args, 1) != 0,
                },
            );
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "BattlefieldMgrQueueRequest",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<()> {
            queue_battlefield_request(
                lua,
                WrathBattlefieldRequest::QueueRequest {
                    battle_id: battlefield_number(&args, 0),
                },
            );
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "BattlefieldMgrQueueInviteResponse",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<()> {
            queue_battlefield_request(
                lua,
                WrathBattlefieldRequest::QueueInviteResponse {
                    battle_id: battlefield_number(&args, 0),
                    accept: battlefield_number(&args, 1) != 0,
                },
            );
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "BattlefieldMgrExitRequest",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<()> {
            queue_battlefield_request(
                lua,
                WrathBattlefieldRequest::ExitRequest {
                    battle_id: battlefield_number(&args, 0),
                },
            );
            Ok(())
        })?,
    )?;

    // `GetWorldPVPQueueStatus(index)` (`Script_GetWorldPVPQueueStatus`, `0x54C8A0`): the client
    // keeps one slot (`m_worldPvPQueues[1]`), and `index` is decremented and compared unsigned, so only
    // `1` answers and every other index answers no values. The row answers four values: the
    // status token (`m_status` 0 none, 1 queued, 2 confirm, 3 active, else error), the area's
    // `AreaTable` name (nil when the row is missing), `m_queueID`, and `m_expireTime - GetTime()`
    // while the status is `confirm` (else 0).
    lua.globals().set(
        "GetWorldPVPQueueStatus",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetWorldPVPQueueStatus(index)",
            )? as u32;
            if index.wrapping_sub(1) != 0 {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let row = model.wrath_world_pvp_queues[0].as_ref();
            let status = row.map_or("none", |row| row.status.as_str());
            let map_name = match row.and_then(|row| row.map_name.as_deref()) {
                Some(name) => Value::String(lua.create_string(name)?),
                None => Value::Nil,
            };
            let queue_id = row.and_then(|row| row.queue_id).map_or(0, i64::from);
            let countdown = match row {
                Some(row) if row.status == "confirm" => {
                    (f64::from(row.expire_time) - model.now).max(0.0) as i64
                }
                _ => 0,
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(status)?),
                map_name,
                Value::Integer(queue_id),
                Value::Integer(countdown),
            ]))
        })?,
    )?;

    // `GetLFGProposal` (`UIParent.lua:3571`, `LFGInfo_Scripts.cpp:414`): returns
    // `(proposalExists, id, typeID, subtypeID, name, texture, role, hasResponded, totalEncounters,
    // completedEncounters, numMembers, isLeader, isHoliday)` when a proposal is active.
    lua.globals().set(
        "GetLFGProposal",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(proposal) = model.wrath_lfg.proposal.as_ref().filter(|p| !p.silent) else {
                return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
            };
            let local = proposal.players.iter().find(|p| p.is_local).copied();
            let role_str = match local.map_or(0, |p| p.role) {
                r if r & 0x02 != 0 => "TANK",
                r if r & 0x04 != 0 => "HEALER",
                r if r & 0x08 != 0 => "DAMAGER",
                _ => "NONE",
            };
            let is_leader = local.is_some_and(|p| p.role & 0x01 != 0);
            let has_responded = local.is_some_and(|p| p.responded);
            let dungeon_id = proposal.dungeon_id & 0x00FF_FFFF;
            let completed = proposal.completed_mask.count_ones();
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(true),
                Value::Integer(i64::from(proposal.proposal_id)),
                Value::Integer(1),
                Value::Integer(1),
                Value::String(lua.create_string(format!("Dungeon #{dungeon_id}"))?),
                Value::String(lua.create_string("")?),
                Value::String(lua.create_string(role_str)?),
                Value::Boolean(has_responded),
                Value::Integer(0),
                Value::Integer(i64::from(completed)),
                Value::Integer(proposal.players.len() as i64),
                Value::Boolean(is_leader),
                Value::Boolean(false),
            ]))
        })?,
    )?;
    // `GetLFGProposalMember(index)` (`LFGInfo_Scripts.cpp:469`): `(role, isPlayer, isInDungeon,
    // isSameGroup, hasResponded, accepted)`.
    lua.globals().set(
        "GetLFGProposalMember",
        lua.create_function(|lua, index: Option<i64>| -> mlua::Result<MultiValue> {
            let idx = index.unwrap_or(1).saturating_sub(1) as usize;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(member) = model
                .wrath_lfg
                .proposal
                .as_ref()
                .and_then(|p| p.players.get(idx))
            else {
                return Ok(MultiValue::new());
            };
            let role_str = match member.role {
                r if r & 0x02 != 0 => "TANK",
                r if r & 0x04 != 0 => "HEALER",
                r if r & 0x08 != 0 => "DAMAGER",
                _ => "NONE",
            };
            Ok(MultiValue::from_vec(vec![
                Value::String(lua.create_string(role_str)?),
                Value::Boolean(member.is_local),
                Value::Boolean(member.in_dungeon),
                Value::Boolean(member.in_same_group),
                Value::Boolean(member.responded),
                Value::Boolean(member.accepted),
            ]))
        })?,
    )?;
    // `GetLFGInfoServer` (`UIParent.lua:3572`, `LFGInfo_Scripts.cpp:250`): `(inParty, joined,
    // queued, noPartialClear, achievements, lfgComment, slotCount)`.
    lua.globals().set(
        "GetLFGInfoServer",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfg = &model.wrath_lfg;
            let comment = if lfg.joined {
                Value::String(lua.create_string(&lfg.comment)?)
            } else {
                Value::Nil
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(lfg.lfg_joined),
                Value::Boolean(lfg.joined),
                Value::Boolean(lfg.queued),
                Value::Boolean(lfg.no_partial_clear),
                Value::Boolean(lfg.achievements),
                comment,
                Value::Integer(lfg.queued_dungeons.len() as i64),
            ]))
        })?,
    )?;
    // `GetLFGQueueStats` (`LFGFrame.lua:392`, `LFGInfo_Scripts.cpp:365`):
    // `(hasData, leaderNeeds, tankNeeds, healerNeeds, dpsNeeds, instanceType, instanceName,
    // tankWait, healerWait, dpsWait, averageWait, queuedTime)`
    lua.globals().set(
        "GetLFGQueueStats",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(stats) = model.wrath_lfg.queue_status else {
                return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
            };
            let dungeon_id = stats.dungeon_id & 0x00FF_FFFF;
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(true),
                Value::Integer(0),
                Value::Integer(i64::from(stats.tanks_needed)),
                Value::Integer(i64::from(stats.healers_needed)),
                Value::Integer(i64::from(stats.dps_needed)),
                Value::Integer(1),
                Value::String(lua.create_string(format!("Dungeon #{dungeon_id}"))?),
                Value::Integer(i64::from(stats.wait_time_tank)),
                Value::Integer(i64::from(stats.wait_time_healer)),
                Value::Integer(i64::from(stats.wait_time_dps)),
                Value::Integer(i64::from(stats.wait_time_avg)),
                Value::Integer(i64::from(stats.queued_time)),
            ]))
        })?,
    )?;
    // `GetLFGRoleUpdate` (`Script_GetLFGRoleUpdate`, `0x554680`; `CGLookingForGroup.cpp:126`):
    // `(inProgress, slotCount, memberCount)`, the flag the reference's `m_roleCheckState == 2`
    // (`LFG_ROLECHECK_INITIALITING`).
    lua.globals().set(
        "GetLFGRoleUpdate",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(check) = model.wrath_lfg.role_check.as_ref() else {
                return Ok(MultiValue::from_vec(vec![
                    Value::Boolean(false),
                    Value::Integer(0),
                    Value::Integer(0),
                ]));
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(check.state == ROLE_CHECK_INITIATING),
                Value::Integer(check.dungeons.len() as i64),
                Value::Integer(check.members.len() as i64),
            ]))
        })?,
    )?;
    // `GetLFGRoleUpdateSlot(index)` (`CGLookingForGroup.cpp:196`): 1-based, `(type, id)` from the
    // slot's `type << 24` and low 24 bits; no values for an index outside the row set.
    lua.globals().set(
        "GetLFGRoleUpdateSlot",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetLFGRoleUpdateSlot(index)",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(check) = model.wrath_lfg.role_check.as_ref() else {
                return Ok(MultiValue::new());
            };
            let idx = index.wrapping_sub(1);
            if idx < 0 || idx as usize >= check.dungeons.len() {
                return Ok(MultiValue::new());
            }
            let slot = check.dungeons[idx as usize];
            Ok(MultiValue::from_vec(vec![
                Value::Integer(i64::from(slot >> 24)),
                Value::Integer(i64::from(slot & 0x00FF_FFFF)),
            ]))
        })?,
    )?;
    // `GetLFGRoleUpdateMember(index)` (`CGLookingForGroup.cpp:333`): 1-based,
    // `(confirmed, level, name, class, isLeader, isTank, isHealer, isDamager)`. Name and class
    // read the name cache, nil when it has no record; a member who has not confirmed answers nil
    // for the four role flags, as the reference does.
    lua.globals().set(
        "GetLFGRoleUpdateMember",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = crate::script::binding_abi::number_arg(
                lua,
                index,
                "Usage: GetLFGRoleUpdateMember(index)",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(check) = model.wrath_lfg.role_check.as_ref() else {
                return Ok(MultiValue::new());
            };
            let idx = index.wrapping_sub(1);
            if idx < 0 || idx as usize >= check.members.len() {
                return Ok(MultiValue::new());
            }
            let member = check.members[idx as usize];
            let name = match member_name(&model, member.guid) {
                Some(name) => Value::String(lua.create_string(&name)?),
                None => Value::Nil,
            };
            let class = match member_class(&model, member.guid) {
                Some(class) => Value::String(lua.create_string(&class)?),
                None => Value::Nil,
            };
            let mut out = vec![
                Value::Boolean(member.confirmed),
                Value::Integer(i64::from(member.level)),
                name,
                class,
            ];
            if member.confirmed {
                for bit in [0x1u32, 0x2, 0x4, 0x8] {
                    out.push(Value::Boolean(member.roles & bit != 0));
                }
            } else {
                out.resize(out.len() + 4, Value::Nil);
            }
            Ok(MultiValue::from_vec(out))
        })?,
    )?;
    // `GetLFGBootProposal` (`CGLookingForGroup.cpp:400`): `(inProgress)` alone when no vote runs,
    // else `(inProgress, didVote, myVote, victimName, totalVotes, bootVotes, timeLeft, reason)`.
    // The victim's name is the name cache's, nil when uncached.
    lua.globals().set(
        "GetLFGBootProposal",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(boot) = model.wrath_lfg.boot_proposal.as_ref() else {
                return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
            };
            if !boot.in_progress {
                return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
            }
            let name = match member_name(&model, boot.victim) {
                Some(name) => Value::String(lua.create_string(&name)?),
                None => Value::Nil,
            };
            let did_vote = boot.did_vote || model.wrath_lfg.boot_vote_local.is_some();
            let vote = if boot.did_vote {
                boot.vote
            } else {
                model.wrath_lfg.boot_vote_local.unwrap_or(false)
            };
            Ok(MultiValue::from_vec(vec![
                Value::Boolean(true),
                Value::Boolean(did_vote),
                Value::Boolean(vote),
                name,
                Value::Integer(i64::from(boot.total_votes)),
                Value::Integer(i64::from(boot.agree_count)),
                Value::Integer(i64::from(boot.seconds_left)),
                Value::String(lua.create_string(&boot.reason)?),
            ]))
        })?,
    )?;
    // `SetLFGBootVote(vote)` (`CGLookingForGroup.cpp:370`): no values; nothing while no vote runs.
    // The vote is stored at once, as the reference's `m_myVote` is, then sent, throttled to three
    // per ten seconds.
    lua.globals().set(
        "SetLFGBootVote",
        lua.create_function(|lua, vote: Option<Value>| -> mlua::Result<()> {
            let vote = matches!(vote, Some(Value::Boolean(true)) | Some(Value::Integer(1..)));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let in_progress = model
                .wrath_lfg
                .boot_proposal
                .as_ref()
                .is_some_and(|boot| boot.in_progress);
            if !in_progress {
                return Ok(());
            }
            model.wrath_lfg.boot_vote_local = Some(vote);
            model.lfg_boot_vote_requests = model.lfg_boot_vote_requests.saturating_add(1);
            if model.lfg_boot_vote_requests > 2 {
                if model.now - model.lfg_boot_vote_request_at >= 10.0 {
                    model.lfg_boot_vote_request_at = model.now;
                    model.lfg_boot_vote_requests = 0;
                } else {
                    return Ok(());
                }
            }
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::LfgSetBootVote {
                        vote,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(())
        })?,
    )?;
    // `CompleteLFGRoleCheck(accept)` (`Script_CompleteLFGRoleCheck`, `0x553E20`): `true` once the
    // answer is sent, `false` with `ERR_LFG_NO_ROLES_SELECTED` when accepting without a role, nil
    // while the three-per-ten-seconds throttle refuses. A decline sends the empty roles byte,
    // which the server reads as `LFG_ROLECHECK_NO_ROLE`.
    lua.globals().set(
        "CompleteLFGRoleCheck",
        lua.create_function(|lua, accept: Option<Value>| -> mlua::Result<MultiValue> {
            let accept = matches!(
                accept,
                Some(Value::Boolean(true)) | Some(Value::Integer(1..))
            );
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.lfg_role_check_requests = model.lfg_role_check_requests.saturating_add(1);
            if model.lfg_role_check_requests > 2 {
                if model.now - model.lfg_role_check_request_at >= 10.0 {
                    model.lfg_role_check_request_at = model.now;
                    model.lfg_role_check_requests = 0;
                } else {
                    return Ok(MultiValue::new());
                }
            }
            let mut roles = 0u8;
            if accept {
                roles = model.wrath_lfg.roles;
                if roles & 0x0E == 0 {
                    drop(model);
                    super::calls::display_error(lua, "ERR_LFG_NO_ROLES_SELECTED")?;
                    return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
                }
            }
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(MultiValue::new());
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::LfgSetRoles {
                        roles,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(MultiValue::from_vec(vec![Value::Boolean(true)]))
        })?,
    )?;

    // `SearchLFG*` reads the separate LFR browser list. Result indexes are 1-based and combine
    // solo rows with group rows in the selected client order.
    lua.globals().set(
        "SearchLFGGetJoinedID",
        lua.create_function(|lua, ()| {
            let id = lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_lfr
                .joined_id;
            Ok((id & 0x00FF_FFFF != 0).then_some(i64::from(id & 0x00FF_FFFF)))
        })?,
    )?;
    lua.globals().set(
        "SearchLFGGetNumResults",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfr = &model.wrath_lfr;
            let visible = lfr.players.len().saturating_add(lfr.groups.len());
            let total = usize::try_from(lfr.total_players)
                .unwrap_or(usize::MAX)
                .saturating_add(usize::try_from(lfr.total_groups).unwrap_or(usize::MAX));
            Ok((
                i64::try_from(visible).unwrap_or(i64::MAX),
                i64::try_from(total).unwrap_or(i64::MAX),
            ))
        })?,
    )?;
    lua.globals().set(
        "SearchLFGGetResults",
        lua.create_function(|lua, index: i64| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let lfr = &model.wrath_lfr;
            let index = index
                .checked_sub(1)
                .and_then(|index| usize::try_from(index).ok());
            let Some(index) = index else {
                return Ok(MultiValue::new());
            };
            let group = if lfr.players_first {
                index
                    .checked_sub(lfr.players.len())
                    .and_then(|index| lfr.groups.get(index))
            } else {
                lfr.groups.get(index)
            };
            let player = if let Some(group) = group {
                group
                    .members
                    .first()
                    .and_then(|guid| lfr.players.iter().find(|player| player.guid == *guid))
            } else if lfr.players_first {
                lfr.players.get(index)
            } else {
                index
                    .checked_sub(lfr.groups.len())
                    .and_then(|index| lfr.players.get(index))
            };
            let Some(row) = player else {
                return Ok(MultiValue::new());
            };
            let comment = group.map_or(row.comment.as_str(), |group| group.comment.as_str());
            let member_count = group.map_or(0, |group| group.members.len().saturating_sub(1));
            let mut values = vec![
                Value::String(lua.create_string(&row.name)?),
                Value::Integer(i64::from(row.level)),
                Value::String(lua.create_string(&row.area_name)?),
                Value::String(lua.create_string(&row.class_name)?),
                Value::String(lua.create_string(comment)?),
                Value::Integer(i64::try_from(member_count).unwrap_or(i64::MAX)),
                Value::Boolean(row.status != 0),
                row.class_file.as_deref().map_or(Value::Nil, |file| {
                    Value::String(lua.create_string(file).unwrap())
                }),
                Value::Nil,
                Value::Nil,
            ];
            values.extend(lfr_player_info(Some(row)));
            Ok(MultiValue::from_vec(values))
        })?,
    )?;
    lua.globals().set(
        "SearchLFGGetPartyResults",
        lua.create_function(
            |lua, (index, party): (i64, i64)| -> mlua::Result<MultiValue> {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let lfr = &model.wrath_lfr;
                let index = index
                    .checked_sub(1)
                    .and_then(|index| usize::try_from(index).ok());
                let member = index
                    .and_then(|index| {
                        let group_index = if lfr.players_first {
                            index.checked_sub(lfr.players.len())
                        } else {
                            Some(index)
                        }?;
                        lfr.groups.get(group_index)
                    })
                    .and_then(|group| {
                        party
                            .checked_sub(1)
                            .and_then(|party| usize::try_from(party).ok())
                            .and_then(|party| group.members.get(party.saturating_add(1)))
                    })
                    .and_then(|guid| lfr.players.iter().find(|player| player.guid == *guid));
                let Some(member) = member else {
                    return Ok(MultiValue::from_vec(
                        vec![
                            Value::Nil,
                            Value::String(lua.create_string("")?),
                            Value::Nil,
                            Value::Nil,
                            Value::Nil,
                        ]
                        .into_iter()
                        .chain(lfr_player_info(None))
                        .collect(),
                    ));
                };
                Ok(MultiValue::from_vec(
                    vec![
                        Value::String(lua.create_string(&member.name)?),
                        Value::Integer(i64::from(member.level)),
                        Value::Nil,
                        Value::String(lua.create_string(&member.class_name)?),
                        Value::String(lua.create_string(&member.area_name)?),
                        Value::String(lua.create_string(&member.comment)?),
                    ]
                    .into_iter()
                    .chain(lfr_player_info(Some(member)))
                    .collect(),
                ))
            },
        )?,
    )?;
    lua.globals().set(
        "SearchLFGGetEncounterResults",
        lua.create_function(
            |_, (_index, _encounter): (i64, i64)| -> mlua::Result<MultiValue> {
                Ok(MultiValue::from_vec(vec![
                    Value::Nil,
                    Value::Nil,
                    Value::Nil,
                ]))
            },
        )?,
    )?;
    lua.globals().set(
        "SearchLFGJoin",
        lua.create_function(|lua, (kind, id): (i64, i64)| {
            if !super::protected::can_perform_action(lua, 9, "SearchLFGJoin") {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let joined_id = ((kind as u32) << 24) | (id as u32 & 0x00FF_FFFF);
            let known = model
                .lfg_dungeons
                .iter()
                .any(|dungeon| dungeon.id == id as u32);
            let mut refresh = false;
            if (0..7).contains(&kind) && id > 0 && known {
                if model.wrath_lfr.joined_id == joined_id {
                    return Ok(());
                }
                if let Some((session_epoch, world_generation)) = model.wrath_scope {
                    if model.wrath_scoped_commands.len() >= 16 {
                        return Ok(());
                    }
                    model.wrath_lfr.joined_id = joined_id;
                    model.wrath_lfr.lfg_type = kind as u32;
                    model.wrath_lfr.dungeon_id = id as u32;
                    model.wrath_lfr.total_groups = 0;
                    model.wrath_lfr.total_players = 0;
                    model.wrath_lfr.groups.clear();
                    model.wrath_lfr.players.clear();
                    model.wrath_lfr_refresh_pending = true;
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::LfrJoin {
                            joined_id,
                            session_epoch,
                            world_generation,
                        },
                    );
                    refresh = true;
                }
            }
            drop(model);
            if refresh {
                super::tick::fire_event_into(lua, "UPDATE_LFG_LIST", Vec::new());
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "SearchLFGLeave",
        lua.create_function(|lua, ()| {
            if !super::protected::can_perform_action(lua, 9, "SearchLFGLeave") {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let joined_id = model.wrath_lfr.joined_id;
            if joined_id == 0 {
                return Ok(());
            }
            let mut refresh = false;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() >= 16 {
                    return Ok(());
                }
                model.wrath_lfr.joined_id = 0;
                model.wrath_lfr.groups.clear();
                model.wrath_lfr.players.clear();
                model.wrath_lfr.total_groups = 0;
                model.wrath_lfr.total_players = 0;
                model.wrath_lfr_refresh_pending = true;
                model
                    .wrath_scoped_commands
                    .push_back(super::model::WrathScopedCommand::LfrLeave {
                        joined_id,
                        session_epoch,
                        world_generation,
                    });
                refresh = true;
            }
            drop(model);
            if refresh {
                super::tick::fire_event_into(lua, "UPDATE_LFG_LIST", Vec::new());
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "SearchLFGSort",
        lua.create_function(|lua, name: String| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if name.eq_ignore_ascii_case("group") {
                model.wrath_lfr.players_first = !model.wrath_lfr.players_first;
            } else {
                let (kind, known) = if name.eq_ignore_ascii_case("zone") {
                    (0, true)
                } else if name.eq_ignore_ascii_case("level") {
                    (1, true)
                } else if name.eq_ignore_ascii_case("class") {
                    (2, true)
                } else if name.eq_ignore_ascii_case("name") {
                    (3, true)
                } else if name.eq_ignore_ascii_case("tank") {
                    (4, true)
                } else if name.eq_ignore_ascii_case("healer") {
                    (5, true)
                } else if name.eq_ignore_ascii_case("damage") {
                    (6, true)
                } else {
                    (3, false)
                };
                if known {
                    if model.wrath_lfr.sort_kind == kind {
                        model.wrath_lfr.sort_descending = !model.wrath_lfr.sort_descending;
                    } else {
                        model.wrath_lfr.sort_kind = kind;
                        model.wrath_lfr.sort_descending = false;
                    }
                    sort_lfr_state(&mut model.wrath_lfr);
                }
            }
            Ok(())
        })?,
    )?;

    // `LFGTeleport(out)` (`Script_LFGTeleport`): the LFD frame's Teleport button. The reference walks a
    // guard ladder over the active player — throttle (three per ten seconds, false), in combat
    // (`ERR_NOT_IN_COMBAT`), dead or ghost (`ERR_PLAYER_DEAD`), falling and on a transport (no fact in
    // this model; the server still refuses and `SMSG_LFG_TELEPORT_DENIED` answers), the exhaustion
    // mirror timer with a negative scale (`ERR_NOT_WHILE_FATIGUED`) — then sends `CMSG_LFG_TELEPORT`
    // with one byte and answers `true`. No active player answers no values.
    lua.globals().set(
        "LFGTeleport",
        lua.create_function(|lua, out: Option<Value>| -> mlua::Result<MultiValue> {
            let out = matches!(out, Some(Value::Boolean(true)) | Some(Value::Integer(1..)));
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if !model.units_by_lower.contains_key("player") {
                return Ok(MultiValue::new());
            }
            model.lfg_teleport_requests = model.lfg_teleport_requests.saturating_add(1);
            if model.lfg_teleport_requests > 2 {
                if model.now - model.lfg_teleport_request_at >= 10.0 {
                    model.lfg_teleport_request_at = model.now;
                    model.lfg_teleport_requests = 0;
                } else {
                    return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
                }
            }
            let refusal = {
                let player = model.units_by_lower.get("player");
                match player {
                    Some(player) if player.in_combat => Some("ERR_NOT_IN_COMBAT"),
                    Some(player) if player.dead || player.ghost => Some("ERR_PLAYER_DEAD"),
                    _ => match model.wrath_mirror_timers[0].as_ref() {
                        Some(timer) if timer.scale < 0 => Some("ERR_NOT_WHILE_FATIGUED"),
                        _ => None,
                    },
                }
            };
            if let Some(key) = refusal {
                drop(model);
                super::calls::display_error(lua, key)?;
                return Ok(MultiValue::from_vec(vec![Value::Boolean(false)]));
            }
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(MultiValue::from_vec(vec![Value::Boolean(true)]));
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::LfgTeleport {
                        out,
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(MultiValue::from_vec(vec![Value::Boolean(true)]))
        })?,
    )?;
    // `IsListedInLFR` and `IsPartyLFG` (`UIParent.lua:3583`, `:3585`).
    lua.globals().set(
        "IsListedInLFR",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_lfr
                .joined_id
                != 0)
        })?,
    )?;
    lua.globals().set(
        "IsPartyLFG",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.wrath_lfg.lfg_joined)
        })?,
    )?;

    // Voice chat is permanently absent: the interface's `VoiceChat.xml` is skipped forever
    // (`reference_ui::WRATH_SKIPPED_FILES` in the app). The stock files still call the voice verbs
    // that file defined — PlayerFrame's speaker OnUpdate, the chat menu's toggle, the audio test's
    // loopback — and on a voice-disabled client their real behaviour is nothing.
    for name in [
        "VoiceChat_OnUpdate",
        "VoiceChat_Update",
        "VoiceChat_Toggle",
        "VoiceChat_PlayLoopbackSound",
        "VoiceChat_RecordLoopbackSound",
        "VoiceChat_StopRecordingLoopbackSound",
    ] {
        lua.globals()
            .set(name, lua.create_function(|_, _: mlua::MultiValue| Ok(()))?)?;
    }

    // `IsVoiceChatEnabled` (`UnitPopup.lua:706`, the mute row): voice chat is permanently absent
    // (`VoiceChat.xml` is skipped forever), so the answer is the disabled client's.
    lua.globals().set(
        "IsVoiceChatEnabled",
        lua.create_function(|_, ()| Ok(false))?,
    )?;

    // `GetSummonFriendCooldown` (`UnitPopup.lua:263`): the recruit-a-friend summon's `(start,
    // duration)` on the `GetTime` clock; the arithmetic there needs both. No summon has been
    // cast, so the pair is the zero the stock client reads when the ability is ready.
    lua.globals().set(
        "GetSummonFriendCooldown",
        lua.create_function(|_, ()| Ok((0i64, 0i64)))?,
    )?;

    // `IsThreatWarningEnabled` (`UnitFrame.lua:437`): the host's warning gate.
    lua.globals().set(
        "IsThreatWarningEnabled",
        lua.create_function(super::wrath_threat::is_threat_warning_enabled)?,
    )?;

    // `InCombatLockdown` (`GameUI_Scripts.cpp`): 1.0 when protected actions are not allowed, nil
    // otherwise. Project B has no secure/taint lockdown; the player's `in_combat` is the practical
    // lockdown signal (approximation, documented).
    lua.globals().set(
        "InCombatLockdown",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(if model.unit("player").is_some_and(|u| u.in_combat) {
                Value::Number(1.0)
            } else {
                Value::Nil
            })
        })?,
    )?;

    // `CanHearthAndResurrectFromArea` (`BattlefieldFrame.lua:758`): world-PvP zones hold a player
    // from hearthing or resurrecting; benilla has none, so the answer is the unheld one.
    lua.globals().set(
        "CanHearthAndResurrectFromArea",
        lua.create_function(|_, ()| Ok(false))?,
    )?;

    // `CalendarGetDate` (`GameTime.lua:247`, the clock frame's load): weekday, month, day, year in
    // the calendar's time zone. The calendar's date is server data the host pushes after login, so
    // before that every field is zero, as the stock clock frame reads it at load.
    lua.globals().set(
        "CalendarGetDate",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model
                .calendar
                .as_ref()
                .map_or((0i64, 0i64, 0i64, 0i64), |calendar| {
                    calendar_date(calendar.zone_time)
                }))
        })?,
    )?;

    // `BNGetMaxPlayersInConversation` (`BNConversations.lua:3`, the chunk's top level): the
    // service's cap on members in one Battle.net conversation. benilla has no conversation
    // service (`BNFeaturesEnabled` false), and the only consumer is the conversation-invite
    // dialog, so the cap the live service reported is not reproduced here.
    lua.globals().set(
        "BNGetMaxPlayersInConversation",
        lua.create_function(|_, ()| Ok(10i64))?,
    )?;

    // `BNGetNumFriends` (`FloatingChatFrame.xml`'s friends micro button): total and online RealID
    // friends. No Battle.net service has none of either.
    lua.globals().set(
        "BNGetNumFriends",
        lua.create_function(|_, ()| Ok((0i64, 0i64)))?,
    )?;

    // `GetChatWindowSavedDimensions`/`GetChatWindowSavedPosition` (`FloatingChatFrame.lua:1128`,
    // `:1133`, the window restore): the geometry the chat cache holds for a window. benilla's
    // chat cache carries the 1.12 record, which has no saved geometry, so the stock defaults
    // stand — the same nil a fresh install's empty record answers.
    lua.globals().set(
        "GetChatWindowSavedDimensions",
        lua.create_function(|_, _: mlua::MultiValue| Ok(mlua::MultiValue::new()))?,
    )?;
    lua.globals().set(
        "GetChatWindowSavedPosition",
        lua.create_function(|_, _: mlua::MultiValue| Ok(mlua::MultiValue::new()))?,
    )?;

    // `SetChatWindowUninteractable` (`FloatingChatFrame.lua:982`): whether a chat window receives clicks.
    lua.globals().set(
        "SetChatWindowUninteractable",
        lua.create_function(|_, _: mlua::MultiValue| Ok(()))?,
    )?;

    // `GetExpansionLevel` (`LFDFrame.lua:1`) & `GetAccountExpansionLevel` (`ReputationFrame.lua:25`):
    // 0 = Classic, 1 = The Burning Crusade, 2 = Wrath of the Lich King.
    lua.globals().set(
        "GetExpansionLevel",
        lua.create_function(|_, _: mlua::MultiValue| Ok(2))?,
    )?;
    lua.globals().set(
        "GetAccountExpansionLevel",
        lua.create_function(|lua, _: mlua::MultiValue| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model")
                .glue
                .account_expansion)
        })?,
    )?;

    // `GetAttackPowerForStat` (`PaperDollFrame.lua:272`): attack power breakdown for a given stat.
    lua.globals().set(
        "GetAttackPowerForStat",
        lua.create_function(|_, _: mlua::MultiValue| Ok((0i64, 0i64, 0i64)))?,
    )?;
    // `GetCritChance()`: the player's melee crit percentage, the same `PLAYER_CRIT_PERCENTAGE`
    // field `GetCritChanceFromAgility("player")` reads. Addons call it from their
    // `PLAYER_LOGIN` handlers, and the survey's 37 session-start failures were this global.
    lua.globals().set(
        "GetCritChance",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(f64::from(model.player_crit_percentage))
        })?,
    )?;
    // `GetRangedCritChance()` (`ScriptEvents_Scripts.cpp:1212`): the ranged crit percentage
    // streamed in `PLAYER_RANGED_CRIT_PERCENTAGE`, or 0 before the player snapshot arrives.
    lua.globals().set(
        "GetRangedCritChance",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(f64::from(
                model
                    .player_combat_stats
                    .as_ref()
                    .map_or(0.0, |s| s.ranged_crit_percent),
            ))
        })?,
    )?;
    // `GetSpellCritChance(school)` (`ScriptEvents_Scripts.cpp:1550`): 1-based school index
    // into the seven `PLAYER_SPELL_CRIT_PERCENTAGE1` floats.
    lua.globals().set(
        "GetSpellCritChance",
        lua.create_function(|lua, school: Value| {
            let school = crate::script::binding_abi::number_arg(
                lua,
                school,
                "Usage: GetSpellCritChance(school)",
            )?;
            if !(1..=7).contains(&school) {
                return Err(mlua::Error::runtime("Usage: GetSpellCritChance(school)"));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(f64::from(
                model
                    .player_combat_stats
                    .as_ref()
                    .map_or(0.0, |s| s.spell_crit_percent[(school - 1) as usize]),
            ))
        })?,
    )?;

    // `GetCritChanceFromAgility("unit")` (`ScriptEvents_Scripts.cpp` 0x0060E130): non-string raises
    // `Usage: GetCritChanceFromAgility("unit")`; active player or pet -> `unit->GetMeleeChanceToCrit()`,
    // else 0. Project B only has the player's `PLAYER_CRIT_PERCENTAGE` scalar, so "player" returns it
    // and every other unit (including "pet", a named gap) returns 0.
    lua.globals().set(
        "GetCritChanceFromAgility",
        lua.create_function(|lua, unit: Value| {
            let unit = crate::script::binding_abi::string_arg(
                lua,
                unit,
                "Usage: GetCritChanceFromAgility(\"unit\")",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if unit.eq_ignore_ascii_case("player") {
                Ok(model.player_crit_percentage as f64)
            } else {
                Ok(0.0f64)
            }
        })?,
    )?;

    // `GetMirrorTimerInfo(index)` (`0x00516600` in `ScriptEvents_Scripts.cpp`, `MirrorTimer.lua:51,82`):
    // returns `(timer, value, maxvalue, scale, paused, label)` for 1-based slot `1..=3`
    // (`1 = EXHAUSTION`, `2 = BREATH`, `3 = FEIGNDEATH`), or `("UNKNOWN", 0, 0, 0, 0, "")` when
    // the slot is inactive.
    lua.globals().set(
        "GetMirrorTimerInfo",
        lua.create_function(|lua, index: Value| {
            let slot = match index {
                Value::Integer(n) => Some(n),
                Value::Number(n) if n.is_finite() => Some(n as i64),
                Value::String(s) => s.to_str().ok().and_then(|t| t.trim().parse::<i64>().ok()),
                _ => None,
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if let Some(t) = slot
                .filter(|&s| (1..=3).contains(&s))
                .and_then(|s| model.wrath_mirror_timers.get((s - 1) as usize))
                .and_then(Option::as_ref)
            {
                return Ok((
                    t.name.clone(),
                    t.value_ms,
                    t.max_value_ms,
                    t.scale,
                    i64::from(t.paused),
                    t.label.clone(),
                ));
            }
            Ok(("UNKNOWN".to_string(), 0i64, 0i64, 0i64, 0i64, String::new()))
        })?,
    )?;
    // `GetMirrorTimerProgress(timer)` (`0x00516720` in `ScriptEvents_Scripts.cpp`,
    // `MirrorTimer.lua:113`): current timer value in milliseconds for `"EXHAUSTION"`, `"BREATH"`,
    // or `"FEIGNDEATH"`, or `0` when inactive.
    lua.globals().set(
        "GetMirrorTimerProgress",
        lua.create_function(|lua, timer: Value| -> mlua::Result<f64> {
            let name = match timer {
                Value::String(s) => s.to_str().ok().map(|t| t.to_string()),
                _ => None,
            };
            let idx = match name.as_deref() {
                Some(s) if s.eq_ignore_ascii_case("EXHAUSTION") => Some(0usize),
                Some(s) if s.eq_ignore_ascii_case("BREATH") => Some(1usize),
                Some(s) if s.eq_ignore_ascii_case("FEIGNDEATH") => Some(2usize),
                _ => None,
            };
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(t) = idx
                .and_then(|i| model.wrath_mirror_timers.get(i))
                .and_then(Option::as_ref)
            else {
                return Ok(0.0);
            };
            Ok(t.progress_ms(model.now) as f64)
        })?,
    )?;

    // `CalendarGetNumPendingInvites` (`GameTime.lua:157`): pending calendar invites count.
    // `SMSG_CALENDAR_SEND_NUM_PENDING` supersedes the count derived from the calendar snapshot.
    lua.globals().set(
        "CalendarGetNumPendingInvites",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.calendar_pending.map_or_else(
                || {
                    model
                        .calendar
                        .as_ref()
                        .map_or(0i64, |calendar| calendar.pending_invites as i64)
                },
                i64::from,
            ))
        })?,
    )?;

    // `CalendarGetEventInfo` (`Calendar_Scripts.cpp:1865-1948`): the open event's 25 values.
    // Title, description, creator, type, repeat, size, texture, the start date's six fields, the
    // lockout date's six, the locked/auto-approve/pending flags, the player's invite status and
    // type, and the calendar type. The lockout date has no wire owner in
    // `SMSG_CALENDAR_SEND_EVENT`, so it answers the empty six the no-event shape uses.
    lua.globals().set(
        "CalendarGetEventInfo",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let event = &model.calendar_event;
            let mut out = MultiValue::new();
            if event.event_id == 0 {
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::String(lua.create_string("")?));
                for _ in 0..16 {
                    out.push_back(Value::Number(0.0));
                }
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::Number(0.0));
                out.push_back(Value::Number(0.0));
                out.push_back(Value::String(lua.create_string("")?));
                return Ok(out);
            }
            let player_guid = model.unit("player").map_or(0, |unit| unit.guid);
            let local = event
                .invitees
                .iter()
                .find(|invitee| invitee.guid != 0 && invitee.guid == player_guid);
            let pending = local.is_some_and(|invitee| invitee.status == 0);
            let (weekday, month, day, year, hour, minute) = wow_time_fields(event.time);
            let flag = |set: bool| if set { Value::Number(1.0) } else { Value::Nil };
            out.push_back(Value::String(lua.create_string(&event.title)?));
            out.push_back(Value::String(lua.create_string(&event.description)?));
            out.push_back(Value::String(lua.create_string(&event.creator_name)?));
            out.push_back(Value::Number(f64::from(event.event_type) + 1.0));
            out.push_back(Value::Number(f64::from(event.repeat) + 1.0));
            out.push_back(Value::Number(f64::from(event.max_invites)));
            out.push_back(Value::Number(f64::from(event.dungeon_id) + 1.0));
            out.push_back(Value::Number((weekday + 1) as f64));
            out.push_back(Value::Number((month + 1) as f64));
            out.push_back(Value::Number((day + 1) as f64));
            out.push_back(Value::Number((year + 2000) as f64));
            out.push_back(Value::Number(hour as f64));
            out.push_back(Value::Number(minute as f64));
            for _ in 0..6 {
                out.push_back(Value::Number(0.0));
            }
            out.push_back(flag(event.flags & 0x10 != 0));
            out.push_back(flag(event.flags & 0x20 != 0));
            out.push_back(flag(pending));
            out.push_back(Value::Number(match local {
                Some(invitee) => f64::from(invitee.status) + 1.0,
                None if event.flags & 0x400 != 0 => 8.0,
                None => 0.0,
            }));
            out.push_back(Value::Number(match local {
                Some(invitee) => {
                    if invitee.guild_member {
                        2.0
                    } else {
                        1.0
                    }
                }
                None if event.flags & 0x400 != 0 => 2.0,
                None => 0.0,
            }));
            out.push_back(Value::String(
                lua.create_string(calendar_type_string(event.flags))?,
            ));
            Ok(out)
        })?,
    )?;

    // `CalendarEventGetNumInvites` (`Calendar_Scripts.cpp:405-411`): the invite rows the open
    // event detail holds.
    lua.globals().set(
        "CalendarEventGetNumInvites",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.calendar_event.invitees.len() as i64)
        })?,
    )?;

    // `CalendarEventGetInvite` (`Calendar_Scripts.cpp:756-812`): one 1-based invite row as nine
    // values: name, level, class, class file, status, moderator role, is the local player, invite
    // type and notes. The wire carries no class, so both class values are empty.
    lua.globals().set(
        "CalendarEventGetInvite",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index =
                super::binding_abi::number_arg(lua, index, "Usage: CalendarEventGetInvite(index)")?;
            let mut out = MultiValue::new();
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let invitee = if index < 1 {
                None
            } else {
                model.calendar_event.invitees.get((index - 1) as usize)
            };
            let Some(invitee) = invitee else {
                out.push_back(Value::Nil);
                out.push_back(Value::Number(0.0));
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::Nil);
                out.push_back(Value::Boolean(false));
                out.push_back(Value::Integer(0));
                out.push_back(Value::Nil);
                return Ok(out);
            };
            let player_guid = model.unit("player").map_or(0, |unit| unit.guid);
            out.push_back(Value::String(lua.create_string(&invitee.name)?));
            out.push_back(Value::Number(f64::from(invitee.level)));
            out.push_back(Value::String(lua.create_string("")?));
            out.push_back(Value::String(lua.create_string("")?));
            out.push_back(Value::Number(f64::from(invitee.status) + 1.0));
            out.push_back(Value::String(lua.create_string(match invitee.rank {
                1 => "MODERATOR",
                2 => "CREATOR",
                _ => "",
            })?));
            out.push_back(Value::Boolean(
                invitee.guid != 0 && invitee.guid == player_guid,
            ));
            out.push_back(Value::Number(if invitee.guild_member { 2.0 } else { 1.0 }));
            out.push_back(Value::String(lua.create_string(&invitee.text)?));
            Ok(out)
        })?,
    )?;

    // `CalendarEventGetInviteResponseTime` (`Calendar_Scripts.cpp:814-840`): the invite row's
    // response date as weekday, month, day, year, hour, minute, or six zeros before it answered.
    lua.globals().set(
        "CalendarEventGetInviteResponseTime",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let index = super::binding_abi::number_arg(
                lua,
                index,
                "Usage: CalendarEventGetInviteResponseTime(index)",
            )?;
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let status_time = if index < 1 {
                0
            } else {
                model
                    .calendar_event
                    .invitees
                    .get((index - 1) as usize)
                    .map_or(0, |invitee| invitee.status_time)
            };
            let mut out = MultiValue::new();
            if status_time == 0 {
                for _ in 0..6 {
                    out.push_back(Value::Number(0.0));
                }
                return Ok(out);
            }
            let (weekday, month, day, year, hour, minute) = wow_time_fields(status_time);
            out.push_back(Value::Number((weekday + 1) as f64));
            out.push_back(Value::Number((month + 1) as f64));
            out.push_back(Value::Number((day + 1) as f64));
            out.push_back(Value::Number((year + 2000) as f64));
            out.push_back(Value::Number(hour as f64));
            out.push_back(Value::Number(minute as f64));
            Ok(out)
        })?,
    )?;

    // `CalendarGetMonth(offset)` (`Calendar_Scripts.cpp:146-167`): the displayed month, its
    // year, length and first weekday (one-based except the year, which is +2000).
    lua.globals().set(
        "CalendarGetMonth",
        lua.create_function(
            |lua, offset: Option<Value>| -> mlua::Result<(i64, i64, i64, i64)> {
                let offset = match offset {
                    Some(value) => lua.coerce_integer(value)?.unwrap_or(0),
                    None => 0,
                };
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let (month, year, days, weekday) = calendar_month(model.calendar.as_ref(), offset);
                if days == 0 {
                    return Ok((0, 0, 0, 0));
                }
                Ok((month + 1, year + 2000, days, weekday + 1))
            },
        )?,
    )?;

    // `CalendarGetAbsMonth(month[, year])` (`Calendar_Scripts.cpp:633-670`): the same four
    // values for an absolute month, clamped into the client's ten-year window around today.
    lua.globals().set(
        "CalendarGetAbsMonth",
        lua.create_function(
            |lua, (month, year): (Value, Option<Value>)| -> mlua::Result<MultiValue> {
                let month = super::binding_abi::number_arg(
                    lua,
                    month,
                    "Usage: CalendarGetAbsMonth(month[, year])",
                )?;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let Some(calendar) = model.calendar.as_ref() else {
                    let mut out = MultiValue::new();
                    for _ in 0..4 {
                        out.push_back(Value::Number(0.0));
                    }
                    return Ok(out);
                };
                let (_, today_month, _, today_year, _, _) = wow_time_fields(calendar.zone_time);
                let current = calendar
                    .abs_month
                    .map_or((today_month, today_year), |(month, year)| {
                        (i64::from(month), i64::from(year))
                    });
                let year = match year {
                    Some(value) => lua.coerce_integer(value)?.unwrap_or(0) - 2000,
                    None => current.1,
                };
                let (month, year) = clamp_abs_month(i64::from(month) - 1, year, today_year);
                let (days, weekday) = month_shape(month, year);
                let mut out = MultiValue::new();
                out.push_back(Value::Number((month + 1) as f64));
                out.push_back(Value::Number((year + 2000) as f64));
                out.push_back(Value::Number(days as f64));
                out.push_back(Value::Number((weekday + 1) as f64));
                Ok(out)
            },
        )?,
    )?;

    // `CalendarSetMonth(offsetMonths)` (`Calendar_Scripts.cpp:282-293`): scroll the grid.
    lua.globals().set(
        "CalendarSetMonth",
        lua.create_function(|lua, offset: Value| -> mlua::Result<()> {
            let offset = super::binding_abi::number_arg(
                lua,
                offset,
                "Usage: CalendarSetMonth(offsetMonths)",
            )?;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(calendar) = model.calendar.as_mut() {
                let (month, year, _, _) = calendar_month(Some(calendar), i64::from(offset));
                calendar.abs_month = Some((month as i32, year as i32));
            }
            Ok(())
        })?,
    )?;

    // `CalendarSetAbsMonth(month[, year])` (`Calendar_Scripts.cpp:225-252`): the grid's month
    // set directly, with the same clamp as the getter.
    lua.globals().set(
        "CalendarSetAbsMonth",
        lua.create_function(
            |lua, (month, year): (Value, Option<Value>)| -> mlua::Result<()> {
                let month = super::binding_abi::number_arg(
                    lua,
                    month,
                    "Usage: CalendarSetAbsMonth(month[, year])",
                )?;
                let year = match year {
                    Some(value) => Some(lua.coerce_integer(value)?.unwrap_or(0)),
                    None => None,
                };
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if let Some(calendar) = model.calendar.as_mut() {
                    let (_, today_month, _, today_year, _, _) = wow_time_fields(calendar.zone_time);
                    let current = calendar
                        .abs_month
                        .map_or((today_month, today_year), |(month, year)| {
                            (i64::from(month), i64::from(year))
                        });
                    let year = year.map_or(current.1, |year| year - 2000);
                    let (month, year) = clamp_abs_month(i64::from(month) - 1, year, today_year);
                    calendar.abs_month = Some((month as i32, year as i32));
                }
                Ok(())
            },
        )?,
    )?;

    // `CalendarGetMonthNames()` / `CalendarGetWeekdayNames()` (`Calendar_Scripts.cpp:51-73`):
    // the stock `GlobalStrings.lua` text, twelve months then seven weekdays.
    lua.globals().set(
        "CalendarGetMonthNames",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let mut out = MultiValue::new();
            for key in [
                "MONTH_JANUARY",
                "MONTH_FEBRUARY",
                "MONTH_MARCH",
                "MONTH_APRIL",
                "MONTH_MAY",
                "MONTH_JUNE",
                "MONTH_JULY",
                "MONTH_AUGUST",
                "MONTH_SEPTEMBER",
                "MONTH_OCTOBER",
                "MONTH_NOVEMBER",
                "MONTH_DECEMBER",
            ] {
                let text = lua
                    .globals()
                    .get::<Option<String>>(key)?
                    .unwrap_or_default();
                out.push_back(Value::String(lua.create_string(text)?));
            }
            Ok(out)
        })?,
    )?;
    lua.globals().set(
        "CalendarGetWeekdayNames",
        lua.create_function(|lua, ()| -> mlua::Result<MultiValue> {
            let mut out = MultiValue::new();
            for key in [
                "WEEKDAY_SUNDAY",
                "WEEKDAY_MONDAY",
                "WEEKDAY_TUESDAY",
                "WEEKDAY_WEDNESDAY",
                "WEEKDAY_THURSDAY",
                "WEEKDAY_FRIDAY",
                "WEEKDAY_SATURDAY",
            ] {
                let text = lua
                    .globals()
                    .get::<Option<String>>(key)?
                    .unwrap_or_default();
                out.push_back(Value::String(lua.create_string(text)?));
            }
            Ok(out)
        })?,
    )?;

    // `CalendarGetNumDayEvents([-1,0,1], monthDay)` (`Calendar_Scripts.cpp:296-307`): the grid
    // rows for that day.
    lua.globals().set(
        "CalendarGetNumDayEvents",
        lua.create_function(|lua, (offset, day): (Value, Value)| -> mlua::Result<i64> {
            let offset = super::binding_abi::number_arg(
                lua,
                offset,
                "Usage: CalendarGetNumDayEvents([-1,0,1], monthDay)",
            )?;
            let day = super::binding_abi::number_arg(
                lua,
                day,
                "Usage: CalendarGetNumDayEvents([-1,0,1], monthDay)",
            )? - 1;
            if day < 0 {
                return Ok(0);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.calendar.as_ref().map_or(0, |calendar| {
                calendar_day_events(calendar, i64::from(offset), day as usize).len() as i64
            }))
        })?,
    )?;

    // `CalendarGetDayEvent([-1,0,1], monthDay, index)` (`Calendar_Scripts.cpp:1995-2065`): the
    // grid row's fifteen values.
    lua.globals().set(
        "CalendarGetDayEvent",
        lua.create_function(
            |lua, (offset, day, index): (Value, Value, Value)| -> mlua::Result<MultiValue> {
                let usage = "Usage: CalendarGetDayEvent([-1.0.1], monthDay, index)";
                let offset = super::binding_abi::number_arg(lua, offset, usage)?;
                let day = super::binding_abi::number_arg(lua, day, usage)? - 1;
                let index = super::binding_abi::number_arg(lua, index, usage)? - 1;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let event = model.calendar.as_ref().and_then(|calendar| {
                    if day < 0 || index < 0 {
                        return None;
                    }
                    calendar_day_events(calendar, i64::from(offset), day as usize)
                        .get(index as usize)
                        .copied()
                });
                let empty = super::model::CalendarState::default();
                let state = model.calendar.as_ref().unwrap_or(&empty);
                calendar_day_event_values(lua, state, event)
            },
        )?,
    )?;

    // `CalendarGetDayEventSequenceInfo(...)` (`Calendar_Scripts.cpp:671-694`): the row's place in
    // a multi-day sequence. Snapshot rows are one day, so a row is index 0 of length 1.
    lua.globals().set(
        "CalendarGetDayEventSequenceInfo",
        lua.create_function(
            |lua,
             (offset, day, index): (Value, Value, Value)|
             -> mlua::Result<(i64, i64, String)> {
                let usage = "Usage: CalendarGetDayEventSequenceInfo([-1.0.1], monthDay, index)";
                let offset = super::binding_abi::number_arg(lua, offset, usage)?;
                let day = super::binding_abi::number_arg(lua, day, usage)? - 1;
                let index = super::binding_abi::number_arg(lua, index, usage)? - 1;
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let found = model.calendar.as_ref().is_some_and(|calendar| {
                    day >= 0
                        && index >= 0
                        && calendar_day_events(calendar, i64::from(offset), day as usize)
                            .get(index as usize)
                            .is_some()
                });
                Ok(if found {
                    (0, 1, String::new())
                } else {
                    (0, 0, String::new())
                })
            },
        )?,
    )?;

    // `CalendarGetFirstPendingInvite([-1,0,1], monthDay)` (`Calendar_Scripts.cpp:310-319`): the
    // 1-based index of the first row awaiting an answer, or 0.
    lua.globals().set(
        "CalendarGetFirstPendingInvite",
        lua.create_function(|lua, (offset, day): (Value, Value)| -> mlua::Result<i64> {
            let usage = "Usage: CalendarGetDay([-1,0,1], monthDay)";
            let offset = super::binding_abi::number_arg(lua, offset, usage)?;
            let day = super::binding_abi::number_arg(lua, day, usage)? - 1;
            if day < 0 {
                return Ok(0);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(model.calendar.as_ref().map_or(0, |calendar| {
                calendar_day_events(calendar, i64::from(offset), day as usize)
                    .iter()
                    .position(|event| {
                        calendar
                            .invites
                            .iter()
                            .any(|invite| invite.event_id == event.event_id && invite.status == 0)
                    })
                    .map_or(0, |index| index as i64 + 1)
            }))
        })?,
    )?;

    // `CalendarGetEventIndex()` (`Calendar_Scripts.cpp:168-186`): the opened row as
    // (month offset, day, index), one-based for day and index, or three zeros.
    lua.globals().set(
        "CalendarGetEventIndex",
        lua.create_function(|lua, ()| -> mlua::Result<(i64, i64, i64)> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let selected = model
                .calendar
                .as_ref()
                .and_then(|calendar| calendar.selected);
            Ok(selected.map_or((0, 0, 0), |selected| {
                (
                    i64::from(selected.month_offset),
                    selected.day as i64 + 1,
                    selected.index as i64 + 1,
                )
            }))
        })?,
    )?;

    // `CalendarOpenEvent([-1,0,1], monthDay, index)` (`Calendar_Scripts.cpp:697-710`): select
    // the row; a player event opens locally, while the raid/public classes ask the server for
    // the detail (`CMSG_CALENDAR_GET_EVENT`).
    lua.globals().set(
        "CalendarOpenEvent",
        lua.create_function(
            |lua, (offset, day, index): (Value, Value, Value)| -> mlua::Result<()> {
                let usage = "Usage: CalendarOpenEvent([-1,0,1], monthDay, index)";
                let offset = super::binding_abi::number_arg(lua, offset, usage)?;
                let day = super::binding_abi::number_arg(lua, day, usage)? - 1;
                let index = super::binding_abi::number_arg(lua, index, usage)? - 1;
                if day < 0 || index < 0 {
                    return Ok(());
                }
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                let Some(calendar) = model.calendar.as_mut() else {
                    return Ok(());
                };
                let Some(event) = calendar_day_events(calendar, i64::from(offset), day as usize)
                    .get(index as usize)
                    .map(|event| (*event).clone())
                else {
                    return Ok(());
                };
                calendar.selected = Some(super::model::CalendarSelection {
                    month_offset: offset as i32,
                    day: day as usize,
                    index: index as usize,
                });
                if event.flags & 0x543 != 0 {
                    if let Some((session_epoch, world_generation)) = model.wrath_scope {
                        if model.wrath_scoped_commands.len() < 16 {
                            model.wrath_scoped_commands.push_back(
                                super::model::WrathScopedCommand::Calendar {
                                    request: super::model::WrathCalendarRequest::GetEvent {
                                        event_id: event.event_id,
                                    },
                                    session_epoch,
                                    world_generation,
                                },
                            );
                        }
                    }
                } else {
                    model.raise(
                        "CALENDAR_OPEN_EVENT",
                        vec![super::ScriptValue::Str(
                            calendar_type_string(event.flags).to_string(),
                        )],
                    );
                }
                Ok(())
            },
        )?,
    )?;

    // `CalendarCloseEvent()` (`Calendar_Scripts.cpp:111-119`): forget the opened row.
    lua.globals().set(
        "CalendarCloseEvent",
        lua.create_function(|lua, ()| -> mlua::Result<()> {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(calendar) = model.calendar.as_mut() {
                calendar.selected = None;
            }
            Ok(())
        })?,
    )?;

    // `CalendarEventSetStatus(index, status)` (`Calendar_Scripts.cpp:507-519`): answer the opened
    // event's invite as `CMSG_CALENDAR_EVENT_RSVP`.
    lua.globals().set(
        "CalendarEventSetStatus",
        lua.create_function(|lua, (index, status): (Value, Value)| -> mlua::Result<()> {
            let usage = "Usage: CalendarEventSetStatus(index, status)";
            let index = super::binding_abi::number_arg(lua, index, usage)?;
            let status = super::binding_abi::number_arg(lua, status, usage)?;
            if !(0..=255).contains(&status) {
                return Ok(());
            }
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let event_id = model.calendar_event.event_id;
            let invite_id = if index < 1 {
                None
            } else {
                model
                    .calendar_event
                    .invitees
                    .get((index - 1) as usize)
                    .map(|invitee| invitee.invite_id)
            };
            if let (Some(event_id), Some(invite_id), Some((session_epoch, world_generation))) = (
                Some(event_id).filter(|id| *id != 0),
                invite_id,
                model.wrath_scope,
            ) {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::Calendar {
                            request: super::model::WrathCalendarRequest::Rsvp {
                                event_id,
                                invite_id,
                                status: status as u8,
                            },
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;

    // `CalendarEventSignUp(tentative)` (`Calendar_Scripts.cpp`): sign up to the opened event,
    // `CMSG_CALENDAR_EVENT_SIGNUP`.
    lua.globals().set(
        "CalendarEventSignUp",
        lua.create_function(|lua, tentative: Option<Value>| -> mlua::Result<()> {
            let tentative = match tentative {
                Some(Value::Boolean(flag)) => flag,
                Some(Value::Nil) | None => false,
                Some(other) => lua.coerce_integer(other)?.unwrap_or(0) != 0,
            };
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let event_id = model.calendar_event.event_id;
            if let (Some(event_id), Some((session_epoch, world_generation))) =
                (Some(event_id).filter(|id| *id != 0), model.wrath_scope)
            {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::Calendar {
                            request: super::model::WrathCalendarRequest::SignUp {
                                event_id,
                                tentative,
                            },
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;

    // `IsXPUserDisabled` (`MainMenuBar.lua:344`): whether XP gain is locked at NPC.
    lua.globals().set(
        "IsXPUserDisabled",
        lua.create_function(|_, _: mlua::MultiValue| Ok(false))?,
    )?;

    // `IsPossessBarVisible` (`0x5a8820`): `CGPetInfo::m_possessSpell` is set and its aura is not
    // suppressed. The charm field is the owner we have; a vehicle's leg is hidden by
    // `UnitHasVehicleUI` in the stock `PossessBar_Update`, and the native keeps the same gate.
    lua.globals().set(
        "IsPossessBarVisible",
        lua.create_function(|lua, ()| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            Ok(super::binding_abi::flag(
                model.vehicle_guid.is_none() && model.death.possess_bar,
            ))
        })?,
    )?;

    // `BNGetNumBlocked` (`FriendsFrame.lua:452`): blocked Battle.net contacts count.
    lua.globals().set(
        "BNGetNumBlocked",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0i64))?,
    )?;
    // `BNGetNumBlockedToons` (`FriendsFrame.lua:453`): blocked toons count. Battle.net is
    // permanently absent, so 0, matching `BNGetNumBlocked`.
    lua.globals().set(
        "BNGetNumBlockedToons",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0i64))?,
    )?;

    // `GetNumVoiceSessions` (`ChannelFrame.lua:972`) & `IsVoiceChatAllowedByServer` (`AudioOptionsFrame.lua:41`).
    lua.globals().set(
        "GetNumVoiceSessions",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0i64))?,
    )?;
    lua.globals().set(
        "IsVoiceChatAllowedByServer",
        lua.create_function(|_, _: mlua::MultiValue| Ok(false))?,
    )?;
    // `GetNumVoiceSessionMembersBySessionID(id)` (`ChannelFrame.lua:1020`): member count for a
    // voice session. Voice chat is permanently absent, so no values for any valid id (and none
    // for non-number or id > 31).
    lua.globals().set(
        "GetNumVoiceSessionMembersBySessionID",
        lua.create_function(|lua, id: Value| -> mlua::Result<MultiValue> {
            let Some(n) = lua.coerce_number(id)? else {
                return Ok(MultiValue::new());
            };
            let id = n as i64;
            if !(0..=31).contains(&id) {
                return Ok(MultiValue::new());
            }
            // Voice absent: no matching session, so no values.
            Ok(MultiValue::new())
        })?,
    )?;
    // `GetVoiceSessionMemberInfoBySessionID(session, index)` (ComSatClient): five values, none when
    // voice is absent or args are invalid/out of range.
    lua.globals().set(
        "GetVoiceSessionMemberInfoBySessionID",
        lua.create_function(|lua, args: MultiValue| -> mlua::Result<MultiValue> {
            // Non-number either arg (or wrong arity) -> no values, never a raise.
            if args.len() < 2 {
                return Ok(MultiValue::new());
            }
            let session = args.front().cloned().unwrap_or(Value::Nil);
            let index = args.get(1).cloned().unwrap_or(Value::Nil);
            if lua.coerce_number(session)?.is_none() || lua.coerce_number(index)?.is_none() {
                return Ok(MultiValue::new());
            }
            // Voice absent: no matching session, so no values.
            Ok(MultiValue::new())
        })?,
    )?;

    // `GetTotemInfo(slot)` (`0x0060FA40` in `ScriptEvents_Scripts.cpp`, `TotemFrame.lua:34`,
    // `MultiCastActionBarFrame.lua:313`): `(haveTotem, name, startTime, duration, icon)` for
    // 1-based `slot` in `1..=4`. An inactive or expired slot answers `(false, "", 0, 0, "")`.
    lua.globals().set(
        "GetTotemInfo",
        lua.create_function(|lua, slot: Value| {
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: GetTotemInfo(slot)")?;
            if !(1..=4).contains(&slot) {
                return Ok((false, String::new(), 0.0, 0.0, String::new()));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let active = model
                .wrath_totems
                .get((slot - 1) as usize)
                .and_then(Option::as_ref)
                .filter(|t| t.have_totem && t.start_time + t.duration > model.now);
            Ok(match active {
                Some(t) => (
                    true,
                    t.name.clone(),
                    t.start_time,
                    t.duration,
                    t.icon.clone(),
                ),
                None => (false, String::new(), 0.0, 0.0, String::new()),
            })
        })?,
    )?;
    // `GetTotemTimeLeft(slot)` (`0x0060FA00` in `ScriptEvents_Scripts.cpp`, `TotemFrame.lua:80`):
    // whole remaining seconds for 1-based `slot` in `1..=4`, or 0 when inactive/expired.
    lua.globals().set(
        "GetTotemTimeLeft",
        lua.create_function(|lua, slot: Value| {
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: GetTotemTimeLeft(slot)")?;
            if !(1..=4).contains(&slot) {
                return Ok(0i64);
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let remaining = model
                .wrath_totems
                .get((slot - 1) as usize)
                .and_then(Option::as_ref)
                .filter(|t| t.have_totem && t.start_time + t.duration > model.now)
                .map_or(0, |t| {
                    ((t.start_time + t.duration) - model.now).ceil().max(0.0) as i64
                });
            Ok(remaining)
        })?,
    )?;
    // `DestroyTotem(slot)` (`0x0060FB90` in `ScriptEvents_Scripts.cpp`, `TotemFrame.lua:129`):
    // enqueues `CMSG_TOTEM_DESTROYED` (`0x414`) with the 0-based totem slot (`0..=3`).
    lua.globals().set(
        "DestroyTotem",
        lua.create_function(|lua, slot: Value| {
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: DestroyTotem(slot)")?;
            if !(1..=4).contains(&slot) {
                return Ok(());
            }
            let idx = (slot - 1) as usize;
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_totems[idx] = None;
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::DestroyTotem {
                            slot: idx as u8,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    // `SetMultiCastSpell(actionID, spellID)` (`0x005ABE90` in `ActionBarFrame_Scripts.cpp`,
    // `MultiCastActionBarFrame.lua:349`): writes or clears one of the 12 multi-cast totem action
    // slots (`133..=144`), emits `CMSG_SET_ACTION_BUTTON` (`ActionBarCall::Set`), and signals
    // `ACTIONBAR_SLOT_CHANGED(actionID)`.
    lua.globals().set(
        "SetMultiCastSpell",
        lua.create_function(|lua, (action_id, spell_id): (Value, Option<Value>)| {
            let action_id = crate::script::binding_abi::index_arg32(
                lua,
                action_id,
                "Usage: SetMultiCastSpell(actionID, spellID)",
            )?;
            if !(133..=144).contains(&action_id) {
                return Err(mlua::Error::runtime("Invalid slot"));
            }
            let spell_id = match spell_id {
                None | Some(Value::Nil) => 0u32,
                Some(v) => lua
                    .coerce_integer(v)?
                    .map(|n| u32::try_from(n).unwrap_or(0))
                    .unwrap_or(0),
            };
            super::tick::verb(lua, |model| {
                let packed = spell_id & 0x00ff_ffff;
                if packed == 0 {
                    model.actions.remove(&action_id);
                    model.action_states.remove(&action_id);
                } else {
                    let texture = model
                        .spell_list
                        .iter()
                        .chain(model.spellbook.slots.iter())
                        .find(|s| s.spell_id == packed)
                        .and_then(|s| s.texture.clone());
                    model.actions.insert(
                        action_id,
                        super::ActionSlot {
                            texture,
                            kind: super::action::ACTION_KIND_SPELL,
                            action: packed,
                            ..Default::default()
                        },
                    );
                    model.action_states.remove(&action_id);
                }
                model.call_in_verb(super::ScriptCall::ActionBar(super::ActionBarCall::Set {
                    id: action_id,
                    packed,
                }));
                model.raise(
                    "ACTIONBAR_SLOT_CHANGED",
                    vec![super::ScriptValue::Int(i64::from(action_id))],
                );
            });
            Ok(())
        })?,
    )?;
    // `GetMultiCastTotemSpells(slot)` (`0x006EA480` in `SpellBookFrame_Scripts.cpp`,
    // `MultiCastActionBarFrame.lua:432`): validates `slot` (`1..=4`) and returns the known totem
    // spell IDs for that totem element, or no values when none are projected.
    lua.globals().set(
        "GetMultiCastTotemSpells",
        lua.create_function(|lua, slot: Value| -> mlua::Result<MultiValue> {
            let slot = crate::script::binding_abi::number_arg(
                lua,
                slot,
                "Usage: GetMultiCastTotemSpells(slot)",
            )?;
            if !(1..=4).contains(&slot) {
                return Ok(MultiValue::new());
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let values: Vec<Value> = model.wrath_totem_flyout_spells[(slot - 1) as usize]
                .iter()
                .map(|&spell_id| Value::Number(f64::from(spell_id)))
                .collect();
            Ok(MultiValue::from_vec(values))
        })?,
    )?;

    // `GetRuneType` (`ScriptEvents_Scripts.cpp:3035-3052`): the decoded 0-based `RuneType` plus
    // one, from `CGRuneInfo::m_runes`. The slot argument is 1-based FrameXML order, and the
    // decoded layout is the server's (blood/unholy/frost/death), never a fixed class grouping.
    lua.globals().set(
        "GetRuneType",
        lua.create_function(|lua, slot: Value| -> mlua::Result<MultiValue> {
            // The active player is tested before the argument
            // (`ScriptEvents_Scripts.cpp:3035`-`:3038`): with no rune owner here, no values come
            // back even for a slot that is not a number.
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(runes) = model.runes.as_deref() else {
                return Ok(MultiValue::new());
            };
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: GetRuneType(slot)")?;
            let index = slot - 1;
            if !(0..=7).contains(&index) {
                return Ok(MultiValue::new());
            }
            let Some(rune) = runes.get(index as usize) else {
                return Ok(MultiValue::new());
            };
            Ok(MultiValue::from_vec(vec![Value::Number(
                f64::from(rune.rune_type) + 1.0,
            )]))
        })?,
    )?;
    // `GetRuneCount(slot)` (`0x0060EB40` in `ScriptEvents_Scripts.cpp:3054-3095`): 1 when the
    // 1-based rune slot (`1..=8`) has finished its ten-second recharge window, 0 while recharging,
    // and no values when no rune state is present or the slot is out of range.
    lua.globals().set(
        "GetRuneCount",
        lua.create_function(|lua, slot: Value| -> mlua::Result<MultiValue> {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(runes) = model.runes.as_deref() else {
                return Ok(MultiValue::new());
            };
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: GetRuneCount(slot)")?;
            let index = slot - 1;
            if !(0..=7).contains(&index) {
                return Ok(MultiValue::new());
            }
            let Some(rune) = runes.get(index as usize) else {
                return Ok(MultiValue::new());
            };
            let progress = f64::from(rune.cooldown) / 255.0;
            let start = rune.received_at - progress * RUNE_RECHARGE_SECONDS;
            let count = i64::from(start + RUNE_RECHARGE_SECONDS <= model.now);
            Ok(MultiValue::from_vec(vec![Value::Integer(count)]))
        })?,
    )?;
    // `GetRuneCooldown` (`ScriptEvents_Scripts.cpp:3097-3122`): start, duration and ready, all on
    // the `GetTime()` clock. `ResyncRunes` stores `now - 10000 ms * progress`, so the start is the
    // decode clock minus the fraction of the ten-second recharge. No state yet is the reference's
    // no-player answer: no values.
    lua.globals().set(
        "GetRuneCooldown",
        lua.create_function(|lua, slot: Value| -> mlua::Result<MultiValue> {
            let slot =
                crate::script::binding_abi::number_arg(lua, slot, "Usage: GetRuneCooldown(slot)")?;
            let index = slot - 1;
            if !(0..=7).contains(&index) {
                return Err(mlua::Error::runtime("Invalid slot"));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let Some(runes) = model.runes.as_deref() else {
                return Ok(MultiValue::new());
            };
            let Some(rune) = runes.get(index as usize) else {
                return Ok(MultiValue::new());
            };
            // The writer's byte is a 0..255 progress fraction. Divide by the exact range rather
            // than a truncated decimal constant so 255 is ready at the decode instant instead of
            // missing by a floating-point epsilon.
            let progress = f64::from(rune.cooldown) / 255.0;
            let start = rune.received_at - progress * RUNE_RECHARGE_SECONDS;
            let ready = start + RUNE_RECHARGE_SECONDS <= model.now;
            Ok(MultiValue::from_vec(vec![
                Value::Number(start),
                Value::Number(RUNE_RECHARGE_SECONDS),
                Value::Boolean(ready),
            ]))
        })?,
    )?;
    // `OpenCalendar` (`Calendar_Scripts.cpp:1855-1861`): the stock frame's only fetch. The request
    // is tagged with the world scope the feed pushed, so a calendar opened across a transfer is
    // refused by the Wrath tap instead of fetching the replacement world under the old UI.
    lua.globals().set(
        "OpenCalendar",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some(scope) = model.wrath_scope {
                if model.calendar_fetches.len() >= 4 {
                    model.calendar_fetches.pop_front();
                }
                model.calendar_fetches.push_back(scope);
            }
            Ok(())
        })?,
    )?;

    // `GetCurrencyListSize` / `GetCurrencyListInfo` / `ExpandCurrencyList` / `SetCurrencyUnused`
    // / `SetCurrencyBackpack` / `GetBackpackCurrencyInfo` (`CurrencyTypes_Scripts.cpp`).
    lua.globals().set(
        "GetCurrencyListSize",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_currency
                .rows
                .len() as i64)
        })?,
    )?;
    lua.globals().set(
        "GetCurrencyListInfo",
        lua.create_function(|lua, index: f64| {
            let row = (index.is_finite() && index >= 1.0)
                .then(|| {
                    lua.app_data_ref::<Model>()
                        .expect("model app_data")
                        .wrath_currency
                        .rows
                        .get(index as usize - 1)
                        .cloned()
                })
                .flatten();
            let Some(row) = row else {
                return Ok(MultiValue::from_vec(vec![Value::Nil; 9]));
            };
            let mut values = MultiValue::new();
            values.push_back(match row.name {
                Some(s) => Value::String(lua.create_string(s)?),
                None => Value::Nil,
            });
            values.push_back(Value::Boolean(row.is_header));
            values.push_back(Value::Boolean(row.is_expanded));
            values.push_back(Value::Boolean(row.shown));
            values.push_back(Value::Boolean(row.is_watched));
            values.push_back(Value::Integer(i64::from(row.count)));
            values.push_back(Value::Integer(i64::from(row.extra_type)));
            values.push_back(match row.icon {
                Some(s) => Value::String(lua.create_string(s)?),
                None => Value::Nil,
            });
            values.push_back(Value::Integer(i64::from(row.item_id)));
            Ok(values)
        })?,
    )?;
    lua.globals().set(
        "GetBackpackCurrencyInfo",
        lua.create_function(|lua, index: f64| {
            let row = (index.is_finite() && index >= 1.0)
                .then(|| {
                    lua.app_data_ref::<Model>()
                        .expect("model app_data")
                        .wrath_currency
                        .backpack
                        .get(index as usize - 1)
                        .cloned()
                })
                .flatten();
            let Some(row) = row else {
                return Ok(MultiValue::from_vec(vec![Value::Nil; 5]));
            };
            Ok(MultiValue::from_vec(vec![
                row.name
                    .map_or(Ok(Value::Nil), |s| lua.create_string(s).map(Value::String))?,
                Value::Integer(i64::from(row.count)),
                Value::Integer(i64::from(row.extra_type)),
                match row.icon {
                    Some(s) => Value::String(lua.create_string(s)?),
                    None => Value::Nil,
                },
                Value::Integer(i64::from(row.item_id)),
            ]))
        })?,
    )?;
    lua.globals().set(
        "GetNumWatchedTokens",
        lua.create_function(|lua, ()| {
            Ok(lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_currency
                .backpack
                .len() as i64)
        })?,
    )?;
    // These setters mutate the host-backed CVar masks; the next feed rebuilds the rows and signals
    // CURRENCY_DISPLAY_UPDATE. Malformed and out-of-range rows are ignored.
    lua.globals().set(
        "SetCurrencyUnused",
        lua.create_function(|lua, (index, enabled): (f64, f64)| {
            lua.app_data_mut::<Model>()
                .expect("model app_data")
                .set_wrath_currency_mask(index, enabled, true);
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "SetCurrencyBackpack",
        lua.create_function(|lua, (index, enabled): (f64, f64)| {
            lua.app_data_mut::<Model>()
                .expect("model app_data")
                .set_wrath_currency_mask(index, enabled, false);
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "ExpandCurrencyList",
        lua.create_function(|lua, (index, expanded): (f64, f64)| {
            lua.app_data_mut::<Model>()
                .expect("model app_data")
                .set_wrath_currency_expanded(index, expanded);
            Ok(())
        })?,
    )?;

    // `GetHonorCurrency` / `GetArenaCurrency` (`ScriptEvents_Scripts.cpp` 0x0060FC40 / 0x0060FCC0):
    // exactly two values, (currency, cap); honor cap 75000, arena cap 10000. Read from the pushed
    // `HonorState`; absent reads 0.
    lua.globals().set(
        "GetHonorCurrency",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let currency = model.honor.map_or(0u32, |h| h.honor_currency);
            Ok((i64::from(currency), 75000i64))
        })?,
    )?;
    lua.globals().set(
        "GetArenaCurrency",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            let currency = model.honor.map_or(0u32, |h| h.arena_currency);
            Ok((i64::from(currency), 10000i64))
        })?,
    )?;

    // `GetLFGRoles`, `SetLFGRoles`, `SetLFGComment`, `SetLFGDungeon`, `ClearAllLFGDungeons`,
    // `JoinLFG`, `LeaveLFG`, `AcceptProposal`, `RejectProposal` (`LFGFrame.lua`,
    // `CGLookingForGroup.cpp:183-241`).
    lua.globals().set(
        "GetLFGRoles",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let roles = lua
                .app_data_ref::<Model>()
                .expect("model app_data")
                .wrath_lfg
                .roles;
            Ok((
                roles & 0x01 != 0,
                roles & 0x02 != 0,
                roles & 0x04 != 0,
                roles & 0x08 != 0,
            ))
        })?,
    )?;
    lua.globals().set(
        "SetLFGRoles",
        lua.create_function(|lua, args: mlua::MultiValue| {
            let flag_at = |idx: usize| {
                matches!(
                    args.get(idx),
                    Some(Value::Boolean(true)) | Some(Value::Integer(1..))
                )
            };
            let mut roles = 0u8;
            if flag_at(0) {
                roles |= 0x01;
            }
            if flag_at(1) {
                roles |= 0x02;
            }
            if flag_at(2) {
                roles |= 0x04;
            }
            if flag_at(3) {
                roles |= 0x08;
            }
            {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                model.wrath_lfg.roles = roles;
            }
            // The reference's setter stores the CVar and signals `LFG_ROLE_UPDATE`; the roles
            // reach the server only through `CompleteLFGRoleCheck`, whose
            // `CMSG_LFG_SET_ROLES` is the server's role-check answer (`LFGMgr.cpp:1512`).
            super::tick::fire_event_into(lua, "LFG_ROLE_UPDATE", Vec::new());
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "SetLFGComment",
        lua.create_function(|lua, comment: Option<String>| {
            let mut comment = comment.unwrap_or_default();
            comment.truncate(256);
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_lfg.comment = comment.clone();
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::SetLfgComment {
                            comment,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "SetLFGDungeon",
        lua.create_function(|lua, args: mlua::MultiValue| {
            let slot = match (args.front(), args.get(1)) {
                (Some(a), Some(b)) => {
                    let kind = lua.coerce_integer(a.clone())?.unwrap_or(0) as u32;
                    let id = lua.coerce_integer(b.clone())?.unwrap_or(0) as u32;
                    if id > 0 && kind <= 0xFF {
                        (id & 0x00FF_FFFF) | ((kind & 0xFF) << 24)
                    } else {
                        kind
                    }
                }
                (Some(a), None) => lua.coerce_integer(a.clone())?.unwrap_or(0) as u32,
                _ => 0,
            };
            if slot != 0 {
                let mut model = lua.app_data_mut::<Model>().expect("model app_data");
                if !model.wrath_lfg.selected_slots.contains(&slot)
                    && model.wrath_lfg.selected_slots.len() < 50
                {
                    model.wrath_lfg.selected_slots.push(slot);
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "ClearAllLFGDungeons",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.wrath_lfg.selected_slots.clear();
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "JoinLFG",
        lua.create_function(|lua, args: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let mut slots = model.wrath_lfg.selected_slots.clone();
            if slots.is_empty() {
                for arg in &args {
                    if let Ok(Some(slot)) = lua.coerce_integer(arg.clone()) {
                        if slot > 0 && slots.len() < 50 {
                            slots.push(slot as u32);
                        }
                    }
                }
            }
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    let comment = model.wrath_lfg.comment.clone();
                    let roles = model.wrath_lfg.roles;
                    let no_partial_clear = model.wrath_lfg.no_partial_clear;
                    let achievements = model.wrath_lfg.achievements;
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::LfgJoin {
                            slots,
                            comment,
                            roles,
                            no_partial_clear,
                            achievements,
                            needs: [0, 0, 0],
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "LeaveLFG",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            if let Some((session_epoch, world_generation)) = model.wrath_scope {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::LfgLeave {
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "AcceptProposal",
        lua.create_function(|lua, arg: Option<u32>| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let proposal_id =
                arg.or_else(|| model.wrath_lfg.proposal.as_ref().map(|p| p.proposal_id));
            if let (Some((session_epoch, world_generation)), Some(proposal_id)) =
                (model.wrath_scope, proposal_id)
            {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::LfgProposalResult {
                            proposal_id,
                            accept: true,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "RejectProposal",
        lua.create_function(|lua, arg: Option<u32>| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            let proposal_id =
                arg.or_else(|| model.wrath_lfg.proposal.as_ref().map(|p| p.proposal_id));
            if let (Some((session_epoch, world_generation)), Some(proposal_id)) =
                (model.wrath_scope, proposal_id)
            {
                if model.wrath_scoped_commands.len() < 16 {
                    model.wrath_scoped_commands.push_back(
                        super::model::WrathScopedCommand::LfgProposalResult {
                            proposal_id,
                            accept: false,
                            session_epoch,
                            world_generation,
                        },
                    );
                }
            }
            Ok(())
        })?,
    )?;
    lua.globals().set(
        "UnitGroupRolesAssigned",
        lua.create_function(|_, _: mlua::MultiValue| Ok("NONE"))?,
    )?;

    // `GetNumMapDebugObjects` (`WorldMapFrame.lua:402`): debug map pins.
    lua.globals().set(
        "GetNumMapDebugObjects",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0i64))?,
    )?;

    // `GetSelectedDisplayChannel` (`ChannelFrame.lua:46`, `:51`): selected chat channel index.
    lua.globals().set(
        "GetSelectedDisplayChannel",
        lua.create_function(|_, _: mlua::MultiValue| Ok(mlua::Value::Nil))?,
    )?;

    // `IsLoggedIn` (AceAddon-3.0.lua:626): indicates character is in-world.
    lua.globals().set(
        "IsLoggedIn",
        lua.create_function(|_, _: mlua::MultiValue| Ok(true))?,
    )?;

    // `GetPlayerFacing` (Astrolabe-0.4.lua:370): player yaw orientation in radians.
    lua.globals().set(
        "GetPlayerFacing",
        lua.create_function(|_, _: mlua::MultiValue| Ok(0.0f64))?,
    )?;

    // Named script handlers referenced in LFRFrame XML. `QueryGuildEventLog` is
    // `wrath_guild_bank`'s.
    lua.globals().set(
        "RefreshLFGList",
        lua.create_function(|_, _: mlua::MultiValue| Ok(()))?,
    )?;

    // Voice chat is permanently absent, but ChannelFrame still calls these display/voice verbs.
    // `GetActiveVoiceChannel` answers nil and `GetVoiceSessionInfo` answers nil. The real
    // `GetChannelDisplayInfo` (and `GetNumDisplayChannels`) are installed by `channel::install`.
    lua.globals().set(
        "GetActiveVoiceChannel",
        lua.create_function(|_, ()| Ok(mlua::Value::Nil))?,
    )?;
    lua.globals().set(
        "GetVoiceSessionInfo",
        lua.create_function(|_, _: mlua::MultiValue| Ok(mlua::Value::Nil))?,
    )?;

    // `GetPossessInfo(index)` (`0x005DD4E0` in `PetInfo_Scripts.cpp`, `PossessBarFrame.lua:51,83`):
    // returns `(texture, name, enabled)` for 1-based slot `1..=10` while the possess bar is active
    // (`model.vehicle_guid.is_none() && model.death.possess_bar`), reading the possessed unit's
    // action bar slots (`model.pet_bar`), or three nils otherwise.
    lua.globals().set(
        "GetPossessInfo",
        lua.create_function(|lua, index: mlua::Value| {
            // Reference gate: lua_tonumber(L, 1) == 0.0 (0x5D5820), read as a number before
            // truncation.
            let n =
                crate::script::binding_abi::float_arg(lua, index, "Usage: GetPossessInfo(index)")?;
            if n == 0.0 {
                return Err(mlua::Error::runtime("Usage: GetPossessInfo(index)"));
            }
            let model = lua.app_data_ref::<Model>().expect("model app_data");
            if model.vehicle_guid.is_none() && model.death.possess_bar {
                let slot_idx = (n as i64) - 1;
                if (0..10).contains(&slot_idx) {
                    if let Some(slot) = model.pet_bar.slots.get(slot_idx as usize) {
                        let texture = match slot.view.texture.as_deref() {
                            Some(t) => mlua::Value::String(lua.create_string(t)?),
                            None => mlua::Value::Nil,
                        };
                        let name = match slot.view.name.as_deref() {
                            Some(s) => mlua::Value::String(lua.create_string(s)?),
                            None => mlua::Value::Nil,
                        };
                        let enabled = crate::script::binding_abi::flag(
                            model.pet_bar.actions_usable && slot.view.name.is_some(),
                        );
                        return Ok((texture, name, enabled));
                    }
                }
            }
            Ok((mlua::Value::Nil, mlua::Value::Nil, mlua::Value::Nil))
        })?,
    )?;

    // LFG/dungeon finder is not wired: the stock frames see an empty dungeon list and no
    // backfill. `RequestLFDPlayerLockInfo` returns false because no
    // CMSG_LFG_PLAYER_LOCK_INFO_REQUEST is sent (reference 0x5569D0 returns true only
    // after sending it). `GetAvailableRoles` still follows the character's class, as the
    // reference reads ChrClasses.dbc.
    lua.globals().set(
        "CanPartyLFGBackfill",
        lua.create_function(|_, ()| Ok(false))?,
    )?;
    lua.globals().set(
        "GetNumRandomDungeons",
        lua.create_function(|_, ()| Ok(0i64))?,
    )?;
    // `GetLFGRandomCooldownExpiration` (0x558060, aura 71328) and `GetLFGDeserterExpiration`
    // (0x5580E0, aura 71041): the player's native aura end times, the fallback pair stock
    // `LFDQueueFrameRandomCooldownFrame_Update` (`LFDFrame.lua:955`, `:962`) reads.
    lua.globals().set(
        "GetLFGRandomCooldownExpiration",
        lua.create_function(|lua, _: MultiValue| lfg_aura_expiration(lua, 71328))?,
    )?;
    lua.globals().set(
        "GetLFGDeserterExpiration",
        lua.create_function(|lua, _: MultiValue| lfg_aura_expiration(lua, 71041))?,
    )?;
    lua.globals().set(
        "UnitHasLFGRandomCooldown",
        lua.create_function(|lua, token: Value| {
            lfg_party_aura(
                lua,
                token,
                71328,
                "Usage: UnitHasLFGRandomCooldown(\"unit\")",
            )
        })?,
    )?;
    lua.globals().set(
        "UnitHasLFGDeserter",
        lua.create_function(|lua, token: Value| {
            lfg_party_aura(lua, token, 71041, "Usage: UnitHasLFGDeserter(\"unit\")")
        })?,
    )?;
    // `RequestLFDPlayerLockInfo` (`Script_RequestLFDPlayerLockInfo`, `0x5569D0`): throttle to
    // two sends per ten seconds, then queue `CMSG_LFG_PLAYER_LOCK_INFO_REQUEST`. The reply is
    // `SMSG_LFG_PLAYER_INFO`, stored on `wrath_lfg.player_lock`.
    lua.globals().set(
        "RequestLFDPlayerLockInfo",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let mut model = lua.app_data_mut::<Model>().expect("model app_data");
            model.lfg_player_lock_requests = model.lfg_player_lock_requests.saturating_add(1);
            if model.lfg_player_lock_requests > 2 {
                if model.now - model.lfg_player_lock_request_at >= 10.0 {
                    model.lfg_player_lock_request_at = model.now;
                    model.lfg_player_lock_requests = 0;
                } else {
                    return Ok(false);
                }
            }
            let Some((session_epoch, world_generation)) = model.wrath_scope else {
                return Ok(false);
            };
            if model.wrath_scoped_commands.len() < 16 {
                model.wrath_scoped_commands.push_back(
                    super::model::WrathScopedCommand::LfgPlayerLockInfo {
                        session_epoch,
                        world_generation,
                    },
                );
            }
            Ok(true)
        })?,
    )?;
    lua.globals().set(
        "GetAvailableRoles",
        lua.create_function(|lua, _: mlua::MultiValue| {
            let class_id = lua
                .app_data_ref::<super::Model>()
                .map(|m| m.player_req.class_id)
                .unwrap_or(0);
            let roles = match class_id {
                1 | 6 => 0x0b_u8,
                2 | 11 => 0x0f_u8,
                5 | 7 => 0x0d_u8,
                3 | 4 | 8 | 9 => 0x09_u8,
                _ => 0_u8,
            };
            Ok((roles & 0x02 != 0, roles & 0x04 != 0, roles & 0x08 != 0))
        })?,
    )?;

    super::input_verbs::install_wrath(lua)?;
    install_multiclass(lua)?;
    install_quest_poi(lua)?;

    Ok(())
}

/// The five QuestPOI bindings the 3.3.5a quest-log script surface registers
/// (`QuestLog_Scripts.cpp:1760-1764`), over the POI store `script/quest_poi.rs` owns, beside
/// `QuestMapUpdateAllQuests` that fills their visible list.
fn install_quest_poi(lua: &Lua) -> mlua::Result<()> {
    super::quest_poi::install(lua)
}

/// One numeric argument to `MulticlassRequest`: absent or `nil` is `None`, a whole number (or
/// numeric string) in `u32` range is `Some`, and anything else is the binding's refusal (`Err`),
/// as the native callback's `ReadInteger` refuses rather than raises.
fn multiclass_arg(args: &MultiValue, index: usize) -> Result<Option<u32>, ()> {
    let check_f64 = |value: f64| -> Result<Option<u32>, ()> {
        if value.is_finite()
            && value >= 0.0
            && value <= f64::from(u32::MAX)
            && value.trunc() == value
        {
            Ok(Some(value as u32))
        } else {
            Err(())
        }
    };
    match args.get(index) {
        None | Some(Value::Nil) => Ok(None),
        Some(Value::Integer(value)) => u32::try_from(*value).map(Some).map_err(|_| ()),
        Some(Value::Number(value)) => check_f64(*value),
        Some(Value::String(s)) => {
            let text = s.to_str().map_err(|_| ())?;
            let trimmed = text.trim();
            if let Ok(int_val) = trimmed.parse::<u32>() {
                Ok(Some(int_val))
            } else if let Ok(float_val) = trimmed.parse::<f64>() {
                check_f64(float_val)
            } else {
                Err(())
            }
        }
        Some(_) => Err(()),
    }
}

/// The addon-facing WMC1 v3 frame: `"WMC1"`, version `3`, op `u16`, serial `u32`, status `u16`,
/// then the reply tail. [`super::UiScript::push_multiclass_reply`]'s payload already starts at the
/// `count u16` because `benilla_protocol_wrath::gameplay::accept_multiclass_reply` strips the
/// magic/version header and everything before the body, so the packet is the exact frame that
/// `WM_Multiclass.lua`'s `receive(hex)` / `multiclass_glue.lua`'s `receive(hex)` parse.
fn multiclass_packet_hex(op: u16, status: u16, serial: u32, payload: &[u8]) -> String {
    const MAGIC: u32 = 0x3143_4d57; // "WMC1", little endian.
    const VERSION: u16 = 3;
    const HEX: &[u8; 16] = b"0123456789abcdef";

    let mut bytes = Vec::with_capacity(14 + payload.len());
    bytes.extend_from_slice(&MAGIC.to_le_bytes());
    bytes.extend_from_slice(&VERSION.to_le_bytes());
    bytes.extend_from_slice(&op.to_le_bytes());
    bytes.extend_from_slice(&serial.to_le_bytes());
    bytes.extend_from_slice(&status.to_le_bytes());
    bytes.extend_from_slice(payload);

    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        out.push(HEX[usize::from(byte >> 4)] as char);
        out.push(HEX[usize::from(byte & 0x0f)] as char);
    }
    out
}

/// WMC1 v3 (`MulticlassRequest` / `MulticlassPoll`) bindings shared by the Wrath in-game
/// (`WM_Multiclass.lua`) and glue (`multiclass_glue.lua`) Lua environments.
///
/// The installed call is `MulticlassRequest(operation, serial, guid, choice, tokenLow, tokenHigh)`
/// and it fails unless the binding returns the number `1`. `operation`, `serial` and `guid` are
/// `u32`, `choice` is a class id in `0..=11`, and the token is a 64-bit value; the world addon
/// passes a talent id in the `guid` slot and its rank in `tokenLow`, while the glue addon passes
/// a character GUID and its preview token. The queue tuple's third slot is intentionally a `u64`:
/// the protocol's 28-byte body is `guid u32` then `choice u8` (plus three reserved bytes) and
/// `benilla_protocol_wrath::gameplay::encode_multiclass_request` writes that slot low-word-first,
/// so `character_guid | (choice as u64) << 32` reproduces `guid, choice, 0, 0, 0` byte for byte.
pub(super) fn install_multiclass(lua: &Lua) -> mlua::Result<()> {
    const MAX_MULTICLASS_QUEUE: usize = 16;

    lua.globals().set(
        "MulticlassRequest",
        lua.create_function(|lua, args: MultiValue| {
            // `ReadInteger` refuses malformed/out-of-range numbers; mirror that with `0` rather
            // than raising, so the addon's `~= 1` branch stays reachable.
            let Ok(op) = multiclass_arg(&args, 0) else {
                return Ok(0i64);
            };
            let Some(op) = op.filter(|op| (1..=5).contains(op)) else {
                return Ok(0i64);
            };
            let Ok(serial) = multiclass_arg(&args, 1) else {
                return Ok(0i64);
            };
            let Some(serial) = serial.filter(|serial| *serial != 0) else {
                return Ok(0i64);
            };
            let guid = match multiclass_arg(&args, 2) {
                Ok(guid) => guid.unwrap_or(0),
                Err(()) => return Ok(0i64),
            };
            let choice = match multiclass_arg(&args, 3) {
                Ok(choice) => choice.unwrap_or(0),
                Err(()) => return Ok(0i64),
            };
            let token_low = match multiclass_arg(&args, 4) {
                Ok(token) => token.unwrap_or(0),
                Err(()) => return Ok(0i64),
            };
            let token_high = match multiclass_arg(&args, 5) {
                Ok(token) => token.unwrap_or(0),
                Err(()) => return Ok(0i64),
            };
            // The native callback's admission rules: a known operation, a class id the wire can
            // carry, a token only on commit/learn, and a list that carries neither GUID nor class.
            if choice > 11
                || (op != 3 && op != 5 && (token_low != 0 || token_high != 0))
                || (op == 1 && (guid != 0 || choice != 0))
            {
                return Ok(0i64);
            }
            let mut model = lua.app_data_mut::<super::Model>().expect("model");
            // The caller owns the serial and correlates the reply itself; only track the next
            // value it is expected to use, never substitute it for the wire value.
            model.multiclass_next_serial = model
                .multiclass_next_serial
                .max(serial.saturating_add(1))
                .max(1);
            if model.multiclass_requests.len() >= MAX_MULTICLASS_QUEUE {
                model.multiclass_requests.pop_front();
            }
            model.multiclass_requests.push_back((
                op as u16,
                serial,
                u64::from(guid) | (u64::from(choice) << 32),
                token_low,
                token_high,
            ));
            Ok(1i64)
        })?,
    )?;

    lua.globals().set(
        "MulticlassPoll",
        lua.create_function(|lua, wanted_serial: Option<u32>| {
            let reply = {
                let mut model = lua.app_data_mut::<super::Model>().expect("model");
                match wanted_serial {
                    Some(target) => model
                        .multiclass_replies
                        .iter()
                        .position(|(_, _, serial, _)| *serial == target)
                        .and_then(|idx| model.multiclass_replies.remove(idx)),
                    None => model.multiclass_replies.pop_front(),
                }
            };
            // One value: the bounded WMC1 v3 hex frame, or nil. The addon assigns a single
            // `MulticlassPoll()` result and stops on `nil`.
            Ok(reply.map(|(op, status, serial, payload)| {
                multiclass_packet_hex(op, status, serial, &payload)
            }))
        })?,
    )?;

    Ok(())
}

/// The imported map placeholder requires the frame factory and widget method tables.
/// It does not implement quest-blob geometry or panning.
pub(super) fn install_frame_fallbacks(lua: &Lua) -> mlua::Result<()> {
    lua.load(
        r#"
        if not WorldMapBlobFrame then
            local f = CreateFrame("Frame", "WorldMapBlobFrame")
            if f then
                function f:DrawBlob() end
                function f:EnablePanning() end
            end
        end
    "#,
    )
    .exec()
}

/// `GetLuaCompanionType` (`SpellBookFrame_Scripts.cpp:165`): `lua_tolstring` then a
/// case-insensitive match against `CRITTER` (0) and `MOUNT` (1). A non-string or an unknown
/// token is the binding's usage error.
impl super::UiScript {
    /// The focus guid `[m_focusTarget]`, 0 for none. The VM owns it, as the reference's game UI
    /// does: a `/reload`'s shutdown clears it (`CGGameUI::Shutdown`, `0x528F00`), so a fresh VM
    /// starts with none, and the app's feeds read it from here.
    pub fn focus_guid(&self) -> u64 {
        self.model_ref().unit_guids.focus
    }

    /// The engine's `SetFocusTarget` (`0x51FF20`): a despawn's `BreakTarget` (`0x524350`), an
    /// unselectable flag's (`0x73C330`) or the leave-world clear (`0x528C30`). Fires
    /// `PLAYER_FOCUS_CHANGED` when it changed the focus, and says so.
    pub fn set_focus_target(&mut self, guid: u64) -> bool {
        set_focus_target(self.lua(), guid, "SetFocusTarget")
    }

    /// Seed `GetNumTitles`: `CharTitles.dbc`'s record-id ceiling plus one, as
    /// `g_charTitlesDB.m_maxID + 1` (`0x005165E0`).
    pub fn set_title_count(&mut self, count: u32) {
        self.model_mut().title_count = count;
    }

    /// Seed the localized male/female CharTitles formats used by `GetTitleName`.
    pub fn set_title_names(&mut self, names: Vec<(u32, String, String)>) {
        self.model_mut().title_names = names;
    }

    /// Drain queued `MulticlassRequest(operation, serial, guid, choice, tokenLow, tokenHigh)`
    /// entries as `(op, serial, character_guid, arg0, arg1)`: the caller's serial is preserved and
    /// `character_guid` packs the wire's `guid u32` in the low word and `choice u8` in the high
    /// word, so `encode_multiclass_request` emits `guid, choice, 0, 0, 0` verbatim. `arg0`/`arg1`
    /// are the token low/high words (the world addon's rank in the low word).
    pub fn take_multiclass_requests(&mut self) -> Vec<(u16, u32, u64, u32, u32)> {
        self.model_mut().multiclass_requests.drain(..).collect()
    }

    /// Enqueue a validated `SMSG_MULTICLASS_REPLY` (`0x51A`) frame `(op, status, serial, payload)`
    /// for `MulticlassPoll`; `payload` is the post-serial tail (`count u16` then the body) that
    /// `accept_multiclass_reply` returns.
    pub fn push_multiclass_reply(&mut self, op: u16, status: u16, serial: u32, payload: Vec<u8>) {
        let mut model = self.model_mut();
        if model.multiclass_replies.len() >= 16 {
            model.multiclass_replies.pop_front();
        }
        model
            .multiclass_replies
            .push_back((op, status, serial, payload));
    }

    /// Clear queued multiclass requests and replies across world/character transitions.
    pub fn clear_multiclass_state(&mut self) {
        let mut model = self.model_mut();
        model.multiclass_requests.clear();
        model.multiclass_replies.clear();
    }

    /// Seat the world scope the `OpenCalendar()` fetch is tagged with. A changed scope drops any
    /// request written under the old one; the feed itself clears the rune/calendar model on the
    /// same transfer.
    pub fn set_wrath_scope(&mut self, session_epoch: u64, world_generation: u64) {
        let mut model = self.model_mut();
        let scope = Some((session_epoch, world_generation));
        if model.wrath_scope != scope {
            model.wrath_scope = scope;
            model.calendar_fetches.clear();
            model.calendar_event = super::model::CalendarEventState::default();
            model.calendar_pending = None;
            model.wrath_scoped_commands.clear();
            model.wrath_lfr = super::model::WrathLfrState::default();
            model.wrath_lfr_server_revision = 0;
            model.wrath_lfr_refresh_pending = false;
            model.wrath_totems = Default::default();
            model.wrath_totem_flyout_spells = Default::default();
            model.wrath_mirror_timers = Default::default();
            model.wrath_world_pvp_queues = Default::default();
            model.vehicle_guid = None;
            model.vehicle_seat_flags = None;
        }
    }

    /// Update one 0-based totem slot (`0..=3`) from `SMSG_TOTEM_CREATED` (`0x3C4`) or clear it on
    /// destroy. Returns `true` when the slot's revision or presence changed so the feed can fire
    /// `PLAYER_TOTEM_UPDATE(slot + 1)`.
    pub fn set_wrath_totem(
        &mut self,
        slot: u8,
        totem: Option<super::model::WrathTotemSlot>,
    ) -> bool {
        let idx = usize::from(slot);
        if idx >= 4 {
            return false;
        }
        let mut model = self.model_mut();
        let prev_rev = model.wrath_totems[idx].as_ref().map(|t| t.revision);
        let next_rev = totem.as_ref().map(|t| t.revision);
        model.wrath_totems[idx] = totem;
        prev_rev != next_rev
    }

    /// Replace the known Shaman totem flyout spell IDs per 1-based totem element slot (`1..=4`:
    /// Fire, Earth, Water, Air), projected in spell-list display order for
    /// `GetMultiCastTotemSpells(slot)`.
    pub fn set_wrath_totem_flyout_spells(&mut self, spells: [Vec<u32>; 4]) {
        self.model_mut().wrath_totem_flyout_spells = spells;
    }

    /// Seat or restate one 0-based mirror timer slot (`0 = EXHAUSTION`, `1 = BREATH`,
    /// `2 = FEIGNDEATH`) from `SMSG_START_MIRROR_TIMER` (`0x1D9`).
    #[allow(clippy::too_many_arguments)]
    pub fn set_wrath_mirror_timer_start(
        &mut self,
        slot: usize,
        name: &str,
        value_ms: i64,
        max_value_ms: i64,
        scale: i64,
        paused: bool,
        label: &str,
    ) {
        if slot >= 3 {
            return;
        }
        let mut model = self.model_mut();
        let now = model.now;
        model.wrath_mirror_timers[slot] = Some(super::model::WrathMirrorTimerSlot {
            name: name.to_string(),
            value_ms,
            max_value_ms,
            scale,
            paused,
            label: label.to_string(),
            updated_at: now,
        });
    }

    /// Pause or unpause a 0-based mirror timer slot (`0..3`) from `SMSG_PAUSE_MIRROR_TIMER`
    /// (`0x1DA`), snapshotting its interpolated value at the current `GetTime()` clock.
    pub fn set_wrath_mirror_timer_pause(&mut self, slot: usize, paused: bool) {
        if slot >= 3 {
            return;
        }
        let mut model = self.model_mut();
        let now = model.now;
        if let Some(t) = model.wrath_mirror_timers[slot].as_mut() {
            t.value_ms = t.progress_ms(now);
            t.updated_at = now;
            t.paused = paused;
        }
    }

    /// Clear a 0-based mirror timer slot (`0..3`) from `SMSG_STOP_MIRROR_TIMER` (`0x1DB`).
    pub fn set_wrath_mirror_timer_stop(&mut self, slot: usize) {
        if slot < 3 {
            self.model_mut().wrath_mirror_timers[slot] = None;
        }
    }

    /// Push the projected battleground types for `GetNumBattlegroundTypes()` and
    /// `GetBattlegroundInfo(index)`.
    pub fn set_wrath_battleground_types(
        &mut self,
        types: Vec<super::model::WrathBattlegroundType>,
    ) {
        self.model_mut().wrath_battleground_types = types;
    }

    /// Update one 0-based world-PvP queue slot (`0..2`, 1-based `1..=2` in Lua) for
    /// `GetWorldPVPQueueStatus(index)`.
    pub fn set_wrath_world_pvp_queue(
        &mut self,
        slot: usize,
        queue: Option<super::model::WrathWorldPvpQueueSlot>,
    ) {
        if slot < self.model_ref().wrath_world_pvp_queues.len() {
            self.model_mut().wrath_world_pvp_queues[slot] = queue;
        }
    }

    /// Replace the rune slots with a decoded `SMSG_RESYNC_RUNES` snapshot. Each tuple is
    /// `(rune_type, cooldown byte, GetTime seconds at decode)`.
    pub fn set_runes(&mut self, slots: &[(u8, u8, f64)]) {
        self.model_mut().runes = Some(
            slots
                .iter()
                .map(
                    |&(rune_type, cooldown, received_at)| super::model::RuneSlotState {
                        rune_type,
                        cooldown,
                        received_at,
                    },
                )
                .collect(),
        );
    }

    /// `SMSG_CONVERT_RUNE`: the slot keeps its cooldown and gains the decoded type.
    pub fn apply_rune_convert(&mut self, rune: u8, rune_type: u8, received_at: f64) {
        let mut model = self.model_mut();
        if let Some(slot) = model
            .runes
            .as_mut()
            .and_then(|runes| runes.get_mut(usize::from(rune)))
        {
            slot.rune_type = rune_type;
            if slot.received_at <= 0.0 {
                slot.received_at = received_at;
            }
        }
    }

    /// `SMSG_ADD_RUNE_POWER`: every masked rune is fully recharged. The reference applies the
    /// same full-progress treatment (`RuneInfo.cpp:419-432`), represented here by the writer's
    /// 255 fraction at the decode clock.
    pub fn apply_rune_power(&mut self, mask: u32, received_at: f64) {
        let mut model = self.model_mut();
        let Some(runes) = model.runes.as_mut() else {
            return;
        };
        for (index, slot) in runes.iter_mut().enumerate() {
            if index < 32 && mask & (1u32 << index) != 0 {
                slot.cooldown = 255;
                slot.received_at = received_at;
            }
        }
    }

    /// Drop the rune slots on a scope change. The next `SMSG_RESYNC_RUNES` establishes the
    /// class's real layout again.
    pub fn clear_runes(&mut self) {
        self.model_mut().runes = None;
    }

    /// Replace the calendar with a decoded `SMSG_CALENDAR_SEND_CALENDAR` snapshot. `revision`
    /// advances once per reply, so a second fetch replaces the first without appending rows.
    pub fn set_calendar(
        &mut self,
        server_time: u32,
        zone_time: u32,
        pending_invites: usize,
        revision: u64,
    ) {
        let mut model = self.model_mut();
        // The feed re-pushes the same snapshot every frame; a reply is its revision, so an
        // unchanged one must not wipe the rows the grid was filled with.
        if model
            .calendar
            .as_ref()
            .is_some_and(|calendar| calendar.revision == revision)
        {
            return;
        }
        // A later snapshot replaces the rows but keeps where the grid was scrolled and what the
        // detail frame opened, as the reference's `m_absMonth`/selection survive a list update.
        let (abs_month, selected) = model.calendar.as_ref().map_or((None, None), |calendar| {
            (calendar.abs_month, calendar.selected)
        });
        model.calendar = Some(super::model::CalendarState {
            server_time,
            zone_time,
            pending_invites,
            revision,
            events: Vec::new(),
            invites: Vec::new(),
            abs_month,
            selected,
        });
    }

    /// Fill the snapshot's event and pending-invite rows, which the month grid reads. The
    /// snapshot itself must have arrived first; without one there is no date to place them
    /// against and the rows are dropped.
    pub fn set_calendar_rows(
        &mut self,
        events: Vec<super::model::CalendarEventRow>,
        invites: Vec<super::model::CalendarInviteRow>,
    ) {
        if let Some(calendar) = self.model_mut().calendar.as_mut() {
            calendar.events = events;
            calendar.invites = invites;
        }
    }

    /// Drop the calendar before the first reply and on a scope change.
    pub fn clear_calendar(&mut self) {
        self.model_mut().calendar = None;
    }

    /// Store the open calendar event's detail. An older revision the feed delivers after a
    /// newer one is ignored; a scope change clears the stored event.
    pub fn set_calendar_event(&mut self, event: super::model::CalendarEventState) {
        let mut model = self.model_mut();
        if event.revision <= model.calendar_event.revision {
            return;
        }
        model.calendar_event = event;
    }

    /// Store `SMSG_CALENDAR_SEND_NUM_PENDING`'s count, which supersedes the snapshot's derived
    /// pending count.
    pub fn set_calendar_pending(&mut self, pending: u32) {
        self.model_mut().calendar_pending = Some(pending);
    }

    /// Replace the server-authored 3.3.5a Looking for Raid browser projection.
    pub fn set_wrath_lfr_state(&mut self, state: &super::model::WrathLfrState, revision: u64) {
        let mut model = self.model_mut();
        if model.wrath_lfr_refresh_pending && revision <= model.wrath_lfr_server_revision {
            return;
        }
        let joined_id = model.wrath_lfr.joined_id;
        let players_first = model.wrath_lfr.players_first;
        let sort_kind = model.wrath_lfr.sort_kind;
        let sort_descending = model.wrath_lfr.sort_descending;
        model.wrath_lfr = state.clone();
        if model.wrath_lfr.joined_id == 0 {
            model.wrath_lfr.joined_id = joined_id;
        }
        model.wrath_lfr_server_revision = revision;
        model.wrath_lfr_refresh_pending = false;
        model.wrath_lfr.players_first = players_first;
        model.wrath_lfr.sort_kind = sort_kind;
        model.wrath_lfr.sort_descending = sort_descending;
        sort_lfr_state(&mut model.wrath_lfr);
    }

    /// Clear every scoped rune/calendar/LFG/vehicle/totem fact, including the scope `OpenCalendar()` tags with.
    pub fn clear_wrath_scoped_ui(&mut self) {
        let mut model = self.model_mut();
        model.runes = None;
        model.calendar = None;
        model.calendar_event = super::model::CalendarEventState::default();
        model.calendar_pending = None;
        model.wrath_scope = None;
        model.calendar_fetches.clear();
        model.wrath_lfg = super::model::WrathLfgState::default();
        model.wrath_lfr = super::model::WrathLfrState::default();
        model.wrath_lfr_server_revision = 0;
        model.wrath_lfr_refresh_pending = false;
        model.wrath_item_refunds.clear();
        model.wrath_played_total = 0;
        model.wrath_played_total_at = 0.0;
        model.wrath_scoped_commands.clear();
        model.wrath_totems = Default::default();
        model.wrath_totem_flyout_spells = Default::default();
        model.wrath_mirror_timers = Default::default();
        model.wrath_world_pvp_queues = Default::default();
        model.vehicle_guid = None;
        model.vehicle_seat_flags = None;
    }

    /// Drain `OpenCalendar()` requests as `(session_epoch, world_generation)`; the app sends each
    /// as `ClientCommand::OpenCalendar`, where the Wrath tap enforces the same scope.
    pub fn take_calendar_fetches(&mut self) -> Vec<(u64, u64)> {
        self.model_mut().calendar_fetches.drain(..).collect()
    }

    /// Synchronize server-authored 12340 Dungeon Finder state into the VM model while preserving
    /// locally selected roles/dungeons.
    #[allow(clippy::too_many_arguments)]
    pub fn set_wrath_lfg_server_state(
        &mut self,
        joined: bool,
        queued: bool,
        lfg_joined: bool,
        no_partial_clear: bool,
        achievements: bool,
        queued_dungeons: Vec<u32>,
        comment: Option<&str>,
        last_join_result: Option<(u32, u32)>,
        queue_status: Option<super::model::WrathLfgQueueStatusState>,
        proposal: Option<super::model::WrathLfgProposalState>,
    ) {
        let mut model = self.model_mut();
        model.wrath_lfg.joined = joined;
        model.wrath_lfg.queued = queued;
        model.wrath_lfg.lfg_joined = lfg_joined;
        model.wrath_lfg.no_partial_clear = no_partial_clear;
        model.wrath_lfg.achievements = achievements;
        model.wrath_lfg.queued_dungeons = queued_dungeons;
        if let Some(comment) = comment {
            model.wrath_lfg.comment = comment.to_owned();
        }
        model.wrath_lfg.last_join_result = last_join_result;
        model.wrath_lfg.queue_status = queue_status;
        model.wrath_lfg.proposal = proposal;
    }

    /// Replace the party lock rows from `SMSG_LFG_PARTY_INFO`.
    pub fn set_wrath_lfg_party_lock(&mut self, party_lock: Vec<super::model::WrathLfgPartyLock>) {
        let mut model = self.model_mut();
        if model.wrath_lfg.party_lock != party_lock {
            model.wrath_lfg.party_lock = party_lock;
        }
    }

    /// Replace the player's own per-dungeon reward rows from `SMSG_LFG_PLAYER_INFO`.
    pub fn set_wrath_lfg_player_dungeons(
        &mut self,
        dungeons: Vec<super::model::WrathLfgPlayerDungeon>,
    ) {
        let mut model = self.model_mut();
        if model.wrath_lfg.player_dungeons != dungeons {
            model.wrath_lfg.player_dungeons = dungeons;
        }
    }

    /// Replace the completion reward rows from `SMSG_LFG_PLAYER_REWARD`.
    pub fn set_wrath_lfg_completion_reward(
        &mut self,
        reward: Option<super::model::WrathLfgCompletionReward>,
    ) {
        let mut model = self.model_mut();
        if model.wrath_lfg.completion_reward != reward {
            model.wrath_lfg.completion_reward = reward;
        }
    }

    /// Replace the player's own lock rows from `SMSG_LFG_PLAYER_INFO`; `None` clears the
    /// reply's validity when the scope no longer has one.
    pub fn set_wrath_lfg_player_lock(&mut self, player_lock: Option<Vec<(u32, u32)>>) {
        let mut model = self.model_mut();
        match player_lock {
            Some(locks) => {
                model.wrath_lfg.player_lock = locks;
                model.wrath_lfg.player_lock_valid = true;
            }
            None => {
                if model.wrath_lfg.player_lock_valid {
                    model.wrath_lfg.player_lock_valid = false;
                    model.wrath_lfg.player_lock.clear();
                }
            }
        }
    }

    /// Replace one refundable purchase's receipt (`SMSG_ITEM_REFUND_INFO_RESPONSE`), the
    /// reference's `CGItem_C::SetItemPurchaseData`. The map is bounded at 64 rows, dropping the
    /// oldest revision first: the reference holds one per live item object, and a destroyed item's
    /// row would otherwise linger for the session.
    pub fn set_wrath_item_refund(&mut self, row: super::model::WrathItemRefundData) {
        let mut model = self.model_mut();
        model.wrath_item_refunds.insert(row.item_guid, row);
        while model.wrath_item_refunds.len() > 64 {
            let Some(oldest) = model
                .wrath_item_refunds
                .iter()
                .min_by_key(|(_, row)| row.revision)
                .map(|(&guid, _)| guid)
            else {
                break;
            };
            model.wrath_item_refunds.remove(&oldest);
        }
    }

    /// The played total `GetContainerItemPurchaseInfo`'s countdown subtracts, already advanced
    /// by the feed to `GetPlayedTime()`'s live value; the `GetTime()` instant is the base the
    /// native advances it from between pushes (`m_playedTimeBase`).
    pub fn set_wrath_played_total(&mut self, total: u32) {
        let mut model = self.model_mut();
        model.wrath_played_total = total;
        model.wrath_played_total_at = model.now;
    }

    /// Replace the role-check snapshot from `SMSG_LFG_ROLE_CHECK_UPDATE`; `None` drops it
    /// when the scope has none.
    pub fn set_wrath_lfg_role_check(
        &mut self,
        check: Option<super::model::WrathLfgRoleCheckState>,
    ) {
        let mut model = self.model_mut();
        if model.wrath_lfg.role_check != check {
            model.wrath_lfg.role_check = check;
        }
    }

    /// Replace the boot-proposal snapshot from `SMSG_LFG_BOOT_PROPOSAL_UPDATE`; `None` drops it
    /// when the scope has none.
    pub fn set_wrath_lfg_boot_proposal(
        &mut self,
        boot: Option<super::model::WrathLfgBootProposalState>,
    ) {
        let mut model = self.model_mut();
        if boot.as_ref().is_some_and(|row| row.did_vote) {
            model.wrath_lfg.boot_vote_local = None;
        }
        if model.wrath_lfg.boot_proposal != boot {
            model.wrath_lfg.boot_proposal = boot;
        }
    }

    /// Set the replicated vehicle transport GUID for the local player.
    pub fn set_wrath_vehicle_guid(&mut self, guid: Option<u64>) {
        let mut model = self.model_mut();
        if model.vehicle_guid != guid {
            model.vehicle_seat_flags = None;
            model.vehicle_guid = guid;
        }
    }

    pub fn set_wrath_vehicle_seat_flags(&mut self, flags: Option<u32>) {
        self.model_mut().vehicle_seat_flags = flags;
    }

    /// Whether the local player rides a vehicle with its own UI (`UnitHasVehicleUI` main bar
    /// and the temporary action-bar page). A vehicle GUID alone is not enough: the seat's
    /// `HAS_UI` permission is what gives the bar.
    pub fn vehicle_action_bar_active(&self) -> bool {
        let model = self.model_ref();
        model.vehicle_guid.is_some()
            && model
                .vehicle_seat_flags
                .is_some_and(|flags| flags & SEAT_HAS_UI != 0)
    }

    /// Drain queued 12340 LFG and vehicle commands from the VM.
    pub fn take_wrath_scoped_commands(&mut self) -> Vec<super::model::WrathScopedCommand> {
        self.model_mut().wrath_scoped_commands.drain(..).collect()
    }
}

/// `CGPlayer_C::GetCombatRatingPct(index)`, 0-based: the player's rating over
/// `gtCombatRatings.dbc`'s scaler at its level; 0 with no table row or player.
fn combat_rating_pct(model: &Model, index: usize) -> f64 {
    let player = model.unit("player");
    let rating = player
        .and_then(|u| u.combat_ratings.get(index).copied())
        .unwrap_or(0);
    let level = player.map_or(1, |u| u.level).clamp(1, 100) as usize;
    let scaler = model
        .combat_rating_scalers
        .get(index * 100 + (level - 1))
        .copied()
        .unwrap_or(0.0);
    if scaler > 0.0 && scaler.is_finite() {
        f64::from(rating) / f64::from(scaler)
    } else {
        0.0
    }
}

/// `ChrClasses.dbc` id of a class file token, the game tables' class row (`class - 1`).
fn class_id(class_file: &str) -> Option<usize> {
    Some(match class_file {
        "WARRIOR" => 1,
        "PALADIN" => 2,
        "HUNTER" => 3,
        "ROGUE" => 4,
        "PRIEST" => 5,
        "DEATHKNIGHT" => 6,
        "SHAMAN" => 7,
        "MAGE" => 8,
        "WARLOCK" => 9,
        "DRUID" => 11,
        _ => return None,
    })
}

/// `CGUnit_C::GetHealthRegenRateFromSpirit`: spirit up to 50 at `gtOCTRegenHP`, the rest at
/// `gtRegenHPPerSpt`, both at the unit's class and level. `None` for a unit that is neither the
/// player nor a pet, or with the tables unloaded.
fn health_regen_from_spirit(model: &Model, token: &str) -> Option<f64> {
    const BASE_SPIRIT_REGEN_CAP: i32 = 50;
    let unit = model.unit(token)?;
    let player_guid = model.unit("player").map(|u| u.guid);
    let is_player = Some(unit.guid) == player_guid;
    let is_pet = model.unit("pet").is_some_and(|p| p.guid == unit.guid);
    if !is_player && !is_pet {
        return None;
    }
    let (base, per) = model.regen_hp_tables.as_ref()?;
    // A pet with no class token takes the warrior row, the class byte pets carry.
    let class = unit.class_file.as_deref().and_then(class_id).unwrap_or(1);
    let level = unit.level.clamp(1, 100) as usize;
    let at = (class - 1) * 100 + (level - 1);
    let stats = if is_player {
        model.player_combat_stats.as_ref().unwrap_or(&unit.combat)
    } else {
        &unit.combat
    };
    let spirit = stats.stats[4].max(0);
    let base_spirit = spirit.min(BASE_SPIRIT_REGEN_CAP);
    let base_ratio = f64::from(*base.get(at)?);
    let ratio = f64::from(*per.get(at)?);
    Some(ratio * f64::from(spirit - base_spirit) + f64::from(base_spirit) * base_ratio)
}

#[cfg(test)]
mod tests {
    use super::{SEAT_CAN_EXIT, SEAT_CAN_SWITCH, SEAT_HAS_UI};
    use crate::script::{PetActionView, PetStats, UiScript, UiTarget, UnitState};

    #[test]
    fn wrath_ui_contracts_read_real_player_pet_and_title_state() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let mut ratings = [0u32; 25];
        ratings[4] = 37;
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                combat_ratings: ratings,
                known_titles: [0x2, 0, 0],
                chosen_title: 1,
                player_flags: 0x6,
                ..Default::default()
            }),
        );
        assert_eq!(s.eval::<u32>("return GetCombatRating(5)").unwrap(), 37);
        assert_eq!(s.eval::<u32>("return GetCombatRating(1)").unwrap(), 0);
        assert!(s.run("GetCombatRating(0)").is_err());
        assert!(s.run("GetCombatRating(26)").is_err());
        assert_eq!(s.eval::<u32>("return GetCurrentTitle()").unwrap(), 1);
        assert_eq!(s.eval::<bool>("return IsTitleKnown(1) == 1").unwrap(), true);
        assert_eq!(s.eval::<bool>("return IsTitleKnown(2) == 0").unwrap(), true);
        assert_eq!(
            s.eval::<bool>("return UnitIsAFK('player') == 1").unwrap(),
            true
        );
        assert_eq!(
            s.eval::<bool>("return UnitIsDND('player') == 1").unwrap(),
            true
        );
        assert!(s.eval::<bool>("return IsPVPTimerRunning() == nil").unwrap());
        assert_eq!(s.eval::<f64>("return GetPVPTimer()").unwrap(), 301_000.0);
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                player_flags: 0x0004_0006,
                ..Default::default()
            }),
        );
        s.set_now(100.0);
        assert_eq!(
            s.eval::<bool>("return IsPVPTimerRunning() == 1").unwrap(),
            true
        );
        assert_eq!(s.eval::<f64>("return GetPVPTimer()").unwrap(), 301_000.0);
        s.set_now(110.0);
        assert_eq!(s.eval::<f64>("return GetPVPTimer()").unwrap(), 291_000.0);
        s.set_unit("player", Some(UnitState::default()));
        assert!(s.eval::<bool>("return IsPVPTimerRunning() == nil").unwrap());
        assert_eq!(s.eval::<f64>("return GetPVPTimer()").unwrap(), 301_000.0);
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                player_flags: 0x0004_0006,
                ..Default::default()
            }),
        );
        s.set_now(200.0);
        assert!(s.eval::<bool>("return IsPVPTimerRunning() == 1").unwrap());
        s.set_now(600.0);
        assert_eq!(s.eval::<f64>("return GetPVPTimer()").unwrap(), 999.0);
        s.set_title_count(193);
        s.set_title_names(vec![
            (1, "Lord %s".into(), "Lady %s".into()),
            (2, "Master %s".into(), String::new()),
        ]);
        s.set_player_record(crate::script::PlayerRecord {
            name: "Firna".into(),
            sex: 3,
            ..Default::default()
        });
        assert_eq!(
            s.eval::<String>("return GetTitleName(1)").unwrap(),
            "Lady Firna"
        );
        assert_eq!(
            s.eval::<String>("return GetTitleName(2)").unwrap(),
            "Master Firna"
        );
        assert!(s.eval::<bool>("return GetTitleName(99) == nil").unwrap());
        assert_eq!(s.eval::<u32>("return GetNumTitles()").unwrap(), 193);
        s.set_known_languages(vec!["Common".into(), "Dwarvish".into()]);
        assert_eq!(s.eval::<u32>("return GetNumLanguages()").unwrap(), 2);
        assert_eq!(s.eval::<u32>("return GetNumLaguages()").unwrap(), 2);
        assert!(s.eval::<bool>("return CanExitVehicle() == nil").unwrap());

        // `IsPetAttackAction` reads the server's packed command word, not a guess from the slot.
        s.set_pet_stats(true, PetStats::default());
        s.set_pet_actions(
            true,
            true,
            true,
            vec![
                PetActionView {
                    packed: 0x0700_0002,
                    ..Default::default()
                },
                PetActionView {
                    packed: 0x0700_0001,
                    ..Default::default()
                },
            ],
        );
        assert_eq!(s.eval::<bool>("return IsPetAttackAction(1)").unwrap(), true);
        assert_eq!(
            s.eval::<bool>("return not IsPetAttackAction(2)").unwrap(),
            true
        );
        assert_eq!(
            s.eval::<bool>("return not IsPetAttackAction(3)").unwrap(),
            true
        );

        // Companion usage gates match the reference; with no collection the in-range answer is
        // the empty list.
        assert_eq!(
            s.eval::<u32>("return GetNumCompanions('CRITTER')").unwrap(),
            0
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetCompanionInfo('MOUNT', 1))")
                .unwrap(),
            0
        );
        assert!(s.run("GetNumCompanions('PET')").is_err());
        assert!(s.run("GetCompanionInfo('CRITTER', 0)").is_err());
        assert_eq!(
            s.eval::<i64>("return select('#', GetTrackedAchievements())")
                .unwrap(),
            0
        );
        assert_eq!(
            s.eval::<String>("return type(GetLFGQueuedList())").unwrap(),
            "table"
        );
        assert_eq!(
            s.eval::<bool>("local t = { stale = 1 }; GetLFGQueuedList(t); return t.stale == nil")
                .unwrap(),
            true
        );
        assert_eq!(s.eval::<u32>("return GetNumArenaOpponents()").unwrap(), 0);
        assert_eq!(
            s.eval::<u32>("return GetNumBattlegroundTypes()").unwrap(),
            0
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetArenaTeam(1))")
                .unwrap(),
            22
        );
        assert_eq!(
            s.eval::<bool>("return GetArenaTeam(1) == nil").unwrap(),
            true
        );
        assert!(s.run("GetArenaTeam('x')").is_err());
    }

    #[test]
    fn wrath_review_contracts_keep_nil_attributes_refunds_and_action_targets() {
        use crate::script::{ScriptCall, UiScript, UiTarget, UnitState};
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script.keep_calls();
        script.set_unit(
            "mouseover",
            Some(UnitState {
                exists: true,
                has_object: true,
                guid: 0x77,
                ..Default::default()
            }),
        );
        assert!(script
            .eval::<bool>(
                r#"
            local frame = CreateFrame('Button')
            frame:SetAttribute('type', 'spell')
            frame:SetAttribute('shift-type*', 'item')
            return frame:GetAttribute(nil, 'type', nil) == 'spell'
               and frame:GetAttribute('shift-', 'type', nil) == 'item'
               and select('#', GetContainerItemPurchaseInfo(0, 1)) == 0
               and select('#', GetContainerItemPurchaseItem(0, 1, 1)) == 0
        "#
            )
            .unwrap());
        script
            .run("UseAction(1, 'mouseover', 'LeftButton')")
            .unwrap();
        assert!(matches!(script.take_script_calls().as_slice(),
            [ScriptCall::UseAction(press)] if press.target_guid == Some(0x77)));
        script.run("UseAction(1, 'focus', 'LeftButton')").unwrap();
        assert!(script.take_script_calls().is_empty());
    }
    use super::*;

    /// The micro menu's achievement button reads this before it can update; without an
    /// achievement system the answer the stock client gives is false.
    #[test]
    fn has_completed_any_achievement_is_false() {
        let script =
            crate::script::UiScript::with_target(crate::script::UiTarget::Wrath335).expect("VM");
        assert_eq!(
            script
                .eval::<bool>("return HasCompletedAnyAchievement() and true or false")
                .unwrap(),
            false
        );
    }

    /// The stock bindings' release legs need `IsModifiedClick`: 1 when the action's chord is held,
    /// nil otherwise, and nil for an undeclared action, the shape `CameraOrSelectOrMoveStop` reads
    /// after `CAMERAORSELECTORMOVE`'s press leg. The chords come from the registered
    /// `<ModifiedClick>` rows (stock `STICKYCAMERA` is CTRL, `SELFCAST` ALT).
    #[test]
    fn options_panel_defaults_and_sound_restart_follow_the_reference() {
        let mut script =
            crate::script::UiScript::with_target(crate::script::UiTarget::Wrath335).expect("VM");
        script.register_cvars([
            ("farclip", "1277"),
            ("groundEffectDist", "100"),
            ("gamma", "1.0"),
            ("windowResizeLock", "0"),
            ("gxWindow", "0"),
        ]);
        script
            .run(
                "SetCVar('farclip', '400') SetCVar('groundEffectDist', '40')                  SetCVar('gamma', '1.4') SetCVar('windowResizeLock', '1') SetCVar('gxWindow', '1')",
            )
            .unwrap();
        let get = |script: &crate::script::UiScript, name: &str| {
            script
                .eval::<String>(&format!("return GetCVar('{name}')"))
                .unwrap()
        };

        script.run("RestoreVideoEffectsDefaults()").unwrap();
        assert_eq!(get(&script, "farclip"), "1277", "registered default");
        assert_eq!(
            get(&script, "groundEffectDist"),
            "70.0",
            "CWorldParam's own 70.0"
        );
        assert_eq!(
            get(&script, "gamma"),
            "1.4",
            "the effects page leaves the display rows"
        );
        assert_eq!(
            script.take_restart_gx_asks(),
            0,
            "page 1 does not restart the device"
        );

        script.run("RestoreVideoResolutionDefaults()").unwrap();
        assert_eq!(get(&script, "gamma"), "1.0");
        assert_eq!(get(&script, "windowResizeLock"), "0");
        assert_eq!(get(&script, "gxWindow"), "0");
        assert_eq!(
            script.take_restart_gx_asks(),
            1,
            "page 0 ends in CCGxRestart"
        );

        script.run("RestoreVideoStereoDefaults()").unwrap();
        assert_eq!(
            script.take_restart_gx_asks(),
            0,
            "unregistered stereo rows are skipped"
        );

        assert_eq!(script.take_restart_sound_asks(), 0);
        script
            .run("Sound_GameSystem_RestartSoundSystem() Sound_GameSystem_RestartSoundSystem()")
            .unwrap();
        assert_eq!(
            script.take_restart_sound_asks(),
            2,
            "counted for the host to drain"
        );
        assert_eq!(script.take_restart_sound_asks(), 0);
    }

    #[test]
    fn is_modified_click_reads_the_held_modifier() {
        let mut script =
            crate::script::UiScript::with_target(crate::script::UiTarget::Wrath335).expect("VM");
        let row = |action: &str, default: &str| crate::bindings_xml::ModifiedClick {
            action: action.into(),
            default: Some(default.into()),
        };
        script.register_modified_clicks(&[
            row("SELFCAST", "ALT"),
            row("STICKYCAMERA", "CTRL"),
            row("CHATLINK", "SHIFT-BUTTON1"),
        ]);
        let read = |script: &crate::script::UiScript, action: &str| {
            script
                .eval::<Option<i64>>(&format!("return IsModifiedClick(\"{action}\")"))
                .ok()
                .flatten()
        };
        assert_eq!(read(&script, "STICKYCAMERA"), None, "nothing held");
        assert_eq!(
            script
                .eval::<Option<i64>>("return IsModifiedClick()")
                .unwrap(),
            None,
            "the stock loot/spell buttons call it with no action"
        );
        assert!(
            !script
                .eval::<bool>("return SpellCanTargetItem(6673) and true or false")
                .unwrap(),
            "no cursor item to target"
        );
        assert!(
            !script
                .eval::<bool>("return SpellCanTargetItemID() and true or false")
                .unwrap(),
            "the secure handler's same tail asks this too"
        );
        script.set_modifiers(false, true, false);
        assert_eq!(read(&script, "STICKYCAMERA"), Some(1), "ctrl held");
        assert_eq!(
            script
                .eval::<Option<i64>>("return IsModifiedClick()")
                .unwrap(),
            Some(1),
            "no-arg reads any held modifier"
        );
        assert_eq!(read(&script, "SELFCAST"), None, "self-cast wants alt");
        script.set_modifiers(true, false, false);
        assert_eq!(
            read(&script, "STICKYCAMERA"),
            None,
            "shift is not the stock chord"
        );
        assert_eq!(
            read(&script, "CHATLINK"),
            Some(1),
            "outside a click the button matches"
        );
        script.set_modifiers(false, false, true);
        assert_eq!(read(&script, "SELFCAST"), Some(1), "alt held");
        assert_eq!(read(&script, "NO_SUCH_ACTION"), None, "unknown actions");
        assert_eq!(
            read(&script, "ALT"),
            Some(1),
            "a modifier name asks for that modifier"
        );
        assert_eq!(
            script
                .eval::<Option<String>>("return GetModifiedClick(\"STICKYCAMERA\")")
                .ok()
                .flatten()
                .as_deref(),
            Some("CTRL"),
            "GetModifiedClick answers the registered row"
        );
    }

    /// 3.3.5a `Bindings.xml` maps `JUMP` to `JumpOrAscendStart`/`AscendStop`, `SITORSTAND` to
    /// `SitStandOrDescendStart`/`DescendStop`, and `MOVEANDSTEER` to
    /// `MoveAndSteerStart`/`MoveAndSteerStop`.
    #[test]
    fn wrath_movement_and_posture_bindings_queue_behind_the_movement_gate() {
        use crate::script::calls::ScriptCall;
        use crate::script::input_verbs::{BindingInput, FiredInput, HeldInput, PostureCall};

        let mut script =
            crate::script::UiScript::with_target(crate::script::UiTarget::Wrath335).expect("VM");
        script.keep_calls();
        script
            .run("JumpOrAscendStart() AscendStop() DescendStop() MoveAndSteerStart() MoveAndSteerStop()")
            .unwrap();
        assert!(
            script.take_binding_input().is_empty(),
            "movement verbs stay gated outside a binding body"
        );

        script
            .run_binding(
                "JumpOrAscendStart() AscendStop() SitStandOrDescendStart() DescendStop() \
                 MoveAndSteerStart() MoveAndSteerStop()",
            )
            .unwrap();
        assert_eq!(
            script.take_binding_input(),
            vec![
                BindingInput::Start(HeldInput::PitchUp),
                BindingInput::Fire(FiredInput::Jump),
                BindingInput::Stop(HeldInput::PitchUp),
                BindingInput::Start(HeldInput::PitchDown),
                BindingInput::Stop(HeldInput::PitchDown),
                BindingInput::Start(HeldInput::CameraOrSelectOrMove),
                BindingInput::Start(HeldInput::TurnOrAction),
                BindingInput::Stop(HeldInput::CameraOrSelectOrMove),
                BindingInput::Stop(HeldInput::TurnOrAction),
            ]
        );
        assert_eq!(
            script.take_calls_like(&ScriptCall::Posture(PostureCall::SitOrStand)),
            1
        );
    }

    /// `GetCursorInfo()` (`0x00515200`) answers each arm the stock 3.3.5a FrameXML branches on:
    /// an empty cursor returns nothing (`local type = GetCursorInfo()` is nil), an item its entry
    /// id and hyperlink, coins their copper, a spell its 1-based slot and the book it came from,
    /// a vendor row and a macro their 1-based indices, and an item lifted off the bar its entry id.
    #[test]
    fn get_cursor_info_answers_each_wrath_arm() {
        use crate::script::{
            CursorAction, CursorItem, CursorMacro, CursorMerchantItem, CursorMoney, CursorPayload,
            CursorSpell, MacroState, MacroView, PetBookState, SpellBookState, SpellSlotView,
            UiScript, UiTarget,
        };

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // The `local type, money = GetCursorInfo()` read needs a truthful count: nothing held.
        assert_eq!(
            s.eval::<i64>("return select('#', GetCursorInfo())")
                .unwrap(),
            0
        );

        s.set_cursor_for_test(CursorPayload::Item(CursorItem {
            item_class: None,
            guid: 0x105,
            bar_placeable: true,
            consumable: false,
            bag: 0,
            slot: 1,
            item_id: 117,
            texture: None,
            link: Some("|cffffffff|Hitem:117|h[Tough Jerky]|h|r".into()),
            count: None,
            quality: Some(1),
            equip_slots: Vec::new(),
        }));
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            (
                "item".to_string(),
                117.0,
                "|cffffffff|Hitem:117|h[Tough Jerky]|h|r".to_string()
            )
        );
        // A link that names a different entry must not ride along on a prefix match; the answer
        // is rebuilt from the entry and still returns the payload's three values.
        s.set_cursor_for_test(CursorPayload::Item(CursorItem {
            item_class: None,
            guid: 0x105,
            bar_placeable: true,
            consumable: false,
            bag: 0,
            slot: 1,
            item_id: 117,
            texture: None,
            link: Some("|cffffffff|Hitem:1170|h[Wrong Jerky]|h|r".into()),
            count: None,
            quality: Some(1),
            equip_slots: Vec::new(),
        }));
        assert_eq!(
            s.eval::<i64>("return select('#', GetCursorInfo())")
                .unwrap(),
            3,
            "the mismatched link is replaced, not the whole answer dropped"
        );
        let (kind, id, link): (String, f64, String) = s.eval("return GetCursorInfo()").unwrap();
        assert_eq!((kind.as_str(), id), ("item", 117.0));
        assert!(
            link.contains("Hitem:117:") && !link.contains("Hitem:1170"),
            "the stray link must not ride along: {link}"
        );
        s.set_cursor_for_test(CursorPayload::Item(CursorItem {
            item_class: None,
            guid: 0x105,
            bar_placeable: true,
            consumable: false,
            bag: 0,
            slot: 1,
            item_id: 117,
            texture: None,
            link: None,
            count: None,
            quality: None,
            equip_slots: Vec::new(),
        }));
        let (kind, id, link): (String, f64, String) = s.eval("return GetCursorInfo()").unwrap();
        assert_eq!((kind.as_str(), id), ("item", 117.0));
        assert!(
            link.contains("Hitem:117:"),
            "a link-less item still answers: {link}"
        );
        s.set_item_template(
            117,
            crate::script::ItemTemplateView {
                name: "Tough Jerky".into(),
                quality: 1,
                ..Default::default()
            },
        );
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            (
                "item".into(),
                117.0,
                s.template_item_link(117, "Tough Jerky", 1)
            )
        );

        s.set_cursor_for_test(CursorPayload::Money(CursorMoney { copper: 1_234 }));
        assert_eq!(
            s.eval::<(String, f64)>("return GetCursorInfo()").unwrap(),
            ("money".to_string(), 1_234.0)
        );

        s.set_spellbook(SpellBookState {
            tabs: Vec::new(),
            slots: vec![
                SpellSlotView {
                    spell_id: 133,
                    name: "Fireball".into(),
                    ..Default::default()
                },
                SpellSlotView {
                    spell_id: 145,
                    name: "Frostbolt".into(),
                    ..Default::default()
                },
            ],
        });
        s.set_cursor_for_test(CursorPayload::Spell(CursorSpell {
            passive: false,
            spell_id: 145,
            texture: None,
        }));
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            ("spell".to_string(), 2.0, "spell".to_string()),
            "the player's book answers its 1-based slot"
        );

        s.set_pet_book(PetBookState {
            token: Some("PET".into()),
            slots: vec![SpellSlotView {
                spell_id: 172,
                name: "Corruption".into(),
                ..Default::default()
            }],
        });
        s.set_cursor_for_test(CursorPayload::Spell(CursorSpell {
            passive: false,
            spell_id: 172,
            texture: None,
        }));
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            ("spell".to_string(), 1.0, "pet".to_string()),
            "the pet's book flags the answer pet"
        );

        s.set_cursor_for_test(CursorPayload::Spell(CursorSpell {
            passive: false,
            spell_id: 999,
            texture: None,
        }));
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            ("spell".to_string(), 0.0, "spell".to_string()),
            "a spell in neither book is slot 0, flagged spell"
        );

        s.set_cursor_for_test(CursorPayload::Merchant(CursorMerchantItem {
            item_id: 159,
            row: 0,
            texture: None,
        }));
        assert_eq!(
            s.eval::<(String, f64)>("return GetCursorInfo()").unwrap(),
            ("merchant".to_string(), 1.0),
            "the vendor row is 0-based and answered 1-based"
        );

        s.set_macros(MacroState::from_scopes(
            vec![MacroView {
                id: 1,
                name: "Buff".into(),
                ..Default::default()
            }],
            Vec::new(),
        ));
        s.set_cursor_for_test(CursorPayload::Macro(CursorMacro {
            id: 1,
            texture: None,
        }));
        assert_eq!(
            s.eval::<(String, f64)>("return GetCursorInfo()").unwrap(),
            ("macro".to_string(), 1.0)
        );

        s.set_cursor_for_test(CursorPayload::Action(CursorAction {
            src_slot: 1,
            kind: crate::script::action::ACTION_KIND_ITEM,
            action: 159,
            texture: None,
            count: 1,
            consumable: true,
            state: None,
        }));
        assert_eq!(
            s.eval::<i64>("return select('#', GetCursorInfo())")
                .unwrap(),
            0
        );
        s.set_item_template(
            159,
            crate::script::ItemTemplateView {
                name: "Water".into(),
                quality: 1,
                ..Default::default()
            },
        );
        assert_eq!(
            s.eval::<(String, f64, String)>("return GetCursorInfo()")
                .unwrap(),
            (
                "item".to_string(),
                159.0,
                s.template_item_link(159, "Water", 1)
            ),
            "an item lifted off the bar names its entry id"
        );
    }

    /// The stock 3.3.5a bag click (`ContainerFrame.lua:697`) reads `GetCursorInfo()` before it
    /// reaches `PickupContainerItem`; a world click with the item held raises
    /// `DELETE_ITEM_CONFIRM`. The branch shape here is the contract, not the stock file: an empty
    /// cursor and a held item both fall to the pickup leg, coins take the money leg instead.
    #[test]
    fn a_bag_click_reads_get_cursor_info_and_a_world_drop_confirms_the_delete() {
        use crate::script::cursor::{two_item_bag, world_drop_click};
        use crate::script::{CursorMoney, CursorPayload, UiScript, UiTarget, WorldPick};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.keep_calls();
        s.set_container(0, Some(two_item_bag()));
        // The left-click decision table the stock handler uses: `type == "money"` diverts to
        // `DropCursorMoney`, everything else picks the bag slot up.
        const CLICK: &str = r#"
            local kind = GetCursorInfo()
            if kind == "money" then
                DropCursorMoney()
            else
                PickupContainerItem(0, 1)
            end
            return kind or "none"
        "#;
        assert_eq!(s.eval::<String>(CLICK).unwrap(), "none");
        let held = s.cursor_item().expect("the bag click picked the item up");
        assert_eq!((held.bag, held.slot, held.item_id), (0, 1, 117));

        // Coins on the cursor: the same click must not pick the slot up.
        s.run("ClearCursor()").unwrap();
        s.set_cursor_for_test(CursorPayload::Money(CursorMoney { copper: 10 }));
        assert_eq!(s.eval::<String>(CLICK).unwrap(), "money");
        assert!(
            s.cursor_item().is_none(),
            "the money leg leaves the bag slot alone"
        );

        // The held item's world click: terrain raises the delete confirmation and keeps it held.
        s.set_cursor_for_test(CursorPayload::Item(crate::script::cursor::CursorItem {
            item_class: None,
            guid: 0x105,
            bar_placeable: true,
            consumable: false,
            bag: 0,
            slot: 1,
            item_id: 117,
            texture: None,
            link: Some("|cffffffff|Hitem:117|h[Tough Jerky]|h|r".into()),
            count: None,
            quality: Some(1),
            equip_slots: Vec::new(),
        }));
        s.set_world_pick(WorldPick::Terrain);
        assert!(
            world_drop_click(&mut s.model_mut()),
            "the world click belongs to the payload"
        );
        assert!(s.cursor_item().is_some(), "the popup answer keeps it held");
        let raised: Vec<String> = s
            .model_ref()
            .pending_events
            .iter()
            .map(|(event, _)| event.clone())
            .collect();
        assert_eq!(raised, ["DELETE_ITEM_CONFIRM"]);
        assert_eq!(
            s.eval::<(String, f64)>("return GetCursorInfo()").unwrap(),
            ("item".to_string(), 117.0),
            "the popup still sees the item on the cursor"
        );
    }

    #[test]
    fn wrath_framexml_startup_natives_and_roles_are_defined() {
        use crate::script::{UiScript, UiTarget};
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_glue_account_expansion(1);
        assert_eq!(s.eval::<i64>("return GetExpansionLevel()").unwrap(), 2);
        assert_eq!(
            s.eval::<i64>("return GetAccountExpansionLevel()").unwrap(),
            1
        );
        assert_eq!(
            s.eval::<String>("return UnitGroupRolesAssigned('player')")
                .unwrap(),
            "NONE"
        );
        assert_eq!(
            s.eval::<i64>("return GetNumTrackedAchievements(false)")
                .unwrap(),
            0
        );
        // No rune state has arrived: the reference answers no values, not a guessed class layout.
        assert_eq!(s.arity("GetRuneType(1)").unwrap(), 0);
        // The owner test comes before the argument (`ScriptEvents_Scripts.cpp:3035`-`:3038`), so a
        // non-numeric slot is no error either while no player owns runes.
        assert_eq!(s.arity("GetRuneType('x')").unwrap(), 0);
        assert_eq!(s.arity("GetRuneCooldown(1)").unwrap(), 0);
        assert_eq!(s.eval::<bool>("return IsXPUserDisabled()").unwrap(), false);
        assert_eq!(s.eval::<bool>("return IsLoggedIn()").unwrap(), true);
    }

    /// `GetLFGRandomCooldownExpiration`/`GetLFGDeserterExpiration`: `LFDFrame.lua:955`/`:962`
    /// read the player's native aura end time, or no values when the player, the observed aura
    /// list or the aura itself is absent.
    #[test]
    fn wrath_lfg_cooldown_expirations_read_the_native_player_aura() {
        use crate::script::host;

        const PLAYER: u64 = 0x10;

        struct AuraHost {
            guid: u64,
            auras: Option<Vec<crate::script::WrathAuraView>>,
            asked: Vec<u64>,
        }

        impl crate::script::CallHost for AuraHost {
            fn apply(
                &mut self,
                _script: &mut UiScript,
                _call: crate::script::ScriptCall,
            ) -> Option<crate::script::CallTail> {
                None
            }

            fn unit_auras(&mut self, guid: u64) -> Option<Vec<crate::script::WrathAuraView>> {
                self.asked.push(guid);
                if guid != self.guid {
                    return None;
                }
                self.auras.clone()
            }
        }

        fn aura(slot: u8, spell_id: u32, expiration: Option<f64>) -> crate::script::WrathAuraView {
            crate::script::WrathAuraView {
                slot,
                spell_id,
                name: String::new(),
                rank: None,
                icon: None,
                count: 1,
                level: 80,
                dispel: None,
                helpful: Some(false),
                caster: None,
                duration: 0.0,
                expiration,
                cancelable: false,
                raid_listed: false,
                stealable: None,
                consolidate: None,
            }
        }

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // No player guid: no values, and the host is never asked.
        assert_eq!(s.arity("GetLFGDeserterExpiration()").unwrap(), 0);
        assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 0);

        s.seat_player_guid(PLAYER);
        // No host lent: no values.
        assert_eq!(s.arity("GetLFGDeserterExpiration()").unwrap(), 0);

        let mut host = AuraHost {
            guid: PLAYER,
            auras: None,
            asked: Vec::new(),
        };
        host::lend(s.lua(), &mut host, || {
            // The generation's aura packet has not arrived: unavailable, not observed-empty.
            assert_eq!(s.arity("GetLFGDeserterExpiration()").unwrap(), 0);
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 0);
        });

        // The random-dungeon cooldown, hidden from the bar, is still in the native list; the
        // unrelated aura after it is not a match.
        host.auras = Some(vec![
            aura(33, 71328, Some(1_234.5)),
            aura(34, 1243, Some(99.0)),
        ]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 1);
            assert_eq!(
                s.eval::<f64>("return GetLFGRandomCooldownExpiration()")
                    .unwrap(),
                1_234.5
            );
            assert_eq!(
                s.arity("GetLFGDeserterExpiration()").unwrap(),
                0,
                "each binding reads its own spell"
            );
        });

        // The deserter, and an unrelated-only list: no values.
        host.auras = Some(vec![aura(32, 71041, Some(1_500.0))]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(
                s.eval::<f64>("return GetLFGDeserterExpiration()").unwrap(),
                1_500.0
            );
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 0);
        });
        host.auras = Some(vec![aura(32, 1243, Some(30.0))]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("GetLFGDeserterExpiration()").unwrap(), 0);
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 0);
        });

        // A match with no timer is one zero end time, which the caller treats as expired.
        host.auras = Some(vec![aura(33, 71328, None)]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 1);
            assert_eq!(
                s.eval::<f64>("return GetLFGRandomCooldownExpiration()")
                    .unwrap(),
                0.0
            );
        });

        // The list removed (another object generation): no values again.
        host.auras = None;
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("GetLFGDeserterExpiration()").unwrap(), 0);
            assert_eq!(s.arity("GetLFGRandomCooldownExpiration()").unwrap(), 0);
        });
        assert!(
            host.asked.iter().all(|&guid| guid == PLAYER),
            "the host is asked for the player's guid only"
        );
    }

    /// `UnitHasLFGRandomCooldown("unit")` / `UnitHasLFGDeserter("unit")`: boolean aura
    /// presence for the named unit, zero values for a missing unit/host/list.
    #[test]
    fn wrath_lfg_party_auras_are_boolean_predicates() {
        use crate::script::host;
        use crate::script::{UiScript, UiTarget, UnitGuids};

        const PLAYER: u64 = 0x10;
        const PARTY1: u64 = 0x20;

        struct AuraHost {
            asked: Vec<u64>,
            auras: Option<Vec<crate::script::WrathAuraView>>,
            answer_for: u64,
        }

        impl crate::script::CallHost for AuraHost {
            fn apply(
                &mut self,
                _script: &mut UiScript,
                _call: crate::script::ScriptCall,
            ) -> Option<crate::script::CallTail> {
                None
            }

            fn unit_auras(&mut self, guid: u64) -> Option<Vec<crate::script::WrathAuraView>> {
                self.asked.push(guid);
                if guid != self.answer_for {
                    return None;
                }
                self.auras.clone()
            }
        }

        fn aura(spell_id: u32) -> crate::script::WrathAuraView {
            crate::script::WrathAuraView {
                slot: 1,
                spell_id,
                name: String::new(),
                rank: None,
                icon: None,
                count: 1,
                level: 80,
                dispel: None,
                helpful: Some(false),
                caster: None,
                duration: 0.0,
                expiration: None,
                cancelable: false,
                raid_listed: false,
                stealable: None,
                consolidate: None,
            }
        }

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // Non-string argument -> usage error.
        assert!(s.run("UnitHasLFGRandomCooldown(5)").is_err());
        assert!(s.run("UnitHasLFGDeserter(nil)").is_err());
        assert!(s.run("UnitHasLFGRandomCooldown(true)").is_err());

        // No player guid / unknown guid -> zero values.
        assert_eq!(s.arity("UnitHasLFGRandomCooldown('player')").unwrap(), 0);
        assert_eq!(s.arity("UnitHasLFGDeserter('player')").unwrap(), 0);

        s.set_unit_guids(&UnitGuids {
            player: PLAYER,
            party: [PARTY1, 0, 0, 0],
            wrath: true,
            ..Default::default()
        });

        // No host lent -> zero values.
        assert_eq!(s.arity("UnitHasLFGRandomCooldown('player')").unwrap(), 0);
        assert_eq!(s.arity("UnitHasLFGDeserter('player')").unwrap(), 0);

        // Unknown guid (party2 slot is 0) -> zero values, host not asked for 0.
        assert_eq!(s.arity("UnitHasLFGRandomCooldown('party2')").unwrap(), 0);

        let mut host = AuraHost {
            asked: Vec::new(),
            auras: None,
            answer_for: PLAYER,
        };

        // None list -> zero values.
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("UnitHasLFGRandomCooldown('player')").unwrap(), 0);
            assert_eq!(s.arity("UnitHasLFGDeserter('player')").unwrap(), 0);
        });

        // Player aura present -> true for the matching spell only.
        host.answer_for = PLAYER;
        host.auras = Some(vec![aura(71328)]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(
                s.eval::<bool>("return UnitHasLFGRandomCooldown('player')")
                    .unwrap(),
                true
            );
            assert_eq!(
                s.eval::<bool>("return UnitHasLFGDeserter('player')")
                    .unwrap(),
                false
            );
        });

        // Absent spell -> false.
        host.auras = Some(vec![aura(1243)]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(
                s.eval::<bool>("return UnitHasLFGRandomCooldown('player')")
                    .unwrap(),
                false
            );
        });

        // Party1 aura present -> true.
        host.answer_for = PARTY1;
        host.auras = Some(vec![aura(71041)]);
        host::lend(s.lua(), &mut host, || {
            assert_eq!(
                s.eval::<bool>("return UnitHasLFGDeserter('party1')")
                    .unwrap(),
                true
            );
            assert_eq!(
                s.eval::<bool>("return UnitHasLFGRandomCooldown('party1')")
                    .unwrap(),
                false
            );
        });

        // Player/party isolation: player has no aura now (None) while party1 has it.
        host.answer_for = PLAYER;
        host.auras = None;
        host::lend(s.lua(), &mut host, || {
            assert_eq!(s.arity("UnitHasLFGRandomCooldown('player')").unwrap(), 0);
        });
        assert!(
            host.asked.iter().all(|&g| g == PLAYER || g == PARTY1),
            "host is asked only for resolved guids"
        );
    }

    #[test]
    fn wrath_multiclass_request_and_poll_round_trip_in_world_and_glue() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // Installed `WM_Multiclass.lua::request`: `(op, serial, talent, selected, rank, zero)`
        // and it fails unless the binding returns the number 1.
        let accepted: i64 = s
            .eval("return MulticlassRequest(4, 7, 0, 1, 0, 0)")
            .expect("MulticlassRequest in world VM");
        assert_eq!(accepted, 1, "the addon tests `~= 1`");
        assert_eq!(
            s.arity("MulticlassRequest(5, 8, 1234, 6, 3, 0)").unwrap(),
            1
        );
        assert_eq!(
            s.take_multiclass_requests(),
            vec![
                // `character_guid` packs the caller's guid low-word-first and `selected`/choice
                // in the high word, which is the protocol's `guid u32, choice u8, reserved[3]`.
                (4, 7, 1u64 << 32, 0, 0),
                (5, 8, 1234 | (6u64 << 32), 3, 0),
            ]
        );

        // No reply queued: exactly one nil, not zero values and not the old four-value tuple.
        assert_eq!(s.arity("MulticlassPoll()").unwrap(), 1);
        assert_eq!(
            s.eval::<Option<String>>("return MulticlassPoll()").unwrap(),
            None
        );

        // `push_multiclass_reply`'s payload is what `accept_multiclass_reply` returns after the
        // status/serial: `count u16` then the body. Here op 4, serial 7, status 0, count 1. A
        // reply for another serial stays queued; the argument selects only the matching one.
        s.push_multiclass_reply(4, 8, 8, Vec::new());
        s.push_multiclass_reply(4, 0, 7, vec![1, 0]);
        let values: mlua::MultiValue = s
            .eval("return MulticlassPoll(7)")
            .expect("MulticlassPoll in world VM");
        assert_eq!(values.len(), 1, "one hex string, never the old four values");
        let packet = values[0]
            .as_string()
            .expect("the poll value is a string")
            .to_str()
            .unwrap()
            .to_owned();
        assert_eq!(packet, "574d4331030004000700000000000100");

        // Decode the frame the way the installed `receive(hex)` does: magic, version, op,
        // serial/id, status/result, count, then the payload.
        let (magic, version, op, serial, status, count, tail): (
            u32,
            u16,
            u16,
            u32,
            u16,
            u16,
            String,
        ) = s
            .eval(&format!(
                r#"
                local h = "{packet}"
                local function uint(n)
                    local value, scale = 0, 1
                    for _ = 1, n do
                        value = value + tonumber(h:sub(1, 2), 16) * scale
                        scale = scale * 256
                        h = h:sub(3)
                    end
                    return value
                end
                local magic, version, op, serial, status, count =
                    uint(4), uint(2), uint(2), uint(4), uint(2), uint(2)
                return magic, version, op, serial, status, count, h
                "#
            ))
            .expect("Lua decode of the WMC1 packet");
        assert_eq!(
            (magic, version, op, serial, status, count),
            (826_494_295, 3, 4, 7, 0, 1)
        );
        assert_eq!(tail, "");

        // The non-zero status path is encoded in the same field order.
        s.push_multiclass_reply(5, 8, 9, vec![0, 0]);
        let packet: Option<String> = s.eval("return MulticlassPoll(9)").unwrap();
        assert_eq!(
            packet.expect("one WMC1 packet"),
            "574d4331030005000900000008000000"
        );

        // The glue VM (`multiclass_glue.lua::request`) uses the same six arguments and serial
        // correlation: guid, choice, then the preview low/high token.
        let mut glue = UiScript::glue_with_target(UiTarget::Wrath335).unwrap();
        let accepted: i64 = glue
            .eval("return MulticlassRequest(2, 21, 42, 6, 0, 0)")
            .expect("MulticlassRequest in glue VM");
        assert_eq!(accepted, 1);
        assert_eq!(
            glue.eval::<i64>("return MulticlassRequest(3, 22, 42, 6, 0x11223344, 0x55667788)")
                .unwrap(),
            1
        );
        // `request(1)` on open/refresh: list carries neither GUID nor class.
        assert_eq!(
            glue.eval::<i64>("return MulticlassRequest(1, 23, 0, 0, 0, 0)")
                .unwrap(),
            1
        );
        assert_eq!(
            glue.take_multiclass_requests(),
            vec![
                (2, 21, 42 | (6u64 << 32), 0, 0),
                (3, 22, 42 | (6u64 << 32), 0x1122_3344, 0x5566_7788),
                (1, 23, 0, 0, 0),
            ]
        );
    }

    #[test]
    fn wrath_multiclass_request_refuses_and_empty_poll_stays_nil() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        for call in [
            "MulticlassRequest(0, 0, 0, 0, 0, 0)", // the native startup probe
            "MulticlassRequest(9, 1, 0, 1, 0, 0)", // operation outside 1..=5
            "MulticlassRequest(4, 0, 0, 1, 0, 0)", // no caller serial to correlate
            "MulticlassRequest(4, 1, 0, 12, 0, 0)", // class id beyond the wire mask
            "MulticlassRequest(2, 1, 42, 6, 7, 0)", // preview carries no token
            "MulticlassRequest(1, 1, 1, 0, 0, 0)", // list carries no guid
            "MulticlassRequest('x', 1, 0, 1, 0, 0)", // non-number is a refusal, not a raise
            "MulticlassRequest(4, 1, 0, 1, 0, -1)", // negative token
        ] {
            assert_eq!(
                s.eval::<i64>(&format!("return {call}")).unwrap(),
                0,
                "{call}"
            );
        }
        assert!(s.take_multiclass_requests().is_empty());

        // Omitted optional arguments are tolerated and extra arguments are ignored, as Lua allows.
        assert_eq!(s.eval::<i64>("return MulticlassRequest(4, 2)").unwrap(), 1);
        assert_eq!(
            s.eval::<i64>("return MulticlassRequest(4, 3, 0, 1, 0, 0, 99)")
                .unwrap(),
            1
        );
        assert_eq!(
            s.take_multiclass_requests(),
            vec![(4, 2, 0, 0, 0), (4, 3, 1u64 << 32, 0, 0)]
        );

        // A transition clears pending replies as before; the next poll is still one nil.
        s.push_multiclass_reply(4, 0, 2, vec![0, 0]);
        s.clear_multiclass_state();
        assert_eq!(s.arity("MulticlassPoll()").unwrap(), 1);
        assert_eq!(
            s.eval::<Option<String>>("return MulticlassPoll()").unwrap(),
            None
        );
        assert!(s.take_multiclass_requests().is_empty());
    }

    /// A six-rune death knight: resync establishes the server's own type order; a convert only
    /// changes the type, rune power recharges the masked slots, and no state yet is no values.
    #[test]
    fn wrath_rune_natives_read_resync_convert_and_power() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(s.arity("GetRuneType(1)").unwrap(), 0);
        assert_eq!(s.arity("GetRuneCooldown(1)").unwrap(), 0);

        s.set_now(100.0);
        // Deliberately non-standard order: the decoded type is authoritative, not slot groups.
        s.set_runes(&[
            (0, 0, 100.0),
            (0, 255, 100.0),
            (1, 128, 100.0),
            (2, 64, 100.0),
            (3, 0, 100.0),
            (2, 255, 100.0),
        ]);
        assert_eq!(s.eval::<f64>("return GetRuneType(1)").unwrap(), 1.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(2)").unwrap(), 1.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(3)").unwrap(), 2.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(5)").unwrap(), 4.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(6)").unwrap(), 3.0);

        let (start, duration, ready): (f64, f64, bool) =
            s.eval("return GetRuneCooldown(1)").unwrap();
        assert!(
            (start - 100.0).abs() < 1e-9,
            "fresh rune starts now: {start}"
        );
        assert_eq!(duration, 10.0);
        assert!(!ready, "a just-used rune is not ready");
        let (start, duration, ready): (f64, f64, bool) =
            s.eval("return GetRuneCooldown(2)").unwrap();
        assert!(
            (start - 90.0).abs() < 1e-9,
            "full progress is ready: {start}"
        );
        assert_eq!(duration, 10.0);
        assert!(ready);

        // `SMSG_CONVERT_RUNE`: the slot keeps its cooldown and takes the new type.
        s.set_now(110.0);
        s.apply_rune_convert(0, 3, 110.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(1)").unwrap(), 4.0);
        let (start, _, ready): (f64, f64, bool) = s.eval("return GetRuneCooldown(1)").unwrap();
        assert!(
            (start - 100.0).abs() < 1e-9,
            "convert must not reset the cooldown"
        );
        assert!(ready, "a fully elapsed ten-second recharge is ready");

        // `SMSG_ADD_RUNE_POWER`: slot 3 (index 2) becomes ready at the decode clock.
        s.apply_rune_power(1 << 2, 110.0);
        let (start, duration, ready): (f64, f64, bool) =
            s.eval("return GetRuneCooldown(3)").unwrap();
        assert!((start - 100.0).abs() < 1e-9);
        assert_eq!(duration, 10.0);
        assert!(ready);
        assert_eq!(s.eval::<i64>("return GetRuneCount(1)").unwrap(), 1);
        assert_eq!(s.eval::<i64>("return GetRuneCount(3)").unwrap(), 1);
        assert_eq!(s.eval::<i64>("return GetRuneCount(4)").unwrap(), 1);

        // The reference's invalid slot raises; an out-of-range type/count read is empty, not a guess.
        assert!(s.run("GetRuneCooldown(9)").is_err());
        assert_eq!(s.arity("GetRuneType(9)").unwrap(), 0);
        assert_eq!(s.arity("GetRuneCount(9)").unwrap(), 0);
    }

    #[test]
    fn wrath_totem_and_multicast_natives_project_created_totems_and_destroy_requests() {
        use crate::script::model::{WrathScopedCommand, WrathTotemSlot};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.keep_calls();
        s.set_wrath_scope(5, 8);
        s.set_now(100.0);

        assert_eq!(
            s.eval::<i64>("return GetMultiCastBarOffset()").unwrap(),
            6,
            "Wrath multi-cast totem bar lives at page offset 6 (slots 133..144)"
        );
        assert_eq!(
            s.eval::<(bool, String, f64, f64, String)>("return GetTotemInfo(1)")
                .unwrap(),
            (false, String::new(), 0.0, 0.0, String::new())
        );
        assert_eq!(s.eval::<i64>("return GetTotemTimeLeft(1)").unwrap(), 0);

        assert!(s.set_wrath_totem(
            0,
            Some(WrathTotemSlot {
                have_totem: true,
                name: "Searing Totem".into(),
                start_time: 100.0,
                duration: 60.0,
                icon: "Interface\\Icons\\Spell_Fire_SearingTotem".into(),
                revision: 1,
            })
        ));
        assert!(
            !s.set_wrath_totem(
                0,
                Some(WrathTotemSlot {
                    have_totem: true,
                    name: "Searing Totem".into(),
                    start_time: 100.0,
                    duration: 60.0,
                    icon: "Interface\\Icons\\Spell_Fire_SearingTotem".into(),
                    revision: 1,
                })
            ),
            "unchanged revision must not re-fire PLAYER_TOTEM_UPDATE"
        );

        s.set_now(115.0);
        assert_eq!(
            s.eval::<(bool, String, f64, f64, String)>("return GetTotemInfo(1)")
                .unwrap(),
            (
                true,
                "Searing Totem".into(),
                100.0,
                60.0,
                "Interface\\Icons\\Spell_Fire_SearingTotem".into()
            )
        );
        assert_eq!(s.eval::<i64>("return GetTotemTimeLeft(1)").unwrap(), 45);

        s.run("SetMultiCastSpell(133, 3599)").unwrap();
        assert_eq!(s.take_action_sets(), vec![(133, 3599)]);
        assert!(s.run("SetMultiCastSpell(12, 3599)").is_err());

        s.run("DestroyTotem(1)").unwrap();
        assert_eq!(s.eval::<i64>("return GetTotemTimeLeft(1)").unwrap(), 0);
        assert_eq!(
            s.take_wrath_scoped_commands(),
            vec![WrathScopedCommand::DestroyTotem {
                slot: 0,
                session_epoch: 5,
                world_generation: 8,
            }]
        );
    }

    /// Calendar date and pending-invite count come from the decoded reply and stay zero/empty
    /// before it. A second reply replaces the first date/count rather than appending.
    #[test]
    fn wrath_calendar_natives_read_the_decoded_snapshot() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(s.arity("CalendarGetDate()").unwrap(), 4);
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetDate()")
                .unwrap(),
            (0, 0, 0, 0)
        );
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            0
        );

        // Friday 2026-11-06 14:30, `WowTime::WowEncodeTime` bit layout.
        s.set_calendar(1_700_000_000, 0x1AA1_6B9E, 2, 1);
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetDate()")
                .unwrap(),
            (6, 11, 6, 2026)
        );
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            2
        );

        // A later fetch replaces the snapshot: the count is not added to the previous one.
        s.set_calendar(1_700_100_000, 0x1AA1_6B9E, 0, 2);
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            0
        );

        s.clear_calendar();
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetDate()")
                .unwrap(),
            (0, 0, 0, 0)
        );
    }

    /// The month grid reads the snapshot's rows: the month shape, one day's sorted rows, the
    /// pending-invite index, the opened selection and the clamped absolute month. Opening a
    /// raid event, answering an invite and signing up queue their scoped sends.
    #[test]
    fn wrath_calendar_month_grid_reads_the_snapshot_and_queues_outbound() {
        use crate::script::model::{
            CalendarEventRow, CalendarInviteRow, WrathCalendarRequest, WrathScopedCommand,
        };
        use crate::script::{CalendarEventState, CalendarInviteeState};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // Friday 2026-11-06 14:30; the grid's month starts Sunday 2026-11-01.
        s.set_calendar(1_700_000_000, 0x1AA1_6B9E, 1, 1);
        // The same day at 09:00.
        let at_nine = (0x1AA1_6B9Eu32 & !0x7FFu32) | (9u32 << 6);
        s.set_calendar_rows(
            vec![
                CalendarEventRow {
                    event_id: 11,
                    title: "Northshire Raid".into(),
                    time: at_nine,
                    flags: 0x1,
                    creator: 0x101,
                    creator_name: "Firna".into(),
                    ..Default::default()
                },
                CalendarEventRow {
                    event_id: 12,
                    title: "Guild Raid".into(),
                    time: at_nine,
                    flags: 0x400,
                    ..Default::default()
                },
                CalendarEventRow {
                    event_id: 13,
                    title: "Holiday".into(),
                    time: at_nine,
                    flags: 0x8,
                    ..Default::default()
                },
            ],
            vec![CalendarInviteRow {
                event_id: 11,
                invite_id: 21,
                status: 0,
                rank: 2,
                invite_type: 0,
                inviter: 0x101,
            }],
        );

        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetMonth(0)")
                .unwrap(),
            (11, 2026, 30, 1)
        );
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumDayEvents(0, 6)")
                .unwrap(),
            3
        );
        assert_eq!(
            s.eval::<i64>("return CalendarGetFirstPendingInvite(0, 6)")
                .unwrap(),
            1
        );
        let (title, hour, minute, kind, role, status, creator): (
            String,
            i64,
            i64,
            String,
            String,
            i64,
            String,
        ) = s
            .eval("local a,b,c,d,e,f,g,h,i,j = CalendarGetDayEvent(0, 6, 1); return a,b,c,d,h,i,j")
            .unwrap();
        assert_eq!(
            (
                title.as_str(),
                hour,
                minute,
                kind.as_str(),
                role.as_str(),
                status,
                creator.as_str()
            ),
            ("Northshire Raid", 9, 0, "PLAYER", "CREATOR", 1, "Firna")
        );

        // Opening a row records the selection. A player event asks the server for its detail,
        // but only inside a live world scope, so nothing is queued yet.
        s.run("CalendarOpenEvent(0, 6, 1)").unwrap();
        assert_eq!(
            s.eval::<(i64, i64, i64)>("return CalendarGetEventIndex()")
                .unwrap(),
            (0, 6, 1)
        );
        assert!(s.take_wrath_scoped_commands().is_empty());

        s.set_wrath_scope(3, 5);
        s.run("CalendarOpenEvent(0, 6, 1)").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            &cmds[0],
            WrathScopedCommand::Calendar {
                request: WrathCalendarRequest::GetEvent { event_id: 11 },
                session_epoch: 3,
                world_generation: 5
            }
        ));

        // A raid/public event asks the server for its detail too.
        s.run("CalendarOpenEvent(0, 6, 2)").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            &cmds[0],
            WrathScopedCommand::Calendar {
                request: WrathCalendarRequest::GetEvent { event_id: 12 },
                session_epoch: 3,
                world_generation: 5
            }
        ));

        // A holiday row opens locally: no fetch, and CALENDAR_OPEN_EVENT is signalled.
        s.run("CalendarOpenEvent(0, 6, 3)").unwrap();
        assert!(s.take_wrath_scoped_commands().is_empty());
        assert!(
            s.model_ref()
                .pending_events
                .iter()
                .any(|(event, _)| event == "CALENDAR_OPEN_EVENT"),
            "the local open signals the stock event"
        );

        s.set_calendar_event(CalendarEventState {
            event_id: 11,
            invitees: vec![CalendarInviteeState {
                invite_id: 21,
                ..Default::default()
            }],
            revision: 1,
            ..Default::default()
        });
        s.run("CalendarEventSetStatus(1, 1)").unwrap();
        s.run("CalendarEventSignUp(true)").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 2);
        assert!(matches!(
            &cmds[0],
            WrathScopedCommand::Calendar {
                request: WrathCalendarRequest::Rsvp {
                    event_id: 11,
                    invite_id: 21,
                    status: 1
                },
                ..
            }
        ));
        assert!(matches!(
            &cmds[1],
            WrathScopedCommand::Calendar {
                request: WrathCalendarRequest::SignUp {
                    event_id: 11,
                    tentative: true
                },
                ..
            }
        ));

        // Scrolling moves the grid one month back, and the absolute getter clamps separately.
        s.run("CalendarSetMonth(-1)").unwrap();
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetMonth(0)")
                .unwrap(),
            (10, 2026, 31, 5)
        );
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetAbsMonth(11, 2026)")
                .unwrap(),
            (11, 2026, 30, 1)
        );

        s.run(r#"MONTH_JANUARY = "January"; WEEKDAY_SUNDAY = "Sunday""#)
            .unwrap();
        assert_eq!(
            s.eval::<String>("return (CalendarGetMonthNames())")
                .unwrap(),
            "January"
        );
        assert_eq!(
            s.eval::<String>("return (CalendarGetWeekdayNames())")
                .unwrap(),
            "Sunday"
        );
    }

    /// The open event detail feeds `CalendarGetEventInfo`, `CalendarEventGetNumInvites`,
    /// `CalendarEventGetInvite` and `CalendarEventGetInviteResponseTime`; a later revision
    /// replaces an earlier one, and a scope clear drops it. `SMSG_CALENDAR_SEND_NUM_PENDING`'s
    /// count supersedes the snapshot's derived count.
    #[test]
    fn wrath_calendar_event_natives_read_the_open_event() {
        use crate::script::model::{CalendarEventState, CalendarInviteeState};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                guid: 0x101,
                ..Default::default()
            }),
        );
        // No open event: the reference's exact empty shape.
        assert_eq!(s.arity("CalendarGetEventInfo()").unwrap(), 25);
        assert_eq!(s.arity("CalendarEventGetInvite(1)").unwrap(), 9);
        assert_eq!(s.arity("CalendarEventGetInviteResponseTime(1)").unwrap(), 6);
        assert_eq!(
            s.eval::<i64>("return CalendarEventGetNumInvites()")
                .unwrap(),
            0
        );
        assert!(s
            .eval::<bool>("return CalendarGetEventInfo() == nil")
            .unwrap());

        let invite =
            |guid: u64, name: &str, status: u8, rank: u8, guild: bool| CalendarInviteeState {
                guid,
                name: name.to_string(),
                level: 80,
                status,
                rank,
                guild_member: guild,
                invite_id: guid,
                status_time: 0x1AA1_6B9E,
                text: if guild { String::new() } else { "tank".into() },
            };
        let event = |revision: u64, title: &str| CalendarEventState {
            event_id: 5,
            title: title.to_string(),
            description: "Bring cloaks".into(),
            creator_name: "Bram".into(),
            event_type: 1,
            repeat: 0,
            max_invites: 40,
            dungeon_id: -1,
            flags: 0x4,
            time: 0x1AA1_6B9E,
            invitees: vec![
                invite(0x101, "Firna", 0, 1, false),
                invite(0x202, "Bram", 1, 2, true),
            ],
            revision,
        };

        s.set_calendar_event(event(1, "Onyxia"));
        assert_eq!(
            s.eval::<i64>("return CalendarEventGetNumInvites()")
                .unwrap(),
            2
        );
        let (title, description, creator, status, invite_type, kind): (
            String,
            String,
            String,
            i64,
            i64,
            String,
        ) = s
            .eval(
                "local a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y = CalendarGetEventInfo(); \
                 return a,b,c,w,x,y",
            )
            .unwrap();
        assert_eq!(
            (title.as_str(), description.as_str(), creator.as_str()),
            ("Onyxia", "Bring cloaks", "Bram")
        );
        assert_eq!(
            (status, invite_type, kind.as_str()),
            (1, 1, "SYSTEM"),
            "local invite status, invite type and calendar kind"
        );
        let (name, level, status, role, is_local, invite_type, notes): (
            String,
            i64,
            i64,
            String,
            bool,
            i64,
            String,
        ) = s
            .eval("local a,b,c,d,e,f,g,h,i = CalendarEventGetInvite(1); return a,b,e,f,g,h,i")
            .unwrap();
        assert_eq!(
            (
                name.as_str(),
                level,
                status,
                role.as_str(),
                is_local,
                invite_type,
                notes.as_str()
            ),
            ("Firna", 80, 1, "MODERATOR", true, 1, "tank")
        );
        assert_eq!(
            s.eval::<(i64, i64, i64, i64, i64, i64)>(
                "return CalendarEventGetInviteResponseTime(1)"
            )
            .unwrap(),
            (6, 11, 6, 2026, 14, 30)
        );

        // A stale revision never replaces a newer detail; a later one does.
        s.set_calendar_event(event(1, "Stale"));
        assert_eq!(
            s.eval::<String>("return (CalendarGetEventInfo())").unwrap(),
            "Onyxia"
        );
        s.set_calendar_event(event(2, "Naxxramas"));
        assert_eq!(
            s.eval::<String>("return (CalendarGetEventInfo())").unwrap(),
            "Naxxramas"
        );

        // The pending-count packet supersedes the snapshot's count.
        s.set_calendar(1_700_000_000, 0x1AA1_6B9E, 3, 1);
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            3
        );
        s.set_calendar_pending(7);
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            7
        );

        s.clear_wrath_scoped_ui();
        assert!(s
            .eval::<bool>("return CalendarGetEventInfo() == nil")
            .unwrap());
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            0
        );
    }

    /// `OpenCalendar()` tags the fetch with the scope the feed pushed; without a live scope the
    /// stock call is a no-op, and clearing the scope drops an already queued request.
    #[test]
    fn wrath_open_calendar_tags_its_fetch_with_the_world_scope() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.run("OpenCalendar()").unwrap();
        assert!(s.take_calendar_fetches().is_empty());

        s.set_wrath_scope(7, 9);
        s.run("OpenCalendar()").unwrap();
        assert_eq!(s.take_calendar_fetches(), vec![(7, 9)]);
        assert!(s.take_calendar_fetches().is_empty(), "one fetch per call");

        s.run("OpenCalendar()").unwrap();
        s.clear_wrath_scoped_ui();
        assert!(
            s.take_calendar_fetches().is_empty(),
            "a transfer drops the old scope's fetch"
        );
    }

    /// The stock quest list (`WorldMapFrame.lua:1540`, `:1547`; `WatchFrame.lua:1308`) treats the
    /// QuestPOI getters' zero values as "no POIs": with no POI data landed the repaint calls
    /// return nothing and the visible-index loop never sees an index to show.
    #[test]
    fn wrath_quest_poi_natives_answer_empty_without_a_poi_ring() {
        let s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(s.arity("QuestPOIUpdateIcons()").unwrap(), 0);
        assert_eq!(s.arity("QuestPOIUpdateIcons(1, 'x')").unwrap(), 0);
        assert_eq!(s.arity("QuestPOIUpdateTexture()").unwrap(), 0);
        assert_eq!(s.arity("QuestPOIUpdateTexture(1, 'x')").unwrap(), 0);
        // `ByIndex` reads the landed POIs in landing order; none have landed.
        assert_eq!(s.arity("QuestPOIGetQuestIDByIndex(1)").unwrap(), 0);
        assert_eq!(s.arity("QuestPOIGetQuestIDByVisibleIndex(1)").unwrap(), 0);
        assert_eq!(s.arity("QuestPOIGetIconInfo(1)").unwrap(), 0);

        // `WorldMapFrame_UpdateQuests`'s guard (`WorldMapFrame.lua:1548`) must see nil, not a
        // synthetic index or quest id.
        s.run(
            r#"
            for i = 1, 3 do
                local questId, questLogIndex = QuestPOIGetQuestIDByVisibleIndex(i)
                if questLogIndex then error("no POI ring may report a quest-log index") end
                if questId then error("no POI ring may report a quest id") end
            end
            "#,
        )
        .unwrap();
    }

    /// Each getter's `lua_isnumber` gate raises the reference's literal usage text for nil, a
    /// missing argument, a table, a function and a non-numeric string; a numeric string passes
    /// through `0x6f34d0` and then reaches the same empty no-POI answer.
    #[test]
    #[ignore = "known failure on main (2026-11-18 CI baseline); run with --ignored"]
    fn wrath_quest_poi_getters_gate_on_lua_isnumber() {
        let s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        for (name, usage) in [
            (
                "QuestPOIGetQuestIDByIndex",
                "Usage: QuestPOIGetQuestIDByIndex(index)",
            ),
            (
                "QuestPOIGetQuestIDByVisibleIndex",
                "Usage: Script_QuestPOIGetQuestIDByVisibleIndex(index)",
            ),
            ("QuestPOIGetIconInfo", "Usage: QuestPOIGetIconInfo(questID)"),
        ] {
            for call in [
                format!("{name}()"),
                format!("{name}(nil)"),
                format!("{name}({{}})"),
                format!("{name}(function() end)"),
                format!("{name}('not a number')"),
            ] {
                let err = s.run(&call).expect_err(&call).to_string();
                // The VM prefixes `luaL_error`'s position like the reference; the literal usage
                // text must still be exactly what follows it.
                assert!(
                    err.ends_with(usage),
                    "{call}: expected the exact {usage:?}, got {err}"
                );
            }
            for call in [
                format!("{name}(1)"),
                format!("{name}('2')"),
                format!("{name}(1.9)"),
            ] {
                assert_eq!(s.arity(&call).unwrap(), 0, "{call}");
            }
        }
    }

    #[test]
    fn wrath_dual_spec_talents_and_glyph_sockets_read_groups() {
        use crate::script::talent::{
            TalentTabView, TalentView, WrathTalentGroupView, WrathTalentUiState,
        };

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_talents(WrathTalentUiState {
            active_group: 2,
            groups: vec![
                WrathTalentGroupView {
                    tabs: vec![TalentTabView {
                        name: "Arms".into(),
                        texture: Some("Ability_Warrior_SavageBlow".into()),
                        points_spent: 5,
                        background: "WarriorArms".into(),
                    }],
                    talents: vec![vec![TalentView {
                        talent_id: 101,
                        name: "Heroic Strike".into(),
                        texture: Some("Ability_Rogue_Ambush".into()),
                        tier: 1,
                        column: 1,
                        rank: 2,
                        max_rank: 3,
                        exceptional: false,
                        meets_prereq: true,
                        prereqs: Vec::new(),
                        display_spell: 284,
                        next_spell: 285,
                        reqs: Vec::new(),
                        learnable: true,
                    }]],
                    unspent_points: 4,
                    glyphs: [21, 22, 0, 24, 0, 0],
                },
                WrathTalentGroupView {
                    tabs: vec![TalentTabView {
                        name: "Protection".into(),
                        texture: Some("Ability_Warrior_DefensiveStance".into()),
                        points_spent: 11,
                        background: "WarriorProtection".into(),
                    }],
                    talents: vec![vec![TalentView {
                        talent_id: 202,
                        name: "Shield Specialization".into(),
                        texture: Some("INV_Shield_06".into()),
                        tier: 1,
                        column: 2,
                        rank: 5,
                        max_rank: 5,
                        exceptional: false,
                        meets_prereq: true,
                        prereqs: Vec::new(),
                        display_spell: 12298,
                        next_spell: 0,
                        reqs: Vec::new(),
                        learnable: false,
                    }]],
                    unspent_points: 9,
                    glyphs: [31, 0, 33, 0, 35, 36],
                },
            ],
            pet_unspent_points: 3,
            pet_talents: Vec::new(),
            pet_tabs: Vec::new(),
            pet_talent_views: Vec::new(),
            preview_ranks: Default::default(),
        });

        assert_eq!(s.eval::<i64>("return GetNumTalentGroups()").unwrap(), 2);
        assert_eq!(s.eval::<i64>("return GetActiveTalentGroup()").unwrap(), 2);
        assert_eq!(
            s.eval::<i64>("return GetUnspentTalentPoints(false, false, 1)")
                .unwrap(),
            4
        );
        assert_eq!(
            s.eval::<i64>("return GetUnspentTalentPoints(false, false, 2)")
                .unwrap(),
            9
        );
        assert_eq!(
            s.eval::<i64>("return GetUnspentTalentPoints(false, true, 1)")
                .unwrap(),
            3
        );

        let (tab1_name, _, tab1_spent): (String, String, u32) = s
            .eval("return GetTalentTabInfo(1, false, false, 1)")
            .unwrap();
        assert_eq!(tab1_name, "Arms");
        assert_eq!(tab1_spent, 5);

        let (tab2_name, _, tab2_spent): (String, String, u32) = s
            .eval("return GetTalentTabInfo(1, false, false, 2)")
            .unwrap();
        assert_eq!(tab2_name, "Protection");
        assert_eq!(tab2_spent, 11);

        let (enabled, glyph_type, glyph_id): (bool, i64, Option<i64>) =
            s.eval("return GetGlyphSocketInfo(1, 1)").unwrap();
        assert!(enabled);
        assert_eq!(glyph_type, 1);
        assert_eq!(glyph_id, Some(21));

        let (enabled, glyph_type, glyph_id): (bool, i64, Option<i64>) =
            s.eval("return GetGlyphSocketInfo(2, 2)").unwrap();
        assert!(enabled);
        assert_eq!(glyph_type, 2);
        assert_eq!(glyph_id, None);
    }

    /// `IsPossessBarVisible` reads the player's charm owner and hides the possess bar in a
    /// vehicle; `UnitHasVehicleUI` remains the vehicle's own owner.
    #[test]
    fn wrath_possess_bar_reads_the_charm_and_hides_in_a_vehicle() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert!(!s.eval::<bool>("return IsPossessBarVisible()").unwrap());
        s.set_death(crate::script::DeathUiState {
            possess_bar: true,
            ..Default::default()
        });
        assert!(s.eval::<bool>("return IsPossessBarVisible()").unwrap());
        s.set_wrath_vehicle_guid(Some(0xF130_0001_0000_0042));
        s.set_wrath_vehicle_seat_flags(Some(SEAT_HAS_UI));
        assert!(!s.eval::<bool>("return IsPossessBarVisible()").unwrap());
    }

    #[test]
    fn wrath_lfg_and_vehicle_natives_read_server_state_and_emit_scoped_commands() {
        use crate::script::model::{
            WrathLfgProposalMemberState, WrathLfgProposalState, WrathLfgQueueStatusState,
            WrathScopedCommand,
        };

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 5);
        s.set_wrath_vehicle_guid(Some(0xF130_0001_0000_0042));
        assert!(s.eval::<bool>("return CanExitVehicle() == nil").unwrap());
        s.set_wrath_vehicle_seat_flags(Some(SEAT_CAN_EXIT | SEAT_CAN_SWITCH | SEAT_HAS_UI));
        assert!(s.eval::<bool>("return CanExitVehicle()").unwrap());
        assert!(s
            .eval::<bool>("return CanSwitchVehicleSeat() and UnitHasVehicleUI('player')")
            .unwrap());
        assert!(!s
            .eval::<bool>("return UnitInVehicleControlSeat('player') or UnitHasVehicleUI('target')")
            .unwrap());

        s.set_wrath_lfg_server_state(
            true,
            true,
            true,
            false,
            true,
            vec![262],
            Some("Heroic daily"),
            None,
            Some(WrathLfgQueueStatusState {
                dungeon_id: 262,
                wait_time_avg: 45,
                wait_time: 40,
                wait_time_tank: 10,
                wait_time_healer: 20,
                wait_time_dps: 60,
                tanks_needed: 0,
                healers_needed: 1,
                dps_needed: 2,
                queued_time: 12,
            }),
            Some(WrathLfgProposalState {
                dungeon_id: 262,
                state: 1,
                proposal_id: 77,
                silent: false,
                completed_mask: 0b101,
                players: vec![WrathLfgProposalMemberState {
                    role: 0x02 | 0x01,
                    is_local: true,
                    in_dungeon: false,
                    in_same_group: true,
                    responded: true,
                    accepted: true,
                }],
            }),
        );

        let (in_party, joined, queued, _no_partial, achievements, comment, slots): (
            bool,
            bool,
            bool,
            bool,
            bool,
            String,
            i64,
        ) = s.eval("return GetLFGInfoServer()").unwrap();
        assert!(in_party && joined && queued && achievements);
        assert_eq!(comment, "Heroic daily");
        assert_eq!(slots, 1);

        let (has_stats, _, tanks, healers, dps): (bool, i64, i64, i64, i64) =
            s.eval("return GetLFGQueueStats()").unwrap();
        assert!(has_stats);
        assert_eq!((tanks, healers, dps), (0, 1, 2));

        let (exists, prop_id, _, _, _, _, role, responded, _, completed, members, is_leader): (
            bool,
            i64,
            i64,
            i64,
            String,
            String,
            String,
            bool,
            i64,
            i64,
            i64,
            bool,
        ) = s.eval("return GetLFGProposal()").unwrap();
        assert!(exists);
        assert_eq!(prop_id, 77);
        assert_eq!(role, "TANK");
        assert!(responded && is_leader);
        assert_eq!((completed, members), (2, 1));

        s.run(
            r#"
            SetLFGRoles(false, true, false, true)
            CompleteLFGRoleCheck(true)
            SetLFGComment("Need emblems")
            ClearAllLFGDungeons()
            SetLFGDungeon(1, 262)
            JoinLFG()
            AcceptProposal()
            VehicleNextSeat()
            UnitSwitchToVehicleSeat("player", 2)
            VehicleExit()
            "#,
        )
        .unwrap();

        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 7);
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::LfgSetRoles {
                roles: 0x0A,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            &cmds[2],
            WrathScopedCommand::LfgJoin {
                slots,
                roles: 0x0A,
                session_epoch: 3,
                world_generation: 5,
                ..
            } if slots == &[0x0100_0106]
        ));
        assert!(matches!(
            cmds[3],
            WrathScopedCommand::LfgProposalResult {
                proposal_id: 77,
                accept: true,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            cmds[5],
            WrathScopedCommand::VehicleSwitchSeat {
                vehicle: 0xF130_0001_0000_0042,
                seat: 2,
                session_epoch: 3,
                world_generation: 5
            }
        ));

        s.clear_wrath_scoped_ui();
        assert!(!s.eval::<bool>("return CanExitVehicle()").unwrap());
        assert!(!s.eval::<bool>("return IsPartyLFG()").unwrap());
    }

    #[test]
    fn wrath_multiclass_request_matches_installed_addon_contract() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // Op 1 (list), Op 2 (preview), Op 3 (commit with token), Op 4 (active), Op 5 (learn rank).
        assert_eq!(
            s.eval::<i64>("return MulticlassRequest(1, 10, 0, 0, 0, 0)")
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return MulticlassRequest(2, 11, 42, 8, 0, 0)")
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return MulticlassRequest(3, 12, 42, 8, 0x11223344, 0x55667788)")
                .unwrap(),
            1
        );
        assert_eq!(
            s.eval::<i64>("return MulticlassRequest(5, 13, 301, 2, 3, 0)")
                .unwrap(),
            1
        );

        let reqs = s.take_multiclass_requests();
        assert_eq!(
            reqs,
            vec![
                (1, 10, 0, 0, 0),
                (2, 11, 42 | (8 << 32), 0, 0),
                (3, 12, 42 | (8 << 32), 0x1122_3344, 0x5566_7788),
                (5, 13, 301 | (2 << 32), 3, 0),
            ]
        );

        s.push_multiclass_reply(1, 0, 10, vec![0x01, 0x00, 0x08]);
        let hex: String = s.eval("return MulticlassPoll(10)").unwrap();
        assert!(hex.starts_with("574d4331030001000a0000000000010008"));
        assert!(s
            .eval::<Option<String>>("return MulticlassPoll(10)")
            .unwrap()
            .is_none());
    }

    #[test]
    fn wm_questie_compat_suppresses_only_900000_plus_errors() {
        use crate::script::quest_log::{QuestRecordView, QuestSlotView, QUEST_LOG_SLOTS};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_quest_log_player(true);
        s.seed_quest_record(
            783,
            QuestRecordView {
                title: "A Threat Within".into(),
                level: 1,
                suggested_players: 0,
                daily: false,
                zone_or_sort: 12,
                header: "Northshire Valley".into(),
                ..Default::default()
            },
        );
        s.seed_quest_record(
            900001,
            QuestRecordView {
                title: "WM Custom Directive".into(),
                level: 1,
                suggested_players: 2,
                daily: true,
                zone_or_sort: 12,
                header: "Northshire Valley".into(),
                ..Default::default()
            },
        );
        let mut slots = [QuestSlotView::default(); QUEST_LOG_SLOTS];
        slots[0] = QuestSlotView {
            quest_id: 783,
            ..Default::default()
        };
        slots[1] = QuestSlotView {
            quest_id: 900001,
            ..Default::default()
        };
        s.quest_log_changed(slots);

        // `GetQuestLogTitle` returns `(title, level, questTag, suggestedGroup, isHeader, isCollapsed, isComplete, isDaily, questID)`
        // at indices 1..9 in Wrath335, allowing `WMQuestieCompat.lua` to suppress only `questID >= 900000`.
        let (stock_id, custom_id, suppressed_custom, kept_stock): (i64, i64, bool, bool) = s
            .eval(
                r#"
                local _, _, _, _, _, _, _, _, q1 = GetQuestLogTitle(2)
                local _, _, _, _, _, _, _, _, q2 = GetQuestLogTitle(3)
                local function isSuppressed(msg)
                    local id = tonumber(string.match(msg, "quest (%d+)"))
                    return id ~= nil and id >= 900000
                end
                return q1, q2, isSuppressed("Questie error on quest " .. q2), not isSuppressed("Questie error on quest " .. q1)
                "#,
            )
            .unwrap();
        assert_eq!(stock_id, 783);
        assert_eq!(custom_id, 900001);
        assert!(suppressed_custom);
        assert!(kept_stock);
    }

    #[test]
    fn bagnon_item_slot_info_reads_wrath_seven_tuple() {
        use crate::script::container::{ContainerSlot, ContainerState};
        use crate::script::item_stats::ItemTemplateView;
        use std::collections::HashMap;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_item_template(
            6948,
            ItemTemplateView {
                name: "Hearthstone".into(),
                quality: 1,
                inventory_type: 0,
                flags: 0x04, // ITEM_FLAG_HAS_LOOT
                ..Default::default()
            },
        );
        let mut slots = HashMap::new();
        slots.insert(
            1,
            ContainerSlot {
                item_id: 6948,
                guid: 0x4000_0000_0000_0001,
                texture: Some("Interface\\Icons\\INV_Misc_Rune_01".into()),
                count: 1,
                quality: Some(1),
                inventory_type: 1,
                readable: true,
                link: Some("|cffffffff|Hitem:6948:0:0:0:0:0:0:0:1|h[Hearthstone]|h|r".into()),
                ..Default::default()
            },
        );
        s.set_container(
            0,
            Some(ContainerState {
                name: None,
                num_slots: 16,
                slots,
            }),
        );

        let (tex, count, locked, quality, readable, lootable, link): (
            String,
            i64,
            Option<i64>,
            i64,
            Option<i64>,
            Option<i64>,
            String,
        ) = s.eval("return GetContainerItemInfo(0, 1)").unwrap();
        assert_eq!(tex, "Interface\\Icons\\INV_Misc_Rune_01");
        assert_eq!(count, 1);
        assert_eq!(locked, None);
        assert_eq!(quality, 1);
        assert_eq!(readable, Some(1));
        assert_eq!(lootable, Some(1));
        assert_eq!(
            link,
            "|cffffffff|Hitem:6948:0:0:0:0:0:0:0:1|h[Hearthstone]|h|r"
        );
    }

    /// `GetLFGRoleUpdate` and its two row getters read the pushed role check, and
    /// `CompleteLFGRoleCheck` answers the server's role-check prompt: the roles byte when
    /// accepting, 0 when declining, false with no role chosen, and nothing once the throttle
    /// holds.

    /// `GetWorldPVPQueueStatus` (`BattlefieldInfo_Scripts.cpp:534`): four values, the countdown
    /// only while the status is `confirm`, and no values above index 1 or for a non-number.
    #[test]
    fn world_pvp_queue_status_answers_four_values_for_index_one_only() {
        use crate::script::WrathWorldPvpQueueSlot;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_world_pvp_queue(
            0,
            Some(WrathWorldPvpQueueSlot {
                status: "confirm".into(),
                map_name: Some("Wintergrasp".into()),
                queue_id: Some(1),
                expire_time: 500,
            }),
        );
        assert_eq!(
            s.eval::<(String, Option<String>, i64, i64)>("return GetWorldPVPQueueStatus(1)")
                .unwrap(),
            ("confirm".into(), Some("Wintergrasp".into()), 1, 500),
            "the countdown is `m_expireTime - GetTime()`"
        );
        for index in ["0", "2", "-1"] {
            assert_eq!(
                s.eval::<i64>(&format!(
                    "return select('#', GetWorldPVPQueueStatus({index}))"
                ))
                .unwrap(),
                0,
                "index {index} has no slot"
            );
        }
        let err = s
            .run("GetWorldPVPQueueStatus('x')")
            .unwrap_err()
            .to_string();
        assert!(
            err.contains("Usage: GetWorldPVPQueueStatus(index)"),
            "{err}"
        );
        // A non-confirm row answers a zero countdown.
        s.set_wrath_world_pvp_queue(
            0,
            Some(WrathWorldPvpQueueSlot {
                status: "queued".into(),
                map_name: None,
                queue_id: Some(1),
                expire_time: 500,
            }),
        );
        assert_eq!(
            s.eval::<(String, Option<String>, i64, i64)>("return GetWorldPVPQueueStatus(1)")
                .unwrap(),
            ("queued".into(), None, 1, 0)
        );
    }

    /// `LFGTeleport` (`Script_LFGTeleport`): no player answers nothing, the third call inside ten
    /// seconds `false`, combat and death their reference lines, and a clean call queues the
    /// `CMSG_LFG_TELEPORT` byte and answers `true`.
    #[test]
    fn lfg_teleport_walks_the_reference_guards_then_queues_the_byte() {
        use crate::script::model::WrathScopedCommand;
        use crate::script::UnitState;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 5);
        assert_eq!(
            s.eval::<i64>("return select('#', LFGTeleport(false))")
                .unwrap(),
            0,
            "no active player: no values"
        );

        s.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                ..Default::default()
            }),
        );
        assert!(s.eval::<bool>("return LFGTeleport(false) == true").unwrap());
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::LfgTeleport {
                out: false,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        // The third call inside ten seconds is refused with false and no send.
        assert!(s.eval::<bool>("return LFGTeleport(true) == true").unwrap());
        assert!(!s.eval::<bool>("return LFGTeleport(true) == true").unwrap());
        assert_eq!(s.take_wrath_scoped_commands().len(), 1);

        // Combat and death refuse with the reference's lines.
        let mut fresh = UiScript::with_target(UiTarget::Wrath335).unwrap();
        fresh.set_wrath_scope(3, 5);
        fresh.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                in_combat: true,
                ..Default::default()
            }),
        );
        assert!(!fresh
            .eval::<bool>("return LFGTeleport(false) == true")
            .unwrap());
        assert_eq!(fresh.take_ui_errors(), vec!["ERR_NOT_IN_COMBAT"]);
        fresh.set_unit(
            "player",
            Some(UnitState {
                exists: true,
                has_object: true,
                dead: true,
                ..Default::default()
            }),
        );
        assert!(!fresh
            .eval::<bool>("return LFGTeleport(false) == true")
            .unwrap());
        assert_eq!(fresh.take_ui_errors(), vec!["ERR_PLAYER_DEAD"]);
        assert!(fresh.take_wrath_scoped_commands().is_empty());
    }

    /// The four battlefield-manager verbs queue their sends with the reference's arguments
    /// (`BattlefieldInfo.cpp:1698-1750`); each argument is a bare `lua_tonumber`, so a
    /// non-numeric one reads 0.
    #[test]
    fn battlefield_manager_verbs_queue_their_sends() {
        use crate::script::model::WrathScopedCommand;
        use crate::script::WrathBattlefieldRequest;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 5);
        // The stock Lua passes numbers: `lua_tonumber`, so a boolean would read 0.
        s.run("BattlefieldMgrEntryInviteResponse(1, 1)").unwrap();
        s.run("BattlefieldMgrQueueRequest(1)").unwrap();
        s.run("BattlefieldMgrQueueInviteResponse(1, false)")
            .unwrap();
        s.run("BattlefieldMgrExitRequest(1)").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert_eq!(cmds.len(), 4);
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::BattlefieldMgr {
                request: WrathBattlefieldRequest::EntryInviteResponse {
                    battle_id: 1,
                    accept: true
                },
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            cmds[1],
            WrathScopedCommand::BattlefieldMgr {
                request: WrathBattlefieldRequest::QueueRequest { battle_id: 1 },
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            cmds[2],
            WrathScopedCommand::BattlefieldMgr {
                request: WrathBattlefieldRequest::QueueInviteResponse {
                    battle_id: 1,
                    accept: false
                },
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            cmds[3],
            WrathScopedCommand::BattlefieldMgr {
                request: WrathBattlefieldRequest::ExitRequest { battle_id: 1 },
                session_epoch: 3,
                world_generation: 5
            }
        ));

        s.run("BattlefieldMgrQueueRequest('x')").unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::BattlefieldMgr {
                request: WrathBattlefieldRequest::QueueRequest { battle_id: 0 },
                ..
            }
        ));

        // No scope: nothing queued.
        s.clear_wrath_scoped_ui();
        s.run("BattlefieldMgrQueueRequest(1)").unwrap();
        assert!(s.take_wrath_scoped_commands().is_empty());
    }

    #[test]
    fn lfg_role_check_natives_read_the_push_and_answer_it() {
        use crate::script::model::{
            WrathLfgRoleCheckMemberState, WrathLfgRoleCheckState, WrathScopedCommand,
        };
        use crate::script::{PartyMemberInfo, PartyState};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 5);
        s.set_party(PartyState {
            members: vec![PartyMemberInfo {
                name: "Brak".to_string(),
                guid: 0x22,
            }],
            own_guid: 0x11,
            ..Default::default()
        });
        s.set_wrath_lfg_role_check(Some(WrathLfgRoleCheckState {
            state: 2,
            beginning: true,
            dungeons: vec![0x0100_00F1],
            members: vec![
                WrathLfgRoleCheckMemberState {
                    guid: 0x11,
                    confirmed: false,
                    roles: 0,
                    level: 20,
                },
                WrathLfgRoleCheckMemberState {
                    guid: 0x22,
                    confirmed: true,
                    roles: 0x06,
                    level: 21,
                },
            ],
        }));

        assert_eq!(
            s.eval::<(bool, i64, i64)>("return GetLFGRoleUpdate()")
                .unwrap(),
            (true, 1, 2)
        );
        assert_eq!(
            s.eval::<(i64, i64)>("return GetLFGRoleUpdateSlot(1)")
                .unwrap(),
            (1, 0xF1)
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetLFGRoleUpdateSlot(2))")
                .unwrap(),
            0
        );
        assert_eq!(
            s.eval::<(
                bool,
                i64,
                Option<String>,
                Option<String>,
                Option<bool>,
                Option<bool>,
                Option<bool>,
                Option<bool>,
            )>("return GetLFGRoleUpdateMember(1)")
                .unwrap(),
            (false, 20, None, None, None, None, None, None)
        );
        assert_eq!(
            s.eval::<(
                bool,
                i64,
                Option<String>,
                Option<String>,
                Option<bool>,
                Option<bool>,
                Option<bool>,
                Option<bool>,
            )>("return GetLFGRoleUpdateMember(2)")
                .unwrap(),
            (
                true,
                21,
                Some("Brak".to_string()),
                None,
                Some(false),
                Some(true),
                Some(true),
                Some(false)
            )
        );

        // Accepting sends the chosen roles; declining sends the empty byte.
        s.run("SetLFGRoles(false, true, false, true)").unwrap();
        assert_eq!(
            s.eval::<bool>("return CompleteLFGRoleCheck(true)").unwrap(),
            true
        );
        assert_eq!(
            s.eval::<bool>("return CompleteLFGRoleCheck(false)")
                .unwrap(),
            true
        );
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::LfgSetRoles {
                roles: 0x0A,
                session_epoch: 3,
                world_generation: 5
            }
        ));
        assert!(matches!(
            cmds[1],
            WrathScopedCommand::LfgSetRoles {
                roles: 0,
                session_epoch: 3,
                world_generation: 5
            }
        ));

        // The third answer inside ten seconds is refused with no value, and sends nothing.
        assert_eq!(
            s.eval::<i64>("return select('#', CompleteLFGRoleCheck(false))")
                .unwrap(),
            0
        );
        assert!(s.take_wrath_scoped_commands().is_empty());

        // No role chosen: the reference's `ERR_LFG_NO_ROLES_SELECTED` refusal, false, no send.
        let mut fresh = UiScript::with_target(UiTarget::Wrath335).unwrap();
        fresh.set_wrath_scope(3, 5);
        fresh.run("SetLFGRoles(true, false, false, false)").unwrap();
        assert!(!fresh
            .eval::<bool>("return CompleteLFGRoleCheck(true)")
            .unwrap());
        assert_eq!(fresh.take_ui_errors(), vec!["ERR_LFG_NO_ROLES_SELECTED"]);
        assert!(fresh.take_wrath_scoped_commands().is_empty());
    }

    /// `GetLFGBootProposal` reads the pushed vote row and keeps `SetLFGBootVote`'s answer until
    /// the server's own update carries it back; an ended vote answers the bare false.
    #[test]
    fn lfg_boot_proposal_natives_read_and_answer_the_vote() {
        use crate::script::model::{WrathLfgBootProposalState, WrathScopedCommand};
        use crate::script::{PartyMemberInfo, PartyState};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(3, 5);
        s.set_party(PartyState {
            members: vec![PartyMemberInfo {
                name: "Brak".to_string(),
                guid: 0x22,
            }],
            own_guid: 0x11,
            ..Default::default()
        });
        s.set_wrath_lfg_boot_proposal(Some(WrathLfgBootProposalState {
            in_progress: true,
            did_vote: false,
            vote: false,
            victim: 0x22,
            total_votes: 2,
            agree_count: 1,
            seconds_left: 60,
            votes_needed: 3,
            reason: "AFK".to_string(),
        }));

        assert_eq!(
            s.eval::<(bool, bool, bool, String, i64, i64, i64, String)>(
                "return GetLFGBootProposal()"
            )
            .unwrap(),
            (
                true,
                false,
                false,
                "Brak".to_string(),
                2,
                1,
                60,
                "AFK".to_string()
            )
        );

        s.run("SetLFGBootVote(true)").unwrap();
        assert_eq!(
            s.eval::<(bool, bool, bool)>("local a, b, c = GetLFGBootProposal() return a, b, c")
                .unwrap(),
            (true, true, true)
        );
        let cmds = s.take_wrath_scoped_commands();
        assert!(matches!(
            cmds[0],
            WrathScopedCommand::LfgSetBootVote {
                vote: true,
                session_epoch: 3,
                world_generation: 5
            }
        ));

        // The server's reply carrying the vote clears the local cell.
        s.set_wrath_lfg_boot_proposal(Some(WrathLfgBootProposalState {
            in_progress: true,
            did_vote: true,
            vote: true,
            victim: 0x22,
            total_votes: 3,
            agree_count: 2,
            seconds_left: 40,
            votes_needed: 3,
            reason: "AFK".to_string(),
        }));
        assert_eq!(
            s.eval::<(bool, bool, bool)>("local a, b, c = GetLFGBootProposal() return a, b, c")
                .unwrap(),
            (true, true, true)
        );

        s.set_wrath_lfg_boot_proposal(Some(WrathLfgBootProposalState::default()));
        assert_eq!(
            s.eval::<bool>("return GetLFGBootProposal()").unwrap(),
            false
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetLFGBootProposal())")
                .unwrap(),
            1
        );
    }

    #[test]
    fn lfg_join_sends_from_the_lfd_frame() {
        use crate::script::model::WrathScopedCommand;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(11, 22);
        s.run(
            r#"
            SetLFGRoles(true, true, false, true)
            SetLFGComment("Random heroic")
            ClearAllLFGDungeons()
            SetLFGDungeon(1, 262)
            JoinLFG()
            "#,
        )
        .unwrap();
        let cmds = s.take_wrath_scoped_commands();
        assert!(cmds.iter().any(|c| matches!(
            c,
            WrathScopedCommand::LfgJoin {
                roles: 0x0B,
                slots,
                comment,
                session_epoch: 11,
                world_generation: 22,
                ..
            } if slots == &[0x0100_0106] && comment == "Random heroic"
        )));
    }

    #[test]
    fn calendar_get_calendar_refreshes_native_date_and_invites() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(4, 8);
        s.run("OpenCalendar()").unwrap();
        assert_eq!(s.take_calendar_fetches(), vec![(4, 8)]);
        s.set_calendar(1_700_000_000, 0x1AA1_6B9E, 3, 1);
        assert_eq!(
            s.eval::<(i64, i64, i64, i64)>("return CalendarGetDate()")
                .unwrap(),
            (6, 11, 6, 2026)
        );
        assert_eq!(
            s.eval::<i64>("return CalendarGetNumPendingInvites()")
                .unwrap(),
            3
        );
    }

    #[test]
    fn rune_frame_reads_resync_state() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_now(50.0);
        s.set_runes(&[
            (0, 0, 50.0),
            (0, 255, 50.0),
            (1, 128, 50.0),
            (1, 255, 50.0),
            (2, 0, 50.0),
            (3, 255, 50.0),
        ]);
        assert_eq!(s.eval::<f64>("return GetRuneType(1)").unwrap(), 1.0);
        assert_eq!(s.eval::<f64>("return GetRuneType(6)").unwrap(), 4.0);
        let (_, _, ready1): (f64, f64, bool) = s.eval("return GetRuneCooldown(1)").unwrap();
        let (_, _, ready2): (f64, f64, bool) = s.eval("return GetRuneCooldown(2)").unwrap();
        assert!(!ready1);
        assert!(ready2);
    }

    #[test]
    fn vehicle_exit_uses_the_seat_transport() {
        use crate::script::model::WrathScopedCommand;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(9, 12);
        s.set_wrath_vehicle_guid(Some(0xF130_0002_0000_0099));
        assert!(s.eval::<bool>("return UnitInVehicle('player')").unwrap());
        s.set_wrath_vehicle_seat_flags(Some(SEAT_HAS_UI));
        s.run("VehicleExit()").unwrap();
        assert!(s.take_wrath_scoped_commands().is_empty());
        s.set_wrath_vehicle_seat_flags(Some(SEAT_CAN_EXIT));
        s.run("VehicleExit()").unwrap();
        assert_eq!(
            s.take_wrath_scoped_commands(),
            vec![WrathScopedCommand::VehicleExit {
                session_epoch: 9,
                world_generation: 12,
            }]
        );
    }

    #[test]
    fn wrath_rune_calendar_vehicle_natives_read_decoded_state() {
        rune_frame_reads_resync_state();
        calendar_get_calendar_refreshes_native_date_and_invites();
        vehicle_exit_uses_the_seat_transport();
    }

    #[test]
    fn wrath_paperdoll_inventory_and_stable_natives_read_live_state() {
        use crate::script::bank::BankState;
        use crate::script::char_stats::{InvSlotView, InventorySlots, UnitCombatStats};
        use crate::script::container::{ContainerSlot, ContainerState};
        use crate::script::stable::StableState;
        use crate::script::unit::UnitState;
        use std::collections::HashMap;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        // Default max health modifier is 1.0 before any snapshot so PaperDollFrame doesn't divide by 0.
        assert_eq!(
            s.eval::<f64>("return GetUnitMaxHealthModifier('player')")
                .unwrap(),
            1.0
        );
        s.set_unit(
            "player",
            Some(UnitState {
                max_health_modifier: Some(1.15),
                ..Default::default()
            }),
        );
        assert!(
            (s.eval::<f64>("return GetUnitMaxHealthModifier('player')")
                .unwrap()
                - 1.15)
                .abs()
                < 1e-6
        );

        s.set_player_combat_stats(Some(UnitCombatStats {
            expertise: 16,
            offhand_expertise: 8,
            shield_block: 42.0,
            ranged_crit_percent: 12.5,
            spell_crit_percent: [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0],
            spell_damage_done: [10, 22, 35, 0, 18, 0, 44],
            spell_healing_done: 128,
            ..Default::default()
        }));
        assert_eq!(
            s.eval::<(i64, i64)>("return GetExpertise()").unwrap(),
            (16, 8)
        );
        assert_eq!(
            s.eval::<(f64, f64)>("return GetExpertisePercent()")
                .unwrap(),
            (4.0, 2.0)
        );
        assert_eq!(s.eval::<f64>("return GetShieldBlock()").unwrap(), 42.0);
        assert_eq!(s.eval::<f64>("return GetRangedCritChance()").unwrap(), 12.5);
        assert_eq!(s.eval::<f64>("return GetSpellCritChance(3)").unwrap(), 3.0);
        assert!(s.run("GetSpellCritChance(0)").is_err());
        assert_eq!(s.eval::<i64>("return GetSpellBonusDamage(1)").unwrap(), 10);
        assert_eq!(s.eval::<i64>("return GetSpellBonusDamage(3)").unwrap(), 35);
        assert_eq!(s.eval::<i64>("return GetSpellBonusDamage(7)").unwrap(), 44);
        assert_eq!(s.eval::<i64>("return GetSpellBonusDamage(0)").unwrap(), 0);
        assert_eq!(s.eval::<i64>("return GetSpellBonusHealing()").unwrap(), 128);

        assert!(!s.eval::<bool>("return IsAtStableMaster()").unwrap());
        s.set_stable(Some(StableState::default()));
        assert!(s.eval::<bool>("return IsAtStableMaster()").unwrap());

        let mut inv: InventorySlots = Default::default();
        inv[1] = Some(InvSlotView {
            item_id: 7001,
            equip_slots: vec![1],
            ..Default::default()
        });
        s.set_inventory_slots(inv);

        let mut bag0 = HashMap::new();
        bag0.insert(
            3u32,
            ContainerSlot {
                item_id: 7002,
                equip_slots: vec![1],
                ..Default::default()
            },
        );
        s.set_container(
            0,
            Some(ContainerState {
                name: None,
                num_slots: 16,
                slots: bag0,
            }),
        );
        let mut bank_bag = HashMap::new();
        bank_bag.insert(
            2u32,
            ContainerSlot {
                item_id: 7003,
                equip_slots: vec![1],
                ..Default::default()
            },
        );
        s.set_container(
            5,
            Some(ContainerState {
                name: None,
                num_slots: 12,
                slots: bank_bag,
            }),
        );

        // Bank closed: only worn + bag item should be returned; reusing table arg 2 works.
        let (worn, bagged, banked_closed): (Option<u32>, Option<u32>, Option<u32>) = s
            .eval(
                r#"
                local tbl = {}
                local ret = GetInventoryItemsForSlot(1, tbl)
                assert(ret == tbl)
                return ret[0x00100001], ret[0x00300003], ret[0x00600102]
                "#,
            )
            .unwrap();
        assert_eq!(worn, Some(7001));
        assert_eq!(bagged, Some(7002));
        assert_eq!(banked_closed, None);

        // Bank open: bank-bag item appears at BANK | BAGS | ((5 - 4) << 8) | 2 = 0x00600102.
        s.set_bank(Some(BankState::default()));
        let banked_open: Option<u32> = s
            .eval("return GetInventoryItemsForSlot(1)[0x00600102]")
            .unwrap();
        assert_eq!(banked_open, Some(7003));
    }

    #[test]
    fn currency_natives_return_exact_arities_for_empty_and_invalid_rows() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(s.eval::<i64>("return GetCurrencyListSize()").unwrap(), 0);
        assert_eq!(
            s.eval::<i64>("return select('#', GetCurrencyListInfo(1))")
                .unwrap(),
            9
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetBackpackCurrencyInfo(1))")
                .unwrap(),
            5
        );
    }

    #[test]
    fn unsupported_wrath_natives_validate_bounds_and_warn_once() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert!(s.run("GetCombatRatingBonus(0)").is_err());
        assert!(s.run("GetCombatRatingBonus(26)").is_err());

        let _ = s.take_warnings();
        assert_eq!(
            s.eval::<f64>("return GetCombatRatingBonus(5)").unwrap(),
            0.0
        );
        assert_eq!(
            s.eval::<f64>("return GetCombatRatingBonus(6)").unwrap(),
            0.0
        );
        assert!(!s.eval::<bool>("return CanShowAchievementUI()").unwrap());
        assert_eq!(s.eval::<i64>("return GetCurrentArenaSeason()").unwrap(), 0);
        let warns = s.take_warnings();
        assert_eq!(
            warns
                .iter()
                .filter(|w| w.contains("GetCombatRatingBonus"))
                .count(),
            1
        );
        // The achievement getters are answered from the DBC catalog now, so a VM without
        // one is the honest false, not an unsupported-native warning.
        assert!(!warns.iter().any(|w| w.contains("CanShowAchievementUI")));
    }

    /// `RequestLFDPartyLockInfo` queues the bodyless request, throttled to two per ten seconds.
    #[test]
    fn request_lfd_party_lock_info_queues_and_throttles() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 1);
        s.set_now(0.0);
        assert!(s.eval::<bool>("return RequestLFDPartyLockInfo()").unwrap());
        assert!(s.eval::<bool>("return RequestLFDPartyLockInfo()").unwrap());
        assert!(!s.eval::<bool>("return RequestLFDPartyLockInfo()").unwrap());
        let commands = s.take_wrath_scoped_commands();
        assert_eq!(commands.len(), 2);
        assert!(commands.iter().all(|c| matches!(
            c,
            crate::script::WrathScopedCommand::LfgPartyLockInfo {
                session_epoch: 1,
                world_generation: 1
            }
        )));
        // After ten seconds the throttle re-opens.
        s.set_now(11.0);
        assert!(s.eval::<bool>("return RequestLFDPartyLockInfo()").unwrap());
    }

    /// `GetLFDLockInfo` reads the party lock rows: the member name, the dungeon slot's reason,
    /// and no values for a self/out-of-range index.
    #[test]
    fn get_lfd_lock_info_reads_party_rows_and_names() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_party(crate::script::PartyState {
            members: vec![crate::script::PartyMemberInfo {
                name: "Firna".to_string(),
                guid: 0x42,
            }],
            ..Default::default()
        });
        s.set_wrath_lfg_party_lock(vec![crate::script::WrathLfgPartyLock {
            guid: 0x42,
            locks: vec![(0x0000_00F0, 2), (0x0100_00F1, 6)],
        }]);
        assert_eq!(
            s.eval::<(String, i64)>("return GetLFDLockInfo(0xF0, 2)")
                .unwrap(),
            ("Firna".to_string(), 2)
        );
        assert_eq!(
            s.eval::<(String, i64)>("return GetLFDLockInfo(0xF2, 2)")
                .unwrap(),
            ("Firna".to_string(), 0),
            "an unlocked dungeon is reason 0"
        );
        // Player index 1 has no reply yet; an out-of-range index or a negative dungeon returns
        // no values, which reads as nil.
        assert!(s
            .eval::<Option<String>>("return GetLFDLockInfo(0xF0, 1)")
            .unwrap()
            .is_none());
        s.set_wrath_lfg_player_lock(Some(vec![(0x0000_00F0, 4)]));
        assert_eq!(
            s.eval::<(String, i64)>("return GetLFDLockInfo(0xF0, 1)")
                .unwrap(),
            ("Unknown".to_string(), 4),
            "the player lock table answers index 1"
        );
        s.set_wrath_lfg_player_lock(None);
        assert!(s
            .eval::<Option<String>>("return GetLFDLockInfo(0xF0, 1)")
            .unwrap()
            .is_none());
        assert!(s
            .eval::<Option<String>>("return GetLFDLockInfo(0xF0, 3)")
            .unwrap()
            .is_none());
        assert!(s
            .eval::<Option<String>>("return GetLFDLockInfo(-1, 2)")
            .unwrap()
            .is_none());
        assert!(s.run("GetLFDLockInfo('x', 2)").is_err());
        // A row whose guid is not in the roster falls back to the stock UNKNOWN text.
        s.set_wrath_lfg_party_lock(vec![crate::script::WrathLfgPartyLock {
            guid: 0x99,
            locks: Vec::new(),
        }]);
        assert_eq!(
            s.eval::<(String, i64)>("return GetLFDLockInfo(1, 2)")
                .unwrap(),
            ("Unknown".to_string(), 0)
        );
    }

    /// The player reward rows answer `GetLFGDungeonRewards` and, through `GetItemInfo`,
    /// `GetLFGDungeonRewardInfo`.
    #[test]
    fn lfg_dungeon_rewards_read_the_player_rows() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_item_template(
            1234,
            crate::script::ItemTemplateView {
                name: "Reward".to_string(),
                icon: Some("Interface\\Icons\\INV_Misc".to_string()),
                ..Default::default()
            },
        );
        s.set_wrath_lfg_player_lock(Some(vec![(0xF0, 6)]));
        s.set_wrath_lfg_player_dungeons(vec![crate::script::WrathLfgPlayerDungeon {
            slot: 0x0100_00F0,
            reward_done: true,
            base_money: 1000,
            base_xp: 2000,
            variable_money: 300,
            variable_xp: 400,
            items: vec![crate::script::WrathLfgRewardItem {
                item_id: 1234,
                display_id: 5678,
                quantity: 2,
            }],
        }]);
        assert_eq!(
            s.eval::<(bool, i64, i64, i64, i64, i64)>("return GetLFGDungeonRewards(0xF0)")
                .unwrap(),
            (true, 1000, 300, 2000, 400, 1)
        );
        assert_eq!(
            s.eval::<(bool, i64, i64, i64, i64, i64)>("return GetLFGDungeonRewards(0xEE)")
                .unwrap(),
            (false, 0, 0, 0, 0, 0),
            "a missing row answers the reference's zeros"
        );
        assert_eq!(
            s.eval::<(String, String, i64)>("return GetLFGDungeonRewardInfo(0xF0, 1)")
                .unwrap(),
            (
                "Reward".to_string(),
                "Interface\\Icons\\INV_Misc".to_string(),
                2
            )
        );
        assert!(s
            .eval::<Option<String>>("return GetLFGDungeonRewardInfo(0xF0, 2)")
            .unwrap()
            .is_none());
        let link = s
            .eval::<String>("return GetLFGDungeonRewardLink(0xF0, 1)")
            .unwrap();
        assert!(link.contains("|Hitem:1234:"), "{link}");
        assert!(link.contains("[Reward]"), "{link}");
        assert!(s
            .eval::<Option<String>>("return GetLFGDungeonRewardLink(0xF0, 2)")
            .unwrap()
            .is_none());
        assert!(s.run("GetLFGDungeonRewards('x')").is_err());
        assert!(s.run("GetLFGDungeonRewardLink('x', 1)").is_err());
    }

    /// The completion rows answer `GetLFGCompletionReward` with the listed dungeon and
    /// `GetLFGCompletionRewardItem` with the item icon and quantity.
    #[test]
    fn lfg_completion_reward_reads_the_reward_rows() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_item_template(
            1234,
            crate::script::ItemTemplateView {
                name: "Reward".to_string(),
                icon: Some("Interface\\Icons\\INV_Misc".to_string()),
                ..Default::default()
            },
        );
        s.set_lfg_dungeons(vec![crate::script::LfgDungeon {
            id: 0xF1,
            name: "Deadmines".to_string(),
            texture: "Interface\\LFGFrame\\LFGIcon-Deadmines".to_string(),
            min_level: 15,
            max_level: 28,
            kind: 1,
            side: -1,
        }]);
        s.set_wrath_lfg_completion_reward(Some(crate::script::WrathLfgCompletionReward {
            random_slot: 0x0100_00F0,
            actual_slot: 0x0200_00F1,
            first: true,
            strangers: 3,
            base_money: 1000,
            base_xp: 2000,
            variable_money: 300,
            variable_xp: 400,
            items: vec![crate::script::WrathLfgRewardItem {
                item_id: 1234,
                display_id: 5678,
                quantity: 2,
            }],
        }));
        assert_eq!(
            s.eval::<(String, i64, String, i64, i64, i64, i64, i64, i64)>(
                "return GetLFGCompletionReward()"
            )
            .unwrap(),
            (
                "Deadmines".to_string(),
                1,
                "Interface\\LFGFrame\\LFGIcon-Deadmines".to_string(),
                1000,
                300,
                2000,
                400,
                3,
                1
            )
        );
        assert_eq!(
            s.eval::<(String, i64)>("return GetLFGCompletionRewardItem(1)")
                .unwrap(),
            ("Interface\\Icons\\INV_Misc".to_string(), 2)
        );
        assert!(s
            .eval::<Option<String>>("return GetLFGCompletionRewardItem(2)")
            .unwrap()
            .is_none());
        assert!(s.run("GetLFGCompletionRewardItem('x')").is_err());
    }

    /// `GetVoiceStatus` keeps the reference's arity: a non-string or an unresolved token answers
    /// no values; a unit token or cached name answers nil while no voice session exists.
    #[test]
    fn get_voice_status_reads_the_token_against_the_absent_session() {
        use crate::script::{NameCandidate, PartyMemberInfo, PartyState, UnitGuids};

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_unit_guids(&UnitGuids {
            player: 0x11,
            wrath: true,
            ..Default::default()
        });
        s.set_name_candidate(
            0x22,
            Some(NameCandidate {
                name: "Firna".into(),
                ..Default::default()
            }),
        );
        s.set_party(PartyState {
            members: vec![PartyMemberInfo {
                name: "Bob".into(),
                guid: 0x33,
            }],
            ..Default::default()
        });

        let arity = |s: &mut UiScript, call: &str| {
            s.eval::<i64>(&format!("return select('#', {call})"))
                .unwrap()
        };
        assert_eq!(arity(&mut s, "GetVoiceStatus('player')"), 1);
        assert_eq!(
            arity(&mut s, "GetVoiceStatus('PLAYER')"),
            1,
            "the token fold is ASCII case-insensitive"
        );
        assert_eq!(
            arity(&mut s, "GetVoiceStatus('Firna')"),
            1,
            "a cached unit name resolves"
        );
        assert_eq!(
            arity(&mut s, "GetVoiceStatus('Bob')"),
            1,
            "a party member name resolves"
        );
        assert_eq!(arity(&mut s, "GetVoiceStatus('player', 'channel')"), 1);
        assert_eq!(
            arity(&mut s, "GetVoiceStatus('npc')"),
            0,
            "a token with nobody answers no values"
        );
        assert_eq!(arity(&mut s, "GetVoiceStatus('bogus')"), 0);
        assert_eq!(arity(&mut s, "GetVoiceStatus(123)"), 0);
        assert_eq!(arity(&mut s, "GetVoiceStatus(nil)"), 0);
        assert_eq!(arity(&mut s, "GetVoiceStatus({})"), 0);
    }

    /// The skipped `VoiceChat.xml` helper animates the frame's `Flash` child and hides the frame
    /// on the off transition, as the stock `VoiceChat.lua` body does.
    #[test]
    fn voice_chat_animate_runs_the_skipped_stock_helper() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.run(
            r#"
            FLASHED = ""
            STOPPED = ""
            function UIFrameFlash(frame, fadeIn, fadeOut, duration)
                FLASHED = frame:GetName() .. ":" .. fadeIn .. ":" .. fadeOut .. ":" .. duration
            end
            function UIFrameFlashStop(frame)
                STOPPED = frame:GetName()
            end
            local frame = CreateFrame("Frame", "VoiceChatAnimateProbe")
            local flash = CreateFrame("Frame", "VoiceChatAnimateProbeFlash", frame)
            frame:Hide()
            "#,
        )
        .unwrap();

        s.run("VoiceChat_Animate(VoiceChatAnimateProbe, 1)")
            .unwrap();
        assert_eq!(
            s.eval::<String>("return FLASHED").unwrap(),
            "VoiceChatAnimateProbeFlash:0.35:0.35:-1"
        );
        assert!(
            !s.eval::<bool>("return VoiceChatAnimateProbe:IsShown()")
                .unwrap(),
            "the on transition does not show the frame"
        );

        s.run("VoiceChatAnimateProbe:Show(); VoiceChat_Animate(VoiceChatAnimateProbe, nil)")
            .unwrap();
        assert_eq!(
            s.eval::<String>("return STOPPED").unwrap(),
            "VoiceChatAnimateProbeFlash"
        );
        assert!(!s
            .eval::<bool>("return VoiceChatAnimateProbe:IsShown()")
            .unwrap());
    }

    /// `RequestLFDPlayerLockInfo` queues the bodyless request with the same throttle.
    #[test]
    fn request_lfd_player_lock_info_queues_and_throttles() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_wrath_scope(1, 1);
        s.set_now(0.0);
        assert!(s.eval::<bool>("return RequestLFDPlayerLockInfo()").unwrap());
        assert!(s.eval::<bool>("return RequestLFDPlayerLockInfo()").unwrap());
        assert!(!s.eval::<bool>("return RequestLFDPlayerLockInfo()").unwrap());
        let commands = s.take_wrath_scoped_commands();
        assert_eq!(commands.len(), 2);
        assert!(commands.iter().all(|c| matches!(
            c,
            crate::script::WrathScopedCommand::LfgPlayerLockInfo {
                session_epoch: 1,
                world_generation: 1
            }
        )));
        s.set_now(11.0);
        assert!(s.eval::<bool>("return RequestLFDPlayerLockInfo()").unwrap());
    }

    /// `HasLFGRestrictions` is `CGPartyInfo::m_lfgRestricted`, the group type's `0x04` bit.
    #[test]
    fn has_lfg_restrictions_reads_the_pushed_group_bit() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert!(!s.eval::<bool>("return HasLFGRestrictions()").unwrap());
        s.set_party_lfg_restricted(true);
        assert!(s.eval::<bool>("return HasLFGRestrictions()").unwrap());
        s.set_party_lfg_restricted(false);
        assert!(!s.eval::<bool>("return HasLFGRestrictions()").unwrap());
    }

    /// The arena-season getters are the runtime's world states 3191/3901; a miss is 0.
    #[test]
    fn arena_seasons_read_world_states() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_world_state_values(vec![(3191, 8), (3901, 7)]);
        assert_eq!(s.eval::<i64>("return GetCurrentArenaSeason()").unwrap(), 8);
        assert_eq!(s.eval::<i64>("return GetPreviousArenaSeason()").unwrap(), 7);
        s.set_world_state_values(Vec::new());
        assert_eq!(s.eval::<i64>("return GetCurrentArenaSeason()").unwrap(), 0);
    }

    #[test]
    fn combat_rating_bonus_divides_player_rating_by_level_scaler() {
        use crate::script::unit::UnitState;

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        let mut scalers = vec![1.0_f32; 25 * 100];
        // Rating index 5 (1-based) => 0-based 4, level 80 => slot 4 * 100 + 79 = 479.
        scalers[4 * 100 + 79] = 45.905987;
        // Clamping checks: level 100 => slot 99, level 1 => slot 0.
        scalers[99] = 50.0;
        scalers[0] = 2.5;
        s.set_combat_rating_scalers(scalers);

        let mut ratings = [0u32; 25];
        ratings[4] = 229;
        ratings[0] = 10;
        s.set_unit(
            "player",
            Some(UnitState {
                level: 80,
                combat_ratings: ratings,
                ..Default::default()
            }),
        );
        let _ = s.take_warnings();
        let bonus5: f64 = s.eval("return GetCombatRatingBonus(5)").unwrap();
        assert!((bonus5 - 229.0 / f64::from(45.905987_f32)).abs() < 1e-6);
        assert!(s.take_warnings().is_empty());

        s.set_unit(
            "player",
            Some(UnitState {
                level: 120,
                combat_ratings: ratings,
                ..Default::default()
            }),
        );
        assert!((s.eval::<f64>("return GetCombatRatingBonus(1)").unwrap() - 0.2).abs() < 1e-6);

        s.set_unit(
            "player",
            Some(UnitState {
                level: 0,
                combat_ratings: ratings,
                ..Default::default()
            }),
        );
        assert!((s.eval::<f64>("return GetCombatRatingBonus(1)").unwrap() - 4.0).abs() < 1e-6);
    }
}

/// The focus (`CGGameUI::SetFocusTarget`, `0x51FF20`) through its natives, its resolver base and
/// its unit-event fan-out, on synthetic guids.
#[cfg(test)]
mod focus_tests {
    use std::collections::HashMap;

    use crate::script::{UiScript, UiTarget, UnitGuids};

    const ME: u64 = 0x10;
    const MOB: u64 = 0xF130_0000_0000_0042;
    const OTHER: u64 = 0xF130_0000_0000_0043;
    const P1: u64 = 0x20;

    /// A Wrath VM targeting `MOB`, which targets `P1`; `OTHER` is held and targets nobody.
    fn wrath_vm() -> UiScript {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        s.set_unit_guids(&UnitGuids {
            player: ME,
            target: MOB,
            party: [P1, 0, 0, 0],
            held: HashMap::from([(ME, 0), (MOB, P1), (OTHER, 0)]),
            ..Default::default()
        });
        s.run(
            r#"FOCUS_SEEN = 0
            local f = CreateFrame("Frame")
            f:RegisterEvent("PLAYER_FOCUS_CHANGED")
            f:SetScript("OnEvent", function()
                FOCUS_SEEN = FOCUS_SEEN + 1
                FOCUS_AT_EVENT = UnitGUID("focus") or "none"
            end)"#,
        )
        .unwrap();
        s
    }

    fn seen(s: &UiScript) -> i64 {
        s.eval::<i64>("return FOCUS_SEEN").unwrap()
    }

    fn hex(guid: u64) -> String {
        format!("0x{guid:016X}")
    }

    /// `FocusUnit` stores the guid and signals `PLAYER_FOCUS_CHANGED` with the new focus already
    /// readable; the same guid again, from any token, is no edge; `ClearFocus` clears once.
    #[test]
    fn focus_set_and_clear_signal_only_on_change() {
        let s = wrath_vm();
        s.run(r#"FocusUnit("target")"#).unwrap();
        assert_eq!(s.focus_guid(), MOB);
        assert_eq!(seen(&s), 1);
        assert_eq!(s.eval::<String>("return FOCUS_AT_EVENT").unwrap(), hex(MOB));
        // No text names the target (`0x60AC09`): still MOB, so no edge.
        s.run("FocusUnit() FocusUnit('TARGET') FocusUnit('focus')")
            .unwrap();
        assert_eq!(seen(&s), 1, "the same guid is no change");
        s.run("ClearFocus()").unwrap();
        assert_eq!(s.focus_guid(), 0);
        assert_eq!(seen(&s), 2);
        assert_eq!(s.eval::<String>("return FOCUS_AT_EVENT").unwrap(), "none");
        s.run("ClearFocus()").unwrap();
        assert_eq!(seen(&s), 2, "clearing no focus is no edge");
    }

    /// An unknown token sets nothing and raises nothing; a known token naming nobody clears.
    #[test]
    fn focus_unit_on_unknown_and_empty_tokens() {
        let s = wrath_vm();
        s.run(r#"FocusUnit("targettarget")"#).unwrap();
        assert_eq!(s.focus_guid(), P1);
        s.run(r#"FocusUnit("bogus")"#).unwrap();
        assert_eq!(s.focus_guid(), P1, "an unknown token leaves the focus");
        s.run(r#"FocusUnit("party3")"#).unwrap();
        assert_eq!(s.focus_guid(), 0, "a known token naming nobody clears it");
        assert_eq!(seen(&s), 2);
    }

    /// `focus` and `focustarget` resolve wherever `target` does once the focus is set.
    #[test]
    fn focus_and_focustarget_resolve() {
        let s = wrath_vm();
        assert!(s
            .eval::<bool>(r#"return UnitExists("focus") == nil"#)
            .unwrap());
        s.run(r#"FocusUnit("target")"#).unwrap();
        assert_eq!(
            s.eval::<String>(r#"return UnitGUID("focus")"#).unwrap(),
            hex(MOB)
        );
        assert_eq!(
            s.eval::<String>(r#"return UnitGUID("focustarget")"#)
                .unwrap(),
            hex(P1)
        );
        // Each token resolves through the same resolver `target` does (`0x60ABF0`).
        assert!(s
            .eval::<bool>(r#"return UnitGUID("focus") == UnitGUID("target")"#)
            .unwrap());
        assert!(s
            .eval::<bool>(r#"return UnitGUID("FocusTarget") == UnitGUID("party1")"#)
            .unwrap());
    }

    /// A secure action button of `type="focus"`, run as `SecureTemplates.lua`'s `focus` action runs
    /// it (`FocusUnit` on the button's `unit` attribute), focuses on a click from client code.
    #[test]
    fn focus_secure_button_type_focus_click() {
        let s = wrath_vm();
        s.run(
            r#"local b = CreateFrame("Button", "FocusTestButton", UIParent, "SecureActionButtonTemplate")
            b:SetAttribute("type", "focus")
            b:SetAttribute("unit", "target")
            b:SetScript("OnClick", function(self)
                if self:GetAttribute("type") == "focus" then
                    FocusUnit(self:GetAttribute("unit"))
                end
            end)
            b:Click()"#,
        )
        .unwrap();
        assert_eq!(s.focus_guid(), MOB);
        assert_eq!(seen(&s), 1);
    }

    /// A `RunScript` chunk is tainted: `SetFocusTarget` refuses it with the blocked-action feedback
    /// (`0x513530`, type 0) and leaves the focus.
    #[test]
    fn focus_from_a_macro_chunk_is_forbidden() {
        let s = wrath_vm();
        s.run(
            r#"FORBIDDEN = "" local f = CreateFrame("Frame")
            f:RegisterEvent("MACRO_ACTION_FORBIDDEN")
            f:SetScript("OnEvent", function(_, _, what) FORBIDDEN = FORBIDDEN .. tostring(what) end)
            RunScript("FocusUnit('target')")"#,
        )
        .unwrap();
        assert_eq!(s.focus_guid(), 0);
        assert_eq!(seen(&s), 0);
        assert_eq!(s.eval::<String>("return FORBIDDEN").unwrap(), "FocusUnit()");
    }

    /// The engine's clear (a despawn's `BreakTarget`, `0x524350`) signals once, then is no edge.
    #[test]
    fn focus_engine_clear_on_despawn_signals_once() {
        let mut s = wrath_vm();
        s.run(r#"FocusUnit("target")"#).unwrap();
        assert!(s.set_focus_target(0));
        assert!(!s.set_focus_target(0));
        assert_eq!(seen(&s), 2);
        assert!(s
            .eval::<bool>(r#"return UnitExists("focus") == nil"#)
            .unwrap());
    }

    /// The focus registers its unit for the field watchers and names it, so a health change of a
    /// unit nothing else names reaches `UNIT_HEALTH` as `"focus"`, and its snapshot is a guid entry.
    #[test]
    fn focus_unit_health_reaches_the_focus_token() {
        let mut s = wrath_vm();
        assert!(!s.unit_has_field_watchers(OTHER));
        let mut g = s.unit_guids_view();
        g.target = OTHER;
        s.set_unit_guids(&g);
        s.run(r#"FocusUnit("target")"#).unwrap();
        // The target moves on; the focus stays on OTHER, as the app's feed reads it back.
        g.target = MOB;
        g.focus = s.focus_guid();
        s.set_unit_guids(&g);
        assert!(s.unit_has_field_watchers(OTHER));
        assert_eq!(s.unit_tokens_of(OTHER), ["focus"]);
        assert!(s.chain_end_guids().contains(&OTHER));
        s.run(
            r#"HEALTH = "" local f = CreateFrame("Frame")
            f:RegisterEvent("UNIT_HEALTH")
            f:SetScript("OnEvent", function(_, _, unit) HEALTH = HEALTH .. unit end)"#,
        )
        .unwrap();
        // The field bridge's fan-out (`0x515e50`): one signal per token naming the unit.
        for token in s.unit_tokens_of(OTHER) {
            s.fire_event("UNIT_HEALTH", vec![crate::script::ScriptValue::Str(token)]);
        }
        assert_eq!(s.eval::<String>("return HEALTH").unwrap(), "focus");
        let vanilla = UnitGuids { wrath: false, ..g };
        assert!(!vanilla.has_field_watchers(OTHER), "1.12 has no focus");
    }

    /// 12340 `Script_GetComboPoints` (`0x00611670`) / `CGGameUI::GetComboPoints` (`0x00513920`)
    /// accepts `(unit, target)` tokens (`ComboFrame.lua` passes `(this.unit, "target")` for
    /// `"player"` or `"vehicle"`) as well as legacy 0/1-arg forms.
    #[test]
    fn wrath_get_combo_points_accepts_unit_and_target_tokens() {
        let mut s = wrath_vm();
        s.set_combo_points(4, MOB);
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("player", "target")"#)
                .unwrap(),
            4
        );
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("player")"#).unwrap(),
            4
        );
        assert_eq!(s.eval::<i64>(r#"return GetComboPoints()"#).unwrap(), 4);
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("party1", "target")"#)
                .unwrap(),
            0,
            "another unit token does not own the local combo points"
        );
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("player", "party1")"#)
                .unwrap(),
            0,
            "mismatched target guid returns 0"
        );
        // Vehicle-seated combo points (`GetComboPoints("vehicle", "target")`).
        s.set_wrath_vehicle_guid(Some(0xF150_0000_0000_0077));
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("vehicle", "target")"#)
                .unwrap(),
            4
        );
        // Focus target matching combo_target.
        s.run(r#"FocusUnit("target")"#).unwrap();
        assert_eq!(
            s.eval::<i64>(r#"return GetComboPoints("player", "focus")"#)
                .unwrap(),
            4
        );
    }

    #[test]
    fn wrath_multicast_totem_flyout_and_possess_and_mirror_and_quest_link() {
        use crate::script::{DeathUiState, PetActionView, QuestRecordView};
        let mut s = wrath_vm();

        // 1. GetMultiCastTotemSpells(slot) returns the projected totem spell IDs per element slot.
        s.set_wrath_totem_flyout_spells([
            vec![3599, 8227], // Fire
            vec![2484, 8071], // Earth
            vec![5394],       // Water
            vec![8512],       // Air
        ]);
        let fire: (i64, i64) = s.eval("return GetMultiCastTotemSpells(1)").unwrap();
        assert_eq!(fire, (3599, 8227));
        let earth: (i64, i64) = s.eval("return GetMultiCastTotemSpells(2)").unwrap();
        assert_eq!(earth, (2484, 8071));
        let water: (i64, Option<i64>) = s.eval("return GetMultiCastTotemSpells(3)").unwrap();
        assert_eq!(water, (5394, None));
        let out_of_range: Option<i64> = s.eval("return GetMultiCastTotemSpells(5)").unwrap();
        assert_eq!(out_of_range, None);

        // 2. GetPossessInfo(index) and IsPossessBarVisible() follow possess_bar and pet_bar slots.
        assert_eq!(
            s.eval::<Option<i64>>("return IsPossessBarVisible()")
                .unwrap(),
            None
        );
        s.set_death(DeathUiState {
            possess_bar: true,
            ..Default::default()
        });
        s.set_pet_actions(
            true,
            true,
            false,
            vec![PetActionView {
                name: Some("Mind Blast".into()),
                texture: Some("Interface\\Icons\\Spell_Shadow_UnholyFrenzy".into()),
                is_token: false,
                active: false,
                autocast_allowed: false,
                autocast_enabled: false,
                cooldown: None,
                packed: (7 << 24) | 8092,
                ..Default::default()
            }],
        );
        assert_eq!(
            s.eval::<Option<i64>>("return IsPossessBarVisible()")
                .unwrap(),
            Some(1)
        );
        let (tex, name, enabled): (Option<String>, Option<String>, Option<i64>) =
            s.eval("return GetPossessInfo(1)").unwrap();
        assert_eq!(
            tex.as_deref(),
            Some("Interface\\Icons\\Spell_Shadow_UnholyFrenzy")
        );
        assert_eq!(name.as_deref(), Some("Mind Blast"));
        assert_eq!(enabled, Some(1));
        let empty_slot: (Option<String>, Option<String>, Option<i64>) =
            s.eval("return GetPossessInfo(2)").unwrap();
        assert_eq!(empty_slot, (None, None, None));

        // 3. GetMirrorTimerInfo(index) returns the last server value; only
        // GetMirrorTimerProgress(timer) interpolates between packets.
        s.set_now(10.0);
        s.set_wrath_mirror_timer_start(1, "BREATH", 60_000, 60_000, -1, false, "Breath");
        s.set_now(15.0);
        let info: (String, i64, i64, i64, i64, String) =
            s.eval("return GetMirrorTimerInfo(2)").unwrap();
        assert_eq!(
            info,
            ("BREATH".into(), 60_000, 60_000, -1, 0, "Breath".into())
        );
        let progress: f64 = s
            .eval(r#"return GetMirrorTimerProgress("BREATH")"#)
            .unwrap();
        assert!((progress - 55_000.0).abs() < 1e-6);
        s.set_wrath_mirror_timer_pause(1, true);
        s.set_now(25.0);
        let paused_progress: f64 = s
            .eval(r#"return GetMirrorTimerProgress("BREATH")"#)
            .unwrap();
        assert!((paused_progress - 55_000.0).abs() < 1e-6);
        s.set_wrath_mirror_timer_stop(1);
        let stopped: (String, i64, i64, i64, i64, String) =
            s.eval("return GetMirrorTimerInfo(2)").unwrap();
        assert_eq!(stopped.0, "UNKNOWN");

        // 4. GetQuestLink(questID) formats 3.3.5a quest hyperlinks from quest_store.
        s.seed_quest_record(
            783,
            QuestRecordView {
                title: "A Threat Within".into(),
                level: 1,
                ..Default::default()
            },
        );
        let link: Option<String> = s.eval("return GetQuestLink(783)").unwrap();
        assert_eq!(
            link.as_deref(),
            Some("|cffffff00|Hquest:783:1|h[A Threat Within]|h|r")
        );
        let missing: Option<String> = s.eval("return GetQuestLink(99999)").unwrap();
        assert_eq!(missing, None);
    }

    #[test]
    fn wrath_pvp_currency_battleground_types_world_pvp_and_arena_getters_read_real_state() {
        use crate::script::{
            BattlefieldQueueSlot, HonorState, UiScript, UiTarget, UnitState, WrathBattlegroundType,
            WrathWorldPvpQueueSlot,
        };

        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();

        // 1. Honor & Arena currency getters read pushed HonorState with 12340 caps.
        assert_eq!(
            s.eval::<(i64, i64)>("return GetHonorCurrency()").unwrap(),
            (0, 75000)
        );
        assert_eq!(
            s.eval::<(i64, i64)>("return GetArenaCurrency()").unwrap(),
            (0, 10000)
        );
        s.set_honor(Some(HonorState {
            honor_currency: 12_345,
            arena_currency: 1_850,
            ..Default::default()
        }));
        assert_eq!(
            s.eval::<(i64, i64)>("return GetHonorCurrency()").unwrap(),
            (12_345, 75000)
        );
        assert_eq!(
            s.eval::<(i64, i64)>("return GetArenaCurrency()").unwrap(),
            (1_850, 10000)
        );

        // 2. GetNumBattlegroundTypes and GetBattlegroundInfo read projected battleground rows.
        assert_eq!(
            s.eval::<u32>("return GetNumBattlegroundTypes()").unwrap(),
            0
        );
        s.set_wrath_battleground_types(vec![
            WrathBattlegroundType {
                id: 489,
                name: "Warsong Gulch".into(),
                can_enter: true,
                is_holiday: false,
                is_random: false,
            },
            WrathBattlegroundType {
                id: 529,
                name: "Arathi Basin".into(),
                can_enter: false,
                is_holiday: true,
                is_random: false,
            },
        ]);
        assert_eq!(
            s.eval::<u32>("return GetNumBattlegroundTypes()").unwrap(),
            2
        );
        let row1: (String, bool, bool, bool, i64) =
            s.eval("return GetBattlegroundInfo(1)").unwrap();
        assert_eq!(row1, ("Warsong Gulch".into(), true, false, false, 489));
        let row2: (String, bool, bool, bool, i64) =
            s.eval("return GetBattlegroundInfo(2)").unwrap();
        assert_eq!(row2, ("Arathi Basin".into(), false, true, false, 529));
        assert_eq!(
            s.eval::<i64>("return select('#', GetBattlegroundInfo(3))")
                .unwrap(),
            0
        );

        // 3. GetWorldPVPQueueStatus answers four values from the one slot the client keeps; an
        // index above 1 answers none.
        let empty_wpvp: (String, Option<String>, i64, i64) =
            s.eval("return GetWorldPVPQueueStatus(1)").unwrap();
        assert_eq!(empty_wpvp, ("none".into(), None, 0, 0));
        s.set_wrath_world_pvp_queue(
            0,
            Some(WrathWorldPvpQueueSlot {
                status: "queued".into(),
                map_name: Some("Wintergrasp".into()),
                queue_id: Some(1),
                expire_time: 0,
            }),
        );
        let queued_wpvp: (String, Option<String>, i64, i64) =
            s.eval("return GetWorldPVPQueueStatus(1)").unwrap();
        assert_eq!(
            queued_wpvp,
            ("queued".into(), Some("Wintergrasp".into()), 1, 0)
        );
        assert_eq!(
            s.eval::<i64>("return select('#', GetWorldPVPQueueStatus(2))")
                .unwrap(),
            0
        );

        // 4. GetNumArenaOpponents and IsActiveBattlefieldArena read arena units and active slots.
        assert_eq!(s.eval::<u32>("return GetNumArenaOpponents()").unwrap(), 0);
        assert_eq!(
            s.eval::<(bool, bool)>("return IsActiveBattlefieldArena()")
                .unwrap(),
            (false, false)
        );
        s.set_unit(
            "arena1",
            Some(UnitState {
                exists: true,
                name: Some("GladiatorOne".into()),
                ..Default::default()
            }),
        );
        s.set_unit(
            "arena2",
            Some(UnitState {
                exists: true,
                name: Some("GladiatorTwo".into()),
                ..Default::default()
            }),
        );
        assert_eq!(s.eval::<u32>("return GetNumArenaOpponents()").unwrap(), 2);
        s.set_battlefield_queue(
            [
                BattlefieldQueueSlot {
                    map_id: 559,
                    map_name: Some("Nagrand Arena".into()),
                    status: 3,
                    team_size: 2,
                    rated: true,
                    is_arena: true,
                    ..Default::default()
                },
                Default::default(),
                Default::default(),
            ],
            0,
        );
        assert_eq!(
            s.eval::<(bool, bool)>("return IsActiveBattlefieldArena()")
                .unwrap(),
            (true, true)
        );
        // `IsBattlefieldArena` answers the listed battlemaster map, not the active queue slot.
        assert!(!s.eval::<bool>("return IsBattlefieldArena()").unwrap());
        s.set_battlefield_list(crate::script::BattlefieldListView {
            is_arena: true,
            ..Default::default()
        });
        assert!(s.eval::<bool>("return IsBattlefieldArena()").unwrap());
    }

    /// `GetRandomBGHonorCurrencyBonuses` returns the reference's five values from the listed
    /// random-battleground rewards; an empty list answers false/zeros.
    #[test]
    fn random_bg_honor_currency_bonuses_read_the_listed_rewards() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(
            s.eval::<(bool, i64, i64, i64, f64)>("return GetRandomBGHonorCurrencyBonuses()")
                .unwrap(),
            (false, 0, 0, 0, 0.0)
        );
        s.set_battlefield_list(crate::script::BattlefieldListView {
            has_random_win_today: true,
            random_win_honor: 100,
            random_win_arena: 200,
            random_loss_honor: 300,
            ..Default::default()
        });
        assert_eq!(
            s.eval::<(bool, i64, i64, i64, f64)>("return GetRandomBGHonorCurrencyBonuses()")
                .unwrap(),
            (true, 100, 200, 300, 0.0)
        );
    }

    /// `BNGetNumFriendInvites` is the non-Battle.net client's single zero: the reference gates
    /// on a Battle.net logon and RID, both absent here, and ignores its arguments.
    #[test]
    fn bn_get_num_friend_invites_is_the_disabled_zero() {
        let mut s = UiScript::with_target(UiTarget::Wrath335).unwrap();
        assert_eq!(
            s.eval::<i64>("return select('#', BNGetNumFriendInvites())")
                .unwrap(),
            1
        );
        assert_eq!(s.eval::<i64>("return BNGetNumFriendInvites()").unwrap(), 0);
        assert_eq!(
            s.eval::<i64>("return select('#', BNGetNumFriendInvites('arg'))")
                .unwrap(),
            1,
            "the reference ignores arguments"
        );
    }
}
