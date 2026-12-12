//! S02-03: the RustWrath custom unit stats the server sends as `RWROW rwstat` rows
//! ([crate::server_rows]): Poise, Souls Stamina and Craft Focus, keyed by unit guid low. The
//! stock unit fields cannot carry them, so the server keeps its own table and pushes the totals;
//! the character sheet and anything else in Lua reads them through the `GetRWStat` global
//! ([super::char_stats]). A static every live patch shares, so a patch keeps the rows.

use std::collections::BTreeMap;
use std::sync::Mutex;

/// One unit's three RustWrath stats. [`RW_STATS`] holds these across live patches, so a new field
/// needs a client restart.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct RwStats {
    pub poise: i32,
    pub souls_stamina: i32,
    pub craft_focus: i32,
}

/// The rows received this session, by unit guid low. The server sends the whole set on every
/// change, so a row replaces the unit's entry.
#[cfg_attr(windows, link_section = ".data$live")]
static RW_STATS: Mutex<BTreeMap<u32, RwStats>> = Mutex::new(BTreeMap::new());

/// Records a unit's stats from an `rwstat` row.
pub fn set_row(guid_low: u32, stats: RwStats) {
    RW_STATS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(guid_low, stats);
}

/// One stat of a unit: `name` is `poise`, `souls_stamina` (or `stamina`) or `craft_focus`
/// (or `focus`). 0 for an unknown name or a unit with no row.
pub fn stat(guid: u64, name: &str) -> i32 {
    let stats = RW_STATS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&(guid as u32))
        .copied()
        .unwrap_or_default();
    match name {
        "poise" => stats.poise,
        "souls_stamina" | "stamina" => stats.souls_stamina,
        "craft_focus" | "focus" => stats.craft_focus,
        _ => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_row_replaces_the_units_stats_and_names_are_aliased() {
        set_row(
            77,
            RwStats {
                poise: 12,
                souls_stamina: 80,
                craft_focus: 3,
            },
        );
        assert_eq!(stat(77, "poise"), 12);
        assert_eq!(stat(77, "stamina"), 80);
        assert_eq!(stat(77, "craft_focus"), 3);
        assert_eq!(stat(78, "poise"), 0, "another unit");
        set_row(
            77,
            RwStats {
                poise: 5,
                ..Default::default()
            },
        );
        assert_eq!(stat(77, "poise"), 5);
        assert_eq!(stat(77, "souls_stamina"), 0, "the row is the whole set");
        assert_eq!(stat(77, "unknown"), 0);
    }
}
