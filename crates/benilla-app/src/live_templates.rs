//! Live-template notices: the server's `RWNATIVE <table> <entry>` addon whisper says a
//! template row changed while the session runs (integrations/native/rw_native/CONTRACT.md, H01).
//! The stock client has no handler and keeps its WDB cache. Here the notice evicts the record
//! from the ask-once cache the query lane keeps, so the next tooltip or hover asks the server
//! again; the eviction also reaches the persisted `benilla-config/cache` copy on its next save.
//!
//! The server announces two DBC-backed tables too (`spell_dbc`, `spellitemenchantment_dbc`).
//! This client reads spell and enchant data from the local `Spell.dbc` and
//! `SpellItemEnchantment.dbc` only; it has no server-fed row for them yet, so their notices are
//! logged and change nothing. H01-05/H01-06's client half has to ship the row before a live spell
//! or enchant can be shown.

use benilla_protocol::{SessionEvent, SessionEventKind};
use bevy::prelude::*;

use crate::go_templates::GameObjectTemplates;
use crate::item_names::ItemNames;
use crate::items::Items;
use crate::names::NameCache;
use crate::net::NetHandlerApp;
use crate::wdb::WdbFile;

/// The addon prefix the live-template contract fixes.
pub(crate) const PREFIX: &str = "RWNATIVE";

/// The five table names the server can announce.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Table {
    ItemTemplate,
    GameObjectTemplate,
    CreatureTemplateModel,
    SpellDbc,
    SpellItemEnchantmentDbc,
}

impl Table {
    fn from_name(name: &str) -> Option<Self> {
        Some(match name {
            "item_template" => Self::ItemTemplate,
            "gameobject_template" => Self::GameObjectTemplate,
            "creature_template_model" => Self::CreatureTemplateModel,
            "spell_dbc" => Self::SpellDbc,
            "spellitemenchantment_dbc" => Self::SpellItemEnchantmentDbc,
            _ => return None,
        })
    }

    pub(crate) fn name(self) -> &'static str {
        match self {
            Self::ItemTemplate => "item_template",
            Self::GameObjectTemplate => "gameobject_template",
            Self::CreatureTemplateModel => "creature_template_model",
            Self::SpellDbc => "spell_dbc",
            Self::SpellItemEnchantmentDbc => "spellitemenchantment_dbc",
        }
    }
}

/// One parsed notice.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Notice {
    pub(crate) table: Table,
    pub(crate) entry: u32,
}

/// Read `prefix TAB message` as the contract sends it. Anything else is not ours: no matching
/// prefix, an unknown table, a missing or non-numeric entry, trailing words, or entry 0.
pub(crate) fn parse(text: &str) -> Option<Notice> {
    let (prefix, message) = text.split_once('\t')?;
    if prefix != PREFIX {
        return None;
    }

    let mut words = message.split_whitespace();
    let table = Table::from_name(words.next()?)?;
    let entry = words.next()?.parse::<u32>().ok()?;
    if entry == 0 || words.next().is_some() {
        return None;
    }

    Some(Notice { table, entry })
}

/// The addon prefix of a server-sent enchant row (H01-06's client half).
pub(crate) const ENCHANT_PREFIX: &str = "RWENCH";

/// One `SpellItemEnchantment` row the server sends because this client's DBC lacks it: a
/// live-inserted enchant, or one of the server-only bands it sends at login.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct EnchantRow {
    pub(crate) id: u32,
    pub(crate) flags: u32,
    pub(crate) min_level: u32,
    pub(crate) name: String,
}

/// Read `RWENCH TAB <id> <flags> <min level> <name...>`; the name is the rest of the line and
/// may hold spaces. Anything else is not ours.
pub(crate) fn parse_enchant_row(text: &str) -> Option<EnchantRow> {
    let (prefix, message) = text.split_once('\t')?;
    if prefix != ENCHANT_PREFIX {
        return None;
    }
    let mut fields = message.splitn(4, ' ');
    let id = fields.next()?.parse::<u32>().ok()?;
    let flags = fields.next()?.parse::<u32>().ok()?;
    let min_level = fields.next()?.parse::<u32>().ok()?;
    let name = fields.next()?.to_string();
    if id == 0 || name.is_empty() {
        return None;
    }
    Some(EnchantRow {
        id,
        flags,
        min_level,
        name,
    })
}

