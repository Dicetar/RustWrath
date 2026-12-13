# The gem socketing window

Status: done, landed on main as ceec54474; nothing checked in game
Verification: CI 49160228851: compiles; tests pass (clippy was not part of that run)
Owner: Claude (item socketing session), 2026-12-13
Branch: feat/item-socketing, landed on main
Issue: none (follows 2026-12-13-missing-stock-natives.md)
Next: play the paths under "Try in game"
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a
(`ItemSocketInfo.cpp`, `ItemSocketInfo_Scripts.cpp`, `Tooltip.cpp`)

## What works now

Shift-right-click on a socketed item (bags, the native bag window, the character page) opens the
stock `Blizzard_ItemSocketingUI`. Gems go in from the cursor and come back out, and Apply sends
`CMSG_SOCKET_GEMS` (0x347: the item's guid, then three gem guids). The item and the placed gems are
locked while the window is open. The refund and bind-on-trade warnings end in the same packet.

- The session and the 18 natives: `crates/benilla-ui/src/script/item_socketing.rs`
- Tooltip lines (empty sockets, gems, bonus, "Shift right click to socket") and SetSocketedItem,
  SetSocketGem, SetExistingSocketGem: `script/tooltip_item/sockets.rs`
- Sockets of item templates, the gem tables and the held items' socket enchants, pushed each frame:
  `crates/benilla-app/src/wrath_sockets.rs`, run from `live_pass::feed_pass`
- Decoder `read_item_sockets` (benilla-protocol-wrath), loader `gems.rs` (benilla-formats)

`SMSG_SOCKET_GEMS_RESULT` (0x50B) is not read: the item's own field update carries the enchants.

## Narrower than the reference

- A meta gem's activation condition is not shown: SpellItemEnchantmentCondition.dbc is not loaded.
- The required skill or level of a colourless socket's enchant draws no red line, and neither does
  the level of a gem that is only placed.
- EndRefund(1), EndBoundTradeable("itemenchant") and ("spellenchant") do nothing: this client asks
  neither question, so no cast waits on the answer.

## Try in game

After patching, `/reload`.

- Shift-right-click a socketed helm in the bags and on the character page
- A meta gem on a red socket and a red gem on the meta socket: an error, the gem stays on the cursor
- Place a gem, take it back, swap it for another; close the window and see every lock gone
- Apply on an empty socket, and over an old gem (the "will be destroyed" question)
- The helm's tooltip before and after, and a gem's own tooltip
