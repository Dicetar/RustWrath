# Wrath item refund: the purchase-info cache and the confirm dialog

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-item-refund
Issue: none
Next: survey the 12340 reflexive refund paths (Packet_SMSG_ITEM_REFUND_*, Script_GetContainerItemPurchaseInfo, the popup)
Files: crates/benilla-ui/src/script/container.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs

Review area 7, task 9 (P2). `SMSG_ITEM_REFUND_INFO_RESPONSE` (0x4B2) and
`SMSG_ITEM_REFUND_RESULT` (0x4B5) are decoded in `benilla-protocol-wrath/src/gameplay/
item_refund.rs` and map to `Vec::new()` in `translate_gameplay`. `GetContainerItemPurchaseInfo`
is the 1.12 body in `benilla-ui/src/script/container.rs`; the Wrath one takes
`(bag, slot[, isEquipped])` and answers the 3.3.5a tuple. The confirm popup and the two sends are
not built.

Claimed before any code.
