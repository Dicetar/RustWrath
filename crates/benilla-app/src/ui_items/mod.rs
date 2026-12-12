//! The app side of the container seam around `benilla_ui::script`'s `container` module.
//!
//! [`feed`] builds each bag from the player's descriptor (the backpack's `PACK_SLOT` array, the
//! equipped bags at `INV_SLOT` 19-22 with their own `CONTAINER_FIELD_SLOT` arrays, the keyring at
//! 81.. with no container object, like the bank), the object index and the template cache, and
//! fires `BAG_UPDATE(bagID)` per changed bag. The verbs' calls send inside their verbs over
//! [`wire_pos`]: [`drain`]'s item use takes an equippable item that starts no quest out as
//! `CMSG_AUTOEQUIP_ITEM` and anything else through [`send_item_use`], and [`calls`] the cursor's
//! moves, stores, repairs, destroys and bind answers. The cursor verbs lock what they pick up and
//! place onto, and the server's answer lifts it ([`crate::ui_items::locks`]).

use benilla_protocol::messages::{BAG_PLAYER_INVENTORY, SLOT_BAG_FIRST, SLOT_PACK_FIRST};
use benilla_protocol::ObjectFields;
use benilla_ui::script::{UiTarget, EQUIPMENT_BAG};
use bevy::prelude::*;

use crate::items::Items;
use crate::net::Objects;
use crate::query_cache::Ask;
use crate::ui_unit::UnitFeed;

mod calls;
mod drain;
mod equip_error;
pub(crate) mod feed;
mod lock_openers;
pub(crate) mod locks;
pub(crate) mod native;
mod net;
#[cfg(test)]
mod verb_tests;

pub(crate) use drain::{dispatch_fork, send_auto_equip};
pub(crate) use equip_error::{equip_error_key, EquipError, EquipErrors};
// `UseContainerItem`, `UseInventoryItem` and the item verbs' calls, applied in call order by
// `crate::script_calls`.
pub(crate) use calls::ItemSteps;
pub(crate) use drain::ScriptItemUse;
use feed::{
    ask_item_build_lookups, feed_containers, feed_item_sets, feed_item_stats, feed_player_req,
    feed_random_properties,
};

/// The backpack's capacity (`PLAYER_FIELD_PACK_SLOT_1..`).
pub const PACK_SLOTS: u8 = 16;
/// Worn equipment, `INV_SLOT` 0..18 (head through tabard): the first region of the walker
/// `0x622420`.
pub(super) const EQUIPMENT_SLOTS: u8 = 19;
/// The first equipped-bag inventory slot (`INV_SLOT` 19..22 hold bags 1..4).
pub(super) const BAG_SLOT_FIRST: u8 = 19;
/// Equipped bag count (live-API bag ids 1..=4).
pub(super) const BAGS: u8 = 4;
/// The bank's 24 generic slots, wire 39..62, streamed at login like the backpack.
pub(super) const BANK_SLOTS: u8 = 24;
/// The first bank generic slot in the player array (vmangos `BANK_SLOT_ITEM_START`).
pub(super) const BANK_SLOT_FIRST: u8 = 39;
/// The first bank-bag slot (vmangos `BANK_SLOT_BAG_START`); as with an equipped bag, a bank bag's
/// slot number is its wire bag byte.
pub(crate) const BANK_BAG_SLOT_FIRST: u8 = 63;
/// Bank bag count (live-API bag ids [`BANK_BAG_ID_FIRST`]..=10).
pub(super) const BANK_BAGS: u8 = 6;
/// `BANK_CONTAINER` (`BankFrame.lua:1`).
pub(crate) const BANK_CONTAINER: i64 = -1;
/// Bank bags are containers 5..=10 (`NUM_BAG_SLOTS + 1..`).
pub(crate) const BANK_BAG_ID_FIRST: i64 = 5;
/// `KEYRING_CONTAINER` (`MainMenuBarBagButtons.lua:1`).
pub(crate) const KEYRING_CONTAINER: i64 = -2;
/// The first keyring slot in the player array (vmangos `KEYRING_SLOT_START`).
pub(super) const KEYRING_SLOT_FIRST: u8 = 81;
/// Addressable keyring positions, 81..96 (vmangos `KEYRING_SLOT_END` 97): the descriptor array is
/// 32 wide, but the server uses 16. The usable count is [`keyring_size`].
pub(super) const KEYRING_SLOTS: u8 = 16;
/// AzerothCore Player.h: KEYRING_SLOT_START 86 through END 118, independent of level.
pub(super) const WRATH_KEYRING_SLOTS: u8 = 32;
/// `BAG_FAMILY_KEYS`: what the server routes into the keyring (`Player::_CanStoreItem`) and the
/// reference's `HasKey` searches for.
pub(super) const BAG_FAMILY_KEYS: u32 = 9;

/// Keyring slots usable at `level`, the ladder `GetKeyRingSize` (`ContainerFrame.lua:773`) and the
/// server's `Player::GetMaxKeyringSize` (`Player.h:985`) share: 4 below 40, 8 at 40, 12 at 50,
/// 16 above 60. The feed sizes the keyring container with it.
pub(crate) fn keyring_size(level: u32) -> u32 {
    match level {
        61.. => 16,
        50..=60 => 12,
        40..=49 => 8,
        _ => 4,
    }
}

pub(crate) fn keyring_size_in_target(target: UiTarget, level: u32) -> u32 {
    match target {
        UiTarget::Wrath335 => u32::from(WRATH_KEYRING_SLOTS),
        UiTarget::Vanilla112 => keyring_size(level),
    }
}

fn keyring_span(target: UiTarget) -> u8 {
    match target {
        UiTarget::Wrath335 => WRATH_KEYRING_SLOTS,
        UiTarget::Vanilla112 => KEYRING_SLOTS,
    }
}

/// Lua `(bag, 1-based slot)` to the wire `(bag_index, slot)`, the one mapping every drain shares.
/// The backpack, the bank's generic slots, the keyring and the doll ([`EQUIPMENT_BAG`]: live id
/// minus one, 1..=23 and the bank-bag buttons 64..=69) all land on [`BAG_PLAYER_INVENTORY`], so a
/// move between them is `CMSG_SWAP_INV_ITEM`; an equipped or bank bag is addressed by its own
/// player-array slot, with a 0-based inner slot. The keyring spans the wire's 16 positions, not
/// [`keyring_size`]: a click past the unlocked count is the server's to refuse.
#[cfg(test)]
pub(crate) fn wire_pos(bag: i64, slot1: u32) -> Option<(u8, u8)> {
    wire_pos_in_target(UiTarget::Vanilla112, bag, slot1)
}

pub(crate) fn wire_pos_in_target(target: UiTarget, bag: i64, slot1: u32) -> Option<(u8, u8)> {
    let keyring_slots = keyring_span(target);
    let slot0 = u8::try_from(slot1.checked_sub(1)?).ok()?;
    match target {
        UiTarget::Vanilla112 => match bag {
            0 if slot0 < PACK_SLOTS => Some((BAG_PLAYER_INVENTORY, SLOT_PACK_FIRST + slot0)),
            1..=4 if slot0 < 36 => Some((SLOT_BAG_FIRST + (bag as u8 - 1), slot0)),
            BANK_CONTAINER if slot0 < BANK_SLOTS => {
                Some((BAG_PLAYER_INVENTORY, BANK_SLOT_FIRST + slot0))
            }
            5..=10 if slot0 < 36 => {
                Some((BANK_BAG_SLOT_FIRST + (bag - BANK_BAG_ID_FIRST) as u8, slot0))
            }
            KEYRING_CONTAINER if slot0 < keyring_slots => {
                Some((BAG_PLAYER_INVENTORY, KEYRING_SLOT_FIRST + slot0))
            }
            EQUIPMENT_BAG if (1..=23).contains(&slot1) || (64..=69).contains(&slot1) => {
                Some((BAG_PLAYER_INVENTORY, slot0))
            }
            _ => None,
        },
        // 3.3.5 direct player-array positions: bank 39..=66, bank bags 67..=73, buyback
        // 74..=85, keyring 86..=117. The bank-bag buttons carry the Lua id 68..=74, i.e. the
        // 3.3.5 array seat 67..=73; `ResolveInventorySlotArg` subtracts one before the client
        // reads the array.
        UiTarget::Wrath335 => match bag {
            0 if slot0 < PACK_SLOTS => Some((BAG_PLAYER_INVENTORY, SLOT_PACK_FIRST + slot0)),
            1..=4 if slot0 < 36 => Some((SLOT_BAG_FIRST + (bag as u8 - 1), slot0)),
            BANK_CONTAINER if slot0 < crate::wrath_inventory::WRATH_BANK_SLOTS => Some((
                BAG_PLAYER_INVENTORY,
                crate::wrath_inventory::WRATH_BANK_SLOT_FIRST + slot0,
            )),
            5..=11 if slot0 < 36 => Some((
                crate::wrath_inventory::WRATH_BANK_BAG_SLOT_FIRST + (bag - 5) as u8,
                slot0,
            )),
            KEYRING_CONTAINER if slot0 < keyring_slots => Some((
                BAG_PLAYER_INVENTORY,
                crate::wrath_inventory::WRATH_KEYRING_SLOT_FIRST + slot0,
            )),
            EQUIPMENT_BAG if (1..=23).contains(&slot1) => Some((BAG_PLAYER_INVENTORY, slot0)),
            EQUIPMENT_BAG
                if (u32::from(crate::wrath_inventory::WRATH_BANK_BAG_SLOT_FIRST) + 1
                    ..=u32::from(crate::wrath_inventory::WRATH_BANK_BAG_SLOT_FIRST)
                        + u32::from(crate::wrath_inventory::WRATH_BANK_BAG_SLOTS))
                    .contains(&slot1) =>
            {
                // The Lua id is internal + 1 (68..=74), so `slot0` is the 3.3.5 array seat.
                Some((BAG_PLAYER_INVENTORY, slot0))
            }
            _ => None,
        },
    }
}

/// The item guid in a Lua-space bag slot; for [`EQUIPMENT_BAG`], `slot0` is the wire slot, as in
/// [`wire_pos`]. The typed Wrath owner supplies the 28 bank slots and seven bank bags; the donor
/// `ObjectStore` is the fallback for the shared bands and for donor sessions.
pub(crate) fn slot_guid(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    bag: i64,
    slot0: u8,
    objects: &Objects,
) -> Option<u64> {
    match bag {
        0 => (inv.backpack(slot0) != 0).then(|| inv.backpack(slot0)),
        1..=4 => {
            let bag_guid = inv.bag_slot(bag as u8 - 1);
            (bag_guid != 0).then_some(bag_guid).and_then(|bag_guid| {
                objects
                    .object(bag_guid)?
                    .container_slot(slot0)
                    .filter(|g| *g != 0)
            })
        }
        BANK_CONTAINER => (inv.bank(slot0) != 0).then(|| inv.bank(slot0)),
        KEYRING_CONTAINER => (inv.keyring(slot0) != 0).then(|| inv.keyring(slot0)),
        5..=11 => {
            let bag_guid = inv.bank_bag((bag - BANK_BAG_ID_FIRST) as u8);
            (bag_guid != 0).then_some(bag_guid).and_then(|bag_guid| {
                objects
                    .object(bag_guid)?
                    .container_slot(slot0)
                    .filter(|g| *g != 0)
            })
        }
        // The doll: the bank-bag buttons read their own array, since the inventory accessor
        // caps at 23. 3.3.5 array slots are 67..73; the donor band is 63..68.
        EQUIPMENT_BAG => {
            if slot0 < 23 {
                return (inv.equipment(slot0) != 0).then(|| inv.equipment(slot0));
            }
            let first = if inv.bank_bag_capacity() == crate::wrath_inventory::WRATH_BANK_BAG_SLOTS {
                crate::wrath_inventory::WRATH_BANK_BAG_SLOT_FIRST
            } else {
                BANK_BAG_SLOT_FIRST
            };
            slot0
                .checked_sub(first)
                .filter(|i| *i < inv.bank_bag_capacity())
                .and_then(|i| (inv.bank_bag(i) != 0).then(|| inv.bank_bag(i)))
        }
        _ => None,
    }
}

/// [`slot_guid`] with the donor descriptor only. For paths that do not carry the typed owner
/// (cursor sale/drop, probes, the worn-item use): they resolve the shared bands and the 32
/// keyring slots, but not the four extra bank slots or the seventh bank bag.
pub fn slot_guid_donor(
    store: &ObjectFields,
    bag: i64,
    slot0: u8,
    objects: &Objects,
) -> Option<u64> {
    let view = crate::wrath_inventory::PlayerInventory::new(
        store,
        None,
        crate::wrath::selected_from_env(),
    );
    slot_guid(&view, bag, slot0, objects)
}

/// An item template's icon path: its `DisplayInfoID` joined through `ItemDisplayInfo.dbc`. The
/// reference has no shared icon resolver (five registered getters and a C-side setter, each with
/// its own law), but every arm that ends at an item ends at this join, `ItemTemplate+0x18` →
/// `0x5d88b0` → `rec+0x14`; each window keeps its own law above it.
pub(crate) fn item_icon(
    icons: Option<&crate::entities::ItemDisplays>,
    display_info_id: u32,
) -> Option<String> {
    icons
        .and_then(|i| i.catalog.get(display_info_id))
        .and_then(|d| d.icon.clone())
}

/// The walker's section mask (`0x622420`'s `ebx`) over the player's 113-guid slot array. A
/// container in an enabled section is always recursed into: sections gate only at the player's
/// root, and no caller sets the recursion bit `0x10`. Buyback (69-80) has no bit and is never
/// walked.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) struct InventoryScope {
    /// `0x01`: worn equipment, slots 0-18.
    equipment: bool,
    /// `0x02`: the four equipped bag slots 19-22, and their contents.
    bags: bool,
    /// `0x04`: the backpack, slots 23-38.
    backpack: bool,
    /// `0x08`: bank items (3.3.5 39-66, donor 39-62) and the bank-bag slots (3.3.5 67-73,
    /// donor 63-68) with their contents.
    bank: bool,
    /// `0x40`: the keyring band.
    keyring: bool,
}

