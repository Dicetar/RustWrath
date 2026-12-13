//! Moving a guild vault's items and coins, and the guild control window's rank and tab rights
//! (12340 `GuildBankFrame_Scripts.cpp`, `GuildInfo_Scripts.cpp`): the messages the natives file.

use std::collections::HashMap;

use super::common::wrath_script;
use crate::script::{
    BankItemReading, BankPermissions, BankSnapshot, CallHost, CallTail, ContainerSlot,
    ContainerState, GuildRankInfo, GuildState, ItemTemplateView, RankBankRights, ScriptCall,
    UiScript, UnitGuids, VaultHold, WrathPacket,
};

const BANKER: u64 = 0x1234;
const HERB: u32 = 2447;
const SWORD: u32 = 25;
const SWAP: u16 = 0x3E9;

/// The vault's seats and the error lines shown.
#[derive(Default)]
struct Vault {
    seats: HashMap<(u8, u8), (u32, i32)>,
    errors: Vec<&'static str>,
}

impl CallHost for Vault {
    fn apply(&mut self, _: &mut UiScript, call: ScriptCall) -> Option<CallTail> {
        if let ScriptCall::DisplayError(key) = call {
            self.errors.push(key);
        }
        None
    }

    fn guild_bank_item(&mut self, tab: u8, slot: u8) -> Option<BankItemReading> {
        let &(id, count) = self.seats.get(&(tab, slot))?;
        Some(BankItemReading {
            icon: Some(format!("icon{id}")),
            count,
            link: format!("|cffffffff|Hitem:{id}:0:0:0:0:0:0:0:80|h[Thing]|h|r"),
        })
    }
}

fn bag_item(item_id: u32, count: u32, guid: u64) -> ContainerSlot {
    ContainerSlot {
        item_id,
        count,
        guid,
        quality: Some(1),
        ..Default::default()
    }
}

/// Two bought tabs with every right, herbs stacking to 20 and swords not stacking. The backpack
/// holds 12 herbs in slot 1 and a sword in slot 2.
fn open_vault() -> UiScript {
    let mut s = wrath_script();
    s.set_unit_guids(&UnitGuids {
        player: 3,
        wrath: true,
        ..Default::default()
    });
    for (id, stackable) in [(HERB, 20), (SWORD, 1)] {
        s.set_item_template(
            id,
            ItemTemplateView {
                name: "Thing".into(),
                quality: 1,
                stackable,
                ..Default::default()
            },
        );
    }
    fill_backpack(
        &mut s,
        [bag_item(HERB, 12, 0x101), bag_item(SWORD, 1, 0x102)],
    );
    s.set_guild_bank(snapshot([(7, 5); 6]));
    s
}

fn fill_backpack(s: &mut UiScript, items: [ContainerSlot; 2]) {
    s.set_container(
        0,
        Some(ContainerState {
            name: None,
            num_slots: 16,
            slots: (1..).zip(items).collect(),
        }),
    );
}

fn snapshot(tabs: [(i32, i32); 6]) -> BankSnapshot {
    BankSnapshot {
        banker: Some(BANKER),
        tabs: vec![("Herbs".into(), "Leaf".into()); 2],
        permissions: Some(BankPermissions {
            rank: 1,
            rights: 0,
            money_limit: 0,
            tabs,
        }),
        money: 5_000,
        ..Default::default()
    }
}

/// Run `lua` against `vault` and take what it sent.
fn sent(s: &mut UiScript, vault: &mut Vault, lua: &str) -> Vec<WrathPacket> {
    s.hosted(vault, |s| s.run(lua).unwrap());
    assert!(s.errors().is_empty(), "{:?}", s.errors());
    s.take_wrath_packets()
}

/// A swap message: the banker, then `parts`, then the count.
fn swap(parts: &[&[u8]], count: u32) -> Vec<WrathPacket> {
    let mut payload = BANKER.to_le_bytes().to_vec();
    for part in parts {
        payload.extend_from_slice(part);
    }
    payload.extend(count.to_le_bytes());
    vec![WrathPacket {
        opcode: SWAP,
        payload,
    }]
}

