# Bank: an item with a tooltip and no icon

Status: fixed in source; compile and tests by CI; unseen in game
Owner: Claude (interface rewrite session), 2026-12-13
Files: crates/benilla-app/src/item_watch.rs, item_lane.rs

Owner report: "invisible item icons in bank", with a Moveset Stone shown by its tooltip alone.

## Cause (read from source, not reproduced in the client)

1. `PLAYERBANKSLOTS_CHANGED` was sent as 1.12 sends it, with no argument or with `"player"`. The
   3.3.5 bank (`BankFrame.lua:166`) compares the argument with a number and repaints that one slot,
   so it raised an error and repainted nothing. The reference sends `slot - 38`
   (`Player_C.cpp:10813`, `PaperDollInfoFrame.cpp:304`).
2. This client's icon comes with the item's record, which the server answers later. That answer
   raised `BAG_UPDATE` for a banked item, and the 3.3.5 bank does not listen to it, so a slot drawn
   before the answer stayed blank until the bank was opened again.

## Change

The event carries the slot (1-28 the bank, 29-35 its bags) in a 3.3.5 session, for a moved item, a
stack, an enchantment, an item that went, and an item whose record arrived. `"player"` is dropped
there. The slot is worked out as the item lane fires: the record answers run through a watcher that
has no 3.3.5 inventory (`net/objects.rs`, `item_watch`). 1.12 is unchanged.

## Owner checks

1. Open the bank right after logging in: every item has its icon.
2. Put an item in and move it about with the bank open: the icon follows.