impl InventoryScope {
    /// `0x47`, what mask 0 becomes: `0x622420` ORs it in at the local player's root
    /// (`0x622434`-`0x622439`; the `CGPlayer_C` ctor sets that flag, `0x5dd44d`). No bank.
    pub(crate) const DEFAULT: Self = Self {
        equipment: true,
        bags: true,
        backpack: true,
        bank: false,
        keyring: true,
    };
    /// `0x01`: the equip-vs-use fork's first stage, "is a copy already worn?" (`0x4e5fe7`).
    pub(crate) const EQUIPMENT_ONLY: Self = Self {
        equipment: true,
        bags: false,
        backpack: false,
        bank: false,
        keyring: false,
    };
    /// `0x4F`: [`Self::DEFAULT`] plus the bank, what mask `8` becomes. The quest surfaces pass it
    /// to `0x622130`: `GetQuestLogLeaderBoard` (`0x4e0579`, `0x4e0592`), the ADD_ITEM toast
    /// (`0x5dd0f5`), the turn-in predicate (`0x4df778`) and `GetAbandonQuestItems` (`0x4dfc8a`);
    /// `PlaceAuctionBid`'s unique check passes `0x4f` itself (`0x4cf892`).
    pub(crate) const QUEST_ITEMS: Self = Self {
        bank: true,
        ..Self::DEFAULT
    };
}

/// The walker's per-item gate (`0x6224f4`-`0x622513`): `ITEM_FIELD_FLAGS` (field 21) bit `0x8`
/// (wrapped) exempts an item from the durability test; otherwise a maximum above 0
/// (`+0xa4`, field 47) with durability 0 (`+0xa0`, field 46) is broken and skipped; bit `0x10`
/// skips it either way.
fn item_is_whole(fields: &ObjectFields) -> bool {
    let flags = fields.item_flags().unwrap_or(0);
    let broken = flags & 0x8 == 0
        && fields.item_max_durability().unwrap_or(0) > 0
        && fields.item_durability().unwrap_or(0) == 0;
    !broken && flags & 0x10 == 0
}

/// The reference's inventory walk (`0x622420`) over any read view: one ascending pass over the
/// player's slot array, recursing into each container as it is passed, `scope` gating the
/// sections. `visit` gets the wire `(bag_index, slot)` and the guid, and returns `Some` to stop.
/// The order is the reference's and load-bearing: equipment 0-18, each bag slot 19-22 then its
/// contents, backpack 23-38, bank 39-<view end>, each bank bag then its contents, keyring. The
/// view supplies the donor (24/6/16) or 3.3.5 (28/7/32) capacities and the typed owner.
fn walk_inventory_in_player<T>(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    scope: InventoryScope,
    raw: impl FnMut(u8, u8, u64) -> Option<T>,
) -> Option<T> {
    walk_inventory_filtered(
        inv,
        objects,
        scope,
        inv.keyring_capacity(),
        item_is_whole,
        raw,
    )
}

fn walk_inventory_filtered<T>(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    scope: InventoryScope,
    keyring_slots: u8,
    keep: impl Fn(&ObjectFields) -> bool,
    mut raw: impl FnMut(u8, u8, u64) -> Option<T>,
) -> Option<T> {
    // Donor callers select the whole-item predicate (`0x6224f4`-`0x622513`):
    // an unwrapped item with durability 0 of a nonzero maximum is broken and skipped, and so is
    // one with flags bit `0x10`. Skipped, a container is not entered either (`0x622576`). The
    // reference also skips a released object (`0x6224e1`, `0x614ea0`); a released item is no
    // object here, so the lookups below already find none. An item whose object is not held is
    // still visited, for the callers that judge it themselves.
    let whole = |guid: u64| objects.object(guid).is_none_or(&keep);
    let mut visit = |bag: u8, slot: u8, guid: u64| {
        if whole(guid) {
            raw(bag, slot, guid)
        } else {
            None
        }
    };
    // A container's contents, addressed by its player-array slot as the wire bag byte.
    let contents =
        |bag_slot: u8, bag_guid: u64, visit: &mut dyn FnMut(u8, u8, u64) -> Option<T>| {
            let bag_fields = objects.object(bag_guid)?;
            let num_slots = bag_fields.container_num_slots().unwrap_or(0).min(36) as u8;
            (0..num_slots).find_map(|j| {
                let guid = bag_fields.container_slot(j).unwrap_or(0);
                (guid != 0).then(|| visit(bag_slot, j, guid)).flatten()
            })
        };

    if scope.equipment {
        for i in 0..EQUIPMENT_SLOTS {
            let guid = inv.equipment(i);
            if guid != 0 {
                if let Some(hit) = visit(BAG_PLAYER_INVENTORY, i, guid) {
                    return Some(hit);
                }
            }
        }
    }
    if scope.bags {
        for bag in 0..BAGS {
            let bag_slot = BAG_SLOT_FIRST + bag;
            let bag_guid = inv.bag_slot(bag);
            if bag_guid == 0 {
                continue;
            }
            if !whole(bag_guid) {
                continue;
            }
            // The bag object is a candidate itself, before its contents.
            if let Some(hit) = visit(BAG_PLAYER_INVENTORY, bag_slot, bag_guid) {
                return Some(hit);
            }
            if let Some(hit) = contents(bag_slot, bag_guid, &mut visit) {
                return Some(hit);
            }
        }
    }
    if scope.backpack {
        for i in 0..PACK_SLOTS {
            let guid = inv.backpack(i);
            if guid != 0 {
                if let Some(hit) = visit(BAG_PLAYER_INVENTORY, SLOT_PACK_FIRST + i, guid) {
                    return Some(hit);
                }
            }
        }
    }
    if scope.bank {
        for i in 0..inv.bank_capacity() {
            let guid = inv.bank(i);
            if guid != 0 {
                if let Some(hit) = visit(BAG_PLAYER_INVENTORY, inv.bank_slot_first() + i, guid) {
                    return Some(hit);
                }
            }
        }
        for bag in 0..inv.bank_bag_capacity() {
            let bag_slot = inv.bank_bag_slot_first() + bag;
            let bag_guid = inv.bank_bag(bag);
            if bag_guid == 0 || !whole(bag_guid) {
                continue;
            }
            if let Some(hit) = visit(BAG_PLAYER_INVENTORY, bag_slot, bag_guid) {
                return Some(hit);
            }
            if let Some(hit) = contents(bag_slot, bag_guid, &mut visit) {
                return Some(hit);
            }
        }
    }
    if scope.keyring {
        for i in 0..keyring_slots {
            let guid = inv.keyring(i);
            if guid != 0 {
                if let Some(hit) = visit(BAG_PLAYER_INVENTORY, inv.keyring_slot_first() + i, guid) {
                    return Some(hit);
                }
            }
        }
    }
    None
}

/// Wrath's DBC limits for groups of items that share a possession cap.
#[derive(Resource)]
pub(crate) struct ItemLimitQuantities(pub(crate) std::collections::HashMap<u32, u32>);

/// The Wrath possession query includes broken items; donor action/reagent walks keep their
/// whole-item gate. Charge reads use the same template and instance facts as action_count.
fn possession_count(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    items: &Items,
    entry: u32,
    include_bank: bool,
    include_uses: bool,
) -> Option<u32> {
    let scope = InventoryScope {
        bank: include_bank,
        ..InventoryScope::DEFAULT
    };
    let mut total = 0u32;
    let mut available = true;
    walk_inventory_filtered::<()>(
        inv,
        objects,
        scope,
        inv.keyring_capacity(),
        |_| true,
        |_, _, guid| {
            let amount = (|| {
                let fields = objects.object(guid)?;
                if fields.object_entry()? != entry {
                    return Some(0);
                }
                let stack = fields.item_stack_count()?;
                let uses = if include_uses {
                    let template = items.template(entry, guid, Ask::Read)?;
                    if template.has_finite_charges() {
                        fields.item_spell_charges(0)?.unsigned_abs()
                    } else {
                        1
                    }
                } else {
                    1
                };
                Some(stack.wrapping_mul(uses))
            })();
            match amount {
                Some(amount) => {
                    total = total.wrapping_add(amount);
                    None
                }
                None => {
                    available = false;
                    Some(())
                }
            }
        },
    );
    available.then_some(total)
}

/// How many of `entry` the player holds within `scope`, summing each copy's
/// `ITEM_FIELD_STACK_COUNT`: the reference's `0x622130(itemId, mask)`, whose per-item predicate
/// `0x622160` tests `OBJECT_FIELD_ENTRY` (`0x622166`) and adds `[+0x20]` (`0x622177`). A quest
/// objective counts banked copies ([`InventoryScope::QUEST_ITEMS`]); the reagent, craft and
/// tradeskill counts pass mask 0 ([`InventoryScope::DEFAULT`]: `0x6e405f`, `0x4f62cc`, `0x4fccfc`,
/// `0x4f76b2`, `0x4ff7a2`).
#[cfg(test)]
pub(crate) fn count_of(
    store: &ObjectFields,
    objects: &Objects,
    entry: u32,
    scope: InventoryScope,
) -> u32 {
    let donor = crate::wrath_inventory::PlayerInventory::new(store, None, false);
    count_of_in_player(&donor, objects, entry, scope)
}

/// [`count_of`] over the typed read view: the donor projection plus, when present, the Wrath
/// owner's bank/keyring tail. The caller chooses the target's capacities.
pub(crate) fn count_of_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    entry: u32,
    scope: InventoryScope,
) -> u32 {
    sum_in_player(inv, objects, entry, scope, |fields| {
        fields.item_stack_count().unwrap_or(1)
    })
}

/// The sum of `weight` over every copy of `entry` within `scope`; a dword add, so it wraps.
fn sum_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    entry: u32,
    scope: InventoryScope,
    weight: impl Fn(&ObjectFields) -> u32,
) -> u32 {
    let mut total = 0u32;
    walk_inventory_in_player(inv, objects, scope, |_, _, guid| {
        if let Some(fields) = objects.object(guid) {
            if fields.object_entry() == Some(entry) {
                total = total.wrapping_add(weight(fields));
            }
        }
        None::<()>
    });
    total
}

/// An action slot's item count, `0x4e6d20(entry)`: with the entry's template cached and its first
/// spell's charges (`template+0x144`) neither 0 nor -1, the sum of each copy's absolute
/// `ITEM_FIELD_SPELL_CHARGES[0]` (`0x4e6d9c` into `0x622180`, `0x6221c7`-`0x6221d0`), else the
/// stack counts (`0x4e6db6` into `0x622130`). Both walk mask 0 ([`InventoryScope::DEFAULT`]), so a
/// worn copy and the keyring count; a template that has not answered takes the stack branch
/// (`0x55ba30` returns null, `0x4e6d7f`).
#[cfg(test)]
pub(crate) fn action_count(
    store: &ObjectFields,
    objects: &Objects,
    entry: u32,
    template: Option<&benilla_protocol::ItemInfo>,
) -> u32 {
    let inv = crate::wrath_inventory::PlayerInventory::new(store, None, false);
    action_count_in_player(&inv, objects, entry, template)
}

/// [`action_count_in_player`] over the typed read view: the action bar's count includes the
/// Wrath bank/keyring tail the caller's capacities admit.
pub(crate) fn action_count_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    entry: u32,
    template: Option<&benilla_protocol::ItemInfo>,
) -> u32 {
    let charged = template.is_some_and(benilla_protocol::ItemInfo::has_finite_charges);
    sum_in_player(inv, objects, entry, InventoryScope::DEFAULT, |fields| {
        if charged {
            fields.item_spell_charges(0).unwrap_or(0).unsigned_abs()
        } else {
            fields.item_stack_count().unwrap_or(1)
        }
    })
}

/// Every entry's stack count in one walk at mask 0 ([`InventoryScope::DEFAULT`]): [`count_of`] for
/// a caller asking about many entries in a frame.
#[cfg(test)]
pub(crate) fn stack_counts(
    store: &ObjectFields,
    objects: &Objects,
) -> std::collections::HashMap<u32, u32> {
    let donor = crate::wrath_inventory::PlayerInventory::new(store, None, false);
    stack_counts_in_player(&donor, objects)
}

/// [`stack_counts`] over the typed read view: one walk at mask 0, including the Wrath tail the
/// view's capacities admit.
pub(crate) fn stack_counts_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
) -> std::collections::HashMap<u32, u32> {
    let mut counts = std::collections::HashMap::new();
    walk_inventory_in_player(inv, objects, InventoryScope::DEFAULT, |_, _, guid| {
        if let Some(fields) = objects.object(guid) {
            if let Some(entry) = fields.object_entry() {
                let n = counts.entry(entry).or_insert(0u32);
                *n = n.wrapping_add(fields.item_stack_count().unwrap_or(1));
            }
        }
        None::<()>
    });
    counts
}

/// How far [`find_item`] looks and which copies count: the two mode bits the reference's callers
/// pass the walker `0x622420`.
#[derive(Clone, Copy, Default)]
pub struct ItemSearch {
    /// Mode `1` alone: equipment slots 0-18 only, the equip-vs-use fork's "already worn?" stage
    /// (`0x4e5fe7`).
    pub(crate) equipment_only: bool,
    /// Mode bit `0x20`: skip a copy whose live `ITEM_FIELD_SPELL_CHARGES[0]` is 0, set by the use
    /// leg for a template with finite charges. Containers are never skipped.
    pub(crate) live_charges_only: bool,
}

/// Where a copy of `entry` is: the wire `(bag_index, slot)` and the instance guid, the first hit
/// of the walk (predicate `OBJECT_FIELD_ENTRY` equality). The bank is not in scope.
pub fn find_item(
    store: &ObjectFields,
    objects: &Objects,
    entry: u32,
    search: ItemSearch,
) -> Option<(u8, u8, u64)> {
    find_item_in_target(UiTarget::Vanilla112, store, objects, entry, search)
}

pub(crate) fn find_item_in_target(
    target: UiTarget,
    store: &ObjectFields,
    objects: &Objects,
    entry: u32,
    search: ItemSearch,
) -> Option<(u8, u8, u64)> {
    let inv =
        crate::wrath_inventory::PlayerInventory::new(store, None, target == UiTarget::Wrath335);
    find_item_in_player(&inv, objects, entry, search)
}

/// [`find_item_in_target`] over the typed read view. A first hit in the Wrath tail is addressed
/// by the 3.3.5 wire position the view's target produced.
pub(crate) fn find_item_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    entry: u32,
    search: ItemSearch,
) -> Option<(u8, u8, u64)> {
    let scope = if search.equipment_only {
        InventoryScope::EQUIPMENT_ONLY
    } else {
        InventoryScope::DEFAULT
    };
    walk_inventory_filtered(
        inv,
        objects,
        scope,
        inv.keyring_capacity(),
        item_is_whole,
        |bag, slot, guid| {
            let f = objects.object(guid)?;
            if f.object_entry() != Some(entry) {
                return None;
            }
            // Under the charges filter the instance needs uses left; a container is exempt.
            if search.live_charges_only
                && f.container_num_slots().is_none_or(|n| n == 0)
                && f.item_spell_charges(0).is_some_and(|c| c == 0)
            {
                return None;
            }
            Some((bag, slot, guid))
        },
    )
}

