//! GuildBankFrame.cpp: the active vault is committed by its first list reply. The guild event
//! log (`GuildInfo.cpp:126`) rides the same owner but outlives the vault: the guild frame reads
//! it with no banker open.
use benilla_protocol_wrath::{gameplay::guild_bank as wire, opcode};
use benilla_ui::script::{
    BankAction, BankLogEntry, BankPermissions, BankSnapshot, GuildEventRow, RankBankRights,
};
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq)]
pub enum BankPacket {
    List(Box<wire::GuildBankList>),
    Permissions(Box<wire::GuildPermissions>),
    Money(i32),
    Log(Box<wire::GuildBankLog>),
    Text(Box<wire::GuildBankText>),
    /// The `MSG_GUILD_EVENT_LOG_QUERY` reply's rows.
    EventLog(Vec<wire::GuildEventLogEntry>),
}

#[derive(Default, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Revisions {
    pub frame: u64,
    pub tabs: u64,
    pub slots: u64,
    pub money: u64,
    pub allowance: u64,
    pub permissions: u64,
    /// Any tab's log rows changed: `GUILDBANKLOG_UPDATE` carries no tab.
    pub logs: u64,
    /// Per tab, a text reply changed: `GUILDBANK_UPDATE_TEXT` names its tab.
    pub text: [u64; 6],
    /// An event-log reply landed (every reply, as the reference re-reads the rows each time).
    pub events: u64,
    /// The event log was dropped without a reply: the rows change, but nothing signals.
    pub event_resets: u64,
}

#[derive(Default)]
pub(crate) struct GuildBank {
    pending: Option<u64>,
    pub snapshot: BankSnapshot,
    pub slots: [BTreeMap<u8, wire::GuildBankItem>; 6],
    loaded: [bool; 6],
    pub revisions: Revisions,
    /// `CGGuildInfo::m_eventLog`: the last event-log reply, at most 100 rows. Closing the vault
    /// keeps it; a session end or world transfer drops it.
    pub events: Vec<GuildEventRow>,
}

/// The last roster's ranks, [`RANK_WORDS`] words each, and how many rosters have come.
const RANK_RIGHTS: &str = "guild.rank_bank_rights";
const RANK_ROSTERS: &str = "guild.rank_bank_rosters";
/// A rank's words: copper a day, six tabs' rights, six tabs' stacks a day.
const RANK_WORDS: usize = 13;

/// Keep the bank half of a roster's ranks (`Packet_SMSG_GUILD_ROSTER`, at most ten): the guild
/// control window shows and saves it whole.
pub(crate) fn note_rank_rights(ranks: &[benilla_protocol_wrath::gameplay::social::GuildRankWire]) {
    let words: Vec<u32> = ranks
        .iter()
        .take(10)
        .flat_map(|rank| {
            std::iter::once(rank.gold_limit_per_day)
                .chain(rank.bank_tab_flags)
                .chain(rank.bank_tab_withdraw_limits)
        })
        .collect();
    crate::live::set_var(RANK_RIGHTS, words);
    crate::live::with_var(RANK_ROSTERS, |count: &mut u64| *count += 1);
}

/// The roster count the kept rights came with, 0 for none.
pub(crate) fn rank_rosters() -> u64 {
    crate::live::var(RANK_ROSTERS, 0)
}

/// The kept rights by rank.
pub(crate) fn rank_rights() -> Vec<RankBankRights> {
    crate::live::with_var(RANK_RIGHTS, |words: &mut Vec<u32>| {
        words
            .chunks_exact(RANK_WORDS)
            .map(|rank| RankBankRights {
                money: rank[0] as i32,
                rights: std::array::from_fn(|tab| rank[1 + tab]),
                stacks: std::array::from_fn(|tab| rank[7 + tab] as i32),
            })
            .collect()
    })
}

