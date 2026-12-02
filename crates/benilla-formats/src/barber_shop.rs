//! `BarberShopStyle.dbc`, the 3.3.5a barber chair's choices (`BarberShopStyleRec`, 40 fields,
//! 160-byte rows, wowdecomp `WoW/Source/DB/Rec/BarberShopStyleRec.h`): ID, Type (0 hair style,
//! 2 facial hair, 3 skin colour), the localized display name and description, the cost modifier,
//! the race, the sex (-1 for either) and Data, the customization id the row stands for. The cost
//! base is `gtBarberShopCostBase.dbc`, one float per level ([`crate::load_game_table`]).
//! AzerothCore reads the same layout (`BarberShopStyleEntryfmt`, `DBCfmt.h:29`).

use anyhow::{bail, Context, Result};
use benilla_dbc::{FieldType, Schema, SchemaField};

use crate::chain::Chain;
use crate::dbc::{f32_at, field_count, i32_at, loc_str, parse, u32_at};

const BARBER_SHOP_STYLE: &str = "DBFilesClient\\BarberShopStyle.dbc";

/// One `BarberShopStyle.dbc` row.
#[derive(Clone, Debug, PartialEq)]
pub struct BarberShopStyle {
    pub id: u32,
    /// 0 hair style, 2 facial hair, 3 skin colour.
    pub kind: u32,
    pub name: String,
    pub description: String,
    pub cost_modifier: f32,
    pub race: i32,
    /// 0 male, 1 female, -1 either.
    pub sex: i32,
    /// The hair style, facial hair or skin id the row stands for.
    pub data: i32,
}

fn loc(s: &mut Schema, name: &str) {
    s.add_field(SchemaField::new(name, FieldType::String));
    s.add_field(SchemaField::new_array(
        format!("{name}OtherLocales"),
        FieldType::String,
        15,
    ));
    s.add_field(SchemaField::new(format!("{name}Flags"), FieldType::UInt32));
}

fn schema() -> Schema {
    let mut s = Schema::new("BarberShopStyle");
    s.add_field(SchemaField::new("ID", FieldType::UInt32));
    s.add_field(SchemaField::new("Type", FieldType::UInt32));
    loc(&mut s, "DisplayName");
    loc(&mut s, "Description");
    s.add_field(SchemaField::new("CostModifier", FieldType::Float32));
    s.add_field(SchemaField::new("Race", FieldType::Int32));
    s.add_field(SchemaField::new("Sex", FieldType::Int32));
    s.add_field(SchemaField::new("Data", FieldType::Int32));
    s.set_key_field("ID");
    s
}

/// Load every `BarberShopStyle.dbc` row in file order, the order the client links each type's
/// rows (`CGBarberShop::EnterWorld`, `0x0052FE90`). A 1.12 install has no such table.
pub fn load_barber_shop_styles(chain: &mut Chain) -> Result<Vec<BarberShopStyle>> {
    let bytes = chain
        .read_file(BARBER_SHOP_STYLE)
        .with_context(|| format!("reading {BARBER_SHOP_STYLE}"))?;
    if field_count(&bytes) != Some(40) {
        bail!("{BARBER_SHOP_STYLE}: expected 40 fields");
    }
    let rs = parse(&bytes, schema(), "BarberShopStyle")?;
    let locale = chain.locale();
    let mut rows = Vec::with_capacity(rs.records().len());
    for r in rs.records() {
        let Some(id) = u32_at(r, 0) else { continue };
        rows.push(BarberShopStyle {
            id,
            kind: u32_at(r, 1).unwrap_or(0),
            name: loc_str(&rs, r, 2, locale).unwrap_or_default(),
            description: loc_str(&rs, r, 19, locale).unwrap_or_default(),
            cost_modifier: f32_at(r, 36).unwrap_or(0.0),
            race: i32_at(r, 37).unwrap_or(0),
            sex: i32_at(r, 38).unwrap_or(0),
            data: i32_at(r, 39).unwrap_or(0),
        });
    }
    Ok(rows)
}