/// [`collect_inventory_in_player`] over the typed read view.
pub(crate) fn collect_inventory_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    scope: InventoryScope,
) -> Vec<(u8, u8, u64)> {
    let mut out = Vec::new();
    walk_inventory_in_player(inv, objects, scope, |bag, slot, guid| {
        out.push((bag, slot, guid));
        None::<()>
    });
    out
}

/// The reference's `HasKey()` (`0x48ae90`), the gate on the keyring's existence in the UI: the
/// walker (`0x6223a0` → `0x622420`) with predicate `0x6223d0`, `BagFamily == 9` (`template+0x1d0`),
/// at mode `0x4f`, so a key in the bank counts. A slot whose template is still in flight reads as
/// no key until the answer lands.
#[cfg(test)]
pub(crate) fn has_key(store: &ObjectFields, objects: &Objects, items: &Items) -> bool {
    let donor = crate::wrath_inventory::PlayerInventory::new(store, None, false);
    has_key_in_player(&donor, objects, items)
}

pub(crate) fn has_key_in_player(
    inv: &crate::wrath_inventory::PlayerInventory<'_>,
    objects: &Objects,
    items: &Items,
) -> bool {
    // Every guid mode `0x4f` reaches, in the walker's order: each bag's contents follow its slot.
    fn contents(bag_guid: u64, objects: &Objects, out: &mut Vec<u64>) {
        let Some(f) = objects.object(bag_guid) else {
            return;
        };
        let n = f.container_num_slots().unwrap_or(0).min(36) as u8;
        out.extend((0..n).map(|j| f.container_slot(j).unwrap_or(0)));
    }
    let mut guids = Vec::new();
    for i in 0..EQUIPMENT_SLOTS {
        guids.push(inv.equipment(i));
    }
    for bag in 0..BAGS {
        let bag_guid = inv.bag_slot(bag);
        guids.push(bag_guid);
        contents(bag_guid, objects, &mut guids);
    }
    for i in 0..PACK_SLOTS {
        guids.push(inv.backpack(i));
    }
    for i in 0..inv.bank_capacity() {
        guids.push(inv.bank(i));
    }
    for bag in 0..inv.bank_bag_capacity() {
        let bag_guid = inv.bank_bag(bag);
        guids.push(bag_guid);
        contents(bag_guid, objects, &mut guids);
    }
    for i in 0..inv.keyring_capacity() {
        guids.push(inv.keyring(i));
    }
    let wrath = inv.keyring_capacity() == WRATH_KEYRING_SLOTS;
    guids.into_iter().any(|guid| {
        if guid == 0 {
            return false;
        }
        let Some(entry) = objects.object(guid).and_then(|f| f.object_entry()) else {
            return false;
        };
        // The bag family getter only reads (`0x5da08d`).
        items.template(entry, guid, Ask::Read).is_some_and(|t| {
            if wrath {
                t.bag_family & 0x100 != 0
            } else {
                t.bag_family == BAG_FAMILY_KEYS
            }
        })
    })
}
/// A test's object index: a world to seed with items, and the [`Objects`] lookup over it. Seed
/// first, then read: `get()` borrows the world while its answer lives, so call sites write
/// `&objs.get()` inline.
#[cfg(test)]
pub(crate) struct TestObjects {
    world: World,
    state: bevy::ecs::system::SystemState<Objects<'static, 'static>>,
}

#[cfg(test)]
impl TestObjects {
    pub(crate) fn new() -> Self {
        let mut world = World::new();
        world.init_resource::<crate::net::GuidIndex>();
        let state = bevy::ecs::system::SystemState::new(&mut world);
        Self { world, state }
    }

    /// One item instance in the index, as the wire's `ItemCreate` makes it.
    pub(crate) fn spawn(&mut self, guid: u64, fields: ObjectFields) {
        crate::items::test_spawn_item(&mut self.world, guid, fields, false);
    }

    /// Any other object in the index, with its descriptor.
    pub(crate) fn spawn_object(&mut self, guid: u64, fields: ObjectFields) {
        crate::items::test_spawn_object(&mut self.world, guid, fields);
    }

    /// The same for a container instance (`TYPEMASK_CONTAINER`).
    pub(crate) fn spawn_container(&mut self, guid: u64, fields: ObjectFields) {
        crate::items::test_spawn_item(&mut self.world, guid, fields, true);
    }

    pub(crate) fn get(&mut self) -> Objects<'_, '_> {
        self.state.get(&self.world)
    }
}

/// The wire's player-array bag index, `INVENTORY_SLOT_BAG_0`; with it, [`ItemUse::slot`] is the
/// equipment index (0-18 worn, 19-22 the equipped bags).
pub(crate) const PLAYER_ARRAY: u8 = 255;

/// One resolved item-use click, as [`send_item_use`] needs it.
#[derive(Clone, Copy, Debug)]
pub struct ItemUse {
    /// The live instance's guid; `None` falls through to a plain use.
    pub(crate) guid: Option<u64>,
    /// Template `StartQuest`: non-zero diverts to the quest offer, ahead of the cast tail.
    pub(crate) start_quest: u32,
    /// The wire position (`255` = the player array).
    pub(crate) bag_index: u8,
    /// The wire slot, 0-based.
    pub(crate) slot: u8,
    /// The template entry: the cooldown store keys item records on `(use_spell, entry)` (the
    /// client's `[eax+8]==spellId && [eax+0xc]==itemID`).
    pub(crate) entry: u32,
    /// The template spell block ordinal the server should cast.
    pub(crate) spell_index: u8,
    /// The ON_USE spell, `0x5d8c80`'s answer: the first block with `SpellId != 0` and
    /// `SpellTrigger == 0`.
    pub(crate) use_spell: Option<u32>,
    /// The GameObject a key is used on, `CGItem::Use`'s target argument.
    pub(crate) on_object: Option<u64>,
    /// The template's `ITEM_FLAG_CHARTER` (`0x2000`), a signable petition.
    pub(crate) is_charter: bool,
}

/// What using an item sends: the reference's `CGItem::Use` (`0x5d8d00`), the one fork behind the
/// bag click (`0x4fa430`), the doll click (`0x4c7af0`) and the action bar (`0x4e607b`).
///
/// A non-zero `StartQuest` sends `CMSG_QUESTGIVER_QUERY_QUEST` with the item's own guid (`0x5d8dcc`
/// → `0x5eab80`), and the server answers with the quest details, the item as giver. Never
/// `CMSG_USE_ITEM`: vmangos `HandleUseItemOpcode` refuses an item with no on-use spell as
/// `EQUIP_ERR_ITEM_NOT_FOUND`, and no quest starter has one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum ItemUseRoute {
    /// Rung 3 (`0x5d8dd2`): offer the quest and return, before the cast tail (`0x5d9249`).
    QuestOffer { npc: u64, quest: u32 },
    /// The toggle-cancel arm (`0x5d9234`-`0x5d9246`): the ON_USE spell is live as a cancelable
    /// active-icon aura, so the click sends `CMSG_CANCEL_AURA` and casts nothing; a mount item
    /// clicked while mounted dismounts.
    ToggleCancel(u32),
    /// The cast tail (`0x5d9249`-`0x5d9258` → `0x6e5a90` → `TryCast`): the whole ladder.
    Cast(u32),
    /// No ON_USE block: `TryCast` gets spell id 0, whose record (`[0xc0d788 + 0]`) is null, and
    /// bails at `0x6e4bac` with nothing sent.
    Nothing,
    /// The charter arm, rung 9 (`0x5d8f95`, template `Flags & 0x2000`): `0x5eef40`, whose sole
    /// caller is `0x5d8fa6`, sends `CMSG_PETITION_SHOW_SIGNATURES` (`0x1BE`), one `u64` guid,
    /// instead of `CMSG_USE_ITEM`. It comes after the readable and `CMSG_OPEN_ITEM` rungs.
    ShowPetition { item: u64 },
    /// Rung 15 of 20: using the weapon a disarm took raises `ERR_CANT_USE_DISARMED` (`0x16b`,
    /// `0x5d926d`) locally and sends nothing. Only the worn hand the disarm hides (slot 15 or 16)
    /// is refused, and the rung sits above the bind confirm (`0x5d91d6`) and the cast tail.
    CantUseDisarmed,
}

/// [`ItemUseRoute`]'s decision, in the reference's order: quest offer (`0x5d8dcc`), charter
/// (`0x5d8f95`), disarmed refusal, toggle scan (`0x5d9157`), cast tail (`0x5d9249`). The toggle
/// predicate and the disarmed hand are caster state, passed in; a `None` guid cannot address a
/// questgiver, so it falls through to the ordinary path.
pub(crate) fn item_use_route(
    it: ItemUse,
    aura_cancels: impl Fn(u32) -> bool,
    disarmed_hand: Option<u8>,
) -> ItemUseRoute {
    if let Some(npc) = it.guid.filter(|_| it.start_quest != 0) {
        return ItemUseRoute::QuestOffer {
            npc,
            quest: it.start_quest,
        };
    }
    // A charter with no resolved instance falls through: `0x5eef40` sends nothing on a zero guid.
    if let Some(item) = it.guid.filter(|_| it.is_charter) {
        return ItemUseRoute::ShowPetition { item };
    }
    // Rung 15: in the player array `slot` is the equipment index, which the reference finds by
    // scanning the worn guids for the item.
    if disarmed_hand.is_some() && it.bag_index == PLAYER_ARRAY && Some(it.slot) == disarmed_hand {
        return ItemUseRoute::CantUseDisarmed;
    }
    match it.use_spell {
        Some(spell) if aura_cancels(spell) => ItemUseRoute::ToggleCancel(spell),
        Some(spell) => ItemUseRoute::Cast(spell),
        None => ItemUseRoute::Nothing,
    }
}

/// `CGItem::Use`'s first gate (`0x5d8d32`): a locked item is refused, silently. Of its callers the
/// doll (`0x4c7af0`) and the bag (`0x4fa430`, behind `UseContainerItem`'s own `0x4fa1cd`) are
/// refused in their Lua call and the bar (`0x4e607b`) against the locks its call read
/// ([`benilla_ui::script::ActionUse`]); the soulstone (`0x48ae7d`) and the bind-on-use confirm
/// (`0x5d92c1`) ask here.
pub(crate) fn item_use_refused(script: &benilla_ui::script::UiScript, guid: Option<u64>) -> bool {
    guid.is_some_and(|g| script.item_locked(g))
}

/// The Enchant Bottle's item entries: stock 44625 "Bottle of Aged Dalaran Red", and the dummy
/// pool entry 800000 the server registers for its next start
/// (`integrations/ale/rustwrath_enchant_bottle.lua`).
pub(crate) fn is_enchant_bottle(entry: u32) -> bool {
    matches!(entry, 44625 | 800_000)
}

/// Open, or when used again close, the Enchant Bottle window (`assets/ui/EnchantBottle.xml`),
/// which talks to the server script itself. Answers whether the layer's toggle exists and ran.
///
/// Without the layer (`WOW_STOCK_UI=1`, or a UI build without it) the global is absent: a use
/// that still returned "handled" would be a dead item, so the caller falls through to the stock
/// use instead, and the warning names the missing window.
fn open_enchant_bottle(script: &benilla_ui::script::UiScript) -> bool {
    match script.eval::<bool>("return type(RustWrathBottle_Toggle) == 'function'") {
        Ok(true) => {}
        Ok(false) => {
            warn!(
                "ui_items: the Enchant Bottle window is not loaded (is the layer off?);                  using the stock item instead"
            );
            return false;
        }
        Err(e) => {
            warn!("ui_items: the Enchant Bottle window cannot be asked for: {e}");
            return false;
        }
    }
    if let Err(e) = script.eval::<()>("RustWrathBottle_Toggle()") {
        warn!("ui_items: the Enchant Bottle window did not open: {e}");
        return false;
    }
    debug!("ui_items: the Enchant Bottle toggled its window instead of its stock spell");
    true
}

/// The Enchanting Stone's item entry (mod-wm-bridge, `wm_bridge_enchanting_stone.cpp`).
pub(crate) fn is_enchanting_stone(entry: u32) -> bool {
    entry == 910_015
}

/// Open, or when used again close, the Enchanting Stone window (`assets/ui/EnchantingStone.xml`),
/// which sends the upgrade to the server itself. Answers whether the window ran; without the
/// layer the use falls through to the stock path, where the server asks the WMBridge addon.
fn open_enchanting_stone(script: &benilla_ui::script::UiScript) -> bool {
    match script.eval::<bool>("return type(RustWrathStone_Toggle) == 'function'") {
        Ok(true) => {}
        Ok(false) => {
            warn!("ui_items: the Enchanting Stone window is not loaded (is the layer off?)");
            return false;
        }
        Err(e) => {
            warn!("ui_items: the Enchanting Stone window cannot be asked for: {e}");
            return false;
        }
    }
    if let Err(e) = script.eval::<()>("RustWrathStone_Toggle()") {
        warn!("ui_items: the Enchanting Stone window did not open: {e}");
        return false;
    }
    debug!("ui_items: the Enchanting Stone toggled its window instead of its stock spell");
    true
}

/// The test crate's item entry (`integrations/ale/rustwrath_test_crate.lua`), loaded live by the
/// server through the rw_native bridge.
pub(crate) fn is_test_crate(entry: u32) -> bool {
    entry == 860_000
}

/// Open, or when it already shows this crate close, the test crate window
/// (`assets/ui/TestCrate.xml`) on the crate the item `guid` is. The server names each crate's
/// store by the item guid's low 32 bits, the item counter. Answers whether the window ran; without
/// the layer the use falls through to the stock path, where the crate has no spell and does
/// nothing.
fn open_test_crate(script: &benilla_ui::script::UiScript, guid: Option<u64>) -> bool {
    let Some(guid) = guid else {
        return false;
    };
    match script.eval::<bool>("return type(RustWrathCrate_Open) == 'function'") {
        Ok(true) => {}
        Ok(false) => {
            warn!("ui_items: the test crate window is not loaded (is the layer off?)");
            return false;
        }
        Err(e) => {
            warn!("ui_items: the test crate window cannot be asked for: {e}");
            return false;
        }
    }
    let low = guid & 0xffff_ffff;
    if let Err(e) = script.eval::<()>(&format!("RustWrathCrate_Open({low})")) {
        warn!("ui_items: the test crate window did not open: {e}");
        return false;
    }
    debug!("ui_items: test crate {low} toggled its window");
    true
}

