//! Live-template notices: the server's `RWNATIVE <table> <entry>` addon whisper says a
//! template row changed while the session runs (integrations/native/rw_native/CONTRACT.md, H01).
//! The stock client has no handler and keeps its WDB cache. Here the notice evicts the record
//! from the ask-once cache the query lane keeps, so the next tooltip or hover asks the server
//! again; the eviction also reaches the persisted `benilla-config/cache` copy on its next save.
//!
//! `RWNATIVE item_template all <epoch>` follows a server-wide change (`refresh_all`, such as the
//! doubled stack sizes): it drops every cached item record. The server also sends it at login, so
//! a client whose saved cache predates the change re-asks too; the epoch the client last obeyed is
//! kept per realm beside the cache files, so the same epoch drops nothing twice.
//!
//! The server announces two DBC-backed tables too (`spell_dbc`, `spellitemenchantment_dbc`).
//! This client reads spell and enchant data from the local `Spell.dbc` and
//! `SpellItemEnchantment.dbc`; their server-fed rows arrive as `RWROW` lines
//! ([`crate::server_rows`]), so their notices are logged and change nothing here.

use std::path::PathBuf;

use benilla_protocol::{SessionEvent, SessionEventKind};
use bevy::prelude::*;

use crate::glue_session::roster::Roster;
use crate::go_templates::GameObjectTemplates;
use crate::item_names::ItemNames;
use crate::items::Items;
use crate::names::NameCache;
use crate::net::NetHandlerApp;
use crate::wdb::{SavedCache, WdbFile};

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

/// What a notice names: one row, or every row of the table as of a server epoch.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Target {
    Entry(u32),
    All { epoch: u32 },
}

/// One parsed notice.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Notice {
    pub(crate) table: Table,
    pub(crate) target: Target,
}

/// Read `prefix TAB message` as the contract sends it. Anything else is not ours: no matching
/// prefix, an unknown table, a missing or non-numeric entry or epoch, trailing words, or 0.
pub(crate) fn parse(text: &str) -> Option<Notice> {
    let (prefix, message) = text.split_once('\t')?;
    if prefix != PREFIX {
        return None;
    }

    let mut words = message.split_whitespace();
    let table = Table::from_name(words.next()?)?;
    let target = match words.next()? {
        "all" => Target::All {
            epoch: words.next()?.parse::<u32>().ok()?,
        },
        entry => Target::Entry(entry.parse::<u32>().ok()?),
    };
    if matches!(target, Target::Entry(0) | Target::All { epoch: 0 }) || words.next().is_some() {
        return None;
    }

    Some(Notice { table, target })
}

/// Drop what the notice names. Returns whether a record was actually forgotten.
///
/// Each store is optional so the same call serves a reader with one cache (a test, a plugin that
/// runs before another) and the live world, where all four exist. Only `item_template` has an
/// `all` form; another table's `all` drops nothing.
pub(crate) fn forget(
    notice: Notice,
    items: Option<&mut Items>,
    item_names: Option<&mut ItemNames>,
    names: Option<&mut NameCache>,
    go_templates: Option<&mut GameObjectTemplates>,
) -> bool {
    match (notice.table, notice.target) {
        (Table::ItemTemplate, Target::Entry(entry)) => {
            let mut forgotten = false;
            if let Some(items) = items {
                forgotten |= items.forget_template(entry);
            }
            if let Some(item_names) = item_names {
                forgotten |= item_names.store_mut().evict(entry);
            }
            forgotten
        }
        (Table::ItemTemplate, Target::All { .. }) => {
            let mut forgotten = false;
            if let Some(items) = items {
                forgotten |= items.store().iter().next().is_some();
                SavedCache::forget(items);
            }
            if let Some(item_names) = item_names {
                forgotten |= item_names.store().iter().next().is_some();
                SavedCache::forget(item_names);
            }
            forgotten
        }
        (Table::CreatureTemplateModel, Target::Entry(entry)) => {
            names.is_some_and(|names| names.creature_store_mut().evict(entry))
        }
        (Table::GameObjectTemplate, Target::Entry(entry)) => {
            go_templates.is_some_and(|go| go.template_store_mut().evict(entry))
        }
        // DBC-backed on this client, or an `all` form the table does not have.
        _ => false,
    }
}

/// `benilla-config/cache/<realm>/rwnative_<table>_epoch.bin`: the last `all` epoch obeyed.
fn epoch_path(roster: Option<&Roster>, table: Table) -> Option<PathBuf> {
    let (realm, _) = crate::ui_macro::identity(roster?)?;
    crate::local_state::template_cache_path(&realm, &format!("rwnative_{}_epoch", table.name()))
}

fn saved_epoch(path: Option<&PathBuf>) -> Option<u32> {
    std::fs::read_to_string(path?).ok()?.trim().parse().ok()
}

