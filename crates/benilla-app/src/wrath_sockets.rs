//! What the 3.3.5a socketing window reads of the world (`script::item_socketing` in benilla-ui):
//! the sockets of each item template, the gem tables and the socket enchants of the items held.
//!
//! The item store's record has no socket field, so [`note`] reads them off the same answers the
//! store keeps, live and from its file, into a table a live patch carries over.

use bevy::prelude::*;

use benilla_ui::script::{GemEnchant, GemKind, ItemSockets, OwnItemSockets};

use crate::live::LiveTable;
use crate::net::{Guid, ObjectStore};

crate::live_state! {
    /// One template's sockets.
    #[derive(Clone, Copy, Default)]
    struct Row {
        colors: [u32; 3],
        bonus: u32,
        gem: u32,
    }
}

#[cfg_attr(windows, link_section = ".data$live")]
static TEMPLATES: LiveTable<Row> = LiveTable::new();

/// Keep the sockets of an item query's answer.
pub(crate) fn note(body: &[u8]) {
    if let Some((entry, sockets)) = benilla_protocol_wrath::gameplay::read_item_sockets(body) {
        let row = Row {
            colors: sockets.colors,
            bonus: sockets.bonus,
            gem: sockets.gem_properties,
        };
        TEMPLATES.lock().insert(entry, row);
    }
}

/// The sockets of the template `entry`, `None` before its answer and on a 1.12 session.
pub(crate) fn of(entry: u32) -> Option<ItemSockets> {
    TEMPLATES.lock().get(&entry).map(|row| ItemSockets {
        colors: row.colors,
        bonus: row.bonus,
        gem: row.gem,
    })
}

/// An item object with its 3.3.5a fields.
type ItemFields = (
    &'static Guid,
    &'static ObjectStore,
    &'static crate::wrath_item::WrathItemRow,
);

/// What the feed reads, beside the VM whose call host writes some of it.
type Held = (
    Option<Res<'static, crate::wrath::WrathWorldView>>,
    Option<Res<'static, benilla_assets::WorldAssets>>,
    Option<Res<'static, crate::items::Enchants>>,
    Query<'static, 'static, ItemFields, With<crate::items::ItemObject>>,
);

/// Push the gem tables into a new VM and the held items each frame; the VM tells the open window
/// what moved.
pub(crate) fn feed(
    mut vm: crate::script_calls::VmWith<Held>,
    mut seeded: Local<crate::ui_script::VmMemo<bool>>,
) {
    if vm.own().0.is_none() {
        return;
    }
    let Some(fresh) = vm.run(|script| script.map(|script| seeded.claim(script))) else {
        return;
    };
    let (_, assets, enchants, objects) = vm.own();
    let tables = assets
        .filter(|_| fresh)
        .and_then(|assets| gem_tables(&assets));
    let mut held: Vec<OwnItemSockets> = objects
        .iter()
        .map(|(guid, store, row)| OwnItemSockets {
            guid: guid.0,
            item_id: store.0.object_entry().unwrap_or(0),
            enchants: std::array::from_fn(|i| row.enchant_id(i as u8 + 2).unwrap_or(0)),
            flags: row.flags().unwrap_or(0),
            binding_enchant: row
                .enchants()
                .filter_map(|(_, enchant)| u32::try_from(enchant.id?).ok())
                .any(|id| crate::items::binds(id, enchants.as_deref())),
            created_played: row.create_played_time().unwrap_or(0),
        })
        .collect();
    // The VM compares whole lists, and a query's order is not fixed.
    held.sort_unstable_by_key(|item| item.guid);
    vm.run(|script| {
        let Some(script) = script else { return };
        if let Some(tables) = tables {
            let enchant = |(id, (gem_item, prismatic))| {
                let row = GemEnchant {
                    gem_item,
                    prismatic,
                };
                (id, row)
            };
            let gem = |(id, (enchant, colors)): (u32, (u32, u32))| {
                let enchant = enchant as i32;
                (id, GemKind { enchant, colors })
            };
            script.set_gem_tables(
                tables.enchants.into_iter().map(enchant).collect(),
                tables.gems.into_iter().map(gem).collect(),
            );
        }
        script.set_own_item_sockets(held);
    });
}

fn gem_tables(assets: &benilla_assets::WorldAssets) -> Option<benilla_formats::GemTables> {
    use benilla_assets::LockRecover;
    benilla_formats::load_gem_tables(&mut assets.chain.lock_recover())
        .inspect_err(|error| warn!("gem tables failed; no item shows its gems: {error:#}"))
        .ok()
}