impl GuildBank {
    /// A session end or world transfer: the vault and the event log both go.
    pub fn clear(&mut self) {
        self.close_vault();
        if !self.events.is_empty() {
            self.events.clear();
            self.revisions.event_resets += 1;
        }
    }

    /// The vault's own state; the guild event log is not the vault's and stays.
    fn close_vault(&mut self) {
        let events = std::mem::take(&mut self.events);
        let mut revisions = self.revisions;
        if self.snapshot.banker.is_some() {
            revisions.frame += 1;
        }
        if self.snapshot.permissions.is_some() {
            revisions.permissions += 1;
        }
        if !self.snapshot.tabs.is_empty() {
            revisions.tabs += 1;
        }
        if self.snapshot.withdraw_money != 0 {
            revisions.allowance += 1;
        }
        if self.snapshot.logs.iter().any(|tab| !tab.is_empty()) {
            revisions.logs += 1;
        }
        for (tab, text) in self.snapshot.texts.iter().enumerate() {
            if !text.is_empty() {
                revisions.text[tab] += 1;
            }
        }
        *self = Self {
            revisions,
            events,
            ..Self::default()
        };
    }

    pub fn request(&mut self, action: BankAction) -> Option<(u32, Vec<u8>)> {
        match action {
            BankAction::Activate(guid) if guid != 0 && self.snapshot.banker != Some(guid) => {
                self.pending = Some(guid);
                Some((
                    opcode::CMSG_GUILD_BANKER_ACTIVATE,
                    wire::activate(guid, !self.loaded[0]),
                ))
            }
            BankAction::Query { banker, tab } if self.snapshot.banker == Some(banker) => {
                let full = !*self.loaded.get(usize::from(tab))?;
                Some((
                    opcode::CMSG_GUILD_BANK_QUERY_TAB,
                    wire::query_tab(banker, tab, full),
                ))
            }
            BankAction::Permissions => {
                Some((u32::from(opcode::MSG_GUILD_PERMISSIONS_SERVER), vec![]))
            }
            BankAction::WithdrawMoney => Some((
                u32::from(opcode::MSG_GUILD_BANK_MONEY_WITHDRAWN_SERVER),
                vec![],
            )),
            BankAction::QueryLog { tab } if self.snapshot.banker.is_some() => Some((
                u32::from(opcode::MSG_GUILD_BANK_LOG_QUERY_SERVER),
                wire::query_log(tab),
            )),
            BankAction::QueryText { tab } if self.snapshot.banker.is_some() => Some((
                u32::from(opcode::MSG_QUERY_GUILD_BANK_TEXT_SERVER),
                wire::query_text(tab),
            )),
            BankAction::SetText { tab, text }
                if self.snapshot.banker.is_some()
                    && usize::from(tab) < self.snapshot.tabs.len() =>
            {
                Some((opcode::CMSG_SET_GUILD_BANK_TEXT, wire::set_text(tab, &text)))
            }
            // The feed turns a clean tab's signal into `GUILDBANK_UPDATE_TEXT` itself.
            BankAction::SignalText { .. } => None,
            BankAction::Close(banker) if self.snapshot.banker == Some(banker) => {
                self.close_vault();
                None
            }
            // `GuildEventLogQuery::Read` is empty; the server answers only a guild member.
            BankAction::QueryEventLog => {
                Some((u32::from(opcode::MSG_GUILD_EVENT_LOG_QUERY_SERVER), vec![]))
            }
            _ => None,
        }
    }