#[test]
fn a_held_bag_item_goes_into_the_seat_it_is_dropped_on() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    vault.seats.insert((1, 4), (HERB, 15));
    vault.seats.insert((1, 5), (SWORD, 1));
    let herb = HERB.to_le_bytes();
    // Onto nothing: the whole stack is count 0. The backpack is the player's own array from 23.
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupContainerItem(0, 1) PickupGuildBankItem(2, 1)"
        ),
        swap(&[&[0, 1, 0], &[0; 4], &[0, 255, 23, 0]], 0)
    );
    assert!(s.cursor_payload().is_none(), "the send clears the cursor");
    // Onto the same herb with room for five.
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupContainerItem(0, 1) PickupGuildBankItem(2, 5)"
        ),
        swap(&[&[0, 1, 4], &herb, &[0, 255, 23, 0]], 5)
    );
    // Three of them, then something else in the seat: a trade is whole.
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "SplitContainerItem(0, 1, 3) PickupGuildBankItem(2, 1)"
        ),
        swap(&[&[0, 1, 0], &[0; 4], &[0, 255, 23, 0]], 3)
    );
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupContainerItem(0, 1) PickupGuildBankItem(2, 6)"
        ),
        swap(&[&[0, 1, 5], &SWORD.to_le_bytes(), &[0, 255, 23, 0]], 0)
    );
    assert!(vault.errors.is_empty());
}

#[test]
fn an_item_the_vault_takes_not_stays_held_with_its_line() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    let refused = |s: &mut UiScript, vault: &mut Vault| {
        vault.errors.clear();
        let out = sent(
            s,
            vault,
            "ClearCursor() PickupContainerItem(0, 1) PickupGuildBankItem(1, 1)",
        );
        assert!(out.is_empty(), "{out:?}");
        assert!(s.cursor_item().is_some(), "it stays on the cursor");
        vault.errors.clone()
    };
    let herb = || bag_item(HERB, 1, 0x101);
    let bound = ContainerSlot {
        already_bound: true,
        ..herb()
    };
    let timed = ContainerSlot {
        field_duration: 60,
        ..herb()
    };
    let wrapped = ContainerSlot { flags: 8, ..herb() };
    for (item, line) in [
        (bound.clone(), "ERR_GUILD_BANK_BOUND_ITEM"),
        (timed, "ERR_GUILD_BANK_CONJURED_ITEM"),
        (wrapped, "ERR_GUILD_BANK_WRAPPED_ITEM"),
    ] {
        fill_backpack(&mut s, [item, bag_item(SWORD, 1, 0x102)]);
        assert_eq!(refused(&mut s, &mut vault), [line]);
    }
    s.set_item_template(
        HERB,
        ItemTemplateView {
            bonding: 4,
            stackable: 20,
            ..Default::default()
        },
    );
    fill_backpack(&mut s, [bound, bag_item(SWORD, 1, 0x102)]);
    assert_eq!(refused(&mut s, &mut vault), ["ERR_GUILD_BANK_QUEST_ITEM"]);
    // View and edit, no deposit.
    fill_backpack(&mut s, [herb(), bag_item(SWORD, 1, 0x102)]);
    s.set_guild_bank(snapshot([(5, 5); 6]));
    assert_eq!(refused(&mut s, &mut vault), ["ERR_GUILD_PERMISSIONS"]);
}

