//! `Map.dbc`: a server `mapId` to its MPQ directory (`0` "Azeroth", `1` "Kalimdor", `36`
//! "DeadminesInstance") for `MapTiles::load`, plus the columns the client reads per map. Records
//! are 42 four-byte fields; `MapName` and the two descriptions are localized blocks of nine.

use std::collections::HashMap;

use crate::{Chain, Locale};
use anyhow::{Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use crate::dbc::{
    f32_at, loc_str, loc_str_index, parse, parse_with_trailing_fields, str_at, u32_at,
};

const MAP: &str = "DBFilesClient\\Map.dbc";
const MAP_DIFFICULTY: &str = "DBFilesClient\\MapDifficulty.dbc";
const BATTLEMASTER_LIST: &str = "DBFilesClient\\BattlemasterList.dbc";
const PVP_DIFFICULTY: &str = "DBFilesClient\\PvPDifficulty.dbc";

/// Field index of `LoadingScreenID`, a `LoadingScreens.dbc` id; 0 on the dev and test maps.
const LOADING_SCREEN_FIELD: usize = 38;

/// `Map.dbc`'s per-map data, keyed by map id.
pub struct MapCatalog {
    dirs: HashMap<u32, String>,
    /// `MapName_Lang[locale]` (field 4, `+0x10`, read by `0x4a65a0`). The continent dropdown shows
    /// this ("Eastern Kingdoms"), not the art folder ("Azeroth") (`GetMapContinents` `0x4a7ce0`).
    names: HashMap<u32, String>,
    /// Localized transfer refusal text for a 12340 map and difficulty pair.
    difficulty_messages: HashMap<(u32, u32), String>,
    /// `LoadingScreenID`, for maps with a non-zero one.
    loading_screens: HashMap<u32, u32>,
    /// `InstanceType` (field 2, `+0x8`, read at `0x48a772`, `0x495cb9`, `0x495d33`): 0 none,
    /// 1 party, 2 raid, 3 battleground, as `IsInInstance` spells them (`0x83de58`, guarded `< 4`).
    instance_types: HashMap<u32, u32>,
    /// The battleground columns of every row, since the client resolves map 0's too.
    battleground: HashMap<u32, MapBattlegroundColumns>,
    /// Field 19 (`+0x4c`), the `AreaTable` id of a map built as one WMO, of every row; 0 on the
    /// ordinary maps (`0x6703d1`).
    area_table_ids: HashMap<u32, u32>,
    /// `BattlemasterList.dbc` rows by id: a Wrath battlefield list's `bgTypeId`.
    battlemasters: HashMap<u32, BattlemasterListRow>,
    /// `PvPDifficulty.dbc` rows by map id, in file order: the level brackets
    /// `GetBracketForLevel` walks.
    pvp_difficulty: HashMap<u32, Vec<PvpDifficultyRow>>,
}

/// One `PvPDifficulty.dbc` row: the bracket id its map applies to a level range.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct PvpDifficultyRow {
    /// `Bracket`, the `GetBracketForLevel` output.
    pub bracket: u32,
    pub min_level: u32,
    pub max_level: u32,
    pub difficulty: u32,
}

/// One `BattlemasterList.dbc` row: the Wrath battlefield list's `bgTypeId` resolves here for
/// the name, map ids, level gate and holiday state the battlefield window reads
/// (`GetBattlefieldInfo`, `0x54...`).
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct BattlemasterListRow {
    pub id: u32,
    /// The eight `MapID` columns; zeroes are unused slots.
    pub map_ids: [u32; 8],
    /// `InstanceType`: 3 battleground, 4 arena.
    pub instance_type: u32,
    pub groups_allowed: bool,
    /// The localized name, `GetBattlefieldInfo`'s first value.
    pub name: String,
    pub max_group_size: u32,
    pub holiday_world_state: u32,
    pub min_level: u32,
    pub max_level: u32,
}