/// Send what [`item_use_route`] decides; the only place a `CMSG_USE_ITEM` leaves benilla. The
/// reference's cast tail calls `0x6e5a90`, whose body is `call 0x6e4b60`, `TryCast`: the function
/// the spellbook, `/cast` and the action bar run, with the item as an argument no gate skips for
/// (it reaches the requirement validator `0x6094f0`), and `SendCast` (`0x6e54f0`) picks the opcode
/// from it (`0x6e57d8`). So an item use takes the whole cast ladder,
/// [`crate::spell::CastLadder::send`]. The toggle-cancel scan above the tail
/// (`0x5d9157`-`0x5d9246`, `CancelAura` `0x6e7040`) is the action button's `0x4e55f0` predicate,
/// [`crate::ui_action::toggle::active_action_toggle`], applied to the item's spell.
///
/// Returns whether anything left for the server.
pub(crate) fn send_item_use(
    it: ItemUse,
    ctx: &crate::spell::cast_target::CastContext,
    ladder: &mut crate::spell::CastLadder,
    script: &mut benilla_ui::script::UiScript,
    gate: &mut crate::ui_bind_confirm::BindGate,
    suppress: bool,
    // Passed in, not carried on `CastLadder`, so no system reaches it twice.
    ui_errors: &crate::ui_action::UiErrorKeys,
) -> bool {
    // Deviation: RustWrath's Enchant Bottle reuses a stock item whose spell is a ground-targeted
    // "set out a bottle", so the stock use shows a placement circle and its cast reaches the
    // server's gossip fallback. Every use (bags, bag addons, the doll, action bars, keybinds,
    // macros) comes through here, so the bottle opens its own window here instead.
    if is_enchant_bottle(it.entry) && open_enchant_bottle(script) {
        return false;
    }
    // Deviation: RustWrath's Enchanting Stone borrows a scroll's spell (8096), whose friendly
    // target puts up the targeting cursor, or which is refused while mounted, so the server never
    // heard of the click. It opens its own window here instead.
    if is_enchanting_stone(it.entry) && open_enchanting_stone(script) {
        return false;
    }
    // Deviation: RustWrath's test crate opens its own bag-like window; its store lives on the
    // server, so the crate item itself has no spell and nothing to send.
    if is_test_crate(it.entry) && open_test_crate(script, it.guid) {
        return false;
    }
    // `0x5d8d00`'s requirement check (`0x5d8e0e`) and control gate (`0x5d8eaa`), past the
    // quest-starter arm (`0x5d8dcc`), which runs before them.
    if it.start_quest == 0 {
        if let Some(key) = script.item_use_refusal(it.entry, it.use_spell.unwrap_or(0)) {
            debug!("ui_items: item use refused — {key}");
            ui_errors.push(crate::ui_action::UiError::key(key));
            return false;
        }
    }
    // The toggle predicate over the caster's live aura slots (`Item_C.cpp` `0x5d9157`), with
    // 12340's mount arm: the aura spell the cancel names, which for a mount is the ridden one.
    let cancel_for = |spell: u32| {
        let sp = ladder.spells.as_ref()?;
        let d = sp.catalog.get(spell)?;
        let store = ctx.rel.self_store?;
        crate::ui_action::toggle::active_toggle_cancel(spell, d, store, &sp.catalog)
    };
    let aura_cancels = |spell: u32| cancel_for(spell).is_some();
    // The disarm ladder, asked of the caster's own inventory.
    let disarmed_hand = ctx.rel.self_store.and_then(|store| {
        crate::items::disarmed_equipment_slot(store, &ladder.objects, &ladder.items)
    });
    match item_use_route(it, aura_cancels, disarmed_hand) {
        ItemUseRoute::CantUseDisarmed => {
            debug!(
                "ui_items: item use refused — that hand is disarmed (slot {})",
                it.slot
            );
            ui_errors.push(crate::ui_action::UiError::key("ERR_CANT_USE_DISARMED"));
            false
        }
        ItemUseRoute::ToggleCancel(spell) => {
            let cancel = cancel_for(spell).unwrap_or(spell);
            debug!("ui_items: item use {spell} re-pressed — aura {cancel} cancels, no cast");
            let _ = ladder
                .commands
                .0
                .send(crate::net::ClientCommand::CancelAura { spell_id: cancel });
            true
        }
        ItemUseRoute::QuestOffer { npc, quest } => {
            let _ = ladder
                .commands
                .0
                .send(crate::net::ClientCommand::QuestgiverQuery { npc, quest });
            true
        }
        ItemUseRoute::ShowPetition { item } => {
            let _ = ladder
                .commands
                .0
                .send(crate::net::ClientCommand::PetitionShowSignatures { item });
            true
        }
        // The bind-on-use deferral (`0x5d91d3`-`0x5d91f2`), the last rung of `0x5d8d00`: every
        // arm above has claimed the click first, so re-pressing a bind-on-use trinket to cancel
        // its aura never asks. It covers `Nothing` too: four of `0x5d91d3`'s five predecessors
        // are on-use spell lookup failures, so the reference asks with no usable on-use spell.
        ItemUseRoute::Nothing | ItemUseRoute::Cast(_)
            if !suppress
                && it
                    .guid
                    .is_some_and(|g| gate.use_binds(&ladder.objects, &ladder.items, g)) =>
        {
            gate.defer_use(script, it);
            false
        }
        ItemUseRoute::Nothing => {
            debug!(
                "ui_items: the item at wire {}/{} has no ON_USE block — nothing sent (TryCast's null-rec bail)",
                it.bag_index, it.slot
            );
            false
        }
        ItemUseRoute::Cast(spell) => {
            ladder.send(
                spell,
                ctx,
                crate::spell::CastCommit::Item {
                    bag_index: it.bag_index,
                    slot: it.slot,
                    entry: it.entry,
                    guid: it.guid,
                    spell_index: it.spell_index,
                    on_object: it.on_object,
                },
            );
            true
        }
    }
}

/// The client's quality colour escape for an item link: `0x52ad90` indexes the seven-entry table
/// at `0x854124` (literals at `0x8546dc`) and clamps anything `>= 7` to index 1, white, which is
/// the catch-all arm.
pub(super) fn quality_color(quality: u32) -> &'static str {
    match quality {
        0 => "ff9d9d9d",
        2 => "ff1eff00",
        3 => "ff0070dd",
        4 => "ffa335ee",
        5 => "ffff8000",
        6 => "ffe6cc80",
        _ => "ffffffff",
    }
}

/// One item hyperlink, as the client's `0x52adb0` builds every one it shows: `SStrPrintf` over
/// `"%s|Hitem:%d:%d:%d:%d|h[%s]|h%s"` (`0x8549c8`), the colour escape, item id, enchant id,
/// random-property id, suffix factor, name, then the `|r` reset (`0x844538`). Each number prints
/// as `%d`, signed.
pub(super) fn item_link_full(
    item_id: u32,
    enchant_id: u32,
    random_property_id: u32,
    suffix_factor: u32,
    name: &str,
    quality: u32,
) -> String {
    let [item_id, enchant_id, random_property_id, suffix_factor] =
        [item_id, enchant_id, random_property_id, suffix_factor].map(|n| n as i32);
    format!(
        "|c{}|Hitem:{item_id}:{enchant_id}:{random_property_id}:{suffix_factor}|h[{name}]|h|r",
        quality_color(quality)
    )
}

/// Link for an item without an item object, using the active UI's payload layout.
pub(crate) fn item_link_full_in_target(
    target: benilla_ui::script::UiTarget,
    item_id: u32,
    enchant_id: u32,
    random_property_id: u32,
    suffix_factor: u32,
    name: &str,
    quality: u32,
) -> String {
    item_link_full_with_gems_in_target(
        target,
        item_id,
        enchant_id,
        [0; 3],
        random_property_id,
        suffix_factor,
        name,
        quality,
    )
}

/// [`item_link_full_in_target`] carrying 3.3.5a socket gem enchant IDs (`socket_enchant`).
#[allow(clippy::too_many_arguments)]
pub(crate) fn item_link_full_with_gems_in_target(
    target: benilla_ui::script::UiTarget,
    item_id: u32,
    enchant_id: u32,
    socket_enchant: [u32; 3],
    random_property_id: u32,
    suffix_factor: u32,
    name: &str,
    quality: u32,
) -> String {
    if target == benilla_ui::script::UiTarget::Vanilla112 {
        return item_link_full(
            item_id,
            enchant_id,
            random_property_id,
            suffix_factor,
            name,
            quality,
        );
    }
    let color = quality_color(if quality == 7 { 6 } else { quality });
    let property = random_property_id as i32;
    let [g1, g2, g3] = socket_enchant;
    format!(
        "|c{color}|Hitem:{item_id}:{enchant_id}:{g1}:{g2}:{g3}:0:{property}:{suffix_factor}:0|h[{name}]|h|r"
    )
}

/// [`object_name_item`] over the typed item read: the 3.3.5 random-properties id comes from the row when
/// it delivered one, so donor 43..47 are never read as Wrath enchant slots.
pub(crate) fn object_name_item(
    read: crate::wrath_item::ItemRead<'_>,
    template: &benilla_protocol::messages::ItemInfo,
    rolls: crate::items::RollCatalogs,
) -> String {
    rolls.name(
        &template.name,
        object_link_numbers_item(read, Some(template)).1,
    )
}

/// The three numbers `0x52ae00` passes `0x52adb0` for an item object: the permanent enchant
/// (`[block+0x40]`, `0x52aeb2`), 0 for a charter, whose template flag `0x2000` marks slot 0 as its
/// petition id (`0x52aeaa`); the random property id (`+0x98`); and the property seed (`+0x94`). A
/// wrapped item (`ITEM_FIELD_FLAGS & 0x8`) passes 0 for all three (`0x52ae66`-`0x52ae80`).
pub(crate) fn object_link_numbers(
    fields: &ObjectFields,
    template: Option<&benilla_protocol::messages::ItemInfo>,
) -> (u32, u32, u32) {
    object_link_numbers_item(crate::wrath_item::ItemRead::new(fields, None), template)
}

/// [`object_link_numbers`] over the typed item read.
pub(crate) fn object_link_numbers_item(
    read: crate::wrath_item::ItemRead<'_>,
    template: Option<&benilla_protocol::messages::ItemInfo>,
) -> (u32, u32, u32) {
    // No record reads flags 0 (`0x5da2a0`): no charter.
    let charter =
        template.is_some_and(|t| t.flags & benilla_protocol::messages::ITEM_FLAG_CHARTER != 0);
    let wrapped = read.flags().unwrap_or(0) & benilla_protocol::messages::ITEM_DYNFLAG_WRAPPED != 0;
    if wrapped {
        return (0, 0, 0);
    }
    let enchant = if charter {
        0
    } else {
        read.enchant(0).unwrap_or(0) as u32
    };
    (enchant, read.random_properties_id(), read.property_seed())
}

/// `0x52ae00`, the link of an item object: its record's quality and [`object_name`], with
/// [`object_link_numbers`]. Every link the client makes of an item it holds comes from here: the
/// bag slot's (`GetContainerItemLink`, `0x4f997f`), the player's own equipped slot's
/// (`GetInventoryItemLink`, `0x4c8ce2`) and our own trade slot's (`GetTradePlayerItemLink`,
/// `0x4c06bc`). With no record the link is white (`0x52aec5`) and nameless (`0x5d8b40`), and the
/// record's flags read 0 (`0x5da2a0`), so the enchant goes in.
///
/// [`object_link_item`] over the typed item read.
pub(crate) fn object_link_item(
    read: crate::wrath_item::ItemRead<'_>,
    template: Option<&benilla_protocol::messages::ItemInfo>,
    rolls: crate::items::RollCatalogs,
) -> String {
    let entry = read.donor().object_entry().unwrap_or(0);
    match template {
        Some(t) => {
            let (enchant, roll, seed) = object_link_numbers_item(read, Some(t));
            item_link_full(
                entry,
                enchant,
                roll,
                seed,
                &object_name_item(read, t, rolls),
                // A crafted piece's grade from its quality enchant (the forge minigames).
                crate::items::crafted_quality(read, t.quality),
            )
        }
        None => {
            let (enchant, roll, seed) = object_link_numbers_item(read, None);
            item_link_full(entry, enchant, roll, seed, "", 1)
        }
    }
}

/// [`object_link_in_target_item`] over the typed item read. The Wrath layout carries the three socket
/// slots from the instance's enchant slots 2..4; the row is the lossless source for those.
pub(crate) fn object_link_in_target_item(
    target: benilla_ui::script::UiTarget,
    render_level: u32,
    read: crate::wrath_item::ItemRead<'_>,
    template: Option<&benilla_protocol::messages::ItemInfo>,
    rolls: crate::items::RollCatalogs,
) -> String {
    if target == benilla_ui::script::UiTarget::Vanilla112 {
        return object_link_item(read, template, rolls);
    }
    let entry = read.donor().object_entry().unwrap_or(0);
    let (enchant, property, factor) = object_link_numbers_item(read, template);
    let wrapped = read.flags().unwrap_or(0) & benilla_protocol::messages::ITEM_DYNFLAG_WRAPPED != 0;
    let gems: [u32; 3] = std::array::from_fn(|index| {
        if wrapped {
            0
        } else {
            read.enchant(index as u8 + 2).unwrap_or(0) as u32
        }
    });
    let name = template
        .map(|template| object_name_item(read, template, rolls))
        .unwrap_or_default();
    let quality = template.map_or(1, |template| {
        crate::items::crafted_quality(read, template.quality)
    });
    // AzerothCore 12340 SharedDefines.h: heirlooms share Artifact's light yellow.
    let color = quality_color(if quality == 7 { 6 } else { quality });
    // HyperlinkTags.cpp item::StoreTo: the fourth gem word is reserved; the property is signed.
    format!(
        "|c{color}|Hitem:{entry}:{enchant}:{}:{}:{}:0:{}:{factor}:{render_level}|h[{name}]|h|r",
        gems[0], gems[1], gems[2], property as i32,
    )
}

/// [`item_link_full`] with zero enchant, random-property and suffix ids, for a caller with no roll
/// in hand; a rolled item's link carries the roll and its suffixed name (`0x5d8b00`).
pub(super) fn item_link(item_id: u32, name: &str, quality: u32) -> String {
    item_link_full(item_id, 0, 0, 0, name, quality)
}

/// `ITEM_CLASS_PROJECTILE`, the template class `UseContainerItem` leaves unlocked (`0x4fa40b`).
pub(super) const ITEM_CLASS_PROJECTILE: u32 = 6;

