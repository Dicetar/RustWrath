# Charms (Souls mode)

Design, 2026-12-10. Diablo 2's charms for RustWrath: small items that give stats just by being
carried, here only while they sit in a **Charm Pouch**. The owner approved the shape in the
2026-12-09 brainstorm; the numbers and mechanism below are this session's calls, marked *(my
call)*, and are tuned live in the script's `K` table.

## Intent

Wanderer (promoted creature) kills give a new kind of loot that is neither gear nor a consumable.
The pouch has few slots, so the game is choosing which charms to keep. Charm stats are small:
the owner finds gear enchants already too strong in Souls mode.

## Active slots and storage; the Catalyst Bag (owner, 2026-12-11, later)

The owner asked for slotted charms, with the pouch holding just the dropped ones. He chose: an
active charm-slot panel, pouches growing the active slots, and the same style of bag for
catalysts, which drop from wandering elites and clog the main bags.

- **Charms tab, two parts.** Its first cells are the **active slots**, on a green ground: only a
  charm there counts. There are 6 at first, and a Large or Grand Charm Pouch drop grows them to 9
  or 12. **Storage** follows (36 slots): every drop lands there and counts for nothing until the
  player moves it to an active slot. A charm dropped from the bags onto a cell goes into that
  cell; one dropped on the Charms button goes to storage.
  - The server numbers the active slots 1 to 12 and storage 13 to 48, so the charms already in the
    tab stay active.
  - When storage is full, a drop goes to the bags, then to the claim queue.
  - The Charms view keeps slot order whatever the sort mode.
- **Catalyst Bag.** The bag window gets a third button, Catalysts (also `/catalysts`), with 48
  slots (`rustwrath_catalyst_bag.lua`, `CatalystBag.xml`).
  - Every catalyst in alchemy's list that reaches the bags moves in one tick later, by loot or any
    other way. Grey items are left to the Junk Bag.
  - The alchemy pot counts and spends catalysts straight from this bag, as it does from the Junk
    Bag. A stack the player takes out stays in the bags. `/catalysts collect` sweeps the bags.
  - Crash safety uses the Junk Bag's journal.
  - Every catalyst goes in, including trade goods like Wool Cloth: the owner's pick. A crafter
    takes those out by right-click.

## Charms tab (owner, 2026-12-11): replaces the pouch bag

The owner meant an **extra** space for charms, like the Junk tab, not a bag that takes one of the
four bag slots (a full set of bag slots also made the pouch refuse to equip). So:

- The bag window gets a **Charms** button beside the Junk button (and `/charms`). It shows the
  Charms tab in the same grid: 6 slots to start, 9 or 12 once a Large or Grand Charm Pouch drops.
  A pouch is no longer an item: its drop grows the tab at once (it never shrinks).
- **Only charms in the Charms tab count.** A charm in the bags, bank or mail does nothing, as a
  charm outside the pouch did. One unique still counts at a time.
- New charms go straight into the tab while it has a free slot, else into the bags (else they wait
  for `.charms claim`). Right-click a tab slot to take the charm out (to trade, sell or mail it);
  drop a bag charm on a tab slot or on the Charms button to put it in; left-click picks up, moves
  and swaps, as in the Junk tab.
- Server: characters DB `rw_charm_tab` (guid, slot, entry, rolls as `key=value;...`) and
  `rw_charm_tab_size` (guid, size). A charm in the tab is a row, not an item; taking it out makes
  the item again with the same rolls (enchant slots 7-11). Every move writes the row first and
  saves the character right after, so a crash can at worst leave a charm in both places, never lose
  one *(my call: simpler than the Junk Bag's journal; a duplicate charm is harmless next to a lost
  one)*.
- Moving over (login, and for players online at a reload): a Charm Pouch in a bag slot or the bags
  grows the tab to its size, the charms inside it go into the tab (or the bags when the tab is
  full), and the pouch item is removed.
- Protocol: prefix `RWCHARM`, TAB-separated, as the Junk Bag's. Client to server: `HELLO`,
  `TAKE <slot>`, `PUT <bag> <slot>` (client numbering), `MOVE <from> <to>`. Server to client:
  `TAB <size>`, then `ITEM <slot> <entry> <icon item> <quality> <name> <line>...` per charm,
  then `END`; `ERR <text>` for a refusal. The client's `CharmTab.xml` holds the list and does
  the clicks; `ui_items/native.rs` draws it in the bag grid (needs a client restart to load).

