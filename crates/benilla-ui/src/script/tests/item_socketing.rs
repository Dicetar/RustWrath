//! The 3.3.5a gem socketing session and its tooltips ([`crate::script::item_socketing`]).

use std::collections::HashMap;

use super::common::{load_tooltip_template, wrath_script};
use crate::script::{
    ContainerSlot, ContainerState, GemEnchant, GemKind, ItemSockets, ItemTemplateView,
    OwnItemSockets, UiScript, WrathItemRefundData, WrathPacket,
};

/// A helm with a meta and a red socket, the red one holding [`OLD_RUBY`]'s enchant.
const HELM: (u64, u32) = (0x77, 1000);
const META: (u64, u32) = (0x78, 2001);
const RUBY: (u64, u32) = (0x79, 2002);
const SAPPHIRE: (u64, u32) = (0x7A, 2003);
const STONE: (u64, u32) = (0x7B, 2004);
/// A gem no bag holds.
const OLD_RUBY: u32 = 2005;

const META_ENCHANT: i32 = 31;
const RUBY_ENCHANT: i32 = 32;
const SAPPHIRE_ENCHANT: i32 = 33;
const OLD_ENCHANT: i32 = 34;
const BONUS: i32 = 40;

fn template(name: &str, inventory_type: u32) -> ItemTemplateView {
    ItemTemplateView {
        name: name.into(),
        quality: 4,
        inventory_type,
        icon: Some(format!("Icon-{name}")),
        ..Default::default()
    }
}

fn helm(enchants: [i32; 5]) -> OwnItemSockets {
    OwnItemSockets {
        guid: HELM.0,
        item_id: HELM.1,
        enchants,
        ..Default::default()
    }
}

/// The items held: the helm as given, and every gem in the bag.
fn held(helm: OwnItemSockets) -> Vec<OwnItemSockets> {
    let gem = |(guid, item_id)| OwnItemSockets {
        guid,
        item_id,
        ..Default::default()
    };
    vec![helm, gem(META), gem(RUBY), gem(SAPPHIRE), gem(STONE)]
}

/// The helm in slot 1 of the backpack and META, RUBY, SAPPHIRE and a plain STONE in 2 to 5, with
/// the window's two events written to `SEEN`.
fn bags() -> UiScript {
    let mut s = wrath_script();
    s.keep_calls();
    let slots = [
        (HELM, "Helm"),
        (META, "Meta"),
        (RUBY, "Ruby"),
        (SAPPHIRE, "Sapphire"),
        (STONE, "Stone"),
    ];
    s.set_container(
        0,
        Some(ContainerState {
            num_slots: 16,
            slots: (1..)
                .zip(slots)
                .map(|(slot, ((guid, item_id), name))| {
                    let held = ContainerSlot {
                        guid,
                        item_id,
                        count: 1,
                        link: Some(format!(
                            "|cffa335ee|Hitem:{item_id}:0:0:0:0:0:0:0:80|h[{name}]|h|r"
                        )),
                        ..Default::default()
                    };
                    (slot, held)
                })
                .collect(),
            ..Default::default()
        }),
    );
    s.set_gem_tables(
        [
            (META_ENCHANT, META.1),
            (RUBY_ENCHANT, RUBY.1),
            (SAPPHIRE_ENCHANT, SAPPHIRE.1),
            (OLD_ENCHANT, OLD_RUBY),
        ]
        .map(|(id, gem_item)| {
            let row = GemEnchant {
                gem_item,
                prismatic: 0,
            };
            (id as u32, row)
        })
        .into(),
        HashMap::from([
            (
                1,
                GemKind {
                    enchant: META_ENCHANT,
                    colors: 1,
                },
            ),
            (
                2,
                GemKind {
                    enchant: RUBY_ENCHANT,
                    colors: 2,
                },
            ),
            (
                3,
                GemKind {
                    enchant: SAPPHIRE_ENCHANT,
                    colors: 8,
                },
            ),
        ]),
    );
    let sockets = ItemSockets {
        colors: [1, 2, 0],
        bonus: BONUS as u32,
        gem: 0,
    };
    let gem = |gem| ItemSockets {
        gem,
        ..Default::default()
    };
    for ((_, entry), name, sockets, inventory_type) in [
        (HELM, "Helm", sockets, 1),
        (META, "Meta", gem(1), 0),
        (RUBY, "Ruby", gem(2), 0),
        (SAPPHIRE, "Sapphire", gem(3), 0),
        (STONE, "Stone", gem(0), 0),
    ] {
        s.set_item_sockets(entry, sockets);
        s.set_item_template(entry, template(name, inventory_type));
    }
    s.set_own_item_sockets(held(helm([0, OLD_ENCHANT, 0, 0, 0])));
    s.run(
        "SEEN = {} local f = CreateFrame('Frame') \
         f:RegisterEvent('SOCKET_INFO_UPDATE') f:RegisterEvent('SOCKET_INFO_CLOSE') \
         f:SetScript('OnEvent', function(_, e) table.insert(SEEN, e) end)",
    )
    .unwrap();
    s
}

