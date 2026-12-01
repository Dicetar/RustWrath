# Wrath item refund: the purchase-info cache and the confirm dialog

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-item-refund
Issue: none
Next: rustfmt and the landing run (one CI)
Files: crates/benilla-ui/src/script/container.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs

Review area 7, task 9 (P2). `SMSG_ITEM_REFUND_INFO_RESPONSE` (0x4B2) and
`SMSG_ITEM_REFUND_RESULT` (0x4B5) are decoded in `benilla-protocol-wrath/src/gameplay/
item_refund.rs` and mapped to `Vec::new()` in `translate_gameplay`. `GetContainerItemPurchaseInfo`
and `GetContainerItemPurchaseItem` were constant empty answers in
`benilla-ui/src/script/container.rs`, and `ContainerRefundItemPurchase` did not exist.

## Survey (12340 client)

### The receipt — `SMSG_ITEM_REFUND_INFO_RESPONSE` (0x4B2)

The client **never asks**: `CMSG_ITEM_REFUND_INFO` (0x4B3) is not in the 12340 binary; the server
pushes the receipt when it stores a refundable purchase
(`PlayerStorage.cpp:3819` → `Player::SendRefundInfo`, `Player.cpp:15823`).
`Packet_Group_10` (`Player_C.cpp:4183`) routes it to `CGPlayer_C::OnRefundInfo`
(`Player_C.cpp:2719`):

- `u64 item guid`, then `u32 money, u32 honor, u32 arena`, five `(u32 item, u32 count)` pairs,
  `u32 unknown` and the played figure (`Player::SendRefundInfo` writes
  `GetTotalPlayedTime() - item->GetPlayedTime()`).
- it stores it as the item object's `m_itemPurchaseData` (`Item_C.h`): `m_money`,
  `m_honorPoints`, `m_arenaPoints`, `m_itemId[5]`, `m_itemCount[5]`, `unk_0034`,
  `m_refundTimeLeft`; it asks the item template store for each extended-cost item
  (`g_itemDBCache.GetRecord(id, ..., true)`). No event fires.

### The getters

