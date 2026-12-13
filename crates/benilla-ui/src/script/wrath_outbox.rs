//! What the 3.3.5a natives hand the app beyond the typed call stream: the packets of the verbs whose
//! whole effect is one client message, and the game tables two character-page reads need.
//!
//! The 12340 verbs here build their `CDataStore` and call `ClientServices::Send2` in their own
//! body, with no state of their own. [`send`] files the same opcode and body, and the app's drain
//! (`wrath_outbox` in benilla-app) puts them on the session's outbox in call order after the UI
//! tick. Both stores are app data beside [`super::Model`], so a live patch adds them at the next
//! `/reload` without moving a field of a running VM.

use std::collections::HashMap;

use mlua::Lua;

use super::UiScript;

/// `CMSG_GROUP_UNINVITE_GUID` (`WoW/Source/Net/Types.h`, as every opcode here).
pub(super) const CMSG_GROUP_UNINVITE_GUID: u16 = 0x076;
/// `CMSG_GUILD_RANK` (12340 `CMSG_GUILD_SET_RANK_PERMISSIONS`).
pub(super) const CMSG_GUILD_RANK: u16 = 0x231;
/// `CMSG_TOGGLE_PVP`.
pub(super) const CMSG_TOGGLE_PVP: u16 = 0x253;
/// `CMSG_SET_TITLE`.
pub(super) const CMSG_SET_TITLE: u16 = 0x374;
/// `CMSG_CANCEL_MOUNT_AURA`.
pub(super) const CMSG_CANCEL_MOUNT_AURA: u16 = 0x375;
/// `CMSG_CANCEL_TEMP_ENCHANTMENT`.
pub(super) const CMSG_CANCEL_TEMP_ENCHANTMENT: u16 = 0x379;
/// `MSG_PARTY_ASSIGNMENT`.
pub(super) const MSG_PARTY_ASSIGNMENT: u16 = 0x38E;
/// `CMSG_REPORT_PVP_PLAYER_AFK`.
pub(super) const CMSG_REPORT_PVP_PLAYER_AFK: u16 = 0x3E4;
/// `CMSG_BATTLEFIELD_LIST`.
pub(super) const CMSG_BATTLEFIELD_LIST: u16 = 0x23C;
/// `CMSG_HEARTH_AND_RESURRECT`.
pub(super) const CMSG_HEARTH_AND_RESURRECT: u16 = 0x49C;

/// The most a frame's Lua may file before the app drains it; a runaway loop loses the rest.
const CAP: usize = 256;

/// One client message a native built: its 12340 opcode and body.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WrathPacket {
    pub opcode: u16,
    pub payload: Vec<u8>,
}

#[derive(Default)]
struct Outbox(Vec<WrathPacket>);

/// The `gt*.dbc` tables by name, class by level.
#[derive(Default)]
struct GameTables(HashMap<&'static str, Vec<f32>>);

/// Answers the app reads off its own owners for natives that only report them.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WrathFacts {
    /// The players whose mail waits, the latest three named (`s_recentSenders`).
    pub latest_senders: Vec<String>,
    /// The open mailbox, and each listed player letter's id and sender.
    pub mailbox: Option<u64>,
    pub mail_senders: Vec<(u32, u64)>,
    /// Who the pending summon is from.
    pub summoner: Option<u64>,
    /// The GetTime second the daily quests reset at (`CGQuestLog::m_questResetTime`).
    pub quest_reset: Option<f64>,
    /// The area underfoot is a world-PvP objective (`AreaTable.dbc` flag 0x8000).
    pub subzone_pvp_poi: bool,
    /// World state 4375: Wintergrasp takes queue entries.
    pub wintergrasp_queue: bool,
}

/// Seat the stores at the VM's birth.
pub(super) fn install(lua: &Lua) {
    lua.set_app_data(Outbox::default());
    lua.set_app_data(GameTables::default());
    lua.set_app_data(WrathFacts::default());
}

/// File one client message (`ClientServices::Send2`).
pub(super) fn send(lua: &Lua, opcode: u16, payload: Vec<u8>) {
    if let Some(mut outbox) = lua.app_data_mut::<Outbox>() {
        if outbox.0.len() < CAP {
            outbox.0.push(WrathPacket { opcode, payload });
        }
    }
}

/// Read the app's answers.
pub(super) fn facts<R>(lua: &Lua, read: impl FnOnce(&WrathFacts) -> R) -> R {
    match lua.app_data_ref::<WrathFacts>() {
        Some(facts) => read(&facts),
        None => read(&WrathFacts::default()),
    }
}

/// `table`'s value at `row`, `None` while it is not loaded or has no such row.
pub(super) fn table_value(lua: &Lua, table: &str, row: usize) -> Option<f64> {
    lua.app_data_ref::<GameTables>()?
        .0
        .get(table)?
        .get(row)
        .map(|v| f64::from(*v))
}

impl UiScript {
    /// Take the client messages the 3.3.5a natives filed, in call order.
    pub fn take_wrath_packets(&mut self) -> Vec<WrathPacket> {
        self.lua
            .app_data_mut::<Outbox>()
            .map(|mut outbox| std::mem::take(&mut outbox.0))
            .unwrap_or_default()
    }

    /// Push the app's answers, each frame.
    pub fn set_wrath_facts(&mut self, facts: WrathFacts) {
        self.lua.set_app_data(facts);
    }

    /// Push `gt<name>.dbc`'s values in row order.
    pub fn set_game_table(&mut self, name: &'static str, values: Vec<f32>) {
        if let Some(mut tables) = self.lua.app_data_mut::<GameTables>() {
            tables.0.insert(name, values);
        }
    }
}
