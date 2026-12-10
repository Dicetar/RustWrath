//! `LFGDungeons.dbc`, the rows the looking-for-group lists are built from (`0x4e7c70`): a name, a
//! level range, a type (1 dungeon, 2 raid, 4 zone, 5 battleground; 3 is the quest list) and a side.
//! The ids are even and sparse; the client indexes the store by id.

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use std::collections::HashMap;

use crate::dbc::{i32_at, loc_str, loc_str_index, parse, str_at, u32_at};
use crate::Chain;

const LFG_DUNGEONS: &str = "DBFilesClient\\LFGDungeons.dbc";
const LFG_DUNGEON_GROUP: &str = "DBFilesClient\\LFGDungeonGroup.dbc";
const LFG_DUNGEON_EXPANSION: &str = "DBFilesClient\\LFGDungeonExpansion.dbc";
const MAP_DIFFICULTY: &str = "DBFilesClient\\MapDifficulty.dbc";

/// One row.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LfgDungeon {
    pub id: u32,
    /// The name, in the locale's column.
    pub name: String,
    /// `TextureFilename`, empty in a pre-Wrath schema without the column.
    pub texture: String,
    /// `+0x28` and `+0x2c`: the player levels the row is offered to.
    pub min_level: u32,
    pub max_level: u32,
    /// `+0x30`: the list the row joins.
    pub kind: u32,
    /// `+0x34`: 0 Horde, 1 Alliance, negative either.
    pub side: i32,
    /// The Wrath-only columns `LfgDungeonsRec` holds (`+0x10`..`+0x40`); zero and empty in a
    /// pre-Wrath schema.
    pub target_level: u32,
    pub target_level_min: u32,
    pub target_level_max: u32,
    pub map_id: u32,
    pub difficulty: u32,
    /// `m_flags`: `0x2` lists the row in the Dungeon Finder, `0x4` marks a seasonal (holiday)
    /// dungeon that is offered as a random choice.
    pub flags: u32,
    pub expansion_level: u32,
    pub order_index: i32,
    pub group_id: u32,
    pub description: String,
    /// `MapDifficulty.dbc`'s `MaxPlayers` for the row's map and difficulty, `None` without a row.
    pub max_players: Option<u32>,
}

/// One `LFGDungeonGroup.dbc` row (`LfgDungeonGroupRec`, 21 columns): a header of the Dungeon
/// Finder's list.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LfgDungeonGroup {
    pub id: u32,
    pub name: String,
    pub order_index: i32,
    pub parent_group_id: u32,
    pub kind: u32,
}

/// One `LFGDungeonExpansion.dbc` row (`LfgDungeonExpansionRec`, 8 columns): a dungeon's level
/// band for an account expansion.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct LfgDungeonExpansion {
    pub lfg_id: u32,
    pub expansion_level: u32,
    pub hard_level_min: u32,
    pub hard_level_max: u32,
    pub target_level_min: u32,
    pub target_level_max: u32,
}

fn schema(wrath_335: bool) -> Schema {
    let mut s = Schema::new("LFGDungeons");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    let locales = if wrath_335 { 16 } else { 8 };
    for i in 0..locales {
        s.add_field(SchemaField::new(format!("Name{i}"), FieldType::String));
    }
    s.add_field(SchemaField::new("NameFlags", FieldType::UInt32));
    s.add_field(SchemaField::new("MinLevel", FieldType::UInt32));
    s.add_field(SchemaField::new("MaxLevel", FieldType::UInt32));
    if wrath_335 {
        for name in [
            "TargetLevel",
            "TargetLevelMin",
            "TargetLevelMax",
            "MapID",
            "Difficulty",
            "Flags",
            "Type",
            "Faction",
        ] {
            s.add_field(SchemaField::new(name, FieldType::UInt32));
        }
        s.add_field(SchemaField::new("TextureFilename", FieldType::String));
        for name in ["ExpansionLevel", "OrderIndex", "GroupID"] {
            s.add_field(SchemaField::new(name, FieldType::UInt32));
        }
        for i in 0..16 {
            s.add_field(SchemaField::new(
                format!("Description{i}"),
                FieldType::String,
            ));
        }
        s.add_field(SchemaField::new("DescriptionFlags", FieldType::UInt32));
    } else {
        for name in ["Type", "Faction"] {
            s.add_field(SchemaField::new(name, FieldType::UInt32));
        }
    }
    s
}

