# Test crates

Status: live on BridgeLab since 2026-12-05 (server side). The window needs a client build that has
`TestCrate.xml`; until then the commands still give crates, but using one does nothing.

## Why

The owner tests enchants, procs and gear on many characters. Handing out the test items directly
fills bags, and the leftovers have to be cleaned up by hand. A test crate is one bag slot that holds
any number of test items, opens like a bag, and cleans itself up: every test item vanishes after
its time (30 minutes by default). Test-only by the owner's choice: a crate is not general storage.

## Approach

The 3.3.5a client and server have no bag-inside-a-bag, and the server is hotpatch-only (no C++).
So the crate is an ordinary item whose contents live server-side, in the characters DB under the
crate's item GUID, and a RustWrath window shows them:

- Server: `integrations/ale/rustwrath_test_crate.lua` (ALE). It makes item 860000 "Test Crate"
  live through the rw_native bridge, keeps the store, gives crates, and sweeps expired items.
- Client: `crates/benilla-app/assets/ui/TestCrate.xml` (a layer file). Using a crate (right-click)
  is intercepted by entry in `ui_items::send_item_use`, like the Enchant Bottle, and opens the
  window instead of sending a use to the server.
- They talk over addon whispers to oneself under the prefix `RWCRATE`; the protocol is in the
  script's "The window" section. The server checks every field again.

## Using it

GM rank 1 or more:

| command | gives |
|---|---|
| `.testkit` | the kit list |
| `.testkit <kit> [minutes]` | a crate holding the kit: `stats`, `procs`, `armour` (or `armor`) |
| `.testkit all [minutes]` | one crate per kit |
| `.testkit clear` | destroys every test item and crate of yours now |
| `.testcrate <item>[x<n>][:<e1>[:<e2>[:<e3>]]] ... [<m>m]` | a crate holding those items, enchants in PERM, TEMP and BONUS |

Minutes run from 1 to 1440. In the window, click an item to take it out to your bags, "Take all"
to take out what fits, and drag a test item onto the window to put it back.

## The test dummy

Every crate's first slot is a Test Dummy item (860001), something to hit while testing the rest.
Take it out and use it: a dummy appears 3 yards in front of you, facing you, at your level with
1,000,000 health. Using the item again moves it; one dummy per character; it vanishes with the
item (and with `.testkit clear`).

Unlike the stock training dummies (`npc_training_dummy` sets every hit to 0), it takes real
damage, so procs, the combat hub and health-percent effects see real hits. It cannot die (a
killing hit leaves 1 health), never chases or swings, and 5 s after the last hit leaves combat,
heals to full and drops its auras.

- The creature is the first seeded pool creature, 820000 (`integrations/sql/DUMMY_POOLS.md`):
  the script rewrites its `creature_template` row once and reloads it live; the model, faction,
  level and health are set on each spawn. Its AI is ALE creature events by entry.
- The item has the usable pool items' shape: stock spell 18282 ("Dummy Spell", instant, self)
  makes it usable on any client, and the script stops the cast.

## Rules

- Crates and the items taken out of them are soulbound and tracked (`rustwrath_test_items`).
  When their time runs out they are destroyed wherever they are: bags, worn, bank, keyring.
- An item taken out has its crate's time; an item put back keeps its own time.
- Only tracked test items of yours go into a crate; a real item is refused, and so is a crate.
- A stackable item is not taken out while you carry the same item, so a test stack never merges
  into a real one.
- Taking out deletes the stored row before making the item, and putting back destroys the item
  before storing it: a failure loses a test item, never doubles one.
- The sweep runs every 15 s with one query for all owners (BridgeLab keeps ~1500 playerbots
  online). An offline owner's expired items are destroyed at their next login, and only
  characters that have test items are swept at login.

## Not in v1

- Equipping straight from the window: take the item out, then equip it.
- Kits for other gear slots or classes: add rows to `KITS` in the script (it reloads live).