The pouch-as-bag text below is kept as history.

## Goals

- A Charm Pouch: a real bag that goes in a bag slot, as a quiver or soul bag does. 6 slots to
  start; bigger pouches (9, 12) drop from elites and bosses.
- Only charms inside the pouch count. A charm anywhere else (backpack, other bags, bank) does
  nothing. With two pouches equipped, only the biggest counts *(my call)*.
- Drops from wanderer kills: rare a small charm (1 stat), elite a large charm (2 stats), boss a
  grand charm (2 stats and 1 charm-only special), plus a small chance at a unique charm.
- Every unique charm in an active slot counts (owner, 2026-12-13; it was one at a time). Each unique
  is still `maxcount 1`: one of each.
- **Charm slots** (owner, 2026-12-13): half of the uniques that drop also roll +1 to +5 charm slots
  (weights 35, 28, 20, 12, 5; my call). Each adds an active slot and a storage slot while the unique is
  active, up to 48 active and 72 storage, which is what the bag window shows at its largest.
  When slots close, their charms move to free active slots, then to storage; storage never closes
  over a charm. Storage is numbered from slot 101 since then (from 13 before; moved once at load).
  The roll is a sixth line, kept in enchant slot 0 while the charm is an item.
- Readable in game with no client change: the stats are the charm's own enchant lines in the
  tooltip, and `.charms` prints the pouch and its totals.
- Everything is live ALE Lua: no C++, no restart, no client build.

## Non-goals

- Charms from ordinary creatures, vendors or crafting.
- Rerolling or upgrading charms. Parked for the later backlog if the owner wants it.
- A dedicated charm UI. The stock bag frame shows the pouch.

## Mechanism

**Items** (world DB `item_template`, created by the script and made live through the
rw_native bridge, as the Moveset Stone is). Block 861030-861049:

| entry | item | quality | notes |
|---|---|---|---|
| 861030 | Small Charm | green | 1 stat |
| 861031 | Large Charm | blue | 2 stats |
| 861032 | Grand Charm | purple | 2 stats + 1 special |
| 861033-861035 | unique charms | orange | fixed specials, rolled values, maxcount 1 |
| 861040 | Charm Pouch | white | 6 slots |
| 861041 | Large Charm Pouch | green | 9 slots |
| 861042 | Grand Charm Pouch | blue | 12 slots |

- The pouches are **soul bags** (container subclass 1) and every charm carries the soul-shard bag
  family (`BagFamily 4`). The server's own bag rule (`ItemCanGoIntoBag`) then keeps everything but
  charms and soul shards out of a pouch, and new charms go into the pouch first when it has room.
  Soul shards may share a pouch; they count for nothing there *(my call: of the stock special
  bags, soul shards touch the fewest players)*.
- Each charm's description says "Counts only while it sits in a Charm Pouch."

**Rolls live in the charm itself.** Each rolled stat is one enchant in the charm's property
enchant slots (`PROP_ENCHANTMENT_SLOT_0..4`, slots 7-11). So a charm keeps its rolls through
the bank, mail, trade and auction with no extra table, and the client's tooltip shows each roll
as an enchant line ("+3 Strength"). The rows are name-only `spellitemenchantment_dbc` rows in
101000-101999 (the RustWrath server band the bridge already sends at login), one row per stat
and value: id = the stat's base + value − 1, bases laid out from the stat list in order (never
reordered; append only). A charm is never equipped, so the enchants never apply by themselves.
*(My call: this replaces the proposed per-guid live table, which would need cleanup and could
drift from the item.)*

**Applying stats.** The script sums the pouch's charms per stat and puts one hidden, passive,
stacking aura per stat on the player at one stack per point (`AddAura` + `SetStackAmount`). The
aura spells are `spell_dbc` rows 861030-861043, cloned from the seeded "Self All Stats" shell
through `RW_ENCHANT_ROWS.ensure_spells`, as the enchant scripts make theirs. Passive auras are
not saved and survive death, so the script re-applies at login.

