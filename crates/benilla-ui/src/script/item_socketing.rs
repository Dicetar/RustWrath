//! The 3.3.5a gem socketing session (`CGItemSocketInfo`, `ItemSocketInfo.cpp`): the item whose
//! sockets are open, the gems placed in them and not yet sent, and the natives of
//! `Blizzard_ItemSocketingUI`.
//!
//! The state and the facts it reads are app data beside [`super::Model`], so a live patch adds them
//! at the next `/reload` without moving a field of a running VM; every read takes their absence for
//! an empty store. The app pushes the facts: each template's sockets with its item template, the
//! gem columns of `SpellItemEnchantment.dbc` and `GemProperties.dbc` once per VM, and the socket
//! enchants of the item objects it holds each frame ([`super::UiScript::set_own_item_sockets`]).
//!
//! The server's `SMSG_SOCKET_GEMS_RESULT` (`0x50B`) is not read: it repeats the enchants the item
//! object's own update carries.

use std::collections::HashMap;

use mlua::{Lua, MultiValue, Value};

use super::binding_abi::{self, flag};
use super::cursor::{self, CursorItem, CursorPayload};
use super::tick::verb;
use super::{Model, UiScript};
use crate::widget::FrameHandle;

/// `CMSG_SOCKET_GEMS` (`WoW/Source/Net/Types.h`).
const CMSG_SOCKET_GEMS: u16 = 0x347;

/// The bit of a socket's and a gem's colours that a meta gem and its socket must share.
const META: u32 = 1;

/// The colour names by bit (`s_socketColorNames`).
pub(super) const COLOR_NAMES: [&str; 4] = ["Meta", "Red", "Yellow", "Blue"];

/// What an item template says of sockets and gems.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemSockets {
    /// Each socket's colour bits, 0 for no socket.
    pub colors: [u32; 3],
    /// The enchant matching gems grant.
    pub bonus: u32,
    /// The `GemProperties.dbc` row of a gem, 0 for any other item.
    pub gem: u32,
}

/// A `SpellItemEnchantment.dbc` row's socket columns.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GemEnchant {
    /// The gem item that gives the enchant.
    pub gem_item: u32,
    /// The colourless sockets the enchant adds (effect 8).
    pub prismatic: u32,
}

/// A `GemProperties.dbc` row.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GemKind {
    pub enchant: i32,
    /// The socket colours the gem matches.
    pub colors: u32,
}

/// The fields of an item object the socketing window reads.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct OwnItemSockets {
    pub guid: u64,
    pub item_id: u32,
    /// Enchant slots 2 to 6: the three gems, the socket bonus and the extra socket.
    pub enchants: [i32; 5],
    /// `ITEM_FIELD_FLAGS`.
    pub flags: u32,
    /// One of its enchants soulbinds it.
    pub binding_enchant: bool,
    /// `ITEM_FIELD_CREATE_PLAYED_TIME`.
    pub created_played: u32,
}

/// How a tooltip shows an item for this window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Mark {
    /// `SetSocketedItem`: the open item with the placed gems in it.
    Preview,
    /// `SetExistingSocketGem(index, 1)`: a gem about to be destroyed, in gray.
    Destroyed,
}

#[derive(Default)]
struct Sockets {
    templates: HashMap<u32, ItemSockets>,
    enchants: HashMap<u32, GemEnchant>,
    gems: HashMap<u32, GemKind>,
    own: Vec<OwnItemSockets>,
    /// The open item's guid and entry (`m_socketItem`).
    item: Option<(u64, u32)>,
    /// The gems placed and not sent (`m_gemItems`).
    placed: [Option<CursorItem>; 3],
    /// Gem templates the window asked for and waits on.
    awaited: Vec<u32>,
    next_mark: Option<Mark>,
    marks: HashMap<FrameHandle, Mark>,
}

impl Sockets {
    fn own(&self, guid: u64) -> Option<&OwnItemSockets> {
        self.own.iter().find(|item| guid != 0 && item.guid == guid)
    }

    /// The gem item an enchant id stands for, 0 for none.
    fn gem_item(&self, enchant: i32) -> u32 {
        u32::try_from(enchant)
            .ok()
            .and_then(|id| self.enchants.get(&id))
            .map_or(0, |row| row.gem_item)
    }

