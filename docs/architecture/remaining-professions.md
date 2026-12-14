# The remaining professions (plan, 2026-12-14)

Status: plan for owner review ("lets plan the rest"). Nothing here is built. It covers Mining,
Herbalism, Lockpicking, Jewelcrafting, Engineering, Inscription and Enchanting, and the thin recipe
lists of the crafts that are already live. Not seen in game yet: every profession minigame so far
(Fishing, Skinning, the Work Panel crafts), so their feel is the biggest unknown in this plan.

## What exists

| Profession | Minigame | Recipes |
| --- | --- | --- |
| Fishing, Skinning | the Bite, the Cut (one press) | - |
| Blacksmithing, Tailoring | Work Panel | 1 each |
| Cooking, Leatherworking | Work Panel | 3 each |
| Alchemy | the pot (choosing, no timing) | free mixing |

## Two rules for everything below

1. **Fine is a bonus item, never a swap.** Fishing and Skinning replace the plain item with its Fine
   entry. Stock recipes, quests and smelting do not take a Fine entry, and only 4 of the 12 Fine
   items (three fish, Light Leather) are used by a recipe of ours, so a "win" can leave the player
   without the item they needed. From here on the player keeps the full normal loot and a good press
   **adds** one Fine item. Fishing and Skinning move to the same rule in ticket P01.
2. **A minigame must earn its time.** Gathering gets one because each node is one decision. Bulk
   chores (smelting, milling, prospecting, disenchanting) get none: they are done dozens of times in
   a row and their casts are short (Milling 1.0 s, Prospecting 2.0 s).

The rules already in use stay: only a client with the RustWrath channel gets a minigame
(stock clients and playerbots keep stock behaviour), the server checks that the right cast is
running before it takes a press, a miss never costs the normal loot, all numbers live in Lua.

## Gathering

All three run during the stock cast, as the Cut does, with K as the one gathering key. They share
one server module and one client window; each has its own way to play.

| Profession | Stock cast | How it plays | Good result |
| --- | --- | --- | --- |
| **Mining: the Vein** | 3.2 s | Three bright seams pass under the pick; strike each one. The score is the average of the three. | +1 Fine ore; three clean strikes can also shake loose a gem the vein already has in its loot table |
| **Herbalism: the Root** | 3.0 s | Press to start pulling, press again to stop inside the green. Too early leaves root behind, too late tears it. | +1 Fine herb |
| **Lockpicking: the Tumblers** | 5.0 s | One to four pins by the lock's skill; set each as it lines up. | a small extra coin or catalyst roll; the lock opens either way |

Herbalism uses two presses, not hold-and-release: an override binding is known to deliver a click,
and a key-up has not been tried.

What Fine ore and herbs are for:

- **Fine ore** smelts into a **Fine bar** at a forge (a button, no minigame), and a Fine bar is the
  Fine material of Blacksmithing, Engineering and Jewelcrafting pieces.
- **Fine herbs** go in the alchemy pot and count as two of the herb. Alchemy must be taught to
  recognise them; that file belongs to the alchemy work, so this is agreed with that session first.
  Inscription takes them as Fine material later.

## Crafts: recipes first, then new professions

One hand-written recipe per craft does not scale. The client's `Spell.dbc` (reagents, result,
station) and the world DB's `trainer_spell` (rank) already hold every stock recipe; both were read
for this plan. A script turns them into a Lua data file, and one formula sets difficulty, quality
and durability from the recipe's rank, with a hand-written override where a recipe needs it.
The generated file is game data, so only the script and the overrides are committed; the file
itself is made locally and lives in the server's `lua_scripts` folder.

- **Recipe Book** (phase 2 of `crafting-synthesis.md`): rank brackets, search, favourites, and a
  check mark for pieces made before.
- **Quick Craft** for made-before recipes: one roll, low Fine chance. Without it the Work Panel is
  a chore for anyone who needs ten bandage-grade items.

Then the four new crafts, easiest fit first:

| Craft | Low-rank recipes (rank) | What a grade does |
| --- | --- | --- |
| **Jewelcrafting** | Heavy Copper Ring (5), Malachite Pendant (20), Tigerseye Band (20), Inlaid Malachite Ring (30) | equipment: the quality enchant that Blacksmithing uses |
| **Engineering** | Handful of Copper Bolts (30), Rough Copper Bomb (30), Copper Tube (50), Rough Boomstick (50) | parts and bombs: extra pieces; weapons: the quality enchant |
| **Inscription** | Scroll of Agility and Strength (15), Scroll of Recall (35), Stamina II (75) | stat scrolls: a stronger buff, the way graded food boosts Well Fed; others: an extra copy |
| **Enchanting** | Bracer - Minor Deflection (20), Chest - Minor Absorption (40), Bracer - Minor Stamina (50) | a stronger version of the same enchant |

Enchanting is last on purpose. A graded enchant needs its own enchant rows, and the Enchant Bottle
pays charges for random enchants found in the permanent slot when an item is disenchanted. The
ticket must prove that a crafted enchant gives no charges, or enchanting and disenchanting cheap
gear becomes an endless source of them.

## Order

| Ticket | What | Needs |
| --- | --- | --- |
| P01 | Shared gathering module; Fishing and Skinning move to the bonus rule | - |
| P02 | Mining: the Vein, Fine ore, smelting Fine bars | P01 |
| P03 | Herbalism: the Root, Fine herbs, the pot accepts them | P01, agreement with alchemy |
| P04 | Recipe data from the game files, for the four live crafts | - |
| P05 | Recipe Book and Quick Craft | P04 |
| P06 | Jewelcrafting | P02, P04 |
| P07 | Engineering | P02, P04 |
| P08 | Inscription | P03, P04 |
| P09 | Enchanting | P04 |
| P10 | Lockpicking: the Tumblers | P01 |

First batch: **P01, P02, P03**. It finishes gathering, and P04 can run beside it because it touches
other files. P06-P09 wait for P05, since more crafts without the book only make a longer list.

None of this is known to need a server rebuild. The server side is live Lua; the windows need a
client build or a live patch. Each ticket confirms its own hooks before building.

## Item ids

Used now in 860000-869999: the 8600xx, 8610xx-8613xx, 8620xx, 8625xx and 8630xx blocks (world DB,
2026-12-14). Proposed, to be checked again and reserved in the first ticket: 863100-863199 ore and
bars, 863200-863299 herbs, 863300-863399 scrolls.

## Open for the owner

1. **The bonus rule:** should Fishing and Skinning change too, so a Fine catch comes on top of the
   normal one? Recommended: yes.
2. **Play before building:** ten minutes with one fish, one skinned corpse and one Work Panel piece
   would tell us whether the press feels right before three more minigames copy it. Recommended.
3. **Lockpicking** is a rogue skill in the stock game. Keep it for rogues (and multiclass), or drop
   it from the plan?