/// Drop what the notice names. Returns whether a record was actually forgotten.
///
/// Each store is optional so the same call serves a reader with one cache (a test, a plugin that
/// runs before another) and the live world, where all four exist.
pub(crate) fn forget(
    notice: Notice,
    items: Option<&mut Items>,
    item_names: Option<&mut ItemNames>,
    names: Option<&mut NameCache>,
    go_templates: Option<&mut GameObjectTemplates>,
) -> bool {
    match notice.table {
        Table::ItemTemplate => {
            let mut forgotten = false;
            if let Some(items) = items {
                forgotten |= items.forget_template(notice.entry);
            }
            if let Some(item_names) = item_names {
                forgotten |= item_names.store_mut().evict(notice.entry);
            }
            forgotten
        }
        Table::CreatureTemplateModel => {
            names.is_some_and(|names| names.creature_store_mut().evict(notice.entry))
        }
        Table::GameObjectTemplate => {
            go_templates.is_some_and(|go| go.template_store_mut().evict(notice.entry))
        }
        // DBC-backed on this client: nothing cached the server can replace yet.
        Table::SpellDbc | Table::SpellItemEnchantmentDbc => false,
    }
}

/// Mark a store's file for the next save tick, whichever store the table owns.
fn write_soon<T>(file: Option<&mut WdbFile<T>>) {
    if let Some(file) = file {
        file.write_soon();
    }
}

// One optional resource per store plus the event: the handler reads only the ones the app
// registered, so a test app and the live client share it. Clippy's arity lint is about the
// resource count, not about a long argument list in the usual sense.
#[allow(clippy::too_many_arguments)]
fn on_notice(
    In(ev): In<SessionEvent>,
    mut items: Option<ResMut<Items>>,
    mut item_names: Option<ResMut<ItemNames>>,
    mut names: Option<ResMut<NameCache>>,
    mut go_templates: Option<ResMut<GameObjectTemplates>>,
    mut item_file: Option<ResMut<WdbFile<Items>>>,
    mut item_name_file: Option<ResMut<WdbFile<ItemNames>>>,
    mut creature_file: Option<ResMut<WdbFile<NameCache>>>,
    mut go_file: Option<ResMut<WdbFile<GameObjectTemplates>>>,
    mut enchants: Option<ResMut<crate::items::Enchants>>,
) {
    let SessionEvent::Chat(message) = ev else {
        return;
    };
    if !message.is_addon() {
        return;
    }
    // A server-sent enchant row joins the catalog; the tooltip feed re-pushes the names when the
    // catalog changes, so the enchant's line shows on the next tooltip.
    if let Some(row) = parse_enchant_row(&message.text) {
        if let Some(enchants) = enchants.as_deref_mut() {
            info!("net: RWENCH {} - enchant row from the server: {}", row.id, row.name);
            enchants.0.insert_row(row.id, row.name, row.flags, row.min_level);
        }
        return;
    }
    let Some(notice) = parse(&message.text) else {
        return;
    };

    let forgotten = forget(
        notice,
        items.as_deref_mut(),
        item_names.as_deref_mut(),
        names.as_deref_mut(),
        go_templates.as_deref_mut(),
    );

    // The record is gone from memory; put the file's own copy away now, before a crash or a
    // relog can load it again (the store's debounce would otherwise wait ten seconds).
    if forgotten {
        match notice.table {
            Table::ItemTemplate => {
                write_soon(item_file.as_deref_mut());
                write_soon(item_name_file.as_deref_mut());
            }
            Table::CreatureTemplateModel => write_soon(creature_file.as_deref_mut()),
            Table::GameObjectTemplate => write_soon(go_file.as_deref_mut()),
            Table::SpellDbc | Table::SpellItemEnchantmentDbc => {}
        }
    }

    match notice.table {
        Table::SpellDbc | Table::SpellItemEnchantmentDbc => info!(
            "net: RWNATIVE {} {} - this client has no server-fed {} row yet",
            notice.table.name(),
            notice.entry,
            notice.table.name()
        ),
        _ if forgotten => info!(
            "net: RWNATIVE {} {} - dropped the cached record, next use asks again",
            notice.table.name(),
            notice.entry
        ),
        _ => debug!(
            "net: RWNATIVE {} {} - nothing cached for it",
            notice.table.name(),
            notice.entry
        ),
    }
}