    pub fn apply(&mut self, packet: BankPacket) {
        match packet {
            BankPacket::List(list) => self.list(*list),
            BankPacket::Money(value) => {
                if self.snapshot.withdraw_money != value {
                    self.snapshot.withdraw_money = value;
                    self.revisions.allowance += 1;
                }
            }
            BankPacket::Log(log) => {
                let tab = usize::from(log.tab);
                if tab >= self.snapshot.logs.len() {
                    return;
                }
                let rows: Vec<BankLogEntry> = log
                    .entries
                    .iter()
                    .map(|entry| BankLogEntry {
                        kind: entry.kind,
                        player: entry.player,
                        item_id: match entry.detail {
                            wire::GuildBankLogDetail::Item { item_id, .. }
                            | wire::GuildBankLogDetail::Move { item_id, .. } => item_id,
                            wire::GuildBankLogDetail::Money(_) => 0,
                        },
                        count: match entry.detail {
                            wire::GuildBankLogDetail::Item { count, .. }
                            | wire::GuildBankLogDetail::Move { count, .. } => count,
                            wire::GuildBankLogDetail::Money(_) => 0,
                        },
                        other_tab: match entry.detail {
                            wire::GuildBankLogDetail::Move { other_tab, .. } => other_tab,
                            _ => 0,
                        },
                        money: match entry.detail {
                            wire::GuildBankLogDetail::Money(copper) => copper,
                            _ => 0,
                        },
                        seconds_ago: entry.seconds_ago,
                    })
                    .collect();
                self.snapshot.logs[tab] = rows;
                // The reference signals GUILDBANKLOG_UPDATE on every reply, even one identical
                // to the cached rows: the frame clears its message frame before it queries.
                self.revisions.logs += 1;
            }
            BankPacket::Text(text) => {
                let tab = usize::from(text.tab);
                if let Some(slot) = self.snapshot.texts.get_mut(tab) {
                    *slot = text.text;
                    // Every reply signals GUILDBANK_UPDATE_TEXT; an empty-text tab must still
                    // repaint the edit box after a tab with text.
                    self.revisions.text[tab] += 1;
                }
            }
            BankPacket::EventLog(entries) => {
                // `Packet_MSG_GUILD_EVENT_LOG_QUERY` keeps the first 100 rows; a join or quit
                // carries no second player and only a promotion or demotion a rank.
                self.events = entries
                    .iter()
                    .take(100)
                    .map(|entry| GuildEventRow {
                        kind: entry.kind,
                        player: entry.player,
                        other: entry.other.unwrap_or(0),
                        rank: entry.rank.unwrap_or(0),
                        seconds_ago: entry.seconds_ago,
                    })
                    .collect();
                self.revisions.events += 1;
            }
            BankPacket::Permissions(p) => {
                let rows = p.tabs.map(|row| (row.flags, row.withdraw_item_limit));
                let count = p.purchased_tabs.clamp(0, 6) as usize;
                if self.snapshot.tabs.len() != count {
                    self.snapshot.tabs.resize_with(count, Default::default);
                    self.revisions.tabs += 1;
                }
                let rank = BankPermissions {
                    rank: p.rank_id,
                    rights: p.rights,
                    money_limit: p.withdraw_gold_limit,
                    tabs: rows,
                };
                if self.snapshot.permissions != Some(rank) {
                    self.snapshot.permissions = Some(rank);
                    self.revisions.permissions += 1;
                }
            }
        }
    }

