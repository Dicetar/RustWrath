//! The floors of the maps drawn in levels, which the host pushes beside the world-map catalog, and
//! the floor the player stands on. The map's own verbs are `script/worldmap.rs`.
//!
//! Held as app data beside [`super::Model`], so a live patch moves no field of a running VM.

use std::collections::HashMap;
use std::sync::Arc;

use mlua::Lua;

use super::Model;

/// One `DungeonMap.dbc` row: a floor's art and the world rect it covers.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DungeonFloor {
    pub id: u32,
    pub map_id: u32,
    /// The number in the art's name, from 1.
    pub level: u32,
    /// `(left, right, top, bottom)`, as a zone's loc rect.
    pub rect: (f32, f32, f32, f32),
    /// The `WorldMapArea` row zooming out leads to; 0 for none.
    pub parent_wma: u32,
}

/// One `DungeonMapChunk.dbc` row: the WMO group, at or above `min_z`, is on `floor`.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DungeonChunk {
    pub map_id: u32,
    pub wmo_group: u32,
    pub floor: u32,
    pub min_z: f32,
}

/// A region with one floor of its own, where no chunk answers (`WorldMapTransforms.dbc`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DungeonRegion {
    pub map_id: u32,
    /// World `(x, y)`.
    pub min: (f32, f32),
    pub max: (f32, f32),
    pub floor: u32,
}

/// The `WorldMapArea.dbc` columns the floors read, for a map that has some.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DungeonArea {
    pub wma_id: u32,
    pub map_id: u32,
    /// A [`DungeonFloor::id`], -1 where the terrain sheet is the first level, 0 for none.
    pub default_floor: i32,
    pub parent_wma: u32,
    /// The map ships a sheet of its own besides its floors'. Most old dungeons do not.
    pub terrain: bool,
}

/// Every floor table, in file order where the lookups depend on it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct DungeonFloors {
    floors: Vec<DungeonFloor>,
    chunks: HashMap<u32, Vec<DungeonChunk>>,
    regions: Vec<DungeonRegion>,
    areas: HashMap<u32, DungeonArea>,
}

impl DungeonFloors {
    pub fn new(
        floors: Vec<DungeonFloor>,
        chunks: Vec<DungeonChunk>,
        regions: Vec<DungeonRegion>,
        areas: Vec<DungeonArea>,
    ) -> Self {
        let mut by_map: HashMap<u32, Vec<DungeonChunk>> = HashMap::new();
        for chunk in chunks {
            by_map.entry(chunk.map_id).or_default().push(chunk);
        }
        Self {
            floors,
            chunks: by_map,
            regions,
            areas: areas.into_iter().map(|a| (a.wma_id, a)).collect(),
        }
    }

    /// The floor of that row id; 0, the map's own sheet, is none.
    pub fn floor(&self, id: u32) -> Option<&DungeonFloor> {
        self.floors.iter().find(|f| f.id == id)
    }

    pub fn area(&self, wma: u32) -> Option<&DungeonArea> {
        self.areas.get(&wma)
    }

    fn of_map(&self, map: u32) -> impl Iterator<Item = &DungeonFloor> {
        self.floors.iter().filter(move |f| f.map_id == map)
    }

    fn at_level(&self, map: u32, level: u32) -> Option<&DungeonFloor> {
        self.of_map(map).find(|f| f.level == level)
    }

    /// The floor an area on a continent opens on instead of a zone sheet: Dalaran's streets.
    pub(super) fn city_floor(&self, wma: u32) -> Option<u32> {
        let default = u32::try_from(self.area(wma)?.default_floor).ok()?;
        self.floor(default).map(|f| f.id)
    }

    /// The floor `SetMapByID` opens an instance map on (`0x546C50`): the sheet where it is the
    /// first level, else level 1, else the sheet. 0 is the sheet.
    pub(super) fn instance_floor(&self, wma: u32) -> u32 {
        self.area(wma)
            .filter(|a| a.default_floor != -1)
            .and_then(|a| self.at_level(a.map_id, 1))
            .map_or(0, |f| f.id)
    }

    /// The floor `SetDungeonMapLevel(level)` moves to, 0 for the sheet; `None` for a level the map
    /// lacks.
    pub(super) fn select_level(&self, area: &DungeonArea, level: u32) -> Option<u32> {
        let floor = |level| self.at_level(area.map_id, level).map(|f| f.id);
        match (area.default_floor, level) {
            (_, 0) => None,
            (-1, 1) => Some(0),
            (-1, level) => floor(level - 1),
            (_, level) => floor(level),
        }
    }

