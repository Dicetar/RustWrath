//! 12340 guild bank, rank-permission and event-log replies.
//!
//! Layouts are the pinned AzerothCore writers (`D:/Projects/wow/server/WM_BridgeLab/src/azerothcore`
//! at `5e741c37364f4ec5e3bc2860bcf21f13812fb66d`), `src/server/game/Server/Packets/GuildPackets.cpp`:
//!
//! * `MSG_GUILD_EVENT_LOG_QUERY` reply: `GuildEventLogQueryResults::Write`, `:144-162`
//! * `MSG_GUILD_PERMISSIONS` reply: `GuildPermissionsQueryResults::Write`, `:164-177`
//! * `MSG_GUILD_BANK_MONEY_WITHDRAWN` reply: `GuildBankRemainingWithdrawMoney::Write`, `:272-277`
//! * `SMSG_GUILD_BANK_LIST`: `GuildBankQueryResults::Write`, `:285-327`
//! * `MSG_GUILD_BANK_LOG_QUERY` reply: `GuildBankLogQueryResults::Write`, `:385-422`
//! * `MSG_QUERY_GUILD_BANK_TEXT` reply: `GuildBankTextQueryResult::Write`, `:424-430`
//!
//! Limits and log types are `src/server/game/Guilds/Guild.h:42-46`, `:195-216`; the log rows'
//! time words are seconds before now (`Guild.cpp:209`, `:243`). This module owns no state.

use super::{bounded_count, Reader};
use anyhow::Result;

/// `GUILD_BANK_MAX_TABS` (`Guild.h:42`).
pub const GUILD_BANK_MAX_TABS: usize = 6;
/// `GUILD_BANK_MAX_SLOTS` (`Guild.h:43`): the most item rows one tab update can carry.
pub const GUILD_BANK_MAX_SLOTS: usize = 98;
/// `MAX_GEM_SOCKETS` (`Item.h:188`, `ItemTemplate.h:614`).
pub const MAX_GEM_SOCKETS: usize = 3;

const GUILD_EVENT_LOG_JOIN_GUILD: u8 = 2;
const GUILD_EVENT_LOG_PROMOTE_PLAYER: u8 = 3;
const GUILD_EVENT_LOG_DEMOTE_PLAYER: u8 = 4;
const GUILD_EVENT_LOG_LEAVE_GUILD: u8 = 6;

const GUILD_BANK_LOG_DEPOSIT_ITEM: u8 = 1;
const GUILD_BANK_LOG_WITHDRAW_ITEM: u8 = 2;
const GUILD_BANK_LOG_MOVE_ITEM: u8 = 3;
const GUILD_BANK_LOG_MOVE_ITEM2: u8 = 7;

/// One guild event-log row: `u8 kind, u64 player`, a `u64 other` unless the kind is a join or a
/// leave, a `u8 rank` only for a promotion or demotion, then `u32 seconds_ago`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GuildEventLogEntry {
    /// `GuildEventLogTypes` (`Guild.h:208-216`).
    pub kind: u8,
    pub player: u64,
    pub other: Option<u64>,
    pub rank: Option<u8>,
    pub seconds_ago: u32,
}

/// The `MSG_GUILD_EVENT_LOG_QUERY` reply: `u8 count`, then `count` [`GuildEventLogEntry`] rows.
pub fn read_event_log(body: &[u8]) -> Result<Vec<GuildEventLogEntry>> {
    let mut r = Reader::new(body);
    let count = usize::from(r.u8()?);
    let mut entries = Vec::with_capacity(count);
    for _ in 0..count {
        let kind = r.u8()?;
        let player = r.u64()?;
        let other = if kind != GUILD_EVENT_LOG_JOIN_GUILD && kind != GUILD_EVENT_LOG_LEAVE_GUILD {
            Some(r.u64()?)
        } else {
            None
        };
        let rank =
            if kind == GUILD_EVENT_LOG_PROMOTE_PLAYER || kind == GUILD_EVENT_LOG_DEMOTE_PLAYER {
                Some(r.u8()?)
            } else {
                None
            };
        entries.push(GuildEventLogEntry {
            kind,
            player,
            other,
            rank,
            seconds_ago: r.u32()?,
        });
    }
    r.finish()?;
    Ok(entries)
}

