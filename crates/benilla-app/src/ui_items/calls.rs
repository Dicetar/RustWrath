//! The bag, cursor and paper-doll verbs' engine half, which the call host applies inside each call
//! ([`crate::script_calls::ScriptCallHost`]): each sends, defers behind its bind question or
//! answers that question before the verb returns, as the reference's bindings do in their own
//! bodies, so a chunk's item packets leave in call order with every other verb's.

use bevy::ecs::system::SystemParam;
use bevy::prelude::*;

use benilla_ui::script::{ItemCall, UiScript, EQUIPMENT_BAG};

use crate::items::Items;
use crate::net::{ClientCommand, NetCommands, ObjectStore, Objects, SelfPlayer};
use crate::query_cache::Ask;

use super::drain::{send_auto_equip, send_container_move};
use super::{slot_guid, wire_pos_in_target};

/// What the item calls read and send through. The bind-on-use accept's re-issued use is
/// [`super::ScriptItemUse::confirm_bind_on_use`], which holds the cast ladder.
#[derive(SystemParam)]
pub(crate) struct ItemSteps<'w, 's> {
    net: Res<'w, NetCommands>,
    self_q: Query<'w, 's, &'static ObjectStore, With<SelfPlayer>>,
    objects: Objects<'w, 's>,
    items: Res<'w, Items>,
    displays: Option<Res<'w, crate::entities::ItemDisplays>>,
    rolls: Option<Res<'w, crate::items::RandomProperties>>,
    gate: crate::ui_bind_confirm::BindGate<'w>,
    equip_sound: MessageWriter<'w, crate::sound::AutoEquipSound>,
    /// Absent in a world with no merchant window, whose repair clicks are dropped.
    merchant: Option<Res<'w, crate::ui_merchant::MerchantOpen>>,
    purse: Option<crate::ui_merchant::RepairPurse<'w, 's>>,
    /// Resident interaction diagnostics; item/equip producers record local boundaries here.
    trace: Option<Res<'w, crate::quest_trace::Source>>,
    /// Current Wrath scope for scoped equip interactions.
    wrath: Option<Res<'w, crate::wrath::WrathWorldView>>,
    /// The typed 3.3.5 inventory owner; `None` on the donor path.
    inventory: Option<Res<'w, crate::wrath_inventory::WrathInventory>>,
    item_limits: Option<Res<'w, super::ItemLimitQuantities>>,
    /// The player-name cache the guild bank log names its actors through.
    names: Option<Res<'w, crate::names::NameCache>>,
}

impl ItemSteps<'_, '_> {
    fn trace_scope(&self) -> Option<(u64, u64)> {
        self.wrath
            .as_ref()
            .map(|view| (view.session_epoch, view.world_generation))
    }

    pub(crate) fn guild_bank_item(
        &self,
        tab: u8,
        slot: u8,
    ) -> Option<benilla_ui::script::BankItemReading> {
        let bank = &self.wrath.as_deref()?.guild_bank;
        bank.snapshot.banker?;
        let item = bank.slots.get(usize::from(tab))?.get(&slot)?;
        let detail = item.detail.as_ref()?;
        let level = self.self_q.iter().next()?.0.unit_level().unwrap_or(0);
        let info = self.items.template(item.item_id, 0, Ask::New(&self.net))?;
        let mut gems = [0; 3];
        for &(socket, enchant) in &detail.sockets {
            if let Some(gem) = gems.get_mut(usize::from(socket)) {
                *gem = enchant;
            }
        }
        let name = crate::items::item_display_name(
            &info.name,
            detail.random_property_id,
            self.rolls.as_deref(),
        );
        let color = super::quality_color(if info.quality == 7 { 6 } else { info.quality });
        let [a, b, c] = gems;
        let link = format!(
            "|c{color}|Hitem:{}:{}:{a}:{b}:{c}:0:{}:{}:{level}|h[{name}]|h|r",
            item.item_id,
            detail.enchant_id,
            detail.random_property_id,
            detail.random_property_seed.unwrap_or_default()
        );
        Some(benilla_ui::script::BankItemReading {
            icon: super::item_icon(self.displays.as_deref(), info.display_info_id),
            count: detail.count,
            link,
        })
    }