    /// The `WorldMapArea` row `ZoomOut` leads to (`0x546A90`): the displayed floor's, or on the
    /// sheet the area's own, else level 1's.
    pub(super) fn parent(&self, wma: u32, floor: u32) -> Option<u32> {
        let parent = match self.floor(floor) {
            Some(f) => f.parent_wma,
            None => {
                let area = self.area(wma)?;
                match area.parent_wma {
                    0 => self.at_level(area.map_id, 1)?.parent_wma,
                    parent => parent,
                }
            }
        };
        (parent != 0).then_some(parent)
    }

    /// The levels the dropdown lists: the distinct floors, and the sheet where it is one.
    pub(super) fn level_count(&self, wma: u32) -> usize {
        let Some(area) = self.area(wma) else {
            return 0;
        };
        let mut levels: Vec<u32> = self.of_map(area.map_id).map(|f| f.level).collect();
        levels.sort_unstable();
        levels.dedup();
        levels.len() + usize::from(area.default_floor == -1)
    }

    /// `GetDungeonMapFromChunk` (`0x5439E0`): of the group's rows the last whose `min_z` the
    /// height reaches.
    fn chunk_floor(&self, map: u32, wmo_group: u32, z: f32) -> Option<u32> {
        if wmo_group == 0 {
            return None;
        }
        let hit = self
            .chunks
            .get(&map)?
            .iter()
            .rfind(|c| c.wmo_group == wmo_group && z >= c.min_z)?;
        self.floor(hit.floor).map(|f| f.id)
    }

    /// The floor named for the whole region around `(x, y)` (`TransformPosition`, `0x543920`).
    pub fn region_floor(&self, map: u32, x: f32, y: f32) -> Option<u32> {
        self.regions
            .iter()
            .find(|r| {
                r.map_id == map
                    && (r.min.0..=r.max.0).contains(&x)
                    && (r.min.1..=r.max.1).contains(&y)
            })
            .and_then(|r| self.floor(r.floor))
            .map(|f| f.id)
    }

    /// The floor a body at `pos` (WoW space) stands on, as `SetMapToCurrentZone` (`0x547170`)
    /// resolves it: its WMO group's, else on an instance map (`instance`, its `WorldMapArea` row)
    /// the region's. `None` shows the map's own sheet.
    ///
    /// Deviation: where that sheet does not exist the reference paints nothing; here the last
    /// floor stays, then the lowest, so a step off the mapped groups keeps the dungeon's map.
    pub fn floor_at(
        &self,
        map: u32,
        wmo_group: Option<u32>,
        pos: [f32; 3],
        instance: Option<u32>,
        last: Option<u32>,
    ) -> Option<u32> {
        let chunk = wmo_group.and_then(|group| self.chunk_floor(map, group, pos[2]));
        if chunk.is_some() {
            return chunk;
        }
        let area = self.area(instance?)?;
        self.region_floor(map, pos[0], pos[1]).or_else(|| {
            if area.terrain {
                return None;
            }
            last.filter(|&id| self.floor(id).is_some_and(|f| f.map_id == map))
                .or_else(|| self.of_map(map).min_by_key(|f| f.level).map(|f| f.id))
        })
    }
}

/// The floors and the player's, as the map verbs read them.
#[derive(Clone, Default)]
pub(super) struct FloorState {
    pub floors: Arc<DungeonFloors>,
    /// The floor the player is on; `None` on ground with none.
    pub player: Option<u32>,
}

/// The state as pushed; empty before the host pushes any.
pub(super) fn state(lua: &Lua) -> FloorState {
    lua.app_data_ref::<FloorState>()
        .map(|held| held.clone())
        .unwrap_or_default()
}

/// The floor the map shows, `None` on a sheet. While an instance map is displayed the selection's
/// zone cell holds the floor's row id (see `WorldMapState::selection`).
pub(super) fn displayed(model: &Model, floors: &DungeonFloors) -> Option<DungeonFloor> {
    model.worldmap.direct_area?;
    floors.floor(model.worldmap.selection.1).copied()
}

impl super::UiScript {
    /// Push the floor tables, before any interface file runs, beside the world-map catalog.
    pub fn set_dungeon_floors(&mut self, floors: Arc<DungeonFloors>) {
        let player = state(self.lua()).player;
        self.lua().set_app_data(FloorState { floors, player });
    }

    /// The pushed floor tables, for the host's projection.
    pub fn dungeon_floors(&self) -> Arc<DungeonFloors> {
        state(self.lua()).floors
    }

    /// The floor the player is on, where `SetMapToCurrentZone` lands.
    pub fn set_player_dungeon_floor(&mut self, floor: Option<u32>) {
        let held = state(self.lua());
        if held.player != floor {
            self.lua().set_app_data(FloorState {
                player: floor,
                ..held
            });
        }
    }

    pub fn player_dungeon_floor(&self) -> Option<u32> {
        state(self.lua()).player
    }
}
