//! The 12340 vehicle kit's seat indices and the passenger seat's capability flags.

use std::collections::HashMap;

use anyhow::{Context, Result};
use benilla_dbc::{FieldType, RecordSet, Schema, SchemaField};

use crate::dbc::{parse, u32_at};
use crate::Chain;

fn read(chain: &mut Chain, name: &str, columns: u32) -> Result<RecordSet> {
    let bytes = chain
        .read_file(&format!("DBFilesClient\\{name}.dbc"))
        .with_context(|| format!("reading {name}.dbc"))?;
    let mut schema = Schema::new(name);
    for column in 0..columns {
        schema.add_field(SchemaField::new(
            format!("Column{column}"),
            FieldType::UInt32,
        ));
    }
    parse(&bytes, schema, name)
}

/// Each vehicle seat's player-frame art (`VehicleSeatRec::m_uiSkin`), at vehicle id times 8 plus
/// the seat: 0 natural, 1 mechanical, 2 for a seat the kit leaves empty.
pub fn vehicle_seat_skins(chain: &mut Chain) -> Result<Vec<f32>> {
    const UI_SKIN: usize = 44;
    let skins: HashMap<u32, u32> = read(chain, "VehicleSeat", 58)?
        .records()
        .iter()
        .filter_map(|row| Some((u32_at(row, 0)?, u32_at(row, UI_SKIN)?)))
        .collect();
    let mut out = Vec::new();
    for row in read(chain, "Vehicle", 40)?.records() {
        let Some(kit) = u32_at(row, 0) else { continue };
        let at = kit as usize * 8;
        if out.len() < at + 8 {
            out.resize(at + 8, 2.0);
        }
        for seat in 0..8 {
            let skin = u32_at(row, 6 + seat).and_then(|id| skins.get(&id));
            out[at + seat] = skin.map_or(2.0, |&skin| skin.min(2) as f32);
        }
    }
    Ok(out)
}

pub struct VehicleSeats {
    kits: HashMap<u32, [u32; 8]>,
    flags: HashMap<u32, u32>,
}

impl VehicleSeats {
    pub fn load(chain: &mut Chain) -> Result<Self> {
        let kits = read(chain, "Vehicle", 40)?
            .records()
            .iter()
            .filter_map(|row| {
                let kit = u32_at(row, 0)?;
                // VehicleRec::m_seatID begins at 0x18.
                Some((
                    kit,
                    std::array::from_fn(|i| u32_at(row, 6 + i).unwrap_or(0)),
                ))
            })
            .collect();
        let flags = read(chain, "VehicleSeat", 58)?
            .records()
            .iter()
            .filter_map(|row| Some((u32_at(row, 0)?, u32_at(row, 1)?)))
            .collect();
        Ok(Self { kits, flags })
    }

    pub fn flags(&self, vehicle_id: u32, seat_index: u8) -> Option<u32> {
        let id = *self.kits.get(&vehicle_id)?.get(usize::from(seat_index))?;
        if id == 0 {
            return None;
        }
        self.flags.get(&id).copied()
    }
}