    /// A bank-log actor's name from the existing player-name cache; a miss asks once.
    pub(crate) fn guild_bank_log_name(&self, guid: u64) -> Option<String> {
        if guid == 0 {
            return None;
        }
        self.names
            .as_deref()?
            .resolve_player(guid, Ask::New(&self.net))
            .map(str::to_owned)
    }

    /// A bank-log item's localized name and quality, for the native's template-only link.
    pub(crate) fn guild_bank_log_item(&self, item_id: u32) -> Option<(String, u32)> {
        if item_id == 0 {
            return None;
        }
        let info = self.items.template(item_id, 0, Ask::New(&self.net))?;
        Some((info.name.clone(), info.quality))
    }

    pub(crate) fn item_suffix_name(&self, property: i32) -> Option<String> {
        self.rolls
            .as_ref()?
            .catalog
            .suffix_name(property)
            .map(str::to_owned)
    }

    pub(crate) fn item_count(&self, id: u32, bank: bool, uses: bool) -> Option<u32> {
        let store = &self.self_q.iter().next()?.0;
        let wrath_target = self.inventory.is_some() || crate::wrath::selected_from_env();
        let inv = crate::wrath_inventory::PlayerInventory::new(
            store,
            self.inventory.as_deref(),
            wrath_target,
        );
        super::possession_count(&inv, &self.objects, &self.items, id, bank, uses)
    }

    pub(crate) fn item_category_would_exceed(&self, category: u32, incoming: u32) -> Option<bool> {
        let limit = *self.item_limits.as_deref()?.0.get(&category)?;
        let store = &self.self_q.iter().next()?.0;
        let inv = crate::wrath_inventory::PlayerInventory::new(
            store,
            Some(self.inventory.as_deref()?),
            true,
        );
        let mut total = incoming;
        let mut complete = true;
        super::walk_inventory_filtered::<()>(
            &inv,
            &self.objects,
            super::InventoryScope::QUEST_ITEMS,
            inv.keyring_capacity(),
            |_| true,
            |_, _, guid| {
                let amount = (|| {
                    let item = self.objects.object(guid)?;
                    let info =
                        self.items
                            .template(item.object_entry()?, guid, Ask::New(&self.net))?;
                    if info.wrath_roll?.item_limit_category? == category {
                        item.item_stack_count()
                    } else {
                        Some(0)
                    }
                })();
                if let Some(amount) = amount {
                    total = total.saturating_add(amount);
                } else {
                    complete = false;
                }
                (total > limit).then_some(())
            },
        );
        if total > limit {
            Some(true)
        } else {
            complete.then_some(false)
        }
    }

    pub(crate) fn item_family(&self, id: u32) -> Option<u32> {
        self.items
            .template(id, 0, Ask::Read)
            .map(|item| item.bag_family)
    }

    /// Count raw GUID seats, so an occupied item whose object is still loading stays occupied.
    pub(crate) fn container_space(&self, bag: i64) -> Option<(u32, u32)> {
        fn free_seats(n: u32, seat: impl Fn(u8) -> Option<u64>) -> Option<u32> {
            (0..n).try_fold(0, |free, i| {
                Some(free + u32::from(seat(u8::try_from(i).ok()?)? == 0))
            })
        }

        let store = &self.self_q.iter().next()?.0;
        let wrath_target = self.inventory.is_some() || crate::wrath::selected_from_env();
        let inv = crate::wrath_inventory::PlayerInventory::new(
            store,
            self.inventory.as_deref(),
            wrath_target,
        );
        let seat = |value: u64| (value != 0).then_some(value);
        match bag {
            0 => Some((
                free_seats(u32::from(super::PACK_SLOTS), |i| seat(inv.backpack(i)))?,
                0,
            )),
            super::BANK_CONTAINER => Some((
                free_seats(u32::from(inv.bank_capacity()), |i| seat(inv.bank(i)))?,
                0,
            )),
            super::KEYRING_CONTAINER => Some((
                free_seats(u32::from(inv.keyring_capacity()), |i| seat(inv.keyring(i)))?,
                0x100, // AzerothCore ItemTemplate.h: BAG_FAMILY_MASK_KEYS.
            )),
            1..=11 => {
                let guid = if bag <= i64::from(super::BAGS) {
                    inv.bag_slot(bag as u8 - 1)
                } else {
                    inv.bank_bag((bag - super::BANK_BAG_ID_FIRST) as u8)
                };
                if guid == 0 {
                    return Some((0, 0));
                }
                let fields = self.objects.object(guid)?;
                let template = self
                    .items
                    .template(fields.object_entry()?, guid, Ask::Read)?;
                Some((
                    free_seats(fields.container_num_slots()?, |i| fields.container_slot(i))?,
                    template.bag_family,
                ))
            }
            _ => None,
        }
    }