#[test]
fn a_vault_item_locks_its_seat_while_it_is_held() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    vault.seats.insert((0, 2), (HERB, 8));
    s.run(
        "HEARD = {} \
         local f = CreateFrame('Frame') \
         f:RegisterEvent('GUILDBANK_ITEM_LOCK_CHANGED') \
         f:SetScript('OnEvent', function() \
             local _, _, locked = GetGuildBankItemInfo(1, 3) \
             table.insert(HEARD, locked and 'locked' or 'free') \
         end)",
    )
    .unwrap();
    s.hosted(&mut vault, |s| {
        s.run("PickupGuildBankItem(1, 3)").unwrap();
        // 12340's `CursorHasItem` is for an item of ours; `GetCursorInfo` names either.
        assert!(s
            .eval::<bool>("return CursorHasItem() == nil and GetCursorMoney() == 0")
            .unwrap());
        let (kind, id, link) = s
            .eval::<(String, u32, String)>("return GetCursorInfo()")
            .unwrap();
        assert_eq!((kind.as_str(), id), ("item", HERB));
        assert!(link.contains("|h[Thing]|h"), "{link}");
        // Its own seat puts it back.
        s.run("PickupGuildBankItem(1, 3)").unwrap();
        assert_eq!(
            s.eval::<String>("return table.concat(HEARD, ' ')").unwrap(),
            "locked free"
        );
    });
    assert!(s.cursor_payload().is_none());
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn a_vault_item_moves_between_seats_and_tabs() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    vault.seats.insert((0, 2), (HERB, 8));
    vault.seats.insert((1, 9), (HERB, 18));
    let herb = HERB.to_le_bytes();
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "SplitGuildBankItem(1, 3, 2) PickupGuildBankItem(1, 98)"
        ),
        swap(&[&[1, 0, 97], &[0; 4], &[0, 2], &herb, &[0]], 2)
    );
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupGuildBankItem(1, 3) PickupGuildBankItem(2, 10)"
        ),
        swap(&[&[1, 1, 9], &herb, &[0, 2], &herb, &[0]], 2),
        "two fit on eighteen"
    );
    // No withdrawals left to the rank from the first tab: within it is free, out of it is not.
    let mut tabs = [(7, 5); 6];
    tabs[0].1 = 0;
    s.set_guild_bank(snapshot(tabs));
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupGuildBankItem(1, 3) PickupGuildBankItem(1, 1)"
        )
        .len(),
        1
    );
    let out = sent(
        &mut s,
        &mut vault,
        "PickupGuildBankItem(1, 3) PickupGuildBankItem(2, 1)",
    );
    assert!(out.is_empty());
    assert_eq!(vault.errors, ["ERR_GUILD_PERMISSIONS"]);
}

#[test]
fn a_vault_item_goes_into_the_bag_slot_it_is_dropped_on() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    vault.seats.insert((1, 0), (HERB, 20));
    let herb = HERB.to_le_bytes();
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "SplitGuildBankItem(2, 1, 4) PickupContainerItem(0, 16)"
        ),
        swap(&[&[0, 1, 0], &herb, &[0, 255, 38, 1]], 4)
    );
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "PickupGuildBankItem(2, 1) PickupContainerItem(0, 1)"
        ),
        swap(&[&[0, 1, 0], &herb, &[0, 255, 23, 1]], 8),
        "the bag's twelve have room for eight"
    );
    assert!(s.cursor_payload().is_none());
    // The doll and the bag buttons leave it held.
    s.hosted(&mut vault, |s| {
        s.run("PickupGuildBankItem(2, 1) PickupInventoryItem(16) PutItemInBackpack()")
            .unwrap();
    });
    assert_eq!(
        s.cursor_payload().and_then(|held| held.vault()),
        Some(VaultHold::Item {
            tab: 1,
            slot: 0,
            split: 0
        })
    );
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn using_a_bag_item_stores_it_in_the_shown_tab() {
    let mut s = open_vault();
    let mut vault = Vault::default();
    assert_eq!(
        sent(
            &mut s,
            &mut vault,
            "SetCurrentGuildBankTab(2) UseContainerItem(0, 2)"
        ),
        swap(&[&[0, 1, 255], &[0; 4], &[0, 255, 24, 0]], 0)
    );
    // Shut, the use is the item's own again.
    s.set_guild_bank(BankSnapshot::default());
    assert!(sent(&mut s, &mut vault, "UseContainerItem(0, 2)").is_empty());
}

#[test]
fn vault_coins_are_held_apart_from_the_purse() {
    let mut s = open_vault();
    s.set_money(100);
    s.run("PickupGuildBankMoney(5001)").unwrap();
    assert!(s.cursor_payload().is_none(), "more than the vault has");
    s.run("PickupGuildBankMoney(2500)").unwrap();
    assert!(s
        .eval::<bool>(
            "local kind, copper = GetCursorInfo() \
             return kind == 'guildbankmoney' and copper == 2500 and GetCursorMoney() == 2500 \
                 and CursorHasMoney() == nil"
        )
        .unwrap());
    // The purse's drop is not theirs; a bag click drops them and takes the bag's item.
    s.run("DropCursorMoney()").unwrap();
    assert!(s.cursor_payload().is_some());
    s.run("PickupContainerItem(0, 1)").unwrap();
    assert_eq!(s.cursor_item().map(|held| held.item_id), Some(HERB));
    assert!(s.take_wrath_packets().is_empty());
}

