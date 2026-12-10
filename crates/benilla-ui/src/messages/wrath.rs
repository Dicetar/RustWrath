//! The 3.3.5a message rows the 1.12 catalog cannot carry.
//!
//! `catalog.rs` is the 1.12 reference table (`0xb4b498`), generated from `reference/messages.tsv`;
//! its ids and keys are the donor client's. Wrath renumbered the message ids and added families
//! the donor never had, so these rows are kept apart: `by_id` still answers only the 1.12 table,
//! while `by_key` falls back here for a Wrath-only key.
//!
//! Ids are the 3.3.5 `UIErrors` enum values (`WoW/Source/Ui/Types.h`), the surface and sound
//! columns the entries of `CGGameUI::s_errorMessages` (`WoW/Source/Ui/GameUI.cpp`), and the text
//! itself is read from the install's `GlobalStrings.lua` at runtime like every other key.

use super::{MessageRecord, MsgKind};

/// The Wrath arena-team rows the command-result and event handlers can show
/// (`Packet_SMSG_ARENA_TEAM_COMMAND_RESULT`/`_EVENT`, `Player_C.cpp`). The 1.12 catalog has no
/// `ERR_ARENA_TEAM_*` key at all, so every one of these would otherwise fall back to a red line.
pub(super) static WRATH_CATALOG: &[MessageRecord] = &[
    chat(0x205, "ERR_ARENA_TEAM_CREATE_S", Some("LEVELUP")),
    chat(0x206, "ERR_ARENA_TEAM_INVITE_SS", None),
    chat(0x207, "ERR_ARENA_TEAM_QUIT_S", None),
    chat(0x208, "ERR_ARENA_TEAM_FOUNDER_S", None),
    chat(0x209, "ERR_ARENA_TEAM_INTERNAL", None),
    chat(0x20A, "ERR_ALREADY_IN_ARENA_TEAM", None),
    chat(0x20B, "ERR_ALREADY_IN_ARENA_TEAM_S", None),
    chat(0x20C, "ERR_INVITED_TO_ARENA_TEAM", Some("LEVELUP")),
    chat(0x20D, "ERR_ALREADY_INVITED_TO_ARENA_TEAM_S", None),
    chat(0x20E, "ERR_ARENA_TEAM_NAME_INVALID", None),
    chat(0x20F, "ERR_ARENA_TEAM_NAME_EXISTS_S", None),
    chat(0x210, "ERR_ARENA_TEAM_LEADER_LEAVE_S", None),
    chat(0x211, "ERR_ARENA_TEAM_PERMISSIONS", None),
    chat(0x212, "ERR_ARENA_TEAM_PLAYER_NOT_IN_TEAM", None),
    chat(0x213, "ERR_ARENA_TEAM_PLAYER_NOT_IN_TEAM_SS", None),
    chat(0x214, "ERR_ARENA_TEAM_PLAYER_NOT_FOUND_S", None),
    chat(0x215, "ERR_ARENA_TEAM_NOT_ALLIED", None),
    chat(0x216, "ERR_ARENA_TEAM_JOIN_SS", None),
    chat(0x217, "ERR_ARENA_TEAM_YOU_JOIN_S", None),
    chat(0x218, "ERR_ARENA_TEAM_LEAVE_SS", None),
    chat(0x219, "ERR_ARENA_TEAM_LEADER_IS_SS", None),
    chat(0x21A, "ERR_ARENA_TEAM_LEADER_CHANGED_SSS", None),
    chat(0x21B, "ERR_ARENA_TEAM_REMOVE_SSS", None),
    chat(0x21C, "ERR_ARENA_TEAM_DISBANDED_S", None),
    chat(0x21D, "ERR_ARENA_TEAM_TARGET_TOO_LOW_S", None),
    chat(0x21E, "ERR_ARENA_TEAM_TARGET_TOO_HIGH_S", None),
    chat(0x21F, "ERR_ARENA_TEAM_TOO_MANY_MEMBERS_S", None),
    chat(0x221, "ERR_ARENA_TEAM_NOT_FOUND", None),
    chat(0x222, "ERR_ARENA_TEAMS_LOCKED", None),
];

/// A chat-window row, the `ERRORTEXT_CHAT` surface every arena-team message uses.
const fn chat(id: u16, key: &'static str, sound: Option<&'static str>) -> MessageRecord {
    MessageRecord {
        id,
        key,
        kind: MsgKind::Chat,
        sound,
        type_tag: 0x44,
        chat_type: 10,
    }
}