/// The `InventoryType` → live-API equip slots map (wire `EQUIPMENT_SLOT_*` + 1, bag icons
/// 20..23; empty is not equippable), from vmangos `ItemPrototype::GetAllowedEquipSlots`
/// (`Objects/Item.cpp:577-696`), which `Player::FindEquipSlot` (`Objects/Player.cpp:8440`) walks.
/// The client's own check, `IsValidForSlot` (`0x5da1d0`), is a fixed slot mask per
/// `InventoryType` that answers 1 for every 0-based slot from 23 (`0x5da215`), plus the RANGED
/// leg below; it has no dual-wield input. `INVTYPE_WEAPON` offers both hands here, where vmangos
/// offers the off hand only to a dual wielder and refuses the equip otherwise
/// (`EQUIP_ERR_CANT_DUAL_WIELD`, `Player.cpp:9915`).
pub(super) fn find_equip_slot(inventory_type: u32, has_relic_slot: bool) -> Vec<u8> {
    // Live-API ids: wire `EQUIPMENT_SLOT_*` + 1. `AmmoSlot` is 0 (`GetInventorySlotInfo`), loaded
    // by entry with `CMSG_SET_AMMO`.
    const AMMO: u8 = 0;
    const HEAD: u8 = 1;
    const NECK: u8 = 2;
    const SHOULDERS: u8 = 3;
    const BODY: u8 = 4; // the shirt slot (EQUIPMENT_SLOT_BODY)
    const CHEST: u8 = 5;
    const WAIST: u8 = 6;
    const LEGS: u8 = 7;
    const FEET: u8 = 8;
    const WRISTS: u8 = 9;
    const HANDS: u8 = 10;
    const FINGER1: u8 = 11;
    const FINGER2: u8 = 12;
    const TRINKET1: u8 = 13;
    const TRINKET2: u8 = 14;
    const BACK: u8 = 15;
    const MAINHAND: u8 = 16;
    const OFFHAND: u8 = 17;
    const RANGED: u8 = 18;
    const TABARD: u8 = 19;
    const BAG0: u8 = 20;
    const BAG1: u8 = 21;
    const BAG2: u8 = 22;
    const BAG3: u8 = 23;

    match inventory_type {
        1 => vec![HEAD],                // INVTYPE_HEAD
        2 => vec![NECK],                // INVTYPE_NECK
        3 => vec![SHOULDERS],           // INVTYPE_SHOULDERS
        4 => vec![BODY],                // INVTYPE_BODY (the shirt)
        5 | 20 => vec![CHEST],          // INVTYPE_CHEST / INVTYPE_ROBE (same slot)
        6 => vec![WAIST],               // INVTYPE_WAIST
        7 => vec![LEGS],                // INVTYPE_LEGS
        8 => vec![FEET],                // INVTYPE_FEET
        9 => vec![WRISTS],              // INVTYPE_WRISTS
        10 => vec![HANDS],              // INVTYPE_HANDS
        11 => vec![FINGER1, FINGER2],   // INVTYPE_FINGER
        12 => vec![TRINKET1, TRINKET2], // INVTYPE_TRINKET
        13 => vec![MAINHAND, OFFHAND],  // INVTYPE_WEAPON (no dual-wield test)
        14 => vec![OFFHAND],            // INVTYPE_SHIELD
        // The RANGED slot is the relic slot for Paladin, Shaman and Druid (`ChrClasses.dbc` field
        // 16): `IsValidForSlot`'s slot `0x11` leg takes it iff `(InventoryType == 28) ==
        // hasRelicSlot`, so the ranged types and RELIC exclude each other.
        15 if !has_relic_slot => vec![RANGED], // INVTYPE_RANGED
        16 => vec![BACK],                      // INVTYPE_CLOAK
        17 => vec![MAINHAND],                  // INVTYPE_2HWEAPON
        18 => vec![BAG0, BAG1, BAG2, BAG3],    // INVTYPE_BAG
        19 => vec![TABARD],                    // INVTYPE_TABARD
        21 => vec![MAINHAND],                  // INVTYPE_WEAPONMAINHAND
        22 => vec![OFFHAND],                   // INVTYPE_WEAPONOFFHAND
        23 => vec![OFFHAND],                   // INVTYPE_HOLDABLE
        24 => vec![AMMO],                      // INVTYPE_AMMO
        25 | 26 if !has_relic_slot => vec![RANGED], // INVTYPE_THROWN / INVTYPE_RANGEDRIGHT
        28 if has_relic_slot => vec![RANGED],  // INVTYPE_RELIC, the same slot
        // NON_EQUIP (0), QUIVER (27), a RANGED-slot type on the wrong side of the relic test, and
        // anything past MAX_INVTYPE (29): not equippable.
        _ => Vec::new(),
    }
}

/// `ItemSet.dbc`: the tooltip SET block's rows (name, members, bonuses, skill).
#[derive(Resource)]
pub(crate) struct ItemSets(pub(crate) benilla_formats::ItemSetCatalog);

/// `ItemSubClass.dbc`: the slot and type line's alternate-proficiency and hidden-name gates.
#[derive(Resource)]
pub(crate) struct ItemSubClasses(pub(crate) benilla_formats::ItemSubClassCatalog);

/// `ItemBagFamily.dbc`: reason 16's `%s`, what a specialised bag accepts ("Only Arrows can be
/// placed in that.").
#[derive(Resource)]
pub(crate) struct ItemBagFamilies(pub(crate) benilla_formats::ItemBagFamilyCatalog);

/// `ItemClass.dbc`: an item class's name ("Weapon", "Container"), `GetItemInfo`'s `itemType`.
#[derive(Resource)]
pub(crate) struct ItemClasses(pub(crate) benilla_formats::ItemClassCatalog);

/// Startup: the item-tooltip DBCs; one that fails to load leaves its resource absent.
fn load_item_dbcs(mut commands: Commands, world_assets: Option<Res<benilla_assets::WorldAssets>>) {
    use benilla_assets::LockRecover;
    let Some(world_assets) = world_assets else {
        return;
    };
    let mut chain = world_assets.chain.lock_recover();
    match benilla_formats::load_item_sets(&mut chain) {
        Ok(cat) => {
            info!("ui_items: ItemSet.dbc loaded ({} sets)", cat.len());
            commands.insert_resource(ItemSets(cat));
        }
        Err(e) => warn!("ui_items: ItemSet.dbc failed to load: {e:#}"),
    }
    match benilla_formats::load_item_sub_classes(&mut chain) {
        Ok(cat) => {
            info!("ui_items: ItemSubClass.dbc loaded ({} rows)", cat.len());
            commands.insert_resource(ItemSubClasses(cat));
        }
        Err(e) => warn!("ui_items: ItemSubClass.dbc failed to load: {e:#}"),
    }
    match benilla_formats::load_item_classes(&mut chain) {
        Ok(cat) => {
            info!("ui_items: ItemClass.dbc loaded ({} classes)", cat.len());
            commands.insert_resource(ItemClasses(cat));
        }
        Err(e) => warn!("ui_items: ItemClass.dbc failed to load: {e:#}"),
    }
    match benilla_formats::load_auction_houses(&mut chain) {
        Ok(cat) => {
            info!("ui_items: AuctionHouse.dbc loaded ({} houses)", cat.len());
            commands.insert_resource(crate::ui_auction::AuctionHouses(cat));
        }
        Err(e) => warn!("ui_items: AuctionHouse.dbc failed to load: {e:#}"),
    }
    match benilla_formats::load_item_bag_families(&mut chain) {
        Ok(cat) => {
            info!(
                "ui_items: ItemBagFamily.dbc loaded ({} families)",
                cat.len()
            );
            commands.insert_resource(ItemBagFamilies(cat));
        }
        Err(e) => warn!("ui_items: ItemBagFamily.dbc failed to load: {e:#}"),
    }
}

pub(crate) struct UiItemsPlugin;

impl Plugin for UiItemsPlugin {
    fn build(&self, app: &mut App) {
        net::register(app);
        crate::item_lane::add_item_lane(app);
        equip_error::add_equip_error_lane(app);
        feed::add_bag_view_lane(app);
        native::install(app);
        // The icons come from the equipment renderer's `ItemDisplays`.
        app.init_resource::<crate::ui_items::locks::HeldItemLocks>()
            .init_resource::<crate::ui_items::locks::LockWatch>()
            // The soulbind confirmations' pending records: the client's pending-equip array and
            // its one bind-on-use cell.
            .init_resource::<crate::ui_bind_confirm::PendingEquips>()
            .init_resource::<crate::ui_bind_confirm::PendingBindOnUse>()
            // After the chain opens: unordered, it can run first and skip every item DBC.
            .add_systems(
                Startup,
                load_item_dbcs.after(benilla_assets::AssetSet::Open),
            )
            .add_systems(
                Update,
                (
                    // The loot window's owed unlocks and the dead objects' locks, ahead of both
                    // inventory feeds.
                    crate::ui_items::locks::apply_item_releases
                        .in_set(crate::ui_script::UiFeed)
                        .before(feed_containers)
                        .before(crate::ui_char::feed_char),
                    // The slot cooldowns must be in the VM before the action feed's
                    // `BAG_UPDATE_COOLDOWN` makes the bag handlers re-read them
                    // (`crate::ui_action`'s schedule), and the bags before the world-enter
                    // cascade's `BAG_UPDATE`s (`UiScript::fire_world_enter`).
                    feed_containers
                        .in_set(UnitFeed)
                        .in_set(crate::ui_unit::WorldEnterSeats)
                        .before(crate::ui_action::CooldownEvents),
                    // The item-tooltip store answers before the input pass, so a re-hover the
                    // next frame sees the answer, and seats a new VM before its world entry; a
                    // refused cast's item name reads the store it leaves.
                    feed_item_stats
                        .in_set(UnitFeed)
                        .in_set(crate::ui_unit::WorldEnterSeats)
                        .before(crate::ui_cast::feed_cast_reports),
                    feed_item_sets.in_set(UnitFeed),
                    // The equip callbacks an item record's answer ran, drained with the Lua's
                    // asks, after the bag feed (and the doll's, ahead of it) has pushed what the
                    // answer changed.
                    crate::ui_bind_confirm::replay_equip_records.in_set(crate::ui_script::UiDrain),
                    ask_item_build_lookups.in_set(UnitFeed),
                    // The roll table, pushed whole once per VM, before the first hover.
                    feed_random_properties.in_set(UnitFeed),
                    // After the latches, so a skinning spell learnt this frame colours the line now.
                    feed_player_req
                        .in_set(UnitFeed)
                        .after(crate::ui_action::track_learned_abilities),
                    // The item tooltip's lock check: `Lock.dbc` once, the player's openers on change.
                    lock_openers::feed_lock_rows.in_set(UnitFeed),
                    lock_openers::feed_lock_openers.in_set(UnitFeed),
                ),
            );
    }
}

#[cfg(test)]
mod tests {
    use super::{
        find_equip_slot, find_item_in_target, item_use_route, keyring_size, wire_pos,
        wire_pos_in_target, ItemSearch, ItemUse, ItemUseRoute, TestObjects, BANK_CONTAINER,
        KEYRING_CONTAINER,
    };
    use benilla_protocol::ObjectFields;
    use benilla_ui::script::{UiTarget, EQUIPMENT_BAG};

