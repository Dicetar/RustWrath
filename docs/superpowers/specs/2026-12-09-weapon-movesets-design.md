# Weapon movesets: a Souls moveset per weapon

Status: design, 2026-12-09. Owner decisions from the 2026-12-09 brainstorm and this session; the
calls marked *(builder's call)* are this session's and can be changed.

## Why

Today every weapon of a WoW subclass swings the same Elden Ring moveset
(`scripts/combat-kits.csv`: every one-handed sword is the Longsword). The owner wants weapons to
feel different from each other: each weapon carries its own moveset, rolled when it is found or
made, kept with the item for good, and changeable with a moveset stone that also lets the player
pick the moves within the moveset. The weapon-skills/attunement session builds on the same
groups and the same per-item table.

Goals: per-item movesets, server-owned and persistent; the stone with per-slot move picks; the
client swinging the item's moveset in either grip and in either hand.
Non-goals: new animations (only what the reference extracts), staff spell casting (the
catalysts session), Shadow of the Erdtree movesets (backlog: "Light Greatsword and other SOTE
movesets", blocked on the owner unpacking `chr/c0000_a6x.anibnd.dcx`).
Anti-goals: a weapon whose moveset changes by itself (on relog, mail, bank), or a client that
decides movesets.

## Constraints

- Server work is ALE only (`integrations/ale`, live-reloaded); no C++ rebuild. The typed
  `item_instance_data` table (S02-02) has fixed C++ columns, so it is not used.
- New `item_template` rows load only at server start: the stone reuses a stock item, as the
  enchant bottle does.
- The client keeps working with no row (an unknown item, an old server, a missing kit file): it
  falls back to the subclass kit of `combat-kits.csv`, then `player.kit`, then the stock profiles.
- Kits are generated locally from the owner's Elden Ring data and never committed.

## Approaches

1. **ALE table + `RWROW` rows + client kit built from type and move picks** (chosen). The server
   stores a type and the move picks per item guid and sends them as a server row; the client
   reads the type's kit and swaps row contents by name. Live, no rebuild, one table other
   sessions can add columns to.
2. **A column on the C++ `item_instance_data` table.** Rides the existing delete hooks and
   `item_data` row, but needs a core rebuild for this and for every column the other sessions
   add. Rejected.
3. **Client-only, a stable pick from the item guid.** No server work, but no stone, no crafted
   vs dropped rule, and not authoritative. Rejected.

## Groups

The **type** is one Elden Ring moveset from the reference `WEAPONS` table.

| WoW weapon | Group (types) |
|---|---|
| 1h sword (7), exotic (11) | Longsword, Rapier, Curved Sword, Uchigatana |
| 2h sword (8), exotic 2h (12) | Claymore, Greatsword (ER colossal sword), Heavy Thrusting Sword, Curved Greatsword |
| polearm (6), spear (17), staff (10) | Short Spear, Great Spear, Halberd, Twinblade; Reaper only for a scythe-shaped name |
| 2h mace (5) | Great Hammer, Colossal Weapon |
| fist (13) | Fist, Claw |
| dagger (15) | Dagger (fixed) |
| 1h axe (0) | Battle Axe (fixed) |
| 2h axe (1) | Greataxe (fixed) |
| 1h mace (4) | Club, or Flail when the name says flail/morningstar (fixed) |
| held in off-hand (orbs, armour 4/0 in the off-hand slot) | Torch (fixed) |

Exotic and spear subclasses join the group of their grip *(builder's call)*. Bows, guns,
crossbows, wands, thrown, fishing poles and miscellaneous keep their `combat-kits.csv` kit and
get no roll and no stone. Light Greatsword joins the 1h and 2h blade groups once it can be
imported.

Staves are catalysts: they roll a pole type for their light attacks; their heavy attack is the
catalysts session's to turn into a cast. The stone offers staves no heavy slots.

## Which type an item gets

- **Crafted** (`PLAYER_EVENT_ON_CREATE_ITEM`): random from the group, any quality.
- **Everything else** (looted, quest reward, bought, already owned): white and green random from
  the group; blue and up fixed per item entry:
  1. a name keyword, first match wins *(builder's call; the list lives in one table in the
     script)*: Rapier/Epee/Foil → Rapier; Katana/Uchigatana → Uchigatana;
     Scimitar/Sabre/Saber/Cutlass/Shamshir/Falchion/Tulwar → Curved Sword (1h) or Curved
     Greatsword (2h); Longsword/Broadsword → Longsword; Estoc → Heavy Thrusting Sword (2h) or
     Rapier (1h); Claymore → Claymore; Zweihander/Colossal → Greatsword; Pike/Lance → Great
     Spear; Spear/Javelin → Short Spear; Halberd/Glaive/Poleaxe/Bardiche/Voulge/Partisan →
     Halberd; Scythe/Reaper/Sickle → Reaper; Twinblade/Double-bladed → Twinblade;
     Maul/Sledge/Warhammer → Great Hammer; Pillar/Totem/Giant → Colossal Weapon;
     Claw/Talon/Ripper → Claw; Flail/Morningstar/Morning Star → Flail;
  2. else attack speed (`item_template.delay`), slow to heavy *(builder's call)*:
     1h blades ≤1.7 s Rapier, ≤2.1 Curved Sword, ≤2.5 Uchigatana, else Longsword;
     2h blades ≤3.0 Heavy Thrusting Sword, ≤3.3 Curved Greatsword, ≤3.6 Claymore, else Greatsword;
     poles ≤3.0 Short Spear, ≤3.3 Twinblade, ≤3.6 Halberd, else Great Spear;
     2h maces ≤3.5 Great Hammer, else Colossal Weapon; fists ≤2.0 Claw, else Fist;
  3. else a stable pick from the entry id (`entry % #group`).
- When: crafted and looted items roll at that moment; anything else rolls the first time the
  server sees it without a row (login sweep, equip, store). Random rolls pick the type only; its
  moves are the type's own.

## Storage

Characters DB, created by the script on load:

```sql
CREATE TABLE IF NOT EXISTS `rw_weapon_traits` (
  `item_guid` int unsigned NOT NULL,            -- item_instance.guid
  `moveset` varchar(32) NOT NULL,                -- type key, e.g. 'rapier'
  `moves` varchar(255) NOT NULL DEFAULT '',      -- move picks: 'Light2:Light4,Heavy1:Heavy2'
  `origin` tinyint unsigned NOT NULL DEFAULT 0,  -- 0 random, 1 fixed by item, 2 stone
  `skill` smallint unsigned NOT NULL DEFAULT 0,  -- weapon-skills session: Ash of War id, 0 none
  `attunement` tinyint unsigned NOT NULL DEFAULT 0, -- weapon-skills session: attunement id, 0 none
  PRIMARY KEY (`item_guid`)
);
```

`moveset = ''` means "no moveset": a row other systems keep on a non-weapon (the weapon-skills
session's skill and attunement stones). The server never rolls over it and the client does no
kit lookup and prints no Moveset line for it. Rolls call every
`rw_weapon_traits_on_roll[name](player, item, row, origin)` before the row is written, so a hook
can set its own columns in the same write.

The item guid survives bags, bank, mail, trade and the auction house, so the row follows the
item. Rows whose guid is gone from `item_instance` are deleted when the script loads. Other
sessions add their columns with `ALTER TABLE … ADD COLUMN` guarded by an
`information_schema` check, and send them in the same row.

## Server → client

`rw_native_send_row(player, "weapon_traits", guid_low, { {"moveset", key}, {"moves", picks} })`,
i.e. `RWROW\tweapon_traits\t<guid>\tmoveset=rapier\tmoves=Light2:Light4,Heavy1:Heavy2`. Sent at
login for every weapon and held item the player has (worn, bags, bank), on a new roll, on an
equip, and after a stone change.

## The stone

A new item, 861000, made live through `rw_native` *(builder's call: its use spell is the stock
Dummy Spell, and `ITEM_EVENT_ON_USE` opens the menu)*, plus `.moveset`, which opens the same menu
(confirming still takes a stone). Sources *(builder's call)*:
- 3% from an elite, 10% (25% until 2026-12-12) from a promoted creature or wandering boss, for the killer;
- 50 gold at every weapon merchant (the spawn table has no zone ids to pick cities by).

It cannot be sold: all dungeon trash is elite, so a sell price would mint gold (the weapon-skill
stones follow the same rule). A drop with full bags is announced and lost. Confirming without a
change keeps the stone. Using it opens a gossip menu:

1. pick the weapon: main hand or off hand;
2. pick the type from its group (fixed groups have one; Reaper only for scythe names);
3. pick moves per slot, each showing its current move:
   - Light 1–6 (the combo, in order), running light, roll attack, backstep attack, crouch
     attack — any of the type's light moves (Light1–6, RunLight, RollAttack, BackstepAttack,
     CrouchAttack);
   - Heavy 1, Heavy 2 — Heavy1 or Heavy2, each with its charged form;
   - running heavy — RunHeavy, or Heavy1/Heavy2 (released, without the charge);
   - jump attacks, the guard counter and the off-hand/paired chains are fixed;
4. Confirm uses up one stone and saves; Cancel keeps it. Every weapon takes the stone.

The slot lists are the same for both grips; a pick names moves, and each grip's kit has its own
version of that move.

## Client

- `scripts/combat-movesets.csv`: `key,weapon` per type (e.g. `rapier,Rapier`).
  `scripts/import-kits.ps1` also imports `kits/moveset-{key}-one.kit` (with `--off-hand`) and
  `kits/moveset-{key}-two.kit` for each.
- `server_rows.rs` takes `weapon_traits` rows into a session static (as `item_data`), keyed by
  item guid low.
- `combat_kit.rs`: the main-hand and off-hand item guids look up their traits. A known type reads
  `moveset-{key}-{grip}.kit` for the held grip, then applies the picks: a slot keeps its id,
  name, kind and links and takes the picked move's timing, clip, hits, stamina, motion, turn and
  i-frame data (a charged heavy swaps its `…Charge` row too). A missing file or pick falls back
  to the subclass kit as today. A traits row for an equipped item reloads the kit.
- Off-hand dual wielding takes the off weapon's left chain from its own type's kit. An orb in the
  off hand swings the Torch's left chain.
- Item tooltips print `Moveset: Rapier` (with `(custom)` when moves are picked).

## Settled after review *(builder's calls)*

- The server's slot menu is static; it does not know kit contents. On the client a pick whose
  move is missing from the held grip's kit (some types lack a crouch attack or a second heavy)
  leaves that slot as the kit has it, and a slot the kit lacks is skipped. A type without a
  left-hand chain gives none, as today.
- Rows are never recomputed: a later change to the keyword or speed tables reaches new items
  only (the anti-goal above). A stone change (`origin` 2) is final until the next stone.
- "Crafted" is whatever fires `PLAYER_EVENT_ON_CREATE_ITEM` (crafting and other spell-created
  items).
- With a two-handed weapon the off hand is empty, so only the main hand's row matters.
- If no stock item with a usable self-cast spell fits, the stone is still a stock item, opened by
  `.moveset` and by the client's item-use path, like the enchant bottle's window.

## Left to the builder

Which stock item becomes the stone, drop rates and price, the gossip menu wording, and the
client's internal shape (statics vs resource fields, following the hot-patch guidance).