    /// `CGItem_C::GetNumSockets`: the template's coloured sockets and the extra ones `prismatic`,
    /// the enchant in slot 6, adds.
    fn count(&self, item_id: u32, prismatic: i32) -> u32 {
        let colored = self
            .templates
            .get(&item_id)
            .map_or(0, |t| t.colors.iter().filter(|&&c| c != 0).count() as u32);
        let extra = self
            .enchants
            .get(&prismatic.unsigned_abs())
            .map_or(0, |row| row.prismatic);
        colored + extra
    }

    /// `GemMatchesSocket` (`0x5C48D0`).
    fn matches(&self, item_id: u32, gem_id: u32, socket: usize) -> bool {
        let (Some(item), Some(gem)) = (self.templates.get(&item_id), self.templates.get(&gem_id))
        else {
            return false;
        };
        let color = item.colors.get(socket).copied().unwrap_or(0);
        color == 0
            || self
                .gems
                .get(&gem.gem)
                .is_some_and(|kind| kind.colors & color & 0xF != 0)
    }

    /// The gem entry already in the open item's socket, 0 for none.
    fn existing(&self, socket: usize) -> u32 {
        self.item
            .and_then(|(guid, _)| self.own(guid))
            .filter(|_| socket < 3)
            .map_or(0, |own| self.gem_item(own.enchants[socket]))
    }

    fn placed(&self, socket: usize) -> Option<&CursorItem> {
        self.placed.get(socket)?.as_ref()
    }
}

fn read<R: Default>(lua: &Lua, read: impl FnOnce(&Sockets) -> R) -> R {
    lua.app_data_ref::<Sockets>()
        .map_or_else(R::default, |sockets| read(&sockets))
}

fn write<R: Default>(lua: &Lua, write: impl FnOnce(&mut Sockets) -> R) -> R {
    lua.app_data_mut::<Sockets>()
        .map_or_else(R::default, |mut sockets| write(&mut sockets))
}

fn raise_update(lua: &Lua) {
    verb(lua, |model| model.raise("SOCKET_INFO_UPDATE", Vec::new()));
}

// ---------------------------------------------------------------------------------------------
// What the tooltips read
// ---------------------------------------------------------------------------------------------

/// The socket facts of one item as its tooltip shows them.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) struct SocketView {
    pub(super) template: ItemSockets,
    /// The sockets the item has.
    pub(super) count: u32,
    /// Enchant slots 2 to 6, `None` when the source names none of its enchants.
    pub(super) enchants: Option<[i32; 5]>,
}

/// The sockets of the item `item_id`: an object's enchants by `guid`, else those its link names.
pub(super) fn view(lua: &Lua, item_id: u32, guid: u64, link: Option<&str>) -> Option<SocketView> {
    let linked = link
        .and_then(super::item_stats::wrath::ItemLink::parse)
        .map(|link| {
            let gem = |i: usize| i32::try_from(link.gems[i]).unwrap_or(0);
            [gem(0), gem(1), gem(2), 0, 0]
        });
    read(lua, |sockets| {
        let template = sockets.templates.get(&item_id).copied()?;
        let enchants = sockets.own(guid).map(|own| own.enchants).or(linked);
        Some(SocketView {
            template,
            count: sockets.count(item_id, enchants.map_or(0, |e| e[4])),
            enchants,
        })
    })
}

/// The gem placed in `socket` of the open item: its entry and the enchant it would give.
pub(super) fn placed_gem(lua: &Lua, socket: usize) -> Option<(u32, i32)> {
    read(lua, |sockets| {
        let gem = sockets.placed(socket)?.item_id;
        let kind = sockets.templates.get(&gem)?.gem;
        Some((gem, sockets.gems.get(&kind).map_or(0, |kind| kind.enchant)))
    })
}

/// The gem item behind an enchant id, 0 for none.
pub(super) fn gem_item(lua: &Lua, enchant: i32) -> u32 {
    read(lua, |sockets| {
        sockets
            .enchants
            .get(&enchant.unsigned_abs())
            .map_or(0, |row| row.gem_item)
    })
}

pub(super) fn gem_matches(lua: &Lua, item_id: u32, gem_id: u32, socket: usize) -> bool {
    read(lua, |sockets| sockets.matches(item_id, gem_id, socket))
}