/// The `Map.dbc` columns the battleground verbs read by row offset (`GetBattlefieldInfo`
/// `0x4ab0b0`, the list handler `0x4aa6c0`); `+0x4·k` is field `k`.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct MapBattlegroundColumns {
    /// Field 13 (`+0x34`), the bracket base and `GetBattlefieldInfo`'s third value.
    pub min_level: u32,
    /// Field 14 (`+0x38`), `GetBattlefieldInfo`'s fourth value.
    pub max_level: u32,
    /// Field 15 (`+0x3c`): a group join needs both the party and the raid count `<=` this, else
    /// message 442 and nothing sent (`0x4a9f60`).
    pub max_players: u32,
    /// Field 16 (`+0x40`, signed), `GetBattlefieldInfo`'s fifth value; `-1` on every battleground.
    pub field_16: i32,
    /// Fields 17 and 18 (`+0x44`/`+0x48`, f32), `GetBattlefieldInfo`'s sixth and seventh values.
    pub field_17: f32,
    pub field_18: f32,
    /// Fields 20 and 29 (`+0x50`, `+0x74`), the localized descriptions by faction-group index:
    /// `0` for a `FactionTemplate` mask with bit `0x4`, `1` for bit `0x2` (`0x5efe00`).
    pub descriptions: [String; 2],
    /// Field 39 (`+0x9c`), the level-bracket span; `0` means one bracket and zeroed bounds.
    pub bracket_span: u32,
    /// Field 40 (`+0xa0`), non-zero for a group queue (`CanJoinBattlefieldAsGroup` `0x4ac380`).
    pub group_queue: u32,
    /// Field 41 (`+0xa4`, f32), `MinimapIconScale`: what `GetBattlefieldMapIconScale()` answers
    /// for the active queue slot's map (`0x4ac3d0`).
    pub minimap_icon_scale: f32,
}

impl MapBattlegroundColumns {
    /// A wire bracket's `(min, max)` levels (`0x4aa6c0`/`0x4aa850`): with a span,
    /// `min = bracket · span + min_level` and `max = min(span + min − 1, 60)`, else both zero.
    pub fn bracket_levels(&self, bracket: u8) -> (u32, u32) {
        if self.bracket_span == 0 {
            return (0, 0);
        }
        let min = u32::from(bracket) * self.bracket_span + self.min_level;
        (min, (self.bracket_span + min).saturating_sub(1).min(60))
    }
}

