//! `LiquidType.dbc` (3.3.5a, 45 columns, 180-byte rows: `LiquidTypeRec`), the table an MH2O
//! instance's `liquid_type` keys. The reference has no water/ocean/magma/slime class of its own:
//! `CMapChunk::CreateLiquids` reads a row's `m_flags`, `m_materialID` (through
//! `LiquidMaterialRec`) and `m_soundBank` (`+0x0C`: 0 water, 1 ocean, 2 magma, 3 slime). This
//! catalog maps `m_soundBank` onto [`LiquidKind`], so an MH2O surface takes its kind from its row
//! and an id with no row, or a bank with no render path, is named and stays dry.

use std::collections::HashMap;

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use crate::dbc::{parse, str_at, u32_at};
use crate::liquid::{LiquidKind, Mh2oDropReason};
use crate::Chain;

/// The archive path of the table.
pub const LIQUID_TYPE_DBC: &str = "DBFilesClient\\LiquidType.dbc";

/// The 3.3.5a column count (`LiquidTypeRec::s_numColumns`).
const COLUMNS: usize = 45;

/// The columns of one `LiquidType` row the client reads to choose a surface.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiquidTypeRow {
    pub id: u32,
    /// `m_name`, for logs only.
    pub name: String,
    /// `m_flags` (`+0x08`).
    pub flags: u32,
    /// `m_soundBank` (`+0x0C`): 0 water, 1 ocean, 2 magma, 3 slime.
    pub sound_bank: u32,
    /// `m_materialID` (`+0x38`), a `LiquidMaterial.dbc` id.
    pub material_id: u32,
}

impl LiquidTypeRow {
    /// The render path `m_soundBank` names: 0 [`LiquidKind::Still`], 1 [`LiquidKind::Ocean`],
    /// 2 [`LiquidKind::Magma`], 3 [`LiquidKind::Slime`]. Any other bank has none. Rapids is a WMO
    /// tile-nibble variant, never a bank.
    pub fn kind(&self) -> Option<LiquidKind> {
        match self.sound_bank {
            0 => Some(LiquidKind::Still),
            1 => Some(LiquidKind::Ocean),
            2 => Some(LiquidKind::Magma),
            3 => Some(LiquidKind::Slime),
            _ => None,
        }
    }
}

/// `LiquidType.dbc` keyed by row id. An empty catalog builds no MH2O surface.
#[derive(Debug, Clone, Default)]
pub struct LiquidTypeCatalog {
    rows: HashMap<u32, LiquidTypeRow>,
}

impl LiquidTypeCatalog {
    /// A catalog of `rows`, for tests that run without an install.
    pub fn from_rows(rows: impl IntoIterator<Item = LiquidTypeRow>) -> Self {
        Self {
            rows: rows.into_iter().map(|r| (r.id, r)).collect(),
        }
    }

    /// Parse a 3.3.5a `LiquidType.dbc`; any other column count is an error, never a guess.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self> {
        let rs = parse(bytes, schema(), "LiquidType")?;
        let rows = rs.records().iter().filter_map(|r| {
            Some(LiquidTypeRow {
                id: u32_at(r, 0)?,
                name: str_at(&rs, r, 1).unwrap_or_default(),
                flags: u32_at(r, 2).unwrap_or(0),
                sound_bank: u32_at(r, 3)?,
                material_id: u32_at(r, 14).unwrap_or(0),
            })
        });
        Ok(Self::from_rows(rows))
    }

    pub fn row(&self, id: u32) -> Option<&LiquidTypeRow> {
        self.rows.get(&id)
    }

    /// The kind an MH2O `liquid_type` resolves to, or why it builds no surface: no row, or a row
    /// whose bank has no render path.
    pub fn mh2o_kind(&self, liquid_type: u16) -> Result<LiquidKind, Mh2oDropReason> {
        let row = self
            .row(u32::from(liquid_type))
            .ok_or(Mh2oDropReason::UnknownLiquidType(liquid_type))?;
        row.kind().ok_or(Mh2oDropReason::UnrenderedLiquidType {
            id: liquid_type,
            sound_bank: row.sound_bank,
        })
    }

    pub fn len(&self) -> usize {
        self.rows.len()
    }

    pub fn is_empty(&self) -> bool {
        self.rows.is_empty()
    }
}

