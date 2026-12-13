# Nightfall worlds: every dungeon, sealed zones, generated dungeons

Status: approved by the owner, 2026-12-13. Step 1 (any dungeon at any level, with loot to match) is
built: [plan](../plans/2026-12-13-nightfall-every-dungeon.md). It is not yet tried in game. The rest is not built.
Builds on [Nightfall expeditions](2026-12-10-nightfall-expeditions-design.md), which stays the run
itself: crystal, price, curses, meter, Nightlord, cache, tiers. This document adds where a run can
take you.

"Owner" marks what the owner asked for or picked; everything else is the planner's call.

## Intent

Owner, 2026-12-13: "In the finalized version i want not only near-level dungeons. I want scaled
and/or enemy/loot randomized dungeons from pool of all in game; open instanced zones with locked
borders; procedurally generated diablo/poe-style locations."

Why it matters *(inferred, not the owner's words)*: expeditions are meant to be repeated without end, and
today a level 70 sees about a dozen near-level dungeons, each with the same enemies. New places are what keep the
loop fresh.

## Goals

- **Every dungeon** in the game can be drawn at any level from 11 up, scaled to the player, sometimes
  with its enemies and loot shuffled.
- **Sealed zones:** a private copy of a piece of the open world, with its own enemies and a border
  nobody crosses.
- **Generated dungeons:** layouts of rooms and corridors no one has seen, with correct walls, sight
  and enemy pathfinding.
- One crystal and one set of rules for all three. Works solo, with playerbots, and with a party.

## Non-goals

- Geometry made while the server runs. Layouts are made in batches beforehand (owner picked real maps).
- New models or textures. Everything is built from what the game already ships.
- Quests, vendors, reputation or lore in the new places.
- World maps and minimaps for the new places in the first version.
- The shared world is never changed: Duskwood stays Duskwood.

## Anti-goals (a failure even if it works)

- Enemies that walk through walls, hang in the air or cannot be reached.
- A player who falls out of the world, or gets stuck until a GM helps.
- A missing or old client file that shows an empty void instead of a clear message and a refund.
- A generated dungeon that is one long corridor, or ten that feel like the same one.

## Constraints

- The stock game install is read-only. New client files go in one archive of our own.
- The owner approves each server restart, each C++ build and each client restart.
- No `worldserver` rebuild is planned. The map tools (`vmap4_extractor`, `vmap4_assembler`,
  `mmaps_generator`) are not built here, so they need one small build, at most 2 compilers.
- The live map data (`DataDir`, D:\WOW\Azerothcore_WoTLK_Rebuild\run\data) only ever gains files with
  new map ids. No existing file in it is touched.
- Live scripts stay ALE Lua, reload-safe, under the rules of the expeditions design.
- Generated files are never committed if they contain game data (copied terrain). The tools, the
  recipes and the spawn data are.

## Approaches

- **A. Real private maps (owner picked).** Each sealed zone and each generated layout is a new map of
  type dungeon, so the server itself gives every party its own copy. It needs a client archive, server
  map data and restarts. In return walls, sight and pathfinding are real.
- **B. Scripts only.** Zones by phasing inside the shared map; "dungeons" from building objects put
  down at run time. Faster and no restarts, but the server's pathfinding does not see placed objects,
  so enemies would walk through walls, and a border could only pull you back. Dropped.
- **For the generated geometry:** a whole dungeon as one building file (WMO), which both the client and
  the server's extractor already support as a "one-object map", against rooms placed on a terrain
  tile. One building is picked: indoor light, no terrain underneath, and full control of the walls.

## Part 1: every dungeon (scripts only, first)

- **The pool** loses its level bands: the draw is half from the player's band, as now, and half from
  everything else. Event and escort dungeons stay out, for the reason the script gives today.
- **Scaling** is AutoBalance's, already live. Creatures take levels from 5 below to 1 above the player
  in dungeons, up to 3 above in raids, and exactly the player's level in Blackrock Depths (its
  config says so). A dungeon whose average level is within 5 below to 3 above the player is left
  as it is. Two traps:
  - It leaves alone any creature whose own level is outside 85-115 % of the dungeon's level range.
    Measured, that is three kinds in the whole pool: the run raises Razorfen Kraul's two Ward Keepers,
    sends the Slave Pens' level 80 quest guest away below level 78, and leaves Gundrak's level 1 vipers.
  - Its level sum is a byte and can wrap when a low player enters a high dungeon with a wide level
    spread; those then come out 1 above the player. That is acceptable.
- **Heroic parties:** the Classic dungeons have no Heroic mode and now fit every level, so there is
  always one to draw. The "switch to Normal" message goes away. Our own maps and Classic raids have one
  difficulty only, which the server uses whatever the party's setting, so Heroic parties get those too.