impl MapCatalog {
    /// A catalog of `(id, directory, AreaTableID)` rows, for tests that run without an install.
    pub fn from_rows<'a>(rows: impl IntoIterator<Item = (u32, &'a str, u32)>) -> Self {
        let mut c = Self {
            dirs: HashMap::new(),
            names: HashMap::new(),
            difficulty_messages: HashMap::new(),
            loading_screens: HashMap::new(),
            instance_types: HashMap::new(),
            battleground: HashMap::new(),
            area_table_ids: HashMap::new(),
            battlemasters: HashMap::new(),
            pvp_difficulty: HashMap::new(),
        };
        for (id, dir, area) in rows {
            c.dirs.insert(id, dir.to_string());
            c.area_table_ids.insert(id, area);
        }
        c
    }

    /// This catalog with `MapName_Lang` names for `(id, name)` pairs, for tests and fixtures.
    pub fn with_names<'a>(mut self, names: impl IntoIterator<Item = (u32, &'a str)>) -> Self {
        for (id, name) in names {
            self.names.insert(id, name.to_string());
        }
        self
    }

    /// This catalog with `BattlemasterList.dbc` rows, for tests and fixtures.
    pub fn with_battlemasters(
        mut self,
        rows: impl IntoIterator<Item = BattlemasterListRow>,
    ) -> Self {
        for row in rows {
            self.battlemasters.insert(row.id, row);
        }
        self
    }

    /// This catalog with `PvPDifficulty.dbc` rows for one map, for tests and fixtures.
    pub fn with_pvp_difficulty(
        mut self,
        map_id: u32,
        rows: impl IntoIterator<Item = PvpDifficultyRow>,
    ) -> Self {
        self.pvp_difficulty
            .insert(map_id, rows.into_iter().collect());
        self
    }

    /// The MPQ directory name (`Directory`) for `map_id`, as `MapTiles::load(chain, dir)` takes it.
    pub fn directory(&self, map_id: u32) -> Option<&str> {
        self.dirs.get(&map_id).map(String::as_str)
    }

    /// The display name (`MapName_Lang`) for `map_id`, "Eastern Kingdoms".
    pub fn name(&self, map_id: u32) -> Option<&str> {
        self.names.get(&map_id).map(String::as_str)
    }

    /// MapDifficultyRec's localized message for a Wrath transfer refusal.
    pub fn difficulty_message(&self, map_id: u32, difficulty: u32) -> Option<&str> {
        self.difficulty_messages
            .get(&(map_id, difficulty))
            .map(String::as_str)
            .filter(|text| !text.is_empty())
    }

    /// `LoadingScreenID` for `map_id`, to resolve against [`crate::LoadingScreenCatalog`].
    pub fn loading_screen_id(&self, map_id: u32) -> Option<u32> {
        self.loading_screens.get(&map_id).copied()
    }

    /// `InstanceType` for `map_id`. The client treats a missing row as type 0 wherever it asks.
    pub fn instance_type(&self, map_id: u32) -> Option<u32> {
        self.instance_types.get(&map_id).copied()
    }

    /// Whether `map_id` is a party dungeon, the reference's lockout test rather than "is an
    /// instance": `cmp [rec+8],1` gates `SMSG_UPDATE_LAST_INSTANCE` and `CanShowResetInstances`.
    pub fn is_party_dungeon(&self, map_id: u32) -> bool {
        self.instance_type(map_id) == Some(1)
    }

    /// The battleground columns for `map_id`; the client reads map 0's when nothing was listed.
    pub fn battleground(&self, map_id: u32) -> Option<&MapBattlegroundColumns> {
        self.battleground.get(&map_id)
    }

    /// The `BattlemasterList.dbc` row for a Wrath battlefield list's `bgTypeId`.
    pub fn battlemaster(&self, id: u32) -> Option<&BattlemasterListRow> {
        self.battlemasters.get(&id)
    }

    /// The first non-zero `Map.dbc` id a battlemaster lists; `None` for an unknown id or a row
    /// with no map.
    pub fn battlemaster_map(&self, id: u32) -> Option<u32> {
        self.battlemaster(id)?
            .map_ids
            .iter()
            .copied()
            .find(|&map| map != 0)
    }

    /// The `PvPDifficulty` level rows for `map_id`, in file order; `None` for a map with no rows.
    pub fn pvp_difficulty(&self, map_id: u32) -> Option<&[PvpDifficultyRow]> {
        self.pvp_difficulty.get(&map_id).map(Vec::as_slice)
    }

    /// Every `Map.dbc` row with `InstanceType == 3` (battleground) that carries a display name
    /// and battleground metadata, ordered by `map_id`.
    pub fn battleground_maps(&self) -> Vec<(u32, &str, &MapBattlegroundColumns)> {
        let mut rows: Vec<_> = self
            .instance_types
            .iter()
            .filter_map(|(&map_id, &ty)| {
                if ty != 3 {
                    return None;
                }
                let name = self.names.get(&map_id)?.as_str();
                if name.is_empty() {
                    return None;
                }
                let cols = self.battleground.get(&map_id)?;
                Some((map_id, name, cols))
            })
            .collect();
        rows.sort_unstable_by_key(|&(id, _, _)| id);
        rows
    }

    /// Field 19 (`+0x4c`) for `map_id`: the area the whole map answers when its WDT holds one
    /// global WMO (`0x6703a0` reads it at `0x6703d1`, and a 0 fails the query). `None` only for an
    /// id with no row; the ordinary maps carry 0.
    pub fn area_table_id(&self, map_id: u32) -> Option<u32> {
        self.area_table_ids.get(&map_id).copied()
    }

    pub fn len(&self) -> usize {
        self.dirs.len()
    }

    pub fn is_empty(&self) -> bool {
        self.dirs.is_empty()
    }
}

const MAP_NAME_FIELD: usize = 4;

const INSTANCE_TYPE_FIELD: usize = 2;

const MIN_LEVEL_FIELD: usize = 13;
const MAX_LEVEL_FIELD: usize = 14;
const MAX_PLAYERS_FIELD: usize = 15;
const FIELD_16: usize = 16;
const FIELD_17: usize = 17;
const FIELD_18: usize = 18;
const AREA_TABLE_FIELD: usize = 19;
const DESCRIPTION_0_FIELD: usize = 20;
const DESCRIPTION_1_FIELD: usize = 29;
const BRACKET_SPAN_FIELD: usize = 39;
const GROUP_QUEUE_FIELD: usize = 40;
const MINIMAP_ICON_SCALE_FIELD: usize = 41;

