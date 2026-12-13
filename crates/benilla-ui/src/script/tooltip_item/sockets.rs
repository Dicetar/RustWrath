//! The 3.3.5a builder's gem lines (`AddItemSocketLines`, `AddItemStaticSocketLines` and
//! `AddItemGemLines` in `Tooltip.cpp`) and the three setters of the socketing window.
//!
//! Not drawn: the activation condition of a meta gem (`SpellItemEnchantmentCondition.dbc` is not
//! loaded), so a meta gem's line is white whether or not its gems are worn.

use mlua::{Lua, Table, Value};

use super::build::{build_item, live_object, ItemBuild};
use super::names::{GRAY, GREEN, RED, WHITE};
use super::render::ItemInstance;
use crate::script::binding_abi;
use crate::script::item_socketing::{self as session, Mark, COLOR_NAMES};
use crate::script::object::frame_handle_of;
use crate::script::tooltip::{add_texture, append_line};
use crate::script::{ItemTemplateView, Model};
use crate::strings::{fill, global, Arg};

/// One line, with the gem or socket icon beside it.
pub(super) struct SocketLine {
    text: String,
    color: [f32; 4],
    icon: Option<String>,
}

/// What the sockets of an item add to its tooltip.
#[derive(Default)]
pub(super) struct SocketLines {
    pub(super) lines: Vec<SocketLine>,
    /// The socket bonus, or nothing.
    pub(super) bonus: Vec<SocketLine>,
    /// What a gem item gives.
    pub(super) gem: Option<String>,
    pub(super) destroyed: bool,
    pub(super) socketable: bool,
    /// Enchant slots 2 to 6 whose own line the ones above take the place of.
    replaced: [bool; 5],
}

impl SocketLines {
    /// Whether the enchant in `slot` draws no line of its own.
    pub(super) fn replaces(&self, slot: u8) -> bool {
        slot.checked_sub(2)
            .and_then(|i| self.replaced.get(usize::from(i)))
            .is_some_and(|&replaced| replaced)
    }
}

/// Add `lines`, each with its icon.
pub(super) fn draw(lua: &Lua, this: &Table, lines: &[SocketLine]) -> mlua::Result<()> {
    for line in lines {
        append_line(lua, this, (line.text.clone(), line.color), None, false)?;
        if line.icon.is_some() {
            add_texture(lua, this, line.icon.clone(), (0.0, 1.0, 0.0, 1.0))?;
        }
    }
    Ok(())
}

/// The line of an empty socket: its first colour's, or the colourless one.
fn empty_socket(lua: &Lua, color: u32) -> Option<SocketLine> {
    const ART: &str = "Interface\\ItemSocketingFrame\\UI-EmptySocket";
    let name = COLOR_NAMES
        .iter()
        .enumerate()
        .find(|(bit, _)| color & (1u32 << *bit) != 0)
        .map(|(_, name)| *name);
    let (key, icon) = match name {
        Some(name) => (
            format!("EMPTY_SOCKET_{}", name.to_ascii_uppercase()),
            format!("{ART}-{name}.blp"),
        ),
        None => ("EMPTY_SOCKET_NO_COLOR".to_string(), format!("{ART}.blp")),
    };
    Some(SocketLine {
        text: global(lua, &key)?,
        color: GRAY,
        icon: Some(icon),
    })
}

fn enchant_name(lua: &Lua, enchant: i32) -> Option<String> {
    lua.app_data_ref::<Model>()
        .expect("model app_data")
        .enchant_names
        .get(&enchant.unsigned_abs())
        .cloned()
}

/// The gem lines of `build`, `None` on a client or for an item with no socket facts.
pub(super) fn lines_of(
    lua: &Lua,
    v: &ItemTemplateView,
    build: &ItemBuild,
    mark: Option<Mark>,
) -> Option<SocketLines> {
    let inst = build.inst.as_ref();
    let object = inst.filter(|i| i.object);
    let guid = object.map_or(0, |i| i.guid);
    let destroyed = mark == Some(Mark::Destroyed);
    let preview = mark == Some(Mark::Preview);
    let view = session::view(lua, build.item_id, guid, build.source_link.as_deref());
    let Some(view) = view else {
        return destroyed.then(|| SocketLines {
            destroyed,
            ..Default::default()
        });
    };
    let mut out = SocketLines {
        destroyed,
        socketable: object.is_some() && !preview && view.count > 0,
        ..Default::default()
    };
    if view.template.gem != 0 && !preview {
        out.gem = enchant_name(lua, session::gem_enchant(lua, view.template.gem));
    }
    if inst.is_some_and(ItemInstance::wrapped) {
        return Some(out);
    }
    // A source that shows enchants without their ids keeps its own lines.
    let unnamed = inst.is_some_and(|i| i.enchants.iter().any(|e| (2..7).contains(&e.slot)));
    let enchants = match view.enchants {
        Some(enchants) => enchants,
        None if unnamed => return Some(out),
        None => [0; 5],
    };
    let template = view.template;
    let bonus = i32::try_from(template.bonus).unwrap_or(0);
    let bonus_held = bonus != 0 && enchants[3] == bonus;
    out.replaced = [true, true, true, bonus_held, true];
    let level = lua
        .app_data_ref::<Model>()
        .expect("model app_data")
        .player_req
        .level;
    let mut all_match = true;
    for socket in 0..3 {
        let color = template.colors[socket];
        let mut enchant = enchants[socket];
        if preview {
            match session::placed_gem(lua, socket) {
                Some((_, gives)) if gives != 0 => enchant = gives,
                _ => all_match &= enchant != 0 || color == 0,
            }
        }
        if enchant == 0 {
            if socket as u32 >= view.count || preview {
                continue;
            }
            all_match &= color == 0;
            out.lines.extend(empty_socket(lua, color));
            continue;
        }
        if enchant == bonus {
            continue;
        }
        // The app's own line carries the level the enchant asks for.
        let shown = inst.filter(|_| enchant == enchants[socket]).and_then(|i| {
            i.enchants
                .iter()
                .find(|e| usize::from(e.slot) == socket + 2)
        });
        let Some(text) = shown
            .map(|e| e.name.clone())
            .or_else(|| enchant_name(lua, enchant))
        else {
            continue;
        };
        let min_level = shown.map_or(0, |e| e.min_level);
        let short = min_level > level;
        let gem = session::gem_item(lua, enchant);
        // A gem not cached asks, and its answer rebuilds the tooltip.
        let icon = (gem != 0)
            .then(|| super::view_of(lua, gem))
            .flatten()
            .and_then(|gem_view| {
                all_match &= session::gem_matches(lua, build.item_id, gem, socket);
                gem_view.icon
            });
        out.lines.push(SocketLine {
            text,
            color: if short { RED } else { WHITE },
            icon,
        });
        if let Some(t) = global(lua, "ENCHANT_ITEM_REQ_LEVEL").filter(|_| short) {
            out.lines.push(SocketLine {
                text: fill(&t, &[Arg::D(min_level.into())]),
                color: RED,
                icon: None,
            });
        }
    }
    if let Some(name) = enchant_name(lua, bonus).filter(|_| bonus != 0) {
        if let Some(t) = global(lua, "ITEM_SOCKET_BONUS") {
            out.bonus.push(SocketLine {
                text: fill(&t, &[Arg::S(&name)]),
                color: if all_match { GREEN } else { GRAY },
                icon: None,
            });
        }
    }
    Some(out)
}