/// The events since the last call.
fn seen(s: &UiScript) -> Vec<String> {
    s.eval("local seen = SEEN SEEN = {} return seen").unwrap()
}

/// Lift the gem in the bag slot `from` and click it into `socket`.
fn place(s: &UiScript, from: u32, socket: u32) {
    s.run(&format!(
        "PickupContainerItem(0, {from}) ClickSocketButton({socket})"
    ))
    .unwrap();
}

#[test]
fn a_socketed_item_opens_locked_and_closes_free() {
    let s = bags();
    s.run("SocketContainerItem(0, 5) SocketContainerItem(0, 9)")
        .unwrap();
    assert!(seen(&s).is_empty(), "no socket, no item: no window");
    s.run("SocketContainerItem(0, 1)").unwrap();
    assert_eq!(seen(&s), ["SOCKET_INFO_UPDATE"]);
    assert_eq!(s.item_locks(), [HELM.0]);
    assert_eq!(
        s.eval::<(i64, String, String, String, i64)>(
            "local name, icon, quality = GetSocketItemInfo() \
             return GetNumSockets(), GetSocketTypes(1) .. GetSocketTypes(2), name, icon, quality"
        )
        .unwrap(),
        (
            2,
            "MetaRed".to_string(),
            "Helm".to_string(),
            "Icon-Helm".to_string(),
            4
        )
    );
    s.run("CloseSocketInfo()").unwrap();
    assert_eq!(seen(&s), ["SOCKET_INFO_CLOSE"]);
    assert!(s.item_locks().is_empty());
    assert_eq!(
        s.eval::<(i64, bool)>("return GetNumSockets(), GetSocketItemInfo() == nil")
            .unwrap(),
        (0, true)
    );
}

#[test]
fn a_meta_gem_and_a_meta_socket_take_only_each_other() {
    let mut s = bags();
    s.run("SocketContainerItem(0, 1)").unwrap();
    place(&s, 3, 1);
    assert_eq!(s.take_ui_errors(), ["ERR_SOCKETING_REQUIRES_META_GEM"]);
    s.run("ClearCursor()").unwrap();
    place(&s, 2, 2);
    assert_eq!(
        s.take_ui_errors(),
        ["ERR_SOCKETING_META_GEM_ONLY_IN_METASLOT"]
    );
    s.run("ClearCursor()").unwrap();
    place(&s, 5, 2);
    assert!(s.take_ui_errors().is_empty(), "no gem is refused silently");
    assert!(s
        .eval::<bool>("return CursorHasItem() and GetNewSocketInfo(2) == nil")
        .unwrap());
}