/// GuildBankActivate::Read starts with an unpacked GUID.
pub fn activate(guid: u64, full: bool) -> Vec<u8> {
    let mut body = guid.to_le_bytes().to_vec();
    body.push(u8::from(full));
    body
}

pub fn query_tab(guid: u64, tab: u8, full: bool) -> Vec<u8> {
    let mut body = guid.to_le_bytes().to_vec();
    body.extend([tab, u8::from(full)]);
    body
}

/// `MSG_GUILD_BANK_LOG_QUERY` (`GuildBankLogQuery::Read`): `u8 tab`; the money log is tab
/// [`GUILD_BANK_MAX_TABS`].
pub fn query_log(tab: u8) -> Vec<u8> {
    vec![tab]
}

/// `MSG_QUERY_GUILD_BANK_TEXT` (`GuildBankTextQuery::Read`): `u8 tab`.
pub fn query_text(tab: u8) -> Vec<u8> {
    vec![tab]
}

/// `CMSG_SET_GUILD_BANK_TEXT` (`GuildBankSetTabText::Read`): `u8 tab, cstring text`.
pub fn set_text(tab: u8, text: &str) -> Vec<u8> {
    let mut body = vec![tab];
    body.extend_from_slice(text.as_bytes());
    body.push(0);
    body
}

/// One bank tab's rights for a rank.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GuildTabPermission {
    /// `GuildBankRights` bits (`Guild.h`).
    pub flags: i32,
    /// Item withdrawals left today.
    pub withdraw_item_limit: i32,
}

/// The `MSG_GUILD_PERMISSIONS` reply: `u32 rank, i32 rights, i32 gold_limit, i8 purchased_tabs`,
/// then exactly [`GUILD_BANK_MAX_TABS`] rows of `i32 flags, i32 withdraw_item_limit`.
///
/// The writer iterates the fixed `std::array<…, GUILD_BANK_MAX_TABS>`, not `purchased_tabs`, so
/// every reply carries all six rows whatever the tab count says.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct GuildPermissions {
    pub rank_id: u32,
    /// `GuildRankRights` bits.
    pub rights: i32,
    /// Gold left to withdraw today, in copper.
    pub withdraw_gold_limit: i32,
    pub purchased_tabs: i8,
    pub tabs: [GuildTabPermission; GUILD_BANK_MAX_TABS],
}

pub fn read_permissions(body: &[u8]) -> Result<GuildPermissions> {
    let mut r = Reader::new(body);
    let rank_id = r.u32()?;
    let rights = r.i32()?;
    let withdraw_gold_limit = r.i32()?;
    let purchased_tabs = r.u8()? as i8;
    let mut tabs = [GuildTabPermission::default(); GUILD_BANK_MAX_TABS];
    for tab in &mut tabs {
        *tab = GuildTabPermission {
            flags: r.i32()?,
            withdraw_item_limit: r.i32()?,
        };
    }
    r.finish()?;
    Ok(GuildPermissions {
        rank_id,
        rights,
        withdraw_gold_limit,
        purchased_tabs,
        tabs,
    })
}

/// The `MSG_GUILD_BANK_MONEY_WITHDRAWN` reply: one `i32`, the copper the player may still
/// withdraw today.
pub fn read_money_withdrawn(body: &[u8]) -> Result<i32> {
    let mut r = Reader::new(body);
    let remaining = r.i32()?;
    r.finish()?;
    Ok(remaining)
}

/// A purchased tab's name and icon, sent only in a full update of tab 0.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankTabInfo {
    pub name: String,
    pub icon: String,
}