const WRATH_FIELD_COUNT: usize = 66;
const WRATH_MAP_NAME_FIELD: usize = 5;
const WRATH_AREA_TABLE_FIELD: usize = 22;
const WRATH_DESCRIPTION_0_FIELD: usize = 23;
const WRATH_DESCRIPTION_1_FIELD: usize = 40;
const WRATH_LOADING_SCREEN_FIELD: usize = 57;
const WRATH_MINIMAP_ICON_SCALE_FIELD: usize = 58;
const WRATH_MAX_PLAYERS_FIELD: usize = 65;

/// The unread fields are `u32` placeholders: only the 42 × 4 = 168-byte record has to add up.
fn map_schema() -> Schema {
    let mut s = Schema::new("Map");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    s.add_field(SchemaField::new("Directory", FieldType::String));
    for i in 2..42 {
        match i {
            INSTANCE_TYPE_FIELD => s.add_field(SchemaField::new("InstanceType", FieldType::UInt32)),
            MAP_NAME_FIELD => s.add_field(SchemaField::new("MapName", FieldType::String)),
            DESCRIPTION_0_FIELD => {
                s.add_field(SchemaField::new("MapDescription0", FieldType::String))
            }
            DESCRIPTION_1_FIELD => {
                s.add_field(SchemaField::new("MapDescription1", FieldType::String))
            }
            FIELD_17 | FIELD_18 | MINIMAP_ICON_SCALE_FIELD => {
                s.add_field(SchemaField::new(format!("_f{i}"), FieldType::Float32))
            }
            LOADING_SCREEN_FIELD => {
                s.add_field(SchemaField::new("LoadingScreenID", FieldType::UInt32))
            }
            AREA_TABLE_FIELD => s.add_field(SchemaField::new("AreaTableID", FieldType::UInt32)),
            _ => s.add_field(SchemaField::new(format!("_pad{i}"), FieldType::UInt32)),
        }
    }
    s
}

/// 3.3.5a (build 12340) 66-column `Map.dbc` (`DBCStructure.h::MapEntry`).
fn wrath_map_schema() -> Schema {
    let mut s = Schema::new("Map");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    s.add_field(SchemaField::new("Directory", FieldType::String));
    for i in 2..WRATH_FIELD_COUNT {
        match i {
            INSTANCE_TYPE_FIELD => s.add_field(SchemaField::new("InstanceType", FieldType::UInt32)),
            WRATH_MAP_NAME_FIELD => s.add_field(SchemaField::new("MapName", FieldType::String)),
            WRATH_AREA_TABLE_FIELD => {
                s.add_field(SchemaField::new("AreaTableID", FieldType::UInt32))
            }
            WRATH_DESCRIPTION_0_FIELD => {
                s.add_field(SchemaField::new("MapDescription0", FieldType::String))
            }
            WRATH_DESCRIPTION_1_FIELD => {
                s.add_field(SchemaField::new("MapDescription1", FieldType::String))
            }
            WRATH_LOADING_SCREEN_FIELD => {
                s.add_field(SchemaField::new("LoadingScreenID", FieldType::UInt32))
            }
            WRATH_MINIMAP_ICON_SCALE_FIELD | 60 | 61 => {
                s.add_field(SchemaField::new(format!("_f{i}"), FieldType::Float32))
            }
            _ => s.add_field(SchemaField::new(format!("_pad{i}"), FieldType::UInt32)),
        }
    }
    s
}

/// MapDifficultyRec::Read (0x008B44A0) uses 23 dwords, with 16 localized offsets at column 3.
fn difficulty_messages(bytes: &[u8], locale: usize) -> Result<HashMap<(u32, u32), String>> {
    let mut schema = Schema::new("MapDifficulty");
    for column in 0..23 {
        schema.add_field(SchemaField::new(
            format!("Column{column}"),
            FieldType::UInt32,
        ));
    }
    let records = parse(bytes, schema, "MapDifficulty.dbc")?;
    let mut messages = HashMap::new();
    for row in records.records() {
        if let (Some(map), Some(difficulty)) = (u32_at(row, 1), u32_at(row, 2)) {
            // The client uses the first matching record, even when its message is empty.
            messages
                .entry((map, difficulty))
                .or_insert_with(|| loc_str_index(&records, row, 3, locale).unwrap_or_default());
        }
    }
    Ok(messages)
}

