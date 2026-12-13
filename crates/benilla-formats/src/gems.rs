//! The gem columns of 12340's `SpellItemEnchantment.dbc` and the rows of `GemProperties.dbc`.

use std::collections::HashMap;

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, RecordSet, Schema, SchemaField};

use crate::dbc::{parse, u32_at};
use crate::Chain;

/// What the socketing window reads of both tables.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct GemTables {
    /// Enchant id to the gem item that gives it and the colourless sockets it adds, for the rows
    /// with either.
    pub enchants: HashMap<u32, (u32, u32)>,
    /// `GemProperties` id to the gem's enchant and the socket colours it matches.
    pub gems: HashMap<u32, (u32, u32)>,
}

/// The enchant effect that adds a colourless socket.
const EFFECT_PRISMATIC_SOCKET: u32 = 8;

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

pub fn load_gem_tables(chain: &mut Chain) -> Result<GemTables> {
    let enchants = read(chain, "SpellItemEnchantment", 38)?;
    let gems = read(chain, "GemProperties", 5)?;
    Ok(tables(&enchants, &gems))
}

/// `SpellItemEnchantmentRec`'s effects, their least points and the gem item.
const EFFECT: usize = 2;
const POINTS_MIN: usize = 5;
const GEM_ITEM: usize = 33;

fn tables(enchants: &RecordSet, gems: &RecordSet) -> GemTables {
    GemTables {
        enchants: enchants
            .records()
            .iter()
            .filter_map(|row| {
                let prismatic = (0..3)
                    .filter(|i| u32_at(row, EFFECT + i) == Some(EFFECT_PRISMATIC_SOCKET))
                    .filter_map(|i| u32_at(row, POINTS_MIN + i))
                    .sum();
                let gem = u32_at(row, GEM_ITEM)?;
                (gem != 0 || prismatic != 0).then_some((u32_at(row, 0)?, (gem, prismatic)))
            })
            .collect(),
        gems: gems
            .records()
            .iter()
            .filter_map(|row| Some((u32_at(row, 0)?, (u32_at(row, 1)?, u32_at(row, 4)?))))
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A DBC of `rows`, with an empty string block.
    fn dbc(rows: &[Vec<u32>]) -> Vec<u8> {
        let columns = rows[0].len() as u32;
        let mut out = b"WDBC".to_vec();
        for word in [rows.len() as u32, columns, columns * 4, 1] {
            out.extend(word.to_le_bytes());
        }
        out.extend(rows.iter().flatten().flat_map(|word| word.to_le_bytes()));
        out.push(0);
        out
    }

    #[test]
    fn the_gem_columns_are_read_where_12340_keeps_them() {
        let enchant = |id: u32, cells: &[(usize, u32)]| {
            let mut row = vec![0; 38];
            row[0] = id;
            for &(at, value) in cells {
                row[at] = value;
            }
            row
        };
        let enchants = dbc(&[
            enchant(3879, &[(2, 5), (5, 10), (33, 40111)]),
            enchant(3729, &[(2, 8), (5, 1)]),
            enchant(1900, &[(2, 1)]),
        ]);
        let gems = dbc(&[vec![1629, 3879, 0, 0, 2]]);
        let read = tables(
            &rows(&enchants, "SpellItemEnchantment", 38).unwrap(),
            &rows(&gems, "GemProperties", 5).unwrap(),
        );
        assert_eq!(
            read.enchants,
            HashMap::from([(3879, (40111, 0)), (3729, (0, 1))])
        );
        assert_eq!(read.gems, HashMap::from([(1629, (3879, 2))]));
    }
}
