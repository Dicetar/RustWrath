//! 12340's `Holidays.dbc` with its names and descriptions, and the difficulty names of
//! `MapDifficulty.dbc`: what the calendar shows beside the events of the server.

use std::collections::HashMap;

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, RecordSet, Schema, SchemaField};

use crate::dbc::{i32_at, loc_str_index, parse, u32_at};
use crate::Chain;

/// One `HolidaysRec` that has a name. Times are packed as the calendar's messages pack them.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Holiday {
    pub id: u32,
    pub name: String,
    pub description: String,
    /// The picture's name, without folder or ending.
    pub texture: String,
    /// A bit for each region it is held in; 0 for all.
    pub region: u32,
    pub looping: bool,
    pub priority: i32,
    /// 0 weekly, 1 the Darkmoon Faire, 2 a battleground; -1 for the rest.
    pub filter: i32,
    /// The days it starts on, unused ones 0.
    pub dates: [u32; 26],
    /// The hours of its stages.
    pub durations: [u32; 10],
    /// Which side sees each stage: 1 Alliance, 2 Horde.
    pub sides: [u32; 10],
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CalendarTables {
    pub holidays: Vec<Holiday>,
    /// The global string naming a map's difficulty, by map and difficulty.
    pub difficulties: HashMap<(u32, u32), String>,
}

const HOLIDAY_COLUMNS: u32 = 55;
/// A key and one localized string.
const TEXT_COLUMNS: u32 = 18;
const DIFFICULTY_COLUMNS: u32 = 23;

fn read(chain: &mut Chain, name: &str, columns: u32) -> Result<RecordSet> {
    let bytes = chain
        .read_file(&format!("DBFilesClient\\{name}.dbc"))
        .with_context(|| format!("reading {name}.dbc"))?;
    rows(&bytes, name, columns)
}

fn rows(bytes: &[u8], name: &str, columns: u32) -> Result<RecordSet> {
    let mut schema = Schema::new(name);
    for column in 0..columns {
        schema.add_field(SchemaField::new(
            format!("Column{column}"),
            FieldType::UInt32,
        ));
    }
    parse(bytes, schema, name)
}

pub fn load_calendar_tables(chain: &mut Chain) -> Result<CalendarTables> {
    let locale = chain.locale().wrath_index();
    let holidays = read(chain, "Holidays", HOLIDAY_COLUMNS)?;
    let names = read(chain, "HolidayNames", TEXT_COLUMNS)?;
    let descriptions = read(chain, "HolidayDescriptions", TEXT_COLUMNS)?;
    let difficulties = read(chain, "MapDifficulty", DIFFICULTY_COLUMNS)?;
    Ok(CalendarTables {
        holidays: holiday_rows(
            &holidays,
            &texts(&names, locale),
            &texts(&descriptions, locale),
        ),
        difficulties: difficulty_names(&difficulties),
    })
}

fn texts(table: &RecordSet, locale: usize) -> HashMap<u32, String> {
    table
        .records()
        .iter()
        .filter_map(|row| Some((u32_at(row, 0)?, loc_str_index(table, row, 1, locale)?)))
        .collect()
}

fn holiday_rows(
    table: &RecordSet,
    names: &HashMap<u32, String>,
    descriptions: &HashMap<u32, String>,
) -> Vec<Holiday> {
    table
        .records()
        .iter()
        .filter_map(|row| {
            let cell = |column: usize| u32_at(row, column).unwrap_or(0);
            let signed = |column: usize| i32_at(row, column).unwrap_or(0);
            Some(Holiday {
                id: u32_at(row, 0)?,
                name: names.get(&cell(49))?.clone(),
                description: descriptions.get(&cell(50)).cloned().unwrap_or_default(),
                texture: loc_str_index(table, row, 51, 0).unwrap_or_default(),
                region: cell(37),
                looping: cell(38) != 0,
                priority: signed(52),
                filter: signed(53),
                dates: std::array::from_fn(|i| cell(11 + i)),
                durations: std::array::from_fn(|i| cell(1 + i)),
                sides: std::array::from_fn(|i| cell(39 + i)),
            })
        })
        .collect()
}

/// The first row of a map and difficulty names it, as the client's lookup takes it.
fn difficulty_names(table: &RecordSet) -> HashMap<(u32, u32), String> {
    let mut names = HashMap::new();
    for row in table.records() {
        if let (Some(map), Some(difficulty)) = (u32_at(row, 1), u32_at(row, 2)) {
            names
                .entry((map, difficulty))
                .or_insert_with(|| loc_str_index(table, row, 22, 0).unwrap_or_default());
        }
    }
    names
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dbc(row: &[u32], strings: &[u8]) -> Vec<u8> {
        let columns = row.len() as u32;
        let mut out = b"WDBC".to_vec();
        for word in [1, columns, columns * 4, strings.len() as u32] {
            out.extend(word.to_le_bytes());
        }
        out.extend(row.iter().flat_map(|word| word.to_le_bytes()));
        out.extend(strings);
        out
    }

    #[test]
    fn the_holiday_columns_are_read_where_12340_keeps_them() {
        let mut row = vec![0; 55];
        for (at, value) in [
            (0, 374),
            (1, 48),
            (2, 168),
            (11, 0x1234),
            (36, 0x5678),
            (37, 1),
            (38, 1),
            (40, 3),
            (49, 7),
            (50, 8),
            (51, 1),
            (52, 1),
            (53, u32::MAX),
        ] {
            row[at] = value;
        }
        let table = rows(&dbc(&row, b"\0Faire\0"), "Holidays", 55).unwrap();
        let text = |id: u32, text: &str| HashMap::from([(id, text.to_string())]);
        let read = holiday_rows(&table, &text(7, "Darkmoon Faire"), &text(8, "Games."));
        let holiday = &read[0];
        assert_eq!(
            (holiday.id, holiday.name.as_str(), holiday.region),
            (374, "Darkmoon Faire", 1)
        );
        assert_eq!(
            (holiday.description.as_str(), holiday.texture.as_str()),
            ("Games.", "Faire")
        );
        assert_eq!((holiday.priority, holiday.filter), (1, -1));
        assert!(holiday.looping);
        assert_eq!(holiday.durations[..3], [48, 168, 0]);
        assert_eq!((holiday.dates[0], holiday.dates[25]), (0x1234, 0x5678));
        assert_eq!(holiday.sides[..3], [0, 3, 0]);
        // A row without a name is never shown.
        assert!(holiday_rows(&table, &HashMap::new(), &HashMap::new()).is_empty());
    }

    #[test]
    fn a_maps_difficulty_is_named_by_its_last_column() {
        let mut row = vec![0; 23];
        (row[1], row[2], row[22]) = (631, 1, 1);
        let table = rows(&dbc(&row, b"\0RAID_25\0"), "MapDifficulty", 23).unwrap();
        assert_eq!(
            difficulty_names(&table),
            HashMap::from([((631, 1), "RAID_25".to_string())])
        );
    }
}