/// The fields an occupied slot adds after its item id.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankItemDetail {
    pub flags: i32,
    pub random_property_id: i32,
    /// Sent only when `random_property_id` is non-zero.
    pub random_property_seed: Option<i32>,
    pub count: i32,
    pub enchant_id: i32,
    pub charges: u8,
    /// `(socket index, enchant id)` pairs.
    pub sockets: Vec<(u8, i32)>,
}

/// One slot row: `u8 slot, u32 item_id`, then [`GuildBankItemDetail`] when the item id is
/// non-zero. An item id of 0 empties the slot.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankItem {
    pub slot: u8,
    pub item_id: u32,
    pub detail: Option<GuildBankItemDetail>,
}

/// `SMSG_GUILD_BANK_LIST` (`0x3E8`): `u64 money, u8 tab, i32 withdrawals_remaining,
/// u8 full_update`, the tab list (`u8 count`, then `cstring name, cstring icon` each) only when
/// `tab` is 0 and `full_update` is set, then `u8 item_count` [`GuildBankItem`] rows.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankList {
    pub money: u64,
    pub tab: u8,
    pub withdrawals_remaining: i32,
    pub full_update: bool,
    pub tabs: Option<Vec<GuildBankTabInfo>>,
    pub items: Vec<GuildBankItem>,
}

pub fn read_bank_list(body: &[u8]) -> Result<GuildBankList> {
    let mut r = Reader::new(body);
    let money = r.u64()?;
    let tab = r.u8()?;
    let withdrawals_remaining = r.i32()?;
    let full_update = r.u8()? != 0;
    let tabs = if tab == 0 && full_update {
        let count = bounded_count(
            usize::from(r.u8()?),
            GUILD_BANK_MAX_TABS,
            "guild bank tab count",
        )?;
        let mut tabs = Vec::with_capacity(count);
        for _ in 0..count {
            tabs.push(GuildBankTabInfo {
                name: r.cstring()?,
                icon: r.cstring()?,
            });
        }
        Some(tabs)
    } else {
        None
    };
    let item_count = bounded_count(
        usize::from(r.u8()?),
        GUILD_BANK_MAX_SLOTS,
        "guild bank item count",
    )?;
    let mut items = Vec::with_capacity(item_count);
    for _ in 0..item_count {
        let slot = r.u8()?;
        let item_id = r.u32()?;
        let detail = if item_id != 0 {
            let flags = r.i32()?;
            let random_property_id = r.i32()?;
            let random_property_seed = if random_property_id != 0 {
                Some(r.i32()?)
            } else {
                None
            };
            let count = r.i32()?;
            let enchant_id = r.i32()?;
            let charges = r.u8()?;
            let socket_count = bounded_count(
                usize::from(r.u8()?),
                MAX_GEM_SOCKETS,
                "guild bank item socket count",
            )?;
            let mut sockets = Vec::with_capacity(socket_count);
            for _ in 0..socket_count {
                sockets.push((r.u8()?, r.i32()?));
            }
            Some(GuildBankItemDetail {
                flags,
                random_property_id,
                random_property_seed,
                count,
                enchant_id,
                charges,
                sockets,
            })
        } else {
            None
        };
        items.push(GuildBankItem {
            slot,
            item_id,
            detail,
        });
    }
    r.finish()?;
    Ok(GuildBankList {
        money,
        tab,
        withdrawals_remaining,
        full_update,
        tabs,
        items,
    })
}

/// What a bank-log row moved.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GuildBankLogDetail {
    /// Deposit or withdrawal of an item: `u32 item_id, u32 count`.
    Item { item_id: u32, count: u32 },
    /// An item moved between tabs: `u32 item_id, u32 count, u8 other_tab`.
    Move {
        item_id: u32,
        count: u32,
        other_tab: u8,
    },
    /// Every other kind (money deposit, withdrawal, repair, tab purchase): `u32 copper`.
    Money(u32),
}