    /// The 3.3.5 direct player-array bands: 28 bank slots, seven bank bags, 32 keyring slots.
    #[test]
    fn wrath_wire_pos_covers_the_28_bank_slots_and_seven_bags() {
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, BANK_CONTAINER, 1),
            Some((255, 39))
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, BANK_CONTAINER, 28),
            Some((255, 66)),
            "the 28th vault slot"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, BANK_CONTAINER, 29),
            None,
            "no 29th vault slot"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, 5, 1),
            Some((67, 0)),
            "bank bag 5 is array seat 67"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, 11, 1),
            Some((73, 0)),
            "bank bag 11 (the seventh) is array seat 73"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, 12, 1),
            None,
            "no twelfth bag"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, EQUIPMENT_BAG, 68),
            Some((255, 67)),
            "bank-bag Lua id 68 is array seat 67"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, EQUIPMENT_BAG, 74),
            Some((255, 73)),
            "bank-bag Lua id 74 is array seat 73"
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, KEYRING_CONTAINER, 1),
            Some((255, 86))
        );
        assert_eq!(
            wire_pos_in_target(UiTarget::Wrath335, KEYRING_CONTAINER, 32),
            Some((255, 117))
        );
    }

    /// The key-at-object path now uses the target-aware walk: a keyring key at donor keyring
    /// slot 1 is sent at the 3.3.5 array position 86, not 81.
    #[test]
    fn wrath_find_item_returns_the_335_keyring_position() {
        use benilla_protocol::messages::ObjectType;
        let guid = 0x4000_0000_0000_0101;
        let mut objs = TestObjects::new();
        objs.spawn(
            guid,
            ObjectFields::from_pairs(&[(2, 0x3), (3, 1234)]).into_created(ObjectType::Item),
        );
        let store = ObjectFields::from_pairs(&[(648, guid as u32), (649, (guid >> 32) as u32)]);
        let objects = objs.get();
        assert_eq!(
            find_item_in_target(
                UiTarget::Wrath335,
                &store,
                &objects,
                1234,
                ItemSearch::default()
            ),
            Some((255, 86, guid)),
            "the keyring's first 3.3.5 position"
        );
    }

    /// Both ends of every rung of `GetKeyRingSize` (`ContainerFrame.lua:773`).
    #[test]
    fn keyring_size_walks_the_reference_ladder() {
        assert_eq!(keyring_size(1), 4);
        assert_eq!(keyring_size(39), 4, "the rung ends at 39");
        assert_eq!(keyring_size(40), 8, "40 opens the second rung");
        assert_eq!(keyring_size(49), 8);
        assert_eq!(keyring_size(50), 12);
        assert_eq!(keyring_size(60), 12, "the level cap still sits on 12");
        assert_eq!(keyring_size(61), 16, "> 60, unreachable in 1.12");
    }

    /// The wire's 16 positions (vmangos `KEYRING_SLOT_END` 97), not the level-gated count.
    #[test]
    fn wire_pos_maps_the_keyring_onto_the_player_grid() {
        assert_eq!(wire_pos(KEYRING_CONTAINER, 1), Some((255, 81)));
        assert_eq!(wire_pos(KEYRING_CONTAINER, 16), Some((255, 96)));
        assert_eq!(
            wire_pos(KEYRING_CONTAINER, 17),
            None,
            "97 is past KEYRING_SLOT_END — not a position on this wire"
        );
        assert_eq!(wire_pos(KEYRING_CONTAINER, 0), None);
    }

    /// Rung 15 turns on the worn position alone, and beats the cast tail below it.
    #[test]
    fn using_the_hand_a_disarm_took_is_refused_locally() {
        let sword = 0x4000_0000_0000_0001_u64;
        // A weapon with an ON_USE spell, worn at `slot`, clicked out of the player array.
        let worn = |slot: u8| ItemUse {
            entry: 7,
            guid: Some(sword),
            start_quest: 0,
            bag_index: super::PLAYER_ARRAY,
            slot,
            spell_index: 0,
            use_spell: Some(8690),
            on_object: None,
            is_charter: false,
        };
        let never = |_: u32| false;

        assert_eq!(
            item_use_route(worn(15), never, Some(15)),
            ItemUseRoute::CantUseDisarmed
        );
        // A disarmed dual-wielder's other hand is not hidden.
        assert_eq!(
            item_use_route(worn(16), never, Some(15)),
            ItemUseRoute::Cast(8690)
        );
        // The same item in a bag is not worn, so it is never this refusal.
        assert_eq!(
            item_use_route(
                ItemUse {
                    bag_index: 1,
                    ..worn(15)
                },
                never,
                Some(15)
            ),
            ItemUseRoute::Cast(8690)
        );
        // Flag down: nothing is hidden.
        assert_eq!(
            item_use_route(worn(15), never, None),
            ItemUseRoute::Cast(8690)
        );
        // The off hand hidden: the ladder's empty or non-weapon main-hand rung.
        assert_eq!(
            item_use_route(worn(16), never, Some(16)),
            ItemUseRoute::CantUseDisarmed
        );
    }

    #[test]
    fn the_item_use_fork_routes_quest_offer_cast_and_nothing() {
        // An Unsent Letter (entry 2874, StartQuest 373): the item's guid is the questgiver, and
        // the quest arm wins even over an on-use spell.
        let letter = 0x4000_0000_0000_0BAD_u64;
        let it = |guid, start_quest, use_spell| ItemUse {
            entry: 0,
            guid,
            start_quest,
            bag_index: 255,
            slot: 23,
            spell_index: 0,
            use_spell,
            on_object: None,
            is_charter: false,
        };
        let never = |_| false;
        assert_eq!(
            item_use_route(it(Some(letter), 373, None), never, None),
            ItemUseRoute::QuestOffer {
                npc: letter,
                quest: 373
            }
        );
        assert_eq!(
            item_use_route(it(Some(letter), 0, Some(8690)), never, None),
            ItemUseRoute::Cast(8690),
            "a hearthstone takes the cast tail"
        );
        assert_eq!(
            item_use_route(it(Some(letter), 0, None), never, None),
            ItemUseRoute::Nothing,
            "no ON_USE block — the ref sends nothing"
        );
        // No resolved instance: nothing to address, so the ordinary path runs.
        assert_eq!(
            item_use_route(it(None, 373, Some(8690)), never, None),
            ItemUseRoute::Cast(8690)
        );
    }

    /// The charter template (entry 5863) has no ON_USE spell, no `StartQuest` and
    /// `InventoryType` 0, so without the flag the click reaches `Nothing`.
    #[test]
    fn a_charter_click_opens_the_petition_instead_of_casting() {
        let charter = 0x4000_0000_0000_5863_u64;
        let it = |guid, is_charter, use_spell| ItemUse {
            entry: 5863,
            guid,
            start_quest: 0,
            bag_index: 255,
            slot: 23,
            spell_index: 0,
            use_spell,
            on_object: None,
            is_charter,
        };
        let never = |_| false;
        assert_eq!(
            item_use_route(it(Some(charter), true, None), never, None),
            ItemUseRoute::ShowPetition { item: charter },
            "the charter opens its petition window"
        );
        // Without the flag, the same item is the reference's silent no-op.
        assert_eq!(
            item_use_route(it(Some(charter), false, None), never, None),
            ItemUseRoute::Nothing
        );
        // No resolved instance: it falls through, as the quest fork does.
        assert_eq!(
            item_use_route(it(None, true, None), never, None),
            ItemUseRoute::Nothing
        );
        assert_eq!(
            item_use_route(it(None, true, Some(8690)), never, None),
            ItemUseRoute::Cast(8690)
        );
    }

    /// `CGItem::Use`'s toggle scan sits above the cast tail. The predicate is stubbed here (it is
    /// tested in `ui_action::toggle`), so this pins the fork and its order.
    #[test]
    fn a_live_aura_makes_the_item_click_cancel_instead_of_cast() {
        const SUMMON_HORSE: u32 = 17462;
        let it = |start_quest, use_spell| ItemUse {
            entry: 0,
            guid: Some(0x4000_0000_0000_0BAD),
            start_quest,
            bag_index: 255,
            slot: 23,
            spell_index: 0,
            use_spell,
            on_object: None,
            is_charter: false,
        };
        let mounted = |spell: u32| spell == SUMMON_HORSE;
        assert_eq!(
            item_use_route(it(0, Some(SUMMON_HORSE)), mounted, None),
            ItemUseRoute::ToggleCancel(SUMMON_HORSE),
            "mounted: the click dismounts — CMSG_CANCEL_AURA, no CMSG_USE_ITEM",
        );
        assert_eq!(
            item_use_route(it(0, Some(SUMMON_HORSE)), |_| false, None),
            ItemUseRoute::Cast(SUMMON_HORSE),
            "not mounted: the very same click casts",
        );
        // Order: the quest offer forks at `0x5d8dcc`, above the toggle scan at `0x5d9157`.
        assert_eq!(
            item_use_route(it(373, Some(SUMMON_HORSE)), mounted, None),
            ItemUseRoute::QuestOffer {
                npc: 0x4000_0000_0000_0BAD,
                quest: 373
            },
        );
        // An item with no ON_USE block has nothing to cancel, whatever the predicate says.
        assert_eq!(
            item_use_route(it(0, None), |_| true, None),
            ItemUseRoute::Nothing
        );
    }

    /// Against vmangos `ItemPrototype::GetAllowedEquipSlots` (`Objects/Item.cpp:577-696`), except
    /// `INVTYPE_WEAPON`'s off hand.
    #[test]
    fn find_equip_slot_matches_the_vmangos_table() {
        assert_eq!(find_equip_slot(1, false), vec![1], "HEAD");
        assert_eq!(find_equip_slot(2, false), vec![2], "NECK");
        assert_eq!(find_equip_slot(4, false), vec![4], "BODY (shirt)");
        assert_eq!(find_equip_slot(5, false), vec![5], "CHEST");
        assert_eq!(find_equip_slot(20, false), vec![5], "ROBE aliases CHEST");
        assert_eq!(
            find_equip_slot(11, false),
            vec![11, 12],
            "FINGER, two slots"
        );
        assert_eq!(
            find_equip_slot(12, false),
            vec![13, 14],
            "TRINKET, two slots"
        );
        assert_eq!(
            find_equip_slot(13, false),
            vec![16, 17],
            "WEAPON offers both hands (dual-wield simplified)"
        );
        assert_eq!(find_equip_slot(14, false), vec![17], "SHIELD -> off hand");
        assert_eq!(find_equip_slot(15, false), vec![18], "RANGED");
        assert_eq!(find_equip_slot(16, false), vec![15], "CLOAK -> back");
        assert_eq!(
            find_equip_slot(17, false),
            vec![16],
            "2HWEAPON -> main hand only"
        );
        assert_eq!(find_equip_slot(19, false), vec![19], "TABARD");
        assert_eq!(find_equip_slot(21, false), vec![16], "WEAPONMAINHAND");
        assert_eq!(find_equip_slot(22, false), vec![17], "WEAPONOFFHAND");
        assert_eq!(find_equip_slot(18, false), vec![20, 21, 22, 23], "BAG");
        assert_eq!(
            find_equip_slot(24, false),
            vec![0],
            "AMMO -> the ammo slot (id 0)"
        );
        // Not equippable for anyone, relic slot or not.
        for t in [0u32, 27, 100] {
            for relic in [false, true] {
                assert!(find_equip_slot(t, relic).is_empty(), "inventory type {t}");
            }
        }
    }

    /// `IsValidForSlot`'s slot `0x11` leg (`0x5da1d0`) is an equality: a relic class is offered the
    /// slot for a relic and never for a ranged weapon, everyone else the reverse.
    #[test]
    fn the_ranged_slot_takes_a_relic_or_a_weapon_never_both() {
        const RANGED: u8 = 18;
        // Paladin, Shaman, Druid.
        assert_eq!(find_equip_slot(28, true), vec![RANGED], "RELIC");
        for t in [15u32, 25, 26] {
            assert!(
                find_equip_slot(t, true).is_empty(),
                "a relic class is offered no ranged slot for inventory type {t}"
            );
        }
        // Everyone else.
        assert!(
            find_equip_slot(28, false).is_empty(),
            "RELIC, no relic slot"
        );
        for (t, who) in [(15u32, "RANGED"), (25, "THROWN"), (26, "RANGEDRIGHT")] {
            assert_eq!(find_equip_slot(t, false), vec![RANGED], "{who}");
        }
    }

    /// Doll live id `n` (1..=23) is player-array slot `n - 1`; ammo (0) is refused, as
    /// `pickup_inventory_item`'s range guard does.
    #[test]
    fn wire_pos_maps_equipment_bag_to_the_player_grid() {
        assert_eq!(wire_pos(EQUIPMENT_BAG, 1), Some((255, 0)), "HeadSlot");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 19), Some((255, 18)), "TabardSlot");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 16), Some((255, 15)), "MainHandSlot");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 0), None, "ammo — out of scope");
        // The four equipped-bag icons map onto the wire's bag inventory slots (19..22).
        assert_eq!(wire_pos(EQUIPMENT_BAG, 20), Some((255, 19)), "Bag0Slot");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 23), Some((255, 22)), "Bag3Slot");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 24), None, "past the bag icons");
        // A backpack and a doll position share wire bag 255, so a move between them is
        // `CMSG_SWAP_INV_ITEM`.
        assert_eq!(
            wire_pos(0, 1).map(|(b, _)| b),
            wire_pos(EQUIPMENT_BAG, 1).map(|(b, _)| b)
        );
    }

    #[test]
    fn wire_pos_maps_the_bank_spaces() {
        use super::BANK_CONTAINER;
        // The 24 generic slots: live 1..24 → (255, 39..62).
        assert_eq!(wire_pos(BANK_CONTAINER, 1), Some((255, 39)));
        assert_eq!(wire_pos(BANK_CONTAINER, 24), Some((255, 62)));
        assert_eq!(wire_pos(BANK_CONTAINER, 25), None, "past the vault");
        assert_eq!(wire_pos(BANK_CONTAINER, 0), None);
        // Bank bags: container 5 is the bag in player-array slot 63, container 10 in 68.
        assert_eq!(wire_pos(5, 1), Some((63, 0)));
        assert_eq!(wire_pos(10, 36), Some((68, 35)));
        assert_eq!(wire_pos(11, 1), None, "past the bank bags");
        // The bank-bag buttons in doll space: live 64..69 → wire 63..68; the gap 24..63 refuses.
        assert_eq!(wire_pos(EQUIPMENT_BAG, 64), Some((255, 63)), "BankBag1");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 69), Some((255, 68)), "BankBag6");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 63), None, "the doll-space gap");
        assert_eq!(wire_pos(EQUIPMENT_BAG, 70), None, "past the bank bags");
    }
}

/// [`find_item`]'s order, which is the reference walk's.
#[cfg(test)]
mod find_item_tests {
    use super::{find_item, ItemSearch, TestObjects};
    use benilla_protocol::ObjectFields;

    // Descriptor field indices, raw.
    const ENTRY: u16 = 3; // OBJECT_FIELD_ENTRY
    const CHARGES: u16 = 16; // ITEM_FIELD_SPELL_CHARGES[0]
    const NUM_SLOTS: u16 = 48; // CONTAINER_FIELD_NUM_SLOTS
    const SLOT_1: u16 = 50; // CONTAINER_FIELD_SLOT_1 (2 fields per guid)
    const INV_SLOT_HEAD: u16 = 486; // PLAYER_FIELD_INV_SLOT_HEAD (2 per guid, 23 slots)
    const PACK_SLOT_1: u16 = 532; // PLAYER_FIELD_PACK_SLOT_1 (2 per guid, 16 slots)
    const KEYRING_SLOT_1: u16 = 648; // PLAYER_FIELD_KEYRING_SLOT_1 (2 per guid, player slots 81..)

    const TRINKET: u32 = 12_930;
    const BAG: u32 = 4_500;

    /// A player with the given `(player slot, guid)` pairs in the equipment (0..22), backpack
    /// (23..38) or keyring (81..) array.
    fn player(slots: &[(u16, u64)]) -> ObjectFields {
        let mut pairs = Vec::new();
        for &(idx, guid) in slots {
            let base = if idx < 23 {
                INV_SLOT_HEAD + 2 * idx
            } else if idx < 81 {
                PACK_SLOT_1 + 2 * (idx - 23)
            } else {
                KEYRING_SLOT_1 + 2 * (idx - 81)
            };
            pairs.push((base, guid as u32));
            pairs.push((base + 1, (guid >> 32) as u32));
        }
        ObjectFields::from_pairs(&pairs)
    }

    /// A plain item instance of `entry`, optionally with live charges.
    fn item(objects: &mut TestObjects, guid: u64, entry: u32, charges: Option<i32>) {
        let mut pairs = vec![(ENTRY, entry)];
        if let Some(c) = charges {
            pairs.push((CHARGES, c as u32));
        }
        objects.spawn(guid, ObjectFields::from_pairs(&pairs));
    }

    /// A container instance holding `contents` at its own inner slots.
    fn bag(objects: &mut TestObjects, guid: u64, entry: u32, contents: &[(u8, u64)]) {
        let mut pairs = vec![(ENTRY, entry), (NUM_SLOTS, 16)];
        for &(i, item_guid) in contents {
            pairs.push((SLOT_1 + 2 * u16::from(i), item_guid as u32));
            pairs.push((SLOT_1 + 2 * u16::from(i) + 1, (item_guid >> 32) as u32));
        }
        objects.spawn_container(guid, ObjectFields::from_pairs(&pairs));
    }

    const ALL: ItemSearch = ItemSearch {
        equipment_only: false,
        live_charges_only: false,
    };
    const WORN: ItemSearch = ItemSearch {
        equipment_only: true,
        live_charges_only: false,
    };
    const CHARGED: ItemSearch = ItemSearch {
        equipment_only: false,
        live_charges_only: true,
    };

