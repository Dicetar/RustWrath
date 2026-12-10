//! Server-fed rows: game data the server holds and this client's DBC files lack, applied while
//! the session runs (RustWrath H01).
//!
//! The server sends `RWROW TAB <table> TAB <id> TAB <key>=<value> ...` as an addon whisper (the
//! ALE bridge `integrations/ale/rw_native_bridge.lua`). One handler with the whole `World` applies
//! every row by its table name. It is written once and never changes signature: a new kind of
//! server-fed data is a new arm in [`apply`], a function-body change the live-code client patches
//! without a restart, and new rows of a known kind need no client change at all.
//!
//! Tables handled:
//! - `spellitemenchantment_dbc` (H01-06): `name`, `flags`, `min_level` into the enchant catalog,
//!   so a live-added or server-only enchant gets its tooltip line.
//! - `spell_dbc` (H01-05): `name`, `icon`, `school_mask`, `description`, and the targeting
//!   fields `targets`, `implicit_target`, `range_index`, `radius_index` (alchemy's aimed throws
//!   raise the ground cursor from them).
//! - `craft_grade_mail`, `craft_grade_auction` (the forge minigames): `bump`, a crafted piece's
//!   grade raise for a mail attachment (id: item guid) or an auction row (id: auction id), whose
//!   packets carry no enchant slot 7 ([`crate::items::GradeKey`]).
//! - `item_affix` (S01-05): `ids`, an item's extra enchant ids beside its slots, as a comma list
//!   (id: item guid low). The tooltip prints each as another enchant line
//!   ([`crate::items::affix_slots`]).
//! - `item_data` (S02-02): `grade`, `ilvl` and optionally `maker`, the server-side per-item
//!   data (id: item guid low). The grade replaces the slot-7 read, the maker fills the "Made by"
//!   line and the item level bonus prints its own line ([`crate::items::item_data`]).

use std::collections::HashMap;

use benilla_protocol::{SessionEvent, SessionEventKind};
use bevy::prelude::*;

use crate::net::NetHandlerApp;

/// The addon prefix of a server-fed row.
pub(crate) const PREFIX: &str = "RWROW";

/// One parsed row: the table, the row id and its named fields.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Row {
    pub(crate) table: String,
    pub(crate) id: u32,
    pub(crate) fields: HashMap<String, String>,
}

impl Row {
    fn text(&self, key: &str) -> Option<&str> {
        self.fields.get(key).map(String::as_str)
    }

    fn number(&self, key: &str) -> u32 {
        self.text(key).and_then(|v| v.parse().ok()).unwrap_or(0)
    }

    /// A signed number, for a stat that can be negative (a RustWrath stat modifier).
    fn signed(&self, key: &str) -> i32 {
        self.text(key).and_then(|v| v.parse().ok()).unwrap_or(0)
    }
}

/// Read `RWROW TAB table TAB id TAB key=value ...`. Values may hold spaces, not tabs. Anything
/// else (another prefix, no table, a non-numeric or zero id, a field without `=`) is not ours.
pub(crate) fn parse(text: &str) -> Option<Row> {
    let mut parts = text.split('\t');
    if parts.next()? != PREFIX {
        return None;
    }
    let table = parts.next()?.trim();
    let id = parts.next()?.trim().parse::<u32>().ok()?;
    if table.is_empty() || id == 0 {
        return None;
    }
    let mut fields = HashMap::new();
    for part in parts {
        let (key, value) = part.split_once('=')?;
        fields.insert(key.trim().to_string(), value.to_string());
    }
    Some(Row {
        table: table.to_string(),
        id,
        fields,
    })
}