#[test]
fn a_tab_is_renamed_with_the_icons_file_name() {
    let mut s = open_vault();
    s.set_macro_item_icon_source(Box::new(|| {
        vec![
            r"Interface\Icons\INV_Misc_QuestionMark".into(),
            r"Interface\Icons\INV_Misc_Herb_01".into(),
        ]
    }));
    s.run(
        "SetGuildBankTabInfo(2, 'Herbs and |roots of all', 2) SetGuildBankTabInfo(3, 'None', 1) \
         SetGuildBankTabInfo(1, '', 1) SetGuildBankTabInfo(1, 'No icon', 9)",
    )
    .unwrap();
    let mut payload = BANKER.to_le_bytes().to_vec();
    payload.push(1);
    payload.extend(b"Herbs and roots\0INV_Misc_Herb_01\0");
    assert_eq!(
        s.take_wrath_packets(),
        [WrathPacket {
            opcode: 0x3EB,
            payload
        }]
    );
}

/// The window's whole save: the flags past the thirteenth, the gold and the tab rights, with what
/// the player did not touch as the roster had it.
#[test]
fn saving_a_rank_sends_its_bank_rights() {
    let mut s = wrath_script();
    let rank = |rights| GuildRankInfo {
        name: "Rank".into(),
        rights,
    };
    s.set_guild(GuildState {
        in_guild: true,
        ranks: vec![rank(0x1F_FFFF), rank(0x4_0043)],
        ..Default::default()
    });
    // Before its bank rights come with a roster a rank is not saved over.
    s.run("GuildControlSetRank(2) GuildControlSaveRank('Veteran')")
        .unwrap();
    assert!(s.take_wrath_packets().is_empty());
    let leader = RankBankRights {
        money: -1,
        rights: [0xFF; 6],
        stacks: [-1; 6],
    };
    let veteran = RankBankRights {
        money: 30_000,
        rights: [3, 1, 0, 0, 0, 0],
        stacks: [4, 0, 0, 0, 0, 0],
    };
    s.set_rank_bank_rights(1, vec![leader, veteran]);
    assert_eq!(s.arity("GuildControlGetRankFlags()").unwrap(), 17);
    assert!(s
        .eval::<bool>(
            "local f = {GuildControlGetRankFlags()} \
             local view, put, text, stacks = GetGuildBankTabPermissions(1) \
             return f[1] == 1 and f[3] == nil and f[15] == 1 and f[16] == nil \
                 and view == 1 and put == 1 and text == nil and stacks == 4 \
                 and GetGuildBankWithdrawLimit() == 3"
        )
        .unwrap());
    s.run(
        "GuildControlSetRankFlag(2, nil) GuildControlSetRankFlag(16, 1) \
         SetGuildBankWithdrawLimit('12') SetGuildBankTabWithdraw(2, '7') \
         SetGuildBankTabPermissions(1, 2, 0) SetGuildBankTabPermissions(2, 3, 1) \
         GuildControlSaveRank('Veteran')",
    )
    .unwrap();
    let mut payload = 1u32.to_le_bytes().to_vec();
    payload.extend(0xC_0041u32.to_le_bytes());
    payload.extend(b"Veteran\0");
    payload.extend(120_000u32.to_le_bytes());
    for word in [1u32, 4, 5, 7, 0, 0, 0, 0, 0, 0, 0, 0] {
        payload.extend(word.to_le_bytes());
    }
    assert_eq!(
        s.take_wrath_packets(),
        [WrathPacket {
            opcode: 0x231,
            payload
        }]
    );
    s.run("GuildControlSetRank(1)").unwrap();
    assert_eq!(
        s.eval::<i32>("return GetGuildBankWithdrawLimit()").unwrap(),
        -1
    );
}