/// One bank-log row: `i8 kind, u64 player`, the [`GuildBankLogDetail`] its kind selects, then
/// `u32 seconds_ago`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GuildBankLogEntry {
    /// `GuildBankEventLogTypes` (`Guild.h:195-206`).
    pub kind: u8,
    pub player: u64,
    pub detail: GuildBankLogDetail,
    pub seconds_ago: u32,
}

/// The `MSG_GUILD_BANK_LOG_QUERY` reply: `u8 tab, u8 count`, then `count` [`GuildBankLogEntry`]
/// rows. The money log answers under tab [`GUILD_BANK_MAX_TABS`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankLog {
    pub tab: u8,
    pub entries: Vec<GuildBankLogEntry>,
}

pub fn read_bank_log(body: &[u8]) -> Result<GuildBankLog> {
    let mut r = Reader::new(body);
    let tab = r.u8()?;
    let count = usize::from(r.u8()?);
    let mut entries = Vec::with_capacity(count);
    for _ in 0..count {
        let kind = r.u8()?;
        let player = r.u64()?;
        let detail = match kind {
            GUILD_BANK_LOG_DEPOSIT_ITEM | GUILD_BANK_LOG_WITHDRAW_ITEM => {
                GuildBankLogDetail::Item {
                    item_id: r.u32()?,
                    count: r.u32()?,
                }
            }
            GUILD_BANK_LOG_MOVE_ITEM | GUILD_BANK_LOG_MOVE_ITEM2 => GuildBankLogDetail::Move {
                item_id: r.u32()?,
                count: r.u32()?,
                other_tab: r.u8()?,
            },
            _ => GuildBankLogDetail::Money(r.u32()?),
        };
        entries.push(GuildBankLogEntry {
            kind,
            player,
            detail,
            seconds_ago: r.u32()?,
        });
    }
    r.finish()?;
    Ok(GuildBankLog { tab, entries })
}

/// The `MSG_QUERY_GUILD_BANK_TEXT` reply: `u8 tab, cstring text`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GuildBankText {
    pub tab: u8,
    pub text: String,
}