/// Apply one row to the world. Returns whether a store took it.
pub(crate) fn apply(world: &mut World, row: &Row) -> bool {
    match row.table.as_str() {
        "spellitemenchantment_dbc" => {
            let Some(name) = row.text("name").filter(|n| !n.is_empty()) else {
                return false;
            };
            let Some(mut enchants) = world.get_resource_mut::<crate::items::Enchants>() else {
                return false;
            };
            enchants.0.insert_row(
                row.id,
                name.to_string(),
                row.number("flags"),
                row.number("min_level"),
            );
            true
        }
        // A live-added spell (H01-05: alchemy's effect auras): its name and icon, so the aura bar
        // and tooltips can draw it. `school_mask` is Wrath's SchoolMask; the display keeps the
        // index of its lowest school.
        "spell_dbc" => {
            let Some((display, school_mask)) = spell_display(row) else {
                return false;
            };
            let Some(mut spells) = world.get_resource_mut::<crate::ui_action::Spells>() else {
                return false;
            };
            spells.catalog.insert_display(display, school_mask);
            true
        }
        // A crafted piece's grade raise for a list that carries no enchant slot 7 (the forge
        // minigames): the id is a mail attachment's item guid or an auction id; `bump` 1 (Fine)
        // or 2 (Masterwork). Two tables, so the two id spaces never share an applied-row key.
        "craft_grade_mail" => {
            let key = crate::items::GradeKey::Mail(row.id);
            crate::items::set_craft_grade(key, row.number("bump"));
            true
        }
        "craft_grade_auction" => {
            let key = crate::items::GradeKey::Auction(row.id);
            crate::items::set_craft_grade(key, row.number("bump"));
            true
        }
        // An item's affixes (S01-05): the enchant ids the server keeps beside the item's twelve
        // slots, `ids=1,2,3` in the order it applies them. The id is the item guid low; `ids=`
        // empty forgets the item's affix lines.
        "item_affix" => {
            crate::items::set_item_affixes(row.id, affix_ids(row.text("ids").unwrap_or("")));
            true
        }
        // An item's instance data (S02-02): `grade` (0-2), `ilvl` (the item level bonus) and,
        // when the server could resolve it, `maker` (the creating character's name). The id is
        // the item guid low. A row with every field empty still marks the item known, so its
        // slot-7 grade is no longer read.
        "item_data" => {
            crate::items::set_item_data(
                row.id,
                crate::items::ItemData {
                    grade: row.number("grade"),
                    maker: row
                        .text("maker")
                        .filter(|m| !m.is_empty())
                        .map(str::to_string),
                    item_level_bonus: row.number("ilvl"),
                },
            );
            true
        }
        // An item's weapon traits (rustwrath_weapon_movesets.lua): `moveset` (its Souls type,
        // empty for none) and `moves` (slot:move picks), plus any field another script adds. The
        // id is the item guid low; the kit selection reloads when one lands.
        "weapon_traits" => {
            crate::weapon_traits::set_traits(
                row.id,
                crate::weapon_traits::WeaponTraits::from_fields(
                    row.fields.iter().map(|(k, v)| (k.as_str(), v.as_str())),
                ),
            );
            true
        }
        // The weapon-skill and attunement catalog (crate::weapon_skills), every row stored.
        "weapon_skill" => {
            crate::weapon_skills::set_skill(
                row.id,
                row.fields.iter().map(|(k, v)| (k.as_str(), v.as_str())),
            );
            true
        }
        "weapon_attunement" => {
            crate::weapon_skills::set_attunement(
                row.id,
                row.text("name").unwrap_or(""),
                row.text("desc").unwrap_or(""),
            );
            true
        }
        // A unit's RustWrath custom stats (S02-03): `poise`, `souls_stamina` and
        // `craft_focus`, keyed by unit guid low. The stock unit fields cannot carry them, and
        // `GetRWStat` in the Lua reads them (benilla_ui::script::rw_stats).
        "rwstat" => {
            benilla_ui::script::rw_stats::set_row(
                row.id,
                benilla_ui::script::rw_stats::RwStats {
                    poise: row.signed("poise"),
                    souls_stamina: row.signed("souls_stamina"),
                    craft_focus: row.signed("craft_focus"),
                },
            );
            true
        }
        // A player's authoritative Souls state (S02-04): the stamina pool, the poise buffer and
        // its broken window, keyed by player guid low. The HUD prefers it to its prediction once
        // a row has arrived (benilla_app::souls_seam::rw_souls).
        "souls" => {
            crate::rw_souls::set(
                row.id,
                crate::rw_souls::ServerSouls {
                    stamina: row.signed("stamina"),
                    max_stamina: row.signed("max_stamina"),
                    poise: row.signed("poise"),
                    max_poise: row.signed("max_poise"),
                    broken: row.number("broken") != 0,
                },
            );
            true
        }
        _ => false,
    }
}