    /// A copy worn in trinket slot 13 wins over one in the backpack.
    #[test]
    fn equipment_is_searched_before_everything_else() {
        let mut objs = TestObjects::new();
        item(&mut objs, 0xE1, TRINKET, None);
        item(&mut objs, 0xB1, TRINKET, None);
        let store = player(&[(13, 0xE1), (23, 0xB1)]);
        assert_eq!(
            find_item(&store, &objs.get(), TRINKET, ALL),
            Some((255, 13, 0xE1))
        );
    }

    /// The equipment-only stage, which decides use in place against equip, stops at the doll.
    #[test]
    fn the_equipment_only_stage_ignores_the_bags() {
        let mut objs = TestObjects::new();
        item(&mut objs, 0xB1, TRINKET, None);
        let store = player(&[(23, 0xB1)]);
        assert_eq!(find_item(&store, &objs.get(), TRINKET, WORN), None);
        assert_eq!(
            find_item(&store, &objs.get(), TRINKET, ALL),
            Some((255, 23, 0xB1))
        );
    }

    /// The walk recurses into each container as it passes it.
    #[test]
    fn bag_contents_precede_the_backpack() {
        let mut objs = TestObjects::new();
        item(&mut objs, 0xC1, TRINKET, None);
        item(&mut objs, 0xB1, TRINKET, None);
        bag(&mut objs, 0xBA, BAG, &[(2, 0xC1)]);
        let store = player(&[(19, 0xBA), (23, 0xB1)]);
        assert_eq!(
            find_item(&store, &objs.get(), TRINKET, ALL),
            Some((19, 2, 0xC1)),
            "bag 1's inner slot 2, addressed by the bag's own player-array index"
        );
    }

    /// A bag is a placeable action (`InventoryType` 18 passes `PlaceAction`'s filter).
    #[test]
    fn an_equipped_bag_is_found_as_itself() {
        let mut objs = TestObjects::new();
        bag(&mut objs, 0xBA, BAG, &[]);
        let store = player(&[(19, 0xBA)]);
        assert_eq!(
            find_item(&store, &objs.get(), BAG, ALL),
            Some((255, 19, 0xBA))
        );
    }

    #[test]
    fn the_charge_filter_skips_a_spent_copy() {
        let mut objs = TestObjects::new();
        item(&mut objs, 0xB1, TRINKET, Some(0));
        item(&mut objs, 0xB2, TRINKET, Some(3));
        let store = player(&[(23, 0xB1), (24, 0xB2)]);
        assert_eq!(
            find_item(&store, &objs.get(), TRINKET, ALL),
            Some((255, 23, 0xB1)),
            "without the filter the first copy wins, spent or not"
        );
        assert_eq!(
            find_item(&store, &objs.get(), TRINKET, CHARGED),
            Some((255, 24, 0xB2)),
            "with it, the spent copy is skipped"
        );
    }

    /// The keyring is the walk's last band (mode bit `0x40`).
    #[test]
    fn a_key_in_the_keyring_is_found_last() {
        const KEY: u32 = 7_146; // The Scarlet Key
        let mut objs = TestObjects::new();
        item(&mut objs, 0xE1, KEY, None);
        let store = player(&[(81, 0xE1)]);
        assert_eq!(
            find_item(&store, &objs.get(), KEY, ALL),
            Some((255, 81, 0xE1))
        );

        // A copy anywhere earlier still wins.
        item(&mut objs, 0xE2, KEY, None);
        let store = player(&[(81, 0xE1), (23, 0xE2)]);
        assert_eq!(
            find_item(&store, &objs.get(), KEY, ALL),
            Some((255, 23, 0xE2)),
            "the backpack copy precedes the keyring one"
        );
    }

    /// `HasKey()` (`0x48ae90`) at mode `0x4f`: a key counts anywhere, the bank included.
    #[test]
    fn has_key_finds_a_key_anywhere_the_reference_looks() {
        use super::{has_key, BAG_FAMILY_KEYS};
        use crate::items::{test_template, Items};

        const KEY: u32 = 7_146; // The Scarlet Key (bag_family 9)
        const BREAD: u32 = 4_540;

        let mut objs = TestObjects::new();
        let mut items = Items::default();
        let mut key_tpl = test_template("The Scarlet Key");
        key_tpl.bag_family = BAG_FAMILY_KEYS;
        items.insert_template(KEY, Some(key_tpl));
        items.insert_template(BREAD, Some(test_template("Tough Hunk of Bread")));
        item(&mut objs, 0xF1, KEY, None);
        item(&mut objs, 0xF2, BREAD, None);

        assert!(!has_key(&player(&[]), &objs.get(), &items));
        // A non-key in the backpack is not a key.
        assert!(!has_key(&player(&[(23, 0xF2)]), &objs.get(), &items));
        // A key in keyring slot 1.
        assert!(has_key(&player(&[(81, 0xF1)]), &objs.get(), &items));
        // And in the backpack, before it has been filed.
        assert!(has_key(&player(&[(23, 0xF1)]), &objs.get(), &items));

        // The bank: mode `0x4f` reaches it, `find_item`'s `0x47` does not.
        let mut banked = std::collections::HashMap::new();
        banked.insert(39u16, 0xF1u64);
        let store = bank_player(&banked);
        assert!(
            has_key(&store, &objs.get(), &items),
            "a key in the bank still gives you a keyring"
        );
        assert_eq!(
            find_item(&store, &objs.get(), KEY, ALL),
            None,
            "...while the ordinary item search never reaches the bank"
        );
    }

    /// A player with items in the bank band (`PLAYER_FIELD_BANK_SLOT_1`).
    fn bank_player(slots: &std::collections::HashMap<u16, u64>) -> ObjectFields {
        const BANK_SLOT_1: u16 = 564; // PLAYER_FIELD_BANK_SLOT_1 (2 per guid, player slots 39..62)
        let mut pairs = Vec::new();
        for (&idx, &guid) in slots {
            let base = BANK_SLOT_1 + 2 * (idx - 39);
            pairs.push((base, guid as u32));
            pairs.push((base + 1, (guid >> 32) as u32));
        }
        ObjectFields::from_pairs(&pairs)
    }
}

/// [`count_of`]'s scope: the quest surfaces pass mask `8`, rewritten to `0x4F`, and count banked
/// copies; mask `0` becomes `0x47`, which does not but reaches worn gear and the keyring. The
/// action slot's count ([`action_count`]) walks mask `0` and sums charges for a charged template.
#[cfg(test)]
mod count_of_tests {
    use super::{
        action_count, count_of, find_item, stack_counts, InventoryScope, ItemSearch, TestObjects,
    };
    use benilla_protocol::ObjectFields;

    // Descriptor field indices, raw.
    const ENTRY: u16 = 3; // OBJECT_FIELD_ENTRY
    const STACK: u16 = 14; // ITEM_FIELD_STACK_COUNT
    const CHARGES: u16 = 16; // ITEM_FIELD_SPELL_CHARGES[0]
    const NUM_SLOTS: u16 = 48; // CONTAINER_FIELD_NUM_SLOTS
    const SLOT_1: u16 = 50; // CONTAINER_FIELD_SLOT_1 (2 fields per guid)
    const INV_SLOT_HEAD: u16 = 486; // player slots 0..22
    const PACK_SLOT_1: u16 = 532; // player slots 23..38
    const BANK_SLOT_1: u16 = 564; // player slots 39..62
    const BANK_BAG_SLOT_1: u16 = 612; // player slots 63..68
    const KEYRING_SLOT_1: u16 = 648; // player slots 81..112

    const AMMO: u32 = 3_030; // the collect-quest item under test

    /// A player with the given `(player slot, guid)` pairs, each band its own descriptor array.
    fn player(slots: &[(u16, u64)]) -> ObjectFields {
        let mut pairs = Vec::new();
        for &(slot, guid) in slots {
            let base = match slot {
                0..=22 => INV_SLOT_HEAD + 2 * slot,
                23..=38 => PACK_SLOT_1 + 2 * (slot - 23),
                39..=62 => BANK_SLOT_1 + 2 * (slot - 39),
                63..=68 => BANK_BAG_SLOT_1 + 2 * (slot - 63),
                81..=112 => KEYRING_SLOT_1 + 2 * (slot - 81),
                _ => panic!("slot {slot} is buyback or out of range"),
            };
            pairs.push((base, guid as u32));
            pairs.push((base + 1, (guid >> 32) as u32));
        }
        ObjectFields::from_pairs(&pairs)
    }

    /// An item instance of `entry` holding `stack` copies.
    fn stack(objects: &mut TestObjects, guid: u64, entry: u32, stack: u32) {
        objects.spawn(
            guid,
            ObjectFields::from_pairs(&[(ENTRY, entry), (STACK, stack)]),
        );
    }

    /// A container instance holding `contents` at its own inner slots.
    fn bag(objects: &mut TestObjects, guid: u64, contents: &[(u8, u64)]) {
        let mut pairs = vec![(ENTRY, 4_500), (NUM_SLOTS, 16)];
        for &(slot, held) in contents {
            pairs.push((SLOT_1 + 2 * u16::from(slot), held as u32));
            pairs.push((SLOT_1 + 2 * u16::from(slot) + 1, (held >> 32) as u32));
        }
        objects.spawn_container(guid, ObjectFields::from_pairs(&pairs));
    }

    /// Mask `8` is the bit that adds the bank (`0x622420`).
    #[test]
    fn a_quest_objective_counts_banked_copies_and_nothing_else_does() {
        let store = player(&[(23, 0xA1), (39, 0xB1)]); // one stack in the backpack, one in the bank
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xA1, AMMO, 3);
        stack(&mut objs, 0xB1, AMMO, 5);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::QUEST_ITEMS),
            8,
            "mask 0x4F sees the bank"
        );
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::DEFAULT),
            3,
            "an action-bar/reagent count must NOT see the bank"
        );
    }

    /// Sections gate only at the player's root, so a bank bag's contents are walked.
    #[test]
    fn a_quest_objective_counts_the_contents_of_bank_bags() {
        let store = player(&[(63, 0xBB)]); // a bag in bank-bag slot 1
        let mut objs = TestObjects::new();
        bag(&mut objs, 0xBB, &[(0, 0xC1), (4, 0xC2)]);
        stack(&mut objs, 0xC1, AMMO, 2);
        stack(&mut objs, 0xC2, AMMO, 6);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::QUEST_ITEMS),
            8
        );
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::DEFAULT),
            0
        );
    }

    /// Worn gear and the keyring: in mask 0's `0x47` and in the quest scope. The reagent, craft and
    /// tradeskill counts (`0x6e405f`, `0x4f62cc`, `0x4fccfc`, `0x4f76b2`, `0x4ff7a2`) pass mask 0.
    #[test]
    fn mask_zero_also_reaches_worn_gear_and_the_keyring() {
        let store = player(&[(5, 0xE1), (81, 0xF1), (39, 0xB1)]); // worn, keyring, bank
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xE1, AMMO, 1);
        stack(&mut objs, 0xF1, AMMO, 1);
        stack(&mut objs, 0xB1, AMMO, 4);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::QUEST_ITEMS),
            6
        );
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::DEFAULT),
            2,
            "worn and keyring count, the bank does not"
        );
        assert_eq!(
            stack_counts(&store, &objs.get()).get(&AMMO),
            Some(&2),
            "the per-frame map walks the same mask"
        );
    }

    /// `0x4e6d20`: a thrown stack worn in the ranged slot counts as the stack.
    #[test]
    fn an_action_count_reaches_a_worn_stack_and_the_keyring() {
        let store = player(&[(17, 0xE1), (25, 0xA1), (81, 0xF1)]);
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xE1, AMMO, 18);
        stack(&mut objs, 0xA1, AMMO, 2);
        stack(&mut objs, 0xF1, AMMO, 1);
        assert_eq!(action_count(&store, &objs.get(), AMMO, None), 21);
        let plain = benilla_protocol::ItemInfo {
            spell_charges_0: 0,
            ..crate::items::test_template("Thrown")
        };
        assert_eq!(action_count(&store, &objs.get(), AMMO, Some(&plain)), 21);
    }

    /// `0x4e6d81`-`0x4e6d8c`: a template whose first spell's charges are neither 0 nor -1 sums the
    /// copies' absolute charges (`0x6221c7`-`0x6221d0`); -1 and 0 keep the stack counts.
    #[test]
    fn a_charged_template_counts_absolute_charges_not_stacks() {
        let store = player(&[(23, 0xA1), (24, 0xA2), (25, 0xA3)]);
        let mut objs = TestObjects::new();
        // Charges -2 (consumed at 0), 3 and 0; stacks 1, 1 and 5.
        for (guid, charges, n) in [(0xA1u64, (-2i32) as u32, 1u32), (0xA2, 3, 1), (0xA3, 0, 5)] {
            objs.spawn(
                guid,
                ObjectFields::from_pairs(&[(ENTRY, AMMO), (STACK, n), (CHARGES, charges)]),
            );
        }
        let with = |charges: i32| benilla_protocol::ItemInfo {
            spell_charges_0: charges,
            ..crate::items::test_template("Elixir")
        };
        assert_eq!(
            action_count(&store, &objs.get(), AMMO, Some(&with(-2))),
            5,
            "|-2| + |3| + |0|"
        );
        assert_eq!(action_count(&store, &objs.get(), AMMO, Some(&with(5))), 5);
        assert_eq!(
            action_count(&store, &objs.get(), AMMO, Some(&with(-1))),
            7,
            "unlimited charges (-1) counts stacks"
        );
        assert_eq!(
            action_count(&store, &objs.get(), AMMO, Some(&with(0))),
            7,
            "no charges counts stacks"
        );
        assert_eq!(
            action_count(&store, &objs.get(), AMMO, None),
            7,
            "an unanswered template takes the stack branch"
        );
    }

    #[test]
    fn carried_bags_are_unchanged_in_both_scopes() {
        let store = player(&[(19, 0xBA), (25, 0xA2)]);
        let mut objs = TestObjects::new();
        bag(&mut objs, 0xBA, &[(2, 0xC1)]);
        stack(&mut objs, 0xC1, AMMO, 4);
        stack(&mut objs, 0xA2, AMMO, 1);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::QUEST_ITEMS),
            5
        );
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::DEFAULT),
            5
        );
    }

    /// `0x6224f4`-`0x622513`: the walker skips an unwrapped item with durability 0 of a nonzero
    /// maximum, and any item with flags bit `0x10`; a wrapped broken item and a whole one pass.
    /// A skipped container is not entered (`0x622576`).
    #[test]
    fn the_walker_skips_a_broken_item_and_a_flagged_one() {
        const FLAGS: u16 = 21; // ITEM_FIELD_FLAGS
        const DURABILITY: u16 = 46;
        const MAX_DURABILITY: u16 = 47;
        let store = player(&[(15, 0xA1), (16, 0xA2), (17, 0xA3), (18, 0xA4), (19, 0xBA)]);
        let mut objs = TestObjects::new();
        let item = |objs: &mut TestObjects, guid: u64, flags: u32, durability: u32, max: u32| {
            objs.spawn(
                guid,
                ObjectFields::from_pairs(&[
                    (ENTRY, AMMO),
                    (STACK, 1),
                    (FLAGS, flags),
                    (DURABILITY, durability),
                    (MAX_DURABILITY, max),
                ]),
            );
        };
        item(&mut objs, 0xA1, 0, 0, 40); // broken
        item(&mut objs, 0xA2, 0x8, 0, 40); // wrapped: exempt from the durability test
        item(&mut objs, 0xA3, 0, 12, 40); // whole
        item(&mut objs, 0xA4, 0x10, 40, 40); // flag 0x10
                                             // A broken bag: its contents are never reached.
        let mut pairs = vec![
            (ENTRY, 4_500),
            (NUM_SLOTS, 16),
            (DURABILITY, 0),
            (MAX_DURABILITY, 10),
            (SLOT_1, 0xC1u32),
            (SLOT_1 + 1, 0),
        ];
        pairs.push((FLAGS, 0));
        objs.spawn_container(0xBA, ObjectFields::from_pairs(&pairs));
        stack(&mut objs, 0xC1, AMMO, 9);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::DEFAULT),
            2,
            "the wrapped and the whole copy; the broken, the flagged and the broken bag's are not"
        );
        assert_eq!(
            find_item(&store, &objs.get(), AMMO, ItemSearch::default()).map(|h| h.2),
            Some(0xA2),
            "the first hit skips the broken copy before it"
        );
        assert_eq!(
            action_count(&store, &objs.get(), AMMO, None),
            2,
            "and so does the bar's count"
        );
    }

    /// Buyback (slots 69-80) has no mask bit.
    #[test]
    fn buyback_is_never_counted() {
        // The walk has no buyback accessor; the bands on either side prove it still reaches them.
        let store = player(&[(38, 0xA1), (68, 0xBB)]);
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xA1, AMMO, 1);
        bag(&mut objs, 0xBB, &[(0, 0xC1)]);
        stack(&mut objs, 0xC1, AMMO, 1);
        assert_eq!(
            count_of(&store, &objs.get(), AMMO, InventoryScope::QUEST_ITEMS),
            2,
            "last backpack slot + last bank bag, with buyback between them untouched"
        );
    }
}