When it re-sums: every 1.5 s for each player in world it compares a cheap signature of the pouch
(bag item guid, charm guids) and re-applies only on a change, plus at once on login and on
`.charms`. ALE has no event for moving an item between bags, so the poll is the dependable
trigger *(my call)*.

**Specials** are percentages that other scripts read through a global:

```lua
local v = RustWrathCharms and RustWrathCharms.special(player, key) or 0 -- whole percent points
```

| key | text on the charm | who applies it |
|---|---|---|
| `attune_4` .. `attune_8` | <Element> attunement: +N% haste effect on spellcasting (3 % a point) | this script: a HASTE_SPELLS aura (861081), the player's own spell haste times N %, recomputed every poll; the five share one cap |
| `skill_cost` | Abilities cost N% less | this script: MOD_POWER_COST_SCHOOL_PCT on all schools (861070), so mana, rage, energy and runic power; weapon-skills cuts its Lua mana cost by the same points |
| `skill_cooldown` | Ability cooldowns N% shorter | this script: WotLK has no general cooldown reduction, so one percent SPELLMOD_COOLDOWN aura per class family with every class mask bit (861071-861080); weapon-skills shortens its own cooldowns by the same points |
| `catalyst_find` | N% more catalysts and Memory Stones from wanderers | this script (an extra catalyst roll at base odds × N%); catalysts session for Memory Stones |
| `stance_damage` | +N% stance damage | `rustwrath_souls.lua`, one line at the stance cost |
| `wanderer_gold` | N% more gold from wanderers | this script (bonus money on the kill) |

Attunement ids are the weapon-skills design's (4 Magic, 5 Cold, 6 Fire, 7 Sacred, 8 Lightning).
Owner, 2026-12-10: attunement lines raise the impact of haste on spellcasting, and ability cost and
cooldown apply to every ability, not only weapon skills. The attunement lines no longer touch the
weapon's elemental share. Charms found before keep their enchant ids; the load renames the rows
whose text changed (the client reads names at login, online players are sent them at once).
Known limit: the cooldown aura is the player's own class family only. A multiclass character's
spells from a second class keep their full cooldown: putting all ten family auras on one player
would make the client's spell-modifier cells (summed per mask bit, not per family) show ten times
the cut in tooltips. Ability cost has no such limit (it is per school).

## Stats