| native | anchor | body |
|---|---|---|
| `GetContainerItemPurchaseInfo(bag, slot[, isEquipped])` | `ContainerFrame_Scripts.cpp:690`, `0x5D8D80` | no values unless a receipt is held, the item has **no** enchantments, and `m_refundTimeLeft + 7200 - GetPlayedTime() > 0`; else `(money, honorPoints, arenaPoints, itemCount, timeLeft)`, itemCount the slots with `m_itemCount > 0` |
| `GetContainerItemPurchaseItem(bag, slot, itemIndex[, isEquipped])` | `:1018`, `0x5D8F70` | the `itemIndex`-th non-empty slot: `(texture, count, itemLink)`, icon and link nil when the template is unknown; no values past the last slot or when the window is over |
| `ContainerRefundItemPurchase(bag, slot[, isEquipped])` | `:1115`, `0x5D91B0` | sends `CMSG_ITEM_PURCHASE_REFUND` (0x4B4, AzerothCore's `CMSG_ITEM_REFUND`) with the item guid while a receipt is held **and** `CGMerchantInfo::m_merchant` is open; else `ERR_INTERNAL_BAG_ERROR` |

`isEquipped` truthy names the player's own backpack (`m_bag`), slot `tonumber(2) - 1` up to 18.
`GetPlayedTime` is live: `m_playedTime + time(nullptr) - m_playedTimeBase` (`Player_C.cpp:1452`),
set by `SMSG_PLAYED_TIME` (`SetPlayedTime`, `:1470`).
The stock confirm dialog is Lua (`StaticPopup` `CONFIRM_ITEM_REFUND`); the Rust side only has to
answer the three natives.

### The result — `SMSG_ITEM_REFUND_RESULT` (0x4B5)

`CGPlayer_C::OnItemRefundResult` (`Player_C.cpp:14160`): `u64 item, u32 error`, then the cost
block only when `error == 0`.

- `10` → `ERR_INV_FULL` (red), `11` → `ERR_CURRENCY_FULL` (red), any other code → chat
  `UNABLE_TO_REFUND_ITEM`, and a console line this client has no console for.
- success → chat `ITEM_REFUND_MSG`, then `GetCurrencyText(money, ", ")` while money > 0,
  `CURRENCY_AMOUNT_REFUND_FORMAT` with `honor`/`HONOR_POINTS` and `arena`/`ARENA_POINTS`
  while those are non-zero, then one `CURRENCY_AMOUNT_REFUND_FORMAT` line per returned item stack
  whose template is known.

Server side (`Player::RefundItem`, `Player.cpp:15893`): expiry and a failed store both answer error
10; success destroys the item and grants the cost back.

### CMSG (AzerothCore `5e741c37364f`)

`CMSG_ITEM_REFUND` 0x4B4 = `u64 item guid` (`Handlers/ItemHandler.cpp:1440-1455`,
`Opcodes.cpp` 0x4B4); `CMSG_ITEM_REFUND_INFO` 0x4B3 exists on the server but the client never
sends it, so no encoder for it is added.

## Change

- **Protocol**: `encode_item_refund(item)` in `gameplay/item_refund.rs` (`u64` little-endian).
- **Owner** (`wrath.rs`): `WrathWorldView` gains `item_refunds: BTreeMap<u64, WrathItemRefundRow>`
  (the packet's `ItemRefundInfo` plus its packet count), `item_refund_revision`,
  `item_refund_result` + `item_refund_result_serial`, and `played_time_at`
  (`m_playedTimeBase`, stamped where `SMSG_PLAYED_TIME` lands). All clear with the scope.
  `WrathFeedEvent::{ItemRefundInfo, ItemRefundResult}` sit next to my LFG arms, and the two
  variants leave the "no owner" list for the LFG `Vec::new()` group.
- **UI model** (`model.rs`, `container.rs`, `wrath_natives.rs`): `WrathItemRefundData` (the
  reference's `ItemPurchaseData`), `Model::wrath_item_refunds` (bounded at 64, oldest packet
  first out), `wrath_played_total` + `wrath_played_total_at`, and
  `WrathScopedCommand::ItemRefund`. The two getters are real bodies and
  `ContainerRefundItemPurchase` is new; `refund_slot`, `played_time` and `refund_time_left`
  above them are the reference's helpers.
- **Feed** (`ui_script/wrath_rune_calendar_feed.rs`): pushes every receipt into the model once per
  packet (asking the item template store for the extended-cost rows, as `OnRefundInfo` does), keeps
  `GetPlayedTime` live (`total + GetTime() - m_playedTimeBase`), and posts the result's lines:
  red `UI_ERROR_MESSAGE` for the two full errors, system chat for the notice, coins, currencies and
  item stacks. `LfgSetBootVote`'s neighbour drains `ItemRefund` to `ClientCommand::ItemRefund`.
- **Commands** (`net.rs`, `net/io.rs`, `wrath_tap_commands`): `ClientCommand::ItemRefund` →
  `CMSG_ITEM_REFUND`, scope-checked like the other Wrath sends.

## Not modelled

- The reference's console line ("Item purchase refund error code N") — this client has no console.
- The honor/arena line caps (`75000 - current` / `10000 - current`): the granted figure is shown,
  which the server's own cap keeps inside the limit in practice.
- The item stack name uses the template's base name, not `FrameScript_GetPluralIndex`'s plural
  form (the model holds one name per entry).
- An item in the loot window is excluded by the reference by object identity; `LootState` here
  carries no source guid, so that check is absent (it cannot trigger for bag items).
- `HasEnchantments()` reads `ContainerSlot.enchants`, the resolved enchant slots; an enchant id
  the app could not name would read as none.
- The stock `CONFIRM_ITEM_REFUND` popup itself is FrameXML and needs no Rust work; the owner check
  below is what proves it appears.

## Tests (five)

- `wrath::tests::item_refund_rows_replace_and_clear_with_the_scope` — replace per item guid,
  packet counts, result serial, scope clear.
- `wrath::wrath_rune_calendar_feed::tests::refund_receipts_reach_the_model_once_per_packet` —
  registered feed: the receipt and the live played total reach the native, a later packet replaces
  the row.
- `wrath::wrath_rune_calendar_feed::tests::refund_result_lines_follow_the_reference` — the two
  red errors, the chat fallback, and the success lines (notice, coins, honor; an unknown template
  drops its item line).
- `script::container::refund_tests::purchase_info_reads_the_receipt_until_its_window_ends` —
  the five values, no receipt, expiry.
- `script::container::refund_tests::refund_purchase_item_and_send_follow_the_receipt_and_the_merchant`
  — the purchased-item tuple and link, the `ERR_INTERNAL_BAG_ERROR` refusal, and the
  `ItemRefund` command once a merchant is open.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` is clean on every touched
file, and CI is the first compile.

## Owner checks

1. Vendor a refundable item (any item bought for money or emblems on a vendor, with a free bag
   slot). Right-click it in the bags: the `CONFIRM_ITEM_REFUND` popup opens and lists the money and
   each emblem the refund returns.
2. Accept: the item leaves the bags, the money/emblems come back, and the chat prints
   `ITEM_REFUND_MSG` followed by one line per returned coin and item.
3. Let the item's two played hours run out (or buy, then wait): the popup no longer opens and the
   tooltip's Refundable line is gone.
4. With no vendor open, typing `/run ContainerRefundItemPurchase(0, 1)` on a purchased item shows
   `ERR_INTERNAL_BAG_ERROR` ("Internal bag error") and refunds nothing.