- **Raids** come last in this part: the halls of raids as a rare draw (1 in 10 of the existing
  dungeons, from level 60). The way in already skips the raid group rule. Each raid is
  admitted after its entrance halls are checked, starting with Molten Core, Zul'Gurub, the Ruins of
  Ahn'Qiraj and Karazhan.
  - Raid bosses are removed from the run's copy when it starts, so a run is never a source of raid loot.
  - A raid is not drawn while any real player in the party, or the group's leader, has a lockout
    for it: opening a run clears the save, and raid progress must never be lost that way.
- **Shuffled enemies** (owner: "scaled and/or enemy/loot randomized"): one run in three is *Usurped*,
  shown on the crystal before you confirm. One theme takes the dungeon over:
  - Themes: Undead, Demons, Beasts, Elementals, Dragonkin, Scarlet, Nerubian, Troll.
  - A theme is a list of 6 to 10 ordinary melee, ranged and caster creatures without scripts.
  - Each normal creature is replaced in place by one of the theme with the same rank and, where
    known, the same role, when a player first comes near. The replacement ends at the level and
    strength the replaced creature had after scaling. AutoBalance does not do this by itself, so
    the step starts by proving the way to swap. Bosses, event creatures, friendly ones and
    anything needed to open a door stay.
- **Loot for your level:** gear from a far-off dungeon would be of the dungeon's level. In every run
  outside the player's band, every Usurped run and every run on our own maps:
  - An equipment drop on a corpse is swapped for a random item of the same quality whose required level
    is within 5 below the party's highest real player. It stays an ordinary drop on the corpse, under the group's
    loot rules, without extra enchants. Coins are scaled to the same level.
  - The Tyrant's, the Nightlord's and the cache's gear also come for the player's level. Today
    `give_gear` takes an item from the killed creature's own loot table first, so it needs a small
    option for a level; its extra enchants stay as they are.
  - Quest items and crafting materials stay. So do grey and white gear, and gear listed before a drop
    that only some players may see (a script can't put such a drop back).
  - Chests are not changed, only corpses.
  - This is new work, not a call to something that exists.

## The shared base for parts 2 and 3: our own maps

- **Map ids 800-899** are reserved for this: 800-829 sealed zones, 830-899 generated dungeons. They
  avoid the ids AutoBalance's byte-wide override table would confuse with 229 and 230. The builder confirms
  they are free in the server's and the client's `Map.dbc`, custom archives included.
- **What one map needs:**

  | Where | What |
  |---|---|
  | client archive | the map's files; rows in `Map.dbc`, `MapDifficulty.dbc`, `AreaTable.dbc`, `LFGDungeons.dbc`, loading screen |
  | server data | `maps`, `vmaps` and `mmaps` files under the new id |
  | world DB | the same rows in the `*_dbc` tables, and `instance_template` |
  | script | entry point, spawn points, boss points, theme (a generated Lua data file) |

  The `LFGDungeons` row exists so AutoBalance knows the level range (1-80). It must never appear in
  the Dungeon Finder's own list.
- **The archive** is one file of ours, listed last in the client's profile, kept outside the stock
  install if the profile allows that. The DBC files in it are made from the ones the client uses now, with our
  rows added, so no other mod's rows are lost.
- **Version check:** the archive carries a version, the server script knows its own, and the client
  of each real player in the party reports it. Unless all match, own maps are not drawn and the crystal says
  who is missing them; the other dungeons still work. It is checked again on entering. The builder may use any existing channel for this.
- **Enemies** are ordinary saved spawns of the map, placed by the tool at its spawn points, and the
  run swaps them for the run's theme the way Part 1 does. Purely script-made enemies would break the scaling: AutoBalance leaves
  summoned creatures out of a map's average level, so such a map counts as level 0.
- **The Nightlord** has its own room or marked place here, unlike in the existing dungeons where it
  rises beside the party:
  - It comes at 100 % of the meter, not before. In a generated dungeon its room is shut by a
    gate until then.
  - A small wandering light then appears by the party and flies ahead to it along the real path,
    waiting when they fall behind. There is no map to mark, and this needs none.
- **Who needs the archive:** every real player in the party, on the RustWrath client. Playerbots need
  nothing. A stock client is not supported on these maps.
- **Falling out:** a player below a map's floor level is put back at the entrance, at no cost.

### Proof first

Before anything else in parts 2 and 3: one hand-written one-room-and-corridor building with one ramp, as map
830, taken all the way. It is throwaway. It passes when, in game:

1. the client loads it, with floor, walls, light and collision right;
2. two parties at once get separate copies;
3. an enemy walks round a corner to reach the player, and cannot see or cast through the wall;
4. enemies have sensible levels, health, weapon and spell damage for a low and a high character,
   and a full expedition runs from crystal to cache.

It also answers whether the running client needs a rebuild or only a restart to read the archive. If
3 fails and cannot be fixed with the map tools, parts 2 and 3 stop and come back to the owner.

## Part 2: sealed zones

- **What it is:** a cut-out of a real zone, about 500 to 1000 yards across, as its own map. The
  ground, buildings, trees and water are the zone's; its people and creatures are not there. Each
  cut-out takes one to four terrain tiles.
- **The first six**, picked for mood and a natural edge: Raven Hill (Duskwood), Tyr's Hand (Eastern
  Plaguelands), the Dead Scar (Ghostlands), Un'Goro's crater floor, the Skettis woods (Terokkar) and
  Drak'Mar lake (Dragonblight).