fn battlemaster_schema() -> Schema {
    let mut s = Schema::new("BattlemasterList");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    for i in 0..8 {
        s.add_field(SchemaField::new(format!("MapID{i}"), FieldType::UInt32));
    }
    s.add_field(SchemaField::new("InstanceType", FieldType::UInt32));
    s.add_field(SchemaField::new("GroupsAllowed", FieldType::UInt32));
    for i in 0..16 {
        s.add_field(SchemaField::new(format!("Name{i}"), FieldType::String));
    }
    s.add_field(SchemaField::new("NameFlags", FieldType::UInt32));
    s.add_field(SchemaField::new("MaxGroupSize", FieldType::UInt32));
    s.add_field(SchemaField::new("HolidayWorldState", FieldType::UInt32));
    s.add_field(SchemaField::new("MinLevel", FieldType::UInt32));
    s.add_field(SchemaField::new("MaxLevel", FieldType::UInt32));
    s
}

fn battlemaster_rows(bytes: &[u8], locale: Locale) -> Result<HashMap<u32, BattlemasterListRow>> {
    let rs = parse(bytes, battlemaster_schema(), "BattlemasterList")?;
    let mut rows = HashMap::with_capacity(rs.records().len());
    for r in rs.records() {
        let Some(id) = u32_at(r, 0) else { continue };
        let mut map_ids = [0u32; 8];
        for (i, slot) in map_ids.iter_mut().enumerate() {
            *slot = u32_at(r, 1 + i).unwrap_or(0);
        }
        rows.insert(
            id,
            BattlemasterListRow {
                id,
                map_ids,
                instance_type: u32_at(r, 9).unwrap_or(0),
                groups_allowed: u32_at(r, 10).is_some_and(|v| v != 0),
                name: loc_str_index(&rs, r, 11, locale.wrath_index()).unwrap_or_default(),
                max_group_size: u32_at(r, 28).unwrap_or(0),
                holiday_world_state: u32_at(r, 29).unwrap_or(0),
                min_level: u32_at(r, 30).unwrap_or(0),
                max_level: u32_at(r, 31).unwrap_or(0),
            },
        );
    }
    Ok(rows)
}

fn pvp_difficulty_rows(bytes: &[u8]) -> Result<HashMap<u32, Vec<PvpDifficultyRow>>> {
    let mut schema = Schema::new("PvPDifficulty");
    for name in [
        "ID",
        "MapID",
        "Bracket",
        "MinLevel",
        "MaxLevel",
        "Difficulty",
    ] {
        schema.add_field(SchemaField::new(name, FieldType::UInt32));
    }
    let rs = parse(bytes, schema, "PvPDifficulty")?;
    let mut rows: HashMap<u32, Vec<PvpDifficultyRow>> = HashMap::new();
    for r in rs.records() {
        let Some(map_id) = u32_at(r, 1) else { continue };
        rows.entry(map_id).or_default().push(PvpDifficultyRow {
            bracket: u32_at(r, 2).unwrap_or(0),
            min_level: u32_at(r, 3).unwrap_or(0),
            max_level: u32_at(r, 4).unwrap_or(0),
            difficulty: u32_at(r, 5).unwrap_or(0),
        });
    }
    Ok(rows)
}