    /// Apply one item call.
    pub(crate) fn apply(&mut self, script: &mut UiScript, call: ItemCall) {
        let target = script.target();
        let wire_pos = |bag, slot| wire_pos_in_target(target, bag, slot);
        let trace_scope = self.trace_scope();
        let Self {
            net,
            self_q,
            objects,
            items,
            gate,
            equip_sound,
            merchant,
            purse,
            trace,
            inventory,
            ..
        } = self;
        let store = self_q.iter().next();
        let wrath_target = inventory.is_some() || crate::wrath::selected_from_env();
        // A named generic function rather than a closure: the returned view borrows both the
        // store and the typed owner, which a closure cannot express for every call site.
        fn player_inv<'a>(
            store: &'a ObjectStore,
            inventory: Option<&'a crate::wrath_inventory::WrathInventory>,
            wrath_target: bool,
        ) -> crate::wrath_inventory::PlayerInventory<'a> {
            crate::wrath_inventory::PlayerInventory::new(&store.0, inventory, wrath_target)
        }
        let typed_inventory = inventory.as_deref();
        match call {
            ItemCall::Move(mv) => send_container_move(target, net, mv),
            // `SwapItem`'s question (`0x5e0ee4`), its dialog up inside the call.
            ItemCall::SwapAsk(mv) => {
                gate.defer_equip(
                    script,
                    crate::ui_bind_confirm::PendingEquip::swap(&mv, None),
                );
            }
            ItemCall::SwapWait { mv, entry } => gate.park_swap(&mv, entry, items, net),
            ItemCall::AutoEquipWait { entry } => gate.await_auto_equip(entry, items, net),
            // The destination is a bag, not a slot (`0x4c7c00` into `0x5e12e0`):
            // `CMSG_AUTOSTORE_BAG_ITEM` names `(srcbag, srcslot, dstbag)` and the server picks the
            // slot. A split carry sends `CMSG_SPLIT_ITEM` instead (`0x5e1210`, the fork on
            // `[0xb4b40c]`), its destination slot the reference's `0xFF`. Neither takes a lock.
            ItemCall::AutoStore(a) => {
                let (Some((src_bag, src_slot)), Some((dst_bag, _))) =
                    (wire_pos(a.src_bag, a.src_slot), wire_pos(a.dst_bag, 1))
                else {
                    debug!("ui_items: bag autostore {a:?} out of range — ignored");
                    return;
                };
                let command = match a.count {
                    None => ClientCommand::AutoStoreBagItem {
                        src_bag,
                        src_slot,
                        dst_bag,
                    },
                    Some(n) => ClientCommand::SplitItem {
                        src_bag,
                        src_slot,
                        dst_bag,
                        dst_slot: 0xFF,
                        count: n.min(u32::from(u8::MAX)) as u8,
                    },
                };
                debug!("ui_items: autostore {a:?} as {command:?}");
                let _ = net.0.send(command);
            }
            // Paper first, then the target; eligibility is the server's, refused with an
            // `ERR_CANT_WRAP_*` reason.
            ItemCall::Wrap {
                gift_bag,
                gift_slot,
                item_bag,
                item_slot,
            } => {
                let (Some((gift_bag, gift_slot)), Some((item_bag, item_slot))) =
                    (wire_pos(gift_bag, gift_slot), wire_pos(item_bag, item_slot))
                else {
                    debug!("ui_items: wrap {call:?} out of range — ignored");
                    return;
                };
                let _ = net.0.send(ClientCommand::WrapItem {
                    gift_bag,
                    gift_slot,
                    item_bag,
                    item_slot,
                });
            }
            // A repair-cursor click repairs the one item: the purse test first (`0x4f9cc8`), then
            // `ITEM_REPAIR` as it goes out (`0x4f9ce4`). The doll's clicks (`0x4c7714`,
            // `0x4c79c4`) are the same arm on a worn item.
            ItemCall::Repair { .. } | ItemCall::RepairWorn(_) => {
                let slot = match call {
                    ItemCall::Repair { slot, .. } => Some(slot),
                    ItemCall::RepairWorn(id) => Some(id),
                    _ => None,
                };
                let (Some(open), Some(purse), Some(me)) = (merchant.as_deref(), purse, store)
                else {
                    if let Some(trace) = trace.as_ref() {
                        trace
                            .begin_with_details(
                                trace_scope,
                                None,
                                None,
                                None,
                                Some(1),
                                slot,
                                crate::quest_trace::Operation::Buy,
                            )
                            .record(crate::quest_trace::Stage::GuardRefused);
                    }
                    return;
                };
                let Some(vendor) = open.vendor else {
                    if let Some(trace) = trace.as_ref() {
                        trace
                            .begin_with_details(
                                trace_scope,
                                None,
                                None,
                                None,
                                Some(1),
                                slot,
                                crate::quest_trace::Operation::Buy,
                            )
                            .record(crate::quest_trace::Stage::GuardRefused);
                    }
                    return;
                };
                let item_guid = match call {
                    ItemCall::Repair { bag, slot } => {
                        u8::try_from(slot.saturating_sub(1)).ok().and_then(|slot0| {
                            slot_guid(
                                &player_inv(me, typed_inventory, wrath_target),
                                bag,
                                slot0,
                                objects,
                            )
                        })
                    }
                    ItemCall::RepairWorn(id) => (1..=19)
                        .contains(&id)
                        .then(|| u8::try_from(id - 1).ok())
                        .flatten()
                        .and_then(|slot0| {
                            slot_guid(
                                &player_inv(me, typed_inventory, wrath_target),
                                EQUIPMENT_BAG,
                                slot0,
                                objects,
                            )
                        }),
                    _ => None,
                };
                let Some(guid) = item_guid else {
                    if let Some(trace) = trace.as_ref() {
                        trace
                            .begin_with_details(
                                trace_scope,
                                None,
                                Some(vendor),
                                None,
                                Some(1),
                                slot,
                                crate::quest_trace::Operation::Buy,
                            )
                            .record(crate::quest_trace::Stage::GuardRefused);
                    }
                    debug!(
                        "ui_items: repair on an empty or unaddressable slot ({call:?}) — ignored"
                    );
                    return;
                };
                let interaction = trace.as_ref().map(|trace| {
                    trace.begin_with_details(
                        trace_scope,
                        None,
                        Some(vendor),
                        objects
                            .object(guid)
                            .and_then(|fields| fields.object_entry()),
                        Some(1),
                        slot,
                        crate::quest_trace::Operation::Buy,
                    )
                });
                if purse.refuses(script, open, me, [guid]) {
                    if let Some(interaction) = &interaction {
                        interaction.record(crate::quest_trace::Stage::GuardRefused);
                    }
                    return;
                }
                debug!("ui_items: repair item {guid:#x} ({call:?})");
                script.queue_sound_kit("ITEM_REPAIR");
                let command = match &interaction {
                    Some(interaction) => ClientCommand::tracked(
                        Some((*interaction).clone()),
                        true,
                        ClientCommand::RepairItem {
                            vendor,
                            item_guid: guid,
                        },
                    ),
                    None => ClientCommand::RepairItem {
                        vendor,
                        item_guid: guid,
                    },
                };
                let result = net.0.send(command);
                if let Some(interaction) = &interaction {
                    interaction.record(if result.is_ok() {
                        crate::quest_trace::Stage::ChannelAdmitted
                    } else {
                        crate::quest_trace::Stage::ChannelDisconnected
                    });
                }
            }
            // `AutoEquipCursorItem` past its question: the call cleared the cursor, keeping the
            // pickup's lock but an arrow's (`0x5e1577`, `0x5e1711`).
            ItemCall::AutoEquip { bag, slot } => {
                let Some((bag_index, wire_slot)) = wire_pos(bag, slot) else {
                    let interaction = trace.as_ref().map(|trace| {
                        trace.begin_with_details(
                            trace_scope,
                            None,
                            None,
                            None,
                            None,
                            None,
                            crate::quest_trace::Operation::Equip,
                        )
                    });
                    if let Some(t) = &interaction {
                        t.record(crate::quest_trace::Stage::GuardRefused);
                    }
                    debug!("ui_items: autoequip ({bag}, {slot}) out of range — ignored");
                    return;
                };
                let slot0 = u8::try_from(slot.saturating_sub(1)).unwrap_or(0);
                let guid = store.and_then(|s| {
                    slot_guid(
                        &player_inv(s, typed_inventory, wrath_target),
                        bag,
                        slot0,
                        objects,
                    )
                });
                let item = guid
                    .and_then(|guid| objects.object(guid))
                    .and_then(|fields| fields.object_entry());
                let interaction = trace.as_ref().map(|trace| {
                    trace.begin_with_details(
                        trace_scope,
                        None,
                        None,
                        item,
                        Some(1),
                        Some(u32::from(wire_slot)),
                        crate::quest_trace::Operation::Equip,
                    )
                });
                send_auto_equip(
                    script,
                    objects,
                    items,
                    net,
                    bag_index,
                    wire_slot,
                    guid,
                    interaction,
                );
            }
            // The question the call raised (`0x5e16c6`), filed though the slot moved since: the
            // item is on the cursor, and the answer re-judges the slot.
            ItemCall::EquipAsk { bag, slot, guid } => {
                gate.defer_equip(
                    script,
                    crate::ui_bind_confirm::PendingEquip::AutoEquip { bag, slot, guid },
                );
            }
            // `CMSG_DESTROYITEM`, count 0 the whole stack on both sides; the verb relocked the item
            // (`0x4898bc`).
            ItemCall::Destroy { bag, slot, count } => {
                let Some((bag_index, wire_slot)) = wire_pos(bag, slot) else {
                    debug!("ui_items: destroy ({bag}, {slot}) out of range — ignored");
                    return;
                };
                let _ = net.0.send(ClientCommand::DestroyItem {
                    bag_index,
                    slot: wire_slot,
                    count: count.min(u32::from(u8::MAX)) as u8,
                });
            }
            ItemCall::EquipAnswer(answer) => {
                answer_pending_equip(
                    script,
                    gate,
                    equip_sound,
                    objects,
                    items,
                    net,
                    store,
                    inventory.as_deref(),
                    answer,
                    trace.as_ref().map(|s| {
                        s.begin_with_details(
                            trace_scope,
                            None,
                            None,
                            None,
                            None,
                            None,
                            crate::quest_trace::Operation::Equip,
                        )
                    }),
                );
            }
            // The host hands this one to the item use, which holds the cast ladder.
            ItemCall::BindOnUse { .. } => {}
        }
    }
}