#[test]
fn placed_gems_swap_with_the_cursor_and_go_with_the_accept() {
    let mut s = bags();
    s.run("SocketContainerItem(0, 1) AcceptSockets()").unwrap();
    assert!(s.take_wrath_packets().is_empty(), "nothing is placed");
    place(&s, 4, 2);
    assert_eq!(
        s.eval::<(String, bool, bool)>(
            "local name, _, matches = GetNewSocketInfo(2) \
             return name, matches == nil, CursorHasItem() == nil"
        )
        .unwrap(),
        ("Sapphire".to_string(), true, true),
        "a blue gem fits a red socket without matching it"
    );
    place(&s, 3, 2);
    assert_eq!(
        s.eval::<(String, i64, bool)>(
            "local name, _, matches = GetNewSocketInfo(2) return name, matches, CursorHasItem()"
        )
        .unwrap(),
        ("Ruby".to_string(), 1, true)
    );
    assert_eq!(s.item_locks(), [HELM.0, RUBY.0, SAPPHIRE.0]);
    s.run("ClearCursor()").unwrap();
    place(&s, 2, 1);
    s.run("AcceptSockets()").unwrap();
    let payload: Vec<u8> = [HELM.0, META.0, RUBY.0, 0]
        .into_iter()
        .flat_map(u64::to_le_bytes)
        .collect();
    let sent = WrathPacket {
        opcode: 0x347,
        payload,
    };
    assert_eq!(s.take_wrath_packets(), [sent]);
    s.run("CloseSocketInfo()").unwrap();
    assert!(s.item_locks().is_empty());
}

#[test]
fn the_warnings_read_the_receipt_and_the_trade_window() {
    let mut s = bags();
    s.run("SocketContainerItem(0, 1)").unwrap();
    place(&s, 3, 2);
    let warned = |s: &UiScript| {
        s.eval::<(bool, bool)>(
            "return GetSocketItemRefundable() == 1, GetSocketItemBoundTradeable() == 1",
        )
        .unwrap()
    };
    assert_eq!(warned(&s), (false, false));
    s.set_wrath_played_total(100);
    s.set_wrath_item_refund(WrathItemRefundData {
        item_guid: HELM.0,
        money: 1,
        honor: 0,
        arena: 0,
        items: [(0, 0); 5],
        refund_time_left: 100,
        revision: 1,
    });
    let bound = OwnItemSockets {
        flags: 0x101,
        created_played: 100,
        ..helm([0; 5])
    };
    s.set_own_item_sockets(held(bound));
    assert_eq!(warned(&s), (true, true));
    s.set_own_item_sockets(held(OwnItemSockets {
        binding_enchant: true,
        ..bound
    }));
    assert_eq!(warned(&s), (true, false));
    s.run("EndRefund(1) EndBoundTradeable('itemenchant')")
        .unwrap();
    assert!(s.take_wrath_packets().is_empty());
    s.run("EndRefund(2) EndBoundTradeable('gem')").unwrap();
    assert_eq!(s.take_wrath_packets().len(), 2);
}

#[test]
fn the_servers_update_redraws_and_a_lost_item_closes() {
    let mut s = bags();
    s.run("SocketContainerItem(0, 1)").unwrap();
    place(&s, 3, 2);
    seen(&s);
    s.set_own_item_sockets(held(helm([0, OLD_ENCHANT, 0, 0, 0])));
    assert!(seen(&s).is_empty(), "the same items say nothing");
    let mut after = held(helm([0, RUBY_ENCHANT, 0, 0, 0]));
    after.retain(|item| item.guid != RUBY.0);
    s.set_own_item_sockets(after);
    assert_eq!(seen(&s), ["SOCKET_INFO_UPDATE"]);
    assert_eq!(
        s.eval::<(bool, String)>("return GetNewSocketInfo(2) == nil, (GetExistingSocketInfo(2))")
            .unwrap(),
        (true, "Ruby".to_string())
    );
    s.set_own_item_sockets(Vec::new());
    assert_eq!(seen(&s), ["SOCKET_INFO_CLOSE"]);
}

