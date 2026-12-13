# Dungeon floors and quests on the world map, and Menara's acolytes

Status: landed on main; nothing checked in game
Verification: CI 49165566318 (a7969d213): compiles; tests pass; the game-data tests skip there
Owner: Claude (map floors session), 2026-12-13
Branch: fix/map-floors-quest-poi
Issue: none (owner report, 2026-12-13)
Next: the checks under "Try in game"
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a

## The acolytes offered nothing

Shard of a Felhound (4962) and Shard of an Infernal (4963) are the paths through Fragments of the
Orb of Orahil (1799). AzerothCore offers them while 1799 is in the log (`PrevQuestID = -1799`);
mod-individual-progression's `zone_barrens.sql` made that `1799`, after it is turned in, which
needs the shard they lead to. Of 43 `PrevQuestID` differences from the base, only these two flip
the sign. `integrations/sql/rustwrath_orb_of_orahil_acolytes.sql` is applied to the local world
database and **takes effect at the next worldserver restart**. `.reload quest_template` is not safe
with playerbots online: `LoadQuests` deletes every `Quest`, and `TravelMgr` keeps pointers to them.

## The map listed no quest

`questPOI` and `miniWorldMap` were not registered, so `GetCVarBool("questPOI")` was off and
`WorldMapFrame_UpdateMap` never asked for quests. Both are in `WRATH_UI_CVARS` now.

## A dungeon showed the overworld

The floor natives answered constants, so the stock Lua asked for `Scholomance1..12`, which most old
dungeons do not ship (their art is `Scholomance1_1..12`), and the tiles of the last map stayed.

- `crates/benilla-formats/src/dungeon_map.rs` reads `DungeonMap`, `DungeonMapChunk` and the floor
  rows of `WorldMapTransforms`; `WorldMapArea` gives its default floor and parent.
- `crates/benilla-ui/src/script/dungeon_floors.rs` holds them in the VM and finds the floor by the
  player's WMO group and height, then region. Deviation: where a map has no sheet, the last floor
  stays, then the lowest, where the reference would paint nothing.
- While a map is selected directly, the selection's zone cell is the floor's row id.
- Dalaran has no sheet and opens on its floors.
- A dungeon floor shows only the quest areas of that floor.

Replayed over the install's tables: 168 floors on 67 maps, all with art and an area row; none of
the 1932 group rows names a missing floor.

## Not done

- The filled quest areas are still not painted, only the numbers and the list.
- Party members are placed on a floor by the player's own floor, not theirs.

## Try in game

After `/reload`: the Desolace map lists 1799 (the Barrens does not; its objective is in Desolace).
In a dungeon the map shows the floor you stand on, with the level dropdown and arrows, and
right-click leads to the zone outside. After a server restart: Acolyte Wytula and Acolyte Magaz
offer their quests while 1799 is in the log.