/// The enchant a gem of the `GemProperties.dbc` row `kind` gives, 0 for none.
pub(super) fn gem_enchant(lua: &Lua, kind: u32) -> i32 {
    read(lua, |sockets| {
        sockets.gems.get(&kind).map_or(0, |kind| kind.enchant)
    })
}

/// The open item's guid and entry.
pub(super) fn open_item(lua: &Lua) -> Option<(u64, u32)> {
    read(lua, |sockets| sockets.item)
}

/// The guid of the gem placed in `socket`.
pub(super) fn placed_guid(lua: &Lua, socket: usize) -> Option<u64> {
    read(lua, |sockets| Some(sockets.placed(socket)?.guid))
}

/// The gem entry already in the open item's `socket`.
pub(super) fn existing_gem(lua: &Lua, socket: usize) -> Option<u32> {
    read(lua, |sockets| Some(sockets.existing(socket))).filter(|&gem| gem != 0)
}

/// The next tooltip build shows its item as `mark`.
pub(super) fn mark_next(lua: &Lua, mark: Option<Mark>) {
    write(lua, |sockets| sockets.next_mark = mark);
}

/// The mark of the build that starts on `tip`. It stays with the tooltip until the next build, for
/// [`keep_mark`]; a build no one marked has none.
pub(super) fn take_mark(lua: &Lua, tip: FrameHandle) -> Option<Mark> {
    write(lua, |sockets| {
        let mark = sockets.next_mark.take();
        match mark {
            Some(mark) => sockets.marks.insert(tip, mark),
            None => sockets.marks.remove(&tip),
        };
        mark
    })
}

/// The rebuild of `tip` shows its item as the last build did.
pub(super) fn keep_mark(lua: &Lua, tip: FrameHandle) {
    write(lua, |sockets| {
        sockets.next_mark = sockets.marks.get(&tip).copied();
    });
}

// ---------------------------------------------------------------------------------------------
// The session
// ---------------------------------------------------------------------------------------------

/// `CGItemSocketInfo::SetItem` (`0x5C4680`): the old item and its placed gems unlock, then `item`
/// opens and locks, or the window closes.
fn set_item(lua: &Lua, item: Option<(u64, u32)>) {
    let known = item.filter(|&(guid, entry)| {
        let cached = lua
            .app_data_ref::<Model>()
            .expect("model app_data")
            .item_templates
            .contains_key(&entry);
        guid != 0 && cached && read(lua, |sockets| sockets.templates.contains_key(&entry))
    });
    let held: Vec<u64> = write(lua, |sockets| {
        sockets.awaited.clear();
        let item = std::mem::replace(&mut sockets.item, known);
        item.map(|(guid, _)| guid)
            .into_iter()
            .chain(
                std::mem::take(&mut sockets.placed)
                    .into_iter()
                    .flatten()
                    .map(|gem| gem.guid),
            )
            .collect()
    });
    verb(lua, |model| {
        for guid in held {
            cursor::unlock_item(model, guid);
        }
        match known {
            Some((guid, _)) => {
                cursor::lock_item(model, guid);
                model.raise("SOCKET_INFO_UPDATE", Vec::new());
            }
            None => model.raise("SOCKET_INFO_CLOSE", Vec::new()),
        }
    });
}

/// Open the item `guid` if it is not locked and has a socket.
fn open(lua: &Lua, guid: u64, item_id: u32) {
    let locked = cursor::item_locked(&lua.app_data_ref::<Model>().expect("model app_data"), guid);
    let count = view(lua, item_id, guid, None).map_or(0, |view| view.count);
    if guid != 0 && !locked && count > 0 {
        set_item(lua, Some((guid, item_id)));
    }
}