pub fn read_bank_text(body: &[u8]) -> Result<GuildBankText> {
    let mut r = Reader::new(body);
    let text = GuildBankText {
        tab: r.u8()?,
        text: r.cstring()?,
    };
    r.finish()?;
    Ok(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn permissions_always_carry_six_tab_rows() {
        let mut body = Vec::new();
        body.extend_from_slice(&2u32.to_le_bytes()); // rank
        body.extend_from_slice(&0x41i32.to_le_bytes()); // rights
        body.extend_from_slice(&5000i32.to_le_bytes()); // gold limit
        body.push(1); // one purchased tab
        for tab in 0..GUILD_BANK_MAX_TABS as i32 {
            body.extend_from_slice(&(tab + 1).to_le_bytes());
            body.extend_from_slice(&(tab * 10).to_le_bytes());
        }
        let permissions = read_permissions(&body).unwrap();
        assert_eq!(permissions.purchased_tabs, 1);
        assert_eq!(
            permissions.tabs[5],
            GuildTabPermission {
                flags: 6,
                withdraw_item_limit: 50
            }
        );
        // A body sized by the purchased-tab count is one the writer never sends.
        body.truncate(13 + 8);
        assert!(read_permissions(&body).is_err());
    }

    /// `Packet_MSG_GUILD_EVENT_LOG_QUERY` (`GuildInfo.cpp:126`): a join or quit row has no second
    /// player, and only a promotion or demotion carries the rank byte.
    #[test]
    fn event_log_rows_carry_the_second_player_and_rank_by_kind() {
        let mut body = vec![2]; // two rows
        body.push(GUILD_EVENT_LOG_JOIN_GUILD);
        body.extend_from_slice(&7u64.to_le_bytes());
        body.extend_from_slice(&60u32.to_le_bytes());
        body.push(GUILD_EVENT_LOG_PROMOTE_PLAYER);
        body.extend_from_slice(&8u64.to_le_bytes());
        body.extend_from_slice(&7u64.to_le_bytes());
        body.push(1); // the new rank
        body.extend_from_slice(&30u32.to_le_bytes());
        assert_eq!(
            read_event_log(&body).unwrap(),
            vec![
                GuildEventLogEntry {
                    kind: 2,
                    player: 7,
                    other: None,
                    rank: None,
                    seconds_ago: 60
                },
                GuildEventLogEntry {
                    kind: 3,
                    player: 8,
                    other: Some(7),
                    rank: Some(1),
                    seconds_ago: 30
                }
            ]
        );
        body.pop();
        assert!(read_event_log(&body).is_err());
    }

    #[test]
    fn the_tab_list_rides_only_on_a_full_update_of_tab_zero() {
        let mut head = Vec::new();
        head.extend_from_slice(&100u64.to_le_bytes());
        head.push(0); // tab 0
        head.extend_from_slice(&(-1i32).to_le_bytes());
        head.push(1); // full update
        head.push(1); // one tab
        head.extend_from_slice(b"Main\0INV_Misc_Bag\0");
        head.push(2); // two slots
        head.push(4); // slot 4 emptied
        head.extend_from_slice(&0u32.to_le_bytes());
        head.push(5); // slot 5 holds a stack of 20
        head.extend_from_slice(&2589u32.to_le_bytes());
        head.extend_from_slice(&0i32.to_le_bytes()); // flags
        head.extend_from_slice(&0i32.to_le_bytes()); // no random property, so no seed
        head.extend_from_slice(&20i32.to_le_bytes());
        head.extend_from_slice(&0i32.to_le_bytes());
        head.push(0); // charges
        head.push(0); // no sockets
        let list = read_bank_list(&head).unwrap();
        assert_eq!(
            list.tabs,
            Some(vec![GuildBankTabInfo {
                name: "Main".into(),
                icon: "INV_Misc_Bag".into()
            }])
        );
        assert_eq!(list.items[0].detail, None);
        assert_eq!(list.items[1].detail.as_ref().map(|d| d.count), Some(20));
    }

    /// The three new client sends and the two replies the Log tab and the tab-text box read
    /// (`GuildBankFrame.cpp:446`, `:530`; `GuildBankFrame_Scripts.cpp:713`).
    #[test]
    fn the_log_and_text_layouts_match_their_client_readers() {
        assert_eq!(query_log(6), vec![6]);
        assert_eq!(query_text(2), vec![2]);
        assert_eq!(set_text(1, "hello"), b"\x01hello\0".to_vec());

        let mut body = vec![4]; // tab
        body.push(2); // two rows
        body.push(1); // deposit
        body.extend_from_slice(&7u64.to_le_bytes());
        body.extend_from_slice(&2589u32.to_le_bytes());
        body.extend_from_slice(&20u32.to_le_bytes());
        body.extend_from_slice(&90u32.to_le_bytes());
        body.push(7); // a move
        body.extend_from_slice(&8u64.to_le_bytes());
        body.extend_from_slice(&2590u32.to_le_bytes());
        body.extend_from_slice(&1u32.to_le_bytes());
        body.push(5);
        body.extend_from_slice(&30u32.to_le_bytes());
        let log = read_bank_log(&body).unwrap();
        assert_eq!(
            log,
            GuildBankLog {
                tab: 4,
                entries: vec![
                    GuildBankLogEntry {
                        kind: 1,
                        player: 7,
                        detail: GuildBankLogDetail::Item {
                            item_id: 2589,
                            count: 20
                        },
                        seconds_ago: 90
                    },
                    GuildBankLogEntry {
                        kind: 7,
                        player: 8,
                        detail: GuildBankLogDetail::Move {
                            item_id: 2590,
                            count: 1,
                            other_tab: 5
                        },
                        seconds_ago: 30
                    }
                ]
            }
        );

        let text = read_bank_text(b"\x02a tab note\0").unwrap();
        assert_eq!(
            text,
            GuildBankText {
                tab: 2,
                text: "a tab note".into()
            }
        );
    }
}