fn save_epoch(path: Option<&PathBuf>, epoch: u32) {
    let Some(path) = path else {
        return;
    };
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    if let Err(err) = std::fs::write(path, epoch.to_string()) {
        warn!(
            "net: RWNATIVE could not save epoch to {}: {err}",
            path.display()
        );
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
    roster: Option<Res<Roster>>,
    mut items: Option<ResMut<Items>>,
    mut item_names: Option<ResMut<ItemNames>>,
    mut names: Option<ResMut<NameCache>>,
    mut go_templates: Option<ResMut<GameObjectTemplates>>,
    mut item_file: Option<ResMut<WdbFile<Items>>>,
    mut item_name_file: Option<ResMut<WdbFile<ItemNames>>>,
    mut creature_file: Option<ResMut<WdbFile<NameCache>>>,
    mut go_file: Option<ResMut<WdbFile<GameObjectTemplates>>>,
) {
    let SessionEvent::Chat(message) = ev else {
        return;
    };
    if !message.is_addon() {
        return;
    }
    let Some(notice) = parse(&message.text) else {
        return;
    };

    // An `all` epoch already obeyed (the login repeat) drops nothing.
    let epoch_file = match notice.target {
        Target::All { epoch } => {
            let path = epoch_path(roster.as_deref(), notice.table);
            if saved_epoch(path.as_ref()) == Some(epoch) {
                debug!(
                    "net: RWNATIVE {} all {epoch} - already applied",
                    notice.table.name()
                );
                return;
            }
            Some((path, epoch))
        }
        Target::Entry(_) => None,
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
    if let Some((path, epoch)) = epoch_file {
        save_epoch(path.as_ref(), epoch);
    }

    let what = match notice.target {
        Target::Entry(entry) => entry.to_string(),
        Target::All { epoch } => format!("all {epoch}"),
    };
    match notice.table {
        Table::SpellDbc | Table::SpellItemEnchantmentDbc => info!(
            "net: RWNATIVE {} {what} - DBC-backed here; rows come as RWROW",
            notice.table.name()
        ),
        _ if forgotten => info!(
            "net: RWNATIVE {} {what} - dropped the cached record(s), next use asks again",
            notice.table.name()
        ),
        _ => debug!(
            "net: RWNATIVE {} {what} - nothing cached for it",
            notice.table.name()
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

    fn entry(table: Table, entry: u32) -> Notice {
        Notice {
            table,
            target: Target::Entry(entry),
        }
    }

    #[test]
    fn parses_an_item_notice() {
        assert_eq!(
            parse("RWNATIVE\titem_template 810000"),
            Some(entry(Table::ItemTemplate, 810_000))
        );
    }

    #[test]
    fn parses_a_model_notice() {
        assert_eq!(
            parse("RWNATIVE\tcreature_template_model 820001"),
            Some(entry(Table::CreatureTemplateModel, 820_001))
        );
    }

    #[test]
    fn parses_an_all_notice() {
        assert_eq!(
            parse("RWNATIVE\titem_template all 1764790000"),
            Some(Notice {
                table: Table::ItemTemplate,
                target: Target::All {
                    epoch: 1_764_790_000
                },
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
        assert_eq!(parse("RWNATIVE\titem_template all"), None);
        assert_eq!(parse("RWNATIVE\titem_template all 0"), None);
        assert_eq!(parse("RWNATIVE\titem_template all 5 extra"), None);
    }

    #[test]
    fn an_item_notice_evicts_the_cached_name() {
        let mut names = ItemNames::default();
        names.store_mut().insert(25, "Old Name".to_owned());

        let forgotten = forget(
            entry(Table::ItemTemplate, 25),
            None,
            Some(&mut names),
            None,
            None,
        );

        assert!(forgotten);
        assert!(names.store().get(25).is_none());
    }

    #[test]
    fn an_all_notice_drops_every_cached_name() {
        let mut names = ItemNames::default();
        names.store_mut().insert(25, "Old Name".to_owned());
        names.store_mut().insert(26, "Other".to_owned());

        let all = Notice {
            table: Table::ItemTemplate,
            target: Target::All { epoch: 7 },
        };
        assert!(forget(all, None, Some(&mut names), None, None));
        assert!(names.store().get(25).is_none());
        assert!(names.store().get(26).is_none());
        assert!(!forget(all, None, Some(&mut names), None, None));
    }

    #[test]
    fn an_item_notice_for_an_uncached_entry_is_not_reported_as_evicted() {
        let mut names = ItemNames::default();
        let forgotten = forget(
            entry(Table::ItemTemplate, 999_999),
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
            entry(Table::GameObjectTemplate, 830_001),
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
            entry(Table::SpellDbc, 850_000),
            None,
            Some(&mut names),
            None,
            None,
        );
        assert!(!forgotten);
        assert!(names.store().get(850_000).is_some());
    }
}
