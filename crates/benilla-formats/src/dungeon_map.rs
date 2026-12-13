//! The floors of a map drawn in levels: `DungeonMap.dbc` (one floor's art level and world rect),
//! `DungeonMapChunk.dbc` (which WMO group stands on which floor) and the `WorldMapTransforms.dbc`
//! rows that name a floor for a whole region. 3.3.5 only; 1.12 ships none of them.

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use crate::dbc::{f32_at, i32_at, parse, u32_at};
use crate::Chain;

const DUNGEON_MAP: &str = "DBFilesClient\\DungeonMap.dbc";
const DUNGEON_MAP_CHUNK: &str = "DBFilesClient\\DungeonMapChunk.dbc";
const WORLD_MAP_TRANSFORMS: &str = "DBFilesClient\\WorldMapTransforms.dbc";

/// One `DungeonMap.dbc` row.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DungeonMapFloor {
    pub id: u32,
    /// The `Map.dbc` id.
    pub map_id: u32,
    /// The number in the art's name, `<Map><floor>_<tile>.blp`; from 1.
    pub floor_index: u32,
    /// The art's west and east edges, world Y, as `WorldMapArea`'s left and right.
    pub left: f32,
    pub right: f32,
    /// Its north and south edges, world X.
    pub top: f32,
    pub bottom: f32,
    /// The `WorldMapArea` row zooming out leads to; 0 for none.
    pub parent_world_map_id: u32,
}

/// One `DungeonMapChunk.dbc` row: a WMO group, at or above `min_z`, is on `floor`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DungeonMapChunk {
    pub map_id: u32,
    /// The group's own id (`MOGP`'s, which `WMOAreaTable.WMOGroupID` joins).
    pub wmo_group_id: u32,
    /// The [`DungeonMapFloor::id`].
    pub floor: u32,
    pub min_z: f32,
}

/// A `WorldMapTransforms.dbc` row that names a floor: where no chunk answers inside the region,
/// the map shows that floor.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DungeonMapRegion {
    pub map_id: u32,
    /// World `(x, y)`.
    pub min: (f32, f32),
    pub max: (f32, f32),
    pub floor: u32,
}

/// The three tables' rows, each in file order, which the lookups depend on.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct DungeonMapTables {
    pub floors: Vec<DungeonMapFloor>,
    pub chunks: Vec<DungeonMapChunk>,
    pub regions: Vec<DungeonMapRegion>,
}

fn schema(name: &str, columns: &[(&str, FieldType)]) -> Schema {
    let mut s = Schema::new(name);
    for &(column, ty) in columns {
        s.add_field(SchemaField::new(column, ty));
    }
    s
}

fn parse_floors(bytes: &[u8]) -> Result<Vec<DungeonMapFloor>> {
    use FieldType::{Float32, UInt32};
    let schema = schema(
        "DungeonMap",
        &[
            ("ID", UInt32),
            ("MapID", UInt32),
            ("FloorIndex", UInt32),
            ("MinX", Float32),
            ("MaxX", Float32),
            ("MinY", Float32),
            ("MaxY", Float32),
            ("ParentWorldMapID", UInt32),
        ],
    );
    let rs = parse(bytes, schema, "DungeonMap")?;
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            Some(DungeonMapFloor {
                id: u32_at(r, 0)?,
                map_id: u32_at(r, 1)?,
                floor_index: u32_at(r, 2)?,
                right: f32_at(r, 3)?,
                left: f32_at(r, 4)?,
                bottom: f32_at(r, 5)?,
                top: f32_at(r, 6)?,
                parent_world_map_id: u32_at(r, 7)?,
            })
        })
        .collect())
}

fn parse_chunks(bytes: &[u8]) -> Result<Vec<DungeonMapChunk>> {
    use FieldType::{Float32, UInt32};
    let schema = schema(
        "DungeonMapChunk",
        &[
            ("ID", UInt32),
            ("MapID", UInt32),
            ("WMOGroupID", UInt32),
            ("DungeonMapID", UInt32),
            ("MinZ", Float32),
        ],
    );
    let rs = parse(bytes, schema, "DungeonMapChunk")?;
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            Some(DungeonMapChunk {
                map_id: u32_at(r, 1)?,
                wmo_group_id: u32_at(r, 2)?,
                floor: u32_at(r, 3)?,
                min_z: f32_at(r, 4)?,
            })
        })
        .collect())
}

fn parse_regions(bytes: &[u8]) -> Result<Vec<DungeonMapRegion>> {
    use FieldType::{Float32, Int32, UInt32};
    let schema = schema(
        "WorldMapTransforms",
        &[
            ("ID", UInt32),
            ("MapID", UInt32),
            ("RegionMinX", Float32),
            ("RegionMinY", Float32),
            ("RegionMaxX", Float32),
            ("RegionMaxY", Float32),
            ("NewMapID", UInt32),
            ("RegionOffsetX", Float32),
            ("RegionOffsetY", Float32),
            ("NewDungeonMapID", Int32),
        ],
    );
    let rs = parse(bytes, schema, "WorldMapTransforms")?;
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            Some(DungeonMapRegion {
                map_id: u32_at(r, 1)?,
                min: (f32_at(r, 2)?, f32_at(r, 3)?),
                max: (f32_at(r, 4)?, f32_at(r, 5)?),
                // 0 is a row that only moves coordinates to another map.
                floor: u32::try_from(i32_at(r, 9)?).ok().filter(|&id| id > 0)?,
            })
        })
        .collect())
}

/// Read the floor tables off the patch chain; empty for an install without `DungeonMap.dbc`.
pub fn load_dungeon_map_tables(chain: &mut Chain) -> Result<DungeonMapTables> {
    if !chain.contains(DUNGEON_MAP) {
        return Ok(DungeonMapTables::default());
    }
    let mut read = |path: &str| {
        chain
            .read_file(path)
            .with_context(|| format!("reading {path}"))
    };
    Ok(DungeonMapTables {
        floors: parse_floors(&read(DUNGEON_MAP)?)?,
        chunks: parse_chunks(&read(DUNGEON_MAP_CHUNK)?)?,
        regions: parse_regions(&read(WORLD_MAP_TRANSFORMS)?)?,
    })
}