    fn list(&mut self, list: wire::GuildBankList) {
        let tab = usize::from(list.tab);
        if tab >= self.slots.len() || (self.snapshot.banker.is_none() && self.pending.is_none()) {
            return;
        }
        if let Some(tabs) = list.tabs {
            let tabs: Vec<_> = tabs.into_iter().map(|t| (t.name, t.icon)).collect();
            if tabs != self.snapshot.tabs {
                self.snapshot.tabs = tabs;
                self.revisions.tabs += 1;
            }
        }
        let money = list.money.min(0x7_FFFF_FFFF_FFFF);
        if self.snapshot.money != money {
            self.snapshot.money = money;
            self.revisions.money += 1;
        }
        let slots = &mut self.slots[tab];
        let before = slots.clone();
        if list.full_update {
            slots.clear();
        }
        for item in list.items.into_iter().filter(|i| i.slot < 98) {
            if item.item_id == 0 {
                slots.remove(&item.slot);
            } else {
                slots.insert(item.slot, item);
            }
        }
        if *slots != before || self.snapshot.remaining != list.withdrawals_remaining {
            self.revisions.slots += 1;
        }
        self.snapshot.remaining = list.withdrawals_remaining;
        self.loaded[tab] = true;
        if let Some(guid) = self.pending.take() {
            self.snapshot.banker = Some(guid);
            self.revisions.frame += 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn slot(slot: u8, item_id: u32) -> wire::GuildBankItem {
        wire::GuildBankItem {
            slot,
            item_id,
            detail: (item_id != 0).then(Default::default),
        }
    }

    #[test]
    fn full_and_partial_lists_preserve_other_tabs_and_clear_removed_items() {
        let mut bank = GuildBank::default();
        let guid = 0x1234;
        let (_, payload) = bank.request(BankAction::Activate(guid)).unwrap();
        assert_eq!(payload, [0x34, 0x12, 0, 0, 0, 0, 0, 0, 1]);
        assert_eq!(bank.snapshot.banker, None);
        bank.list(wire::GuildBankList {
            tabs: Some(vec![wire::GuildBankTabInfo {
                name: "Herbs".into(),
                icon: "leaf".into(),
            }]),
            full_update: true,
            items: vec![slot(0, 41), slot(97, 52)],
            ..Default::default()
        });
        assert_eq!(bank.snapshot.banker, Some(guid));
        let query = |tab| BankAction::Query { banker: guid, tab };
        assert_eq!(bank.request(query(1)).unwrap().1[8..], [1, 1]);
        bank.list(wire::GuildBankList {
            tab: 1,
            full_update: true,
            items: vec![slot(7, 63)],
            ..Default::default()
        });
        bank.list(wire::GuildBankList {
            money: 123,
            withdrawals_remaining: -1,
            items: vec![slot(0, 0)],
            ..Default::default()
        });
        assert!(!bank.slots[0].contains_key(&0));
        assert_eq!(bank.slots[0][&97].item_id, 52);
        assert_eq!(bank.slots[1][&7].item_id, 63);
        assert_eq!(bank.snapshot.tabs[0].0, "Herbs");
        assert_eq!((bank.snapshot.money, bank.snapshot.remaining), (123, -1));
        assert_eq!(bank.request(query(1)).unwrap().1[8..], [1, 0]);
        bank.list(wire::GuildBankList {
            tab: 1,
            full_update: true,
            ..Default::default()
        });
        assert!(bank.slots[1].is_empty());
        bank.request(BankAction::Close(guid));
        bank.list(Default::default());
        assert_eq!(bank.snapshot, BankSnapshot::default());
        assert!(bank.request(query(0)).is_none());
    }

    #[test]
    fn log_and_text_replies_replace_their_tab_and_signal_every_reply() {
        let mut bank = GuildBank::default();
        bank.snapshot.banker = Some(17);
        bank.snapshot.tabs.push(("Herbs".into(), "Leaf".into()));

        assert_eq!(
            bank.request(BankAction::QueryLog { tab: 1 }).unwrap(),
            (u32::from(opcode::MSG_GUILD_BANK_LOG_QUERY_SERVER), vec![1])
        );
        assert_eq!(
            bank.request(BankAction::QueryText { tab: 0 }).unwrap().1,
            vec![0]
        );
        assert_eq!(
            bank.request(BankAction::SetText {
                tab: 0,
                text: "hi".into()
            })
            .unwrap(),
            (opcode::CMSG_SET_GUILD_BANK_TEXT, b"\x00hi\0".to_vec())
        );
        assert_eq!(bank.request(BankAction::SignalText { tab: 0 }), None);

        let text = wire::GuildBankText {
            tab: 2,
            text: "note".into(),
        };
        bank.apply(BankPacket::Text(Box::new(text.clone())));
        assert_eq!(bank.snapshot.texts[2], "note");
        let bumped = bank.revisions.text[2];
        bank.apply(BankPacket::Text(Box::new(text)));
        assert_eq!(
            bank.revisions.text[2],
            bumped + 1,
            "a repeat still repaints"
        );

        let log = wire::GuildBankLog {
            tab: 6,
            entries: vec![wire::GuildBankLogEntry {
                kind: 5,
                player: 7,
                detail: wire::GuildBankLogDetail::Money(1_250),
                seconds_ago: 60,
            }],
        };
        bank.apply(BankPacket::Log(Box::new(log.clone())));
        assert_eq!(bank.snapshot.logs[6][0].money, 1_250);
        assert_eq!(bank.revisions.logs, 1);
        bank.apply(BankPacket::Log(Box::new(log)));
        assert_eq!(bank.revisions.logs, 2, "a repeat still repaints");
        bank.clear();
        assert!(bank.snapshot.logs.iter().all(Vec::is_empty));
        assert_eq!(bank.revisions.logs, 3);
    }

    /// The guild event log needs no vault: its empty-bodied query, the reply's rows with the
    /// reference's zero second player and rank, a vault close that keeps them, and a session
    /// reset that drops them without counting as a reply.
    #[test]
    fn the_event_log_outlives_the_vault_and_a_reset_drops_it_silently() {
        let mut bank = GuildBank::default();
        assert_eq!(
            bank.request(BankAction::QueryEventLog).unwrap(),
            (u32::from(opcode::MSG_GUILD_EVENT_LOG_QUERY_SERVER), vec![])
        );
        bank.snapshot.banker = Some(17);
        bank.apply(BankPacket::EventLog(vec![
            wire::GuildEventLogEntry {
                kind: 2,
                player: 7,
                other: None,
                rank: None,
                seconds_ago: 5,
            },
            wire::GuildEventLogEntry {
                kind: 4,
                player: 8,
                other: Some(7),
                rank: Some(3),
                seconds_ago: 9,
            },
        ]));
        assert_eq!(
            bank.events[1],
            GuildEventRow {
                kind: 4,
                player: 8,
                other: 7,
                rank: 3,
                seconds_ago: 9
            }
        );
        assert_eq!((bank.events[0].other, bank.events[0].rank), (0, 0));
        assert_eq!(bank.revisions.events, 1);
        bank.request(BankAction::Close(17));
        assert_eq!(bank.snapshot.banker, None);
        assert_eq!(
            bank.events.len(),
            2,
            "closing the vault keeps the guild log"
        );
        bank.clear();
        assert!(bank.events.is_empty());
        assert_eq!((bank.revisions.events, bank.revisions.event_resets), (1, 1));
    }

    #[test]
    fn permissions_preserve_all_six_rows_and_the_money_reply_is_independent() {
        let mut bank = GuildBank::default();
        let p = wire::GuildPermissions {
            rank_id: 3,
            rights: 0x80000,
            withdraw_gold_limit: 99,
            purchased_tabs: 2,
            tabs: std::array::from_fn(|i| wire::GuildTabPermission {
                flags: i as i32,
                withdraw_item_limit: 10 + i as i32,
            }),
        };
        bank.apply(BankPacket::Permissions(Box::new(p)));
        bank.apply(BankPacket::Money(-1));
        let rank = bank.snapshot.permissions.unwrap();
        assert_eq!((rank.rank, rank.rights, rank.money_limit), (3, 0x80000, 99));
        assert_eq!(rank.tabs[5], (5, 15));
        assert_eq!(bank.snapshot.tabs.len(), 2);
        assert_eq!(bank.snapshot.withdraw_money, -1);
        let before = bank.revisions.permissions;
        bank.apply(BankPacket::Permissions(Box::new(p)));
        assert_eq!(before, bank.revisions.permissions);
    }
}