/// `CGItemSocketInfo::SetGem` (`0x5C4780`): whether `gem` went into the socket, or `None` emptied
/// it. A meta gem fits a meta socket and no other.
fn set_gem(lua: &Lua, socket: usize, gem: Option<CursorItem>) -> mlua::Result<bool> {
    /// `SetGem`'s refusals.
    enum Refused {
        Silently,
        For(&'static str),
    }
    let placed = write(lua, |sockets| {
        let Some((_, item_id)) = sockets.item.filter(|_| socket < 3) else {
            return Some(Refused::Silently);
        };
        if let Some(gem) = &gem {
            let kind = sockets.templates.get(&gem.item_id).map_or(0, |t| t.gem);
            if kind == 0 {
                return Some(Refused::Silently);
            }
            let color = sockets
                .templates
                .get(&item_id)
                .map_or(0, |t| t.colors[socket]);
            let fits = sockets
                .gems
                .get(&kind)
                .is_none_or(|kind| kind.colors & META == color & META);
            if !fits {
                return Some(Refused::For(match color & META {
                    0 => "ERR_SOCKETING_META_GEM_ONLY_IN_METASLOT",
                    _ => "ERR_SOCKETING_REQUIRES_META_GEM",
                }));
            }
        }
        sockets.placed[socket] = gem;
        None
    });
    match placed {
        None => {
            raise_update(lua);
            Ok(true)
        }
        Some(Refused::Silently) => Ok(false),
        Some(Refused::For(key)) => {
            super::calls::display_error(lua, key)?;
            Ok(false)
        }
    }
}

/// `ClickSocketButton` (`0x5C4DC0`): the cursor's item and the placed gem change places. Both keep
/// their locks.
fn click(lua: &Lua, socket: usize) -> mlua::Result<()> {
    if lua.app_data_ref::<Sockets>().is_none() {
        return Ok(());
    }
    let held = match &lua.app_data_ref::<Model>().expect("model app_data").cursor {
        Some(CursorPayload::Item(item)) => Some(item.clone()),
        _ => None,
    };
    let old = read(lua, |sockets| sockets.placed(socket).cloned());
    if set_gem(lua, socket, held)? {
        cursor::set_cursor(lua, false, |_| old.map(CursorPayload::Item));
    }
    Ok(())
}

/// `CGItemSocketInfo::Accept` (`0x5C4FF0`): the item's guid and the three placed gems', sent when
/// there is one. The window stays; the item's update redraws it.
fn accept(lua: &Lua) {
    let body = read(lua, |sockets| {
        let (item, _) = sockets.item?;
        sockets.placed.iter().any(Option::is_some).then(|| {
            let gems = sockets
                .placed
                .iter()
                .map(|g| g.as_ref().map_or(0, |g| g.guid));
            std::iter::once(item)
                .chain(gems)
                .flat_map(u64::to_le_bytes)
                .collect::<Vec<u8>>()
        })
    });
    if let Some(body) = body {
        super::wrath_outbox::send(lua, CMSG_SOCKET_GEMS, body);
    }
}

/// `IsSocketItemRefundable` (`0x5C50E0`): the vendor still takes it back, and no enchant spoiled
/// that.
fn refundable(lua: &Lua) -> bool {
    let Some((guid, _)) = open_item(lua) else {
        return false;
    };
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    let enchanted = super::tooltip_item::build::live_object(&model, guid)
        .is_some_and(|held| !held.inst.enchants.is_empty());
    !enchanted
        && model
            .wrath_item_refunds
            .get(&guid)
            .is_some_and(|receipt| super::container::refund_time_left(&model, receipt) > 0)
}

/// `IsSocketItemBoundTradeable` (`0x5C4970`): soulbound by its pickup alone, and still inside the
/// two played hours in which it may be traded.
fn bound_tradeable(lua: &Lua) -> bool {
    const SOULBOUND: u32 = 0x1;
    const BOP_TRADEABLE: u32 = 0x100;
    let Some(own) = read(lua, |sockets| sockets.own(sockets.item?.0).copied()) else {
        return false;
    };
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    let left = i64::from(own.created_played) + 7200 - super::container::played_time(&model);
    own.flags & SOULBOUND != 0 && own.flags & BOP_TRADEABLE != 0 && !own.binding_enchant && left > 0
}

impl UiScript {
    /// Push a template's sockets, ahead of the template itself ([`UiScript::set_item_template`]).
    pub fn set_item_sockets(&mut self, item_id: u32, sockets: ItemSockets) {
        write(&self.lua, |held| {
            held.templates.insert(item_id, sockets);
        });
    }

    /// Push the gem columns of `SpellItemEnchantment.dbc` and the rows of `GemProperties.dbc`.
    pub fn set_gem_tables(
        &mut self,
        enchants: HashMap<u32, GemEnchant>,
        gems: HashMap<u32, GemKind>,
    ) {
        write(&self.lua, |held| {
            held.enchants = enchants;
            held.gems = gems;
        });
    }

    /// Push the item objects the player holds, each frame, and tell the open window what moved:
    /// `UpdateItem` (`0x5C4EF0`) and `RemoveItem` (`0x5C4F40`), and the arrival of a gem template
    /// it waits for (`EnchantItemCacheCallback`, `0x5C44D0`).
    pub fn set_own_item_sockets(&mut self, items: Vec<OwnItemSockets>) {
        let arrived = read(&self.lua, |held| held.awaited.clone())
            .into_iter()
            .any(|id| self.model_ref().item_templates.contains_key(&id));
        if read(&self.lua, |held| held.own != items) {
            // The natives read the record cache, which here holds only what the VM asked for.
            let mut model = self.model_mut();
            let model = &mut *model;
            let uncached = items
                .iter()
                .map(|item| item.item_id)
                .filter(|id| *id != 0 && !model.item_templates.contains_key(id));
            model.item_stat_asks.extend(uncached);
        }
        let (gone, changed) = write(&self.lua, |held| {
            let mut changed = arrived;
            if arrived {
                held.awaited.clear();
            }
            if held.own == items {
                return (false, changed);
            }
            let before = std::mem::replace(&mut held.own, items);
            let Some((guid, _)) = held.item else {
                return (false, false);
            };
            let had = |guid: u64| before.iter().find(|item| item.guid == guid);
            let now = held.own(guid).copied();
            if now.is_none() && had(guid).is_some() {
                return (true, false);
            }
            changed |= now.as_ref() != had(guid);
            for socket in 0..3 {
                let lost = held
                    .placed(socket)
                    .is_some_and(|gem| had(gem.guid).is_some() && held.own(gem.guid).is_none());
                if lost {
                    held.placed[socket] = None;
                    changed = true;
                }
            }
            (false, changed)
        });
        if gone {
            set_item(&self.lua, None);
        } else if changed {
            raise_update(&self.lua);
        }
    }

    /// `CGItemSocketInfo::LeaveWorld` (`0x5C4EE0`).
    pub fn close_item_socketing(&mut self) {
        if self.lua.app_data_ref::<Sockets>().is_some() {
            set_item(&self.lua, None);
        }
    }
}

// ---------------------------------------------------------------------------------------------
// The natives
// ---------------------------------------------------------------------------------------------

/// A 1-based socket argument as a 0-based one; anything past the third is no socket.
fn socket_arg(lua: &Lua, index: Value, usage: &'static str) -> mlua::Result<usize> {
    Ok(binding_abi::index_arg(lua, index, usage)?.wrapping_sub(1))
}

/// A gem's `(name, icon, matches)`, three nils for none or one whose template is on its way.
fn gem_info(lua: &Lua, gem: Option<u32>, socket: usize) -> mlua::Result<MultiValue> {
    let view = gem.and_then(|gem| {
        let mut model = lua.app_data_mut::<Model>().expect("model app_data");
        let view = model
            .item_templates
            .get(&gem)
            .map(|t| (gem, t.name.clone(), t.icon.clone()));
        if view.is_none() {
            model.item_stat_asks.insert(gem);
            write(lua, |sockets| {
                if !sockets.awaited.contains(&gem) {
                    sockets.awaited.push(gem);
                }
            });
        }
        view
    });
    let Some((gem, name, icon)) = view else {
        return Ok(binding_abi::tuple(&[None, None, None]));
    };
    let matches = open_item(lua).is_some_and(|(_, item)| gem_matches(lua, item, gem, socket));
    Ok(MultiValue::from_vec(vec![
        Value::String(lua.create_string(name)?),
        match icon {
            Some(icon) => Value::String(lua.create_string(icon)?),
            None => Value::Nil,
        },
        flag(matches),
    ]))
}

/// The gem items in an item's sockets, nil for an empty one.
fn gems_of(lua: &Lua, guid: u64, item_id: u32, link: Option<&str>) -> MultiValue {
    let enchants = view(lua, item_id, guid, link)
        .and_then(|view| view.enchants)
        .unwrap_or_default();
    let gem = |i: usize| match gem_item(lua, enchants[i].max(0)) {
        0 => None,
        gem => Some(i64::from(gem)),
    };
    binding_abi::tuple(&[gem(0), gem(1), gem(2)])
}

/// The player's item at the inventory slot `slot`: guid, entry and link. `None` for an empty slot
/// and for the ammo slot.
fn worn(lua: &Lua, slot: i32) -> Option<(u64, u32, Option<String>)> {
    let slot = usize::try_from(slot).ok()? + 1;
    let model = lua.app_data_ref::<Model>().expect("model app_data");
    let item = model.inv_slot("player", slot)?;
    Some((item.guid, item.item_id, item.link))
}

/// Seat the stores and register the natives, for the 3.3.5a VM alone.
pub(super) fn install(lua: &Lua) -> mlua::Result<()> {
    lua.set_app_data(Sockets::default());
    install_window(lua)?;
    install_entries(lua)
}

/// The window's own natives (`ItemSocketInfo_Scripts.cpp`, `GameUI_Scripts.cpp`).
fn install_window(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // GetNumSockets(), 0 with no item.
    g.set(
        "GetNumSockets",
        lua.create_function(|lua, ()| {
            Ok(open_item(lua)
                .and_then(|(guid, entry)| view(lua, entry, guid, None))
                .map_or(0, |view| view.count))
        })?,
    )?;
    // GetSocketTypes(index) (`0x5C4550`): every colour of the socket by name, "Socket" for none.
    g.set(
        "GetSocketTypes",
        lua.create_function(|lua, index: Value| {
            let socket = socket_arg(lua, index, "Usage: GetSocketType(index)")?;
            let color = open_item(lua)
                .and_then(|(guid, entry)| view(lua, entry, guid, None))
                .and_then(|view| view.template.colors.get(socket).copied());
            let Some(color) = color else {
                return Ok(MultiValue::new());
            };
            let mut names: Vec<&str> = COLOR_NAMES
                .iter()
                .enumerate()
                .filter(|(bit, _)| color & (1u32 << *bit) != 0)
                .map(|(_, &name)| name)
                .collect();
            if names.is_empty() {
                names.push("Socket");
            }
            names
                .into_iter()
                .map(|name| lua.create_string(name).map(Value::String))
                .collect()
        })?,
    )?;
    // GetSocketItemInfo() -> name, icon, quality (`0x5C49D0`).
    g.set(
        "GetSocketItemInfo",
        lua.create_function(|lua, ()| {
            let item = open_item(lua).and_then(|(_, entry)| {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                model.item_templates.get(&entry).map(|t| {
                    let quality = match t.inventory_type {
                        0 => -1,
                        _ => i64::from(t.quality),
                    };
                    (Some(t.name.clone()), t.icon.clone(), quality)
                })
            });
            Ok(item.unwrap_or((None, None, 0)))
        })?,
    )?;
    g.set(
        "GetSocketItemRefundable",
        lua.create_function(|lua, ()| Ok(flag(refundable(lua))))?,
    )?;
    g.set(
        "GetSocketItemBoundTradeable",
        lua.create_function(|lua, ()| Ok(flag(bound_tradeable(lua))))?,
    )?;
    // GetNewSocketInfo(index) and GetExistingSocketInfo(index) -> name, icon, matches.
    g.set(
        "GetNewSocketInfo",
        lua.create_function(|lua, index: Value| {
            let socket = socket_arg(lua, index, "Usage: GetNewSocketInfo(index)")?;
            let gem = read(lua, |sockets| Some(sockets.placed(socket)?.item_id));
            gem_info(lua, gem, socket)
        })?,
    )?;
    g.set(
        "GetExistingSocketInfo",
        lua.create_function(|lua, index: Value| {
            let socket = socket_arg(lua, index, "Usage: GetExistingSocketInfo(index)")?;
            gem_info(lua, existing_gem(lua, socket), socket)
        })?,
    )?;
    g.set(
        "GetNewSocketLink",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let socket = socket_arg(lua, index, "Usage: GetNewSocketLink(index)")?;
            let link = read(lua, |sockets| sockets.placed(socket)?.link.clone());
            link.map(|link| lua.create_string(link).map(Value::String))
                .into_iter()
                .collect()
        })?,
    )?;
    g.set(
        "GetExistingSocketLink",
        lua.create_function(|lua, index: Value| -> mlua::Result<MultiValue> {
            let socket = socket_arg(lua, index, "Usage: GetExistingSocketLink(index)")?;
            let link = existing_gem(lua, socket).and_then(|gem| {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                let t = model.item_templates.get(&gem)?;
                Some(super::item_stats::item_link_for_target(
                    model.target,
                    gem,
                    &t.name,
                    t.quality,
                ))
            });
            link.map(|link| lua.create_string(link).map(Value::String))
                .into_iter()
                .collect()
        })?,
    )?;
    g.set(
        "ClickSocketButton",
        lua.create_function(|lua, index: Value| {
            let socket = socket_arg(lua, index, "Usage: ClickSocketButton(index)")?;
            click(lua, socket)
        })?,
    )?;
    g.set(
        "AcceptSockets",
        lua.create_function(|lua, ()| {
            accept(lua);
            Ok(())
        })?,
    )?;
    g.set(
        "CloseSocketInfo",
        lua.create_function(|lua, ()| {
            set_item(lua, None);
            Ok(())
        })?,
    )?;
    // EndRefund(type) (`0x523370`): what the warning the player accepted was for, 2 the gems. Type
    // 1 casts an item's spell again on the item it was refused for; this client asks no such
    // question (it fires no END_REFUND), so there is nothing to cast.
    g.set(
        "EndRefund",
        lua.create_function(|lua, kind: Value| {
            if binding_abi::is_number(lua, kind).map(binding_abi::ftol) == Some(2) {
                accept(lua);
            }
            Ok(())
        })?,
    )?;
    // EndBoundTradeable("type") (`0x5233D0`). "itemenchant" and "spellenchant" are END_REFUND's
    // type 1 again: no END_BOUND_TRADEABLE is fired here for either.
    g.set(
        "EndBoundTradeable",
        lua.create_function(|lua, kind: Value| {
            let kind = binding_abi::string_arg(lua, kind, "Usage: EndBoundTradeable(\"type\")")?;
            if kind.eq_ignore_ascii_case("gem") {
                accept(lua);
            }
            Ok(())
        })?,
    )
}