/// Read Map.dbc off the patch chain into a [`MapCatalog`].
pub fn load_map_catalog(chain: &mut Chain) -> Result<MapCatalog> {
    let bytes = chain
        .read_file(MAP)
        .with_context(|| format!("reading {MAP}"))?;
    let is_wrath = crate::dbc::field_count(&bytes) == Some(WRATH_FIELD_COUNT);
    let rs = parse_with_trailing_fields(
        &bytes,
        if is_wrath {
            wrath_map_schema()
        } else {
            map_schema()
        },
        "Map",
    )?;
    let locale = chain.locale();
    let mut dirs = HashMap::with_capacity(rs.records().len());
    let mut names = HashMap::with_capacity(rs.records().len());
    let mut loading_screens = HashMap::new();
    let mut instance_types = HashMap::with_capacity(rs.records().len());
    let mut battleground = HashMap::with_capacity(rs.records().len());
    let mut area_table_ids = HashMap::with_capacity(rs.records().len());
    for r in rs.records() {
        let Some(id) = u32_at(r, 0) else { continue };
        let desc_0_field = if is_wrath {
            WRATH_DESCRIPTION_0_FIELD
        } else {
            DESCRIPTION_0_FIELD
        };
        let desc_1_field = if is_wrath {
            WRATH_DESCRIPTION_1_FIELD
        } else {
            DESCRIPTION_1_FIELD
        };
        let scale_field = if is_wrath {
            WRATH_MINIMAP_ICON_SCALE_FIELD
        } else {
            MINIMAP_ICON_SCALE_FIELD
        };
        let max_players_field = if is_wrath {
            WRATH_MAX_PLAYERS_FIELD
        } else {
            MAX_PLAYERS_FIELD
        };
        battleground.insert(
            id,
            MapBattlegroundColumns {
                min_level: if is_wrath {
                    0
                } else {
                    u32_at(r, MIN_LEVEL_FIELD).unwrap_or(0)
                },
                max_level: if is_wrath {
                    0
                } else {
                    u32_at(r, MAX_LEVEL_FIELD).unwrap_or(0)
                },
                max_players: u32_at(r, max_players_field).unwrap_or(0),
                field_16: if is_wrath {
                    u32_at(r, 59).unwrap_or(0) as i32
                } else {
                    u32_at(r, FIELD_16).unwrap_or(0) as i32
                },
                field_17: if is_wrath {
                    f32_at(r, 60).unwrap_or(0.0)
                } else {
                    f32_at(r, FIELD_17).unwrap_or(0.0)
                },
                field_18: if is_wrath {
                    f32_at(r, 61).unwrap_or(0.0)
                } else {
                    f32_at(r, FIELD_18).unwrap_or(0.0)
                },
                descriptions: [
                    loc_str(&rs, r, desc_0_field, locale).unwrap_or_default(),
                    loc_str(&rs, r, desc_1_field, locale).unwrap_or_default(),
                ],
                bracket_span: if is_wrath {
                    0
                } else {
                    u32_at(r, BRACKET_SPAN_FIELD).unwrap_or(0)
                },
                group_queue: if is_wrath {
                    0
                } else {
                    u32_at(r, GROUP_QUEUE_FIELD).unwrap_or(0)
                },
                minimap_icon_scale: f32_at(r, scale_field).unwrap_or(1.0),
            },
        );
        let area_field = if is_wrath {
            WRATH_AREA_TABLE_FIELD
        } else {
            AREA_TABLE_FIELD
        };
        area_table_ids.insert(id, u32_at(r, area_field).unwrap_or(0));
        if let Some(dir) = str_at(&rs, r, 1) {
            dirs.insert(id, dir);
        }
        let name = if is_wrath {
            loc_str_index(&rs, r, WRATH_MAP_NAME_FIELD, locale.wrath_index())
        } else {
            loc_str(&rs, r, MAP_NAME_FIELD, locale)
        };
        if let Some(name) = name.filter(|name| !name.is_empty()) {
            names.insert(id, name);
        }
        // Type 0 is recorded too, so `None` means only that no such map exists.
        if let Some(ty) = u32_at(r, INSTANCE_TYPE_FIELD) {
            instance_types.insert(id, ty);
        }
        let ls_field = if is_wrath {
            WRATH_LOADING_SCREEN_FIELD
        } else {
            LOADING_SCREEN_FIELD
        };
        if let Some(ls) = u32_at(r, ls_field).filter(|&v| v != 0) {
            loading_screens.insert(id, ls);
        }
    }
    // Missing or unreadable optional difficulty data still allows the stock global fallback.
    let difficulty_messages = if is_wrath {
        chain
            .read_file(MAP_DIFFICULTY)
            .ok()
            .and_then(|bytes| difficulty_messages(&bytes, locale.wrath_index()).ok())
            .unwrap_or_default()
    } else {
        HashMap::new()
    };
    // The battlemaster table is Wrath-only and optional on a donor install; a missing or
    // unreadable file leaves the Wrath list's battlemaster half unresolved.
    let battlemasters = if is_wrath {
        chain
            .read_file(BATTLEMASTER_LIST)
            .ok()
            .and_then(|bytes| battlemaster_rows(&bytes, locale).ok())
            .unwrap_or_default()
    } else {
        HashMap::new()
    };
    let pvp_difficulty = if is_wrath {
        chain
            .read_file(PVP_DIFFICULTY)
            .ok()
            .and_then(|bytes| pvp_difficulty_rows(&bytes).ok())
            .unwrap_or_default()
    } else {
        HashMap::new()
    };
    Ok(MapCatalog {
        dirs,
        names,
        difficulty_messages,
        loading_screens,
        instance_types,
        battleground,
        area_table_ids,
        battlemasters,
        pvp_difficulty,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn battlemaster_rows_resolve_their_first_map() {
        let catalog = MapCatalog::from_rows([(489, "WarsongGulch", 0)]).with_battlemasters([
            BattlemasterListRow {
                id: 1,
                map_ids: [489, 0, 0, 0, 0, 0, 0, 0],
                instance_type: 3,
                name: "Warsong Gulch".into(),
                min_level: 10,
                max_level: 80,
                ..Default::default()
            },
        ]);
        assert_eq!(catalog.battlemaster_map(1), Some(489));
        assert_eq!(catalog.battlemaster_map(2), None);
        assert_eq!(
            catalog.battlemaster(1).map(|b| b.name.as_str()),
            Some("Warsong Gulch")
        );
    }

    #[test]
    fn pvp_difficulty_rows_keep_the_map_and_bracket_range() {
        let catalog = MapCatalog::from_rows([]).with_pvp_difficulty(
            489,
            [
                PvpDifficultyRow {
                    bracket: 0,
                    min_level: 10,
                    max_level: 19,
                    difficulty: 0,
                },
                PvpDifficultyRow {
                    bracket: 1,
                    min_level: 20,
                    max_level: 29,
                    difficulty: 0,
                },
            ],
        );
        let rows = catalog.pvp_difficulty(489).expect("WSG rows");
        assert_eq!(rows.len(), 2);
        assert_eq!(
            (rows[1].bracket, rows[1].min_level, rows[1].max_level),
            (1, 20, 29)
        );
        assert!(catalog.pvp_difficulty(529).is_none());
    }

    #[test]
    fn the_shipped_pvp_difficulty_has_warsong_brackets() {
        let data = crate::wow_data_or_skip!();
        let mut chain = crate::open_chain(&data).expect("open chain");
        let catalog = load_map_catalog(&mut chain).expect("Map.dbc");
        let rows = catalog.pvp_difficulty(489).expect("WSG brackets");
        assert!(
            rows.iter()
                .any(|row| row.min_level <= 20 && 20 <= row.max_level),
            "a level-20 WSG bracket exists"
        );
    }

    #[test]
    fn the_shipped_battlemaster_list_has_the_warsong_row() {
        let data = crate::wow_data_or_skip!();
        let mut chain = crate::open_chain(&data).expect("open chain");
        let catalog = load_map_catalog(&mut chain).expect("Map.dbc");
        let wsg = catalog.battlemaster(1).expect("BattlemasterList 1");
        assert_eq!(wsg.name, "Warsong Gulch");
        assert_eq!(wsg.map_ids[0], 489);
        assert_eq!(wsg.instance_type, 3);
        assert_eq!(catalog.battlemaster_map(1), Some(489));
    }

    #[test]
    fn wrath_map_difficulty_messages_read_the_active_locale_and_first_row() {
        let strings = b"\0English\0Russian\0";
        let mut bytes = b"WDBC".to_vec();
        for word in [2u32, 23, 92, strings.len() as u32] {
            bytes.extend_from_slice(&word.to_le_bytes());
        }
        let mut row = [0u32; 23];
        row[0] = 1;
        row[1] = 36;
        row[2] = 1;
        row[3] = 1;
        row[11] = 9;
        for word in row {
            bytes.extend_from_slice(&word.to_le_bytes());
        }
        row[0] = 2;
        row[11] = 1;
        for word in row {
            bytes.extend_from_slice(&word.to_le_bytes());
        }
        bytes.extend_from_slice(strings);
        let messages = difficulty_messages(&bytes, 8).unwrap();
        assert_eq!(messages.get(&(36, 1)).map(String::as_str), Some("Russian"));
        let messages = difficulty_messages(&bytes, 0).unwrap();
        assert_eq!(messages.get(&(36, 1)).map(String::as_str), Some("English"));
    }

    #[test]
    fn the_battleground_columns_read_the_shipped_rows() {
        let data = crate::wow_data_or_skip!();
        let mut chain = crate::open_chain(&data).expect("open chain");
        let catalog = load_map_catalog(&mut chain).expect("Map.dbc");
        let wsg = catalog.battleground(489).expect("Warsong Gulch");
        assert_eq!(
            (wsg.min_level, wsg.max_level, wsg.max_players, wsg.field_16),
            (10, 60, 10, -1)
        );
        assert_eq!((wsg.bracket_span, wsg.group_queue), (10, 1));
        assert!(wsg.descriptions[0].starts_with("A valley bordering Ashenvale"));
        assert_eq!(
            wsg.descriptions[0], wsg.descriptions[1],
            "both faction descriptions carry the same text on the shipped rows"
        );
        assert_eq!(wsg.bracket_levels(0), (10, 19));
        assert_eq!(wsg.bracket_levels(5), (60, 60), "the max clamps at 60");
        let ab = catalog.battleground(529).expect("Arathi Basin");
        assert_eq!(
            (ab.min_level, ab.max_players, ab.bracket_span),
            (20, 15, 10)
        );
        assert!(
            (ab.minimap_icon_scale - 1.25).abs() < 1e-6,
            "Arathi Basin\'s MinimapIconScale"
        );
        assert!((wsg.minimap_icon_scale - 1.0).abs() < 1e-6);
        assert_eq!(ab.bracket_levels(1), (30, 39));
        let av = catalog.battleground(30).expect("Alterac Valley");
        assert_eq!((av.min_level, av.max_players, av.group_queue), (51, 40, 0));
        assert_eq!(
            av.bracket_levels(0),
            (0, 0),
            "a zero span zeroes both bounds"
        );
        assert!((av.field_17 - 0.74).abs() < 1e-3 && (av.field_18 - 0.34).abs() < 1e-3);
        assert!(
            catalog.battleground(0).is_some(),
            "every row carries the columns — the client resolves map 0's when nothing was listed"
        );
    }

    /// Field 19 (`+0x4c`) is a one-object map's whole area (`0x6703d1`); a continent carries 0.
    /// The query reads it only where the WDT sets `MPHD` bit 0, and Zul'Gurub and Blackwing Lair
    /// carry the field without the flag.
    #[test]
    fn field_19_is_the_area_of_a_map_built_as_one_object() {
        let data = crate::wow_data_or_skip!();
        let mut chain = crate::open_chain(&data).expect("open chain");
        let catalog = load_map_catalog(&mut chain).expect("Map.dbc");
        assert_eq!(catalog.area_table_id(43), Some(718), "Wailing Caverns");
        assert_eq!(catalog.area_table_id(230), Some(1584), "Blackrock Depths");
        assert_eq!(catalog.area_table_id(0), Some(0), "Eastern Kingdoms");
        assert_eq!(catalog.area_table_id(1), Some(0), "Kalimdor");
        assert_eq!(catalog.area_table_id(9999), None);
        let mut flag = |map: u32| {
            let dir = catalog.directory(map).expect("row").to_string();
            let bytes = chain
                .read_file(&format!("World\\Maps\\{dir}\\{dir}.wdt"))
                .expect("wdt");
            crate::WdtReader::new(std::io::Cursor::new(bytes), crate::WowVersion::Classic)
                .read()
                .expect("parses")
                .is_one_object()
        };
        assert!(flag(43), "Wailing Caverns");
        assert!(!flag(0) && !flag(1));
        assert!(!flag(309), "Zul'Gurub has a field 19 and terrain");
    }
}