/// The affix list of an `item_affix` row: `1,2,3`. Empty pieces and a leading or trailing comma
/// are tolerated, and id 0 is no enchant.
fn affix_ids(text: &str) -> Vec<u32> {
    text.split(',')
        .filter_map(|part| part.trim().parse().ok())
        .filter(|&id| id != 0)
        .collect()
}

/// A `spell_dbc` row as the catalog's display record, with its school mask; `None` without a name.
fn spell_display(row: &Row) -> Option<(benilla_formats::SpellDisplay, u32)> {
    let name = row.text("name").filter(|n| !n.is_empty())?;
    let school_mask = row.number("school_mask");
    let implicit = row.number("implicit_target");
    let display = benilla_formats::SpellDisplay {
        id: row.id,
        name: name.to_string(),
        icon: row
            .text("icon")
            .filter(|i| !i.is_empty())
            .map(str::to_string),
        description: row
            .text("description")
            .filter(|d| !d.is_empty())
            .map(str::to_string),
        // `SpellVisual.dbc` id (alchemy's essence and standout looks): the cast, impact and
        // aura-state kits resolve from it like a stock spell's; 0 stays a silent spell.
        visual: row.number("visual"),
        school: if school_mask == 0 {
            0
        } else {
            school_mask.trailing_zeros()
        },
        // Targeting (alchemy's aimed throws): `targets` 0x40 with a `radius_index`
        // raises the ground cursor with that circle; `range_index` bounds it.
        targets: row.number("targets"),
        implicit_target_a1: implicit,
        effect_implicit_target_a: [implicit, 0, 0],
        range_index: row.number("range_index"),
        effect_radius_index: [row.number("radius_index"), 0, 0],
        // `melee=1`: the spell's damage floats melee white, not spell gold (the Souls strike is
        // a weapon swing delivered as a spell). The record's bit is the one the colour law
        // reads, `AttributesEx3 & 0x8000`; nothing else reads it on a spell the client never
        // casts.
        attributes_ex3: if row.number("melee") != 0 { 0x8000 } else { 0 },
        // `ranged=1`: drawn as a shot of the caster's ranged weapon, its projectile and its
        // shooting clip borrowed from the weapon (`SpellDisplay::ranged_slot`, `Attributes &
        // 0x2`), and `speed` its flight in yards a second (the Souls shot).
        attributes: if row.number("ranged") != 0 { 0x2 } else { 0 },
        speed: row.number("speed") as f32,
        ..Default::default()
    };
    Some((display, school_mask))
}

fn on_row(In(ev): In<SessionEvent>, world: &mut World) {
    let SessionEvent::Chat(message) = ev else {
        return;
    };
    if !message.is_addon() || !message.text.starts_with(PREFIX) {
        return;
    }
    let Some(row) = parse(&message.text) else {
        warn!("net: RWROW unreadable: {:?}", message.text);
        return;
    };
    if apply(world, &row) {
        debug!(
            "net: RWROW {} {} - applied the server's row",
            row.table, row.id
        );
        world
            .get_resource_or_insert_with(AppliedRows::default)
            .0
            .insert((row.table.clone(), row.id), row);
    } else {
        warn!(
            "net: RWROW {} {} - no store on this client took it (fields {:?})",
            row.table, row.id, row.fields
        );
    }
}

/// Every row applied this session, the newest per table and id. A live patch reloads the spell
/// catalog from `Spell.dbc` (`live_code::Rederive`), which drops server-fed spells; they are
/// applied again on that frame, once the reloaded catalog is in.
#[derive(Resource, Default)]
pub(crate) struct AppliedRows(HashMap<(String, u32), Row>);

fn reapply_after_patch(world: &mut World) {
    let rows: Vec<Row> = match world.get_resource::<AppliedRows>() {
        Some(applied) => applied.0.values().cloned().collect(),
        None => return,
    };
    for row in &rows {
        apply(world, row);
    }
}