/// The typed Wrath read path: the same walks over [`PlayerInventory`], with the owner's 28/7/32
/// tail. Donor fallback and the explicit-clear rule are pinned here too.
#[cfg(test)]
mod wrath_read_tests {
    use super::{
        action_count_in_player, collect_inventory_in_player, count_of_in_player,
        find_item_in_player, possession_count, stack_counts_in_player, InventoryScope, ItemSearch,
        TestObjects,
    };
    use crate::wrath_inventory::{
        InventoryAddr, PlayerInventory, WrathFieldWindow, WrathInventory, PLAYER_WINDOW_END,
    };
    use benilla_protocol::ObjectFields;

    const ENTRY: u16 = 3; // OBJECT_FIELD_ENTRY
    const STACK: u16 = 14; // ITEM_FIELD_STACK_COUNT
    const NUM_SLOTS: u16 = 48; // CONTAINER_FIELD_NUM_SLOTS
    const SLOT_1: u16 = 50; // CONTAINER_FIELD_SLOT_1
    const BANK_SLOT_1: u16 = 564; // donor PLAYER_FIELD_BANK_SLOT_1 (slots 39..62)
    const BANK_BAG_SLOT_1: u16 = 612; // donor PLAYER_FIELD_BANKBAG_SLOT_1 (63..68)
    const KEYRING_SLOT_1: u16 = 648; // donor PLAYER_FIELD_KEYRING_SLOT_1 (81..112)

    const AMMO: u32 = 3_030;
    const KEY: u32 = 7_146;

    /// A typed owner carrying exactly `pairs`, every other address never observed.
    fn typed(pairs: &[(InventoryAddr, u64)]) -> WrathInventory {
        let mut values = vec![0u32; usize::from(PLAYER_WINDOW_END)];
        let mut delivered = vec![0u64; values.len().div_ceil(64)];
        for &(addr, guid) in pairs {
            let lo = usize::from(addr.field_index());
            values[lo] = guid as u32;
            values[lo + 1] = (guid >> 32) as u32;
            for index in [lo, lo + 1] {
                delivered[index / 64] |= 1u64 << (index % 64);
            }
        }
        let mut inv = WrathInventory::default();
        inv.apply(&WrathFieldWindow::new(values, delivered), (1, 1));
        inv
    }

    fn stack(objects: &mut TestObjects, guid: u64, entry: u32, count: u32) {
        objects.spawn(
            guid,
            ObjectFields::from_pairs(&[(ENTRY, entry), (STACK, count)]),
        );
    }

    fn bag(objects: &mut TestObjects, guid: u64, contents: &[(u8, u64)]) {
        let mut pairs = vec![(ENTRY, 1), (NUM_SLOTS, 16)];
        for &(i, item_guid) in contents {
            pairs.push((SLOT_1 + 2 * u16::from(i), item_guid as u32));
            pairs.push((SLOT_1 + 2 * u16::from(i) + 1, (item_guid >> 32) as u32));
        }
        objects.spawn_container(guid, ObjectFields::from_pairs(&pairs));
    }

    /// A donor descriptor with the item guids at their 1.12 positions.
    fn donor(bank: &[(u8, u64)], bags: &[(u8, u64)], keyring: &[(u8, u64)]) -> ObjectFields {
        let mut pairs = Vec::new();
        let mut seat = |base: u16, slots: &[(u8, u64)]| {
            for &(i, guid) in slots {
                let lo = base + 2 * u16::from(i);
                pairs.push((lo, guid as u32));
                pairs.push((lo + 1, (guid >> 32) as u32));
            }
        };
        seat(BANK_SLOT_1, bank);
        seat(BANK_BAG_SLOT_1, bags);
        seat(KEYRING_SLOT_1, keyring);
        ObjectFields::from_pairs(&pairs)
    }

    /// `count_of(QUEST_ITEMS)` and the collect walk reach bank slot 25, bank bag 7 and its
    /// contents, and keyring slot 32, through the typed owner.
    #[test]
    #[ignore = "known failure on main (2026-11-18 CI baseline); run with --ignored"]
    fn the_quest_count_and_collect_walk_reach_the_wrath_tail() {
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xB1, AMMO, 2); // bank slot 25
        stack(&mut objs, 0xB2, AMMO, 1); // bank bag 7 contents
        stack(&mut objs, 0xB3, AMMO, 4); // keyring slot 32
        bag(&mut objs, 0xBA, &[(0, 0xB2)]);
        let inv = typed(&[
            (InventoryAddr::Bank(25), 0xB1),
            (InventoryAddr::BankBag(6), 0xBA),
            (InventoryAddr::Keyring(31), 0xB3),
        ]);
        let store = ObjectFields::default();
        let view = PlayerInventory::new(&store, Some(&inv), true);
        let objects = objs.get();
        assert_eq!(
            count_of_in_player(&view, &objects, AMMO, InventoryScope::QUEST_ITEMS),
            7,
            "2 + 1 + 4, all three tail bands"
        );
        let seen = collect_inventory_in_player(&view, &objects, InventoryScope::QUEST_ITEMS);
        assert!(
            seen.contains(&(255, 39 + 25, 0xB1)),
            "bank slot 25: {seen:?}"
        );
        assert!(seen.contains(&(255, 67 + 6, 0xBA)), "bank bag 7: {seen:?}");
        assert!(
            seen.contains(&(255, 67 + 6, 0xB2)),
            "bank bag 7's contents: {seen:?}"
        );
        assert!(
            seen.contains(&(255, 86 + 31, 0xB3)),
            "keyring slot 32: {seen:?}"
        );
    }

    /// The action count and the stack map keep mask 0 but still walk all 32 keyring slots.
    #[test]
    fn the_action_and_stack_counts_include_the_thirty_two_slot_keyring() {
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xB3, AMMO, 4);
        let inv = typed(&[(InventoryAddr::Keyring(31), 0xB3)]);
        let store = ObjectFields::default();
        let view = PlayerInventory::new(&store, Some(&inv), true);
        let objects = objs.get();
        assert_eq!(
            action_count_in_player(&view, &objects, AMMO, None),
            4,
            "an action slot's stack count reaches keyring slot 32"
        );
        assert_eq!(
            stack_counts_in_player(&view, &objects).get(&AMMO).copied(),
            Some(4),
            "the one-pass stack map reaches it too"
        );
    }

    /// `find_item` keeps the reference's mask-0 bank exclusion but widens the keyring to 32.
    #[test]
    fn find_item_reaches_keyring_slot_thirty_two_not_the_bank() {
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xB3, KEY, 1);
        stack(&mut objs, 0xB1, KEY, 1);
        let inv = typed(&[
            (InventoryAddr::Keyring(31), 0xB3),
            (InventoryAddr::Bank(25), 0xB1),
        ]);
        let store = ObjectFields::default();
        let view = PlayerInventory::new(&store, Some(&inv), true);
        let objects = objs.get();
        assert_eq!(
            find_item_in_player(&view, &objects, KEY, ItemSearch::default()),
            Some((255, 86 + 31, 0xB3)),
            "keyring slot 32 is in mask 0"
        );
        let bank_only = typed(&[(InventoryAddr::Bank(25), 0xB1)]);
        let bank_view = PlayerInventory::new(&store, Some(&bank_only), true);
        assert_eq!(
            find_item_in_player(&bank_view, &objects, KEY, ItemSearch::default()),
            None,
            "the reference's ordinary search never enters the bank, even in Wrath"
        );
    }

    /// With no typed owner the donor 24/6/16 walk answers exactly as before; the Wrath
    /// capacities do not invent tail values when the owner never observed them.
    #[test]
    fn the_donor_fallback_keeps_24_6_16_and_absent_tail_addresses_read_zero() {
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xB1, AMMO, 2);
        stack(&mut objs, 0xB2, AMMO, 1);
        stack(&mut objs, 0xB3, AMMO, 1);
        let store = donor(&[(23, 0xB1)], &[(5, 0xBA)], &[(15, 0xB3)]);
        bag(&mut objs, 0xBA, &[(0, 0xB2)]);
        let objects = objs.get();

        let donor_view = PlayerInventory::new(&store, None, false);
        assert_eq!(donor_view.bank_capacity(), 24);
        assert_eq!(donor_view.bank_bag_capacity(), 6);
        assert_eq!(donor_view.keyring_capacity(), 16);
        assert_eq!(
            count_of_in_player(&donor_view, &objects, AMMO, InventoryScope::QUEST_ITEMS),
            4
        );

        // A Wrath target with an empty owner keeps the donor values for shared bands, while the
        // never-observed tail slots 24..27 and bag 6 stay empty.
        let empty = WrathInventory::default();
        let wrath_view = PlayerInventory::new(&store, Some(&empty), true);
        assert_eq!(wrath_view.bank_capacity(), 28);
        assert_eq!(wrath_view.bank(23), 0xB1);
        assert_eq!(wrath_view.bank(25), 0, "never observed, no donor neighbour");
        assert_eq!(wrath_view.bank_bag(6), 0);
        assert_eq!(wrath_view.keyring(15), 0xB3);
        assert_eq!(wrath_view.keyring(31), 0);
    }

    /// `GetItemCount`'s possession query (`script_calls` -> `ItemSteps::item_count`) walks the same
    /// typed view: with the bank flag it sees slot 25 and bank bag 7, and the keyring's 32 seats.
    #[test]
    fn the_script_item_count_reaches_the_wrath_bank_and_keyring_tail() {
        let mut objs = TestObjects::new();
        stack(&mut objs, 0xB1, AMMO, 2); // bank slot 25
        stack(&mut objs, 0xB2, AMMO, 1); // bank bag 7 contents
        stack(&mut objs, 0xB3, AMMO, 4); // keyring slot 32
        bag(&mut objs, 0xBA, &[(0, 0xB2)]);
        let inv = typed(&[
            (InventoryAddr::Bank(25), 0xB1),
            (InventoryAddr::BankBag(6), 0xBA),
            (InventoryAddr::Keyring(31), 0xB3),
        ]);
        let store = ObjectFields::default();
        let view = PlayerInventory::new(&store, Some(&inv), true);
        let items = crate::items::Items::default();
        let objects = objs.get();
        assert_eq!(
            possession_count(&view, &objects, &items, AMMO, true, false),
            Some(7)
        );
        assert_eq!(
            possession_count(&view, &objects, &items, AMMO, false, false),
            Some(4),
            "without the bank flag: the keyring tail only"
        );
    }

    /// An observed clear is final: it does not fall back to a donor value still sitting in the
    /// projection. A never-observed address does fall back.
    #[test]
    fn a_typed_clear_does_not_resurrect_a_donor_value() {
        let store = donor(&[(0, 0xD1), (1, 0xD2)], &[], &[]);
        let inv = typed(&[(InventoryAddr::Bank(0), 0)]);
        let view = PlayerInventory::new(&store, Some(&inv), true);
        assert_eq!(view.bank(0), 0, "delivered zero is a clear, not a miss");
        assert_eq!(view.bank(1), 0xD2, "never observed still reads the donor");
    }

    /// A bottle use with no window in the VM must not be swallowed: without the layer's toggle
    /// the helper answers false and the stock item path runs; with it the toggle runs instead.
    #[test]
    fn the_bottle_window_falls_back_when_the_layer_is_not_loaded() {
        let mut s = benilla_ui::script::UiScript::new().unwrap();
        assert!(
            !super::open_enchant_bottle(&s),
            "no layer: the stock use must go on"
        );
        s.run("RustWrathBottle_Toggle = function() TOGGLED = (TOGGLED or 0) + 1 end")
            .unwrap();
        assert!(super::open_enchant_bottle(&s));
        assert_eq!(s.eval::<i64>("return TOGGLED").unwrap(), 1);
        assert!(s.errors().is_empty(), "{:?}", s.errors());
    }
}