/// The ways into the window and the gems of any held item (`ContainerFrame_Scripts.cpp`,
/// `PaperDollInfoFrame_Scripts.cpp`).
fn install_entries(lua: &Lua) -> mlua::Result<()> {
    let g = lua.globals();
    // SocketContainerItem(bag, slot) (`0x5D8B10`).
    g.set(
        "SocketContainerItem",
        lua.create_function(|lua, (bag, slot): (Value, Value)| {
            const USAGE: &str = "Usage: SocketContainerItem(index, slot)";
            let bag = i64::from(binding_abi::number_arg(lua, bag, USAGE)?);
            let slot = binding_abi::index_arg32(lua, slot, USAGE)?;
            let item = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                model.bag_slot(bag, slot).map(|s| (s.guid, s.item_id))
            };
            if let Some((guid, item_id)) = item {
                open(lua, guid, item_id);
            }
            Ok(())
        })?,
    )?;
    // SocketInventoryItem(slot) (`0x5E8BC0`): a slot the reader refuses is no item, not an error.
    g.set(
        "SocketInventoryItem",
        lua.create_function(|lua, slot: Value| {
            let slot = super::inventory_verbs::inventory_slot_arg(lua, slot, "").unwrap_or(-1);
            if let Some((guid, item_id, _)) = worn(lua, slot) {
                open(lua, guid, item_id);
            }
            Ok(())
        })?,
    )?;
    g.set(
        "GetContainerItemGems",
        lua.create_function(|lua, (bag, slot): (Value, Value)| {
            const USAGE: &str = "Usage: GetContainerItemGems(bag, slot)";
            let bag = i64::from(binding_abi::number_arg(lua, bag, USAGE)?);
            let slot = binding_abi::index_arg32(lua, slot, USAGE)?;
            let item = {
                let model = lua.app_data_ref::<Model>().expect("model app_data");
                model
                    .bag_slot(bag, slot)
                    .map(|s| (s.guid, s.item_id, s.link.clone()))
            };
            let (guid, item_id, link) = item.unwrap_or_default();
            Ok(gems_of(lua, guid, item_id, link.as_deref()))
        })?,
    )?;
    g.set(
        "GetInventoryItemGems",
        lua.create_function(|lua, slot: Value| {
            const USAGE: &str = "Usage: GetInventoryItemGems(slot)";
            binding_abi::number_arg(lua, slot.clone(), USAGE)?;
            let slot = super::inventory_verbs::inventory_slot_arg(lua, slot, USAGE)?;
            Ok(match worn(lua, slot) {
                Some((guid, item_id, link)) => gems_of(lua, guid, item_id, link.as_deref()),
                None => MultiValue::new(),
            })
        })?,
    )
}