- **The border** has three layers:
  - ground beyond the cut-out does not exist;
  - a solid wall just inside the edge that nobody can walk, jump or fly through, and that blocks
    enemies too;
  - dark fog drawn along the wall, so it reads as the night and not as glass.

  Flying mounts are not allowed inside. Anyone found past the wall is put back inside.
- **The run** is the usual one, outdoors: packs and patrols spread over the ground, the meter, then the Nightlord
  at one of several marked places, shown by the guiding light. Three camps each hold a Dread creature worth
  more on the meter, so there is a reason to choose a route.
- **Always night:** the map's light is fixed to night.

## Part 3: generated dungeons

- **How one is made** (a tool run by an agent, not the server):
  1. `benilla-procgen` already makes room graphs: rooms, corridors, loops, an entrance and the boss
     room farthest away. It is extended with shapes other than rectangles, height differences and ramps.
  2. A new step turns the plan into one building: floors, walls, ceilings, doorways, pillars, stairs
     and lights, using the game's own textures, dressed with the game's own props (torches, coffins, crates, webs).
  3. The map tools make the server's collision and pathfinding from the finished building.
  4. The same tool writes the spawn data.
- **Automatic checks** reject a layout before it ships: every room reachable on the server's
  pathfinding, every spawn point on the floor, no gap in the walls, no corridor lower or narrower than
  the biggest creature used, boss room at least five rooms from the entrance, and 8 to 20 rooms.
- **Looks:** three to start: **Crypt** (tight, many side rooms), **Cavern** (irregular, wide, on
  several levels) and **Keep** (large halls, straight corridors, balconies).
- **How many:** 10 layouts of each look, 30 in all. A new batch can replace them at any later restart.
- **Different every time,** even on the same layout, decided when the run starts:
  - 2 or 3 possible entrances and 2 or 3 possible Nightlord rooms;
  - side branches closed off by rubble or a gate, with no enemies behind them, so the route changes
    without breaking pathfinding;
  - enemy theme, pack places and sizes, and one special room: a shrine, a treasure room or a Dread's lair.
- **Shrine:** the party picks one of two blessings for the rest of the run.
- **Treasure room:** a locked chest that opens when its guards die: gold and one catalyst.
- **Size:** 100 % of the meter should be reached after about two thirds of the dungeon.

## What a player sees

The crystal rolls the place with the curses and shows it before you confirm:

    Tier 4. Cost: 1 Nightfall Sigil
    The rift leads to: a Keep no map shows
    Ruled by: Demons
    Curses: Bloodmoon, Heavy Night
    Blessing: Gilded
    > Enter the night
    > Another tier

- Draw once everything exists: existing dungeons 40 %, generated 40 %, sealed zones 20 %. Until a kind
  exists, its share goes to the others.
- The same place is not drawn twice in a row.
- The offer is fixed until you use it or log out, so reopening the menu does not reroll it.
- Rewards, timer (20 minutes) and tiers are the same everywhere; time is tuned per kind if one
  proves slower.

## Order, and where it can stop

| Step | Result | Needs |
|---|---|---|
| 1. Every dungeon, scaled, with loot for your level | any dungeon at any level | scripts |
| 2. Usurped dungeons | shuffled enemies | scripts |
| 3. Raid halls | rare raid runs | scripts |
| 4. Proof map | a yes or no for our own maps | map tools build, server and client restart |
| 5. Generated: Crypt, 3 layouts | first real generated dungeon | restarts |
| 6. Generated: all three looks, 30 layouts | full variety | restarts |
| 7. Sealed zones: Raven Hill, then the other five | open zones | restarts |

Each step is playable by itself. Generated dungeons come before zones because the proof map is already most of one.
Steps 1-3 and step 4 do not depend on each other. Each of 1-3, 4, 5-6 and 7 gets its own plan.

## Safety

- Steps 1-3 are Lua, tested in the mock like the rest, and deployed only with no run open.
- Server files and rows for own maps are added by one script that can also remove them all.
- A refused teleport, a missing file or a failed version check refunds at once, as today.
- If a map id is taken out while a character stands in it, login puts them at their homebind. The builder
  proves this once on the proof map.

## Left to the builder

Theme creature lists, spawn density, room sizes and dressing, the exact cut-out borders, fog model,
tool language, the version channel, and every number above that playing proves wrong.

## Later

- A closing ring in sealed zones that pushes the party towards the Nightlord.
- Maps and minimaps for the new places.
- Weekly seeds: one layout and one set of curses for everybody.