/// The rows in file order.
pub fn load_lfg_dungeons(chain: &mut Chain) -> Result<Vec<LfgDungeon>> {
    let bytes = chain
        .read_file(LFG_DUNGEONS)
        .with_context(|| format!("reading {LFG_DUNGEONS}"))?;
    let wrath_335 = crate::dbc::field_count(&bytes) == Some(49);
    let rs = parse(&bytes, schema(wrath_335), "LFGDungeons")?;
    let locale = chain.locale();
    let (min_col, max_col, kind_col, side_col) = if wrath_335 {
        (18, 19, 26, 27)
    } else {
        (10, 11, 12, 13)
    };
    let texture_col = wrath_335.then_some(28);
    // `MaxPlayers` by (map, difficulty), the first row winning as the client's lookup does.
    let max_players = if wrath_335 {
        chain
            .read_file(MAP_DIFFICULTY)
            .ok()
            .and_then(|bytes| max_players(&bytes).ok())
            .unwrap_or_default()
    } else {
        HashMap::new()
    };
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            let wrath = |col: usize| {
                if wrath_335 {
                    u32_at(r, col).unwrap_or(0)
                } else {
                    0
                }
            };
            let map_id = wrath(23);
            let difficulty = wrath(24);
            Some(LfgDungeon {
                id: u32_at(r, 0)?,
                name: loc_str(&rs, r, 1, locale).unwrap_or_default(),
                texture: texture_col
                    .and_then(|col| str_at(&rs, r, col))
                    .unwrap_or_default(),
                min_level: u32_at(r, min_col)?,
                max_level: u32_at(r, max_col)?,
                kind: u32_at(r, kind_col)?,
                side: i32_at(r, side_col)?,
                target_level: wrath(20),
                target_level_min: wrath(21),
                target_level_max: wrath(22),
                map_id,
                difficulty,
                flags: wrath(25),
                expansion_level: wrath(29),
                order_index: wrath(30) as i32,
                group_id: wrath(31),
                description: if wrath_335 {
                    loc_str_index(&rs, r, 32, locale.index()).unwrap_or_default()
                } else {
                    String::new()
                },
                max_players: wrath_335
                    .then(|| max_players.get(&(map_id, difficulty)).copied())
                    .flatten(),
            })
        })
        .collect())
}

/// `MapDifficultyRec` (23 dwords): `MaxPlayers` at column 21 by `(MapID, Difficulty)`.
fn max_players(bytes: &[u8]) -> Result<HashMap<(u32, u32), u32>> {
    let rs = parse(bytes, uint_schema("MapDifficulty", 23), "MapDifficulty")?;
    let mut out = HashMap::new();
    for r in rs.records() {
        if let (Some(map), Some(difficulty), Some(players)) =
            (u32_at(r, 1), u32_at(r, 2), u32_at(r, 21))
        {
            out.entry((map, difficulty)).or_insert(players);
        }
    }
    Ok(out)
}

fn uint_schema(name: &str, columns: usize) -> Schema {
    let mut s = Schema::new(name);
    for i in 0..columns {
        s.add_field(SchemaField::new(format!("Column{i}"), FieldType::UInt32));
    }
    s
}

/// `LFGDungeonGroup.dbc` in file order; empty when the file is absent (a pre-Wrath install).
pub fn load_lfg_dungeon_groups(chain: &mut Chain) -> Result<Vec<LfgDungeonGroup>> {
    let Ok(bytes) = chain.read_file(LFG_DUNGEON_GROUP) else {
        return Ok(Vec::new());
    };
    let rs = parse(
        &bytes,
        uint_schema("LFGDungeonGroup", 21),
        "LFGDungeonGroup",
    )?;
    let locale = chain.locale();
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            Some(LfgDungeonGroup {
                id: u32_at(r, 0)?,
                name: loc_str_index(&rs, r, 1, locale.index()).unwrap_or_default(),
                order_index: i32_at(r, 18).unwrap_or(0),
                parent_group_id: u32_at(r, 19).unwrap_or(0),
                kind: u32_at(r, 20).unwrap_or(0),
            })
        })
        .collect())
}

/// `LFGDungeonExpansion.dbc` in file order; empty when the file is absent.
pub fn load_lfg_dungeon_expansions(chain: &mut Chain) -> Result<Vec<LfgDungeonExpansion>> {
    let Ok(bytes) = chain.read_file(LFG_DUNGEON_EXPANSION) else {
        return Ok(Vec::new());
    };
    let rs = parse(
        &bytes,
        uint_schema("LFGDungeonExpansion", 8),
        "LFGDungeonExpansion",
    )?;
    Ok(rs
        .records()
        .iter()
        .filter_map(|r| {
            Some(LfgDungeonExpansion {
                lfg_id: u32_at(r, 1)?,
                expansion_level: u32_at(r, 2)?,
                hard_level_min: u32_at(r, 4)?,
                hard_level_max: u32_at(r, 5)?,
                target_level_min: u32_at(r, 6)?,
                target_level_max: u32_at(r, 7)?,
            })
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shipped_table_is_sixty_seven_rows_in_type_runs() {
        let data = crate::wow_data_or_skip!();
        let mut chain = crate::open_chain(&data).expect("open chain");
        let rows = load_lfg_dungeons(&mut chain).expect("LFGDungeons.dbc");
        assert_eq!(rows.len(), 67);
        assert_eq!((rows[0].id, rows[0].name.as_str()), (1, "Wailing Caverns"));
        assert_eq!(
            (rows[0].min_level, rows[0].max_level, rows[0].kind),
            (15, 28, 1)
        );
        // Ragefire Chasm is Horde (0), Stormwind Stockades Alliance (1), Deadmines either.
        let side = |name: &str| rows.iter().find(|r| r.name == name).map(|r| r.side);
        assert_eq!(side("Ragefire Chasm"), Some(0));
        assert_eq!(side("Stormwind Stockades"), Some(1));
        assert_eq!(side("Deadmines"), Some(-1));
        // The reference groups by type on the assumption each type is one run (`0x4e7d19`).
        let mut seen = vec![];
        for r in &rows {
            if seen.last() != Some(&r.kind) {
                assert!(!seen.contains(&r.kind), "type {} twice", r.kind);
                seen.push(r.kind);
            }
        }
    }
}
