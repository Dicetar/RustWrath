use std::collections::BTreeSet;

use benilla_ui::script::UiTarget;
use bevy::prelude::*;

use super::VmMemo;
use crate::items::Items;
use crate::net::NetCommands;
use crate::query_cache::Ask;
use crate::script_calls::VmWith;
use crate::wrath::WrathWorldView;
use crate::wrath_guild_bank::Revisions;

#[derive(Default)]
pub(crate) struct Memo {
    revisions: Revisions,
    banker: Option<u64>,
    cache_epoch: u64,
    ready: BTreeSet<u32>,
}

#[allow(clippy::type_complexity)]
pub(crate) fn feed(
    mut vm: VmWith<(
        Option<Res<'static, WrathWorldView>>,
        Option<Res<'static, Items>>,
        Option<Res<'static, NetCommands>>,
    )>,
    mut memo: Local<VmMemo<Memo>>,
) {
    vm.feed(|script, (world, items, net), fires| {
        let Some(script) = script.filter(|s| s.target() == UiTarget::Wrath335) else {
            return;
        };
        let Some(world) = world else { return };
        let (seen, fresh) = memo.get_reset(script);
        let bank = &world.guild_bank;
        let rev = bank.revisions;
        let prev = seen.revisions;
        let banker = bank.snapshot.banker;
        let changed_frame = fresh || rev.frame != prev.frame;
        if banker.is_some() {
            script.set_wrath_scope(world.session_epoch, world.world_generation);
        }
        if fresh || rev != prev {
            script.set_guild_bank(bank.snapshot.clone());
        }
        let epoch = items.as_deref().map_or(0, Items::template_epoch);
        let mut slot_change = rev.slots != prev.slots;
        if changed_frame || slot_change || epoch != seen.cache_epoch {
            let mut ready = BTreeSet::new();
            if let (Some(items), Some(net)) = (items.as_deref(), net.as_deref()) {
                for item in bank.slots.iter().flat_map(|tab| tab.values()) {
                    if items.template(item.item_id, 0, Ask::New(net)).is_some() {
                        ready.insert(item.item_id);
                    }
                }
            }
            slot_change |= ready != seen.ready;
            seen.ready = ready;
            seen.cache_epoch = epoch;
        }
        if changed_frame && seen.banker.is_some() {
            fires.post("GUILDBANKFRAME_CLOSED", vec![]);
        }
        if banker.is_some() && changed_frame {
            fires.post("GUILDBANKFRAME_OPENED", vec![]);
        }
        if rev.permissions != prev.permissions {
            fires.post("GUILD_ROSTER_UPDATE", vec![]);
        }
        if banker.is_some() {
            for (changed, event) in [
                (rev.tabs != prev.tabs, "GUILDBANK_UPDATE_TABS"),
                // The stock slot repaint also updates the bank balance in the money frame.
                (
                    (slot_change || rev.money != prev.money) && !changed_frame,
                    "GUILDBANKBAGSLOTS_CHANGED",
                ),
                (rev.money != prev.money, "GUILDBANK_UPDATE_MONEY"),
                (
                    rev.allowance != prev.allowance,
                    "GUILDBANK_UPDATE_WITHDRAWMONEY",
                ),
            ] {
                if changed {
                    fires.post(event, vec![]);
                }
            }
        }
        seen.banker = banker;
        seen.revisions = rev;
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::wrath_guild_bank::BankPacket;
    use benilla_ui::script::{BankAction, UiScript};

    #[test]
    fn list_opens_once_and_close_fires_once() {
        let mut world = World::new();
        let mut script = UiScript::with_target(UiTarget::Wrath335).unwrap();
        script
            .run(
                r#"
            events = {}
            local f = CreateFrame("Frame")
            f:RegisterEvent("GUILDBANKFRAME_OPENED")
            f:RegisterEvent("GUILDBANKFRAME_CLOSED")
            f:SetScript("OnEvent", function(_, e) table.insert(events, e) end)
        "#,
            )
            .unwrap();
        world.insert_non_send_resource(script);
        world.insert_resource(WrathWorldView::default());
        let system = world.register_system(feed);
        world.run_system(system).unwrap();
        {
            let mut view = world.resource_mut::<WrathWorldView>();
            view.guild_bank.request(BankAction::Activate(17));
            view.guild_bank.apply(BankPacket::List(Default::default()));
        }
        world.run_system(system).unwrap();
        world.run_system(system).unwrap();
        world.resource_mut::<WrathWorldView>().guild_bank.clear();
        world.run_system(system).unwrap();
        world.run_system(system).unwrap();
        assert_eq!(
            world
                .non_send_resource::<UiScript>()
                .eval::<String>("return table.concat(events, ',')")
                .unwrap(),
            "GUILDBANKFRAME_OPENED,GUILDBANKFRAME_CLOSED"
        );
    }
}