A separate, small table, not the enchant tiers. Values are flat and about a fifth of a
same-level T7 enchant (T7 Strength is +72 at level 80, so a charm's Strength tops out at +14).
A stat's top value at the drop's level is `ceil(max80 × (level / 80)^1.2)`, at least 1; a roll
is uniform from half the top (rounded up) to the top. No stat repeats on one charm.

| stat | aura | per point | max at 80 |
|---|---|---|---|
| Strength, Agility, Stamina, Intellect, Spirit | MOD_STAT | 1 | 14 |
| Critical Strike, Haste Rating | MOD_RATING (melee, ranged, spell) | 1 | 14 |
| Hit Rating | MOD_RATING | 1 | 12 |
| Attack Power | MOD_ATTACK_POWER + ranged | 2 | 14 (28 AP) |
| Spell Power | MOD_DAMAGE_DONE + MOD_HEALING_DONE | 1 | 16 |
| Armor | MOD_RESISTANCE (physical) | 10 | 14 (140) |
| Health | MOD_INCREASE_HEALTH | 10 | 14 (140) |
| Mana per 5 s | MOD_POWER_REGEN (mana) | 1 | 6 |
| All Resistances | MOD_RESISTANCE (all magic) | 1 | 10 |

Specials do not scale with level: attunement 2-5 points (6-15 %), skill cost 5-12, skill cooldown 4-10,
catalyst find 10-25, stance damage 3-8, wanderer gold 15-40.

**Uniques** *(my call, names and mixes tunable)*. 113 of them (owner, 2026-12-10: "more unique
effects, like 100 or more"). The first three are 861033-861035 in the main script:

- **Tyrant's Heart**: all five primary stats, Critical Strike, stance damage, wanderer gold.
- **Wanderer's Eye**: Stamina, Haste Rating, catalyst find, wanderer gold.
- **Stormbound Sigil**: one random attunement, Spell Power, Attack Power, skill cost, skill
  cooldown.

The other 110 (861100-861209) are data in `rustwrath_charms_uniques.lua`, in themed groups of
ten: brutes, duelists, mages, healers, elemental relics, guardians, wanderer-hunters,
weapon-skill relics, travellers, dark relics and legends. Each mixes up to five lines from the
whole table, including effects that only uniques roll:

| effect | how | range |
|---|---|---|
| Dodge, Parry, Block, Expertise, Armor Penetration, Resilience Rating | MOD_RATING aura | level-scaled, 12-14 at 80 |
| Fire, Frost, Nature, Shadow, Arcane Resistance | MOD_RESISTANCE aura | level-scaled, 20 at 80 |
| movement speed | MOD_INCREASE_SPEED aura | 2-5 % |
| damage done | MOD_DAMAGE_PERCENT_DONE aura | 1-3 % |
| less damage taken | MOD_DAMAGE_PERCENT_TAKEN aura (−1 a stack) | 1-3 % |
| healing received | MOD_HEALING_PCT aura | 2-6 % |
| maximum health | MOD_INCREASE_HEALTH_PERCENT aura | 1-4 % |
| critical damage | MOD_CRIT_DAMAGE_BONUS aura | 2-6 % |
| mounted speed, swim speed | speed auras | 4-10 %, 10-30 % |
| health regeneration in combat | MOD_REGEN_DURING_COMBAT aura | 5-15 % |
| health / mana on a kill | this script, every kill | 1-3 % / 1-4 % |
| experience, reputation | `PLAYER_EVENT_ON_GIVE_XP`, `ON_REPUTATION_CHANGE` (gains only) | 3-8 % |
| gold from every kill | this script: % of the creature's average gold | 5-15 % |

Their aura spells are 861050-861069; the enchant rows continue the layout to 101617.
`M.add_uniques` takes more entries (861100-861299) at any time; a new entry is a new item row,
made live on the next load. Never renumber an entry: charms already found keep it.

Unique stat values roll at the top of the level's range; percentages at the top half of theirs.
A unique drop picks one the character does not already own (bags or bank).

## Drops

The charm script has its own kill handler and does not edit `rustwrath_souls_bosses.lua`. One
tick after a kill it reads `RUSTWRATH_SOULS_BOSSES.killed(guid)` (agreed with the
wandering-bosses session): escorts give nothing. A pet's or totem's killing blow
(`PLAYER_EVENT_ON_PET_KILL`, 58) counts as the owner's kill. In a group only the player (or pet
owner) with the killing blow rolls. The bosses script records a wanderer's spoils on the
player-kill hook only, so a pet-killed wanderer gives no charm until that script also hooks 58.

| wanderer | charm | unique | Large Charm Pouch | Grand Charm Pouch |
|---|---|---|---|---|
| rare | small 25 % | none | none | none |
| elite | large 40 % | 0.5 % | 2 % | none |
| boss | grand 75 % | 2 % | 5 % | 2 % |

The first charm a character gets comes with a Charm Pouch if it owns none (bags or bank). A
charm that does not fit (bags full) waits; `.charms claim` hands it out when there is room
(kept in the character DB table `rw_charm_pending`, so it survives a relog or a script
reload; login reminds the player). A pouch that waits gets its "put it in a bag slot" hint when
claimed. *(All odds my call, in `K`.)*

## Commands

- `.charms`: the counting pouch, each charm's stats, the totals, and the specials.
- `.charms claim`: the charms that did not fit.
- GM only: `.charms give <small|large|grand|unique|pouch|pouch9|pouch12> [level]`, for testing.

## Anti-goals

- Charms that count from the backpack or bank.
- Charm stats near enchant strength.
- A charm whose rolls change by themselves (relog, mail, bank).
- Editing another session's loot code blind.

## Testing

`integrations/ale/audit/charms_test.lua` in the lupa mock: rolls (sizes, no repeats, ranges,
level scaling, unique rules), the enchant id layout, the pouch sum (only the counting pouch, one
unique), the aura stacks and removal, the specials API, the drop handler with the bosses API,
the first-pouch rule and the claim queue.

## Owner to see it

Nothing to build. The script loads live; the items, enchant rows and aura spells are made live
through the rw_native bridge on load. Log in (or `.reload ALE` with the client open), then
`.charms give pouch` and `.charms give grand` as a GM, or kill wanderers.