#[test]
fn an_existing_gem_is_named_once_its_template_arrives() {
    let mut s = bags();
    s.run("SocketContainerItem(0, 1)").unwrap();
    assert_eq!(
        s.eval::<(i64, bool, i64)>(
            "return select('#', GetContainerItemGems(0, 1)), \
             (GetContainerItemGems(0, 1)) == nil, (select(2, GetContainerItemGems(0, 1)))"
        )
        .unwrap(),
        (3, true, i64::from(OLD_RUBY))
    );
    assert!(s
        .eval::<bool>("return GetExistingSocketInfo(2) == nil and GetExistingSocketLink(2) == nil")
        .unwrap());
    seen(&s);
    s.set_item_template(OLD_RUBY, template("Old Ruby", 0));
    s.set_own_item_sockets(held(helm([0, OLD_ENCHANT, 0, 0, 0])));
    assert_eq!(seen(&s), ["SOCKET_INFO_UPDATE"]);
    assert_eq!(
        s.eval::<(String, bool)>(
            "return (GetExistingSocketInfo(2)), \
             GetExistingSocketLink(2):find('item:2005:', 1, true) ~= nil"
        )
        .unwrap(),
        ("Old Ruby".to_string(), true)
    );
}

/// Every left line of the tooltip `TT`.
fn lines(s: &UiScript) -> Vec<String> {
    s.eval(
        "local out = {} for i = 1, TT:NumLines() do \
         out[i] = getglobal('TTTextLeft' .. i):GetText() or '' end return out",
    )
    .unwrap()
}

#[test]
fn the_tooltip_shows_empty_sockets_gems_and_the_preview() {
    let mut s = bags();
    load_tooltip_template(&s);
    s.set_enchant_names(
        [
            (META_ENCHANT, "meta power"),
            (RUBY_ENCHANT, "ruby power"),
            (OLD_ENCHANT, "old power"),
            (BONUS, "bonus power"),
        ]
        .map(|(id, name)| (id as u32, name.to_string()))
        .into(),
    );
    s.run(
        "UIParent = CreateFrame('Frame', 'UIParent') UIParent:SetAllPoints() \
         EMPTY_SOCKET_META = '[META]' EMPTY_SOCKET_RED = '[RED]' \
         ITEM_SOCKET_BONUS = '[BONUS %s]' ITEM_SOCKETABLE = '[SOCKETABLE]' \
         TT = CreateFrame('GameTooltip', 'TT', UIParent, 'TestTooltipTemplate') \
         TT:SetOwner(UIParent, 'ANCHOR_NONE')",
    )
    .unwrap();
    let only = |s: &UiScript| -> Vec<String> {
        lines(s)
            .into_iter()
            .filter(|line| line.starts_with('[') || line.ends_with("power"))
            .collect()
    };
    s.run("TT:SetBagItem(0, 1)").unwrap();
    assert_eq!(
        only(&s),
        ["[META]", "old power", "[BONUS bonus power]", "[SOCKETABLE]"]
    );
    s.run("SocketContainerItem(0, 1)").unwrap();
    place(&s, 3, 2);
    s.run("TT:SetOwner(UIParent, 'ANCHOR_NONE') TT:SetSocketedItem()")
        .unwrap();
    assert_eq!(only(&s), ["ruby power", "[BONUS bonus power]"]);
    s.run("TT:SetOwner(UIParent, 'ANCHOR_NONE') TT:SetSocketGem(2)")
        .unwrap();
    assert_eq!(lines(&s)[0], "Ruby");
    assert_eq!(only(&s), ["ruby power"]);
    s.set_item_template(OLD_RUBY, template("Old Ruby", 0));
    s.run("TT:SetOwner(UIParent, 'ANCHOR_NONE') TT:SetExistingSocketGem(2, 1)")
        .unwrap();
    assert_eq!(lines(&s)[0], "Old Ruby");
    assert!(s
        .eval::<bool>("local r, g, b = TTTextLeft1:GetTextColor() return r == g and r < 0.6")
        .unwrap());
    let errors = s.errors();
    assert!(errors.is_empty(), "{errors:?}");
}