/// `socketPreview`: the item without its binding, lock, durability, requirements other than the
/// level, set, cooldown, maker and hints.
pub(super) fn preview(
    v: &ItemTemplateView,
    inst: Option<ItemInstance>,
) -> (ItemTemplateView, ItemInstance) {
    let inst = inst.unwrap_or_default();
    let view = ItemTemplateView {
        flags: 0,
        bonding: 0,
        max_count: 0,
        start_quest: 0,
        lock_id: 0,
        page_text: 0,
        allowable_class: -1,
        allowable_race: -1,
        required_skill: 0,
        required_skill_name: None,
        required_spell: 0,
        required_spell_name: None,
        required_honor_rank: 0,
        required_city_rank: 0,
        required_rep_line: None,
        item_set: 0,
        area: 0,
        area_name: None,
        map: 0,
        map_name: None,
        ..v.clone()
    };
    let inst = ItemInstance {
        name: inst.name,
        enchants: inst.enchants,
        ..Default::default()
    };
    (view, inst)
}

/// Show the held item object `guid`.
fn show_held(lua: &Lua, this: &Table, guid: u64, mark: Option<Mark>) -> mlua::Result<()> {
    let h = frame_handle_of(lua, this)?;
    let held = live_object(&lua.app_data_ref::<Model>().expect("model app_data"), guid);
    let Some(held) = held else {
        return Ok(());
    };
    session::mark_next(lua, mark);
    build_item(
        lua,
        this,
        h,
        ItemBuild {
            source_link: held.source_link,
            inst: Some(held.inst),
            ..ItemBuild::new(held.item_id)
        },
    )
    .map(|_| ())
}

/// The socketing window's setters (`Tooltip_Scripts.cpp`). Each leaves the tooltip as it is when
/// there is nothing to show.
pub(super) fn install_methods(lua: &Lua, m: &Table) -> mlua::Result<()> {
    // SetSocketedItem(): the open item as the placed gems would leave it.
    m.set(
        "SetSocketedItem",
        lua.create_function(|lua, this: Table| match session::open_item(lua) {
            Some((guid, _)) => show_held(lua, &this, guid, Some(Mark::Preview)),
            None => Ok(()),
        })?,
    )?;
    // SetSocketGem(index): the gem placed there.
    m.set(
        "SetSocketGem",
        lua.create_function(|lua, (this, index): (Table, Value)| {
            let index = binding_abi::method_number(lua, &this, index, "SetSocketGem(index)")?;
            let socket = (binding_abi::ftol(index) as usize).wrapping_sub(1);
            match session::placed_guid(lua, socket) {
                Some(guid) => show_held(lua, &this, guid, None),
                None => Ok(()),
            }
        })?,
    )?;
    // SetExistingSocketGem(index[, toDestroy]): the gem already there, gray when the placed one is
    // to take its place. Its usage line names the other method, as in the reference.
    m.set(
        "SetExistingSocketGem",
        lua.create_function(|lua, (this, index, destroy): (Table, Value, Value)| {
            let usage = "SetSocketGem(index, [toDestroy])";
            let index = binding_abi::method_number(lua, &this, index, usage)?;
            let socket = (binding_abi::ftol(index) as usize).wrapping_sub(1);
            let destroy = !matches!(destroy, Value::Nil | Value::Boolean(false));
            let Some(gem) = session::existing_gem(lua, socket) else {
                return Ok(());
            };
            let h = frame_handle_of(lua, &this)?;
            session::mark_next(lua, destroy.then_some(Mark::Destroyed));
            build_item(lua, &this, h, ItemBuild::new(gem)).map(|_| ())
        })?,
    )
}