/// `EquipPendingItem`/`CancelPendingEquip` (`0x5e1be0`). An accept re-runs the original sender
/// with `suppress` set: 1.12 has no confirm opcode, and a slot that changed under the dialog is
/// judged afresh. A cancel sends nothing, unlocks the items the click locked and frees the record:
/// a swap's two ends as they sit now (`0x5e1ca5`, `0x5e1d04`), an auto-equip's one item, its
/// record naming no second container (`0x5e1cd1`). An unfiled index does nothing: `0x5e1be0`
/// bounds-checks it and returns.
#[allow(clippy::too_many_arguments)] // the gate, the sound and the senders' state, one call
fn answer_pending_equip(
    script: &mut UiScript,
    gate: &mut crate::ui_bind_confirm::BindGate,
    equip_sound: &mut MessageWriter<crate::sound::AutoEquipSound>,
    objects: &Objects,
    items: &Items,
    net: &NetCommands,
    store: Option<&ObjectStore>,
    inventory: Option<&crate::wrath_inventory::WrathInventory>,
    answer: benilla_ui::script::PendingEquipAnswer,
    interaction: Option<crate::quest_trace::Interaction>,
) {
    use crate::ui_bind_confirm::PendingEquip;
    let Some(rec) = gate.equips.take(answer.index) else {
        debug!(
            "ui_items: bind answer for index {} — no such pending equip",
            answer.index
        );
        return;
    };
    if !answer.accept {
        debug!("ui_items: pending equip {} cancelled", answer.index);
        let at = |bag: i64, slot: u32| {
            let slot0 = u8::try_from(slot.saturating_sub(1)).unwrap_or(0);
            store.and_then(|s| {
                let view = crate::wrath_inventory::PlayerInventory::new(
                    &s.0,
                    inventory,
                    crate::wrath::selected_from_env(),
                );
                slot_guid(&view, bag, slot0, objects)
            })
        };
        let locked = match rec {
            PendingEquip::Swap {
                src_bag,
                src_slot,
                dst_bag,
                dst_slot,
                ..
            } => [at(src_bag, src_slot), at(dst_bag, dst_slot)],
            PendingEquip::AutoEquip { guid, .. } => [Some(guid), None],
        };
        for guid in locked.into_iter().flatten() {
            script.unlock_item(guid);
        }
        return;
    }
    match rec {
        // The accept re-issues `SwapItem` confirmed (`0x5e1c46`): it sends, and its clear
        // (`0x5e0fe7`) drops whatever the cursor holds then, keeping the locks.
        PendingEquip::Swap {
            src_bag,
            src_slot,
            dst_bag,
            dst_slot,
            ..
        } => {
            let mv = benilla_ui::script::ContainerMove {
                src_bag,
                src_slot,
                dst_bag,
                dst_slot,
                count: None,
            };
            if let benilla_ui::script::Swap::Sent(mv) = script.swap_items(mv, true) {
                send_container_move(script.target(), net, mv);
            }
        }
        // The accept re-issues the pick-up and auto-equip from the slot as it stands (`0x5e1c23`
        // into `0x5e1840`, `suppress` set): `SetCursorItem`'s clear drops and unlocks the held
        // item, then the equip goes out. A slot emptied under the dialog sends nothing
        // (`0x5e18da`).
        PendingEquip::AutoEquip { bag, slot, .. } => {
            let benilla_ui::script::AutoEquip::Sent { bag, slot, guid } =
                script.auto_equip_slot(bag, slot, true)
            else {
                return;
            };
            let Some((bag_index, wire_slot)) = wire_pos_in_target(script.target(), bag, slot)
            else {
                return;
            };
            send_auto_equip(
                script,
                objects,
                items,
                net,
                bag_index,
                wire_slot,
                Some(guid),
                interaction.clone(),
            );
            // The re-issue's `SetCursorItem` and send clear play their pair inside the answer
            // (`0x494c4a`, `0x49520a`), after the held item's own clear.
            if let Some(display_id) = objects
                .object(guid)
                .and_then(|o| o.object_entry())
                .and_then(|entry| items.template(entry, guid, Ask::Read))
                .map(|t| t.display_info_id)
            {
                equip_sound.write(crate::sound::AutoEquipSound { display_id });
            }
        }
    }
}

