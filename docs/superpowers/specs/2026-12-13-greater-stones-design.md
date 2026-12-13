# Greater stones: a use for spare Moveset, Common Skill and Memory Stones

Design, 2026-12-13. Approved by the owner ("Yes, build it") and built the same day.

## Intent

The owner: "im getting a lot of spare movement, common skill and memory stones, give them purpose
like combining into some higher quality or something". Spares combine into something better. In the
live database one character holds 21 Moveset Stones and 16 Memory Stones, another 20 Moveset Stones
and 20 Common Skill Stones; two characters are already at the 10 spell slots a Memory Stone can give.

## Approaches

1. **Greater stones** (the owner's pick): each kind combines into its own better stone. Each stone
   keeps its character; most work of the three.
2. Trade for anything: stones are points for a small shop. Flexible, but feels like a shop.
3. Melt into Enchanting Stones. Simplest, adds nothing new, and two of the kinds are sold by
   vendors, so gold would become weapon upgrades.

## Recipes

| Stones | Result |
|---|---|
| 5 Common Skill | 1 Skill Stone holding a random named skill |
| 5 Moveset | 1 Greater Moveset Stone |
| 3 Memory | 1 Skill Stone holding a named skill you choose |

**Greater Moveset Stone** (new item 861001, epic, stacks to 20, not sold and not sellable): works as
the Moveset Stone does, but its type list is all 24 movesets instead of the weapon's group.
- Weapons only; a held off-hand item is refused, since it has no swing of its own to replace.
- The weapon keeps its real group, so its skill stays valid and skill stones fit it as before. A
  staff's heavy attacks stay with the catalysts.
- An ordinary Moveset Stone can still change the moves of a weapon with a borrowed type. Picking
  another type with it goes back to the weapon's own group.

## In game

Right-click any of the three stones.
- Common Skill Stone and Moveset Stone: the usual menu gains a "Combine 5 ..." line, also with no
  weapon in hand. `.moveset` shows it too.
- Memory Stone: it used to unlock a slot at once. It now opens a menu: "Unlock a spell slot (you
  have 6 of 10)", hidden at 10, and "Combine 3 for a skill of your choice". This also stops a
  misclick from spending one.
- With too few stones the line reads "Combine 5 ... (you have 2)" and does nothing.
- The skill list for Memory Stones shows the named skills the main-hand weapon can carry, with "Show
  every named skill" at the end; with no weapon, every one. Pages as the skill-stone menu's.
- Every combine asks for a confirm that names the cost and the result.

## Never losing stones

- The result is given first. If the bags are full, the player is told and nothing is taken.
- The cost is then taken and checked by count. If it was not taken in full, the result is taken back
  and whatever was taken is returned.
- Both steps run in one server call, so a disconnect cannot fall between them. The menu holds no
  stones: closing it, logging out or a script reload midway costs nothing.
- The count is read again at the confirm, for stones moved or traded while the menu was open. Only
  stones in the bags count, not the bank's.

## Constraints

- Server Lua only: no client change, rebuild, `/reload` or server restart. The client has both kits
  of all 24 movesets.
- Gold: Common Skill Stones cost 5 g at a vendor, so 25 g buys a random named skill. A chosen one
  takes Memory Stones, which only drop.

## Non-goals

Common Attunement Stones, more than 10 spell slots, and taking a greater stone back apart.

## Left to the builder

The shared combine code lives in a new `rustwrath_stone_combine.lua`; each stone's own script calls
it. Tests go in `integrations/ale/audit/`: each recipe, too few stones, full bags, a cost that cannot
be taken, a forged menu choice, stones moved before the confirm, and the greater stone's type list.
Menu wording and the new item's icon are the builder's calls.