/// The 45 columns, each its own field so a field index is the column index.
fn schema() -> Schema {
    let mut s = Schema::new("LiquidType");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    s.add_field(SchemaField::new("Name", FieldType::String));
    for name in ["Flags", "SoundBank", "SoundID", "SpellID"] {
        s.add_field(SchemaField::new(name, FieldType::UInt32));
    }
    for name in [
        "MaxDarkenDepth",
        "FogDarkenIntensity",
        "AmbDarkenIntensity",
        "DirDarkenIntensity",
    ] {
        s.add_field(SchemaField::new(name, FieldType::Float32));
    }
    s.add_field(SchemaField::new("LightID", FieldType::UInt32));
    s.add_field(SchemaField::new("ParticleScale", FieldType::Float32));
    for name in ["ParticleMovement", "ParticleTexSlots", "MaterialID"] {
        s.add_field(SchemaField::new(name, FieldType::UInt32));
    }
    for i in 0..6 {
        s.add_field(SchemaField::new(format!("Texture{i}"), FieldType::String));
    }
    for i in 0..2 {
        s.add_field(SchemaField::new(format!("Color{i}"), FieldType::UInt32));
    }
    for i in 0..18 {
        s.add_field(SchemaField::new(format!("Float{i}"), FieldType::Float32));
    }
    for i in 0..4 {
        s.add_field(SchemaField::new(format!("Int{i}"), FieldType::UInt32));
    }
    debug_assert_eq!(s.fields.len(), COLUMNS);
    s
}

/// Read `LiquidType.dbc` off the patch chain.
pub fn load_liquid_type_catalog(chain: &mut Chain) -> Result<LiquidTypeCatalog> {
    let bytes = chain
        .read_file(LIQUID_TYPE_DBC)
        .with_context(|| format!("reading {LIQUID_TYPE_DBC}"))?;
    LiquidTypeCatalog::from_bytes(&bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A 3.3.5a-shaped `LiquidType.dbc`: each `(id, name, sound_bank, material)` row zero in every
    /// other column, the names in the string block.
    fn fixture(rows: &[(u32, &str, u32, u32)]) -> Vec<u8> {
        let mut strings = vec![0u8];
        let mut records = Vec::new();
        for &(id, name, bank, material) in rows {
            let mut row = [0u32; COLUMNS];
            row[0] = id;
            row[1] = strings.len() as u32;
            strings.extend_from_slice(name.as_bytes());
            strings.push(0);
            row[3] = bank;
            row[14] = material;
            records.extend(row.iter().flat_map(|v| v.to_le_bytes()));
        }
        let mut dbc = Vec::new();
        dbc.extend_from_slice(b"WDBC");
        dbc.extend_from_slice(&(rows.len() as u32).to_le_bytes());
        dbc.extend_from_slice(&(COLUMNS as u32).to_le_bytes());
        dbc.extend_from_slice(&(COLUMNS as u32 * 4).to_le_bytes()); // 180-byte rows
        dbc.extend_from_slice(&(strings.len() as u32).to_le_bytes());
        dbc.extend_from_slice(&records);
        dbc.extend_from_slice(&strings);
        dbc
    }

    /// The route's sampled Elwynn MH2O instances are all `liquid_type` 5; its row's bank 0 is
    /// still water, read from the row rather than a hand-kept id table.
    #[test]
    fn liquid_type_catalog_resolves_the_route_water_row() {
        let bytes = fixture(&[
            (2, "Ocean", 1, 2),
            (3, "Magma", 2, 3),
            (5, "Route water", 0, 1),
            (21, "Slime", 3, 4),
        ]);
        let catalog = LiquidTypeCatalog::from_bytes(&bytes).expect("parse fixture");
        assert_eq!(catalog.len(), 4);
        let water = catalog.row(5).expect("row 5");
        assert_eq!(water.name, "Route water");
        assert_eq!(water.material_id, 1);
        assert_eq!(catalog.mh2o_kind(5), Ok(LiquidKind::Still));
        assert_eq!(catalog.mh2o_kind(2), Ok(LiquidKind::Ocean));
        assert_eq!(catalog.mh2o_kind(3), Ok(LiquidKind::Magma));
        assert_eq!(catalog.mh2o_kind(21), Ok(LiquidKind::Slime));
        // A 1.12-shaped table (4 columns) is refused, not read with the wrong columns.
        let mut short = fixture(&[]);
        short[8..12].copy_from_slice(&4u32.to_le_bytes());
        short[12..16].copy_from_slice(&16u32.to_le_bytes());
        assert!(LiquidTypeCatalog::from_bytes(&short).is_err());
    }

    /// An id with no row, and a row whose bank names no render path, are both reported and build
    /// nothing; neither falls back to a guessed kind.
    #[test]
    fn an_unknown_liquid_type_id_is_reported_not_guessed() {
        let catalog =
            LiquidTypeCatalog::from_bytes(&fixture(&[(5, "Route water", 0, 1), (7, "Odd", 9, 0)]))
                .expect("parse fixture");
        // Id 1 was water in the old hand table; with no row it is unknown.
        assert_eq!(
            catalog.mh2o_kind(1),
            Err(Mh2oDropReason::UnknownLiquidType(1))
        );
        assert_eq!(
            catalog.mh2o_kind(7),
            Err(Mh2oDropReason::UnrenderedLiquidType {
                id: 7,
                sound_bank: 9
            })
        );
        assert_eq!(
            LiquidTypeCatalog::default().mh2o_kind(5),
            Err(Mh2oDropReason::UnknownLiquidType(5))
        );
    }
}