/// Apply the item calls and the container uses a harness's VM kept
/// ([`UiScript::keep_calls`]), in call order, as the app's host applies each inside its verb;
/// an open goes through the loot window's applier.
#[cfg(test)]
pub(crate) fn apply_kept_calls(world: &mut World) {
    use benilla_ui::script::ScriptCall;
    use bevy::ecs::system::RunSystemOnce;
    world
        .run_system_once(
            |mut script: NonSendMut<UiScript>,
             mut set: ParamSet<(
                super::ScriptItemUse,
                ItemSteps,
                crate::ui_loot::LootSteps,
            )>| {
                for call in script.take_script_calls() {
                    match call {
                        ScriptCall::UseContainerItem(call) => {
                            if let Some(open) = set.p0().use_container_item(&mut script, call) {
                                let _ = set.p2().open_item(&mut script, open);
                            }
                        }
                        ScriptCall::Item(ItemCall::BindOnUse { may_cast }) => {
                            set.p0().confirm_bind_on_use(&mut script, may_cast);
                        }
                        ScriptCall::Item(call) => set.p1().apply(&mut script, call),
                        _ => {}
                    }
                }
            },
        )
        .unwrap();
}

/// [`apply_kept_calls`] for a harness without the item use's cast state: the item calls alone.
#[cfg(test)]
pub(crate) fn apply_kept_item_calls(world: &mut World) {
    use benilla_ui::script::ScriptCall;
    use bevy::ecs::system::RunSystemOnce;
    world
        .run_system_once(|mut script: NonSendMut<UiScript>, mut steps: ItemSteps| {
            for call in script.take_script_calls() {
                if let ScriptCall::Item(call) = call {
                    steps.apply(&mut script, call);
                }
            }
        })
        .unwrap();
}