/// Register the row handler beside the live-template notices.
pub(crate) fn register(app: &mut App) {
    app.net_handler(SessionEventKind::Chat, on_row);
    crate::live_code::after_rederive(app, reapply_after_patch);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_an_enchant_row_with_spaced_values() {
        let row = parse("RWROW\tspellitemenchantment_dbc\t100600\tname=+5 Haste Rating (H01 test)\tflags=0\tmin_level=0")
            .expect("a row");
        assert_eq!(row.table, "spellitemenchantment_dbc");
        assert_eq!(row.id, 100_600);
        assert_eq!(row.text("name"), Some("+5 Haste Rating (H01 test)"));
        assert_eq!(row.number("flags"), 0);
    }

    #[test]
    fn refuses_what_is_not_a_row() {
        assert_eq!(parse("RWNATIVE\titem_template 810000"), None);
        assert_eq!(parse("RWROW\tspellitemenchantment_dbc\t0\tname=x"), None);
        assert_eq!(parse("RWROW\t\t100600\tname=x"), None);
        assert_eq!(
            parse("RWROW\tspellitemenchantment_dbc\t100600\tbroken"),
            None
        );
    }

    #[test]
    fn a_throw_row_raises_the_ground_cursor() {
        let row = parse(
            "RWROW\tspell_dbc\t858100\tname=Throw Flask\ticon=Interface\\Icons\\INV_Misc_Bomb_08\tschool_mask=1\ttargets=64\timplicit_target=87\trange_index=34\tradius_index=29",
        )
        .expect("a row");
        let (def, school_mask) = spell_display(&row).expect("a display");
        assert_eq!(school_mask, 1);
        assert_eq!(def.range_index, 34);
        assert_eq!(def.effect_radius_index[0], 29);
        assert_eq!(crate::spell::cast_target::cast_target_mask(&def), 0x40);
        assert_eq!(def.visual, 0, "no visual field keeps the spell silent");
    }

    #[test]
    fn a_spell_row_carries_its_visual() {
        let row = parse("RWROW\tspell_dbc\t859900\tname=Blindmind\ticon=Interface\\Icons\\Spell_Shadow_MindSteal\tschool_mask=32\tvisual=1229")
            .expect("a row");
        let (def, school_mask) = spell_display(&row).expect("a display");
        assert_eq!(def.visual, 1229);
        assert_eq!(school_mask, 32);
        assert_eq!(def.school, 5);
        assert!(!def.melee_white_damage(), "a spell's damage floats gold");
    }

    /// The Souls strike is a weapon swing delivered as a spell: `melee=1` floats its damage white.
    #[test]
    fn a_melee_styled_spell_row_floats_white() {
        let row = parse("RWROW\tspell_dbc\t857600\tname=Souls Strike\tmelee=1\tschool_mask=1")
            .expect("a row");
        let (def, _) = spell_display(&row).expect("a display");
        assert!(def.melee_white_damage());
        let plain = parse("RWROW\tspell_dbc\t857600\tname=Souls Strike\tmelee=0\tschool_mask=1")
            .expect("a row");
        assert!(!spell_display(&plain)
            .expect("a display")
            .0
            .melee_white_damage());
    }

    #[test]
    fn an_enchant_row_joins_the_catalog() {
        let mut world = World::new();
        world.insert_resource(crate::items::Enchants(
            benilla_formats::EnchantCatalog::from_rows(
                HashMap::new(),
                HashMap::new(),
                HashMap::new(),
            ),
        ));
        let row = parse(
            "RWROW\tspellitemenchantment_dbc\t100600\tname=+5 Haste Rating\tflags=0\tmin_level=0",
        )
        .expect("a row");
        assert!(apply(&mut world, &row));
        let enchants = world.resource::<crate::items::Enchants>();
        assert_eq!(enchants.0.name(100_600), Some("+5 Haste Rating"));
        assert!(enchants.0.has_row(100_600));
    }

    /// The forge's grade rows raise a mail attachment and an auction row by their own ids, and
    /// the two id spaces stay apart.
    #[test]
    fn craft_grade_rows_raise_mail_and_auction_items() {
        use crate::items::{crafted_quality_by, GradeKey};
        let mut world = World::new();
        let mail = parse("RWROW\tcraft_grade_mail\t914001\tbump=2").expect("a row");
        let auction = parse("RWROW\tcraft_grade_auction\t914002\tbump=1").expect("a row");
        assert!(apply(&mut world, &mail));
        assert!(apply(&mut world, &auction));
        assert_eq!(crafted_quality_by(GradeKey::Mail(914_001), 1), 3);
        assert_eq!(crafted_quality_by(GradeKey::Auction(914_002), 1), 2);
        assert_eq!(
            crafted_quality_by(GradeKey::Auction(914_001), 1),
            1,
            "another id space"
        );
        let forget = parse("RWROW\tcraft_grade_mail\t914001\tbump=0").expect("a row");
        assert!(apply(&mut world, &forget));
        assert_eq!(
            crafted_quality_by(GradeKey::Mail(914_001), 1),
            1,
            "forgotten"
        );
    }

    /// An item's affixes arrive as one row by item guid and become tooltip lines after the item's
    /// own slots; a row with no ids forgets them.
    #[test]
    fn item_affix_rows_name_the_items_extra_enchant_lines() {
        let row = parse("RWROW\titem_affix\t900001\tids=100750,100751,0").expect("a row");
        assert_eq!(row.id, 900_001);
        assert!(apply(&mut World::new(), &row));
        let slots = crate::items::affix_slots(900_001);
        assert_eq!(
            slots.iter().map(|s| (s.0, s.1)).collect::<Vec<_>>(),
            vec![(12, 100_750), (13, 100_751)],
            "the server's order, the zero dropped, after the twelve slots"
        );
        assert!(
            crate::items::affix_slots(900_002).is_empty(),
            "another item has none"
        );
        let forget = parse("RWROW\titem_affix\t900001\tids=").expect("a row");
        assert!(apply(&mut World::new(), &forget));
        assert!(
            crate::items::affix_slots(900_001).is_empty(),
            "the empty list forgets the lines"
        );
    }

    /// An item's server data arrives by item guid: grade, maker and item level bonus; an empty
    /// row still marks the item known.
    #[test]
    fn item_data_rows_carry_the_grade_maker_and_item_level_bonus() {
        let row = parse("RWROW\titem_data\t900011\tgrade=2\tilvl=5\tmaker=Jaina").expect("a row");
        assert_eq!(row.id, 900_011);
        assert!(apply(&mut World::new(), &row));
        let data = crate::items::item_data(900_011).expect("stored");
        assert_eq!(data.grade, 2);
        assert_eq!(data.item_level_bonus, 5);
        assert_eq!(data.maker.as_deref(), Some("Jaina"));
        assert!(crate::items::item_data(900_012).is_none(), "another item");

        let empty = parse("RWROW\titem_data\t900011\tgrade=0\tilvl=0").expect("a row");
        assert!(apply(&mut World::new(), &empty));
        let data = crate::items::item_data(900_011).expect("still known");
        assert_eq!(data.grade, 0);
        assert!(data.maker.is_none());
    }

    /// A weapon's moveset and move picks arrive by item guid and ask the kit to reload.
    #[test]
    fn weapon_traits_rows_name_the_moveset_and_picks() {
        let row =
            parse("RWROW\tweapon_traits\t920011\tmoveset=rapier\tmoves=Light2:Light4\tskill=7")
                .expect("a row");
        crate::weapon_traits::take_changed();
        assert!(apply(&mut World::new(), &row));
        assert!(crate::weapon_traits::take_changed(), "the kit reloads");
        let traits = crate::weapon_traits::traits(920_011).expect("stored");
        assert_eq!(traits.moveset, "rapier");
        assert_eq!(
            traits.moves,
            vec![("Light2".to_string(), "Light4".to_string())]
        );
        assert_eq!(traits.fields["skill"], "7");
    }

    /// The weapon-skill and attunement catalog rows are taken.
    #[test]
    fn weapon_skill_rows_are_taken() {
        let row = parse("RWROW\tweapon_skill\t920031\tname=Gale Cut\tclip=a_gale\tcd=6000\tpose=0")
            .expect("a row");
        assert!(apply(&mut World::new(), &row));
        let info = crate::weapon_skills::skill(920_031).expect("stored");
        assert_eq!((info.name.as_str(), info.cd_ms), ("Gale Cut", 6000));
        let att = parse("RWROW\tweapon_attunement\t920032\tname=Wind\tdesc=Gusts").expect("a row");
        assert!(apply(&mut World::new(), &att));
        assert_eq!(
            crate::weapon_skills::attunement_name(920_032).as_deref(),
            Some("Wind")
        );
    }
}