/// Register the notice handler beside the chat window's own line handler.
pub(crate) fn register(app: &mut App) {
    app.net_handler(SessionEventKind::Chat, on_notice);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_a_server_enchant_row_with_a_spaced_name() {
        assert_eq!(
            parse_enchant_row("RWENCH\t100600 0 0 +5 Haste Rating (H01 test)"),
            Some(EnchantRow {
                id: 100_600,
                flags: 0,
                min_level: 0,
                name: "+5 Haste Rating (H01 test)".to_string()
            })
        );
        assert_eq!(parse_enchant_row("RWNATIVE\t100600 0 0 x"), None);
        assert_eq!(parse_enchant_row("RWENCH\t0 0 0 x"), None);
        assert_eq!(parse_enchant_row("RWENCH\t100600 0 0"), None);
    }

    #[test]
    fn parses_an_item_notice() {
        assert_eq!(
            parse("RWNATIVE\titem_template 810000"),
            Some(Notice {
                table: Table::ItemTemplate,
                entry: 810_000
            })
        );
    }

    #[test]
    fn parses_a_model_notice() {
        assert_eq!(
            parse("RWNATIVE\tcreature_template_model 820001"),
            Some(Notice {
                table: Table::CreatureTemplateModel,
                entry: 820_001
            })
        );
    }

    #[test]
    fn rejects_another_prefix() {
        assert_eq!(parse("RWSOULS\titem_template 810000"), None);
        assert_eq!(parse("item_template 810000"), None);
    }

    #[test]
    fn rejects_a_malformed_message() {
        assert_eq!(parse("RWNATIVE\t"), None);
        assert_eq!(parse("RWNATIVE\titem_template"), None);
        assert_eq!(parse("RWNATIVE\titem_template nope"), None);
        assert_eq!(parse("RWNATIVE\titem_template 0"), None);
        assert_eq!(parse("RWNATIVE\titem_template 810000 extra"), None);
        assert_eq!(parse("RWNATIVE\tnot_a_table 1"), None);
    }

    #[test]
    fn an_item_notice_evicts_the_cached_name() {
        let mut names = ItemNames::default();
        names.store_mut().insert(25, "Old Name".to_owned());

        let forgotten = forget(
            Notice {
                table: Table::ItemTemplate,
                entry: 25,
            },
            None,
            Some(&mut names),
            None,
            None,
        );

        assert!(forgotten);
        assert!(names.store().get(25).is_none());
    }

    #[test]
    fn an_item_notice_for_an_uncached_entry_is_not_reported_as_evicted() {
        let mut names = ItemNames::default();
        let forgotten = forget(
            Notice {
                table: Table::ItemTemplate,
                entry: 999_999,
            },
            None,
            Some(&mut names),
            None,
            None,
        );
        assert!(!forgotten);
    }

    #[test]
    fn a_game_object_notice_evicts_the_template() {
        let mut go = GameObjectTemplates::default();
        go.insert(830_001, 0, "Old Door".to_owned(), &[0; 24]);

        let forgotten = forget(
            Notice {
                table: Table::GameObjectTemplate,
                entry: 830_001,
            },
            None,
            None,
            None,
            Some(&mut go),
        );

        assert!(forgotten);
        assert!(go.template_store().get(830_001).is_none());
    }

    #[test]
    fn a_dbc_notice_evicts_nothing() {
        let mut names = ItemNames::default();
        names.store_mut().insert(850_000, "Old".to_owned());
        let forgotten = forget(
            Notice {
                table: Table::SpellDbc,
                entry: 850_000,
            },
            None,
            Some(&mut names),
            None,
            None,
        );
        assert!(!forgotten);
        assert!(names.store().get(850_000).is_some());
    }
}
