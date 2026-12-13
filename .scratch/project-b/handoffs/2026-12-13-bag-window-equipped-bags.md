# Bag window: the equipped bags

Status: landed in source; compile and tests by CI; unseen in game
Owner: Claude (interface rewrite session), 2026-12-13
File: crates/benilla-app/src/ui_items/native.rs

Owner request: "I need icons of active bags in new bag ui - right now i cant change my equipd bags".
The native window drew the slots of every bag but not the bags, so a bag had no place to be dropped
on or taken off from.

A row under the grid shows the backpack and the four bag slots, in every view and panel:

- drag a bag onto an icon: equips it, or swaps it with the one there (`PutItemInBag`);
- drag a bag off its icon into the grid: takes it off (`PickupBagFromSlot`);
- drop any other item on an icon: it goes into that bag (`PutItemInBackpack` for the backpack);
- hover: the bag's tooltip, and the slots that bag holds light up.

The server decides whether a bag may come off or be swapped (a full one is refused with its own
message). State is in the live store (`bags.row_*`), so a running client takes it as a patch.

## Owner checks

1. Drag a bag from the grid onto an empty slot, then onto an occupied one.
2. Drag an empty bag off into the grid.
3. Hover each icon.
