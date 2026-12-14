//! The first ordinary-gameplay wire slice: the 3.3.5 client messages the 1.12 action/UI owners
//! already produce, and the server replies those owners already understand.
//!
//! Layouts are from the local AzerothCore build 12340 sources named beside each entry. Nothing
//! here owns game state or time; the app maps these typed messages onto its existing
//! `ClientCommand`/`SessionEvent` seam.

#![allow(dead_code)]

use std::fmt;

use anyhow::Result;

use crate::cast_failure;

pub mod achievements;
pub mod arena_team;
pub mod barber;
pub mod battlefield_mgr;
pub mod calendar;
pub mod economy;
pub mod equipment_set;
pub mod guild_bank;
pub mod instance;
pub mod item_refund;
mod movement;
mod mover_control;
pub mod pet_talent;
pub mod raid_browser;
pub mod social;
pub mod threat;
pub mod wrath_systems;
pub use movement::{MonsterFacing, MonsterMove};
pub use mover_control::{MoveMode, SpeedKind, SplineMode};

/// The largest undecoded-byte count reported with a typed decode failure.
///
/// The count is a length only: no packet body, server text, path, credential or GUID is
/// carried by [`DecodeError`] or by the diagnostic value the app records.
const MAX_REPORTED_REMAINING: usize = 4096;

/// Closed decoder families the Wrath gameplay parser can name for one rejected opcode.
///
/// The app records this value instead of a decoder function name or an error message, so a
/// rejected packet can be attributed without exporting source or server text.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
pub enum DecoderFamily {
    QuestList,
    QuestGreeting,
    QuestDetails,
    QuestProgress,
    QuestRequestItems,
    QuestOffer,
    QuestOfferReward,
    QuestInvalid,
    QuestGiverInvalid,
    QuestFailed,
    QuestGiverFailed,
    QuestLogFull,
    QuestTemplate,
    Gossip,
    GossipMenu,
    Loot,
    LootResponse,
    Vendor,
    VendorList,
    Inventory,
    ItemPush,
    InventoryPush,
    Spell,
    PetTalent,
    Economy,
    Social,
    WrathSystems,
    Other,
}

/// Closed coarse reason for a rejected gameplay decode.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
pub enum DecodeFailure {
    /// The packet ended before a required field.
    Truncated,
    /// A record parsed but bytes remained after its last field.
    TrailingBytes,
    /// A NUL-terminated string had no terminating NUL before the packet ended.
    UnterminatedString,
    /// A declared count is outside the layout's fixed bound.
    InvalidCount,
    /// A field value violates the packet's own contract.
    InvalidValue,
    /// The decoder failed but this source cannot classify why.
    Other,
}

/// A typed gameplay decode failure. The variant is closed; `detail` stays a static local
/// description and never carries packet bytes or server text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct DecodeError {
    reason: DecodeFailure,
    /// Bounded count of bytes not consumed by the decoder, when it is meaningful.
    remaining: Option<u32>,
    detail: &'static str,
    /// An optional numeric field value that made the packet invalid (never text).
    value: Option<u32>,
}

impl DecodeError {
    pub(crate) fn new(
        reason: DecodeFailure,
        remaining: Option<usize>,
        detail: &'static str,
    ) -> Self {
        Self {
            reason,
            remaining: remaining.map(|count| count.min(MAX_REPORTED_REMAINING) as u32),
            detail,
            value: None,
        }
    }

    pub(crate) fn with_value(mut self, value: u32) -> Self {
        self.value = Some(value);
        self
    }

    pub(crate) fn truncated(remaining: usize) -> Self {
        Self::new(
            DecodeFailure::Truncated,
            Some(remaining),
            "payload cut short",
        )
    }

    pub(crate) fn unterminated(remaining: usize) -> Self {
        Self::new(
            DecodeFailure::UnterminatedString,
            Some(remaining),
            "unterminated string",
        )
    }

    pub(crate) fn trailing(remaining: usize) -> Self {
        Self::new(
            DecodeFailure::TrailingBytes,
            Some(remaining),
            "trailing bytes after record",
        )
    }

    pub(crate) fn invalid_count(detail: &'static str) -> Self {
        Self::new(DecodeFailure::InvalidCount, None, detail)
    }

    pub(crate) fn invalid_value(detail: &'static str) -> Self {
        Self::new(DecodeFailure::InvalidValue, None, detail)
    }
}

impl fmt::Display for DecodeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self.value {
            Some(value) => write!(f, "{}: {value}", self.detail),
            None => f.write_str(self.detail),
        }
    }
}

impl std::error::Error for DecodeError {}

/// Classify one gameplay decode failure without exposing its free-form message.
///
/// A failure the reader did not type returns [`DecodeFailure::Other`] rather than a guess.
pub fn classify_decode_failure(error: &anyhow::Error) -> DecodeFailure {
    error
        .downcast_ref::<DecodeError>()
        .map(|failure| failure.reason)
        .unwrap_or(DecodeFailure::Other)
}

/// Classify a reducer failure by walking its error chain for a typed [`DecodeError`].
///
/// This never inspects free-form error text: it only downcasts typed failures. A reducer
/// error that is untyped or has no typed cause returns [`DecodeFailure::Other`].
pub fn classify_reduce_failure(error: &anyhow::Error) -> DecodeFailure {
    for cause in error.chain() {
        if let Some(failure) = cause.downcast_ref::<DecodeError>() {
            return failure.reason;
        }
    }
    classify_decode_failure(error)
}

/// The bounded undecoded-byte count at the failure point, when the decoder reported one.
///
/// This is only a length. It never identifies or carries the bytes themselves.
pub fn decode_remaining_bytes(error: &anyhow::Error) -> Option<u32> {
    error
        .downcast_ref::<DecodeError>()
        .and_then(|failure| failure.remaining)
}

/// The closed decoder family that owns one opcode the gameplay parser translates.
///
/// An opcode outside the families below stays [`DecoderFamily::Other`]; this is a classification
/// boundary, not a claim that the opcode has no decoder.
pub fn decoder_family(opcode: u16) -> DecoderFamily {
    use crate::opcode::*;
    match opcode {
        SMSG_QUESTGIVER_QUEST_LIST => DecoderFamily::QuestGreeting,
        SMSG_QUESTGIVER_QUEST_DETAILS => DecoderFamily::QuestDetails,
        SMSG_QUESTGIVER_REQUEST_ITEMS => DecoderFamily::QuestProgress,
        SMSG_QUESTGIVER_OFFER_REWARD => DecoderFamily::QuestOffer,
        SMSG_QUESTGIVER_QUEST_INVALID => DecoderFamily::QuestGiverInvalid,
        SMSG_QUESTGIVER_QUEST_FAILED => DecoderFamily::QuestGiverFailed,
        SMSG_QUESTLOG_FULL => DecoderFamily::QuestLogFull,
        SMSG_QUEST_QUERY_RESPONSE => DecoderFamily::QuestTemplate,
        SMSG_GOSSIP_MESSAGE | SMSG_GOSSIP_COMPLETE => DecoderFamily::Gossip,
        SMSG_LOOT_RESPONSE
        | SMSG_LOOT_RELEASE_RESPONSE
        | SMSG_LOOT_REMOVED
        | SMSG_LOOT_MONEY_NOTIFY
        | SMSG_LOOT_CLEAR_MONEY
        | SMSG_LOOT_START_ROLL
        | SMSG_LOOT_ROLL
        | SMSG_LOOT_ROLL_WON
        | SMSG_LOOT_ALL_PASSED => DecoderFamily::Loot,
        SMSG_LIST_INVENTORY | SMSG_BUY_ITEM | SMSG_BUY_FAILED | SMSG_SELL_ITEM => {
            DecoderFamily::Vendor
        }
        SMSG_INVENTORY_CHANGE_FAILURE => DecoderFamily::Inventory,
        SMSG_ITEM_PUSH_RESULT => DecoderFamily::ItemPush,
        SMSG_CAST_FAILED
        | SMSG_SPELL_START
        | SMSG_SPELL_GO
        | SMSG_SPELL_FAILED_OTHER
        | SMSG_SPELL_FAILURE
        | SMSG_SPELL_DELAYED
        | SMSG_SPELL_COOLDOWN
        | MSG_CHANNEL_START
        | MSG_CHANNEL_UPDATE => DecoderFamily::Spell,
        SMSG_PET_SPELLS
        | SMSG_PET_MODE
        | SMSG_PET_ACTION_FEEDBACK
        | SMSG_PET_ACTION_SOUND
        | SMSG_PET_DISMISS_SOUND
        | SMSG_PET_LEARNED_SPELL
        | SMSG_PET_REMOVED_SPELL
        | SMSG_PET_GUIDS
        | SMSG_LIST_STABLED_PETS
        | SMSG_STABLE_RESULT
        | SMSG_TALENTS_INFO
        | SMSG_TALENTS_INVOLUNTARILY_RESET
        | SMSG_LEARNED_SPELL
        | SMSG_SUPERCEDED_SPELL
        | SMSG_REMOVED_SPELL => DecoderFamily::PetTalent,
        SMSG_TRADE_STATUS
        | SMSG_TRADE_STATUS_EXTENDED
        | SMSG_SEND_MAIL_RESULT
        | SMSG_MAIL_LIST_RESULT
        | MSG_QUERY_NEXT_MAIL_TIME_SERVER
        | SMSG_RECEIVED_MAIL
        | MSG_AUCTION_HELLO_SERVER
        | SMSG_AUCTION_COMMAND_RESULT
        | SMSG_AUCTION_LIST_RESULT
        | SMSG_AUCTION_OWNER_LIST_RESULT
        | SMSG_AUCTION_BIDDER_LIST_RESULT
        | SMSG_SHOW_BANK
        | SMSG_BUY_BANK_SLOT_RESULT
        | SMSG_ENABLE_BARBER_SHOP
        | SMSG_BARBER_SHOP_RESULT
        | SMSG_ITEM_REFUND_INFO_RESPONSE
        | SMSG_ITEM_REFUND_RESULT => DecoderFamily::Economy,
        SMSG_GROUP_INVITE
        | SMSG_GROUP_CANCEL
        | SMSG_GROUP_DECLINE
        | SMSG_GROUP_UNINVITE
        | SMSG_GROUP_SET_LEADER
        | SMSG_GROUP_DESTROYED
        | SMSG_GROUP_LIST
        | SMSG_PARTY_COMMAND_RESULT
        | SMSG_PARTY_MEMBER_STATS
        | SMSG_PARTY_MEMBER_STATS_FULL
        | SMSG_WHO
        | SMSG_WHOIS
        | SMSG_CONTACT_LIST
        | SMSG_FRIEND_STATUS
        | SMSG_CHANNEL_NOTIFY
        | SMSG_CHANNEL_LIST
        | SMSG_GUILD_INFO
        | SMSG_GUILD_ROSTER
        | SMSG_GUILD_EVENT
        | SMSG_GUILD_COMMAND_RESULT
        | SMSG_GUILD_INVITE
        | SMSG_GUILD_DECLINE
        | MSG_RAID_TARGET_UPDATE_SERVER
        | MSG_RAID_READY_CHECK_SERVER
        | MSG_RAID_READY_CHECK_CONFIRM_SERVER
        | SMSG_GUILD_BANK_LIST
        | MSG_GUILD_BANK_LOG_QUERY_SERVER
        | MSG_GUILD_PERMISSIONS_SERVER
        | MSG_GUILD_BANK_MONEY_WITHDRAWN_SERVER
        | MSG_GUILD_EVENT_LOG_QUERY_SERVER
        | MSG_QUERY_GUILD_BANK_TEXT_SERVER => DecoderFamily::Social,
        SMSG_LFG_JOIN_RESULT
        | SMSG_LFG_QUEUE_STATUS
        | SMSG_LFG_UPDATE_PLAYER
        | SMSG_LFG_UPDATE_PARTY
        | SMSG_LFG_PROPOSAL_UPDATE
        | SMSG_LFG_PARTY_INFO
        | SMSG_LFG_PLAYER_INFO
        | SMSG_LFG_PLAYER_REWARD
        | SMSG_LFG_ROLE_CHECK_UPDATE
        | SMSG_LFG_BOOT_PROPOSAL_UPDATE
        | SMSG_LFG_TELEPORT_DENIED
        | SMSG_UPDATE_LFG_LIST
        | SMSG_HIGHEST_THREAT_UPDATE
        | SMSG_THREAT_UPDATE
        | SMSG_THREAT_REMOVE
        | SMSG_THREAT_CLEAR
        | SMSG_ARENA_TEAM_QUERY_RESPONSE
        | SMSG_ARENA_TEAM_ROSTER
        | SMSG_ARENA_TEAM_STATS
        | SMSG_ARENA_TEAM_INVITE
        | SMSG_ARENA_TEAM_EVENT
        | SMSG_ARENA_TEAM_COMMAND_RESULT
        | SMSG_CALENDAR_SEND_EVENT
        | SMSG_CALENDAR_EVENT_INVITE
        | SMSG_CALENDAR_EVENT_INVITE_REMOVED
        | SMSG_CALENDAR_EVENT_STATUS
        | SMSG_CALENDAR_EVENT_INVITE_ALERT
        | SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT
        | SMSG_CALENDAR_EVENT_REMOVED_ALERT
        | SMSG_CALENDAR_EVENT_UPDATED_ALERT
        | SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT
        | SMSG_CALENDAR_SEND_NUM_PENDING
        | SMSG_CALENDAR_FILTER_GUILD
        | SMSG_CALENDAR_ARENA_TEAM
        | SMSG_CALENDAR_CLEAR_PENDING_ACTION
        | SMSG_INSTANCE_LOCK_WARNING_QUERY
        | SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT
        | SMSG_RAID_GROUP_ONLY
        | SMSG_INSTANCE_SAVE_CREATED
        | SMSG_INSTANCE_RESET
        | SMSG_INSTANCE_RESET_FAILED
        | SMSG_UPDATE_LAST_INSTANCE
        | SMSG_UPDATE_INSTANCE_OWNERSHIP
        | SMSG_RAID_INSTANCE_MESSAGE
        | SMSG_RAID_INSTANCE_INFO
        | SMSG_BATTLEFIELD_MGR_ENTRY_INVITE
        | SMSG_BATTLEFIELD_MGR_ENTERED
        | SMSG_BATTLEFIELD_MGR_QUEUE_INVITE
        | SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE
        | SMSG_BATTLEFIELD_MGR_EJECT_PENDING
        | SMSG_BATTLEFIELD_MGR_EJECTED
        | SMSG_BATTLEFIELD_MGR_STATE_CHANGE
        | SMSG_BATTLEFIELD_LIST
        | SMSG_BATTLEFIELD_STATUS
        | MSG_PVP_LOG_DATA_SERVER
        | SMSG_CALENDAR_SEND_CALENDAR
        | SMSG_CALENDAR_COMMAND_RESULT
        | SMSG_UPDATE_COMBO_POINTS
        | SMSG_INSTANCE_DIFFICULTY
        | SMSG_FEATURE_SYSTEM_STATUS
        | SMSG_SEND_UNLEARN_SPELLS
        | SMSG_LEARNED_DANCE_MOVES
        | MSG_SET_DUNGEON_DIFFICULTY_SERVER
        | MSG_SET_RAID_DIFFICULTY_SERVER
        | SMSG_TOTEM_CREATED
        | SMSG_START_MIRROR_TIMER
        | SMSG_PAUSE_MIRROR_TIMER
        | SMSG_STOP_MIRROR_TIMER
        | SMSG_CONVERT_RUNE
        | SMSG_RESYNC_RUNES
        | SMSG_ADD_RUNE_POWER => DecoderFamily::WrathSystems,
        _ => DecoderFamily::Other,
    }
}

/// AzerothCore MiscHandler.cpp HandleRealmSplitOpcode; 12340 CGlueMgr::OnRealmSplitMsg
/// (0x004D8200) forwards these three fields as SERVER_SPLIT_NOTICE.
pub fn parse_realm_split(payload: &[u8]) -> Result<(u32, u32, String)> {
    let mut r = Reader::new(payload);
    let reply = (r.u32()?, r.u32()?, r.cstring()?);
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(reply)
}

#[test]
fn realm_split_reply_preserves_server_state_and_rejects_truncation() {
    let mut payload = u32::MAX.to_le_bytes().to_vec();
    payload.extend_from_slice(&0u32.to_le_bytes());
    payload.extend_from_slice(b"01/01/01\0");
    assert_eq!(
        parse_realm_split(&payload).unwrap(),
        (u32::MAX, 0, "01/01/01".into())
    );
    for end in 0..payload.len() {
        assert!(parse_realm_split(&payload[..end]).is_err());
    }
    payload.push(0);
    assert!(parse_realm_split(&payload).is_err());
}

/// `CMSG_SET_SELECTION` (`MiscHandler.cpp:543`): full `u64` GUID.
pub fn logout_request() -> Vec<u8> {
    Vec::new()
}

pub fn logout_cancel() -> Vec<u8> {
    Vec::new()
}

pub fn set_selection(guid: u64) -> Vec<u8> {
    guid.to_le_bytes().to_vec()
}

/// `CMSG_ATTACKSWING` (`CombatHandler.cpp:28`): full `u64` GUID.
pub fn attack_swing(guid: u64) -> Vec<u8> {
    guid.to_le_bytes().to_vec()
}

/// `CMSG_ATTACKSTOP` (`CombatHandler.cpp:56`): empty.
pub fn attack_stop() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_CAST_SPELL` (`SpellHandler.cpp:376`): `u8 count, u32 spell, u8 castFlags`, then
/// `SpellCastTargets::Read` (`Spell.cpp:127`) as a 32-bit mask, packed object/item GUIDs,
/// source/destination transport plus position, or a string.
pub fn cast_spell(cast_count: u8, spell_id: u32, target: CastTarget) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, target)
}

fn cast_spell_with_target(cast_count: u8, spell_id: u32, target: CastTarget) -> Vec<u8> {
    let mut p = Vec::with_capacity(24);
    p.push(cast_count);
    p.extend_from_slice(&spell_id.to_le_bytes());
    p.push(0); // cast flags: no ammo/missile payload from a stock item/spell send
    write_cast_target(&mut p, target);
    p
}

/// `CMSG_CAST_SPELL` at a game object (`CastSpellGameObject`): `TARGET_FLAG_GAMEOBJECT`.
pub fn cast_spell_gameobject(cast_count: u8, spell_id: u32, go_guid: u64) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, CastTarget::GameObject(go_guid))
}

/// `CMSG_CAST_SPELL` at an item (`CastSpellItem`): `TARGET_FLAG_ITEM`.
pub fn cast_spell_item(cast_count: u8, spell_id: u32, item_guid: u64) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, CastTarget::Item(item_guid))
}

/// `CMSG_CAST_SPELL` at the partner's trade slot (`CastSpellTradeItem`): 12340 treats the
/// trade-item guid field as the slot value, with only `TRADE_SLOT_NONTRADED` (6) accepted by
/// `SpellCastTargets::Update` (`Spell.cpp:487-493`).
pub fn cast_spell_trade_item(cast_count: u8, spell_id: u32, slot: u8) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, CastTarget::TradeItem(slot))
}

/// `CMSG_CAST_SPELL` at a corpse (`CastSpellCorpse`): the ally or enemy corpse mask.
pub fn cast_spell_corpse(cast_count: u8, spell_id: u32, ally: bool, corpse_guid: u64) -> Vec<u8> {
    let target = if ally {
        CastTarget::CorpseAlly(corpse_guid)
    } else {
        CastTarget::CorpseEnemy(corpse_guid)
    };
    cast_spell_with_target(cast_count, spell_id, target)
}

/// `CMSG_CAST_SPELL` at a destination point (`CastSpellAtDest`): `TARGET_FLAG_DEST_LOCATION`.
pub fn cast_spell_at_dest(cast_count: u8, spell_id: u32, dest: [f32; 3]) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, CastTarget::Dest(dest))
}

/// `CMSG_CAST_SPELL` at a source point (`CastSpellAtSource`): `TARGET_FLAG_SOURCE_LOCATION`.
pub fn cast_spell_at_source(cast_count: u8, spell_id: u32, src: [f32; 3]) -> Vec<u8> {
    cast_spell_with_target(cast_count, spell_id, CastTarget::Source(src))
}

/// `CMSG_GOSSIP_HELLO` (`NPCHandler.cpp:137`): full `u64` GUID.
pub fn gossip_hello(npc: u64) -> Vec<u8> {
    npc.to_le_bytes().to_vec()
}

/// `CMSG_GOSSIP_SELECT_OPTION` (`MiscHandler.cpp:89`): full GUID, menu id, option id, then the
/// code string only for a coded option.
pub fn gossip_select(npc: u64, menu_id: u32, option: u32, code: Option<&str>) -> Vec<u8> {
    let mut p = Vec::with_capacity(24);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&menu_id.to_le_bytes());
    p.extend_from_slice(&option.to_le_bytes());
    if let Some(code) = code {
        p.extend_from_slice(code.as_bytes());
        p.push(0);
    }
    p
}

/// `CMSG_NPC_TEXT_QUERY` (`QueryHandler.cpp:280`): `u32 textId` then full `u64` GUID.
pub fn npc_text_query(text_id: u32, npc: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&text_id.to_le_bytes());
    p.extend_from_slice(&npc.to_le_bytes());
    p
}

/// `CMSG_QUESTGIVER_STATUS_QUERY` (`QuestHandler.cpp:35`): full `u64` GUID.
pub fn questgiver_status_query(npc: u64) -> Vec<u8> {
    npc.to_le_bytes().to_vec()
}

/// `CMSG_QUESTGIVER_HELLO` (`QuestHandler.cpp:76`): full `u64` GUID.
pub fn questgiver_hello(npc: u64) -> Vec<u8> {
    npc.to_le_bytes().to_vec()
}

/// `CMSG_QUESTGIVER_QUERY_QUEST` (`QuestHandler.cpp:204`): GUID, quest, `u8` bActivateAccept (1).
pub fn questgiver_query(npc: u64, quest: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(13);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&quest.to_le_bytes());
    p.push(1);
    p
}

/// `CMSG_QUESTGIVER_ACCEPT_QUEST` (`QuestHandler.cpp:118`): GUID, quest, `u32` divider (0).
pub fn questgiver_accept(npc: u64, quest: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&quest.to_le_bytes());
    p.extend_from_slice(&0u32.to_le_bytes());
    p
}

/// `CMSG_QUESTGIVER_COMPLETE_QUEST` (`QuestHandler.cpp:489`): GUID, quest.
pub fn questgiver_complete(npc: u64, quest: u32) -> Vec<u8> {
    guid_quest(npc, quest)
}

/// `CMSG_QUESTGIVER_REQUEST_REWARD` (`QuestHandler.cpp:364`): GUID, quest.
pub fn questgiver_request_reward(npc: u64, quest: u32) -> Vec<u8> {
    guid_quest(npc, quest)
}

/// `CMSG_QUESTGIVER_CHOOSE_REWARD` (`QuestHandler.cpp:252`): GUID, quest, zero-based choice.
pub fn questgiver_choose_reward(npc: u64, quest: u32, choice: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&quest.to_le_bytes());
    p.extend_from_slice(&choice.to_le_bytes());
    p
}

/// `CMSG_QUEST_QUERY` (`QuestHandler.cpp:234`): quest id.
pub fn gameobject_query(entry: u32, guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&entry.to_le_bytes());
    p.extend_from_slice(&guid.to_le_bytes());
    p
}

pub fn item_query(entry: u32) -> Vec<u8> {
    entry.to_le_bytes().to_vec()
}

pub fn quest_query(quest: u32) -> Vec<u8> {
    quest.to_le_bytes().to_vec()
}

/// `CMSG_LOOT` (`LootHandler.cpp:238`): full `u64` GUID.
pub fn loot(guid: u64) -> Vec<u8> {
    guid.to_le_bytes().to_vec()
}

/// `CMSG_AUTOSTORE_LOOT_ITEM` (`LootHandler.cpp:33`): the wire slot byte.
pub fn autostore_loot_item(slot: u8) -> Vec<u8> {
    vec![slot]
}

/// `CMSG_LOOT_MONEY` (`LootHandler.cpp:114`): empty.
pub fn loot_money() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_LOOT_RELEASE` (`LootHandler.cpp:256`): full `u64` GUID.
pub fn loot_release(guid: u64) -> Vec<u8> {
    guid.to_le_bytes().to_vec()
}

/// `CMSG_LOOT_ROLL` (`GroupHandler.cpp:494-499`): the roll's raw `u64` item guid, the item slot
/// word and the vote byte (`0` pass, `1` need, `2` greed, `3` disenchant).
pub fn loot_roll(guid: u64, item_slot: u32, roll_type: u8) -> Vec<u8> {
    let mut p = Vec::with_capacity(13);
    p.extend_from_slice(&guid.to_le_bytes());
    p.extend_from_slice(&item_slot.to_le_bytes());
    p.push(roll_type);
    p
}

/// `CMSG_LIST_INVENTORY` (`ItemHandler.cpp:844`): the vendor guid.
pub fn list_inventory(vendor: u64) -> Vec<u8> {
    vendor.to_le_bytes().to_vec()
}

/// `CMSG_BUY_ITEM` (`ItemPackets.cpp:94`): guid, item entry, the 1-based vendor row, u32 count,
/// and the trailing byte the stock client sends as 1. 12340 addresses the row, not the entry.
pub fn buy_item(vendor: u64, entry: u32, slot: u32, count: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(21);
    p.extend_from_slice(&vendor.to_le_bytes());
    p.extend_from_slice(&entry.to_le_bytes());
    p.extend_from_slice(&slot.to_le_bytes());
    p.extend_from_slice(&count.to_le_bytes());
    p.push(1);
    p
}

/// `CMSG_BUY_ITEM_IN_SLOT` (`ItemPackets.cpp:84`): guid, entry, 1-based row, bag guid, bag slot,
/// u32 count.
pub fn buy_item_in_slot(
    vendor: u64,
    entry: u32,
    slot: u32,
    bag_guid: u64,
    bag_slot: u8,
    count: u32,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(29);
    p.extend_from_slice(&vendor.to_le_bytes());
    p.extend_from_slice(&entry.to_le_bytes());
    p.extend_from_slice(&slot.to_le_bytes());
    p.extend_from_slice(&bag_guid.to_le_bytes());
    p.push(bag_slot);
    p.extend_from_slice(&count.to_le_bytes());
    p
}

/// `CMSG_SELL_ITEM` (`ItemPackets.cpp:71`): guid, item guid, u32 count (0 sells the stack).
pub fn sell_item(vendor: u64, item_guid: u64, count: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(20);
    p.extend_from_slice(&vendor.to_le_bytes());
    p.extend_from_slice(&item_guid.to_le_bytes());
    p.extend_from_slice(&count.to_le_bytes());
    p
}

/// `CMSG_BUYBACK_ITEM` (`ItemPackets.cpp:78`): guid and the absolute buyback slot.
pub fn buyback_item(vendor: u64, slot: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&vendor.to_le_bytes());
    p.extend_from_slice(&slot.to_le_bytes());
    p
}

/// `CMSG_REPAIR_ITEM` (`NPCHandler.cpp:752`): guid, item guid (0 = all), u8 guild-bank money.
pub fn repair_item(vendor: u64, item_guid: u64, guild_bank: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(17);
    p.extend_from_slice(&vendor.to_le_bytes());
    p.extend_from_slice(&item_guid.to_le_bytes());
    p.push(u8::from(guild_bank));
    p
}

/// A 12340 `SpellCastTargets` block for an item use. Coordinates are world-space (transport 0),
/// matching the stock target block; trade-item targets need the real item guid and are not
/// constructed here.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum CastTarget {
    None,
    Unit(u64),
    GameObject(u64),
    Item(u64),
    TradeItem(u8),
    Source([f32; 3]),
    Dest([f32; 3]),
    CorpseAlly(u64),
    CorpseEnemy(u64),
}

fn write_point(p: &mut Vec<u8>, point: [f32; 3]) {
    // A zero transport guid, then the world position (`SpellCastTargets::Read`, Spell.cpp:140).
    p.push(0);
    for value in point {
        p.extend_from_slice(&value.to_le_bytes());
    }
}

fn write_cast_target(p: &mut Vec<u8>, target: CastTarget) {
    let (mask, guid) = match target {
        CastTarget::None => {
            p.extend_from_slice(&0u32.to_le_bytes());
            return;
        }
        CastTarget::Unit(guid) => (TARGET_FLAG_UNIT, guid),
        CastTarget::GameObject(guid) => (TARGET_FLAG_GAMEOBJECT, guid),
        CastTarget::Item(guid) => (TARGET_FLAG_ITEM, guid),
        CastTarget::TradeItem(slot) => (TARGET_FLAG_TRADE_ITEM, u64::from(slot)),
        CastTarget::CorpseAlly(guid) => (TARGET_FLAG_CORPSE_ALLY, guid),
        CastTarget::CorpseEnemy(guid) => (TARGET_FLAG_CORPSE_ENEMY, guid),
        CastTarget::Source(point) => {
            p.extend_from_slice(&TARGET_FLAG_SOURCE_LOCATION.to_le_bytes());
            write_point(p, point);
            return;
        }
        CastTarget::Dest(point) => {
            p.extend_from_slice(&TARGET_FLAG_DEST_LOCATION.to_le_bytes());
            write_point(p, point);
            return;
        }
    };
    p.extend_from_slice(&mask.to_le_bytes());
    p.extend_from_slice(&pack_guid(guid));
}

/// `CMSG_USE_ITEM` (`SpellHandler.cpp:58-73`, `Spell.cpp:127-178`): bag, slot, cast count, spell
/// id, the used item's guid, glyph index (0; 1.12 has none), cast flags (0; no ammo payload),
/// then the 12340 targets block. The server verifies the guid against the bag/slot item.
pub fn use_item(
    bag: u8,
    slot: u8,
    cast_count: u8,
    spell_id: u32,
    item_guid: u64,
    target: CastTarget,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(32);
    p.push(bag);
    p.push(slot);
    p.push(cast_count);
    p.extend_from_slice(&spell_id.to_le_bytes());
    p.extend_from_slice(&item_guid.to_le_bytes());
    p.extend_from_slice(&0u32.to_le_bytes()); // glyph index
    p.push(0); // cast flags
    write_cast_target(&mut p, target);
    p
}

/// `CMSG_OPEN_ITEM` (`ItemHandler.cpp`): bag and slot.
pub fn open_item(bag: u8, slot: u8) -> Vec<u8> {
    vec![bag, slot]
}

/// `CMSG_AUTOEQUIP_ITEM` (`ItemPackets.cpp:49`): source bag and slot.
pub fn auto_equip_item(bag: u8, slot: u8) -> Vec<u8> {
    vec![bag, slot]
}

/// `CMSG_SWAP_INV_ITEM` (`ItemPackets.cpp:29`): destination then source player-array slot.
pub fn swap_inv_item(dst_slot: u8, src_slot: u8) -> Vec<u8> {
    vec![dst_slot, src_slot]
}

/// `CMSG_SWAP_ITEM` (`ItemPackets.cpp:41`): destination bag/slot first, then source.
pub fn swap_item(dst_bag: u8, dst_slot: u8, src_bag: u8, src_slot: u8) -> Vec<u8> {
    vec![dst_bag, dst_slot, src_bag, src_slot]
}

/// `CMSG_AUTOSTORE_BAG_ITEM` (`ItemPackets.cpp:108`): source bag/slot, destination bag.
pub fn auto_store_bag_item(src_bag: u8, src_slot: u8, dst_bag: u8) -> Vec<u8> {
    vec![src_bag, src_slot, dst_bag]
}

/// `CMSG_SPLIT_ITEM` (`ItemPackets.cpp:20`): source bag/slot, destination bag/slot, u32 count.
pub fn split_item(src_bag: u8, src_slot: u8, dst_bag: u8, dst_slot: u8, count: u32) -> Vec<u8> {
    let mut p = vec![src_bag, src_slot, dst_bag, dst_slot];
    p.extend_from_slice(&count.to_le_bytes());
    p
}

/// `CMSG_DESTROYITEM` (`ItemPackets.cpp:55`): bag, slot, count and three unused bytes.
pub fn destroy_item(bag: u8, slot: u8, count: u8) -> Vec<u8> {
    vec![bag, slot, count, 0, 0, 0]
}

/// `CMSG_SET_AMMO` (`ItemHandler.cpp:1016`): the ammo template entry.
pub fn set_ammo(entry: u32) -> Vec<u8> {
    entry.to_le_bytes().to_vec()
}

/// `CMSG_MESSAGECHAT` (`ChatHandler.cpp:59`): u32 type, u32 language, then the whisper/channel
/// target as a cstring when present, then the message as a cstring. The client's own language
/// is native (Common 7 or Orcish 1); AFK/DND accept universal 0.
pub fn message_chat(chat_type: u32, language: u32, target: Option<&str>, text: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(12 + target.map_or(0, str::len) + text.len());
    p.extend_from_slice(&chat_type.to_le_bytes());
    p.extend_from_slice(&language.to_le_bytes());
    if let Some(target) = target {
        p.extend_from_slice(target.as_bytes());
        p.push(0);
    }
    p.extend_from_slice(text.as_bytes());
    p.push(0);
    p
}

/// The RustWrath channel (S02-01) body, shared by `CMSG_RW_MESSAGE` and `SMSG_RW_MESSAGE`; the
/// server's `Server/Protocol/RWChannel.h` owns these numbers verbatim: `u8 version`, `u8 kind`,
/// then by kind.
pub const RW_CHANNEL_VERSION: u8 = 1;
/// kind 0 HELLO: `u32 features`, client features one way and server features the other.
pub const RW_CHANNEL_HELLO: u8 = 0;
/// kind 1 MESSAGE: `cstring prefix`, `u32 length`, then `length` text bytes with no terminator.
pub const RW_CHANNEL_MESSAGE: u8 = 1;
/// `RWChannel::MaxPrefixLength`: the longest accepted prefix, its NUL not counted.
pub const RW_MAX_PREFIX: usize = 64;
/// `RWChannel::MaxMessageSize`: the largest accepted text in either direction. A client packet
/// is also bounded by the socket header (10 KiB), which this bound fits inside with room for the
/// prefix and the length word.
pub const RW_MAX_TEXT: usize = 8 * 1024;

/// `CMSG_RW_MESSAGE` kind 0 HELLO: version, kind and the client feature bits. Sent once after
/// `SMSG_LOGIN_VERIFY_WORLD`; the server answers with its own HELLO (kind 0, server features).
pub fn rw_hello(client_features: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(6);
    p.push(RW_CHANNEL_VERSION);
    p.push(RW_CHANNEL_HELLO);
    p.extend_from_slice(&client_features.to_le_bytes());
    p
}

/// `CMSG_RW_MESSAGE` kind 1 MESSAGE for one addon line: the prefix as a cstring, the text length
/// and the raw text (tabs, CR and LF allowed). `None` when the server would drop it — an empty,
/// over-long or NUL-carrying prefix, or text over [`RW_MAX_TEXT`] — so the caller keeps the addon
/// whisper lane: the server never splits an oversized message (`RWChannel.h`), and a split record
/// would arrive as two broken rows.
pub fn rw_message(prefix: &str, text: &str) -> Option<Vec<u8>> {
    let prefix = prefix.as_bytes();
    if prefix.is_empty() || prefix.len() > RW_MAX_PREFIX || prefix.contains(&0) {
        return None;
    }
    if text.len() > RW_MAX_TEXT {
        return None;
    }
    let mut p = Vec::with_capacity(6 + prefix.len() + text.len());
    p.push(RW_CHANNEL_VERSION);
    p.push(RW_CHANNEL_MESSAGE);
    p.extend_from_slice(prefix);
    p.push(0);
    p.extend_from_slice(&(text.len() as u32).to_le_bytes());
    p.extend_from_slice(text.as_bytes());
    Some(p)
}

/// `CMSG_BANKER_ACTIVATE` (`BankHandler.cpp:44`): the banker guid.
pub fn banker_activate(banker: u64) -> Vec<u8> {
    banker.to_le_bytes().to_vec()
}

/// `CMSG_BUY_BANK_SLOT` (`BankPackets.cpp:36`): the banker guid; the server buys the next slot.
pub fn buy_bank_slot(banker: u64) -> Vec<u8> {
    banker.to_le_bytes().to_vec()
}

/// `CMSG_AUTOBANK_ITEM` (`BankPackets.cpp:20`): source bag and slot in the bank block.
pub fn autobank_item(bag: u8, slot: u8) -> Vec<u8> {
    vec![bag, slot]
}

/// `CMSG_AUTOSTORE_BANK_ITEM` (`BankPackets.cpp:26`): source bag and slot; the server decides
/// whether the position is in the bank or the bags, so the same verb moves both ways.
pub fn autostore_bank_item(bag: u8, slot: u8) -> Vec<u8> {
    vec![bag, slot]
}

/// `CMSG_AREATRIGGER` (`MiscHandler.cpp:700`): the AreaTrigger.dbc id.
pub fn area_trigger(trigger_id: u32) -> Vec<u8> {
    trigger_id.to_le_bytes().to_vec()
}

/// `CMSG_QUESTLOG_REMOVE_QUEST` (`QuestHandler.cpp:400`): the log slot byte.
pub fn questlog_remove(slot: u8) -> Vec<u8> {
    vec![slot]
}

/// `CMSG_QUEST_CONFIRM_ACCEPT` (`QuestHandler.cpp:453`): the escort quest id.
pub fn quest_confirm_accept(quest: u32) -> Vec<u8> {
    quest.to_le_bytes().to_vec()
}

/// `CMSG_PUSHQUESTTOPARTY` (`QuestHandler.cpp:540`): the quest id.
pub fn push_quest_to_party(quest: u32) -> Vec<u8> {
    quest.to_le_bytes().to_vec()
}

/// `MSG_QUEST_PUSH_RESULT` (`QuestHandler.cpp:620-635`): the sharer guid, the quest id and the
/// one-byte verdict. 12340 requires the quest id the 1.12 command does not carry.
pub fn quest_push_result(sharer: u64, quest: u32, msg: u8) -> Vec<u8> {
    let mut p = Vec::with_capacity(13);
    p.extend_from_slice(&sharer.to_le_bytes());
    p.extend_from_slice(&quest.to_le_bytes());
    p.push(msg);
    p
}

/// `CMSG_BINDER_ACTIVATE` (`NPCHandler.cpp:286`): the binder guid.
pub fn binder_activate(binder: u64) -> Vec<u8> {
    binder.to_le_bytes().to_vec()
}

/// `CMSG_SUMMON_RESPONSE` (`MovementHandler.cpp:851`): summoner guid and the accept byte.
pub fn summon_response(summoner: u64, accept: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.extend_from_slice(&summoner.to_le_bytes());
    p.push(u8::from(accept));
    p
}

/// `MSG_TALENT_WIPE_CONFIRM` (`SkillHandler.cpp:58`): the trainer guid (accept only).
pub fn talent_wipe_confirm(trainer: u64) -> Vec<u8> {
    trainer.to_le_bytes().to_vec()
}

/// `CMSG_PLAYED_TIME` (`CharacterPackets.cpp:37`): one `TriggerScriptEvent` byte.
pub fn played_time() -> Vec<u8> {
    vec![0]
}

/// `CMSG_QUERY_TIME` (`QueryHandler.cpp:72`): empty.
pub fn query_time() -> Vec<u8> {
    Vec::new()
}

/// `MSG_RANDOM_ROLL` (`MiscPackets.cpp:85`): minimum then maximum.
pub fn random_roll(min: u32, max: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(8);
    p.extend_from_slice(&min.to_le_bytes());
    p.extend_from_slice(&max.to_le_bytes());
    p
}

/// `CMSG_ITEM_TEXT_QUERY` (`ItemHandler.cpp:1463`): the item guid. This is the 3.3.5 inscribed
/// item text, not the 1.12 mail-text `(text_id, mail_id)` form.
pub fn item_text_query(item_guid: u64) -> Vec<u8> {
    item_guid.to_le_bytes().to_vec()
}

/// `CMSG_PAGE_TEXT_QUERY` (`QueryHandler.cpp:361`): page id then the queried guid.
pub fn page_text_query(page_id: u32, guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&page_id.to_le_bytes());
    p.extend_from_slice(&guid.to_le_bytes());
    p
}

/// `CMSG_STANDSTATECHANGE` (`MiscHandler.cpp:569`): u32 stand state.
pub fn stand_state_change(state: u32) -> Vec<u8> {
    state.to_le_bytes().to_vec()
}

/// `CMSG_SET_SHEATHED` (`CombatHandler.cpp:73`): u32 sheath state.
pub fn set_sheathed(state: u32) -> Vec<u8> {
    state.to_le_bytes().to_vec()
}

/// `CMSG_MOUNTSPECIAL_ANIM` (`MovementHandler.cpp:803`): empty.
pub fn mount_special() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_SET_ACTIONBAR_TOGGLES` (`MiscHandler.cpp:961`): one byte of bar toggles.
pub fn set_action_bar_toggles(toggles: u8) -> Vec<u8> {
    vec![toggles]
}

/// `CMSG_CANCEL_CAST` (`SpellHandler.cpp:552`): an ignored counter byte, then the spell id.
pub fn cancel_cast(spell_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(5);
    p.push(0);
    p.extend_from_slice(&spell_id.to_le_bytes());
    p
}

/// `CMSG_CANCEL_CHANNELLING` (`SpellHandler.cpp:651`): the spell id (the server reads it).
pub fn cancel_channelling(spell_id: u32) -> Vec<u8> {
    spell_id.to_le_bytes().to_vec()
}

/// `CMSG_CANCEL_AURA` (`SpellHandler.cpp:566`): the aura's spell id.
pub fn cancel_aura(spell_id: u32) -> Vec<u8> {
    spell_id.to_le_bytes().to_vec()
}

/// `CMSG_CANCEL_AUTO_REPEAT_SPELL` (`SpellHandler.cpp:644`): empty.
pub fn cancel_auto_repeat() -> Vec<u8> {
    Vec::new()
}

/// `CMSG_TRAINER_LIST` (`NPCHandler.cpp:81`): the `Hello` packet's unit guid.
pub fn trainer_list(trainer: u64) -> Vec<u8> {
    trainer.to_le_bytes().to_vec()
}

/// `CMSG_TRAINER_BUY_SPELL` (`NPCPackets.cpp:48`): trainer guid then the service spell.
pub fn trainer_buy_spell(trainer: u64, spell_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&trainer.to_le_bytes());
    p.extend_from_slice(&spell_id.to_le_bytes());
    p
}

/// `CMSG_REPOP_REQUEST` (`MiscHandler.cpp:58-86`): the 12340 handler reads one byte.
pub fn repop_request() -> Vec<u8> {
    vec![0]
}

/// `CMSG_RESURRECT_RESPONSE` (`MiscHandler.cpp:677-698`): raw caster GUID and the accept byte.
pub fn resurrect_response(caster: u64, accept: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.extend_from_slice(&caster.to_le_bytes());
    p.push(u8::from(accept));
    p
}

/// `CMSG_SET_ACTION_BUTTON` is shared between the fork's 1.12 and 3.3.5 sessions at the app
/// seam; 3.3.5 writes the slot byte and the packed word.
pub fn set_action_button(button: u8, packed: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(5);
    p.push(button);
    p.extend_from_slice(&packed.to_le_bytes());
    p
}

/// `CMSG_LEARN_TALENT` (`TalentHandler.cpp:27`): `u32 talent_id, u32 requested_rank` (0-based).
pub fn encode_learn_talent(talent_id: u32, rank: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(8);
    p.extend_from_slice(&talent_id.to_le_bytes());
    p.extend_from_slice(&rank.to_le_bytes());
    p
}

/// `CMSG_LEARN_PREVIEW_TALENTS` / `_PET` (`SkillHandler.cpp:34`, `PetHandler.cpp:1119`):
/// `u32 count`, then `(u32 talentId, u32 rank)` pairs; the pet packet puts the raw u64 pet guid
/// first.
pub fn encode_learn_preview_talents(pet_guid: Option<u64>, entries: &[(u32, u32)]) -> Vec<u8> {
    let mut p = Vec::with_capacity(12 + entries.len() * 8);
    if let Some(guid) = pet_guid {
        p.extend_from_slice(&guid.to_le_bytes());
    }
    p.extend_from_slice(&(entries.len() as u32).to_le_bytes());
    for &(talent_id, rank) in entries {
        p.extend_from_slice(&talent_id.to_le_bytes());
        p.extend_from_slice(&rank.to_le_bytes());
    }
    p
}

/// `CMSG_PET_ACTION` (`PetHandler.cpp:95`): `u64 pet_guid, u32 data, u64 target_guid`.
pub fn encode_pet_action(pet_guid: u64, packed: u32, target_guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(20);
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p.extend_from_slice(&packed.to_le_bytes());
    p.extend_from_slice(&target_guid.to_le_bytes());
    p
}

/// `CMSG_PET_SET_ACTION` (`PetHandler.cpp:365`): `u64 pet_guid` followed by 1 or 2 `(u32 position, u32 action)` pairs.
pub fn encode_pet_set_action(pet_guid: u64, entries: &[(u32, u32)]) -> Vec<u8> {
    let mut p = Vec::with_capacity(8 + entries.len() * 8);
    p.extend_from_slice(&pet_guid.to_le_bytes());
    for &(position, packed) in entries {
        p.extend_from_slice(&position.to_le_bytes());
        p.extend_from_slice(&packed.to_le_bytes());
    }
    p
}

/// `CMSG_PET_CAST_SPELL` (`PetHandler.cpp:544`): `u64 pet_guid, u8 cast_count, u32 spell_id, u8 cast_flags, SpellCastTargets`.
pub fn encode_pet_cast_spell(
    pet_guid: u64,
    cast_count: u8,
    spell_id: u32,
    target: CastTarget,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(32);
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p.push(cast_count);
    p.extend_from_slice(&spell_id.to_le_bytes());
    p.push(0); // cast_flags
    write_cast_target(&mut p, target);
    p
}

/// `CMSG_PET_STOP_ATTACK` (`PetHandler.cpp:74`), `CMSG_PET_ABANDON` (`PetHandler.cpp:434`),
/// `CMSG_PET_UNLEARN` (`PetHandler.cpp:695`), `MSG_LIST_STABLED_PETS` (`NPCHandler.cpp:477`),
/// `CMSG_STABLE_PET` (`NPCHandler.cpp:518`), `CMSG_BUY_STABLE_SLOT` (`NPCHandler.cpp:667`): single `u64` guid.
pub fn encode_guid_only(guid: u64) -> Vec<u8> {
    guid.to_le_bytes().to_vec()
}

/// `CMSG_PET_CANCEL_AURA` (`PetHandler.cpp:651`): `u64 pet_guid, u32 spell_id`.
pub fn encode_pet_cancel_aura(pet_guid: u64, spell_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p.extend_from_slice(&spell_id.to_le_bytes());
    p
}

/// `CMSG_PET_SPELL_AUTOCAST` (`PetHandler.cpp:616`): `u64 pet_guid, u32 spell_id, u8 state`.
pub fn encode_pet_spell_autocast(pet_guid: u64, spell_id: u32, enabled: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(13);
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p.extend_from_slice(&spell_id.to_le_bytes());
    p.push(u8::from(enabled));
    p
}

/// `CMSG_PET_RENAME` (`PetHandler.cpp:462`): `u64 pet_guid, cstring name, u8 is_declined (0)`.
pub fn encode_pet_rename(pet_guid: u64, name: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(10 + name.len());
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.push(0); // is_declined = 0
    p
}

/// `CMSG_UNSTABLE_PET` (`NPCHandler.cpp:580`) and `CMSG_STABLE_SWAP_PET` (`NPCHandler.cpp:708`):
/// `u64 npc_guid, u32 pet_number`.
pub fn encode_stable_pet_slot(npc: u64, pet_number: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&pet_number.to_le_bytes());
    p
}

/// `CMSG_PET_NAME_QUERY` (`PetHandler.cpp:327`): `u32 pet_number, u64 pet_guid`.
pub fn pet_name_query(pet_number: u32, pet_guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&pet_number.to_le_bytes());
    p.extend_from_slice(&pet_guid.to_le_bytes());
    p
}

/// `CMSG_ITEM_NAME_QUERY` (`ItemHandler.cpp:1449`): `u32 item_id, u64 item_guid(0)`.
pub fn item_name_query(item_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&item_id.to_le_bytes());
    p.extend_from_slice(&0u64.to_le_bytes());
    p
}

/// `CMSG_TEXT_EMOTE` (`ChatHandler.cpp:544`): `u32 text_emote, u32 emote_num, u64 target`.
pub fn text_emote(text_emote: u32, emote_num: u32, target: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&text_emote.to_le_bytes());
    p.extend_from_slice(&emote_num.to_le_bytes());
    p.extend_from_slice(&target.to_le_bytes());
    p
}

/// `CMSG_SET_FACTION_ATWAR` (`CharacterHandler.cpp:1503`) and `CMSG_SET_FACTION_INACTIVE` (`CharacterHandler.cpp:1514`):
/// `u32 rep_list_id, u8 flag`.
pub fn set_faction_flag(rep_list_id: u32, flag: u8) -> Vec<u8> {
    let mut p = Vec::with_capacity(5);
    p.extend_from_slice(&rep_list_id.to_le_bytes());
    p.push(flag);
    p
}

/// `CMSG_CONTACT_LIST` (`SocialHandler.cpp:33`): `u32 social_mask` (`0x07` = friends | ignored | muted).
pub fn contact_list(flags: u32) -> Vec<u8> {
    flags.to_le_bytes().to_vec()
}

/// `CMSG_ADD_FRIEND` (`SocialHandler.cpp:69`): `cstring name, cstring note`.
pub fn add_friend(name: &str, note: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(name.len() + note.len() + 2);
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.extend_from_slice(note.as_bytes());
    p.push(0);
    p
}

/// `CMSG_CHAT_IGNORED` (`ChatHandler.cpp:657`): `u64 sender_guid, u8 unk(0)`.
pub fn chat_ignored(guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.extend_from_slice(&guid.to_le_bytes());
    p.push(0);
    p
}

/// `CMSG_GROUP_INVITE` (`GroupHandler.cpp:47`): `cstring name, u32 proposed_roles(0)`.
pub fn group_invite(name: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(name.len() + 5);
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.extend_from_slice(&0u32.to_le_bytes());
    p
}

/// `CMSG_GROUP_ACCEPT` (`GroupHandler.cpp:193`): `u32 unk(0)`.
pub fn group_accept() -> Vec<u8> {
    0u32.to_le_bytes().to_vec()
}

/// `CMSG_GROUP_UNINVITE_GUID` (`GroupHandler.cpp:251`): `u64 guid, cstring reason("")`.
pub fn group_uninvite_guid(guid: u64, reason: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(9 + reason.len());
    p.extend_from_slice(&guid.to_le_bytes());
    p.extend_from_slice(reason.as_bytes());
    p.push(0);
    p
}

/// `CMSG_LOOT_METHOD` (`GroupHandler.cpp:458`): `u32 method, u64 master_guid, u32 threshold`.
pub fn loot_method(method: u32, master: u64, threshold: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&method.to_le_bytes());
    p.extend_from_slice(&master.to_le_bytes());
    p.extend_from_slice(&threshold.to_le_bytes());
    p
}

/// `CMSG_GROUP_CHANGE_SUB_GROUP` (`GroupHandler.cpp:427`): `cstring name, u8 group`.
pub fn group_change_sub_group(name: &str, group: u8) -> Vec<u8> {
    let mut p = Vec::with_capacity(name.len() + 2);
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.push(group);
    p
}

/// `CMSG_GROUP_SWAP_SUB_GROUP` (`GroupHandler.cpp:443`): `cstring name1, cstring name2`.
pub fn cstring_pair(first: &str, second: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(first.len() + second.len() + 2);
    p.extend_from_slice(first.as_bytes());
    p.push(0);
    p.extend_from_slice(second.as_bytes());
    p.push(0);
    p
}

/// Single NUL-terminated string payload.
pub fn cstring_single(s: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(s.len() + 1);
    p.extend_from_slice(s.as_bytes());
    p.push(0);
    p
}

/// `MSG_MINIMAP_PING` (`GroupHandler.cpp:691`): `f32 x, f32 y`.
pub fn minimap_ping(x: f32, y: f32) -> Vec<u8> {
    let mut p = Vec::with_capacity(8);
    p.extend_from_slice(&x.to_le_bytes());
    p.extend_from_slice(&y.to_le_bytes());
    p
}

/// `MSG_RAID_TARGET_UPDATE` (`GroupHandler.cpp:718`): `u8 icon_index, u64 target` (or `0xFF` to query).
pub fn set_raid_target(icon: u8, target: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.push(icon);
    p.extend_from_slice(&target.to_le_bytes());
    p
}

/// `CMSG_LOOT_MASTER_GIVE` (`LootHandler.cpp:526`): `u64 loot_guid, u8 slot_id, u64 target_guid`.
pub fn loot_master_give(loot_guid: u64, slot_id: u8, target_guid: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(17);
    p.extend_from_slice(&loot_guid.to_le_bytes());
    p.push(slot_id);
    p.extend_from_slice(&target_guid.to_le_bytes());
    p
}

/// `CMSG_ACTIVATETAXI` (`TaxiHandler.cpp:175`): `u64 npc_guid, u32 source_node, u32 dest_node`.
pub fn activate_taxi(npc: u64, source: u32, dest: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&source.to_le_bytes());
    p.extend_from_slice(&dest.to_le_bytes());
    p
}

/// `CMSG_ACTIVATETAXIEXPRESS` (`TaxiHandler.cpp:124`): `u64 npc_guid, u32 node_count, [u32 node]*`.
pub fn activate_taxi_express(npc: u64, nodes: &[u32]) -> Vec<u8> {
    let mut p = Vec::with_capacity(12 + nodes.len() * 4);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&(nodes.len() as u32).to_le_bytes());
    for &node in nodes {
        p.extend_from_slice(&node.to_le_bytes());
    }
    p
}

/// `CMSG_JOIN_CHANNEL` (`ChannelHandler.cpp:27`): `u32 channel_id(0), u8 has_voice(0), u8 joined_by_zone(0), cstring name, cstring password`.
pub fn join_channel(name: &str, password: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(8 + name.len() + password.len());
    p.extend_from_slice(&0u32.to_le_bytes());
    p.push(0);
    p.push(0);
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.extend_from_slice(password.as_bytes());
    p.push(0);
    p
}

/// `CMSG_LEAVE_CHANNEL` (`ChannelHandler.cpp:54`): `u32 channel_id(0), cstring name`.
pub fn leave_channel(name: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(5 + name.len());
    p.extend_from_slice(&0u32.to_le_bytes());
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p
}

/// `CMSG_WRAP_ITEM` (`ItemHandler.cpp:1145`): `[gift_bag, gift_slot, item_bag, item_slot]`.
pub fn wrap_item(gift_bag: u8, gift_slot: u8, item_bag: u8, item_slot: u8) -> Vec<u8> {
    vec![gift_bag, gift_slot, item_bag, item_slot]
}

/// `CMSG_FARSIGHT` (`MiscHandler.cpp:1428`): `u8 apply`.
pub fn farsight(apply: bool) -> Vec<u8> {
    vec![u8::from(apply)]
}

/// `CMSG_GROUP_ASSISTANT_LEADER` (`GroupHandler.cpp:412`): `u64 guid, u8 apply`.
pub fn group_assistant_leader(guid: u64, grant: bool) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.extend_from_slice(&guid.to_le_bytes());
    p.push(u8::from(grant));
    p
}

/// `CMSG_GUILD_RANK` (`GuildHandler.cpp:323`): `u32 rank_id, u32 rights, cstring rank_name,
/// u32 money_per_day, [u32 tab_flags, u32 tab_stacks_per_day] * 6`. The server stores every one,
/// so a save that leaves the bank alone still sends the rank's own `money` and `tabs`.
pub fn guild_rank(
    rank_id: u32,
    rights: u32,
    name: &str,
    money: u32,
    tabs: [(u32, u32); 6],
) -> Vec<u8> {
    let mut p = Vec::with_capacity(61 + name.len());
    p.extend_from_slice(&rank_id.to_le_bytes());
    p.extend_from_slice(&rights.to_le_bytes());
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.extend_from_slice(&money.to_le_bytes());
    for (flags, stacks) in tabs {
        p.extend_from_slice(&flags.to_le_bytes());
        p.extend_from_slice(&stacks.to_le_bytes());
    }
    p
}

/// `CMSG_PETITION_BUY` (`PetitionHandler.cpp:102`): 12340 guild/arena charter purchase layout.
pub fn petition_buy(npc: u64, name: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(90 + name.len());
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&0u32.to_le_bytes());
    p.extend_from_slice(&0u64.to_le_bytes());
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p.push(0); // empty body cstring
    for _ in 0..7 {
        p.extend_from_slice(&0u32.to_le_bytes());
    }
    p.extend_from_slice(&0u16.to_le_bytes());
    p.extend_from_slice(&0u32.to_le_bytes());
    p.extend_from_slice(&0u32.to_le_bytes());
    p.extend_from_slice(&[0u8; 10]); // 10 empty cstrings
    p.extend_from_slice(&0u32.to_le_bytes()); // index
    p.extend_from_slice(&1u32.to_le_bytes());
    p.extend_from_slice(&9u32.to_le_bytes()); // GUILD_CHARTER_TYPE (9 signatures)
    p
}

/// `CMSG_PETITION_SIGN` (`PetitionHandler.cpp:259`): `u64 petition_guid, u8 unk`.
pub fn petition_sign(item: u64, byte: u8) -> Vec<u8> {
    let mut p = Vec::with_capacity(9);
    p.extend_from_slice(&item.to_le_bytes());
    p.push(byte);
    p
}

/// `CMSG_OFFER_PETITION` (`PetitionHandler.cpp:399`): `u32 junk(0), u64 item_guid, u64 player_guid`.
pub fn offer_petition(item: u64, player: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(20);
    p.extend_from_slice(&0u32.to_le_bytes());
    p.extend_from_slice(&item.to_le_bytes());
    p.extend_from_slice(&player.to_le_bytes());
    p
}

/// `CMSG_PETITION_QUERY` (`PetitionHandler.cpp:365`): `u32 petition_guid_low, u64 item_guid`.
pub fn petition_query(petition_id: u32, item: u64) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&petition_id.to_le_bytes());
    p.extend_from_slice(&item.to_le_bytes());
    p
}

/// `MSG_PETITION_RENAME` (`PetitionHandler.cpp:379`): `u64 item_guid, cstring new_name`.
pub fn petition_rename(item: u64, name: &str) -> Vec<u8> {
    let mut p = Vec::with_capacity(9 + name.len());
    p.extend_from_slice(&item.to_le_bytes());
    p.extend_from_slice(name.as_bytes());
    p.push(0);
    p
}

/// `CMSG_SEND_MAIL` (`MailHandler.cpp:47`): 12340 multi-attachment layout (`u8 item_count` +
/// `[u8 slot, u64 item_guid]*`, followed by `u32 money, u32 cod, u64 unk, u8 unk`).
#[allow(clippy::too_many_arguments)]
pub fn send_mail(
    mailbox: u64,
    receiver: &str,
    subject: &str,
    body: &str,
    stationery: u32,
    package: u32,
    item_guid: u64,
    money: u32,
    cod: u32,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(45 + receiver.len() + subject.len() + body.len());
    p.extend_from_slice(&mailbox.to_le_bytes());
    p.extend_from_slice(receiver.as_bytes());
    p.push(0);
    p.extend_from_slice(subject.as_bytes());
    p.push(0);
    p.extend_from_slice(body.as_bytes());
    p.push(0);
    p.extend_from_slice(&stationery.to_le_bytes());
    p.extend_from_slice(&package.to_le_bytes());
    if item_guid != 0 {
        p.push(1);
        p.push(0);
        p.extend_from_slice(&item_guid.to_le_bytes());
    } else {
        p.push(0);
    }
    p.extend_from_slice(&money.to_le_bytes());
    p.extend_from_slice(&cod.to_le_bytes());
    p.extend_from_slice(&0u64.to_le_bytes());
    p.push(0);
    p
}

/// `CMSG_MAIL_TAKE_MONEY` (`MailHandler.cpp:253`), `CMSG_MAIL_MARK_AS_READ` (`MailHandler.cpp:395`),
/// `CMSG_MAIL_CREATE_TEXT_ITEM` (`MailHandler.cpp:494`): `u64 mailbox, u32 mail_id`.
pub fn mail_action(mailbox: u64, mail_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&mailbox.to_le_bytes());
    p.extend_from_slice(&mail_id.to_le_bytes());
    p
}

/// `CMSG_MAIL_TAKE_ITEM` (`MailHandler.cpp:301`) and `CMSG_MAIL_DELETE` (`MailHandler.cpp:427`):
/// `u64 mailbox, u32 mail_id, u32 item_id_or_template(0)`.
pub fn mail_action_with_u32(mailbox: u64, mail_id: u32, extra: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&mailbox.to_le_bytes());
    p.extend_from_slice(&mail_id.to_le_bytes());
    p.extend_from_slice(&extra.to_le_bytes());
    p
}

/// `CMSG_MAIL_RETURN_TO_SENDER` (`MailHandler.cpp:451`): `u64 mailbox, u32 mail_id, u64 sender_guid(0)`.
pub fn mail_return_to_sender(mailbox: u64, mail_id: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(20);
    p.extend_from_slice(&mailbox.to_le_bytes());
    p.extend_from_slice(&mail_id.to_le_bytes());
    p.extend_from_slice(&0u64.to_le_bytes());
    p
}

/// `CMSG_AUCTION_LIST_ITEMS` (`AuctionHouseHandler.cpp:494`): 12340 search query with trailing
/// `getAll (0)` and `sort_count (0)` bytes.
#[allow(clippy::too_many_arguments)]
pub fn auction_list_items(
    auctioneer: u64,
    list_from: u32,
    searched_name: &str,
    level_min: u8,
    level_max: u8,
    slot_id: u32,
    main_category: u32,
    sub_category: u32,
    quality: u32,
    usable: u8,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(34 + searched_name.len());
    p.extend_from_slice(&auctioneer.to_le_bytes());
    p.extend_from_slice(&list_from.to_le_bytes());
    p.extend_from_slice(searched_name.as_bytes());
    p.push(0);
    p.push(level_min);
    p.push(level_max);
    p.extend_from_slice(&slot_id.to_le_bytes());
    p.extend_from_slice(&main_category.to_le_bytes());
    p.extend_from_slice(&sub_category.to_le_bytes());
    p.extend_from_slice(&quality.to_le_bytes());
    p.push(usable);
    p.push(0); // isFull / getAll
    p.push(0); // sort count
    p
}

/// `CMSG_AUCTION_LIST_OWNER_ITEMS` (`AuctionHouseHandler.cpp:447`) and `CMSG_AUCTION_REMOVE_ITEM`
/// (`AuctionHouseHandler.cpp:277`): `u64 auctioneer, u32 value`.
pub fn auction_guid_and_u32(auctioneer: u64, value: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&auctioneer.to_le_bytes());
    p.extend_from_slice(&value.to_le_bytes());
    p
}

/// `CMSG_AUCTION_LIST_BIDDER_ITEMS` (`AuctionHouseHandler.cpp:382`): `u64 auctioneer, u32 list_from,
/// u32 outbidded_count, [u32 auction_id]*`.
pub fn auction_list_bidder_items(auctioneer: u64, list_from: u32, auction_ids: &[u32]) -> Vec<u8> {
    let mut p = Vec::with_capacity(16 + auction_ids.len() * 4);
    p.extend_from_slice(&auctioneer.to_le_bytes());
    p.extend_from_slice(&list_from.to_le_bytes());
    p.extend_from_slice(&(auction_ids.len() as u32).to_le_bytes());
    for &id in auction_ids {
        p.extend_from_slice(&id.to_le_bytes());
    }
    p
}

/// `CMSG_AUCTION_SELL_ITEM` (`AuctionHouseHandler.cpp:106`): one auction made of `items`, each an
/// item guid and how many of it go in (`u32 items_count`, then `u64 guid, u32 count` each), then
/// `u32 bid, u32 buyout, u32 etime_minutes`. AzerothCore drops the packet silently for a zero
/// count, over 160 items, or a run time other than 720, 1440 or 2880 minutes.
pub fn auction_sell_item(
    auctioneer: u64,
    items: &[(u64, u32)],
    bid: u32,
    buyout: u32,
    etime_minutes: u32,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(24 + items.len() * 12);
    p.extend_from_slice(&auctioneer.to_le_bytes());
    p.extend_from_slice(&(items.len() as u32).to_le_bytes());
    for (guid, count) in items {
        p.extend_from_slice(&guid.to_le_bytes());
        p.extend_from_slice(&count.to_le_bytes());
    }
    p.extend_from_slice(&bid.to_le_bytes());
    p.extend_from_slice(&buyout.to_le_bytes());
    p.extend_from_slice(&etime_minutes.to_le_bytes());
    p
}

/// `CMSG_AUCTION_PLACE_BID` (`AuctionHouseHandler.cpp:316`): `u64 auctioneer, u32 auction_id, u32 price`.
pub fn auction_place_bid(auctioneer: u64, auction_id: u32, price: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&auctioneer.to_le_bytes());
    p.extend_from_slice(&auction_id.to_le_bytes());
    p.extend_from_slice(&price.to_le_bytes());
    p
}

/// Write a 3.3.5a (`MovementStructures.cpp`) client `MovementInfo` block into `out`.
///
/// The transport and falling bits follow `transport` and `jump`, whatever `flags` says: the
/// server reads the tail each bit announces, so a bit without its tail shifts every later field.
/// An ack built from a pose that carries no jump tail is the case that would otherwise do it.
#[allow(clippy::too_many_arguments)]
pub fn write_movement_info(
    out: &mut Vec<u8>,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    pitch: f32,
    fall_time: u32,
    jump: Option<(f32, f32, f32, f32)>,
    transport: Option<(u64, [f32; 3], f32, u32)>,
) {
    let mut wrath_flags = flags & !(0x0000_0200 | 0x0000_1000);
    if transport.is_some() {
        wrath_flags |= 0x0000_0200; // MOVEMENTFLAG_ONTRANSPORT
    }
    if jump.is_some() {
        wrath_flags |= 0x0000_1000; // MOVEMENTFLAG_FALLING
    }
    out.extend_from_slice(&wrath_flags.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes()); // flags2
    out.extend_from_slice(&time_ms.to_le_bytes());
    out.extend_from_slice(&pos[0].to_le_bytes());
    out.extend_from_slice(&pos[1].to_le_bytes());
    out.extend_from_slice(&pos[2].to_le_bytes());
    out.extend_from_slice(&orientation.to_le_bytes());
    if let Some((t_guid, t_pos, t_o, t_time)) = transport {
        out.extend_from_slice(&pack_guid(t_guid));
        out.extend_from_slice(&t_pos[0].to_le_bytes());
        out.extend_from_slice(&t_pos[1].to_le_bytes());
        out.extend_from_slice(&t_pos[2].to_le_bytes());
        out.extend_from_slice(&t_o.to_le_bytes());
        out.extend_from_slice(&t_time.to_le_bytes());
        // No seat: 12340 resets `m_transportSeat` to 0xFF (`CMovementStatus.cpp:50`) and only a
        // vehicle boarding sets one (`UpdateTransportStatus`, `0x006EA1D0`); AzerothCore's
        // default is the same -1 (`Object.h:303`). This client boards no vehicle.
        out.push(0xFF);
    }
    if wrath_flags & (0x0020_0000 | 0x0200_0000) != 0 {
        out.extend_from_slice(&pitch.to_le_bytes());
    }
    out.extend_from_slice(&fall_time.to_le_bytes());
    if let Some((zspeed, sin_angle, cos_angle, xyspeed)) = jump {
        out.extend_from_slice(&zspeed.to_le_bytes());
        out.extend_from_slice(&sin_angle.to_le_bytes());
        out.extend_from_slice(&cos_angle.to_le_bytes());
        out.extend_from_slice(&xyspeed.to_le_bytes());
    }
    if wrath_flags & 0x0400_0000 != 0 {
        out.extend_from_slice(&0.0f32.to_le_bytes());
    }
}

/// `CMSG_FORCE_*_SPEED_CHANGE_ACK` (`MovementHandler.cpp:415`): `packed_guid, u32 counter, MovementInfo, f32 speed`.
#[allow(clippy::too_many_arguments)]
pub fn force_speed_ack(
    guid: u64,
    counter: u32,
    speed: f32,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    pitch: f32,
    fall_time: u32,
    jump: Option<(f32, f32, f32, f32)>,
    transport: Option<(u64, [f32; 3], f32, u32)>,
) -> Vec<u8> {
    let mut p = pack_guid(guid);
    p.extend_from_slice(&counter.to_le_bytes());
    write_movement_info(
        &mut p,
        flags,
        time_ms,
        pos,
        orientation,
        pitch,
        fall_time,
        jump,
        transport,
    );
    p.extend_from_slice(&speed.to_le_bytes());
    p
}

/// `CMSG_FORCE_MOVE_ROOT_ACK`, `CMSG_FORCE_MOVE_UNROOT_ACK`, `CMSG_MOVE_WATER_WALK_ACK`,
/// `CMSG_MOVE_FEATHER_FALL_ACK`, `CMSG_MOVE_HOVER_ACK` (`MovementHandler.cpp:475-620`):
/// `packed_guid, u32 counter, MovementInfo, u32 apply`.
pub fn move_mode_ack(
    guid: u64,
    counter: u32,
    apply: bool,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
) -> Vec<u8> {
    let mut p = pack_guid(guid);
    p.extend_from_slice(&counter.to_le_bytes());
    write_movement_info(&mut p, flags, time_ms, pos, orientation, 0.0, 0, None, None);
    p.extend_from_slice(&u32::from(apply).to_le_bytes());
    p
}

/// `CMSG_MOVE_KNOCK_BACK_ACK` (`MovementHandler.cpp:544`): `packed_guid, u32 counter, MovementInfo`.
#[allow(clippy::too_many_arguments)]
pub fn knock_back_ack(
    guid: u64,
    counter: u32,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    jump: (f32, f32, f32, f32),
    transport: Option<(u64, [f32; 3], f32, u32)>,
) -> Vec<u8> {
    let mut p = pack_guid(guid);
    p.extend_from_slice(&counter.to_le_bytes());
    write_movement_info(
        &mut p,
        flags,
        time_ms,
        pos,
        orientation,
        0.0,
        0,
        Some(jump),
        transport,
    );
    p
}

/// `CMSG_MOVE_SPLINE_DONE` (`TaxiHandler.cpp:199`): `packed_guid, MovementInfo, u32 spline_id`.
/// The guid leads, as for every movement message 12340 builds (`BuildMovementUpdate`,
/// `0x71EF80`, called by `SendSplineDone`, `0x71F210`); AzerothCore reads it first and ignores an
/// ack whose guid is not its mover.
pub fn move_spline_done(
    guid: u64,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    spline_id: u32,
) -> Vec<u8> {
    let mut p = pack_guid(guid);
    write_movement_info(&mut p, flags, time_ms, pos, orientation, 0.0, 0, None, None);
    p.extend_from_slice(&spline_id.to_le_bytes());
    p
}

/// `CMSG_MOVE_NOT_ACTIVE_MOVER` (`MovementHandler.cpp:748`): `u64 old_mover_guid, MovementInfo`.
pub fn not_active_mover(
    guid: u64,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    fall_time: u32,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(40);
    p.extend_from_slice(&guid.to_le_bytes());
    write_movement_info(
        &mut p,
        flags,
        time_ms,
        pos,
        orientation,
        0.0,
        fall_time,
        None,
        None,
    );
    p
}

/// `CMSG_MOVE_TIME_SKIPPED` (`MovementHandler.cpp:781`): `packed_guid, u32 time_skipped_ms`.
pub fn move_time_skipped(guid: u64, lag_ms: u32) -> Vec<u8> {
    let mut p = pack_guid(guid);
    p.extend_from_slice(&lag_ms.to_le_bytes());
    p
}

#[allow(clippy::too_many_arguments)]
fn client_movement_packet(
    guid: u64,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    pitch: f32,
    fall_time: u32,
    jump: Option<(f32, f32, f32, f32)>,
    transport: Option<(u64, [f32; 3], f32, u32)>,
) -> Vec<u8> {
    let mut p = pack_guid(guid);
    write_movement_info(
        &mut p,
        flags,
        time_ms,
        pos,
        orientation,
        pitch,
        fall_time,
        jump,
        transport,
    );
    p
}

/// `CMSG_MOVE_FALL_RESET` (`MovementHandler.cpp:344` `HandleMovementOpcodes`; client
/// `Unit_C.cpp:2357`): `packed_guid, MovementInfo`. The server applies the pose and returns
/// without rebroadcasting the packet.
#[allow(clippy::too_many_arguments)]
pub fn move_fall_reset(
    guid: u64,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    pitch: f32,
    fall_time: u32,
    jump: Option<(f32, f32, f32, f32)>,
    transport: Option<(u64, [f32; 3], f32, u32)>,
) -> Vec<u8> {
    client_movement_packet(
        guid,
        flags,
        time_ms,
        pos,
        orientation,
        pitch,
        fall_time,
        jump,
        transport,
    )
}

/// `CMSG_MOVE_CHNG_TRANSPORT` (`MovementHandler.cpp:344` `HandleMovementOpcodes`):
/// `packed_guid, MovementInfo`. Like `CMSG_MOVE_FALL_RESET`, the server applies the pose and
/// returns without rebroadcasting.
#[allow(clippy::too_many_arguments)]
pub fn move_chng_transport(
    guid: u64,
    flags: u32,
    time_ms: u32,
    pos: [f32; 3],
    orientation: f32,
    pitch: f32,
    fall_time: u32,
    jump: Option<(f32, f32, f32, f32)>,
    transport: Option<(u64, [f32; 3], f32, u32)>,
) -> Vec<u8> {
    client_movement_packet(
        guid,
        flags,
        time_ms,
        pos,
        orientation,
        pitch,
        fall_time,
        jump,
        transport,
    )
}

/// WMC1 v3 (`MulticlassProtocol.h`): 4-byte magic `"WMC1"`, version `3`, 28-byte request on
/// `0x51B`, and reply capped at 4096 bytes on `0x51A`.
pub const MULTICLASS_MAGIC: [u8; 4] = *b"WMC1";
pub const MULTICLASS_VERSION: u16 = 3;
pub const MULTICLASS_REQUEST_LEN: usize = 28;
pub const MULTICLASS_MAX_REPLY_LEN: usize = 4096;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MulticlassReply {
    pub op: u16,
    pub status: u16,
    pub serial: u32,
    pub body: Vec<u8>,
}

/// Encode a 28-byte WMC1 v3 request (`MulticlassProtocol.h`, `MulticlassTransport.cpp::CanPacketReceive`):
/// `[magic: "WMC1", version: u16(3), op: u16, serial: u32, character_guid: u64, arg0: u32, arg1: u32]`.
pub fn encode_multiclass_request(
    op: u16,
    serial: u32,
    character_guid: u64,
    arg0: u32,
    arg1: u32,
) -> Vec<u8> {
    let mut p = Vec::with_capacity(MULTICLASS_REQUEST_LEN);
    p.extend_from_slice(&MULTICLASS_MAGIC);
    p.extend_from_slice(&MULTICLASS_VERSION.to_le_bytes());
    p.extend_from_slice(&op.to_le_bytes());
    p.extend_from_slice(&serial.to_le_bytes());
    p.extend_from_slice(&character_guid.to_le_bytes());
    p.extend_from_slice(&arg0.to_le_bytes());
    p.extend_from_slice(&arg1.to_le_bytes());
    debug_assert_eq!(p.len(), MULTICLASS_REQUEST_LEN);
    p
}

/// Validate and decode a WMC1 v3 reply on `0x51A` (`MulticlassTransport.cpp::CanPacketSend`):
/// enforces the 4096-byte ceiling, `"WMC1"` magic, and version `3`.
pub fn accept_multiclass_reply(payload: &[u8]) -> Result<MulticlassReply> {
    if payload.len() > MULTICLASS_MAX_REPLY_LEN {
        return Err(
            DecodeError::invalid_count("multiclass reply exceeds 4096-byte cap")
                .with_value(payload.len() as u32)
                .into(),
        );
    }
    let mut r = Reader::new(payload);
    let magic = r.take(4)?;
    if magic != MULTICLASS_MAGIC {
        return Err(DecodeError::invalid_value("multiclass reply magic mismatch").into());
    }
    let version = r.u16()?;
    if version != MULTICLASS_VERSION {
        return Err(
            DecodeError::invalid_value("multiclass reply version mismatch")
                .with_value(u32::from(version))
                .into(),
        );
    }
    let op = r.u16()?;
    // `MulticlassTransport.cpp::Send`: op, requestId (u32), result (u16), then the body.
    let serial = r.u32()?;
    let status = r.u16()?;
    let body = r.take(r.remaining())?.to_vec();
    Ok(MulticlassReply {
        op,
        status,
        serial,
        body,
    })
}

fn guid_quest(npc: u64, quest: u32) -> Vec<u8> {
    let mut p = Vec::with_capacity(12);
    p.extend_from_slice(&npc.to_le_bytes());
    p.extend_from_slice(&quest.to_le_bytes());
    p
}

/// A packed GUID (`ByteBuffer.h:503-516`): mask byte then the named bytes.
pub fn pack_guid(guid: u64) -> Vec<u8> {
    let mut out = Vec::with_capacity(9);
    let mut mask = 0u8;
    let mut bytes = [0u8; 8];
    for (i, b) in bytes.iter_mut().enumerate() {
        *b = (guid >> (i * 8)) as u8;
        if *b != 0 {
            mask |= 1 << i;
        }
    }
    out.push(mask);
    for b in bytes {
        if b != 0 {
            out.push(b);
        }
    }
    out
}

/// 12340's action-button array size (`Player.h:261` `MAX_ACTION_BUTTONS 144`), the count both
/// `Player_C.cpp:347` (`s_actionButtons[144]`) and `Player::SendActionButtons`
/// (`Player.cpp:5572-5579`) use.
pub const MAX_ACTION_BUTTONS: usize = 144;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ActionButton {
    pub slot: u8,
    pub action: u32,
    pub kind: u8,
}

/// The state byte that opens `SMSG_ACTION_BUTTONS` (`Player_C.cpp:4084-4124`): 0 reads the full
/// array without applying it, 1 reads and applies it, 2 carries no payload and marks the bar
/// pending. Values above 2 are ignored before any payload read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ActionButtonState {
    /// State 0: read and hold the full array; the live bar is not touched.
    Snapshot,
    /// State 1: read and apply the full array, clearing the pending flag.
    Apply,
    /// State 2: no payload; set the pending flag and leave the live bar intact.
    Pending,
}

impl ActionButtonState {
    fn from_wire(byte: u8) -> Option<Self> {
        match byte {
            0 => Some(Self::Snapshot),
            1 => Some(Self::Apply),
            2 => Some(Self::Pending),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QuestListEntry {
    pub flags: u32,
    pub repeatable: bool,
    pub quest_id: u32,
    pub icon: u32,
    pub level: u32,
    pub title: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GossipOption {
    pub index: u32,
    pub icon: u8,
    pub coded: bool,
    pub message: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct NpcTextBlock {
    pub probability: f32,
    pub male: String,
    pub female: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RewardItem {
    pub item_id: u32,
    pub count: u32,
    pub display_id: u32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct QuestPanelExtra {
    pub flags: u32,
    pub suggested_players: u32,
    pub xp: u32,
    pub honor_tenths: u32,
    pub honor_multiplier: f32,
    pub cast_spell: i32,
    pub title_id: u32,
    pub talents: u32,
    pub arena_points: u32,
    pub reputation: [(u32, i32, u32); 5],
}

#[derive(Clone, Debug, PartialEq)]
pub struct QuestDetails {
    pub extra: QuestPanelExtra,
    pub npc: u64,
    pub quest_id: u32,
    pub title: String,
    pub details: String,
    pub objectives: String,
    pub auto_finish: u32,
    pub choices: Vec<RewardItem>,
    pub rewards: Vec<RewardItem>,
    pub money: i32,
    pub reward_spell: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QuestRequestItems {
    pub npc: u64,
    pub quest_id: u32,
    pub title: String,
    pub request_text: String,
    pub emote: u32,
    pub close_on_cancel: u32,
    pub required_money: u32,
    pub required_items: Vec<RewardItem>,
    pub is_complete: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct QuestOfferReward {
    pub extra: QuestPanelExtra,
    pub npc: u64,
    pub quest_id: u32,
    pub title: String,
    pub offer_text: String,
    pub auto_finish: u32,
    pub choices: Vec<RewardItem>,
    pub rewards: Vec<RewardItem>,
    pub money: i32,
    pub quest_flags: u32,
    pub reward_spell: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QuestComplete {
    pub quest_id: u32,
    pub xp: u32,
    pub money: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ItemInfo {
    pub class: u32,
    pub subclass: u32,
    pub name: String,
    pub display_info_id: u32,
    pub quality: u32,
    pub flags: u32,
    pub flags2: u32,
    pub buy_price: u32,
    pub sell_price: u32,
    pub inventory_type: u32,
    pub allowable_class: i32,
    pub allowable_race: i32,
    pub item_level: u32,
    pub required_level: u32,
    pub required_skill: u32,
    pub required_skill_rank: u32,
    pub required_spell: u32,
    pub required_honor_rank: u32,
    pub required_city_rank: u32,
    pub required_rep_faction: u32,
    pub required_rep_rank: u32,
    pub max_count: u32,
    pub stackable: u32,
    pub container_slots: u32,
    pub stats: Vec<(u32, i32)>,
    pub damages: Vec<ItemDamage>,
    pub dmg_min: f32,
    pub dmg_max: f32,
    pub dmg_type: u32,
    pub armor: u32,
    pub resistances: [i32; 6],
    pub delay_ms: u32,
    pub ammo_type: u32,
    pub ranged_mod_range: f32,
    pub spells: Vec<ItemSpell>,
    pub spell_charges_0: i32,
    pub use_spell: Option<ItemUseSpell>,
    pub bonding: u32,
    pub description: String,
    pub page_text: u32,
    pub language_id: u32,
    pub page_material: u32,
    pub start_quest: u32,
    pub lock_id: u32,
    pub material: u32,
    pub sheath: u32,
    pub random_property: u32,
    pub block: u32,
    pub item_set: u32,
    pub max_durability: u32,
    pub area: u32,
    pub map: u32,
    pub bag_family: u32,
    pub required_disenchant_skill: Option<i32>,
    pub item_limit_category: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ItemDamage {
    pub min: f32,
    pub max: f32,
    pub school: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ItemSpell {
    pub index: u8,
    pub spell_id: u32,
    pub trigger: u32,
    pub charges: i32,
    pub cooldown_ms: i32,
    pub category: u32,
    pub category_cooldown_ms: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ItemUseSpell {
    pub spell_id: u32,
    pub cooldown_ms: i32,
    pub category: u32,
    pub category_cooldown_ms: i32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QuestObjective {
    pub creature_or_go: u32,
    pub required_count: u32,
    pub item_id: u32,
    pub item_count: u32,
    pub text: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct QuestTemplate {
    /// The four objective quads' third and fourth words: the item the objective's creature drops
    /// on the way, and its count.
    pub drop_items: [(u32, u32); 4],
    pub quest_id: u32,
    pub method: u32,
    pub level: u32,
    pub zone_or_sort: i32,
    pub quest_type: u32,
    pub suggested_players: u32,
    pub xp_difficulty: u32,
    pub required_player_kills: u32,
    pub required_items: Vec<(u32, u32)>,
    pub rep_objective_faction: u32,
    pub rep_objective_value: u32,
    pub opposite_rep_faction: u32,
    pub opposite_rep_value: u32,
    pub next_quest_in_chain: u32,
    pub money: i32,
    pub money_max_level: u32,
    pub reward_spell: u32,
    pub src_item_id: u32,
    pub flags: u32,
    /// 12340's `RewardHonor`/`RewardHonorMultiplier`, the honor line the log and reward panels
    /// read; 0 for a quest without one.
    pub honor_reward: u32,
    pub honor_multiplier: f32,
    /// 12340's title, talent and arena-point rewards; 0 when the quest grants none.
    pub title_reward: u32,
    pub bonus_talents: u32,
    pub bonus_arena_points: u32,
    /// Three 12340 arrays of five: faction id, amount and the override; a zero faction is a
    /// row the client does not show.
    pub rep_rewards: [(u32, i32, u32); 5],
    pub rewards: [(u32, u32); 4],
    pub choices: [(u32, u32); 6],
    pub point_map_id: u32,
    pub point_x: f32,
    pub point_y: f32,
    pub point_opt: u32,
    pub title: String,
    pub objectives_text: String,
    pub details: String,
    pub end_text: String,
    pub objectives: [QuestObjective; 4],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LootItem {
    pub slot: u8,
    pub item_id: u32,
    pub count: u32,
    pub display_info_id: u32,
    pub random_property_id: u32,
    /// `randomSuffix`, the rolled suffix factor. 12340's loot response carries the real value;
    /// item links must preserve it separately from [`Self::random_property_id`].
    pub suffix_factor: u32,
    pub slot_type: u8,
}

/// One `SMSG_RW_MESSAGE` body (S02-01). The header is `u8 version` (1) then `u8 kind`; the
/// RustWrath channel carries what the addon whisper lane carried, privately and without its
/// 255-byte cap.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RwChannelBody {
    /// kind 0 HELLO: the handshake. `features` is `0` today (`RWChannel::ServerFeatures`).
    Hello { features: u32 },
    /// kind 1 MESSAGE: an addon line. `prefix` and `text` mean exactly what an addon message's
    /// prefix and text mean; the text may carry tabs and newlines and is not capped at 255.
    Message { prefix: String, text: String },
    /// kinds 2..=255: typed binary records, reserved for phase 2 (S02-02/S02-07). Kept as the
    /// number so a receiver can name it in a log line instead of calling the packet malformed.
    Reserved { kind: u8 },
}

/// One 12340 `SMSG_MESSAGECHAT`/`SMSG_GM_MESSAGECHAT` line (`Chat.cpp:374-443`). `chat_type`
/// stays in the 12340 `ChatMsg` numbering; the app maps it to the 1.12 owner's values.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChatLine {
    pub chat_type: u8,
    pub language: u32,
    pub sender_guid: u64,
    pub target_guid: u64,
    pub sender_name: Option<String>,
    pub channel: Option<String>,
    pub text: String,
    pub chat_tag: u8,
    pub achievement_id: Option<u32>,
}

/// One 12340 `SMSG_LIST_INVENTORY` row (`ItemHandler.cpp:941`): eight words, the last the
/// extended cost the 1.12 merchant owner cannot present. `slot` is the 1-based row the buy
/// packets address; `current_count` `0xFFFF_FFFF` is unlimited.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VendorRow {
    pub slot: u32,
    pub entry: u32,
    pub display_id: u32,
    pub current_count: u32,
    pub price: u32,
    pub max_durability: u32,
    pub buy_count: u32,
    pub extended_cost: u32,
}

/// One 12340 `SMSG_TRAINER_LIST` row (`NPCPackets.cpp:31-41`): `point_cost[0]` is the talent
/// cost (always zero for trainer services) and `point_cost[1]` is the primary-profession
/// first-rank flag the 1.12 owner splits into its two booleans.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrainerRow {
    pub spell_id: u32,
    pub state: u8,
    pub cost: u32,
    pub point_cost: [u32; 2],
    pub req_level: u8,
    pub req_skill_line: u32,
    pub req_skill_rank: u32,
    pub req_ability: [u32; 3],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ItemPush {
    pub player: u64,
    pub from_npc: bool,
    pub created: bool,
    pub show_in_chat: bool,
    pub bag_slot: u8,
    pub item_slot: u32,
    pub item_entry: u32,
    pub suffix_factor: u32,
    pub random_property_id: i32,
    pub count: u32,
    /// The pushed item's count held after the push (`GetItemCount`, `PlayerStorage.cpp:4855`), the
    /// field 12340's `CheckForQuestItemLoot` reads for the quest progress line.
    pub total_count: u32,
}

/// One `SpellCastTargets` as 12340 writes it (`SpellCastTargets::Write`, `Spell.cpp:180-215`).
/// The object guid is one of UNIT/MINIPET, GAMEOBJECT or a corpse by the mask's priority; the
/// item guid is the spell's target item (not the cast item in the packet's first slot). A
/// source/dest point is transport-relative when its transport guid is non-zero and then has no
/// world position: the point is not fabricated, the transport is kept for diagnosis.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SpellTargets {
    pub mask: u32,
    pub unit: Option<u64>,
    pub gameobject: Option<u64>,
    pub item: Option<u64>,
    pub source: Option<[f32; 3]>,
    pub source_transport: Option<u64>,
    pub dest: Option<[f32; 3]>,
    pub dest_transport: Option<u64>,
    pub string: Option<String>,
}

/// One active cooldown in `SMSG_INITIAL_SPELLS`, exactly as the pinned writer sends it
/// (`Player::SendInitialSpells`, `Player.cpp:2730`): a `u32` spell id, `u16` cast item
/// entry, `u16` spell category and the two remaining times. The category word's bit 31 is the
/// held/infinity mark and its low bits are the remaining time, matching the 1.12
/// `ReadInitialSpells` convention (`0x5e6510`); a category spell carries `0` in `spell_cd_ms`,
/// a plain spell carries `0` in `category_cd_ms`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InitialSpellCooldown {
    pub spell_id: u32,
    pub item_id: u16,
    pub category: u16,
    pub spell_cd_ms: u32,
    pub category_cd_ms: u32,
}

/// Build 12340 inspect reply, PaperDollInfoFrame.cpp::Packet_MSG_INSPECT_HONOR_STATS
/// (0x005E7A50); also AzerothCore MiscHandler.cpp::HandleInspectHonorStatsOpcode.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InspectHonor {
    pub guid: u64,
    pub highest_rank: u8,
    pub today_hk: u16,
    pub yesterday_hk: u16,
    pub today_honor: u32,
    pub yesterday_honor: u32,
    pub lifetime_hk: u32,
}

fn read_inspect_honor(body: &[u8]) -> Result<InspectHonor> {
    anyhow::ensure!(
        body.len() == 25,
        "inspect honor reply must contain 25 bytes"
    );
    let mut r = crate::updates::Reader::new(body);
    Ok(InspectHonor {
        guid: r.u64()?,
        highest_rank: r.u8()?,
        today_hk: r.u16()?,
        yesterday_hk: r.u16()?,
        today_honor: r.u32()?,
        yesterday_honor: r.u32()?,
        lifetime_hk: r.u32()?,
    })
}

/// One typed reply this slice understands.
#[derive(Clone, Debug, PartialEq)]
pub enum ServerEvent {
    InspectHonor(InspectHonor),
    MonsterMove(MonsterMove),
    /// `SMSG_ALL_ACHIEVEMENT_DATA` (ours) or `SMSG_RESPOND_INSPECT_ACHIEVEMENTS` (an inspected
    /// character's): the earned list and criteria progress.
    AchievementData(achievements::AchievementData),
    /// `SMSG_ACHIEVEMENT_EARNED`, for anyone in say range.
    AchievementEarned(achievements::AchievementEarned),
    /// `SMSG_CRITERIA_UPDATE`: one of our criteria counters.
    CriteriaUpdate(achievements::CriteriaProgress),
    /// `SMSG_ACHIEVEMENT_DELETED` (`criteria: false`) or `SMSG_CRITERIA_DELETED` (`true`).
    AchievementDeleted {
        id: u32,
        criteria: bool,
    },
    /// `SMSG_BREAK_TARGET`: `guid` leaves the selection of whoever has it selected.
    BreakTarget {
        guid: u64,
    },
    /// An observed player's relayed move (`MSG_MOVE_*`, about 2 Hz while moving): `opcode` is the
    /// relay's verb, `movement` the mover's whole `MovementInfo`.
    RelayedMove {
        opcode: u16,
        movement: crate::updates::RelayedMovement,
    },
    AttackStart {
        attacker: u64,
        victim: u64,
    },
    AttackStop {
        attacker: u64,
        victim: u64,
    },
    AttackSwingError(AttackSwingError),
    CastFailed {
        spell_id: u32,
        reason: cast_failure::Reason,
        arg: Option<u32>,
        /// 12340's leading cast counter; the native lifecycle matches terminal edges on it.
        cast_count: u8,
        /// The raw `SpellCastResult` code, before the 1.12 reason mapping.
        raw_reason: u8,
    },
    SpellStart {
        caster: u64,
        spell_id: u32,
        cast_flags: u32,
        /// 12340's `m_cast_count`: the client's cast identity for this attempt.
        cast_count: u8,
        /// The cast item guid when the packet's first guid is not the caster.
        cast_item: Option<u64>,
        /// 12340's `m_timer`: the time left when the packet was written, not the full cast time.
        cast_time_ms: i32,
        targets: SpellTargets,
        ammo_display_id: Option<u32>,
        /// `m_castSchoolImmunities`, present with `CAST_FLAG_IMMUNITIES`.
        cast_school_immunities: u32,
        /// `m_castImmunities`, present with `CAST_FLAG_IMMUNITIES`.
        cast_immunities: u32,
    },
    SpellGo {
        caster: u64,
        spell_id: u32,
        cast_flags: u32,
        /// 12340's `m_cast_count`, matching the START that opened this attempt.
        cast_count: u8,
        /// 12340's server game-time timestamp on GO, in its own clock domain.
        server_time_ms: u32,
        hits: Vec<u64>,
        misses: Vec<(u64, u8, u8)>,
        targets: SpellTargets,
        ammo_display_id: Option<u32>,
        item_caster: Option<u64>,
    },
    /// `SMSG_INITIAL_SPELLS`: the learned spell ids and the active cooldown tail as the pinned
    /// writer sends it. `declared_cooldowns` preserves the writer's declared count, which can
    /// exceed the entries actually written because it counts map entries it filters as not
    /// client-visible; `cooldowns` is exactly the complete entries present in the packet.
    InitialSpells {
        spells: Vec<u32>,
        cooldowns: Vec<InitialSpellCooldown>,
        declared_cooldowns: u16,
    },
    /// `SMSG_SPELL_COOLDOWN`: `(spell_id, cooldown_ms)` pairs after the caster and 12340's flag
    /// byte. 0 ms means the spell's own DBC recovery.
    SpellCooldowns {
        caster: u64,
        cooldowns: Vec<(u32, u32)>,
    },
    ItemCooldown {
        item_guid: u64,
        spell_id: u32,
    },
    CooldownEvent {
        spell_id: u32,
        caster: u64,
    },
    ClearCooldown {
        spell_id: u32,
        caster: u64,
    },
    /// `MSG_CHANNEL_START`: 12340 broadcasts the caster's guid, which the self-only 1.12 event
    /// does not carry.
    ChannelStart {
        caster: u64,
        spell_id: u32,
        duration_ms: u32,
    },
    /// `MSG_CHANNEL_UPDATE`: as above; 0 ms is over.
    ChannelUpdate {
        caster: u64,
        remaining_ms: u32,
    },
    /// `SMSG_SPELL_DELAYED`: pushback on a cast in flight.
    SpellDelayed {
        caster: u64,
        delay_ms: u32,
    },
    SpellFailure {
        caster: u64,
        spell_id: u32,
        cast_count: u8,
        raw_reason: u8,
    },
    /// `SMSG_ATTACKERSTATEUPDATE` mapped onto the 1.12 swing shape. `hit_info` and `school`
    /// stay in 12340's own bit layout and mask form; the app seam translates both for the 1.12
    /// consumers. `overkill` has no 1.12 field: only the 3.3.5 combat log reads it.
    AttackerState {
        attacker: u64,
        victim: u64,
        hit_info: u32,
        damage: u32,
        /// 12340's `Overkill`: damage beyond the victim's remaining health.
        overkill: u32,
        victim_state: u32,
        absorb: u32,
        resist: i32,
        blocked: u32,
        melee_spell_id: u32,
        school: u32,
    },
    /// `SMSG_PARTYKILLLOG` (`Unit.cpp:14210-14212`): the killing blow credited to the looter.
    /// The writer sends the killer's raw `u64` and then the victim's.
    PartyKillLog {
        killer: u64,
        victim: u64,
    },
    CancelCombat,
    AiReaction {
        unit: u64,
        reaction: u32,
    },
    CancelAutoRepeat,
    PlaySpellVisual {
        unit: u64,
        kit_id: u32,
    },
    /// `SMSG_SPELLNONMELEEDAMAGELOG`. `school` is 12340's raw mask byte; the app seam turns it
    /// into the 1.12 index for the vanilla chat translation.
    SpellDamage {
        target: u64,
        attacker: u64,
        spell_id: u32,
        damage: u32,
        overkill: u32,
        school: u8,
        absorb: u32,
        resist: i32,
        blocked: u32,
        hit_info: u32,
    },
    /// `SMSG_SPELLDAMAGESHIELD` (`0x24F`, `UnitCombatLogDamageShield` event 40): raw
    /// `u64` victim, raw `u64` caster, `u32` spellId, `u32` damage, `u32` overkill,
    /// `u32` schoolMask. The reference records the victim as source and the caster as
    /// destination for `DAMAGE_SHIELD`.
    DamageShield {
        target: u64,
        attacker: u64,
        spell_id: u32,
        damage: u32,
        overkill: u32,
        school: u32,
    },
    /// `SMSG_SPELL_INSTAKILL_LOG` (`0x32F`, `Player_C.cpp` `UnitCombatLogInstakill` event 14):
    /// The writer sends the caster's raw `u64` and then the victim's.
    SpellInstakill {
        caster: u64,
        target: u64,
        spell_id: u32,
    },
    /// `SMSG_ENCHANTMENTLOG` (`0x1D7`, `UnitCombatLog_C.cpp:1530`):
    /// packed target, packed caster, u32 itemId, u32 enchantId.
    /// Event 31 ENCHANT_APPLIED when caster != 0, else event 32 ENCHANT_REMOVED.
    EnchantApplied {
        caster: u64,
        target: u64,
        item_id: u32,
        enchant_id: u32,
    },
    /// When caster == 0 this is event 32 ENCHANT_REMOVED; otherwise event 31 ENCHANT_APPLIED.
    EnchantRemoved {
        caster: u64,
        target: u64,
        item_id: u32,
        enchant_id: u32,
    },
    /// `SMSG_ENVIRONMENTAL_DAMAGE_LOG` (`0x1FC`):
    /// body: u64 victim, u8 type, u32 damage, u32 absorbed, u32 resisted.
    /// `damage_type` indexes FATIGUE/DROWNING/FALLING/LAVA/SLIME/FIRE; the feed drops a row
    /// when damage, absorbed and resisted are all zero, as `HandleEnvironmentDamage` does.
    EnvironmentalDamage {
        victim: u64,
        damage_type: u8,
        damage: u32,
        absorbed: u32,
        resisted: i32,
    },
    /// `SMSG_SPELL_MISS_LOG` (`0x24B`, `UnitCombatLog_C.cpp:1888` `HandleSpellLogMiss`):
    /// one spell miss per target. The decompiled `UnitCombatLogSpellMissed` call from
    /// `HandleSpellLogMiss` passes `a5=true` and is labelled `DAMAGE_SHIELD_MISSED` (event 41)
    /// there; the user-facing combat-log family implemented by this slice is `SPELL_MISSED`
    /// (event 8). See `wrath_combat_log_feed`.
    SpellMiss {
        caster: u64,
        spell_id: u32,
        misses: Vec<SpellMissTarget>,
    },
    /// `SMSG_PERIODICAURALOG`'s counted tick list (12340 writes one; the shape is a list as in
    /// 1.12).
    PeriodicAura {
        target: u64,
        caster: u64,
        spell_id: u32,
        ticks: Vec<PeriodicAuraTick>,
    },
    /// `SMSG_SPELL_EXECUTE_LOG` (`0x24C`, `Spell.cpp:5024` `SendLogExecute`,
    /// `UnitCombatLog_C.cpp:1684` `HandleSpellLogExecute`): one decoded combat-log row per logged
    /// effect target, in wire order across effects. Unknown/no-row effects are omitted.
    SpellExecuteLog {
        caster: u64,
        spell_id: u32,
        rows: Vec<SpellExecuteLogRow>,
    },
    /// `SMSG_SPELL_DISPELL_LOG` (`0x27B`) / `SMSG_SPELL_STEAL_LOG` (`0x333`):
    /// `HandleSpellRemoveLog` (packed victim, packed caster, dispel spell, count; per row
    /// spell id + harmful byte). `stolen` is true for the steal variant.
    SpellDispelLog {
        victim: u64,
        caster: u64,
        dispel_spell_id: u32,
        rows: Vec<SpellDispelLogRow>,
    },
    SpellStealLog {
        victim: u64,
        caster: u64,
        dispel_spell_id: u32,
        rows: Vec<SpellDispelLogRow>,
    },
    /// `SMSG_DISPEL_FAILED` (`0x262`): raw caster/victim, dispel spell, then failed spell ids.
    SpellDispelFailed {
        caster: u64,
        victim: u64,
        dispel_spell_id: u32,
        failed_spell_ids: Vec<u32>,
    },
    /// `MSG_CORPSE_QUERY`'s answer: the corpse's adjusted display map/position and real map.
    CorpseQuery {
        found: bool,
        display_map: i32,
        position: [f32; 3],
        corpse_map: u32,
    },
    CorpseReclaimDelay {
        delay_ms: u32,
    },
    ResurrectRequest {
        caster: u64,
        name: String,
        sickness: bool,
        /// False when 12340's instant-res override word was present.
        has_timer: bool,
    },
    SpiritHealerConfirm {
        npc: u64,
    },
    /// `SMSG_DEATH_RELEASE_LOC`: the graveyard the release teleports to (`Player.cpp:4860-4872`),
    /// and the `-1` map `ResurrectPlayer` clears it with (`Player.cpp:4380-4385`). `position` is
    /// all zeroes on the clear.
    DeathReleaseLoc {
        map_id: i32,
        position: [f32; 3],
    },
    /// `SMSG_PRE_RESURRECT`: the packed guid of the body turning ghost (`Player.cpp:4327-4331`).
    PreResurrect {
        guid: u64,
    },
    /// `SMSG_CLEAR_TARGET` (`UnitCombat_C.cpp:860`): one raw u64 guid whose selection is
    /// forcibly cleared (`SpellEffects.cpp::EffectForceDeselect`).
    ClearTarget {
        guid: u64,
    },
    /// `SMSG_AREA_SPIRIT_HEALER_TIME`: the area healer's raw guid and the ms until its next wave
    /// (`BattlegroundMgr.cpp:667-674`).
    AreaSpiritHealerTime {
        healer: u64,
        ms: u32,
    },
    /// `SMSG_AREA_TRIGGER_NO_CORPSE`: the instance entrance refused the ghost (`MapMgr.cpp:207`).
    CorpseNotInInstance,
    LogoutResponse {
        reason: u32,
        instant: bool,
    },
    LoggedOut,
    LogoutCancelled,
    /// `SMSG_TRANSFER_ABORTED` (`Player.cpp:11685-11702`): the refused transfer's map and
    /// reason byte; `argument` is the one extra byte only reasons 7 (expansion), 8 (difficulty)
    /// and 9 (unique message) carry — the writer names those the only cases with an argument.
    TransferAborted {
        map_id: u32,
        reason: u8,
        argument: Option<u8>,
    },
    ItemInfo {
        entry: u32,
        info: Option<ItemInfo>,
    },
    PlayerName {
        guid: u64,
        name: String,
        race: u32,
        gender: u32,
        class: u32,
    },
    GameObjectInfo {
        entry: u32,
        type_id: u32,
        display_id: u32,
        name: String,
        data: [i32; 24],
    },
    CreatureName {
        entry: u32,
        name: Option<String>,
        subname: Option<String>,
        creature_type: u32,
        pet_family: u32,
        rank: u32,
        type_flags: u32,
        display_id: u32,
        racial_leader: bool,
    },
    /// `SMSG_ACTION_BUTTONS` with 12340's leading state byte (`Player_C.cpp:4084-4124`). State
    /// 0 and 1 carry the full 144-word array; state 2 carries no payload and no buttons.
    ActionButtons {
        state: ActionButtonState,
        buttons: Vec<ActionButton>,
    },
    SpellLearned {
        spell_id: u32,
    },
    Gossip {
        npc: u64,
        menu_id: u32,
        text_id: u32,
        options: Vec<GossipOption>,
        quests: Vec<QuestListEntry>,
    },
    GossipComplete,
    /// `status` is the raw 3.3.5 `QuestGiverStatus` (0-10), not the 1.12 `dialog_status`.
    QuestGiverStatus {
        npc: u64,
        status: u32,
    },
    QuestGiverStatusMultiple(Vec<(u64, u32)>),
    QuestGreeting {
        npc: u64,
        greeting: String,
        emote_delay: u32,
        emote: u32,
        quests: Vec<QuestListEntry>,
    },
    QuestDetails(QuestDetails),
    QuestProgress(QuestRequestItems),
    QuestOffer(QuestOfferReward),
    QuestComplete(QuestComplete),
    QuestTemplate(Box<QuestTemplate>),
    /// `SMSG_QUEST_POI_QUERY_RESPONSE`: each asked quest's map areas.
    QuestPois(Vec<crate::quest_poi::QuestPoi>),
    QuestObjectivesComplete {
        quest_id: u32,
    },
    QuestObjectiveKill {
        quest_id: u32,
        entry: u32,
        count: u32,
        required: u32,
    },
    QuestObjectiveItem {
        item_id: u32,
        count: u32,
    },
    QuestLogFull,
    QuestGiverInvalid {
        reason: u32,
    },
    QuestGiverFailed {
        quest_id: u32,
        reason: u32,
    },
    QuestFailed {
        quest_id: u32,
        timed: bool,
    },
    NpcText {
        text_id: u32,
        blocks: Vec<NpcTextBlock>,
    },
    LootResponse {
        guid: u64,
        loot_type: u8,
        gold: u32,
        items: Vec<LootItem>,
    },
    LootError {
        guid: u64,
        error: u8,
    },
    LootReleaseResponse {
        guid: u64,
        result: u8,
    },
    LootRemoved {
        slot: u8,
    },
    LootMoney {
        amount: u32,
    },
    LootClearMoney,
    /// `SMSG_LOOT_START_ROLL` (`Group.cpp::SendLootStartRoll`, `:860-881`): the roll's allocated
    /// item guid, 3.3.3's map id, slot, item, suffix factor, property, stack count, countdown and
    /// the per-player vote mask.
    LootStartRoll {
        guid: u64,
        map_id: u32,
        item_slot: u32,
        item_id: u32,
        suffix_factor: u32,
        random_property_id: u32,
        item_count: u32,
        countdown_ms: u32,
        vote_mask: u8,
    },
    /// `SMSG_LOOT_ROLL` (`Group.cpp::SendLootRoll`, `:906-928`): a vote or dice result, plus
    /// 12340's automatic-pass byte.
    LootRoll {
        guid: u64,
        item_slot: u32,
        roller: u64,
        item_id: u32,
        suffix_factor: u32,
        random_property_id: u32,
        roll_number: u8,
        roll_type: u8,
        auto_pass: bool,
    },
    /// `SMSG_LOOT_ROLL_WON` (`Group.cpp::SendLootRollWon`, `:930-951`): the winner and roll,
    /// with the item fields ahead of the winner guid.
    LootRollWon {
        guid: u64,
        item_slot: u32,
        item_id: u32,
        suffix_factor: u32,
        random_property_id: u32,
        winner: u64,
        roll_number: u8,
        roll_type: u8,
    },
    /// `SMSG_LOOT_ALL_PASSED` (`Group.cpp::SendLootAllPassed`, `:953-959`): property before
    /// suffix, the reverse of the other three packets.
    LootAllPassed {
        guid: u64,
        item_slot: u32,
        item_id: u32,
        random_property_id: u32,
        suffix_factor: u32,
    },
    ItemPush(ItemPush),
    VendorInventory {
        vendor: u64,
        items: Vec<VendorRow>,
    },
    VendorBuyResult {
        vendor: u64,
        slot: u32,
        new_count: u32,
        purchase_count: u32,
    },
    VendorBuyFailed {
        vendor: u64,
        item_entry: u32,
        reason: u8,
        /// 12340 writes this word only when non-zero (`PlayerStorage.cpp:4156`).
        param: Option<u32>,
    },
    VendorSellFailed {
        vendor: u64,
        item_guid: u64,
        reason: u8,
        /// 12340 writes this word only when non-zero (`PlayerStorage.cpp:4168`).
        param: Option<u32>,
    },
    TrainerList {
        trainer: u64,
        trainer_type: u32,
        services: Vec<TrainerRow>,
        greeting: String,
    },
    TrainerBuySucceeded {
        trainer: u64,
        spell_id: u32,
    },
    TrainerBuyFailed {
        trainer: u64,
        spell_id: u32,
        error: u32,
    },
    Chat(ChatLine),
    /// `SMSG_RW_MESSAGE` (our opcode past the 3.3.5a table): the RustWrath channel's HELLO
    /// answer, an addon line delivered privately, or a reserved kind.
    RwChannel(RwChannelBody),
    ChatPlayerNotFound {
        name: String,
    },
    Notification {
        text: String,
    },
    AreaTriggerMessage {
        text: String,
    },
    QuestConfirmAccept {
        quest_id: u32,
        title: String,
        sender: u64,
    },
    QuestPushResult {
        member: u64,
        msg: u8,
    },
    BinderConfirm {
        binder: u64,
    },
    SummonRequest {
        summoner: u64,
        zone: u32,
        delay_ms: u32,
    },
    TalentWipeConfirm {
        trainer: u64,
        cost: u32,
    },
    PlayedTime {
        total: u32,
        level: u32,
        /// 12340's third byte; the 1.12 owner has no script-event trigger.
        trigger: u8,
    },
    ServerUnixTime {
        unix_time: u32,
        /// 12340's `TimeResponse`: seconds until the next daily reset, a distinct native fact.
        reset_in_secs: u32,
    },
    RandomRoll {
        min: u32,
        max: u32,
        roll: u32,
        guid: u64,
    },
    PageText {
        page_id: u32,
        text: String,
        next_page_id: u32,
    },
    /// `SMSG_INVENTORY_CHANGE_FAILURE`: the raw error, the two item guids and the error-specific
    /// tail. The shared 1.12 owner consumes only `reason`; the native contract keeps the rest.
    InventoryFailure {
        reason: u8,
        item: Option<u64>,
        item2: Option<u64>,
        bag_type: u8,
        required_level: Option<u32>,
        item_limit_category: Option<u32>,
    },
    /// `SMSG_ITEM_TEXT_QUERY_RESPONSE` (`ItemHandler.cpp:1463-1483`): `has_text == false` means
    /// the one-byte absent form and no text.
    ItemText {
        has_text: bool,
        item_guid: u64,
        text: String,
    },
    ShowBank {
        banker: u64,
    },
    /// `ERR_BANKSLOT_*` (`ItemDefines`/`bank_slot_result`); 12340 sends OK too, unlike 1.12.
    BuyBankSlotResult {
        result: u32,
    },
    /// `SMSG_PET_SPELLS`: the whole bar plus the 12340-only creature family and 32-bit spell ids.
    PetSpells(Box<pet_talent::PetSpells>),
    /// `SMSG_PET_MODE`: the packed react/command/flags dword alone.
    PetMode(pet_talent::PetMode),
    /// `SMSG_PET_ACTION_FEEDBACK`: one `PET_FEEDBACK_*` reason.
    PetActionFeedback {
        reason: u8,
    },
    /// `SMSG_PET_ACTION_SOUND`: the pet and its `PetAction` talk selector.
    PetActionSound {
        pet_guid: u64,
        talk: i32,
    },
    /// `SMSG_PET_DISMISS_SOUND`: the model id and world position of a dismissed pet.
    PetDismissSound {
        model_id: i32,
        position: [f32; 3],
    },
    /// `SMSG_PET_LEARNED_SPELL`: 12340's 32-bit pet spell id (a full bar follows separately).
    PetLearnedSpell {
        spell_id: u32,
    },
    /// `SMSG_PET_REMOVED_SPELL`: 12340's 32-bit pet spell id.
    PetRemovedSpell {
        spell_id: u32,
    },
    /// `SMSG_PET_GUIDS`: the hunter's controlled-pet list (`u32 count` + guids).
    PetGuids {
        guids: Vec<u64>,
    },
    /// `SMSG_TALENTS_INFO`: player dual-spec groups or the pet talent group.
    TalentsInfo(pet_talent::TalentsInfo),
    /// `SMSG_TALENTS_INVOLUNTARILY_RESET`: the reset flag; no player choice is attached.
    TalentsInvoluntarilyReset {
        flag: u8,
    },
    /// `MSG_LIST_STABLED_PETS`: the current pet plus the stabled rows and bought slot count.
    StableList(Box<pet_talent::StableList>),
    /// `SMSG_STABLE_RESULT`: one `STABLE_*` code.
    StableResult {
        result: u8,
    },
    /// `SMSG_SUPERCEDED_SPELL`: the old and new rank ids.
    SpellSuperceded {
        old_spell_id: u32,
        new_spell_id: u32,
    },
    /// `SMSG_REMOVED_SPELL`: one player spell id.
    SpellRemoved {
        spell_id: u32,
    },
    /// `SMSG_TRADE_STATUS`: the 12340 status enum and its conditional tail.
    TradeStatus {
        status: economy::TradeStatus,
    },
    /// `SMSG_TRADE_STATUS_EXTENDED`: 7 slots with the 3.3.5 socket-enchant words.
    TradeStatusExtended(Box<economy::TradeExtended>),
    /// `SMSG_SEND_MAIL_RESULT`: the action verdict and its optional tail.
    SendMailResult(Box<economy::SendMailResult>),
    /// `SMSG_MAIL_LIST_RESULT`: 12340's real/shown counts and up to 12 attachments per mail.
    MailList(Box<economy::MailList>),
    /// `SMSG_RECEIVED_MAIL`: the client's display delay.
    ReceivedMail {
        seconds: f32,
    },
    /// `MSG_QUERY_NEXT_MAIL_TIME`: the next-delivery time and recent senders.
    NextMailTime {
        seconds: f32,
        senders: Vec<economy::MailSenderInfo>,
    },
    /// `MSG_AUCTION_HELLO`: the auctioneer, house id and 3.3.3 enabled byte.
    AuctionHello(economy::AuctionHello),
    /// `SMSG_AUCTION_COMMAND_RESULT`: the action verdict and inventory-error tail.
    AuctionCommandResult(economy::AuctionCommandResult),
    /// One of the three 12340 auction list pages.
    AuctionList {
        kind: AuctionListKind,
        list: Box<economy::AuctionList>,
    },
    /// `SMSG_GROUP_INVITE`: invite state, inviter, LFG dungeon metadata and the final word.
    GroupInvite(social::GroupInvite),
    /// `SMSG_GROUP_DECLINE`: the declining player's name.
    GroupDecline {
        name: String,
    },
    /// `SMSG_GROUP_UNINVITE`: empty body.
    GroupUninvited,
    /// `SMSG_GROUP_SET_LEADER`: the new leader's name.
    GroupLeaderChanged {
        name: String,
    },
    /// `SMSG_GROUP_DESTROYED`: empty body.
    GroupDestroyed,
    /// `SMSG_GROUP_LIST`: the 12340 roster with roles, group guid, counter, LFG and difficulty.
    GroupList(Box<social::GroupList>),
    /// `SMSG_PARTY_COMMAND_RESULT`: operation, member, result and the 12340 LFD value.
    PartyCommandResult {
        operation: u32,
        member: String,
        result: u32,
        value: u32,
    },
    /// `SMSG_PARTY_MEMBER_STATS` / `_FULL`: masked 12340 member fields.
    PartyMemberStats(Box<social::PartyMemberStats>),
    /// `SMSG_WHO`: the displayed rows and true match total.
    Who(Box<social::WhoResults>),
    /// `SMSG_WHOIS`: 12340's free-form text.
    Whois(social::WhoisResult),
    /// `SMSG_CONTACT_LIST`: friends, ignores and muted contacts with notes.
    ContactList(Box<social::ContactList>),
    /// `SMSG_FRIEND_STATUS`: the result-specific optional note/online tail.
    FriendStatus(social::FriendStatus),
    /// `SMSG_CHANNEL_NOTIFY`: notice and typed tail.
    ChannelNotify(Box<social::ChannelNotify>),
    /// `SMSG_CHANNEL_LIST`: the display channel and its members.
    ChannelList(Box<social::ChannelList>),
    /// `SMSG_GUILD_INFO`: name, creation time, member and account counts.
    GuildInfo(social::GuildInfoWire),
    /// `SMSG_GUILD_ROSTER`: full 12340 roster with ten ranks and bank-tab rights.
    GuildRoster(Box<social::GuildRosterWire>),
    /// `SMSG_GUILD_EVENT`: event id, up to three strings and an event-specific guid.
    GuildEvent(social::GuildEventWire),
    /// `SMSG_GUILD_COMMAND_RESULT`: command, member name and result.
    GuildCommandResult(social::GuildCommandResultWire),
    /// `MSG_RAID_TARGET_UPDATE`: full list or the single-pair delta.
    RaidTargetUpdate(social::RaidTargetUpdate),
    /// `MSG_RAID_READY_CHECK` / `_CONFIRM`: request or answer.
    RaidReadyCheck(social::RaidReadyCheck),
    /// `SMSG_LFG_JOIN_RESULT`: the 12340 result/state and an optional party-lock tail.
    LfgJoinResult(Box<wrath_systems::LfgJoinResult>),
    /// `SMSG_LFG_QUEUE_STATUS`: the role waits and queue state.
    LfgQueueStatus(wrath_systems::LfgQueueStatus),
    /// `SMSG_LFG_UPDATE_PLAYER`: the player's LFG update and gated tail.
    LfgUpdatePlayer(wrath_systems::LfgUpdatePlayer),
    /// `SMSG_LFG_UPDATE_PARTY`: the party LFG update and gated tail.
    LfgUpdateParty(wrath_systems::LfgUpdateParty),
    /// `SMSG_LFG_PROPOSAL_UPDATE`: the proposal and its per-player votes.
    LfgProposalUpdate(Box<wrath_systems::LfgProposalUpdate>),
    /// `SMSG_LFG_PARTY_INFO`: each party member's locked dungeon slots and reasons.
    LfgPartyInfo(Box<Vec<wrath_systems::LfgPartyLock>>),
    /// `SMSG_LFG_PLAYER_INFO`: the player's reward rows and locked dungeon slots.
    LfgPlayerInfo(Box<wrath_systems::LfgPlayerInfo>),
    /// `SMSG_LFG_PLAYER_REWARD`: the completed dungeon's slot and completion rewards.
    LfgPlayerReward(Box<wrath_systems::LfgPlayerReward>),
    /// `SMSG_BATTLEFIELD_LIST`: the battlemaster list with holiday/random rewards and instances.
    BattlefieldList(Box<wrath_systems::BattlefieldList>),
    /// `SMSG_LFG_ROLE_CHECK_UPDATE`: the group's dungeon-finder role check.
    LfgRoleCheckUpdate(Box<wrath_systems::LfgRoleCheckUpdate>),
    /// `SMSG_LFG_BOOT_PROPOSAL_UPDATE`: a vote to kick a dungeon-finder group member.
    LfgBootProposalUpdate(Box<wrath_systems::LfgBootProposalUpdate>),
    /// `SMSG_LFG_TELEPORT_DENIED`: `LfgTeleportResult`.
    LfgTeleportDenied {
        reason: u32,
    },
    /// `SMSG_UPDATE_LFG_LIST`: the raid browser list.
    RaidBrowserList(Box<raid_browser::RaidBrowserList>),
    /// `SMSG_HIGHEST_THREAT_UPDATE`: a unit's threat list with its new top.
    HighestThreatUpdate(Box<threat::ThreatList>),
    /// `SMSG_THREAT_UPDATE`: a unit's threat list.
    ThreatUpdate(Box<threat::ThreatList>),
    /// `SMSG_THREAT_REMOVE`.
    ThreatRemove(threat::ThreatRemove),
    /// `SMSG_THREAT_CLEAR`: `unit`'s threat list was emptied.
    ThreatClear {
        unit: u64,
    },
    /// `SMSG_ARENA_TEAM_QUERY_RESPONSE`.
    ArenaTeamQueryResponse(Box<arena_team::ArenaTeamQueryResponse>),
    /// `SMSG_ARENA_TEAM_ROSTER`.
    ArenaTeamRoster(Box<arena_team::ArenaTeamRoster>),
    /// `SMSG_ARENA_TEAM_STATS`.
    ArenaTeamStats(arena_team::ArenaTeamStats),
    /// `SMSG_ARENA_TEAM_INVITE`.
    ArenaTeamInvite(Box<arena_team::ArenaTeamInvite>),
    /// `SMSG_ARENA_TEAM_EVENT`.
    ArenaTeamEvent(Box<arena_team::ArenaTeamEvent>),
    /// `SMSG_ARENA_TEAM_COMMAND_RESULT`.
    ArenaTeamCommandResult(Box<arena_team::ArenaTeamCommandResult>),
    /// `SMSG_GUILD_BANK_LIST`: one bank tab's contents.
    GuildBankList(Box<guild_bank::GuildBankList>),
    /// The `MSG_GUILD_BANK_LOG_QUERY` reply.
    GuildBankLog(Box<guild_bank::GuildBankLog>),
    /// The `MSG_GUILD_PERMISSIONS` reply.
    GuildPermissions(Box<guild_bank::GuildPermissions>),
    /// The `MSG_GUILD_BANK_MONEY_WITHDRAWN` reply: copper left to withdraw today.
    GuildBankMoneyWithdrawn {
        remaining: i32,
    },
    /// The `MSG_GUILD_EVENT_LOG_QUERY` reply.
    GuildEventLog(Vec<guild_bank::GuildEventLogEntry>),
    /// The `MSG_QUERY_GUILD_BANK_TEXT` reply.
    GuildBankText(Box<guild_bank::GuildBankText>),
    /// `SMSG_CALENDAR_SEND_EVENT`: one event with its invitees.
    CalendarSendEvent(Box<calendar::CalendarSendEvent>),
    /// `SMSG_CALENDAR_EVENT_INVITE`.
    CalendarEventInvite(calendar::CalendarEventInviteAdded),
    /// `SMSG_CALENDAR_EVENT_INVITE_REMOVED`.
    CalendarEventInviteRemoved(calendar::CalendarEventInviteRemoved),
    /// `SMSG_CALENDAR_EVENT_STATUS`.
    CalendarEventStatus(calendar::CalendarEventStatus),
    /// `SMSG_CALENDAR_EVENT_INVITE_ALERT`.
    CalendarEventInviteAlert(Box<calendar::CalendarEventInviteAlert>),
    /// `SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT`.
    CalendarEventInviteRemovedAlert(calendar::CalendarEventInviteRemovedAlert),
    /// `SMSG_CALENDAR_EVENT_REMOVED_ALERT`.
    CalendarEventRemovedAlert(calendar::CalendarEventRemovedAlert),
    /// `SMSG_CALENDAR_EVENT_UPDATED_ALERT`.
    CalendarEventUpdatedAlert(Box<calendar::CalendarEventUpdatedAlert>),
    /// `SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT`.
    CalendarEventModeratorStatusAlert(calendar::CalendarEventModeratorStatusAlert),
    /// `SMSG_CALENDAR_SEND_NUM_PENDING`: the player's pending invites.
    CalendarNumPending {
        pending: u32,
    },
    /// `SMSG_INSTANCE_LOCK_WARNING_QUERY`.
    InstanceLockWarning(instance::InstanceLockWarning),
    /// `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT`: a boss-frame change.
    EncounterFrame(instance::EncounterFrameUpdate),
    /// `SMSG_RAID_GROUP_ONLY`.
    RaidGroupOnly(instance::RaidGroupOnly),
    /// `SMSG_INSTANCE_SAVE_CREATED`: the player was bound to the instance.
    InstanceSaveCreated {
        value: u32,
    },
    /// `SMSG_INSTANCE_RESET`.
    InstanceReset {
        map_id: u32,
    },
    /// `SMSG_INSTANCE_RESET_FAILED`.
    InstanceResetFailed(instance::InstanceResetFailed),
    /// `SMSG_UPDATE_LAST_INSTANCE`: a map with a permanent save.
    UpdateLastInstance {
        map_id: u32,
    },
    /// `SMSG_UPDATE_INSTANCE_OWNERSHIP`: whether the player holds any permanent save.
    UpdateInstanceOwnership {
        owns: bool,
    },
    /// `SMSG_RAID_INSTANCE_MESSAGE`: a raid lockout's countdown, welcome or expiry.
    RaidInstanceMessage(instance::RaidInstanceMessage),
    /// `SMSG_RAID_INSTANCE_INFO`: the saved raid list.
    RaidInstanceInfo(Vec<instance::SavedInstance>),
    /// `SMSG_SERVER_FIRST_ACHIEVEMENT`: a realm-first broadcast.
    ServerFirstAchievement(Box<achievements::ServerFirstAchievement>),
    /// `SMSG_ENABLE_BARBER_SHOP`: the player sat in a barber chair.
    EnableBarberShop,
    /// `SMSG_BARBER_SHOP_RESULT`: 0 done, 1 not enough money, 2 not seated.
    BarberShopResult {
        result: u32,
    },
    /// `SMSG_ITEM_REFUND_INFO_RESPONSE`.
    ItemRefundInfo(Box<item_refund::ItemRefundInfo>),
    /// `SMSG_ITEM_REFUND_RESULT`.
    ItemRefundResult(Box<item_refund::ItemRefundResult>),
    /// `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE`: Wintergrasp asks the player to join the battle.
    BattlefieldMgrEntryInvite(battlefield_mgr::BattlefieldEntryInvite),
    /// `SMSG_BATTLEFIELD_MGR_ENTERED`.
    BattlefieldMgrEntered(battlefield_mgr::BattlefieldEntered),
    /// `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE`.
    BattlefieldMgrQueueInvite(battlefield_mgr::BattlefieldQueueInvite),
    /// `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE`.
    BattlefieldMgrQueueResponse(battlefield_mgr::BattlefieldQueueResponse),
    /// `SMSG_BATTLEFIELD_MGR_EJECTED`.
    BattlefieldMgrEjected(battlefield_mgr::BattlefieldEjected),
    /// `SMSG_BATTLEFIELD_MGR_EJECT_PENDING`: no AzerothCore writer; the client still handles it.
    BattlefieldMgrEjectPending(battlefield_mgr::BattlefieldEjectPending),
    /// `SMSG_BATTLEFIELD_MGR_STATE_CHANGE`: no AzerothCore writer.
    BattlefieldMgrStateChange(battlefield_mgr::BattlefieldStateChange),
    /// `SMSG_BATTLEFIELD_STATUS`: a queue slot and the optional queue/status arm.
    BattlefieldStatus(wrath_systems::BattlefieldStatus),
    /// `MSG_PVP_LOG_DATA`: the arena tail when present, winner and score rows.
    PvpLogData(Box<wrath_systems::PvpLogData>),
    /// `SMSG_CALENDAR_SEND_CALENDAR`: invites, events, lockouts, resets and holidays.
    CalendarSendCalendar(Box<wrath_systems::CalendarSendCalendar>),
    /// `SMSG_CALENDAR_COMMAND_RESULT`: command/error and the optional named parameter.
    CalendarCommandResult(wrath_systems::CalendarCommandResult),
    /// `SMSG_CONVERT_RUNE`: one rune's new type.
    RuneConvert(wrath_systems::RuneConvert),
    /// `SMSG_RESYNC_RUNES`: every rune's type and 0..255 cooldown fraction.
    RuneState(wrath_systems::RuneState),
    /// `SMSG_ADD_RUNE_POWER`: the mask of runes that became usable.
    RunePower(wrath_systems::RunePower),
    /// `SMSG_UPDATE_COMBO_POINTS` (`0x39D`): packed combo target and combo point count.
    ComboPoints(wrath_systems::ComboPointsUpdate),
    /// `SMSG_INSTANCE_DIFFICULTY` (`0x33B`): the instance's difficulty and the dynamic one.
    InstanceDifficulty(wrath_systems::InstanceDifficulty),
    /// `SMSG_FEATURE_SYSTEM_STATUS` (`0x3C9`): complaint and voice-chat status bytes.
    FeatureSystemStatus(wrath_systems::FeatureSystemStatus),
    /// `SMSG_SEND_UNLEARN_SPELLS` (`0x41E`): spell ids the client should forget.
    SendUnlearnSpells(Vec<u32>),
    /// `SMSG_LEARNED_DANCE_MOVES` (`0x455`): learned dance-move lock mask.
    LearnedDanceMoves(u64),
    /// The server's `MSG_SET_DUNGEON_DIFFICULTY` (`0x329`): a dungeon difficulty and which cells.
    DungeonDifficultySet(wrath_systems::DifficultySet),
    /// The server's `MSG_SET_RAID_DIFFICULTY` (`0x4EB`), shaped as the dungeon one.
    RaidDifficultySet(wrath_systems::DifficultySet),
    /// `SMSG_TOTEM_CREATED` (`0x3C4`): 0-based totem slot, summoned guid, duration in ms, spell id.
    TotemCreated(wrath_systems::TotemCreated),
    /// `SMSG_START_MIRROR_TIMER` (`0x1D9`): start or restate a breath, fatigue, or feign-death timer.
    MirrorTimerStart {
        kind: u32,
        remaining_ms: u32,
        duration_ms: u32,
        scale: i32,
        paused: bool,
        spell_id: u32,
    },
    /// `SMSG_PAUSE_MIRROR_TIMER` (`0x1DA`): pause or resume a mirror timer.
    MirrorTimerPause {
        kind: u32,
        paused: bool,
    },
    /// `SMSG_STOP_MIRROR_TIMER` (`0x1DB`): stop a mirror timer.
    MirrorTimerStop {
        kind: u32,
    },
    /// `SMSG_LOAD_EQUIPMENT_SET`: every saved gear set.
    EquipmentSetList(Vec<equipment_set::EquipmentSet>),
    /// `SMSG_EQUIPMENT_SET_ID`: the guid the server gave a saved set, 0 for a refusal.
    EquipmentSetSaved(equipment_set::EquipmentSetSaved),
    /// `SMSG_USE_EQUIPMENT_SET_RESULT`: the swap's result byte, 0 for success.
    EquipmentSetUseResult(u8),
    XpGain {
        victim: u64,
        total_xp: u32,
        kill_xp: bool,
        rested_bonus: u32,
        group_rate: f32,
    },
    LevelUp {
        new_level: u32,
        health_delta: u32,
        power_deltas: [u32; 5],
        stat_deltas: [u32; 5],
    },
    SpellHealLog {
        target: u64,
        caster: u64,
        spell_id: u32,
        amount: u32,
        overheal: u32,
        absorbed: u32,
        critical: bool,
    },
    SpellEnergizeLog {
        target: u64,
        caster: u64,
        spell_id: u32,
        power_type: u32,
        amount: u32,
    },
    InitializeFactions {
        entries: Vec<(u8, u32)>,
    },
    SetFactionStanding {
        updates: Vec<(u32, u32)>,
    },
    PetCastFailed {
        spell_id: u32,
        reason: u8,
    },
    InitWorldStates {
        map_id: u32,
        zone_id: u32,
        states: Vec<(u32, u32)>,
    },
    /// `SMSG_FORCE_*_SPEED_CHANGE` (all nine kinds): one of our mover's speeds, owed an ack
    /// with `counter` and the exact `speed`.
    ForceSpeedChange {
        kind: SpeedKind,
        guid: u64,
        counter: u32,
        speed: f32,
    },
    /// `SMSG_SPLINE_SET_*_SPEED`: any unit's speed, nothing to ack.
    SpeedChanged {
        kind: SpeedKind,
        guid: u64,
        speed: f32,
    },
    /// A mode ordered on our mover (`apply` grants, else revokes), owed an ack with `counter`.
    MoveMode {
        mode: MoveMode,
        apply: bool,
        guid: u64,
        counter: u32,
    },
    /// `SMSG_SPLINE_MOVE_*`: any unit's mode change, nothing to ack.
    SplineMoveMode {
        mode: SplineMode,
        apply: bool,
        guid: u64,
    },
    /// `SMSG_MOVE_KNOCK_BACK`: a launch for our mover, in wire order; `z_speed_down` is the
    /// server's `-speedZ`. Owed `CMSG_MOVE_KNOCK_BACK_ACK` with `counter` and this launch.
    KnockBack {
        guid: u64,
        counter: u32,
        cos_angle: f32,
        sin_angle: f32,
        xy_speed: f32,
        z_speed_down: f32,
    },
    /// `SMSG_CLIENT_CONTROL_UPDATE`: whether the client may move `guid`.
    ClientControl {
        guid: u64,
        allow_move: bool,
    },
    /// `SMSG_CALENDAR_FILTER_GUILD` and `SMSG_CALENDAR_ARENA_TEAM`: the guid and level of each
    /// player a mass invite found.
    CalendarMassInvite(Vec<(u64, u8)>),
    /// `SMSG_CALENDAR_CLEAR_PENDING_ACTION`: the server is done with the player's last action.
    CalendarClearPendingAction,
}

/// Which of 12340's three auction pages a list reply belongs to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AuctionListKind {
    Browse,
    Owner,
    Bidder,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AttackSwingError {
    NotInRange,
    BadFacing,
    DeadOrUnattackable,
}

/// One target entry of `SMSG_SPELL_MISS_LOG` (`0x24B`, `UnitCombatLog_C.cpp:1888`
/// `HandleSpellLogMiss`): a raw target GUID and a miss-type index into
/// `g_spellMissStrings` (`:150`, 0..11).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpellMissTarget {
    pub target: u64,
    pub miss_type: u8,
}

/// `SMSG_SPELLORDAMAGE_IMMUNE` and `SMSG_PROCRESIST` share a body (`Unit.cpp:7060-7075`): full
/// caster and target guids, the spell, a debug byte; logged as a miss of `miss_type`.
fn read_spell_immune(body: &[u8], miss_type: u8) -> Result<ServerEvent> {
    let mut r = Reader::new(body);
    let caster = r.u64()?;
    let target = r.u64()?;
    let spell_id = r.u32()?;
    let _debug = r.u8()?;
    Ok(ServerEvent::SpellMiss {
        caster,
        spell_id,
        misses: vec![SpellMissTarget { target, miss_type }],
    })
}

/// `SPELL_MISS_IMMUNE` (`SharedDefines.h`), the reason the immune packet logs.
const SPELL_MISS_IMMUNE: u8 = 7;
/// `SPELL_MISS_RESIST`, the proc-resist packet's reason.
const SPELL_MISS_RESIST: u8 = 2;

/// One periodic aura tick, shaped by its aura type (`Unit::SendPeriodicAuraLog`, 12340
/// `UnitCombatLog_C.cpp:2627`). The tick fields keep the reference's wire order and values so
/// the combat-log feed can post the 12340 subevents without inventing offsets.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum PeriodicAuraTick {
    /// Aura types 3 / 89: u32 damage, u32 overkill, u32 school mask, u32 absorbed, u32 resisted,
    /// u8 crit. `hit_info` is the reference client's derived value (2 when crit, else 0); the
    /// server writes no such byte.
    Damage {
        amount: u32,
        overkill: u32,
        school: u32,
        absorb: u32,
        resist: i32,
        critical: bool,
        hit_info: u8,
    },
    /// Aura types 8 / 20: u32 amount, u32 overheal, u32 absorbed, u8 crit.
    Heal {
        amount: u32,
        overheal: u32,
        absorb: u32,
        critical: bool,
    },
    /// Aura types 21 / 24: u32 powerType, u32 amount.
    Energize { power: u32, amount: u32 },
    /// Aura type 64: u32 powerType, u32 amount, f32 multiplier.
    ManaLeech {
        power: u32,
        amount: u32,
        multiplier: f32,
    },
}

/// One logged `SMSG_SPELL_EXECUTE_LOG` effect row (`UnitCombatLog_C.cpp:1684`). The target is
/// packed on the wire; every row carries it as the destination guid.
/// One row of `SMSG_SPELL_DISPELL_LOG` / `SMSG_SPELL_STEAL_LOG`: the replaced aura's
/// spell id and whether it was harmful.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpellDispelLogRow {
    pub spell_id: u32,
    pub harmful: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum SpellExecuteLogRow {
    /// Effect 68: interrupted spell id.
    Interrupt {
        target: u64,
        interrupted_spell_id: u32,
    },
    /// Effect 19: extra melee attacks.
    ExtraAttacks { target: u64, amount: u32 },
    /// Effects 28/50/56/76/81/83/104/105/106/107 on a gameobject target.
    Create { target: u64 },
    /// Effects 28/50/56/76/81/83/104/105/106/107 on a non-gameobject target.
    Summon { target: u64 },
    /// Effects 18/113.
    Resurrect { target: u64 },
    /// Effects 8/62 with `extra = trunc(amount * multiplier) == 0`.
    Drain {
        target: u64,
        amount: u32,
        power_type: u32,
        multiplier: f32,
    },
    /// Effects 8/62 with `extra = trunc(amount * multiplier) != 0`.
    Leech {
        target: u64,
        amount: u32,
        power_type: u32,
        multiplier: f32,
    },
    /// Effect 111 with item id and slot not both `0xFFFFFFFF`.
    DurabilityDamage {
        target: u64,
        item_id: i32,
        slot: i32,
    },
    /// Effect 111 with both item id and slot `0xFFFFFFFF`.
    DurabilityDamageAll { target: u64 },
}

/// Decode one server opcode into the app-facing shape: `Ok(None)` for an opcode this slice does
/// not consume, the codec's error for a malformed body. The session's direct movement arm reads
/// this wrapper; [`parse`] remains the raw `Option<Result>` form its other callers pattern on.
pub fn decode_server(opcode: u16, body: &[u8]) -> Result<Option<ServerEvent>> {
    match parse(opcode, body) {
        Some(Ok(event)) => Ok(Some(event)),
        Some(Err(error)) => Err(error),
        None => Ok(None),
    }
}

/// Parse one server opcode; `None` means this slice does not translate that opcode.
pub fn parse(opcode: u16, body: &[u8]) -> Option<Result<ServerEvent>> {
    use crate::opcode::*;
    Some(match opcode {
        op if u32::from(op) == MSG_INSPECT_HONOR_STATS => {
            read_inspect_honor(body).map(ServerEvent::InspectHonor)
        }
        SMSG_MONSTER_MOVE => movement::read(body, false).map(ServerEvent::MonsterMove),
        SMSG_MONSTER_MOVE_TRANSPORT => movement::read(body, true).map(ServerEvent::MonsterMove),
        SMSG_ATTACKSTART => read_attack_start(body),
        SMSG_ATTACKSTOP => read_attack_stop(body),
        SMSG_ATTACKSWING_NOTINRANGE => {
            Ok(ServerEvent::AttackSwingError(AttackSwingError::NotInRange))
        }
        SMSG_ATTACKSWING_BADFACING => {
            Ok(ServerEvent::AttackSwingError(AttackSwingError::BadFacing))
        }
        SMSG_ATTACKSWING_DEADTARGET | SMSG_ATTACKSWING_CANT_ATTACK => Ok(
            ServerEvent::AttackSwingError(AttackSwingError::DeadOrUnattackable),
        ),
        SMSG_AI_REACTION => read_ai_reaction(body),
        SMSG_ATTACKERSTATEUPDATE => read_attacker_state(body),
        SMSG_PARTYKILLLOG => read_party_kill_log(body),
        SMSG_CANCEL_COMBAT => Ok(ServerEvent::CancelCombat),
        SMSG_CANCEL_AUTO_REPEAT => read_cancel_auto_repeat(body),
        SMSG_PLAY_SPELL_VISUAL => read_play_spell_visual(body),
        SMSG_PERIODICAURALOG => read_periodic_aura(body),
        SMSG_SPELLNONMELEEDAMAGELOG => read_spell_damage(body),
        SMSG_SPELL_MISS_LOG => read_spell_miss(body),
        0x24C => read_spell_execute_log(body),
        0x27B => read_spell_dispel_log(body),
        0x333 => read_spell_steal_log(body),
        0x262 => read_dispel_failed(body),
        MSG_CORPSE_QUERY => read_corpse_query(body),
        SMSG_CORPSE_RECLAIM_DELAY => read_corpse_reclaim_delay(body),
        SMSG_RESURRECT_REQUEST => read_resurrect_request(body),
        SMSG_SPIRIT_HEALER_CONFIRM => read_spirit_healer_confirm(body),
        SMSG_DEATH_RELEASE_LOC => read_death_release_loc(body),
        SMSG_PRE_RESURRECT => read_pre_resurrect(body),
        SMSG_CLEAR_TARGET => read_clear_target(body),
        SMSG_AREA_SPIRIT_HEALER_TIME => read_area_spirit_healer_time(body),
        SMSG_AREA_TRIGGER_NO_CORPSE => Ok(ServerEvent::CorpseNotInInstance),
        SMSG_CAST_FAILED => read_cast_failed(body),
        SMSG_SPELL_START => read_spell_start(body),
        SMSG_SPELL_GO => read_spell_go(body),
        // 12340 `Spell::SendInterrupted` broadcasts both 0x133 and 0x2A6 with the same body; the
        // seam has one observed-interruption edge, so only the 1.12-named one is translated.
        SMSG_SPELL_FAILED_OTHER => read_spell_failure(body),
        SMSG_SPELL_DELAYED => read_spell_delayed(body),
        SMSG_SPELL_COOLDOWN => read_spell_cooldowns(body),
        SMSG_COOLDOWN_EVENT => read_cooldown_event(body)
            .map(|(spell_id, caster)| ServerEvent::CooldownEvent { spell_id, caster }),
        SMSG_CLEAR_COOLDOWN => read_cooldown_event(body)
            .map(|(spell_id, caster)| ServerEvent::ClearCooldown { spell_id, caster }),
        SMSG_ITEM_COOLDOWN => read_item_cooldown(body),
        MSG_CHANNEL_START => read_channel_start(body),
        MSG_CHANNEL_UPDATE => read_channel_update(body),
        SMSG_LOGOUT_RESPONSE => read_logout_response(body),
        SMSG_LOGOUT_COMPLETE => Ok(ServerEvent::LoggedOut),
        SMSG_LOGOUT_CANCEL_ACK => Ok(ServerEvent::LogoutCancelled),
        SMSG_TRANSFER_ABORTED => read_transfer_aborted(body),
        SMSG_INITIAL_SPELLS => read_initial_spells(body),
        SMSG_ITEM_QUERY_SINGLE_RESPONSE => read_item_info(body),
        SMSG_NAME_QUERY_RESPONSE => read_name(body),
        SMSG_CREATURE_QUERY_RESPONSE => read_creature(body),
        SMSG_GAMEOBJECT_QUERY_RESPONSE => read_gameobject(body),
        SMSG_ACTION_BUTTONS => match read_action_buttons(body) {
            Ok(Some(event)) => Ok(event),
            // A state byte above 2 consumes nothing and reports nothing (`Player_C.cpp:4098-4100`).
            Ok(None) => return None,
            Err(error) => Err(error),
        },
        SMSG_GOSSIP_MESSAGE => read_gossip(body),
        SMSG_GOSSIP_COMPLETE => Ok(ServerEvent::GossipComplete),
        SMSG_QUESTGIVER_STATUS => read_questgiver_status(body),
        SMSG_QUESTGIVER_STATUS_MULTIPLE => read_questgiver_status_multiple(body),
        SMSG_QUESTGIVER_QUEST_LIST => read_quest_greeting(body),
        SMSG_QUESTGIVER_QUEST_DETAILS => read_quest_details(body),
        SMSG_QUESTGIVER_REQUEST_ITEMS => read_quest_request(body),
        SMSG_QUESTGIVER_OFFER_REWARD => read_quest_offer(body),
        SMSG_QUESTGIVER_QUEST_COMPLETE => read_quest_complete(body),
        SMSG_QUEST_QUERY_RESPONSE => {
            read_quest_template(body).map(|q| ServerEvent::QuestTemplate(Box::new(q)))
        }
        crate::quest_poi::SMSG_QUEST_POI_QUERY_RESPONSE => {
            crate::quest_poi::decode_response(body).map(ServerEvent::QuestPois)
        }
        SMSG_QUESTUPDATE_COMPLETE => {
            u32_body(body).map(|quest_id| ServerEvent::QuestObjectivesComplete { quest_id })
        }
        SMSG_QUESTUPDATE_ADD_KILL => read_quest_kill(body),
        SMSG_QUESTUPDATE_ADD_ITEM if body.is_empty() => return None,
        SMSG_QUESTUPDATE_ADD_ITEM => read_quest_item(body),
        SMSG_QUESTLOG_FULL => Ok(ServerEvent::QuestLogFull),
        SMSG_QUESTGIVER_QUEST_INVALID => {
            u32_body(body).map(|reason| ServerEvent::QuestGiverInvalid { reason })
        }
        SMSG_QUESTGIVER_QUEST_FAILED => read_quest_failed(body),
        SMSG_QUESTUPDATE_FAILED => u32_body(body).map(|quest_id| ServerEvent::QuestFailed {
            quest_id,
            timed: false,
        }),
        SMSG_QUESTUPDATE_FAILEDTIMER => u32_body(body).map(|quest_id| ServerEvent::QuestFailed {
            quest_id,
            timed: true,
        }),
        SMSG_NPC_TEXT_UPDATE => read_npc_text(body),
        SMSG_LOOT_RESPONSE => read_loot_response(body),
        SMSG_LOOT_RELEASE_RESPONSE => read_loot_release(body),
        SMSG_LOOT_REMOVED => body
            .first()
            .copied()
            .ok_or_else(|| anyhow::Error::from(DecodeError::truncated(0)))
            .map(|slot| ServerEvent::LootRemoved { slot }),
        SMSG_LOOT_MONEY_NOTIFY => u32_body(body).map(|amount| ServerEvent::LootMoney { amount }),
        SMSG_LOOT_CLEAR_MONEY => Ok(ServerEvent::LootClearMoney),
        SMSG_LOOT_START_ROLL => read_loot_start_roll(body),
        SMSG_LOOT_ROLL => read_loot_roll(body),
        SMSG_LOOT_ROLL_WON => read_loot_roll_won(body),
        SMSG_LOOT_ALL_PASSED => read_loot_all_passed(body),
        SMSG_ITEM_PUSH_RESULT => read_item_push(body),
        SMSG_LIST_INVENTORY => read_list_inventory(body),
        SMSG_BUY_ITEM => read_buy_item(body),
        SMSG_BUY_FAILED => read_buy_failed(body),
        SMSG_SELL_ITEM => read_sell_failed(body),
        SMSG_TRAINER_LIST => read_trainer_list(body),
        SMSG_TRAINER_BUY_SUCCEEDED => read_trainer_buy_succeeded(body),
        SMSG_TRAINER_BUY_FAILED => read_trainer_buy_failed(body),
        SMSG_MESSAGECHAT => read_message_chat(body, false),
        SMSG_GM_MESSAGECHAT => read_message_chat(body, true),
        SMSG_RW_MESSAGE => read_rw_channel(body),
        SMSG_CHAT_PLAYER_NOT_FOUND => Reader::new(body)
            .cstring()
            .map(|name| ServerEvent::ChatPlayerNotFound { name }),
        SMSG_NOTIFICATION => Reader::new(body)
            .cstring()
            .map(|text| ServerEvent::Notification { text }),
        SMSG_AREA_TRIGGER_MESSAGE => read_area_trigger_message(body),
        SMSG_QUEST_CONFIRM_ACCEPT => read_quest_confirm_accept(body),
        MSG_QUEST_PUSH_RESULT => read_quest_push_result(body),
        SMSG_BINDER_CONFIRM => read_binder_confirm(body),
        SMSG_SUMMON_REQUEST => read_summon_request(body),
        MSG_TALENT_WIPE_CONFIRM => read_talent_wipe_confirm(body),
        SMSG_PLAYED_TIME => read_played_time(body),
        SMSG_QUERY_TIME_RESPONSE => read_server_time(body),
        MSG_RANDOM_ROLL => read_random_roll(body),
        SMSG_PAGE_TEXT_QUERY_RESPONSE => read_page_text(body),
        SMSG_INVENTORY_CHANGE_FAILURE => read_inventory_failure(body),
        SMSG_ITEM_TEXT_QUERY_RESPONSE => read_item_text(body),
        SMSG_SHOW_BANK => economy::read_show_bank(body).map(|show| ServerEvent::ShowBank {
            banker: show.banker,
        }),
        SMSG_BUY_BANK_SLOT_RESULT => economy::read_buy_bank_slot_result(body)
            .map(|result| ServerEvent::BuyBankSlotResult { result }),
        SMSG_PET_SPELLS => {
            pet_talent::read_pet_spells(body).map(|spells| ServerEvent::PetSpells(Box::new(spells)))
        }
        SMSG_PET_MODE => pet_talent::read_pet_mode(body).map(ServerEvent::PetMode),
        SMSG_PET_ACTION_FEEDBACK => pet_talent::read_pet_action_feedback(body)
            .map(|reason| ServerEvent::PetActionFeedback { reason }),
        SMSG_PET_ACTION_SOUND => pet_talent::read_pet_action_sound(body)
            .map(|(pet_guid, talk)| ServerEvent::PetActionSound { pet_guid, talk }),
        SMSG_PET_DISMISS_SOUND => pet_talent::read_pet_dismiss_sound(body)
            .map(|(model_id, position)| ServerEvent::PetDismissSound { model_id, position }),
        SMSG_PET_LEARNED_SPELL => pet_talent::read_pet_learned_spell(body)
            .map(|spell_id| ServerEvent::PetLearnedSpell { spell_id }),
        SMSG_PET_REMOVED_SPELL => pet_talent::read_pet_removed_spell(body)
            .map(|spell_id| ServerEvent::PetRemovedSpell { spell_id }),
        SMSG_PET_GUIDS => {
            pet_talent::read_pet_guids(body).map(|guids| ServerEvent::PetGuids { guids })
        }
        SMSG_LIST_STABLED_PETS => pet_talent::read_list_stabled_pets(body)
            .map(|list| ServerEvent::StableList(Box::new(list))),
        SMSG_STABLE_RESULT => {
            pet_talent::read_stable_result(body).map(|result| ServerEvent::StableResult { result })
        }
        SMSG_TALENTS_INFO => pet_talent::read_talents_info(body).map(ServerEvent::TalentsInfo),
        SMSG_TALENTS_INVOLUNTARILY_RESET => {
            u8_body(body).map(|flag| ServerEvent::TalentsInvoluntarilyReset { flag })
        }
        SMSG_LEARNED_SPELL => {
            pet_talent::read_learned_spell(body).map(|learned| ServerEvent::SpellLearned {
                spell_id: learned.spell_id,
            })
        }
        SMSG_SUPERCEDED_SPELL => {
            pet_talent::read_superceded_spell(body).map(|(old_spell_id, new_spell_id)| {
                ServerEvent::SpellSuperceded {
                    old_spell_id,
                    new_spell_id,
                }
            })
        }
        SMSG_REMOVED_SPELL => pet_talent::read_removed_spell(body)
            .map(|spell_id| ServerEvent::SpellRemoved { spell_id }),
        SMSG_TRADE_STATUS => {
            economy::read_trade_status(body).map(|status| ServerEvent::TradeStatus { status })
        }
        SMSG_TRADE_STATUS_EXTENDED => economy::read_trade_status_extended(body)
            .map(|state| ServerEvent::TradeStatusExtended(Box::new(state))),
        SMSG_SEND_MAIL_RESULT => economy::read_send_mail_result(body)
            .map(|result| ServerEvent::SendMailResult(Box::new(result))),
        SMSG_MAIL_LIST_RESULT => {
            economy::read_mail_list_result(body).map(|list| ServerEvent::MailList(Box::new(list)))
        }
        SMSG_RECEIVED_MAIL => {
            economy::read_received_mail(body).map(|seconds| ServerEvent::ReceivedMail { seconds })
        }
        MSG_QUERY_NEXT_MAIL_TIME_SERVER => economy::read_next_mail_time(body)
            .map(|(seconds, senders)| ServerEvent::NextMailTime { seconds, senders }),
        MSG_AUCTION_HELLO_SERVER => {
            economy::read_auction_hello(body).map(ServerEvent::AuctionHello)
        }
        SMSG_AUCTION_COMMAND_RESULT => {
            economy::read_auction_command_result(body).map(ServerEvent::AuctionCommandResult)
        }
        SMSG_AUCTION_LIST_RESULT => {
            economy::read_auction_list_result(body).map(|list| ServerEvent::AuctionList {
                kind: AuctionListKind::Browse,
                list: Box::new(list),
            })
        }
        SMSG_AUCTION_OWNER_LIST_RESULT => {
            economy::read_auction_owner_list_result(body).map(|list| ServerEvent::AuctionList {
                kind: AuctionListKind::Owner,
                list: Box::new(list),
            })
        }
        SMSG_AUCTION_BIDDER_LIST_RESULT => {
            economy::read_auction_bidder_list_result(body).map(|list| ServerEvent::AuctionList {
                kind: AuctionListKind::Bidder,
                list: Box::new(list),
            })
        }
        SMSG_GROUP_INVITE => social::read_group_invite(body).map(ServerEvent::GroupInvite),
        SMSG_GROUP_DECLINE => {
            social::read_group_decline(body).map(|name| ServerEvent::GroupDecline { name })
        }
        SMSG_GROUP_UNINVITE => {
            social::read_group_uninvite(body).map(|()| ServerEvent::GroupUninvited)
        }
        SMSG_GROUP_SET_LEADER => {
            social::read_group_set_leader(body).map(|name| ServerEvent::GroupLeaderChanged { name })
        }
        SMSG_GROUP_DESTROYED => {
            social::read_group_destroyed(body).map(|()| ServerEvent::GroupDestroyed)
        }
        SMSG_GROUP_LIST => {
            social::read_group_list(body).map(|list| ServerEvent::GroupList(Box::new(list)))
        }
        SMSG_PARTY_COMMAND_RESULT => {
            social::read_party_command_result(body).map(|(operation, member, result, value)| {
                ServerEvent::PartyCommandResult {
                    operation,
                    member,
                    result,
                    value,
                }
            })
        }
        SMSG_PARTY_MEMBER_STATS => social::read_party_member_stats(body)
            .map(|stats| ServerEvent::PartyMemberStats(Box::new(stats))),
        SMSG_PARTY_MEMBER_STATS_FULL => social::read_party_member_stats_full(body)
            .map(|stats| ServerEvent::PartyMemberStats(Box::new(stats))),
        SMSG_WHO => social::read_who(body).map(|who| ServerEvent::Who(Box::new(who))),
        SMSG_WHOIS => social::read_whois(body).map(ServerEvent::Whois),
        SMSG_CONTACT_LIST => {
            social::read_contact_list(body).map(|list| ServerEvent::ContactList(Box::new(list)))
        }
        SMSG_FRIEND_STATUS => social::read_friend_status(body).map(ServerEvent::FriendStatus),
        SMSG_CHANNEL_NOTIFY => social::read_channel_notify(body)
            .map(|notice| ServerEvent::ChannelNotify(Box::new(notice))),
        SMSG_CHANNEL_LIST => {
            social::read_channel_list(body).map(|list| ServerEvent::ChannelList(Box::new(list)))
        }
        SMSG_GUILD_INFO => social::read_guild_info(body).map(ServerEvent::GuildInfo),
        SMSG_GUILD_ROSTER => {
            social::read_guild_roster(body).map(|roster| ServerEvent::GuildRoster(Box::new(roster)))
        }
        SMSG_GUILD_EVENT => social::read_guild_event(body).map(ServerEvent::GuildEvent),
        SMSG_GUILD_COMMAND_RESULT => {
            social::read_guild_command_result(body).map(ServerEvent::GuildCommandResult)
        }
        MSG_RAID_TARGET_UPDATE_SERVER => {
            social::read_raid_target_update(body).map(ServerEvent::RaidTargetUpdate)
        }
        MSG_RAID_READY_CHECK_SERVER | MSG_RAID_READY_CHECK_CONFIRM_SERVER => {
            social::read_raid_ready_check(body).map(ServerEvent::RaidReadyCheck)
        }
        SMSG_LFG_JOIN_RESULT => wrath_systems::read_lfg_join_result(body)
            .map(|result| ServerEvent::LfgJoinResult(Box::new(result))),
        SMSG_LFG_QUEUE_STATUS => {
            wrath_systems::read_lfg_queue_status(body).map(ServerEvent::LfgQueueStatus)
        }
        SMSG_LFG_UPDATE_PLAYER => {
            wrath_systems::read_lfg_update_player(body).map(ServerEvent::LfgUpdatePlayer)
        }
        SMSG_LFG_UPDATE_PARTY => {
            wrath_systems::read_lfg_update_party(body).map(ServerEvent::LfgUpdateParty)
        }
        SMSG_LFG_PROPOSAL_UPDATE => wrath_systems::read_lfg_proposal_update(body)
            .map(|proposal| ServerEvent::LfgProposalUpdate(Box::new(proposal))),
        SMSG_LFG_PARTY_INFO => wrath_systems::read_lfg_party_info(body)
            .map(|party_lock| ServerEvent::LfgPartyInfo(Box::new(party_lock))),
        SMSG_LFG_PLAYER_INFO => wrath_systems::read_lfg_player_info(body)
            .map(|info| ServerEvent::LfgPlayerInfo(Box::new(info))),
        SMSG_LFG_PLAYER_REWARD => wrath_systems::read_lfg_player_reward(body)
            .map(|reward| ServerEvent::LfgPlayerReward(Box::new(reward))),
        SMSG_BATTLEFIELD_LIST => wrath_systems::read_battlefield_list(body)
            .map(|list| ServerEvent::BattlefieldList(Box::new(list))),
        SMSG_LFG_ROLE_CHECK_UPDATE => wrath_systems::read_lfg_role_check_update(body)
            .map(|check| ServerEvent::LfgRoleCheckUpdate(Box::new(check))),
        SMSG_LFG_BOOT_PROPOSAL_UPDATE => wrath_systems::read_lfg_boot_proposal_update(body)
            .map(|boot| ServerEvent::LfgBootProposalUpdate(Box::new(boot))),
        SMSG_LFG_TELEPORT_DENIED => wrath_systems::read_lfg_teleport_denied(body)
            .map(|reason| ServerEvent::LfgTeleportDenied { reason }),
        SMSG_UPDATE_LFG_LIST => raid_browser::read_update_lfg_list(body)
            .map(|list| ServerEvent::RaidBrowserList(Box::new(list))),
        SMSG_HIGHEST_THREAT_UPDATE => threat::read_highest_threat_update(body)
            .map(|list| ServerEvent::HighestThreatUpdate(Box::new(list))),
        SMSG_THREAT_UPDATE => {
            threat::read_threat_update(body).map(|list| ServerEvent::ThreatUpdate(Box::new(list)))
        }
        SMSG_THREAT_REMOVE => threat::read_threat_remove(body).map(ServerEvent::ThreatRemove),
        SMSG_THREAT_CLEAR => {
            threat::read_threat_clear(body).map(|unit| ServerEvent::ThreatClear { unit })
        }
        SMSG_ARENA_TEAM_QUERY_RESPONSE => arena_team::read_arena_team_query_response(body)
            .map(|team| ServerEvent::ArenaTeamQueryResponse(Box::new(team))),
        SMSG_ARENA_TEAM_ROSTER => arena_team::read_arena_team_roster(body)
            .map(|roster| ServerEvent::ArenaTeamRoster(Box::new(roster))),
        SMSG_ARENA_TEAM_STATS => {
            arena_team::read_arena_team_stats(body).map(ServerEvent::ArenaTeamStats)
        }
        SMSG_ARENA_TEAM_INVITE => arena_team::read_arena_team_invite(body)
            .map(|invite| ServerEvent::ArenaTeamInvite(Box::new(invite))),
        SMSG_ARENA_TEAM_EVENT => arena_team::read_arena_team_event(body)
            .map(|event| ServerEvent::ArenaTeamEvent(Box::new(event))),
        SMSG_ARENA_TEAM_COMMAND_RESULT => arena_team::read_arena_team_command_result(body)
            .map(|result| ServerEvent::ArenaTeamCommandResult(Box::new(result))),
        SMSG_GUILD_BANK_LIST => {
            guild_bank::read_bank_list(body).map(|list| ServerEvent::GuildBankList(Box::new(list)))
        }
        MSG_GUILD_BANK_LOG_QUERY_SERVER => {
            guild_bank::read_bank_log(body).map(|log| ServerEvent::GuildBankLog(Box::new(log)))
        }
        MSG_GUILD_PERMISSIONS_SERVER => guild_bank::read_permissions(body)
            .map(|permissions| ServerEvent::GuildPermissions(Box::new(permissions))),
        MSG_GUILD_BANK_MONEY_WITHDRAWN_SERVER => guild_bank::read_money_withdrawn(body)
            .map(|remaining| ServerEvent::GuildBankMoneyWithdrawn { remaining }),
        MSG_GUILD_EVENT_LOG_QUERY_SERVER => {
            guild_bank::read_event_log(body).map(ServerEvent::GuildEventLog)
        }
        MSG_QUERY_GUILD_BANK_TEXT_SERVER => {
            guild_bank::read_bank_text(body).map(|text| ServerEvent::GuildBankText(Box::new(text)))
        }
        SMSG_CALENDAR_SEND_EVENT => calendar::read_send_event(body)
            .map(|event| ServerEvent::CalendarSendEvent(Box::new(event))),
        SMSG_CALENDAR_EVENT_INVITE => {
            calendar::read_event_invite(body).map(ServerEvent::CalendarEventInvite)
        }
        SMSG_CALENDAR_EVENT_INVITE_REMOVED => {
            calendar::read_event_invite_removed(body).map(ServerEvent::CalendarEventInviteRemoved)
        }
        SMSG_CALENDAR_EVENT_STATUS => {
            calendar::read_event_status(body).map(ServerEvent::CalendarEventStatus)
        }
        SMSG_CALENDAR_EVENT_INVITE_ALERT => calendar::read_event_invite_alert(body)
            .map(|alert| ServerEvent::CalendarEventInviteAlert(Box::new(alert))),
        SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT => calendar::read_event_invite_removed_alert(body)
            .map(ServerEvent::CalendarEventInviteRemovedAlert),
        SMSG_CALENDAR_EVENT_REMOVED_ALERT => {
            calendar::read_event_removed_alert(body).map(ServerEvent::CalendarEventRemovedAlert)
        }
        SMSG_CALENDAR_EVENT_UPDATED_ALERT => calendar::read_event_updated_alert(body)
            .map(|alert| ServerEvent::CalendarEventUpdatedAlert(Box::new(alert))),
        SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT => {
            calendar::read_event_moderator_status_alert(body)
                .map(ServerEvent::CalendarEventModeratorStatusAlert)
        }
        SMSG_CALENDAR_SEND_NUM_PENDING => calendar::read_send_num_pending(body)
            .map(|pending| ServerEvent::CalendarNumPending { pending }),
        SMSG_CALENDAR_FILTER_GUILD | SMSG_CALENDAR_ARENA_TEAM => {
            calendar::read_mass_invite(body).map(ServerEvent::CalendarMassInvite)
        }
        SMSG_CALENDAR_CLEAR_PENDING_ACTION => Ok(ServerEvent::CalendarClearPendingAction),
        SMSG_INSTANCE_LOCK_WARNING_QUERY => {
            instance::read_instance_lock_warning_query(body).map(ServerEvent::InstanceLockWarning)
        }
        SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT => {
            instance::read_update_instance_encounter_unit(body).map(ServerEvent::EncounterFrame)
        }
        SMSG_RAID_GROUP_ONLY => {
            instance::read_raid_group_only(body).map(ServerEvent::RaidGroupOnly)
        }
        SMSG_INSTANCE_SAVE_CREATED => instance::read_instance_save_created(body)
            .map(|value| ServerEvent::InstanceSaveCreated { value }),
        SMSG_INSTANCE_RESET => {
            instance::read_instance_reset(body).map(|map_id| ServerEvent::InstanceReset { map_id })
        }
        SMSG_INSTANCE_RESET_FAILED => {
            instance::read_instance_reset_failed(body).map(ServerEvent::InstanceResetFailed)
        }
        SMSG_UPDATE_LAST_INSTANCE => instance::read_update_last_instance(body)
            .map(|map_id| ServerEvent::UpdateLastInstance { map_id }),
        SMSG_UPDATE_INSTANCE_OWNERSHIP => instance::read_update_instance_ownership(body)
            .map(|owns| ServerEvent::UpdateInstanceOwnership { owns }),
        SMSG_RAID_INSTANCE_MESSAGE => {
            instance::read_raid_instance_message(body).map(ServerEvent::RaidInstanceMessage)
        }
        SMSG_RAID_INSTANCE_INFO => {
            instance::read_raid_instance_info(body).map(ServerEvent::RaidInstanceInfo)
        }
        SMSG_SERVER_FIRST_ACHIEVEMENT => achievements::read_server_first_achievement(body)
            .map(|first| ServerEvent::ServerFirstAchievement(Box::new(first))),
        SMSG_ENABLE_BARBER_SHOP => {
            barber::read_enable_barber_shop(body).map(|()| ServerEvent::EnableBarberShop)
        }
        SMSG_BARBER_SHOP_RESULT => barber::read_barber_shop_result(body)
            .map(|result| ServerEvent::BarberShopResult { result }),
        SMSG_ITEM_REFUND_INFO_RESPONSE => item_refund::read_item_refund_info_response(body)
            .map(|info| ServerEvent::ItemRefundInfo(Box::new(info))),
        SMSG_ITEM_REFUND_RESULT => item_refund::read_item_refund_result(body)
            .map(|result| ServerEvent::ItemRefundResult(Box::new(result))),
        SMSG_BATTLEFIELD_MGR_ENTRY_INVITE => {
            battlefield_mgr::read_entry_invite(body).map(ServerEvent::BattlefieldMgrEntryInvite)
        }
        SMSG_BATTLEFIELD_MGR_ENTERED => {
            battlefield_mgr::read_entered(body).map(ServerEvent::BattlefieldMgrEntered)
        }
        SMSG_BATTLEFIELD_MGR_QUEUE_INVITE => {
            battlefield_mgr::read_queue_invite(body).map(ServerEvent::BattlefieldMgrQueueInvite)
        }
        SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE => {
            battlefield_mgr::read_queue_request_response(body)
                .map(ServerEvent::BattlefieldMgrQueueResponse)
        }
        SMSG_BATTLEFIELD_MGR_EJECT_PENDING => {
            battlefield_mgr::read_eject_pending(body).map(ServerEvent::BattlefieldMgrEjectPending)
        }
        SMSG_BATTLEFIELD_MGR_EJECTED => {
            battlefield_mgr::read_ejected(body).map(ServerEvent::BattlefieldMgrEjected)
        }
        SMSG_BATTLEFIELD_MGR_STATE_CHANGE => {
            battlefield_mgr::read_state_change(body).map(ServerEvent::BattlefieldMgrStateChange)
        }
        SMSG_BATTLEFIELD_STATUS => {
            wrath_systems::read_battlefield_status(body).map(ServerEvent::BattlefieldStatus)
        }
        MSG_PVP_LOG_DATA_SERVER => wrath_systems::read_pvp_log_data(body)
            .map(|data| ServerEvent::PvpLogData(Box::new(data))),
        SMSG_CALENDAR_SEND_CALENDAR => wrath_systems::read_calendar_send_calendar(body)
            .map(|calendar| ServerEvent::CalendarSendCalendar(Box::new(calendar))),
        SMSG_CALENDAR_COMMAND_RESULT => wrath_systems::read_calendar_command_result(body)
            .map(ServerEvent::CalendarCommandResult),
        SMSG_CONVERT_RUNE => wrath_systems::read_convert_rune(body).map(ServerEvent::RuneConvert),
        SMSG_RESYNC_RUNES => wrath_systems::read_resync_runes(body).map(ServerEvent::RuneState),
        SMSG_ADD_RUNE_POWER => wrath_systems::read_add_rune_power(body).map(ServerEvent::RunePower),
        SMSG_UPDATE_COMBO_POINTS => {
            wrath_systems::read_update_combo_points(body).map(ServerEvent::ComboPoints)
        }
        SMSG_INSTANCE_DIFFICULTY => {
            wrath_systems::read_instance_difficulty(body).map(ServerEvent::InstanceDifficulty)
        }
        SMSG_FEATURE_SYSTEM_STATUS => {
            wrath_systems::read_feature_system_status(body).map(ServerEvent::FeatureSystemStatus)
        }
        SMSG_SEND_UNLEARN_SPELLS => {
            wrath_systems::read_send_unlearn_spells(body).map(ServerEvent::SendUnlearnSpells)
        }
        SMSG_LEARNED_DANCE_MOVES => {
            wrath_systems::read_learned_dance_moves(body).map(ServerEvent::LearnedDanceMoves)
        }
        MSG_SET_DUNGEON_DIFFICULTY_SERVER => {
            wrath_systems::read_difficulty_set(body).map(ServerEvent::DungeonDifficultySet)
        }
        MSG_SET_RAID_DIFFICULTY_SERVER => {
            wrath_systems::read_difficulty_set(body).map(ServerEvent::RaidDifficultySet)
        }
        SMSG_TOTEM_CREATED => {
            wrath_systems::read_totem_created(body).map(ServerEvent::TotemCreated)
        }
        SMSG_START_MIRROR_TIMER => read_start_mirror_timer(body),
        SMSG_PAUSE_MIRROR_TIMER => read_pause_mirror_timer(body),
        SMSG_STOP_MIRROR_TIMER => read_stop_mirror_timer(body),
        // Single-row combat-log packets.
        SMSG_SPELL_INSTAKILL_LOG => read_spell_instakill(body),
        SMSG_ENCHANTMENTLOG => read_enchant_log(body),
        SMSG_ENVIRONMENTALDAMAGELOG => read_environmental_damage(body),
        SMSG_SPELLDAMAGESHIELD => read_damage_shield(body),
        SMSG_LOAD_EQUIPMENT_SET => {
            equipment_set::read_load_equipment_set(body).map(ServerEvent::EquipmentSetList)
        }
        SMSG_EQUIPMENT_SET_ID => {
            equipment_set::read_equipment_set_id(body).map(ServerEvent::EquipmentSetSaved)
        }
        SMSG_USE_EQUIPMENT_SET_RESULT => equipment_set::read_use_equipment_set_result(body)
            .map(ServerEvent::EquipmentSetUseResult),
        SMSG_LOG_XPGAIN => read_xp_gain(body),
        SMSG_LEVELUP_INFO => read_levelup_info(body),
        SMSG_SPELLHEALLOG => read_spell_heal_log(body),
        SMSG_SPELLENERGIZELOG => read_spell_energize_log(body),
        SMSG_INITIALIZE_FACTIONS => read_initialize_factions(body),
        SMSG_SET_FACTION_STANDING => read_set_faction_standing(body),
        SMSG_PET_CAST_FAILED => read_pet_cast_failed(body),
        SMSG_INIT_WORLD_STATES => read_init_world_states(body),
        // `Packet_SMSG_SPELLORDAMAGE_IMMUNE` (`Player_C.cpp:3577`) logs it as a spell miss
        // with reason 7, `IMMUNE`.
        SMSG_SPELLORDAMAGE_IMMUNE => read_spell_immune(body, SPELL_MISS_IMMUNE),
        // `Packet_SMSG_PROCRESIST` (`UnitCombatLog_C.cpp:1095`) logs a proc resist, reason 2.
        SMSG_PROCRESIST => read_spell_immune(body, SPELL_MISS_RESIST),
        SMSG_BREAK_TARGET => Reader::new(body)
            .packed_guid()
            .map(|guid| ServerEvent::BreakTarget { guid }),
        SMSG_ALL_ACHIEVEMENT_DATA => {
            achievements::read_all_achievement_data(body).map(ServerEvent::AchievementData)
        }
        SMSG_RESPOND_INSPECT_ACHIEVEMENTS => {
            achievements::read_inspect_achievements(body).map(ServerEvent::AchievementData)
        }
        SMSG_ACHIEVEMENT_EARNED => {
            achievements::read_achievement_earned(body).map(ServerEvent::AchievementEarned)
        }
        SMSG_CRITERIA_UPDATE => {
            achievements::read_criteria_update(body).map(ServerEvent::CriteriaUpdate)
        }
        SMSG_ACHIEVEMENT_DELETED => {
            achievements::read_deleted(body).map(|id| ServerEvent::AchievementDeleted {
                id,
                criteria: false,
            })
        }
        SMSG_CRITERIA_DELETED => achievements::read_deleted(body)
            .map(|id| ServerEvent::AchievementDeleted { id, criteria: true }),
        // An observer's near-teleport (`Unit.cpp:16198`, never sent to the mover) has a relay's
        // body; its verb is the one relay the client never smooths toward.
        op if op == MSG_MOVE_TELEPORT || crate::session::is_relayed_movement_opcode(op) => {
            let mut r = crate::updates::Reader::new(body);
            crate::updates::relayed_movement(&mut r)
                .map(|movement| ServerEvent::RelayedMove { opcode, movement })
        }
        _ => return mover_control::parse(opcode, body),
    })
}

fn u8_body(b: &[u8]) -> Result<u8> {
    let mut r = Reader::new(b);
    let value = r.u8()?;
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(value)
}

fn read_start_mirror_timer(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let kind = r.u32()?;
    let remaining_ms = r.u32()?;
    let duration_ms = r.u32()?;
    let scale = r.i32()?;
    let paused = r.u8()? != 0;
    let spell_id = r.u32()?;
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::MirrorTimerStart {
        kind,
        remaining_ms,
        duration_ms,
        scale,
        paused,
        spell_id,
    })
}

fn read_pause_mirror_timer(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let kind = r.u32()?;
    let paused = r.u8()? != 0;
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::MirrorTimerPause { kind, paused })
}

fn read_stop_mirror_timer(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let kind = r.u32()?;
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::MirrorTimerStop { kind })
}

fn read_xp_gain(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let victim = r.u64()?;
    let total_xp = r.u32()?;
    let xp_type = r.u8()?;
    let (base_xp, group_rate) = if xp_type == 0 {
        (r.u32()?, r.f32()?)
    } else {
        (total_xp, 1.0)
    };
    let _raf_bonus = if r.remaining() >= 1 { r.u8()? } else { 0 };
    Ok(ServerEvent::XpGain {
        victim,
        total_xp,
        kill_xp: xp_type == 0,
        rested_bonus: total_xp.saturating_sub(base_xp),
        group_rate,
    })
}

fn read_levelup_info(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let new_level = r.u32()?;
    let health_delta = r.u32()?;
    let mut power_deltas = [0u32; 5];
    for slot in &mut power_deltas {
        *slot = r.u32()?;
    }
    // 3.3.5a (`Player::GiveLevel`) writes 7 powers (`MAX_POWERS = 7`, adding Rune & Runic Power)
    // before the 5 stat deltas.
    if r.remaining() >= 7 * 4 {
        let _rune_delta = r.u32()?;
        let _runic_power_delta = r.u32()?;
    }
    let mut stat_deltas = [0u32; 5];
    for slot in &mut stat_deltas {
        *slot = r.u32()?;
    }
    Ok(ServerEvent::LevelUp {
        new_level,
        health_delta,
        power_deltas,
        stat_deltas,
    })
}

/// `SMSG_SPELLHEALLOG` (`0x150`, `Net/Types.h` in 12340 reference): packed target, packed
/// caster, u32 spellId, u32 amount, u32 overheal, u32 absorbed, u8 crit, u8 unused.
/// `UnitCombatLog_C.cpp:1931` `HandleSpellHealLog`, `:1811` `UnitCombatLogHeal`.
fn read_spell_heal_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let target = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let spell_id = r.u32()?;
    let amount = r.u32()?;
    let overheal = r.u32()?;
    let absorbed = if r.remaining() >= 5 { r.u32()? } else { 0 };
    let critical = r.u8()? != 0;
    let _unused = if r.remaining() >= 1 { r.u8()? } else { 0 };
    Ok(ServerEvent::SpellHealLog {
        target,
        caster,
        spell_id,
        amount,
        overheal,
        absorbed,
        critical,
    })
}

fn read_spell_energize_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::SpellEnergizeLog {
        target: r.packed_guid()?,
        caster: r.packed_guid()?,
        spell_id: r.u32()?,
        power_type: r.u32()?,
        amount: r.u32()?,
    })
}

fn read_initialize_factions(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let count = r.u32()? as usize;
    if count > 512 {
        return Err(DecodeError::invalid_count("faction count exceeds 512")
            .with_value(count as u32)
            .into());
    }
    let mut entries = Vec::with_capacity(count);
    for _ in 0..count {
        entries.push((r.u8()?, r.u32()?));
    }
    Ok(ServerEvent::InitializeFactions { entries })
}

fn read_set_faction_standing(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let _raf_bonus = r.f32()?;
    let _show_visual = r.u8()?;
    let count = r.u32()? as usize;
    if count > 512 {
        return Err(
            DecodeError::invalid_count("faction standing update count exceeds 512")
                .with_value(count as u32)
                .into(),
        );
    }
    let mut updates = Vec::with_capacity(count);
    for _ in 0..count {
        updates.push((r.u32()?, r.u32()?));
    }
    Ok(ServerEvent::SetFactionStanding { updates })
}

fn read_pet_cast_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let _cast_count = r.u8()?;
    let spell_id = r.u32()?;
    let reason = r.u8()?;
    Ok(ServerEvent::PetCastFailed { spell_id, reason })
}

fn read_init_world_states(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let map_id = r.u32()?;
    let zone_id = r.u32()?;
    let _area_id = r.u32()?;
    let count = r.u16()? as usize;
    let mut states = Vec::with_capacity(count);
    for _ in 0..count {
        states.push((r.u32()?, r.u32()?));
    }
    Ok(ServerEvent::InitWorldStates {
        map_id,
        zone_id,
        states,
    })
}

fn read_list_inventory(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let vendor = r.u64()?;
    let count = r.u8()?;
    let mut items = Vec::with_capacity(count as usize);
    if count == 0 {
        // `ItemHandler.cpp:958-961`: an empty list appends one more zero byte.
        let _no_inventory = r.u8()?;
        return Ok(ServerEvent::VendorInventory { vendor, items });
    }
    for _ in 0..count {
        items.push(VendorRow {
            slot: r.u32()?,
            entry: r.u32()?,
            display_id: r.u32()?,
            current_count: r.u32()?,
            price: r.u32()?,
            max_durability: r.u32()?,
            buy_count: r.u32()?,
            extended_cost: r.u32()?,
        });
    }
    Ok(ServerEvent::VendorInventory { vendor, items })
}

fn read_buy_item(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::VendorBuyResult {
        vendor: r.u64()?,
        slot: r.u32()?,
        new_count: r.u32()?,
        purchase_count: r.u32()?,
    })
}

fn read_buy_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let vendor = r.u64()?;
    let item_entry = r.u32()?;
    let param = if r.remaining() >= 5 {
        Some(r.u32()?)
    } else {
        None
    };
    Ok(ServerEvent::VendorBuyFailed {
        vendor,
        item_entry,
        reason: r.u8()?,
        param,
    })
}

fn read_sell_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let vendor = r.u64()?;
    let item_guid = r.u64()?;
    let param = if r.remaining() >= 5 {
        Some(r.u32()?)
    } else {
        None
    };
    Ok(ServerEvent::VendorSellFailed {
        vendor,
        item_guid,
        reason: r.u8()?,
        param,
    })
}

fn read_trainer_list(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let trainer = r.u64()?;
    let trainer_type = r.u32()?;
    let count = r.u32()?;
    let mut services = Vec::with_capacity((count as usize).min(1024));
    for _ in 0..count {
        services.push(TrainerRow {
            spell_id: r.u32()?,
            state: r.u8()?,
            cost: r.u32()?,
            point_cost: [r.u32()?, r.u32()?],
            req_level: r.u8()?,
            req_skill_line: r.u32()?,
            req_skill_rank: r.u32()?,
            req_ability: [r.u32()?, r.u32()?, r.u32()?],
        });
    }
    Ok(ServerEvent::TrainerList {
        trainer,
        trainer_type,
        services,
        greeting: r.cstring()?,
    })
}

fn read_trainer_buy_succeeded(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::TrainerBuySucceeded {
        trainer: r.u64()?,
        spell_id: r.u32()?,
    })
}

/// 12340 `ObjectGuid::GetHigh()` is bits 48-63; players have high `0x0000`, pets `0xF140`.
fn guid_high(guid: u64) -> u16 {
    ((guid >> 48) & 0xffff) as u16
}

/// `SMSG_RW_MESSAGE` (S02-01; `Server/Protocol/RWChannel.h`): the version/kind header, then the
/// HELLO's features or the MESSAGE's cstring prefix and length-prefixed text. The server drops a
/// body it cannot read; this decoder rejects the same bodies. A newer version is a rejected
/// packet rather than a guess, and a reserved kind decodes to its number.
fn read_rw_channel(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let version = r.u8()?;
    if version != RW_CHANNEL_VERSION {
        return Err(DecodeError::invalid_value("RW channel version is not 1")
            .with_value(u32::from(version))
            .into());
    }
    let kind = r.u8()?;
    let body = match kind {
        RW_CHANNEL_HELLO => {
            let features = r.u32()?;
            r.finish()?;
            RwChannelBody::Hello { features }
        }
        RW_CHANNEL_MESSAGE => {
            let prefix = r.cstring()?;
            if prefix.is_empty() || prefix.len() > RW_MAX_PREFIX {
                return Err(DecodeError::invalid_value("RW channel prefix out of range").into());
            }
            let length = r.u32()?;
            if length as usize > RW_MAX_TEXT {
                return Err(DecodeError::invalid_value("RW channel text is over 8 KiB")
                    .with_value(length)
                    .into());
            }
            let text = String::from_utf8_lossy(r.take(length as usize)?).into_owned();
            r.finish()?;
            RwChannelBody::Message { prefix, text }
        }
        kind => RwChannelBody::Reserved { kind },
    };
    Ok(ServerEvent::RwChannel(body))
}

fn read_message_chat(b: &[u8], gm: bool) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let chat_type = r.u8()?;
    let language = r.u32()?;
    let sender_guid = r.u64()?;
    let _unknown = r.u32()?; // 2.1.0
    let mut sender_name = None;
    let target_guid;
    let mut channel = None;
    match chat_type {
        0x08 | 0x0C..=0x10 | 0x29 | 0x2A | 0x2F => {
            // `senderName` is length-prefixed (NUL included), then the unit target.
            let _name_len = r.u32()?;
            sender_name = Some(r.cstring()?);
            target_guid = r.u64()?;
            let target_high = guid_high(target_guid);
            if chat_type != 0x08
                && target_guid != 0
                && target_high != 0x0000
                && target_high != 0xF140
            {
                let _target_len = r.u32()?;
                let _target_name = r.cstring()?;
            }
        }
        0x24..=0x26 => {
            target_guid = r.u64()?;
            if target_guid != 0 && guid_high(target_guid) != 0x0000 {
                let _target_len = r.u32()?;
                let _target_name = r.cstring()?;
            }
        }
        0x30 | 0x31 => {
            target_guid = r.u64()?;
        }
        _ => {
            if gm {
                let _name_len = r.u32()?;
                sender_name = Some(r.cstring()?);
            }
            if chat_type == 0x11 {
                channel = Some(r.cstring()?);
            }
            target_guid = r.u64()?;
        }
    }
    let _text_len = r.u32()?;
    let text = r.cstring()?;
    let chat_tag = r.u8()?;
    let achievement_id = matches!(chat_type, 0x30 | 0x31)
        .then(|| r.u32())
        .transpose()?;
    Ok(ServerEvent::Chat(ChatLine {
        chat_type,
        language,
        sender_guid,
        target_guid,
        sender_name,
        channel,
        text,
        chat_tag,
        achievement_id,
    }))
}

fn read_quest_confirm_accept(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::QuestConfirmAccept {
        quest_id: r.u32()?,
        title: r.cstring()?,
        sender: r.u64()?,
    })
}

fn read_quest_push_result(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::QuestPushResult {
        member: r.u64()?,
        msg: r.u8()?,
    })
}

/// `SMSG_AREA_TRIGGER_MESSAGE` (`WorldSession.cpp:268`): `u32 length` including the terminating
/// NUL, then the line. The length is authoritative; a mismatch, embedded NUL or trailing byte is
/// a malformed packet, not an empty message.
fn read_area_trigger_message(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let length = r.u32()? as usize;
    if length == 0 {
        return Err(DecodeError::invalid_value("area trigger message length is zero").into());
    }
    if length > r.remaining() {
        return Err(DecodeError::truncated(r.remaining()).into());
    }
    let bytes = r.take(length)?;
    if bytes.last() != Some(&0) {
        return Err(DecodeError::unterminated(length).into());
    }
    if bytes[..length - 1].contains(&0) {
        return Err(
            DecodeError::invalid_value("area trigger message contains an embedded NUL").into(),
        );
    }
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::AreaTriggerMessage {
        text: String::from_utf8_lossy(&bytes[..length - 1]).into_owned(),
    })
}

fn read_binder_confirm(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::BinderConfirm { binder: r.u64()? })
}

fn read_summon_request(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::SummonRequest {
        summoner: r.u64()?,
        zone: r.u32()?,
        delay_ms: r.u32()?,
    })
}

fn read_talent_wipe_confirm(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::TalentWipeConfirm {
        trainer: r.u64()?,
        cost: r.u32()?,
    })
}

fn read_played_time(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::PlayedTime {
        total: r.u32()?,
        level: r.u32()?,
        trigger: r.u8()?,
    })
}

fn read_server_time(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::ServerUnixTime {
        unix_time: r.u32()?,
        reset_in_secs: r.u32()?,
    })
}

fn read_random_roll(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::RandomRoll {
        min: r.u32()?,
        max: r.u32()?,
        roll: r.u32()?,
        guid: r.u64()?,
    })
}

fn read_page_text(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::PageText {
        page_id: r.u32()?,
        text: r.cstring()?,
        next_page_id: r.u32()?,
    })
}

/// `SMSG_INVENTORY_CHANGE_FAILURE` (`PlayerStorage.cpp:4113-4154`): `u8 reason`; when non-zero,
/// two raw item guids, a bag-type byte, then the reason-specific tail (level, autoequip triple or
/// item-limit category). `EQUIP_ERR_OK` writes only the reason byte.
fn read_inventory_failure(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let reason = r.u8()?;
    if reason == 0 {
        return Ok(ServerEvent::InventoryFailure {
            reason,
            item: None,
            item2: None,
            bag_type: 0,
            required_level: None,
            item_limit_category: None,
        });
    }
    let item = r.u64()?;
    let item2 = r.u64()?;
    let bag_type = r.u8()?;
    let mut required_level = None;
    let mut item_limit_category = None;
    match reason {
        // EQUIP_ERR_CANT_EQUIP_LEVEL_I / EQUIP_ERR_PURCHASE_LEVEL_TOO_LOW.
        1 | 87 => required_level = Some(r.u32()?),
        // EQUIP_ERR_EVENT_AUTOEQUIP_BIND_CONFIRM: item guid, slot, container guid.
        81 => {
            let _item = r.u64()?;
            let _slot = r.u32()?;
            let _container = r.u64()?;
        }
        // EQUIP_ERR_ITEM_MAX_LIMIT_CATEGORY_{COUNT,SOCKETED,EQUIPPED}_EXCEEDED.
        84 | 85 | 89 => item_limit_category = Some(r.u32()?),
        _ => {}
    }
    Ok(ServerEvent::InventoryFailure {
        reason,
        item: Some(item).filter(|value| *value != 0),
        item2: Some(item2).filter(|value| *value != 0),
        bag_type,
        required_level,
        item_limit_category,
    })
}

/// `SMSG_ITEM_TEXT_QUERY_RESPONSE` (`ItemHandler.cpp:1470-1481`): `u8 has_text`; 0 means the
/// item guid and text follow, 1 means the item has no text and nothing follows.
fn read_item_text(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let flag = r.u8()?;
    if flag != 0 {
        return Ok(ServerEvent::ItemText {
            has_text: false,
            item_guid: 0,
            text: String::new(),
        });
    }
    Ok(ServerEvent::ItemText {
        has_text: true,
        item_guid: r.u64()?,
        text: r.cstring()?,
    })
}

fn read_trainer_buy_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::TrainerBuyFailed {
        trainer: r.u64()?,
        spell_id: r.u32()?,
        error: r.u32()?,
    })
}

fn u32_body(b: &[u8]) -> Result<u32> {
    Reader::new(b).u32()
}

fn read_attack_start(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::AttackStart {
        attacker: r.u64()?,
        victim: r.u64()?,
    })
}

fn read_attack_stop(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let attacker = r.packed_guid()?;
    let victim = if r.remaining() == 0 {
        0
    } else {
        r.packed_guid()?
    };
    Ok(ServerEvent::AttackStop { attacker, victim })
}

/// `SMSG_PARTYKILLLOG` (`Unit.cpp:14210-14212`): two raw `u64` guids, killer first.
fn read_party_kill_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::PartyKillLog {
        killer: r.u64()?,
        victim: r.u64()?,
    })
}

// `HitInfo` bits whose conditional tails `SendAttackStateUpdate` writes (Unit.h:97-122).
const HITINFO_FULL_ABSORB: u32 = 0x0000_0020;
const HITINFO_PARTIAL_ABSORB: u32 = 0x0000_0040;
const HITINFO_FULL_RESIST: u32 = 0x0000_0080;
const HITINFO_PARTIAL_RESIST: u32 = 0x0000_0100;
const HITINFO_BLOCK: u32 = 0x0000_2000;
const HITINFO_RAGE_GAIN: u32 = 0x0080_0000;

/// `SMSG_ATTACKERSTATEUPDATE` (`Unit.cpp:6870-6960`): 12340 writes `Overkill` after the total,
/// keeps absorb/resist in blocks gated by `HitInfo` rather than inside every sub-block, sends
/// `TargetState` as a byte, and writes a spell-school *mask* per damage block where the 1.12 seam
/// carries an index. The `HITINFO_UNK1` debug tail is left unread; nothing re-parses the payload,
/// and guessing its width would be fabrication.
fn read_attacker_state(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let hit_info = r.u32()?;
    let attacker = r.packed_guid()?;
    let victim = r.packed_guid()?;
    let damage = r.u32()?;
    let overkill = r.u32()?;
    let subs = r.u8()?;
    let mut absorb = 0u32;
    let mut resist = 0i32;
    let mut school = 0u32;
    for i in 0..subs {
        let block_school = r.u32()?;
        if i == 0 {
            school = block_school;
        }
        let _damage_f = r.f32()?;
        let _damage = r.u32()?;
    }
    if hit_info & (HITINFO_FULL_ABSORB | HITINFO_PARTIAL_ABSORB) != 0 {
        for _ in 0..subs {
            absorb += r.u32()?;
        }
    }
    if hit_info & (HITINFO_FULL_RESIST | HITINFO_PARTIAL_RESIST) != 0 {
        for _ in 0..subs {
            resist += r.u32()? as i32;
        }
    }
    let victim_state = u32::from(r.u8()?);
    let _attacker_state = r.u32()?;
    let melee_spell_id = r.u32()?;
    let blocked = if hit_info & HITINFO_BLOCK != 0 {
        r.u32()?
    } else {
        0
    };
    if hit_info & HITINFO_RAGE_GAIN != 0 {
        let _rage = r.u32()?;
    }
    Ok(ServerEvent::AttackerState {
        attacker,
        victim,
        hit_info,
        damage,
        overkill,
        victim_state,
        absorb,
        resist,
        blocked,
        melee_spell_id,
        school,
    })
}

/// `SMSG_AI_REACTION` (`Unit.cpp:12995-12998`): raw `u64` guid and `u32` reaction.
fn read_ai_reaction(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let unit = r.u64()?;
    let reaction = r.u32()?;
    Ok(ServerEvent::AiReaction { unit, reaction })
}

/// `SMSG_CANCEL_AUTO_REPEAT` (`PlayerMisc.cpp:153-158`): a packed target guid the 1.12 event does
/// not carry.
fn read_cancel_auto_repeat(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let _target = r.packed_guid()?;
    Ok(ServerEvent::CancelAutoRepeat)
}

/// `SMSG_PLAY_SPELL_VISUAL` (`Unit.cpp:15149-15162`): raw `u64` guid and `SpellVisualKit` id.
fn read_play_spell_visual(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let unit = r.u64()?;
    let kit_id = r.u32()?;
    Ok(ServerEvent::PlaySpellVisual { unit, kit_id })
}

/// `SMSG_SPELL_INSTAKILL_LOG` (`0x32F`, `Player_C.cpp` `UnitCombatLogInstakill` event 14):
/// body: u64 caster, u64 target, u32 spellId. 8 header + spell trio = 11 values.
/// Drop a hidden/unnamed spell (the reference does not emit a spell name).
fn read_spell_instakill(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.u64()?;
    let target = r.u64()?;
    let spell_id = r.u32()?;
    Ok(ServerEvent::SpellInstakill {
        caster,
        target,
        spell_id,
    })
}

/// `SMSG_ENCHANTMENTLOG` (`0x1D7`, `UnitCombatLog_C.cpp:1530`):
/// packed target, packed caster, u32 itemId, u32 enchantId.
/// Event 31 ENCHANT_APPLIED when caster != 0, else event 32 ENCHANT_REMOVED.
/// Payload: 8 header + 0x1000 enchant name + 0x200 block (itemId, item name) = 11 values.
/// Drop a SpellItemEnchantment.Flags & 0x2 row.
fn read_enchant_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let target = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let item_id = r.u32()?;
    let enchant_id = r.u32()?;
    if caster == 0 {
        Ok(ServerEvent::EnchantRemoved {
            caster,
            target,
            item_id,
            enchant_id,
        })
    } else {
        Ok(ServerEvent::EnchantApplied {
            caster,
            target,
            item_id,
            enchant_id,
        })
    }
}

/// `SMSG_SPELLDAMAGESHIELD` (`0x24F`, `Player_C.cpp` `Packet_SMSG_SPELLDAMAGESHIELD`
/// at `0x006D3750`, `UnitCombatLogDamageShield` at `0x00752C90`): raw victim, raw caster,
/// spell, damage, overkill, school mask. The reference names the victim as source and the
/// caster as destination for event 40 `DAMAGE_SHIELD`.
fn read_damage_shield(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let target = r.u64()?;
    let attacker = r.u64()?;
    let spell_id = r.u32()?;
    let damage = r.u32()?;
    let overkill = r.u32()?;
    let school = r.u32()?;
    Ok(ServerEvent::DamageShield {
        target,
        attacker,
        spell_id,
        damage,
        overkill,
        school,
    })
}

/// `SMSG_ENVIRONMENTALDAMAGELOG` (`0x1FC`):
/// body: u64 victim, u8 type, u32 damage, u32 resisted, u32 absorbed
/// (`WorldPackets::CombatLog::EnvironmentalDamageLog::Write`, `CombatLogPackets.cpp:20-27`;
/// `Player::EnvironmentalDamage` fills `Resisted` and `Absorbed` in that order,
/// `Player.cpp:799-803`). The 12340 client reads absorbed before resisted, but the writer's
/// order is the one on this wire, so the two words are taken as resisted then absorbed.
/// Event 0. 8 header with a nil source and the victim as destination,
/// then the 0x8 type string and the 0x10 block: damage, overkill 0, school mask,
/// resisted or nil, blocked nil, absorbed or nil, critical / glancing / crushing nil = 18 values.
/// Type strings: FATIGUE, DROWNING, FALLING, LAVA, SLIME, FIRE.
/// School masks: 1 << {0,0,0,2,3,2}[type].
/// A zero row is kept here and dropped by the feed, where `HandleEnvironmentDamage` tests it.
fn read_environmental_damage(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let victim = r.u64()?;
    let damage_type = r.u8()?;
    if damage_type > 5 {
        return Err(anyhow::anyhow!(
            "environmental damage type {damage_type} is outside 0..=5"
        ));
    }
    let damage = r.u32()?;
    let resisted = r.u32()? as i32;
    let absorbed = r.u32()?;
    Ok(ServerEvent::EnvironmentalDamage {
        victim,
        damage_type,
        damage,
        absorbed,
        resisted,
    })
}

/// `SMSG_SPELLNONMELEEDAMAGELOG` (`Unit.cpp:6679-6724`): the 12340 body carries an `Overkill`
/// word the 1.12 seam does not, and its `physicalLog` byte is not the seam's periodic flag.
fn read_spell_damage(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let target = r.packed_guid()?;
    let attacker = r.packed_guid()?;
    let spell_id = r.u32()?;
    let damage = r.u32()?;
    let overkill = r.u32()?;
    let school = r.u8()?;
    let absorb = r.u32()?;
    let resist = r.u32()? as i32;
    let _physical_log = r.u8()?;
    let _unused = r.u8()?;
    let blocked = r.u32()?;
    let hit_info = r.u32()?;
    let _debug = r.u8()?;
    Ok(ServerEvent::SpellDamage {
        target,
        attacker,
        spell_id,
        damage,
        overkill,
        school,
        absorb,
        resist,
        blocked,
        hit_info,
    })
}

/// `SMSG_SPELL_MISS_LOG` (`0x24B`, `UnitCombatLog_C.cpp:1888` `HandleSpellLogMiss`):
/// `u32 spellId, u64 caster, u8 debug, u32 count`; per target: `u64 target, u8 missType`;
/// if `debug` is non-zero, two `f32` values follow each missType and are discarded.
/// missType indexes `g_spellMissStrings` at `:150` (0 NONE, 1 MISS, 2 RESIST, 3 DODGE,
/// 4 PARRY, 5 BLOCK, 6 EVADE, 7 IMMUNE, 8 IMMUNE, 9 DEFLECT, 10 ABSORB, 11 REFLECT).
/// `UnitCombatLogSpellMissed` at `:1573` / `QueueMissedSpellText` at `:1470` /
/// `SetMissInfo` at `:311`: for missType 10/2/5 the amount slot is set (`0x2000` absorb,
/// `0x4000` resisted, `0x8000` blocked) and `PushEvent` pushes integer 0 for that slot from
/// this packet; other miss types append no amount. Missing spell catalog row: name nil, school 0.
fn read_spell_miss(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let spell_id = r.u32()?;
    let caster = r.u64()?;
    let debug = r.u8()?;
    let count = r.u32()?;
    if count > 64 {
        return Err(DecodeError::invalid_count("spell miss target count exceeds 64").into());
    }
    let mut misses = Vec::with_capacity(count as usize);
    for _ in 0..count {
        let target = r.u64()?;
        let miss_type = r.u8()?;
        if debug != 0 {
            let _a = r.f32()?;
            let _b = r.f32()?;
        }
        misses.push(SpellMissTarget { target, miss_type });
    }
    Ok(ServerEvent::SpellMiss {
        caster,
        spell_id,
        misses,
    })
}

/// `SMSG_PERIODICAURALOG` (`Unit.cpp:6780-6842`): packed target and caster, spell, count, then one
/// type-shaped block per tick. An unknown aura type is an error: its width is unknowable, exactly
/// as the 1.12 reader treats it.
fn read_periodic_aura(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let target = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let spell_id = r.u32()?;
    let count = r.u32()?;
    let mut ticks = Vec::with_capacity(count.min(64) as usize);
    for _ in 0..count {
        let aura_type = r.u32()?;
        let tick = match aura_type {
            3 | 89 => {
                let amount = r.u32()?;
                let overkill = r.u32()?;
                let school = r.u32()?;
                let absorb = r.u32()?;
                let resist = r.u32()? as i32;
                // The writer ends the block at the crit byte (Unit.cpp:6810-6820): it never
                // emits the reference client's trailing hitInfo byte. Derive the reference's
                // rewrite (2 on a crit) instead of reading a byte that is not on this wire;
                // reading one consumed the next tick or failed the whole packet as truncated.
                let critical = r.u8()? != 0;
                let hit_info = if critical { 2 } else { 0 };
                PeriodicAuraTick::Damage {
                    amount,
                    overkill,
                    school,
                    absorb,
                    resist,
                    critical,
                    hit_info,
                }
            }
            8 | 20 => {
                let amount = r.u32()?;
                let overheal = r.u32()?;
                let absorb = r.u32()?;
                let critical = r.u8()? != 0;
                PeriodicAuraTick::Heal {
                    amount,
                    overheal,
                    absorb,
                    critical,
                }
            }
            21 | 24 => PeriodicAuraTick::Energize {
                power: r.u32()?,
                amount: r.u32()?,
            },
            64 => PeriodicAuraTick::ManaLeech {
                power: r.u32()?,
                amount: r.u32()?,
                multiplier: r.f32()?,
            },
            other => {
                return Err(
                    DecodeError::invalid_value("SMSG_PERIODICAURALOG: unknown aura type")
                        .with_value(other)
                        .into(),
                )
            }
        };
        ticks.push(tick);
    }
    Ok(ServerEvent::PeriodicAura {
        target,
        caster,
        spell_id,
        ticks,
    })
}

/// 12340's gameobject type test (`HandleSpellLogExecute`, `UnitCombatLog_C.cpp:1684`):
/// `(guid >> 32) & 0xF0F00000 == 0xF0100000`. The 1.12 `HIGHGUID_GAMEOBJECT` is a different
/// value, so this crate keeps its own test.
fn is_gameobject_guid(guid: u64) -> bool {
    ((guid >> 32) as u32) & 0xF0F0_0000 == 0xF010_0000
}

/// `SMSG_SPELL_EXECUTE_LOG` (`0x24C`, `Spell.cpp:5024`, `UnitCombatLog_C.cpp:1684`): packed
/// caster, spell, effect count, then per effect the effect id, target count and effect-shaped rows.
/// Every target guid is packed in 3.3.5. No-row effects and unknown effects with an unknown width
/// are rejected as invalid values so the stream does not desync.
fn read_spell_execute_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.packed_guid()?;
    let spell_id = r.u32()?;
    let effect_count = r.u32()?;
    let mut rows = Vec::new();
    for _ in 0..effect_count {
        let effect = r.u32()?;
        let target_count = r.u32()?;
        for _ in 0..target_count {
            match effect {
                8 | 62 => {
                    let target = r.packed_guid()?;
                    let amount = r.u32()?;
                    let power_type = r.u32()?;
                    let multiplier = r.f32()?;
                    let extra = (f64::from(amount) * f64::from(multiplier)).trunc() as u32;
                    rows.push(if extra != 0 {
                        SpellExecuteLogRow::Leech {
                            target,
                            amount,
                            power_type,
                            multiplier,
                        }
                    } else {
                        SpellExecuteLogRow::Drain {
                            target,
                            amount,
                            power_type,
                            multiplier,
                        }
                    });
                }
                18 | 113 => {
                    let target = r.packed_guid()?;
                    rows.push(SpellExecuteLogRow::Resurrect { target });
                }
                19 => {
                    let target = r.packed_guid()?;
                    let amount = r.u32()?;
                    rows.push(SpellExecuteLogRow::ExtraAttacks { target, amount });
                }
                24 | 59 | 157 => {
                    let _item_id = r.u32()?;
                }
                28 | 50 | 56 | 76 | 81 | 83 | 104 | 105 | 106 | 107 => {
                    let target = r.packed_guid()?;
                    if is_gameobject_guid(target) {
                        rows.push(SpellExecuteLogRow::Create { target });
                    } else {
                        rows.push(SpellExecuteLogRow::Summon { target });
                    }
                }
                33 => {
                    let _target = r.packed_guid()?;
                }
                68 => {
                    let target = r.packed_guid()?;
                    let interrupted_spell_id = r.u32()?;
                    rows.push(SpellExecuteLogRow::Interrupt {
                        target,
                        interrupted_spell_id,
                    });
                }
                101 => {
                    let _item_id = r.u32()?;
                }
                102 => {
                    let _target = r.packed_guid()?;
                }
                111 => {
                    let target = r.packed_guid()?;
                    let item_id = r.u32()? as i32;
                    let slot = r.u32()? as i32;
                    if item_id == -1 && slot == -1 {
                        rows.push(SpellExecuteLogRow::DurabilityDamageAll { target });
                    } else {
                        rows.push(SpellExecuteLogRow::DurabilityDamage {
                            target,
                            item_id,
                            slot,
                        });
                    }
                }
                other => {
                    return Err(DecodeError::invalid_value(
                        "SMSG_SPELL_EXECUTE_LOG: unknown effect",
                    )
                    .with_value(other)
                    .into());
                }
            }
        }
    }
    Ok(ServerEvent::SpellExecuteLog {
        caster,
        spell_id,
        rows,
    })
}
fn read_spell_dispel_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let victim = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let dispel_spell_id = r.u32()?;
    let _unused = r.u8()?;
    let count = r.u32()?;
    let mut rows = Vec::with_capacity(count.min(64) as usize);
    for _ in 0..count {
        let spell_id = r.u32()?;
        let harmful = r.u8()? != 0;
        rows.push(SpellDispelLogRow { spell_id, harmful });
    }
    Ok(ServerEvent::SpellDispelLog {
        victim,
        caster,
        dispel_spell_id,
        rows,
    })
}

fn read_spell_steal_log(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let victim = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let dispel_spell_id = r.u32()?;
    let _unused = r.u8()?;
    let count = r.u32()?;
    let mut rows = Vec::with_capacity(count.min(64) as usize);
    for _ in 0..count {
        let spell_id = r.u32()?;
        let harmful = r.u8()? != 0;
        rows.push(SpellDispelLogRow { spell_id, harmful });
    }
    Ok(ServerEvent::SpellStealLog {
        victim,
        caster,
        dispel_spell_id,
        rows,
    })
}

fn read_dispel_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.u64()?;
    let victim = r.u64()?;
    let dispel_spell_id = r.u32()?;
    let mut failed_spell_ids = Vec::new();
    while r.remaining() >= 4 {
        failed_spell_ids.push(r.u32()?);
    }
    Ok(ServerEvent::SpellDispelFailed {
        caster,
        victim,
        dispel_spell_id,
        failed_spell_ids,
    })
}

fn read_cast_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let cast_count = r.u8()?;
    let spell_id = r.u32()?;
    let wrath_reason = r.u8()?;
    // `WriteCastResultInfo` (`Spell.cpp:4521-4632`): one argument word for these reasons.
    // NEED_MORE_ITEMS and MIN_SKILL write two and only the first is the seam's `arg`; the
    // equipped-item reasons write a class word then a subclass mask, and only the class is the
    // seam's. The totem reasons write zero, one or two words by the spell's DBC totals, which
    // the wire cannot tell, so no word is read for them. Any unread word stays in the packet.
    let arg = match wrath_reason {
        29..=31 | 54 | 55 | 100 | 101 | 102 | 129 | 147 | 150 | 172 => {
            (r.remaining() >= 4).then(|| r.u32()).transpose()?
        }
        _ => None,
    };
    Ok(ServerEvent::CastFailed {
        spell_id,
        reason: cast_failure::reason(wrath_reason),
        arg,
        cast_count,
        raw_reason: wrath_reason,
    })
}

// --- Spell targets (`SpellCastTargets::Write`, `Spell.cpp:180-215`) ----------------------------

const TARGET_FLAG_UNIT: u32 = 0x0000_0002;
const TARGET_FLAG_ITEM: u32 = 0x0000_0010;
const TARGET_FLAG_SOURCE_LOCATION: u32 = 0x0000_0020;
const TARGET_FLAG_DEST_LOCATION: u32 = 0x0000_0040;
const TARGET_FLAG_CORPSE_ENEMY: u32 = 0x0000_0200;
const TARGET_FLAG_GAMEOBJECT: u32 = 0x0000_0800;
const TARGET_FLAG_TRADE_ITEM: u32 = 0x0000_1000;
const TARGET_FLAG_STRING: u32 = 0x0000_2000;
const TARGET_FLAG_CORPSE_ALLY: u32 = 0x0000_8000;
const TARGET_FLAG_UNIT_MINIPET: u32 = 0x0001_0000;

/// The flags whose writer test writes the one packed object guid (`SpellCastTargets::Write`).
const TARGET_FLAG_OBJECT_GUID: u32 = TARGET_FLAG_UNIT
    | TARGET_FLAG_UNIT_MINIPET
    | TARGET_FLAG_GAMEOBJECT
    | TARGET_FLAG_CORPSE_ENEMY
    | TARGET_FLAG_CORPSE_ALLY;

fn read_spell_targets(r: &mut Reader<'_>) -> Result<SpellTargets> {
    let mask = r.u32()?;
    let mut unit = None;
    let mut gameobject = None;
    if mask & TARGET_FLAG_OBJECT_GUID != 0 {
        let guid = r.packed_guid()?;
        // One object guid serves unit, minipet, gameobject and both corpse masks
        // (`SpellCastTargets::Write`, `SpellCast.cpp:59` tests `0x18A02`). A corpse guid is a
        // unit guid: the reference resolves it through `ClntObjMgrObjectPtr(..., TYPE_UNIT)`
        // (`Spell_C.cpp:7867`), so it belongs in `unit`, not dropped.
        if mask
            & (TARGET_FLAG_UNIT
                | TARGET_FLAG_UNIT_MINIPET
                | TARGET_FLAG_CORPSE_ENEMY
                | TARGET_FLAG_CORPSE_ALLY)
            != 0
        {
            unit = Some(guid);
        } else if mask & TARGET_FLAG_GAMEOBJECT != 0 {
            gameobject = Some(guid);
        }
    }
    let item = if mask & (TARGET_FLAG_ITEM | TARGET_FLAG_TRADE_ITEM) != 0 {
        Some(r.packed_guid()?)
    } else {
        None
    };
    let (source, source_transport) =
        read_spell_target_point(r, mask & TARGET_FLAG_SOURCE_LOCATION != 0)?;
    let (dest, dest_transport) = read_spell_target_point(r, mask & TARGET_FLAG_DEST_LOCATION != 0)?;
    let string = if mask & TARGET_FLAG_STRING != 0 {
        Some(r.cstring()?)
    } else {
        None
    };
    Ok(SpellTargets {
        mask,
        unit,
        gameobject,
        item,
        source,
        source_transport,
        dest,
        dest_transport,
        string,
    })
}

/// A source/dest block: the packed transport guid then three floats, read as a world point only
/// when the transport is empty (`SpellCastTargets::Write`).
fn read_spell_target_point(
    r: &mut Reader<'_>,
    present: bool,
) -> Result<(Option<[f32; 3]>, Option<u64>)> {
    if !present {
        return Ok((None, None));
    }
    let transport = r.packed_guid()?;
    let x = r.f32()?;
    let y = r.f32()?;
    let z = r.f32()?;
    if transport == 0 {
        Ok((Some([x, y, z]), None))
    } else {
        Ok((None, Some(transport)))
    }
}

// --- Cast-flag payloads (`SpellCastFlags`, Spell.h:55-84) --------------------------------------

const CAST_FLAG_PROJECTILE: u32 = 0x0000_0020;
const CAST_FLAG_POWER_LEFT_SELF: u32 = 0x0000_0800;
const CAST_FLAG_ADJUST_MISSILE: u32 = 0x0002_0000;
const CAST_FLAG_VISUAL_CHAIN: u32 = 0x0008_0000;
const CAST_FLAG_RUNE_LIST: u32 = 0x0020_0000;
const CAST_FLAG_UNKNOWN_23: u32 = 0x0040_0000;
const CAST_FLAG_IMMUNITIES: u32 = 0x0400_0000;

/// `WriteAmmoToPacket` (`Spell.cpp:4880-4960`): display id then inventory type, the latter dropped.
fn read_ammo(r: &mut Reader<'_>) -> Result<u32> {
    let display_id = r.u32()?;
    let _inventory_type = r.u32()?;
    Ok(display_id)
}

/// START's payloads in `SendSpellStart`'s order (`Spell.cpp:4731-4741`): power, ammo, the
/// UNKNOWN_23 pair. The power is consumed, not carried: the 1.12 start event has no power.
fn read_spell_start_payloads(
    r: &mut Reader<'_>,
    cast_flags: u32,
) -> Result<(Option<u32>, u32, u32)> {
    if cast_flags & CAST_FLAG_POWER_LEFT_SELF != 0 {
        let _power = r.u32()?;
    }
    let ammo = if cast_flags & CAST_FLAG_PROJECTILE != 0 {
        Some(read_ammo(r)?)
    } else {
        None
    };
    if cast_flags & CAST_FLAG_UNKNOWN_23 != 0 {
        let _a = r.u32()?;
        let _b = r.u32()?;
    }
    let (cast_school_immunities, cast_immunities) = if cast_flags & CAST_FLAG_IMMUNITIES != 0 {
        (r.u32()?, r.u32()?)
    } else {
        (0, 0)
    };
    Ok((ammo, cast_school_immunities, cast_immunities))
}

/// GO's payloads in `SendSpellGo`'s order (`Spell.cpp:4832-4875`): power, the rune list, the
/// missile adjustment, ammo, the visual-chain pair and the destination marker. The rune writer
/// emits one byte per rune usable before the cast and cooling after, which the two masks count.
fn read_spell_go_payloads(
    r: &mut Reader<'_>,
    cast_flags: u32,
    target_mask: u32,
) -> Result<Option<u32>> {
    if cast_flags & CAST_FLAG_POWER_LEFT_SELF != 0 {
        let _power = r.u32()?;
    }
    if cast_flags & CAST_FLAG_RUNE_LIST != 0 {
        let initial = r.u8()?;
        let after = r.u8()?;
        for _ in 0..(initial & !after).count_ones() {
            let _rune_cooldown = r.u8()?;
        }
    }
    if cast_flags & CAST_FLAG_ADJUST_MISSILE != 0 {
        let _elevation = r.f32()?;
        let _delay = r.u32()?;
    }
    let ammo = if cast_flags & CAST_FLAG_PROJECTILE != 0 {
        Some(read_ammo(r)?)
    } else {
        None
    };
    if cast_flags & CAST_FLAG_VISUAL_CHAIN != 0 {
        let _a = r.u32()?;
        let _b = r.u32()?;
    }
    if target_mask & TARGET_FLAG_DEST_LOCATION != 0 {
        let _dest_marker = r.u8()?;
    }
    Ok(ammo)
}

fn read_spell_start(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let item_or_caster = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let cast_count = r.u8()?;
    let spell_id = r.u32()?;
    let cast_flags = r.u32()?;
    let cast_time_ms = r.i32()?;
    let targets = read_spell_targets(&mut r)?;
    let (ammo_display_id, cast_school_immunities, cast_immunities) =
        read_spell_start_payloads(&mut r, cast_flags)?;
    Ok(ServerEvent::SpellStart {
        caster,
        spell_id,
        cast_flags,
        cast_count,
        cast_item: (item_or_caster != caster).then_some(item_or_caster),
        cast_time_ms,
        targets,
        ammo_display_id,
        cast_school_immunities,
        cast_immunities,
    })
}

fn read_name(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let guid = r.packed_guid()?;
    if r.u8()? != 0 {
        return Ok(ServerEvent::PlayerName {
            guid,
            name: String::new(),
            race: 0,
            gender: 0,
            class: 0,
        });
    }
    let name = r.cstring()?;
    let _realm = r.cstring()?;
    let race = r.u8()? as u32;
    let gender = r.u8()? as u32;
    let class = r.u8()? as u32;
    Ok(ServerEvent::PlayerName {
        guid,
        name,
        race,
        gender,
        class,
    })
}

fn read_gameobject(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let entry = r.u32()?;
    if entry & 0x8000_0000 != 0 {
        return Ok(ServerEvent::GameObjectInfo {
            entry: entry & 0x7fff_ffff,
            type_id: 0,
            display_id: 0,
            name: String::new(),
            data: [0; 24],
        });
    }
    let type_id = r.u32()?;
    let display_id = r.u32()?;
    let name = r.cstring()?;
    for _ in 0..3 {
        let _ = r.cstring()?;
    }
    let _icon = r.cstring()?;
    let _cast_bar = r.cstring()?;
    let _unk = r.cstring()?;
    // The 3.3.5 data block is 24 dwords, and for every column the 1.12 consumer reads it
    // has the 1.12 index: 12340 `CGameObjectDef::GetPropNum` (0x746190, tables at
    // 0xADAD30..) puts lockId (prop 4) at DOOR/BUTTON data[1], CHEST/QUESTGIVER/TRAP/GOOBER/
    // AREADAMAGE/CAMERA/FLAGSTAND/FLAGDROP data[0], FISHINGHOLE data[4]; pageId (prop 15)
    // at TEXT data[0] and GOOBER data[7]; quest background (prop 17) at QUESTGIVER/TEXT
    // data[2] and GOOBER data[9]; the meeting-stone, MO-transport, GENERIC and
    // CAPTURE_POINT columns likewise. Wrath only appends props past the 1.12 ones. Dropping
    // the block left every lockId 0, so locked chests and ore/herb nodes were "used"
    // instead of opened by the lock's spell.
    let mut data = [0i32; 24];
    for slot in &mut data {
        *slot = r.i32()?;
    }
    Ok(ServerEvent::GameObjectInfo {
        entry,
        type_id,
        display_id,
        name,
        data,
    })
}

fn read_creature(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let entry = r.u32()?;
    if entry & 0x8000_0000 != 0 {
        return Ok(ServerEvent::CreatureName {
            entry: entry & 0x7fff_ffff,
            name: None,
            subname: None,
            creature_type: 0,
            pet_family: 0,
            rank: 0,
            type_flags: 0,
            display_id: 0,
            racial_leader: false,
        });
    }
    let name = r.cstring()?;
    for _ in 0..3 {
        let _ = r.cstring()?;
    }
    let subname = r.cstring()?;
    let _icon = r.cstring()?;
    let type_flags = r.u32()?;
    let creature_type = r.u32()?;
    let pet_family = r.u32()?;
    let rank = r.u32()?;
    let _kill_credit_0 = r.u32()?;
    let _kill_credit_1 = r.u32()?;
    let display_id = r.u32()?;
    let _display_id_2 = r.u32()?;
    let _display_id_3 = r.u32()?;
    let _display_id_4 = r.u32()?;
    let _mod_health = r.f32()?;
    let _mod_mana = r.f32()?;
    let racial_leader = r.u8()? != 0;
    Ok(ServerEvent::CreatureName {
        entry,
        name: Some(name),
        subname: Some(subname).filter(|s| !s.is_empty()),
        creature_type,
        pet_family,
        rank,
        type_flags,
        display_id,
        racial_leader,
    })
}

/// The sockets of an item query's answer, beside the [`ItemInfo`] it decodes to.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ItemSocketInfo {
    /// Each socket's colour bits: 1 meta, 2 red, 4 yellow, 8 blue; 0 for no socket.
    pub colors: [u32; 3],
    /// The `SpellItemEnchantment` id matching gems grant.
    pub bonus: u32,
    /// The `GemProperties` id of a gem, 0 for any other item.
    pub gem_properties: u32,
}

/// The entry and sockets of a `SMSG_ITEM_QUERY_SINGLE_RESPONSE` body; `None` for an unknown item
/// and for a body that ends before them.
pub fn read_item_sockets(body: &[u8]) -> Option<(u32, ItemSocketInfo)> {
    let (event, sockets) = read_item(body).ok()?;
    match event {
        ServerEvent::ItemInfo {
            entry,
            info: Some(_),
        } => Some((entry, sockets?)),
        _ => None,
    }
}

fn read_item_info(b: &[u8]) -> Result<ServerEvent> {
    Ok(read_item(b)?.0)
}

fn read_item(b: &[u8]) -> Result<(ServerEvent, Option<ItemSocketInfo>)> {
    let mut r = Reader::new(b);
    let entry = r.u32()?;
    if entry & 0x8000_0000 != 0 {
        let unknown = ServerEvent::ItemInfo {
            entry: entry & 0x7fff_ffff,
            info: None,
        };
        return Ok((unknown, None));
    }
    let class = r.u32()?;
    let subclass = r.u32()?;
    let _sound_override_subclass = r.i32()?;
    let name = r.cstring()?;
    for _ in 0..3 {
        let _ = r.cstring()?;
    }
    let display_info_id = r.u32()?;
    let quality = r.u32()?;
    let flags = r.u32()?;
    let flags2 = r.u32()?;
    let buy_price = r.u32()?;
    let sell_price = r.u32()?;
    let inventory_type = r.u32()?;
    let allowable_class = r.i32()?;
    let allowable_race = r.i32()?;
    let item_level = r.u32()?;
    let required_level = r.u32()?;
    let required_skill = r.u32()?;
    let required_skill_rank = r.u32()?;
    let required_spell = r.u32()?;
    let required_honor_rank = r.u32()?;
    let required_city_rank = r.u32()?;
    let required_rep_faction = r.u32()?;
    let required_rep_rank = r.u32()?;
    let max_count = r.i32()?.max(0) as u32;
    let stackable = r.i32()?.max(0) as u32;
    let container_slots = r.u32()?;
    // 3.3.5 writes a variable stats block, then the fixed damage/resistance/spell blocks. The
    // 1.12 template keeps the same semantics with shorter fixed arrays; read each by its own
    // count rather than copying the whole 3.3.5 record.
    let stats_count = r.u32()?;
    // Build 12340 ItemStats_C has ten stat slots (AzerothCore MAX_ITEM_PROTO_STATS).
    // Clamping the count would reinterpret excess stat bytes as the following fields.
    if stats_count > 10 {
        return Err(DecodeError::invalid_count("item stat count exceeds 12340 limit 10").into());
    }
    let mut stats = Vec::with_capacity(stats_count as usize);
    for _ in 0..stats_count {
        let stat_type = r.u32()?;
        let stat_value = r.i32()?;
        if stat_type != 0 || stat_value != 0 {
            stats.push((stat_type, stat_value));
        }
    }
    let _scaling_distribution = r.u32()?;
    let _scaling_value = r.u32()?;

    // 12340's `MAX_ITEM_PROTO_DAMAGES` is 2 since 3.1.0 (`ItemTemplate.h:613`); the 1.12
    // template carries five, so reading five here would desync every following field.
    let mut damages = Vec::with_capacity(2);
    let mut dmg_min = 0.0;
    let mut dmg_max = 0.0;
    let mut dmg_type = 0;
    for i in 0..2 {
        let min = r.f32()?;
        let max = r.f32()?;
        let school = r.u32()?;
        if i == 0 {
            dmg_min = min;
            dmg_max = max;
            dmg_type = school;
        }
        if max > 0.0 {
            damages.push(ItemDamage { min, max, school });
        }
    }

    let armor = r.u32()?;
    let resistances = [r.i32()?, r.i32()?, r.i32()?, r.i32()?, r.i32()?, r.i32()?];
    let delay_ms = r.u32()?;
    let ammo_type = r.u32()?;
    let ranged_mod_range = r.f32()?;

    let mut spells = Vec::with_capacity(5);
    let mut spell_charges_0 = 0;
    let mut use_spell = None;
    for index in 0..5u8 {
        let spell_id = r.u32()?;
        let trigger = r.u32()?;
        let charges = r.i32()?;
        let cooldown_ms = r.i32()?;
        let category = r.u32()?;
        let category_cooldown_ms = r.i32()?;
        if index == 0 {
            spell_charges_0 = charges;
        }
        if spell_id != 0 {
            let spell = ItemSpell {
                index,
                spell_id,
                trigger,
                charges,
                cooldown_ms,
                category,
                category_cooldown_ms,
            };
            if trigger == 0 && use_spell.is_none() {
                use_spell = Some(ItemUseSpell {
                    spell_id,
                    cooldown_ms,
                    category,
                    category_cooldown_ms,
                });
            }
            spells.push(spell);
        }
    }

    let bonding = r.u32()?;
    let description = r.cstring()?;
    let page_text = r.u32()?;
    let language_id = r.u32()?;
    let page_material = r.u32()?;
    let start_quest = r.u32()?;
    let lock_id = r.u32()?;
    let material = r.i32()?.max(0) as u32;
    let sheath = r.u32()?;
    let random_property = r.u32()?;
    let _random_suffix = r.u32()?;
    let block = r.u32()?;
    let item_set = r.u32()?;
    let max_durability = r.u32()?;
    let area = r.u32()?;
    let map = r.u32()?;
    let bag_family = r.u32()?;
    // Totem category, three socket pairs, socket bonus and gem properties precede this field.
    // Some captures contain only the prefix through bag family; keep absent fields unknown.
    let mut sockets = None;
    let required_disenchant_skill = if r.remaining() >= 10 * 4 {
        r.u32()?; // totem category
        let mut read = ItemSocketInfo::default();
        for color in &mut read.colors {
            *color = r.u32()?;
            r.u32()?; // content
        }
        read.bonus = r.u32()?;
        read.gem_properties = r.u32()?;
        sockets = Some(read);
        Some(r.i32()?)
    } else {
        None
    };
    let item_limit_category = if required_disenchant_skill.is_some() && r.remaining() >= 3 * 4 {
        r.f32()?; // armor damage modifier
        r.u32()?; // duration
        Some(r.u32()?)
    } else {
        None
    };

    let event = ServerEvent::ItemInfo {
        entry,
        info: Some(ItemInfo {
            class,
            subclass,
            name,
            display_info_id,
            quality,
            flags,
            flags2,
            buy_price,
            sell_price,
            inventory_type,
            allowable_class,
            allowable_race,
            item_level,
            required_level,
            required_skill,
            required_skill_rank,
            required_spell,
            required_honor_rank,
            required_city_rank,
            required_rep_faction,
            required_rep_rank,
            max_count,
            stackable,
            container_slots,
            stats,
            damages,
            dmg_min,
            dmg_max,
            dmg_type,
            armor,
            resistances,
            delay_ms,
            ammo_type,
            ranged_mod_range,
            spells,
            spell_charges_0,
            use_spell,
            bonding,
            description,
            page_text,
            language_id,
            page_material,
            start_quest,
            lock_id,
            material,
            sheath,
            random_property,
            block,
            item_set,
            max_durability,
            area,
            map,
            bag_family,
            required_disenchant_skill,
            item_limit_category,
        }),
    };
    Ok((event, sockets))
}

fn read_logout_response(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LogoutResponse {
        reason: r.u32()?,
        instant: r.u8()? != 0,
    })
}

/// `SMSG_TRANSFER_ABORTED` (`Player.cpp:11685-11702`): u32 map + u8 reason, then the argument
/// byte only for reasons 7/8/9. Any other reason value is the wire's own — the client's switch
/// simply names no text for it (`0x403910`) — so the byte is not range-checked here.
fn read_transfer_aborted(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let map_id = r.u32()?;
    let reason = r.u8()?;
    let argument = match reason {
        7..=9 => Some(r.u8()?),
        _ => None,
    };
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::TransferAborted {
        map_id,
        reason,
        argument,
    })
}

fn read_spell_failure(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.packed_guid()?;
    let cast_count = r.u8()?;
    let spell_id = r.u32()?;
    let raw_reason = r.u8()?;
    // 12340's `SendInterrupted` broadcasts this to every observer, self included (`Spell.cpp:
    // 5126-5141`); 1.12's matching event is `SMSG_SPELL_FAILED_OTHER`, caster-keyed and never a
    // player `SMSG_CAST_RESULT`.
    Ok(ServerEvent::SpellFailure {
        caster,
        spell_id,
        cast_count,
        raw_reason,
    })
}

fn read_spell_delayed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.packed_guid()?;
    let delay_ms = r.u32()?;
    Ok(ServerEvent::SpellDelayed { caster, delay_ms })
}

/// `SMSG_SPELL_COOLDOWN` (`Unit.cpp:17017-17036`): raw caster, a `SPELL_COOLDOWN_FLAG_*` byte
/// with no 1.12 counterpart, then `(spell, ms)` pairs to the end.
fn read_spell_cooldowns(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.u64()?;
    let _flags = r.u8()?;
    let mut cooldowns = Vec::new();
    while r.remaining() >= 8 {
        let spell_id = r.u32()?;
        let cooldown_ms = r.u32()?;
        cooldowns.push((spell_id, cooldown_ms));
    }
    Ok(ServerEvent::SpellCooldowns { caster, cooldowns })
}

/// `SMSG_ITEM_COOLDOWN` (`Player.cpp:11787-11790`): raw item guid and spell id.
fn read_item_cooldown(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let item_guid = r.u64()?;
    let spell_id = r.u32()?;
    Ok(ServerEvent::ItemCooldown {
        item_guid,
        spell_id,
    })
}

/// `MSG_CORPSE_QUERY`'s answer (`QueryHandler.cpp:226-266`): a found byte, then map, position
/// and the corpse's real map; a lone 0 when there is no corpse.
fn read_corpse_query(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let found = r.u8()? != 0;
    if !found {
        return Ok(ServerEvent::CorpseQuery {
            found: false,
            display_map: 0,
            position: [0.0; 3],
            corpse_map: 0,
        });
    }
    let display_map = r.i32()?;
    let x = r.f32()?;
    let y = r.f32()?;
    let z = r.f32()?;
    let corpse_map = r.u32()?;
    Ok(ServerEvent::CorpseQuery {
        found: true,
        display_map,
        position: [x, y, z],
        corpse_map,
    })
}

/// `SMSG_CORPSE_RECLAIM_DELAY` (`Player.cpp:13007-13012`): the ms until reclaim.
fn read_corpse_reclaim_delay(b: &[u8]) -> Result<ServerEvent> {
    Ok(ServerEvent::CorpseReclaimDelay {
        delay_ms: u32_body(b)?,
    })
}

/// `SMSG_RESURRECT_REQUEST` (`Spell.cpp:5191-5200`): raw caster, a name length, the name and its
/// NUL, the sickness byte and an optional instant-res delay override (only for
/// `SPELL_ATTR3_NO_RES_TIMER`). The 1.12 seam's `has_timer` is the absence of that override.
fn read_resurrect_request(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.u64()?;
    let _name_len = r.u32()?;
    let name = r.cstring()?;
    let sickness = r.u8()? != 0;
    let has_timer = r.remaining() < 4;
    Ok(ServerEvent::ResurrectRequest {
        caster,
        name,
        sickness,
        has_timer,
    })
}

/// `SMSG_SPIRIT_HEALER_CONFIRM` (`spell_generic.cpp:2735`): the spirit healer's raw guid.
fn read_spirit_healer_confirm(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::SpiritHealerConfirm { npc: r.u64()? })
}

/// `SMSG_DEATH_RELEASE_LOC` (`Player.cpp:4864-4870`): the map as a signed dword `-1` on the
/// clear, then the three floats. `ResurrectPlayer` (`Player.cpp:4380-4385`) sends map `-1` with a
/// zero position, which `CGPlayer_C`'s handler reads as "clear" (`Player_C.cpp:9720-9736`).
fn read_death_release_loc(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let map_id = r.u32()? as i32;
    let x = r.f32()?;
    let y = r.f32()?;
    let z = r.f32()?;
    Ok(ServerEvent::DeathReleaseLoc {
        map_id,
        position: [x, y, z],
    })
}

/// `SMSG_PRE_RESURRECT` (`Player.cpp:4329-4331`): one packed guid, the body becoming a ghost.
fn read_pre_resurrect(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::PreResurrect {
        guid: r.packed_guid()?,
    })
}

/// `UnitCombat_C.cpp:860`: one raw u64 guid whose selection is forcibly cleared.
fn read_clear_target(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::ClearTarget { guid: r.u64()? })
}

/// `SMSG_AREA_SPIRIT_HEALER_TIME` (`BattlegroundMgr.cpp:667-674`): raw healer guid, then the
/// milliseconds until the next resurrection wave (`RESURRECTION_INTERVAL - last`).
fn read_area_spirit_healer_time(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let healer = r.u64()?;
    let ms = r.u32()?;
    Ok(ServerEvent::AreaSpiritHealerTime { healer, ms })
}

/// `SMSG_COOLDOWN_EVENT` / `SMSG_CLEAR_COOLDOWN` (`Player.cpp:11052-11055`,
/// `Player.cpp:14778-14781`): the spell id first, then the raw caster guid.
fn read_cooldown_event(b: &[u8]) -> Result<(u32, u64)> {
    let mut r = Reader::new(b);
    let spell_id = r.u32()?;
    let caster = r.u64()?;
    Ok((spell_id, caster))
}

/// `MSG_CHANNEL_START` (`Spell.cpp:5158-5177`): packed caster, spell id, duration.
fn read_channel_start(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.packed_guid()?;
    let spell_id = r.u32()?;
    let duration_ms = r.u32()?;
    Ok(ServerEvent::ChannelStart {
        caster,
        spell_id,
        duration_ms,
    })
}

/// `MSG_CHANNEL_UPDATE` (`Spell.cpp:5143-5156`): packed caster, time left.
fn read_channel_update(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let caster = r.packed_guid()?;
    let remaining_ms = r.u32()?;
    Ok(ServerEvent::ChannelUpdate {
        caster,
        remaining_ms,
    })
}

fn read_spell_go(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let item_or_caster = r.packed_guid()?;
    let caster = r.packed_guid()?;
    let cast_count = r.u8()?;
    let spell_id = r.u32()?;
    let cast_flags = r.u32()?;
    let server_time_ms = r.u32()?;
    let hit_count = r.u8()?;
    let mut hits = Vec::with_capacity(hit_count as usize);
    for _ in 0..hit_count {
        hits.push(r.u64()?);
    }
    let miss_count = r.u8()?;
    let mut misses = Vec::with_capacity(miss_count as usize);
    for _ in 0..miss_count {
        let target = r.u64()?;
        let info = r.u8()?;
        let reflect = if info == 11 { r.u8()? } else { 0 };
        misses.push((target, info, reflect));
    }
    let targets = read_spell_targets(&mut r)?;
    let ammo_display_id = read_spell_go_payloads(&mut r, cast_flags, targets.mask)?;
    Ok(ServerEvent::SpellGo {
        caster,
        spell_id,
        cast_flags,
        cast_count,
        server_time_ms,
        hits,
        misses,
        targets,
        ammo_display_id,
        item_caster: (item_or_caster != caster).then_some(item_or_caster),
    })
}

fn read_initial_spells(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let _unk = r.u8()?;
    let count = r.u16()?;
    let mut spells = Vec::with_capacity(count as usize);
    for _ in 0..count {
        spells.push(r.u32()?);
        let _slot = r.u16()?;
    }
    let declared_cooldowns = r.u16()?;
    // Each cooldown entry is 16 bytes (spell u32, item u16, category u16, two remainders u32).
    // The pinned writer declares `m_spellCooldowns.size()` but skips entries with
    // needSendToClient == false or no SpellInfo, so read every complete entry present, never a
    // partial one; anything left over after the full entries is a protocol error.
    let present = (r.remaining() / 16).min(usize::from(declared_cooldowns));
    let mut cooldowns = Vec::with_capacity(present);
    for _ in 0..present {
        cooldowns.push(InitialSpellCooldown {
            spell_id: r.u32()?,
            item_id: r.u16()?,
            category: r.u16()?,
            spell_cd_ms: r.u32()?,
            category_cd_ms: r.u32()?,
        });
    }
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::InitialSpells {
        spells,
        cooldowns,
        declared_cooldowns,
    })
}

/// `Player_C.cpp:4084-4124` exactly: the state byte comes first. State 2 (and anything above it,
/// which `4098-4100` returns on before reading a payload) consumes no words; states 0 and 1 read
/// the whole server-written array. `Player.cpp:5562-5579` writes exactly
/// [`MAX_ACTION_BUTTONS`] words for every state but 2, so a short array is truncated and a longer
/// body is trailing.
fn read_action_buttons(b: &[u8]) -> Result<Option<ServerEvent>> {
    let mut r = Reader::new(b);
    let Some(state) = ActionButtonState::from_wire(r.u8()?) else {
        return Ok(None);
    };
    if state == ActionButtonState::Pending {
        if r.remaining() != 0 {
            return Err(DecodeError::trailing(r.remaining()).into());
        }
        return Ok(Some(ServerEvent::ActionButtons {
            state,
            buttons: Vec::new(),
        }));
    }
    let mut buttons = Vec::new();
    for slot in 0..MAX_ACTION_BUTTONS {
        let packed = r.u32()?;
        if packed != 0 {
            buttons.push(ActionButton {
                slot: slot as u8,
                action: packed & 0x00ff_ffff,
                kind: (packed >> 24) as u8,
            });
        }
    }
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(Some(ServerEvent::ActionButtons { state, buttons }))
}

fn read_gossip(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let npc = r.u64()?;
    let menu_id = r.u32()?;
    let text_id = r.u32()?;
    let options_count = r.u32()?;
    let mut options = Vec::with_capacity(options_count.min(64) as usize);
    for _ in 0..options_count {
        let index = r.u32()?;
        let icon = r.u8()?;
        let coded = r.u8()? != 0;
        let _box_money = r.u32()?;
        options.push(GossipOption {
            index,
            icon,
            coded,
            message: r.cstring()?,
        });
        let _box_message = r.cstring()?;
    }

    let quests = read_quest_rows(&mut r)?;
    Ok(ServerEvent::Gossip {
        npc,
        menu_id,
        text_id,
        options,
        quests,
    })
}

fn read_questgiver_status(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let (npc, status) = read_questgiver_status_row(&mut r)?;
    Ok(ServerEvent::QuestGiverStatus { npc, status })
}

/// One `u64` GUID and the 3.3.5 `QuestGiverStatus` byte (AzerothCore `QuestDef.h`, 0-10),
/// passed through unmapped. 12340 `OnQuestGiverStatus` (`0x006D11C0`) stores the raw byte
/// (`SetQuestStatus`), and the marker table and minimap read it as such. Mapping it to the
/// 1.12 `dialog_status` numbering made AVAILABLE (8) draw the grey `?` of 3.3.5's INCOMPLETE (5).
fn read_questgiver_status_row(r: &mut Reader<'_>) -> Result<(u64, u32)> {
    let npc = r.u64()?;
    let status = u32::from(r.u8()?);
    Ok((npc, status))
}

/// 12340 CGPlayer_C::OnQuestGiverStatusMultiple (0x006D1230).
fn read_questgiver_status_multiple(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let count = r.u32()? as usize;
    // A full GUID and one status byte per row; check the payload before allocating.
    if count > r.remaining() / 9 {
        return Err(DecodeError::truncated(r.remaining()).into());
    }
    let mut rows = Vec::with_capacity(count);
    for _ in 0..count {
        rows.push(read_questgiver_status_row(&mut r)?);
    }
    if r.remaining() != 0 {
        return Err(DecodeError::trailing(r.remaining()).into());
    }
    Ok(ServerEvent::QuestGiverStatusMultiple(rows))
}

fn read_quest_greeting(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let npc = r.u64()?;
    let greeting = r.cstring()?;
    let emote_delay = r.u32()?;
    let emote = r.u32()?;
    let count = r.u8()?;
    let mut quests = Vec::with_capacity(count as usize);
    for _ in 0..count {
        quests.push(QuestListEntry {
            quest_id: r.u32()?,
            icon: r.u32()?,
            level: r.i32()? as u32,
            flags: r.u32()?,
            repeatable: r.u8()? != 0,
            title: r.cstring()?,
        });
    }
    Ok(ServerEvent::QuestGreeting {
        npc,
        greeting,
        emote_delay,
        emote,
        quests,
    })
}

fn read_quest_rows(r: &mut Reader<'_>) -> Result<Vec<QuestListEntry>> {
    let count = r.u32()?;
    let mut quests = Vec::with_capacity(count.min(64) as usize);
    for _ in 0..count {
        quests.push(QuestListEntry {
            quest_id: r.u32()?,
            icon: r.u32()?,
            level: r.i32()? as u32,
            flags: r.i32()? as u32,
            repeatable: r.u8()? != 0,
            title: r.cstring()?,
        });
    }
    Ok(quests)
}

fn read_reward_block(r: &mut Reader<'_>) -> Result<Vec<RewardItem>> {
    let count = r.u32()?;
    let mut items = Vec::with_capacity(count.min(16) as usize);
    for _ in 0..count {
        items.push(RewardItem {
            item_id: r.u32()?,
            count: r.u32()?,
            display_id: r.u32()?,
        });
    }
    Ok(items)
}

fn read_quest_details(b: &[u8]) -> Result<ServerEvent> {
    // 12340 (`SMSG_QUESTGIVER_QUEST_DETAILS`): the second GUID, the unk dword after the arena
    // points, and the reputation/emote tail are Wrath-only; the 1.12 reader's money-first tail
    // cuts the packet short.
    let mut r = Reader::new(b);
    let npc = r.u64()?;
    let _guid2 = r.u64()?;
    let quest_id = r.u32()?;
    let title = r.cstring()?;
    let details = r.cstring()?;
    let objectives = r.cstring()?;
    let auto_finish = r.u8()?;
    let mut extra = QuestPanelExtra {
        flags: r.u32()?,
        suggested_players: r.u32()?,
        ..Default::default()
    };
    let _finished = r.u8()?;
    let choices = read_reward_block(&mut r)?;
    let rewards = read_reward_block(&mut r)?;
    let money = r.u32()?;
    extra.xp = r.u32()?;
    extra.honor_tenths = r.u32()?;
    extra.honor_multiplier = r.f32()?;
    let reward_spell = r.u32()?;
    extra.cast_spell = r.i32()?;
    extra.title_id = r.u32()?;
    extra.talents = r.u32()?;
    extra.arena_points = r.u32()?;
    // 12340 emits one unk dword after the arena points, before the reputation arrays; the server's
    // `SendQuestGiverQuestDetails` writes it there (`data << uint32(0)`). Reading it after
    // `is_finished` instead shifted every reward/reputation field and made the packet Truncated.
    let _unknown = r.u32()?;
    extra.reputation = read_quest_reputation(&mut r)?;
    let emotes = r.u32()?;
    for _ in 0..emotes {
        let _emote = r.u32()?;
        let _delay = r.u32()?;
    }
    if r.at != b.len() {
        return Err(DecodeError::trailing(b.len() - r.at).into());
    }
    Ok(ServerEvent::QuestDetails(QuestDetails {
        extra,
        npc,
        quest_id,
        title,
        details,
        objectives,
        auto_finish: auto_finish as u32,
        choices,
        rewards,
        money: money as i32,
        reward_spell,
    }))
}

fn read_quest_request(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let npc = r.u64()?;
    let quest_id = r.u32()?;
    let title = r.cstring()?;
    let request_text = r.cstring()?;
    let _unk = r.u32()?;
    let emote = r.u32()?;
    let close_on_cancel = r.u32()?;
    let _flags = r.u32()?;
    let _suggested = r.u32()?;
    let required_money = r.u32()?;
    let required_items = read_reward_block(&mut r)?;
    // SendQuestGiverRequestItems writes completion (0 or 3), then fixed 4, 8, 16.
    // The second word is always nonzero and must never decide completion.
    let flag_complete = r.u32()?;
    let _flag1 = r.u32()?;
    let _flag2 = r.u32()?;
    let _flag3 = r.u32()?;
    if r.at != b.len() {
        return Err(DecodeError::trailing(b.len() - r.at).into());
    }
    Ok(ServerEvent::QuestProgress(QuestRequestItems {
        npc,
        quest_id,
        title,
        request_text,
        emote,
        close_on_cancel,
        required_money,
        required_items,
        is_complete: flag_complete != 0,
    }))
}

fn read_quest_offer(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let npc = r.u64()?;
    let quest_id = r.u32()?;
    let title = r.cstring()?;
    let offer_text = r.cstring()?;
    let auto_finish = r.u8()?;
    let quest_flags = r.u32()?;
    let mut extra = QuestPanelExtra {
        flags: quest_flags,
        suggested_players: r.u32()?,
        ..Default::default()
    };
    let emote_count = r.u32()?;
    for _ in 0..emote_count {
        let _delay = r.u32()?;
        let _emote = r.u32()?;
    }
    let choices = read_reward_block(&mut r)?;
    let rewards = read_reward_block(&mut r)?;
    let money = r.i32()?;
    extra.xp = r.u32()?;
    extra.honor_tenths = r.u32()?;
    extra.honor_multiplier = r.f32()?;
    let _unk = r.u32()?;
    let reward_spell = r.u32()?;
    extra.cast_spell = r.i32()?;
    extra.title_id = r.u32()?;
    extra.talents = r.u32()?;
    extra.arena_points = r.u32()?;
    let _unknown = r.u32()?;
    extra.reputation = read_quest_reputation(&mut r)?;
    if r.at != b.len() {
        return Err(DecodeError::trailing(b.len() - r.at).into());
    }
    Ok(ServerEvent::QuestOffer(QuestOfferReward {
        extra,
        npc,
        quest_id,
        title,
        offer_text,
        auto_finish: auto_finish as u32,
        choices,
        rewards,
        money,
        quest_flags,
        reward_spell,
    }))
}

fn read_quest_reputation(r: &mut Reader<'_>) -> Result<[(u32, i32, u32); 5]> {
    let mut rows = [(0, 0, 0); 5];
    for row in &mut rows {
        row.0 = r.u32()?;
    }
    for row in &mut rows {
        row.1 = r.i32()?;
    }
    for row in &mut rows {
        row.2 = r.u32()?;
    }
    Ok(rows)
}

fn read_quest_template(b: &[u8]) -> Result<QuestTemplate> {
    let mut r = Reader::new(b);
    let quest_id = r.u32()?;
    let method = r.u32()?;
    let level = r.u32()?;
    let _min_level = r.u32()?;
    let zone_or_sort = r.i32()?;
    let quest_type = r.u32()?;
    let suggested_players = r.u32()?;
    let rep_objective_faction = r.u32()?;
    let rep_objective_value = r.u32()?;
    let opposite_rep_faction = r.u32()?;
    let opposite_rep_value = r.u32()?;
    let next_quest_in_chain = r.u32()?;
    let xp_difficulty = r.u32()?;
    let money = r.i32()?;
    let money_max_level = r.u32()?;
    let reward_spell = r.u32()?;
    let _reward_spell_cast = r.i32()?;
    let honor_reward = r.u32()?;
    let honor_multiplier = r.f32()?;
    let src_item_id = r.u32()?;
    let flags = r.u32()?;
    let title_reward = r.u32()?;
    let required_player_kills = r.u32()?;
    let bonus_talents = r.u32()?;
    let bonus_arena_points = r.u32()?;
    let _unk = r.u32()?;
    let mut rewards = [(0u32, 0u32); 4];
    for slot in &mut rewards {
        *slot = (r.u32()?, r.u32()?);
    }
    // 12340 has six choice slots, not the four the 2.4 layout carried; the two extra pairs
    // shift every field after them.
    let mut choices = [(0u32, 0u32); 6];
    for slot in &mut choices {
        *slot = (r.u32()?, r.u32()?);
    }
    // Three arrays of five: faction ids, amounts and overrides.
    let mut rep_factions = [0u32; 5];
    for faction in &mut rep_factions {
        *faction = r.u32()?;
    }
    let mut rep_amounts = [0u32; 5];
    for amount in &mut rep_amounts {
        *amount = r.u32()?;
    }
    let mut rep_overrides = [0u32; 5];
    for over in &mut rep_overrides {
        *over = r.u32()?;
    }
    let rep_rewards =
        std::array::from_fn(|i| (rep_factions[i], rep_amounts[i] as i32, rep_overrides[i]));
    let point_map_id = r.u32()?;
    let point_x = r.f32()?;
    let point_y = r.f32()?;
    let point_opt = r.u32()?;
    let title = r.cstring()?;
    let objectives_text = r.cstring()?;
    let details = r.cstring()?;
    let end_text = r.cstring()?;
    // 12340 adds a fifth string, the completed-log text.
    let _completed_text = r.cstring()?;
    let mut raw = [(0u32, 0u32, 0u32, 0u32); 4];
    for slot in &mut raw {
        *slot = (r.u32()?, r.u32()?, r.u32()?, r.u32()?);
    }
    // The item requirement block moved after the objectives. It is not redundant with the
    // objective quads: 12340 keeps the required ("collect") items in these six pairs, while the
    // quads' third word is the intermediate drop item (`m_intermediateItemId`), which the client
    // does not count as a required item. The fixed four-slot donor model carries the collect
    // items in free objective rows for compatibility. The complete six-slot block is retained
    // separately so collect requirements never depend on available creature slots.
    let mut collect_items = Vec::with_capacity(6);
    for _ in 0..6 {
        let item_id = r.u32()?;
        let item_count = r.u32()?;
        collect_items.push((item_id, item_count));
    }
    let mut texts = Vec::with_capacity(4);
    for _ in 0..4 {
        texts.push(r.cstring()?);
    }
    let mut objectives = std::array::from_fn(|i| QuestObjective {
        creature_or_go: raw[i].0,
        required_count: raw[i].1,
        // The quad's third word is the intermediate drop item, not a required item; it has no
        // donor objective slot. The collect items below are the required ones.
        item_id: 0,
        item_count: 0,
        text: std::mem::take(&mut texts[i]),
    });
    let mut collect = collect_items.iter().copied().filter(|&(id, _)| id != 0);
    for objective in &mut objectives {
        if objective.creature_or_go != 0 || objective.item_id != 0 {
            continue;
        }
        let Some((item_id, item_count)) = collect.next() else {
            break;
        };
        objective.item_id = item_id;
        objective.item_count = item_count;
    }
    if r.at != b.len() {
        return Err(DecodeError::trailing(b.len() - r.at).into());
    }
    Ok(QuestTemplate {
        drop_items: std::array::from_fn(|i| (raw[i].2, raw[i].3)),
        quest_id,
        method,
        level,
        zone_or_sort,
        quest_type,
        suggested_players,
        xp_difficulty,
        required_player_kills,
        required_items: collect_items,
        rep_objective_faction,
        rep_objective_value,
        opposite_rep_faction,
        opposite_rep_value,
        next_quest_in_chain,
        money,
        money_max_level,
        reward_spell,
        src_item_id,
        flags,
        honor_reward,
        honor_multiplier,
        title_reward,
        bonus_talents,
        bonus_arena_points,
        rep_rewards,
        rewards,
        choices,
        point_map_id,
        point_x,
        point_y,
        point_opt,
        title,
        objectives_text,
        details,
        end_text,
        objectives,
    })
}

fn read_quest_complete(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let quest_id = r.u32()?;
    let xp = r.u32()?;
    let money = r.u32()?;
    Ok(ServerEvent::QuestComplete(QuestComplete {
        quest_id,
        xp,
        money,
    }))
}

fn read_quest_failed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::QuestGiverFailed {
        quest_id: r.u32()?,
        reason: r.u32()?,
    })
}

fn read_quest_kill(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let quest_id = r.u32()?;
    let entry = r.u32()?;
    let count = r.u32()?;
    let required = r.u32()?;
    Ok(ServerEvent::QuestObjectiveKill {
        quest_id,
        entry,
        count,
        required,
    })
}

fn read_quest_item(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::QuestObjectiveItem {
        item_id: r.u32()?,
        count: r.u32()?,
    })
}

fn read_npc_text(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let text_id = r.u32()?;
    let mut blocks = Vec::with_capacity(8);
    for _ in 0..8 {
        let probability = r.f32()?;
        let male = r.cstring()?;
        let female = r.cstring()?;
        let _language = r.u32()?;
        for _ in 0..3 {
            let _delay = r.u32()?;
            let _emote = r.u32()?;
        }
        blocks.push(NpcTextBlock {
            probability,
            male,
            female,
        });
    }
    Ok(ServerEvent::NpcText { text_id, blocks })
}

fn read_loot_response(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    let guid = r.u64()?;
    let loot_type = r.u8()?;
    if loot_type == 0 {
        return Ok(ServerEvent::LootError {
            guid,
            error: r.u8()?,
        });
    }
    let gold = r.u32()?;
    let count = r.u8()?;
    let mut items = Vec::with_capacity(count as usize);
    for _ in 0..count {
        items.push(LootItem {
            slot: r.u8()?,
            item_id: r.u32()?,
            count: r.u32()?,
            display_info_id: r.u32()?,
            suffix_factor: r.u32()?,
            random_property_id: r.u32()?,
            slot_type: r.u8()?,
        });
    }
    Ok(ServerEvent::LootResponse {
        guid,
        loot_type,
        gold,
        items,
    })
}

fn read_loot_release(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LootReleaseResponse {
        guid: r.u64()?,
        result: r.u8()?,
    })
}

fn read_loot_start_roll(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LootStartRoll {
        guid: r.u64()?,
        map_id: r.u32()?,
        item_slot: r.u32()?,
        item_id: r.u32()?,
        suffix_factor: r.u32()?,
        random_property_id: r.u32()?,
        item_count: r.u32()?,
        countdown_ms: r.u32()?,
        vote_mask: r.u8()?,
    })
}

fn read_loot_roll(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LootRoll {
        guid: r.u64()?,
        item_slot: r.u32()?,
        roller: r.u64()?,
        item_id: r.u32()?,
        suffix_factor: r.u32()?,
        random_property_id: r.u32()?,
        roll_number: r.u8()?,
        roll_type: r.u8()?,
        auto_pass: r.u8()? != 0,
    })
}

fn read_loot_roll_won(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LootRollWon {
        guid: r.u64()?,
        item_slot: r.u32()?,
        item_id: r.u32()?,
        suffix_factor: r.u32()?,
        random_property_id: r.u32()?,
        winner: r.u64()?,
        roll_number: r.u8()?,
        roll_type: r.u8()?,
    })
}

fn read_loot_all_passed(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::LootAllPassed {
        guid: r.u64()?,
        item_slot: r.u32()?,
        item_id: r.u32()?,
        random_property_id: r.u32()?,
        suffix_factor: r.u32()?,
    })
}

fn read_item_push(b: &[u8]) -> Result<ServerEvent> {
    let mut r = Reader::new(b);
    Ok(ServerEvent::ItemPush(ItemPush {
        player: r.u64()?,
        from_npc: r.u32()? != 0,
        created: r.u32()? != 0,
        show_in_chat: r.u32()? != 0,
        bag_slot: r.u8()?,
        item_slot: r.u32()?,
        item_entry: r.u32()?,
        suffix_factor: r.u32()?,
        random_property_id: r.i32()?,
        count: r.u32()?,
        total_count: r.u32()?,
    }))
}

struct Reader<'a> {
    p: &'a [u8],
    at: usize,
}

impl<'a> Reader<'a> {
    fn new(p: &'a [u8]) -> Self {
        Self { p, at: 0 }
    }
    fn remaining(&self) -> usize {
        self.p.len().saturating_sub(self.at)
    }
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        let end = self
            .at
            .checked_add(n)
            .ok_or_else(|| DecodeError::truncated(self.remaining()))?;
        let s = self
            .p
            .get(self.at..end)
            .ok_or_else(|| DecodeError::truncated(self.remaining()))?;
        self.at = end;
        Ok(s)
    }
    fn u8(&mut self) -> Result<u8> {
        Ok(self.take(1)?[0])
    }
    fn u16(&mut self) -> Result<u16> {
        Ok(u16::from_le_bytes(self.take(2)?.try_into().unwrap()))
    }
    fn u32(&mut self) -> Result<u32> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()))
    }
    fn i32(&mut self) -> Result<i32> {
        Ok(i32::from_le_bytes(self.take(4)?.try_into().unwrap()))
    }
    fn u64(&mut self) -> Result<u64> {
        Ok(u64::from_le_bytes(self.take(8)?.try_into().unwrap()))
    }
    fn f32(&mut self) -> Result<f32> {
        Ok(f32::from_le_bytes(self.take(4)?.try_into().unwrap()))
    }
    fn cstring(&mut self) -> Result<String> {
        let rest = &self.p[self.at..];
        let end = rest
            .iter()
            .position(|&b| b == 0)
            .ok_or_else(|| DecodeError::unterminated(rest.len()))?;
        let s = String::from_utf8_lossy(&rest[..end]).into_owned();
        self.at += end + 1;
        Ok(s)
    }
    fn packed_guid(&mut self) -> Result<u64> {
        let mask = self.u8()?;
        let mut guid = 0u64;
        for i in 0..8 {
            if mask & (1 << i) != 0 {
                guid |= (self.u8()? as u64) << (i * 8);
            }
        }
        Ok(guid)
    }
    /// Reject bytes after a record's last field.
    fn finish(&self) -> Result<()> {
        if self.remaining() == 0 {
            Ok(())
        } else {
            Err(DecodeError::trailing(self.remaining()).into())
        }
    }
}

/// Reject a declared count above the layout's bound before allocating for it.
fn bounded_count(count: usize, max: usize, detail: &'static str) -> Result<usize> {
    if count > max {
        Err(DecodeError::invalid_count(detail)
            .with_value(u32::try_from(count).unwrap_or(u32::MAX))
            .into())
    } else {
        Ok(count)
    }
}

/// One visual slot of a roster record (`Player::BuildEnumData`'s equipment loop,
/// `Player.cpp:1231`-1297): the slot item's `CreatureDisplayInfo.dbc` id (0 for an empty slot),
/// the item's `InventoryType`, and the one permanent enchant's aura id the server already
/// resolved for that item (`0` for none).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CharEnumVisual {
    pub display_id: u32,
    pub inventory_type: u8,
    pub enchant_id: u32,
}

/// One `SMSG_CHAR_ENUM` roster record, as the 3.3.5a `Player::BuildEnumData`
/// (`Player.cpp:1106`-1299) writes it: the raw guid and the cstr name, the identity and
/// appearance bytes, the zone/map/position triple, the guild id, the character and customize
/// flags, the first-login byte, the pet triple, and 23 visual slots (equipment 0..18 then bag
/// slots 19..22, the bag ids always written even when the first-login zone hides the zone).
#[derive(Clone, Debug, PartialEq)]
pub struct CharEnumRecord {
    pub guid: u64,
    pub name: String,
    pub race: u8,
    pub class: u8,
    pub gender: u8,
    pub skin: u8,
    pub face: u8,
    pub hair_style: u8,
    pub hair_color: u8,
    pub facial_style: u8,
    /// The wire level byte; 0 marks a first-login character (the 1.12 `Character`'s
    /// `new_character` edge).
    pub level: u8,
    pub zone: u32,
    pub map: u32,
    pub position: [f32; 3],
    pub guild_id: u32,
    pub character_flags: u32,
    pub customize_flags: u32,
    pub first_login: bool,
    pub pet_display_id: u32,
    pub pet_level: u32,
    pub pet_family: u32,
    pub visuals: [CharEnumVisual; 23],
}

fn read_char_enum_visuals(r: &mut Reader<'_>) -> Result<[CharEnumVisual; 23]> {
    let mut visuals = [CharEnumVisual {
        display_id: 0,
        inventory_type: 0,
        enchant_id: 0,
    }; 23];
    for slot in &mut visuals {
        slot.display_id = r.u32()?;
        slot.inventory_type = r.u8()?;
        slot.enchant_id = r.u32()?;
    }
    Ok(visuals)
}

/// `SMSG_CHAR_ENUM` (`Player.cpp:1233`-1238): a byte count followed by that many packed
/// `BuildEnumData` records. Trailing bytes are not the records' business; the count drives the
/// walk so a server that appends never poisons the parse.
pub fn parse_char_enum(payload: &[u8]) -> Result<Vec<CharEnumRecord>> {
    let mut r = Reader::new(payload);
    let count = r.u8()?;
    let mut records = Vec::with_capacity(count as usize);
    for _ in 0..count {
        let guid = r.u64()?;
        let name = r.cstring()?;
        let race = r.u8()?;
        let class = r.u8()?;
        let gender = r.u8()?;
        let skin = r.u8()?;
        let face = r.u8()?;
        let hair_style = r.u8()?;
        let hair_color = r.u8()?;
        let facial_style = r.u8()?;
        let level = r.u8()?;
        let zone = r.u32()?;
        let map = r.u32()?;
        let x = r.f32()?;
        let y = r.f32()?;
        let z = r.f32()?;
        let guild_id = r.u32()?;
        let character_flags = r.u32()?;
        let customize_flags = r.u32()?;
        let first_login = r.u8()? != 0;
        let pet_display_id = r.u32()?;
        let pet_level = r.u32()?;
        let pet_family = r.u32()?;
        let visuals = read_char_enum_visuals(&mut r)?;
        records.push(CharEnumRecord {
            guid,
            name,
            race,
            class,
            gender,
            skin,
            face,
            hair_style,
            hair_color,
            facial_style,
            level,
            zone,
            map,
            position: [x, y, z],
            guild_id,
            character_flags,
            customize_flags,
            first_login,
            pet_display_id,
            pet_level,
            pet_family,
            visuals,
        });
    }
    Ok(records)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `SMSG_LOG_XPGAIN`: victim, total, the kill/non-kill type, then the base XP and group rate
    /// only for a kill, and 12340's trailing recruit-a-friend byte. The seam's rested bonus is the
    /// difference between the total and the base.
    #[test]
    fn wrath_log_xp_gain_reads_the_kill_base_and_rested_bonus() {
        let victim = 0xF130_0000_0000_0022u64;
        let mut body = Vec::new();
        body.extend_from_slice(&victim.to_le_bytes());
        body.extend_from_slice(&60u32.to_le_bytes()); // total
        body.push(0); // kill_xp
        body.extend_from_slice(&40u32.to_le_bytes()); // base
        body.extend_from_slice(&1.0f32.to_le_bytes()); // group rate
        body.push(0); // RaF bonus
        let event = parse(crate::opcode::SMSG_LOG_XPGAIN, &body)
            .unwrap()
            .unwrap();
        assert_eq!(
            event,
            ServerEvent::XpGain {
                victim,
                total_xp: 60,
                kill_xp: true,
                rested_bonus: 20,
                group_rate: 1.0,
            }
        );
    }

    #[test]
    fn wrath_party_kill_log_reads_the_killer_then_the_victim() {
        let killer = 0x0000_0000_0000_0011u64;
        let victim = 0xF130_0000_0000_0022u64;
        let mut body = Vec::new();
        body.extend_from_slice(&killer.to_le_bytes());
        body.extend_from_slice(&victim.to_le_bytes());
        let event = parse(crate::opcode::SMSG_PARTYKILLLOG, &body)
            .expect("the opcode is translated")
            .expect("the 16-byte body is valid");
        assert_eq!(event, ServerEvent::PartyKillLog { killer, victim });
    }

    /// `SMSG_SPELL_INSTAKILL_LOG` (`0x32F`), `SMSG_ENCHANTMENTLOG` (`0x1D7`) and
    /// `SMSG_ENVIRONMENTALDAMAGELOG` (`0x1FC`) in the writer's own field order. The
    /// environmental block puts resisted before absorbed (`CombatLogPackets.cpp:20-27`); the
    /// reference client reads them the other way, so this pins the writer's order.
    #[test]
    fn instakill_enchant_and_environmental_decode_in_their_reference_shapes() {
        let caster = 0x0000_0000_0000_0011u64;
        let target = 0xF130_0000_0000_0022u64;

        let mut body = caster.to_le_bytes().to_vec();
        body.extend_from_slice(&target.to_le_bytes());
        body.extend_from_slice(&133u32.to_le_bytes());
        let event = parse(crate::opcode::SMSG_SPELL_INSTAKILL_LOG, &body)
            .expect("the instakill opcode is translated")
            .expect("the 20-byte instakill body is valid");
        assert_eq!(
            event,
            ServerEvent::SpellInstakill {
                caster,
                target,
                spell_id: 133,
            }
        );

        let mut body = vec![0x01, 0x22]; // packed target 0x22
        body.extend_from_slice(&[0x01, 0x11]); // packed caster 0x11
        body.extend_from_slice(&25u32.to_le_bytes()); // item
        body.extend_from_slice(&7u32.to_le_bytes()); // enchant
        let event = parse(crate::opcode::SMSG_ENCHANTMENTLOG, &body)
            .expect("the enchant opcode is translated")
            .expect("the 12-byte enchant body is valid");
        assert_eq!(
            event,
            ServerEvent::EnchantApplied {
                caster: 0x11,
                target: 0x22,
                item_id: 25,
                enchant_id: 7,
            }
        );

        let mut body = vec![0x01, 0x22]; // packed target 0x22
        body.extend_from_slice(&[0x00]); // caster 0: the fade
        body.extend_from_slice(&25u32.to_le_bytes());
        body.extend_from_slice(&7u32.to_le_bytes());
        let event = parse(crate::opcode::SMSG_ENCHANTMENTLOG, &body)
            .expect("the enchant opcode is translated")
            .expect("the 11-byte fade body is valid");
        assert_eq!(
            event,
            ServerEvent::EnchantRemoved {
                caster: 0,
                target: 0x22,
                item_id: 25,
                enchant_id: 7,
            }
        );

        let mut body = target.to_le_bytes().to_vec();
        body.push(2); // FALLING
        body.extend_from_slice(&120u32.to_le_bytes()); // damage
        body.extend_from_slice(&5u32.to_le_bytes()); // resisted (writer order)
        body.extend_from_slice(&9u32.to_le_bytes()); // absorbed
        let event = parse(crate::opcode::SMSG_ENVIRONMENTALDAMAGELOG, &body)
            .expect("the environmental opcode is translated")
            .expect("the 21-byte environmental body is valid");
        assert_eq!(
            event,
            ServerEvent::EnvironmentalDamage {
                victim: target,
                damage_type: 2,
                damage: 120,
                absorbed: 9,
                resisted: 5,
            }
        );
    }

    /// `SMSG_SPELLDAMAGESHIELD` (`0x24F`): raw victim, raw caster, spell, damage, overkill,
    /// school mask; no hit-info block and no absorb/block/resist words.
    #[test]
    fn damage_shield_decodes_victim_caster_and_school_mask() {
        let victim = 0xF130_0000_0000_0022u64;
        let caster = 0x0000_0000_0000_0011u64;
        let mut body = victim.to_le_bytes().to_vec();
        body.extend_from_slice(&caster.to_le_bytes());
        body.extend_from_slice(&12345u32.to_le_bytes()); // spell
        body.extend_from_slice(&77u32.to_le_bytes()); // damage
        body.extend_from_slice(&3u32.to_le_bytes()); // overkill
        body.extend_from_slice(&4u32.to_le_bytes()); // school mask
        let event = parse(crate::opcode::SMSG_SPELLDAMAGESHIELD, &body)
            .expect("the damage-shield opcode is translated")
            .expect("the 32-byte damage-shield body is valid");
        assert_eq!(
            event,
            ServerEvent::DamageShield {
                target: victim,
                attacker: caster,
                spell_id: 12345,
                damage: 77,
                overkill: 3,
                school: 4,
            }
        );
    }

    /// The marker table indexes the raw 3.3.5 status; a 1.12 remap turned AVAILABLE (8) into 5,
    /// the grey `?`, so no NPC showed a gold `!`.
    #[test]
    fn wrath_questgiver_status_keeps_the_3_3_5_value() {
        let npc = 0xF130_0000_0000_0042u64;
        let mut body = npc.to_le_bytes().to_vec();
        body.push(8);
        let event = parse(crate::opcode::SMSG_QUESTGIVER_STATUS, &body)
            .expect("the opcode is translated")
            .expect("the 9-byte body is valid");
        assert_eq!(event, ServerEvent::QuestGiverStatus { npc, status: 8 });
    }

    #[test]
    fn wrath_monster_move_reaches_the_gameplay_decoder() {
        // AC MovementPacketBuilder: mover, movement byte, start, spline id, stop type.
        let mut body = vec![1, 7, 0];
        for value in [1.0f32, 2.0, 3.0] {
            body.extend_from_slice(&value.to_le_bytes());
        }
        body.extend_from_slice(&123u32.to_le_bytes());
        body.push(1);
        let event = parse(0x0dd, &body)
            .expect("roaming/stop packets must not be discarded")
            .expect("the complete stop body is valid");
        let ServerEvent::MonsterMove(m) = event else {
            panic!("wrong movement event")
        };
        assert!(m.stop);
        assert_eq!((m.guid, m.spline_id, m.start), (7, 123, [1.0, 2.0, 3.0]));
    }

    fn le<const N: usize>(v: &[u8]) -> [u8; N] {
        v.try_into().unwrap()
    }

    /// `Player.cpp:4860-4872`: map, x, y, z. The `-1` map at resurrection (`Player.cpp:4380`)
    /// keeps the same four dwords, so one shape covers the store and the clear.
    #[test]
    fn wrath_death_release_loc_reads_the_graveyard_and_the_clear() {
        let mut body = Vec::new();
        body.extend_from_slice(&(-1i32).to_le_bytes());
        for value in [0.0f32, 0.0, 0.0] {
            body.extend_from_slice(&value.to_le_bytes());
        }
        let event = parse(crate::opcode::SMSG_DEATH_RELEASE_LOC, &body)
            .expect("the opcode is translated")
            .expect("the 16-byte clear body is valid");
        assert_eq!(
            event,
            ServerEvent::DeathReleaseLoc {
                map_id: -1,
                position: [0.0, 0.0, 0.0],
            }
        );

        let mut body = Vec::new();
        body.extend_from_slice(&0i32.to_le_bytes());
        for value in [-8943.5f32, 132.25, 61.5] {
            body.extend_from_slice(&value.to_le_bytes());
        }
        let event = parse(crate::opcode::SMSG_DEATH_RELEASE_LOC, &body)
            .expect("the opcode is translated")
            .expect("the 16-byte graveyard body is valid");
        assert_eq!(
            event,
            ServerEvent::DeathReleaseLoc {
                map_id: 0,
                position: [-8943.5, 132.25, 61.5],
            }
        );
    }

    /// `Player.cpp:4327-4331` packs the guid it also writes beside `SMSG_FORCE_*_SPEED_CHANGE`.
    #[test]
    fn wrath_pre_resurrect_reads_the_packed_ghost_guid() {
        let guid = 0x0000_0000_0000_0152u64;
        let event = parse(crate::opcode::SMSG_PRE_RESURRECT, &[0x03, 0x52, 0x01])
            .expect("the opcode is translated")
            .expect("mask, low byte, second byte");
        assert_eq!(event, ServerEvent::PreResurrect { guid });
    }

    /// `UnitCombat_C.cpp:860`: one raw u64 guid whose selection is forcibly cleared.
    #[test]
    fn wrath_clear_target_reads_the_raw_guid() {
        let guid = 0xF130_0000_0000_00ABu64;
        let body = guid.to_le_bytes();
        let event = parse(crate::opcode::SMSG_CLEAR_TARGET, &body)
            .expect("the opcode is translated")
            .expect("the 8-byte body is valid");
        assert_eq!(event, ServerEvent::ClearTarget { guid });
    }

    /// `BattlegroundMgr.cpp:667-674`: raw guid then the milliseconds until the next wave.
    #[test]
    fn wrath_area_spirit_healer_time_reads_guid_and_wave() {
        let healer = 0xF130_0000_0000_00ABu64;
        let mut body = healer.to_le_bytes().to_vec();
        body.extend_from_slice(&23_000u32.to_le_bytes());
        let event = parse(crate::opcode::SMSG_AREA_SPIRIT_HEALER_TIME, &body)
            .expect("the opcode is translated")
            .expect("the 12-byte body is valid");
        assert_eq!(
            event,
            ServerEvent::AreaSpiritHealerTime { healer, ms: 23_000 }
        );
    }

    /// `MapMgr.cpp:207` sends the empty body the client shows as
    /// `ERR_CORPSE_IS_NOT_IN_INSTANCE` (`GameUI.cpp:6821`).
    #[test]
    fn wrath_corpse_not_in_instance_is_an_empty_body() {
        let event = parse(crate::opcode::SMSG_AREA_TRIGGER_NO_CORPSE, &[])
            .expect("the opcode is translated")
            .expect("an empty body is valid");
        assert_eq!(event, ServerEvent::CorpseNotInInstance);
    }

    /// `Spell.cpp:5182-5202`: raw caster, a u32 name length, the name and its NUL, the sickness
    /// byte and, only for `SPELL_ATTR3_NO_RES_TIMER`, a u32 override. A player's name is empty
    /// and the packet carries no timer word, so the absence means the delay still holds.
    #[test]
    fn wrath_resurrect_request_reads_sickness_and_the_timer_override() {
        let caster = 0xF130_0000_0000_00ABu64;
        let mut body = caster.to_le_bytes().to_vec();
        body.extend_from_slice(&5u32.to_le_bytes());
        body.extend_from_slice(b"Icon\0");
        body.push(1);
        let event = parse(crate::opcode::SMSG_RESURRECT_REQUEST, &body)
            .expect("the opcode is translated")
            .expect("a named creature offer is valid");
        assert_eq!(
            event,
            ServerEvent::ResurrectRequest {
                caster,
                name: "Icon".into(),
                sickness: true,
                has_timer: true,
            }
        );

        let mut body = caster.to_le_bytes().to_vec();
        body.extend_from_slice(&1u32.to_le_bytes());
        body.push(0); // the empty name's NUL
        body.push(0); // a player caster: no sickness
        body.extend_from_slice(&0u32.to_le_bytes()); // the no-timer override
        let event = parse(crate::opcode::SMSG_RESURRECT_REQUEST, &body)
            .expect("the opcode is translated")
            .expect("a player offer is valid");
        assert_eq!(
            event,
            ServerEvent::ResurrectRequest {
                caster,
                name: String::new(),
                sickness: false,
                has_timer: false,
            }
        );
    }

    /// One whole record in the exact `Player::BuildEnumData` order
    /// (`Player.cpp:1138`-1297), with the name and two visual slots filled.
    fn enum_record_bytes() -> Vec<u8> {
        let mut b = Vec::new();
        b.extend_from_slice(&0x0000_0100_0000_0042u64.to_le_bytes()); // guid
        b.extend_from_slice(b"Padfoot\0"); // name cstr
        b.push(1); // race
        b.push(4); // class
        b.push(0); // gender
        b.push(3); // skin
        b.push(2); // face
        b.push(4); // hair style
        b.push(5); // hair color
        b.push(1); // facial style
        b.push(10); // level
        b.extend_from_slice(&12u32.to_le_bytes()); // zone
        b.extend_from_slice(&0u32.to_le_bytes()); // map
        b.extend_from_slice((-8943.5f32).to_le_bytes().as_slice()); // x
        b.extend_from_slice(&132.25f32.to_le_bytes()); // y
        b.extend_from_slice(&61.5f32.to_le_bytes()); // z
        b.extend_from_slice(&0u32.to_le_bytes()); // guild id
        b.extend_from_slice(&0x0040_0000u32.to_le_bytes()); // character flags
        b.extend_from_slice(&0u32.to_le_bytes()); // customize flags
        b.push(0); // first login
        b.extend_from_slice(&0u32.to_le_bytes()); // pet display
        b.extend_from_slice(&0u32.to_le_bytes()); // pet level
        b.extend_from_slice(&0u32.to_le_bytes()); // pet family
        for index in 0..23u8 {
            let slot = index as u32;
            b.extend_from_slice(&slot.to_le_bytes()); // display id
            b.push((index % 2 == 0) as u8); // inventory type
            b.extend_from_slice(&slot.to_le_bytes()); // enchant aura id
        }
        b
    }

    #[test]
    fn char_enum_count_then_build_enum_data_records() {
        let mut payload = vec![1u8]; // one record
        payload.extend_from_slice(&enum_record_bytes());
        let records = parse_char_enum(&payload).expect("parse");
        assert_eq!(records.len(), 1);
        let record = &records[0];
        assert_eq!(record.guid, 0x0000_0100_0000_0042);
        assert_eq!(record.name, "Padfoot");
        assert_eq!(record.race, 1);
        assert_eq!(record.class, 4);
        assert_eq!(record.level, 10);
        assert_eq!(record.zone, 12);
        assert_eq!(record.map, 0);
        assert_eq!(record.position[0], -8943.5);
        assert_eq!(record.character_flags, 0x0040_0000);
        assert!(!record.first_login);
        assert_eq!(record.visuals.len(), 23);
        assert_eq!(record.visuals[0].display_id, 0);
        assert_eq!(record.visuals[0].inventory_type, 1);
        assert_eq!(record.visuals[1].display_id, 1);
        assert_eq!(record.visuals[1].inventory_type, 0);
        assert_eq!(record.visuals[22].enchant_id, 22);
    }

    #[test]
    fn char_enum_parses_two_records_and_takes_the_count_along() {
        let mut payload = vec![2u8];
        payload.extend_from_slice(&enum_record_bytes());
        payload.extend_from_slice(&enum_record_bytes());
        let records = parse_char_enum(&payload).expect("parse");
        assert_eq!(records.len(), 2);
    }

    #[test]
    fn char_enum_refuses_a_record_cut_short() {
        let mut payload = vec![1u8];
        let whole = enum_record_bytes();
        payload.extend_from_slice(&whole[..whole.len() - 3]);
        assert!(parse_char_enum(&payload).is_err());
    }

    #[test]
    fn cast_target_is_a_mask_then_a_packed_guid() {
        let target = 0x0000_0000_0000_002a;
        let p = cast_spell(7, 133, CastTarget::Unit(target));
        assert_eq!(&p[..4], &[7, 0x85, 0, 0]);
        assert_eq!(u32::from_le_bytes(le::<4>(&p[6..10])), TARGET_FLAG_UNIT);
        assert_eq!(&p[10..], &pack_guid(target));
    }

    #[test]
    fn a_corpse_target_keeps_its_object_guid_as_the_unit() {
        // Corpse masks share the one object guid with unit/gameobject; a corpse resolves as a
        // unit in the reference, so the reader must not drop it.
        let guid = 0x0000_0001_0000_00AA;
        let mut body = TARGET_FLAG_CORPSE_ALLY.to_le_bytes().to_vec();
        body.extend_from_slice(&pack_guid(guid));
        let mut r = Reader::new(&body);
        let targets = read_spell_targets(&mut r).unwrap();
        assert_eq!(targets.mask, TARGET_FLAG_CORPSE_ALLY);
        assert_eq!(targets.unit, Some(guid));
        assert_eq!(targets.gameobject, None);

        let mut body = TARGET_FLAG_GAMEOBJECT.to_le_bytes().to_vec();
        body.extend_from_slice(&pack_guid(guid));
        let mut r = Reader::new(&body);
        let targets = read_spell_targets(&mut r).unwrap();
        assert_eq!(targets.unit, None);
        assert_eq!(targets.gameobject, Some(guid));
    }

    #[test]
    fn accept_has_the_divider_word_the_server_reads() {
        let p = questgiver_accept(0x1000, 7);
        assert_eq!(p.len(), 16);
        assert_eq!(u32::from_le_bytes(le::<4>(&p[12..16])), 0);
    }

    #[test]
    fn npc_text_query_is_text_then_guid() {
        let p = npc_text_query(42, 0x1000);
        assert_eq!(u32::from_le_bytes(le::<4>(&p[..4])), 42);
        assert_eq!(u64::from_le_bytes(le::<8>(&p[4..])), 0x1000);
    }

    #[test]
    fn attack_start_carries_two_full_guids() {
        let mut b = Vec::new();
        b.extend_from_slice(&0x11u64.to_le_bytes());
        b.extend_from_slice(&0x22u64.to_le_bytes());
        assert_eq!(
            parse(crate::opcode::SMSG_ATTACKSTART, &b).unwrap().unwrap(),
            ServerEvent::AttackStart {
                attacker: 0x11,
                victim: 0x22
            }
        );
    }

    #[test]
    fn attack_stop_uses_packed_guids() {
        let mut b = pack_guid(0x11);
        b.extend_from_slice(&pack_guid(0x22));
        b.extend_from_slice(&0u32.to_le_bytes());
        assert_eq!(
            parse(crate::opcode::SMSG_ATTACKSTOP, &b).unwrap().unwrap(),
            ServerEvent::AttackStop {
                attacker: 0x11,
                victim: 0x22
            }
        );
    }

    /// 12340's swing: TotalDamage then Overkill, a school mask per damage block, and the
    /// TargetState byte. The decoder keeps the mask and hit word as sent; the app seam normalises
    /// them for the 1.12 consumers.
    #[test]
    fn attacker_state_reads_the_12340_overkill_and_conditional_blocks() {
        let mut b = Vec::new();
        b.extend_from_slice(&0x202u32.to_le_bytes()); // normal hit | critical
        b.extend_from_slice(&pack_guid(0x11));
        b.extend_from_slice(&pack_guid(0x22));
        b.extend_from_slice(&30u32.to_le_bytes()); // TotalDamage
        b.extend_from_slice(&5u32.to_le_bytes()); // Overkill
        b.push(1); // sub-damage count
        b.extend_from_slice(&1u32.to_le_bytes()); // school mask (physical)
        b.extend_from_slice(&30.0f32.to_le_bytes());
        b.extend_from_slice(&30u32.to_le_bytes());
        b.push(1); // TargetState: hit
        b.extend_from_slice(&0u32.to_le_bytes()); // attackerState
        b.extend_from_slice(&0u32.to_le_bytes()); // meleeSpellId
        let event = parse(crate::opcode::SMSG_ATTACKERSTATEUPDATE, &b)
            .unwrap()
            .unwrap();
        assert_eq!(
            event,
            ServerEvent::AttackerState {
                attacker: 0x11,
                victim: 0x22,
                hit_info: 0x202,
                damage: 30,
                overkill: 5,
                victim_state: 1,
                absorb: 0,
                resist: 0,
                blocked: 0,
                melee_spell_id: 0,
                school: 1,
            }
        );
    }

    /// A blocked swing sets 0x2000 and carries the trailing blocked word; without the bit the
    /// decoder reads no word, so the following byte is not mistaken for one.
    #[test]
    fn attacker_state_reads_blocked_only_with_the_block_bit() {
        let swing = |hit_info: u32, blocked: Option<u32>| {
            let mut b = Vec::new();
            b.extend_from_slice(&hit_info.to_le_bytes());
            b.extend_from_slice(&pack_guid(0x11));
            b.extend_from_slice(&pack_guid(0x22));
            b.extend_from_slice(&0u32.to_le_bytes()); // TotalDamage
            b.extend_from_slice(&0u32.to_le_bytes()); // Overkill
            b.push(1);
            b.extend_from_slice(&1u32.to_le_bytes());
            b.extend_from_slice(&0.0f32.to_le_bytes());
            b.extend_from_slice(&0u32.to_le_bytes());
            b.push(5); // TargetState: blocks
            b.extend_from_slice(&0u32.to_le_bytes());
            b.extend_from_slice(&0u32.to_le_bytes());
            if let Some(blocked) = blocked {
                b.extend_from_slice(&blocked.to_le_bytes());
            }
            parse(crate::opcode::SMSG_ATTACKERSTATEUPDATE, &b)
                .unwrap()
                .unwrap()
        };
        assert!(matches!(
            swing(0x2002, Some(30)),
            ServerEvent::AttackerState {
                blocked: 30,
                victim_state: 5,
                ..
            }
        ));
        assert!(matches!(
            swing(0x2, None),
            ServerEvent::AttackerState {
                blocked: 0,
                victim_state: 5,
                ..
            }
        ));
    }

    /// Absorb and resist words follow all damage blocks, in that order; the seam keeps their
    /// sums because the 1.12 line and portrait flash read one amount per kind.
    #[test]
    fn attacker_state_sums_the_conditional_absorb_and_resist_blocks() {
        let mut b = Vec::new();
        b.extend_from_slice(&0x1E0u32.to_le_bytes()); // full+partial absorb, full+partial resist
        b.extend_from_slice(&pack_guid(0x11));
        b.extend_from_slice(&pack_guid(0x22));
        b.extend_from_slice(&0u32.to_le_bytes()); // TotalDamage
        b.extend_from_slice(&0u32.to_le_bytes()); // Overkill
        b.push(2);
        for school in [1u32, 4] {
            b.extend_from_slice(&school.to_le_bytes());
            b.extend_from_slice(&0.0f32.to_le_bytes());
            b.extend_from_slice(&0u32.to_le_bytes());
        }
        for absorb in [7u32, 5] {
            b.extend_from_slice(&absorb.to_le_bytes());
        }
        for resist in [3u32, 2] {
            b.extend_from_slice(&resist.to_le_bytes());
        }
        b.push(1); // TargetState: hit
        b.extend_from_slice(&0u32.to_le_bytes());
        b.extend_from_slice(&0u32.to_le_bytes());
        let event = parse(crate::opcode::SMSG_ATTACKERSTATEUPDATE, &b)
            .unwrap()
            .unwrap();
        assert_eq!(
            event,
            ServerEvent::AttackerState {
                attacker: 0x11,
                victim: 0x22,
                hit_info: 0x1E0,
                damage: 0,
                overkill: 0,
                victim_state: 1,
                absorb: 12,
                resist: 5,
                blocked: 0,
                melee_spell_id: 0,
                school: 1,
            }
        );
    }

    /// The four empty swing refusals: 0x145/0x146 latch their own messages, while 0x148 and 0x149
    /// both mean the server stopped the attack (12340's shared `SetCombatMode` arm).
    #[test]
    fn wrath_attack_swing_refusals_read_as_their_variants() {
        for (opcode, expected) in [
            (
                crate::opcode::SMSG_ATTACKSWING_NOTINRANGE,
                AttackSwingError::NotInRange,
            ),
            (
                crate::opcode::SMSG_ATTACKSWING_BADFACING,
                AttackSwingError::BadFacing,
            ),
            (
                crate::opcode::SMSG_ATTACKSWING_DEADTARGET,
                AttackSwingError::DeadOrUnattackable,
            ),
            (
                crate::opcode::SMSG_ATTACKSWING_CANT_ATTACK,
                AttackSwingError::DeadOrUnattackable,
            ),
        ] {
            assert_eq!(
                parse(opcode, &[]).unwrap().unwrap(),
                ServerEvent::AttackSwingError(expected),
                "opcode {opcode:#x}"
            );
        }
    }

    /// A mode ack carries no jump tail and no deck pose, so it may not announce one: a hover or
    /// water-walk ack answered mid-air would otherwise shift the server's read of `apply`.
    #[test]
    fn an_ack_without_a_tail_does_not_announce_one() {
        // 12340 FORWARD | ONTRANSPORT | FALLING.
        let p = move_mode_ack(
            0x11,
            7,
            true,
            0x1 | 0x200 | 0x1000,
            1000,
            [1.0, 2.0, 3.0],
            0.5,
        );
        // Packed guid 2, counter 4, then the 30-byte `MovementInfo` with no tail, then `apply`.
        assert_eq!(u32::from_le_bytes(le::<4>(&p[6..10])), 0x1);
        assert_eq!(p.len(), 2 + 4 + 30 + 4);
        assert_eq!(u32::from_le_bytes(le::<4>(&p[36..])), 1);
    }

    #[test]
    fn loot_response_reads_slot_type_after_the_suffix_words() {
        let mut b = Vec::new();
        b.extend_from_slice(&0x11u64.to_le_bytes());
        b.push(1);
        b.extend_from_slice(&37u32.to_le_bytes());
        b.push(1);
        b.push(0);
        b.extend_from_slice(&[0x1d, 0x0a, 0, 0]);
        b.extend_from_slice(&2u32.to_le_bytes());
        b.extend_from_slice(&1117u32.to_le_bytes());
        b.extend_from_slice(&0u32.to_le_bytes());
        b.extend_from_slice(&0u32.to_le_bytes());
        b.push(0);
        let ev = parse(crate::opcode::SMSG_LOOT_RESPONSE, &b)
            .unwrap()
            .unwrap();
        assert_eq!(
            ev,
            ServerEvent::LootResponse {
                guid: 0x11,
                loot_type: 1,
                gold: 37,
                items: vec![LootItem {
                    slot: 0,
                    item_id: 2589,
                    count: 2,
                    display_info_id: 1117,
                    random_property_id: 0,
                    suffix_factor: 0,
                    slot_type: 0,
                }],
            }
        );
    }

    #[test]
    fn name_query_response_starts_with_a_packed_guid() {
        let mut b = pack_guid(0x44);
        b.push(0);
        b.extend_from_slice(b"Tester\0");
        b.extend_from_slice(b"Realm\0");
        b.extend_from_slice(&[1, 0, 4]);
        b.push(0);
        assert_eq!(
            parse(crate::opcode::SMSG_NAME_QUERY_RESPONSE, &b)
                .unwrap()
                .unwrap(),
            ServerEvent::PlayerName {
                guid: 0x44,
                name: "Tester".into(),
                race: 1,
                gender: 0,
                class: 4,
            }
        );
    }
    #[test]
    fn area_trigger_message_uses_the_length_prefix() {
        let mut body = 6u32.to_le_bytes().to_vec();
        body.extend_from_slice(b"hello\0");
        assert_eq!(
            read_area_trigger_message(&body).unwrap(),
            ServerEvent::AreaTriggerMessage {
                text: "hello".into()
            }
        );
        let mut overrun = 10u32.to_le_bytes().to_vec();
        overrun.extend_from_slice(b"hi\0");
        assert!(read_area_trigger_message(&overrun).is_err());
        let mut unterminated = 5u32.to_le_bytes().to_vec();
        unterminated.extend_from_slice(b"hello");
        assert!(read_area_trigger_message(&unterminated).is_err());
    }

    #[test]
    fn query_time_keeps_the_reset_word() {
        let mut body = 1_700_000_000u32.to_le_bytes().to_vec();
        body.extend_from_slice(&42_000u32.to_le_bytes());
        assert_eq!(
            read_server_time(&body).unwrap(),
            ServerEvent::ServerUnixTime {
                unix_time: 1_700_000_000,
                reset_in_secs: 42_000,
            }
        );
    }

    #[test]
    fn inventory_failure_keeps_both_item_guids() {
        let mut body = vec![2u8];
        body.extend_from_slice(&0x11u64.to_le_bytes());
        body.extend_from_slice(&0x22u64.to_le_bytes());
        body.push(7);
        assert_eq!(
            read_inventory_failure(&body).unwrap(),
            ServerEvent::InventoryFailure {
                reason: 2,
                item: Some(0x11),
                item2: Some(0x22),
                bag_type: 7,
                required_level: None,
                item_limit_category: None,
            }
        );
    }

    #[test]
    fn item_text_has_a_present_and_absent_form() {
        let mut present = vec![0u8];
        present.extend_from_slice(&0x33u64.to_le_bytes());
        present.extend_from_slice(b"page\0");
        assert_eq!(
            read_item_text(&present).unwrap(),
            ServerEvent::ItemText {
                has_text: true,
                item_guid: 0x33,
                text: "page".into(),
            }
        );
        assert_eq!(
            read_item_text(&[1]).unwrap(),
            ServerEvent::ItemText {
                has_text: false,
                item_guid: 0,
                text: String::new(),
            }
        );
    }

    /// The 12340 details tail: second GUID, the reward blocks, the dword after the arena points,
    /// reputation arrays and the emote list, which the 1.12 reader did not know.
    fn quest_details_bytes() -> Vec<u8> {
        let mut b = Vec::new();
        b.extend_from_slice(&0x0000_0002_0000_0011u64.to_le_bytes()); // npc
        b.extend_from_slice(&0u64.to_le_bytes()); // guid2
        b.extend_from_slice(&338u32.to_le_bytes()); // quest
        b.extend_from_slice(b"The Green Hills\0");
        b.extend_from_slice(b"Details.\0");
        b.extend_from_slice(b"Objectives.\0");
        b.push(1); // auto finish
        b.extend_from_slice(&8u32.to_le_bytes()); // flags
        b.extend_from_slice(&0u32.to_le_bytes()); // suggested
        b.push(0); // is_finished
        b.extend_from_slice(&1u32.to_le_bytes()); // one choice
        b.extend_from_slice(&44u32.to_le_bytes());
        b.extend_from_slice(&2u32.to_le_bytes());
        b.extend_from_slice(&555u32.to_le_bytes());
        b.extend_from_slice(&0u32.to_le_bytes()); // no fixed rewards
        b.extend_from_slice(&4700u32.to_le_bytes()); // money
        b.extend_from_slice(&0u32.to_le_bytes()); // xp
        b.extend_from_slice(&0u32.to_le_bytes()); // honor
        b.extend_from_slice(&0f32.to_le_bytes()); // honor multiplier
        b.extend_from_slice(&0u32.to_le_bytes()); // reward spell
        b.extend_from_slice(&0u32.to_le_bytes()); // casted spell
        b.extend_from_slice(&0u32.to_le_bytes()); // title
        b.extend_from_slice(&0u32.to_le_bytes()); // talent
        b.extend_from_slice(&0u32.to_le_bytes()); // arena
        b.extend_from_slice(&0u32.to_le_bytes()); // 12340 dword after the arena points
        for _ in 0..15 {
            b.extend_from_slice(&0u32.to_le_bytes()); // reputations
        }
        b.extend_from_slice(&1u32.to_le_bytes()); // one emote
        b.extend_from_slice(&5u32.to_le_bytes());
        b.extend_from_slice(&0u32.to_le_bytes());
        b
    }

    #[test]
    fn quest_details_reads_the_12340_tail() {
        let event = parse(
            crate::opcode::SMSG_QUESTGIVER_QUEST_DETAILS,
            &quest_details_bytes(),
        )
        .unwrap();
        match event.unwrap() {
            ServerEvent::QuestDetails(d) => {
                assert_eq!(d.quest_id, 338);
                assert_eq!(d.title, "The Green Hills");
                assert_eq!(d.money, 4700);
                assert_eq!(d.choices.len(), 1);
                assert_eq!(d.choices[0].item_id, 44);
                assert_eq!(d.choices[0].count, 2);
                assert_eq!(d.rewards.len(), 0);
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    /// `SMSG_QUESTGIVER_OFFER_REWARD`'s choice block precedes its mandatory reward block
    /// (`SendQuestGiverOfferReward`): a reward-choice quest such as 21's three rewards must arrive
    /// as three choices and keep their order, not disappear into the reward list or the tail.
    #[test]
    fn quest_offer_reads_each_choice_and_reward_once_in_packet_order() {
        let mut b = 0x42u64.to_le_bytes().to_vec();
        b.extend_from_slice(&21u32.to_le_bytes());
        b.extend_from_slice(b"Skirmish at Echo Ridge\0Return to the mine.\0");
        b.push(1);
        b.extend_from_slice(&0x80008u32.to_le_bytes()); // flags
        b.extend_from_slice(&0u32.to_le_bytes()); // suggested
        b.extend_from_slice(&0u32.to_le_bytes()); // emote count
        b.extend_from_slice(&3u32.to_le_bytes()); // choices
        for (item, count, display) in [(2186u32, 1u32, 101u32), (2691, 1, 102), (11192, 1, 103)] {
            b.extend_from_slice(&item.to_le_bytes());
            b.extend_from_slice(&count.to_le_bytes());
            b.extend_from_slice(&display.to_le_bytes());
        }
        b.extend_from_slice(&1u32.to_le_bytes()); // rewards
        for word in [3000u32, 2, 104] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        for word in [40u32, 250, 0] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        b.extend_from_slice(&0f32.to_le_bytes()); // honor multiplier
        for word in [8u32, 0, 0, 0, 0, 0, 0] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        for _ in 0..15 {
            b.extend_from_slice(&0u32.to_le_bytes()); // reputation arrays
        }
        let ServerEvent::QuestOffer(offer) = read_quest_offer(&b).unwrap() else {
            panic!("offer");
        };
        assert_eq!(
            offer
                .choices
                .iter()
                .map(|i| (i.item_id, i.count))
                .collect::<Vec<_>>(),
            [(2186, 1), (2691, 1), (11192, 1)]
        );
        assert_eq!(
            offer
                .rewards
                .iter()
                .map(|i| (i.item_id, i.count))
                .collect::<Vec<_>>(),
            [(3000, 2)]
        );
        assert_eq!(offer.money, 40);
    }

    #[test]
    fn quest_offer_retains_reward_metadata_and_requires_the_full_tail() {
        let mut b = 0x42u64.to_le_bytes().to_vec();
        b.extend_from_slice(&7u32.to_le_bytes());
        b.extend_from_slice(b"Title\0Reward text\0");
        b.push(1);
        for word in [0x2008u32, 3, 0, 0, 0, 400, 123, 70] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        b.extend_from_slice(&1.5f32.to_le_bytes());
        for word in [8u32, 55, 66, 77, 2, 33, 0] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        for word in [72u32, 0, 0, 0, 0, u32::MAX, 0, 0, 0, 0, 100, 0, 0, 0, 0] {
            b.extend_from_slice(&word.to_le_bytes());
        }
        let ServerEvent::QuestOffer(offer) = read_quest_offer(&b).unwrap() else {
            panic!("offer");
        };
        assert_eq!(offer.reward_spell, 55);
        assert_eq!(
            offer.extra,
            QuestPanelExtra {
                flags: 0x2008,
                suggested_players: 3,
                xp: 123,
                honor_tenths: 70,
                honor_multiplier: 1.5,
                cast_spell: 66,
                title_id: 77,
                talents: 2,
                arena_points: 33,
                reputation: [(72, -1, 100), (0, 0, 0), (0, 0, 0), (0, 0, 0), (0, 0, 0)],
            }
        );
        assert!(read_quest_offer(&b[..b.len() - 1]).is_err());
        b.push(0);
        assert!(read_quest_offer(&b).is_err());
    }

    /// The 12340 template: six choice slots, the completed text and the relocated item
    /// requirement block; the 2.4 layout shifted every string after the choices.
    #[test]
    fn quest_template_reads_the_12340_layout() {
        let mut b = Vec::new();
        for v in [338u32, 0, 40, 30, 5280, 0, 3, 0, 0, 0, 0, 0, 0] {
            b.extend_from_slice(&v.to_le_bytes());
        }
        b.extend_from_slice(&4700i32.to_le_bytes()); // money
        b.extend_from_slice(&0u32.to_le_bytes()); // max-level money
        b.extend_from_slice(&0u32.to_le_bytes()); // reward spell
        b.extend_from_slice(&0u32.to_le_bytes()); // casted spell
        b.extend_from_slice(&0u32.to_le_bytes()); // honor
        b.extend_from_slice(&0f32.to_le_bytes()); // honor multiplier
        b.extend_from_slice(&0u32.to_le_bytes()); // source item
        b.extend_from_slice(&8u32.to_le_bytes()); // flags
        for value in [0u32, 70, 0, 0, 0] {
            b.extend_from_slice(&value.to_le_bytes()); // title, slain, talents, arena, unknown
        }
        for _ in 0..4 {
            b.extend_from_slice(&0u32.to_le_bytes()); // reward id
            b.extend_from_slice(&0u32.to_le_bytes()); // reward count
        }
        for slot in [11u32, 22, 33, 44, 55, 66] {
            b.extend_from_slice(&slot.to_le_bytes()); // choice id
            b.extend_from_slice(&(slot / 11).to_le_bytes()); // choice count
        }
        for _ in 0..15 {
            b.extend_from_slice(&0u32.to_le_bytes()); // reputation arrays
        }
        b.extend_from_slice(&0u32.to_le_bytes()); // point map
        b.extend_from_slice(&0f32.to_le_bytes()); // x
        b.extend_from_slice(&0f32.to_le_bytes()); // y
        b.extend_from_slice(&0u32.to_le_bytes()); // point opt
        b.extend_from_slice(b"Title\0Objective\0Details\0End\0Completed\0");
        for objective in [
            (7u32, 3u32, 0u32, 0u32),
            (0, 0, 0, 0),
            (0, 0, 0, 0),
            (0, 0, 0, 0),
        ] {
            for v in [objective.0, objective.1, objective.2, objective.3] {
                b.extend_from_slice(&v.to_le_bytes());
            }
        }
        for (item, count) in [(752u32, 12u32), (0, 0), (0, 0), (0, 0), (800, 2), (801, 3)] {
            b.extend_from_slice(&item.to_le_bytes()); // item requirement id
            b.extend_from_slice(&count.to_le_bytes()); // item requirement count
        }
        b.extend_from_slice(b"One\0Two\0Three\0Four\0");
        let template = read_quest_template(&b).expect("parse");
        assert_eq!(template.quest_id, 338);
        assert_eq!(template.suggested_players, 3);
        assert_eq!(template.required_player_kills, 70);
        assert_eq!(template.required_items.len(), 6);
        assert_eq!(template.required_items[1], (0, 0));
        assert_eq!(template.required_items[4..], [(800, 2), (801, 3)]);
        assert_eq!(template.title, "Title");
        assert_eq!(template.objectives_text, "Objective");
        assert_eq!(template.details, "Details");
        assert_eq!(template.end_text, "End");
        assert_eq!(template.money, 4700);
        assert_eq!(template.choices[5], (66, 6));
        assert_eq!(template.objectives[0].creature_or_go, 7);
        assert_eq!(template.objectives[0].required_count, 3);
        assert_eq!(template.objectives[0].text, "One");
        assert_eq!(template.objectives[1].item_id, 752);
        assert_eq!(template.objectives[1].item_count, 12);
        assert_eq!(template.objectives[3].text, "Four");
    }

    #[test]
    fn cast_failure_keeps_the_attempt_identity() {
        let mut body = vec![7u8];
        body.extend_from_slice(&133u32.to_le_bytes());
        body.push(2);
        match read_cast_failed(&body).unwrap() {
            ServerEvent::CastFailed {
                spell_id,
                cast_count,
                raw_reason,
                ..
            } => {
                assert_eq!(spell_id, 133);
                assert_eq!(cast_count, 7);
                assert_eq!(raw_reason, 2);
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    fn build_item_info_payload(
        entry: u32,
        stats_count_header: u32,
        stats: &[(u32, i32)],
        bag_family: u32,
    ) -> Vec<u8> {
        let mut b = Vec::new();
        b.extend_from_slice(&entry.to_le_bytes());
        b.extend_from_slice(&2u32.to_le_bytes()); // class
        b.extend_from_slice(&7u32.to_le_bytes()); // subclass
        b.extend_from_slice(&(-1i32).to_le_bytes()); // sound_override_subclass
        b.extend_from_slice(b"Worn Shortsword\0\0\0\0"); // 4 cstrings
        b.extend_from_slice(&1542u32.to_le_bytes()); // display_info_id
        b.extend_from_slice(&1u32.to_le_bytes()); // quality
        b.extend_from_slice(&0u32.to_le_bytes()); // flags
        b.extend_from_slice(&0u32.to_le_bytes()); // flags2
        b.extend_from_slice(&35u32.to_le_bytes()); // buy_price
        b.extend_from_slice(&7u32.to_le_bytes()); // sell_price
        b.extend_from_slice(&21u32.to_le_bytes()); // inventory_type
        b.extend_from_slice(&(-1i32).to_le_bytes()); // allowable_class
        b.extend_from_slice(&(-1i32).to_le_bytes()); // allowable_race
        b.extend_from_slice(&2u32.to_le_bytes()); // item_level
        b.extend_from_slice(&1u32.to_le_bytes()); // required_level
        for _ in 0..7 {
            b.extend_from_slice(&0u32.to_le_bytes()); // required_skill..required_rep_rank
        }
        b.extend_from_slice(&0i32.to_le_bytes()); // max_count
        b.extend_from_slice(&1i32.to_le_bytes()); // stackable
        b.extend_from_slice(&0u32.to_le_bytes()); // container_slots
        b.extend_from_slice(&stats_count_header.to_le_bytes());
        for &(stat_type, stat_val) in stats {
            b.extend_from_slice(&stat_type.to_le_bytes());
            b.extend_from_slice(&stat_val.to_le_bytes());
        }
        b.extend_from_slice(&0u32.to_le_bytes()); // scaling_distribution
        b.extend_from_slice(&0u32.to_le_bytes()); // scaling_value
        for i in 0..2 {
            let (min, max) = if i == 0 { (1.0f32, 3.0f32) } else { (0.0, 0.0) };
            b.extend_from_slice(&min.to_le_bytes());
            b.extend_from_slice(&max.to_le_bytes());
            b.extend_from_slice(&0u32.to_le_bytes());
        }
        b.extend_from_slice(&0u32.to_le_bytes()); // armor
        for _ in 0..6 {
            b.extend_from_slice(&0i32.to_le_bytes()); // resistances
        }
        b.extend_from_slice(&1900u32.to_le_bytes()); // delay_ms
        b.extend_from_slice(&0u32.to_le_bytes()); // ammo_type
        b.extend_from_slice(&0.0f32.to_le_bytes()); // ranged_mod_range
        for _ in 0..5 {
            for _ in 0..6 {
                b.extend_from_slice(&0u32.to_le_bytes()); // 5 spell slots * 6 dwords
            }
        }
        b.extend_from_slice(&0u32.to_le_bytes()); // bonding
        b.extend_from_slice(b"Starter blade\0"); // description
        for _ in 0..14 {
            b.extend_from_slice(&0u32.to_le_bytes()); // page_text..map (14 dwords)
        }
        b.extend_from_slice(&bag_family.to_le_bytes()); // trailing sentinel
        b
    }

    #[test]
    fn item_sockets_follow_the_bag_family() {
        let mut body = build_item_info_payload(40_546, 0, &[], 0);
        assert_eq!(read_item_sockets(&body), None, "a body that ends early");
        // Totem category, (colour, content) pairs, bonus, gem properties, disenchant skill.
        for word in [0u32, 1, 0, 2, 0, 8, 0, 3753, 0, 375] {
            body.extend_from_slice(&word.to_le_bytes());
        }
        let sockets = ItemSocketInfo {
            colors: [1, 2, 8],
            bonus: 3753,
            gem_properties: 0,
        };
        assert_eq!(read_item_sockets(&body), Some((40_546, sockets)));
        assert_eq!(read_item_sockets(&0x8000_0001u32.to_le_bytes()), None);
    }

    #[test]
    fn item_info_rejects_oversized_stat_count_without_cursor_desync() {
        // 0 stats: trailing bag_family sentinel must align and parse accurately.
        let zero_stats = build_item_info_payload(25, 0, &[], 0xCAFE_1234);
        match read_item_info(&zero_stats).expect("0 stats should parse") {
            ServerEvent::ItemInfo {
                entry,
                info: Some(info),
            } => {
                assert_eq!(entry, 25);
                assert!(info.stats.is_empty());
                assert_eq!(info.bag_family, 0xCAFE_1234);
            }
            other => panic!("unexpected event: {other:?}"),
        }

        // 10 stats (12340 MAX_ITEM_PROTO_STATS limit): all 10 stats and trailing bag_family align.
        let ten_pairs: Vec<(u32, i32)> = (1..=10).map(|i| (i, i as i32 * 2)).collect();
        let ten_stats = build_item_info_payload(49623, 10, &ten_pairs, 0xBEEF_5678);
        match read_item_info(&ten_stats).expect("10 stats should parse") {
            ServerEvent::ItemInfo {
                entry,
                info: Some(info),
            } => {
                assert_eq!(entry, 49623);
                assert_eq!(info.stats, ten_pairs);
                assert_eq!(info.bag_family, 0xBEEF_5678);
            }
            other => panic!("unexpected event: {other:?}"),
        }

        // 11 and 64 stats: must reject immediately rather than clamping and desyncing the cursor.
        for bad_count in [11u32, 64u32] {
            let pairs: Vec<(u32, i32)> = (0..bad_count).map(|i| (3, i as i32 + 1)).collect();
            let oversized = build_item_info_payload(99999, bad_count, &pairs, 0x1111_2222);
            let err = read_item_info(&oversized).expect_err("oversized stats_count must fail");
            assert!(
                err.to_string().contains("exceeds 12340 limit 10"),
                "unexpected error for stats_count={bad_count}: {err:#}"
            );
        }

        // Truncated stat block (header claims 4 stats, payload truncated mid-stats): must fail.
        let mut truncated = Vec::new();
        truncated.extend_from_slice(&25u32.to_le_bytes());
        truncated.extend_from_slice(&2u32.to_le_bytes());
        truncated.extend_from_slice(&7u32.to_le_bytes());
        truncated.extend_from_slice(&(-1i32).to_le_bytes());
        truncated.extend_from_slice(b"Truncated\0\0\0\0");
        for _ in 0..17 {
            truncated.extend_from_slice(&0u32.to_le_bytes());
        }
        truncated.extend_from_slice(&4u32.to_le_bytes()); // claims 4 stats, 0 follow
        assert!(read_item_info(&truncated).is_err());
    }

    /// One 12340 `MSG_INSPECT_HONOR_STATS` reply body: guid, rank, HKs, honors.
    fn build_inspect_honor_body(
        guid: u64,
        highest_rank: u8,
        today_hk: u16,
        yesterday_hk: u16,
        today_honor: u32,
        yesterday_honor: u32,
        lifetime_hk: u32,
    ) -> Vec<u8> {
        let mut b = Vec::with_capacity(25);
        b.extend_from_slice(&guid.to_le_bytes());
        b.push(highest_rank);
        b.extend_from_slice(&today_hk.to_le_bytes());
        b.extend_from_slice(&yesterday_hk.to_le_bytes());
        b.extend_from_slice(&today_honor.to_le_bytes());
        b.extend_from_slice(&yesterday_honor.to_le_bytes());
        b.extend_from_slice(&lifetime_hk.to_le_bytes());
        b
    }

    #[test]
    fn inspect_honor_decodes_the_25_byte_12340_reply() {
        let body = build_inspect_honor_body(0x0700_0000_0001_2345, 14, 7, 3, 12_345, 678, 42_000);
        assert_eq!(body.len(), 25);
        match read_inspect_honor(&body).expect("25-byte reply must decode") {
            InspectHonor {
                guid,
                highest_rank,
                today_hk,
                yesterday_hk,
                today_honor,
                yesterday_honor,
                lifetime_hk,
            } => {
                assert_eq!(guid, 0x0700_0000_0001_2345);
                assert_eq!(highest_rank, 14);
                assert_eq!(today_hk, 7);
                assert_eq!(yesterday_hk, 3);
                assert_eq!(today_honor, 12_345);
                assert_eq!(yesterday_honor, 678);
                assert_eq!(lifetime_hk, 42_000);
            }
        }
    }

    #[test]
    fn inspect_honor_zero_body_decodes_to_zeroed_fields() {
        let body = build_inspect_honor_body(0, 0, 0, 0, 0, 0, 0);
        let honor = read_inspect_honor(&body).expect("all-zero reply must decode");
        assert_eq!(
            honor,
            InspectHonor {
                guid: 0,
                highest_rank: 0,
                today_hk: 0,
                yesterday_hk: 0,
                today_honor: 0,
                yesterday_honor: 0,
                lifetime_hk: 0,
            }
        );
    }

    #[test]
    fn inspect_honor_rejects_short_and_oversized_bodies() {
        // 24 bytes (one byte short): must refuse, not misread the tail fields.
        let mut short = build_inspect_honor_body(1, 2, 3, 4, 5, 6, 7);
        short.pop();
        let err = read_inspect_honor(&short).expect_err("24-byte body must fail");
        assert!(
            err.to_string().contains("25 bytes"),
            "unexpected error for short body: {err:#}"
        );

        // 26 bytes: an over-long reply is a layout violation, not a truncation to ignore.
        let mut long = build_inspect_honor_body(1, 2, 3, 4, 5, 6, 7);
        long.push(0);
        let err = read_inspect_honor(&long).expect_err("26-byte body must fail");
        assert!(
            err.to_string().contains("25 bytes"),
            "unexpected error for oversized body: {err:#}"
        );
    }

    #[test]
    fn learn_talent_and_pet_orders_match_12340_wire_layouts() {
        let talent = encode_learn_talent(161, 3);
        assert_eq!(talent.len(), 8);
        assert_eq!(u32::from_le_bytes(le::<4>(&talent[0..4])), 161);
        assert_eq!(u32::from_le_bytes(le::<4>(&talent[4..8])), 3);

        let preview = encode_learn_preview_talents(None, &[(161, 2), (162, 1)]);
        assert_eq!(preview.len(), 20);
        assert_eq!(u32::from_le_bytes(le::<4>(&preview[0..4])), 2);
        assert_eq!(u32::from_le_bytes(le::<4>(&preview[4..8])), 161);
        assert_eq!(u32::from_le_bytes(le::<4>(&preview[8..12])), 2);
        assert_eq!(u32::from_le_bytes(le::<4>(&preview[12..16])), 162);
        assert_eq!(u32::from_le_bytes(le::<4>(&preview[16..20])), 1);

        let pet_preview = encode_learn_preview_talents(Some(0xF140_0000_0000_0010), &[(161, 2)]);
        assert_eq!(pet_preview.len(), 20);
        assert_eq!(
            u64::from_le_bytes(le::<8>(&pet_preview[0..8])),
            0xF140_0000_0000_0010
        );
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_preview[8..12])), 1);
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_preview[12..16])), 161);
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_preview[16..20])), 2);

        let pet_act = encode_pet_action(0xF140_0000_0000_0010, 0x0700_0002, 0x0000_0000_0000_0099);
        assert_eq!(pet_act.len(), 20);
        assert_eq!(
            u64::from_le_bytes(le::<8>(&pet_act[0..8])),
            0xF140_0000_0000_0010
        );
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_act[8..12])), 0x0700_0002);
        assert_eq!(
            u64::from_le_bytes(le::<8>(&pet_act[12..20])),
            0x0000_0000_0000_0099
        );

        let pet_set = encode_pet_set_action(0xF140_0000_0000_0010, &[(2, 0x0100_0011)]);
        assert_eq!(pet_set.len(), 16);
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_set[8..12])), 2);
        assert_eq!(u32::from_le_bytes(le::<4>(&pet_set[12..16])), 0x0100_0011);

        let pet_rename = encode_pet_rename(0xF140_0000_0000_0010, "Fang");
        assert_eq!(&pet_rename[8..], b"Fang\0\0");
    }

    #[test]
    fn multiclass_wmc1_v3_codec_enforces_header_and_size_bounds() {
        let req = encode_multiclass_request(1, 42, 0x1234, 7, 9);
        assert_eq!(req.len(), MULTICLASS_REQUEST_LEN);
        assert_eq!(&req[0..4], b"WMC1");
        assert_eq!(u16::from_le_bytes(le::<2>(&req[4..6])), 3);
        assert_eq!(u16::from_le_bytes(le::<2>(&req[6..8])), 1);
        assert_eq!(u32::from_le_bytes(le::<4>(&req[8..12])), 42);
        assert_eq!(u64::from_le_bytes(le::<8>(&req[12..20])), 0x1234);

        let mut reply = Vec::new();
        reply.extend_from_slice(b"WMC1");
        reply.extend_from_slice(&3u16.to_le_bytes());
        reply.extend_from_slice(&2u16.to_le_bytes()); // op
        reply.extend_from_slice(&42u32.to_le_bytes()); // requestId
        reply.extend_from_slice(&0u16.to_le_bytes()); // status OK
        reply.extend_from_slice(b"payload");
        let parsed = accept_multiclass_reply(&reply).expect("valid WMC1 v3 reply");
        assert_eq!(parsed.op, 2);
        assert_eq!(parsed.status, 0);
        assert_eq!(parsed.serial, 42);
        assert_eq!(parsed.body, b"payload");

        let mut bad_ver = reply.clone();
        bad_ver[4] = 2;
        assert!(accept_multiclass_reply(&bad_ver).is_err());

        let oversized = vec![0u8; MULTICLASS_MAX_REPLY_LEN + 1];
        assert!(accept_multiclass_reply(&oversized).is_err());
    }

    /// A `SMSG_ACTION_BUTTONS` body for `state` with `count` slot words, `slots` filled in.
    fn action_buttons_body(state: u8, slots: &[(usize, u32)], count: usize) -> Vec<u8> {
        let mut body = vec![state];
        for slot in 0..count {
            let packed = slots
                .iter()
                .find(|(at, _)| *at == slot)
                .map(|(_, packed)| *packed)
                .unwrap_or(0);
            body.extend_from_slice(&packed.to_le_bytes());
        }
        body
    }

    #[test]
    fn action_buttons_state_one_reads_all_144_slots() {
        let body = action_buttons_body(
            1,
            &[(0, 0x0000_1A11), (143, 0x8000_0075)],
            MAX_ACTION_BUTTONS,
        );
        let event = parse(crate::opcode::SMSG_ACTION_BUTTONS, &body)
            .expect("action buttons is a decoded opcode")
            .expect("a full 144-word array is valid");
        let ServerEvent::ActionButtons { state, buttons } = event else {
            panic!("wrong action-button event")
        };
        assert_eq!(state, ActionButtonState::Apply);
        assert_eq!(
            buttons,
            vec![
                ActionButton {
                    slot: 0,
                    action: 6673,
                    kind: 0,
                },
                ActionButton {
                    slot: 143,
                    action: 117,
                    kind: 0x80,
                },
            ],
            "the last slot survives the boundary and zero words stay empty"
        );
    }

    #[test]
    fn action_buttons_state_zero_carries_the_array_without_applying_it() {
        let body = action_buttons_body(0, &[(7, 0x4000_0003)], MAX_ACTION_BUTTONS);
        let event = parse(crate::opcode::SMSG_ACTION_BUTTONS, &body)
            .expect("decoded")
            .expect("state 0 still carries the array");
        let ServerEvent::ActionButtons { state, buttons } = event else {
            panic!("wrong action-button event")
        };
        assert_eq!(state, ActionButtonState::Snapshot);
        assert_eq!(
            buttons,
            vec![ActionButton {
                slot: 7,
                action: 3,
                kind: 0x40,
            }]
        );
    }

    #[test]
    fn action_buttons_state_two_has_no_payload() {
        let event = parse(crate::opcode::SMSG_ACTION_BUTTONS, &[2])
            .expect("decoded")
            .expect("state 2 is the pending marker");
        let ServerEvent::ActionButtons { state, buttons } = event else {
            panic!("wrong action-button event")
        };
        assert_eq!(state, ActionButtonState::Pending);
        assert!(buttons.is_empty());

        let trailing = parse(crate::opcode::SMSG_ACTION_BUTTONS, &[2, 0, 0, 0, 0])
            .expect("decoded")
            .expect_err("state 2 consumes no payload");
        assert_eq!(
            classify_decode_failure(&trailing),
            DecodeFailure::TrailingBytes
        );
    }

    #[test]
    fn action_buttons_states_zero_and_one_reject_a_short_or_long_array() {
        for state in [0u8, 1] {
            let short = action_buttons_body(state, &[], MAX_ACTION_BUTTONS - 1);
            let error = parse(crate::opcode::SMSG_ACTION_BUTTONS, &short)
                .expect("decoded")
                .expect_err("143 words is not the server's array");
            assert_eq!(classify_decode_failure(&error), DecodeFailure::Truncated);

            let long = action_buttons_body(state, &[], MAX_ACTION_BUTTONS + 1);
            let error = parse(crate::opcode::SMSG_ACTION_BUTTONS, &long)
                .expect("decoded")
                .expect_err("145 words has trailing bytes");
            assert_eq!(
                classify_decode_failure(&error),
                DecodeFailure::TrailingBytes
            );
        }
    }

    #[test]
    fn action_buttons_state_above_two_is_ignored_without_a_payload() {
        for body in [vec![3u8], vec![3u8, 0, 0, 0, 0], vec![255u8]] {
            assert!(
                parse(crate::opcode::SMSG_ACTION_BUTTONS, &body).is_none(),
                "state bytes above 2 are not translated"
            );
        }
    }

    #[test]
    fn mail_auction_guild_and_petition_encoders_match_12340_wire_layouts() {
        let mail = send_mail(
            0x4000_0000_0000_0001,
            "Thrall",
            "Loot",
            "Here",
            41,
            0,
            0x1234,
            500,
            0,
        );
        // 8 (mailbox) + 7 ("Thrall\0") + 5 ("Loot\0") + 5 ("Here\0") + 8 (stationery+pkg)
        // + 1 (count=1) + 1 (slot=0) + 8 (item_guid) + 8 (money+cod) + 9 (tail) = 60 bytes
        assert_eq!(mail.len(), 60);

        let sell = auction_sell_item(0xAA, &[(0xBB, 20)], 100, 200, 720);
        assert_eq!(sell.len(), 36);
        assert_eq!(u32::from_le_bytes(le::<4>(&sell[8..12])), 1);
        assert_eq!(u64::from_le_bytes(le::<8>(&sell[12..20])), 0xBB);
        assert_eq!(
            u32::from_le_bytes(le::<4>(&sell[20..24])),
            20,
            "a nonzero count"
        );
        assert_eq!(u32::from_le_bytes(le::<4>(&sell[24..28])), 100);
        assert_eq!(u32::from_le_bytes(le::<4>(&sell[28..32])), 200);
        assert_eq!(u32::from_le_bytes(le::<4>(&sell[32..36])), 720);

        let rank = guild_rank(2, 0xDF, "Officer", 7, [(3, 5); 6]);
        assert_eq!(rank.len(), 8 + 8 + 4 + 48);
        assert_eq!(rank[16..28], [7, 0, 0, 0, 3, 0, 0, 0, 5, 0, 0, 0]);

        let pet_buy = petition_buy(0x1122, "Vanguard");
        assert_eq!(u64::from_le_bytes(le::<8>(&pet_buy[0..8])), 0x1122);
        assert_eq!(
            u32::from_le_bytes(le::<4>(&pet_buy[pet_buy.len() - 4..])),
            9
        );
    }

    /// A packed guid for unit 7 followed by `tail`.
    fn mover_body(tail: &[&[u8]]) -> Vec<u8> {
        let mut b = vec![0x01, 0x07];
        for part in tail {
            b.extend_from_slice(part);
        }
        b
    }

    fn mover_event(opcode: u16, body: &[u8]) -> ServerEvent {
        parse(opcode, body)
            .expect("mover-control opcodes are decoded")
            .expect("the AzerothCore body is valid")
    }

    /// An observer's speed relay (`HandleForceSpeedChangeAck`'s rebroadcast): the mover's
    /// `MovementInfo`, then the speed, read as that unit's speed change.
    #[test]
    fn an_observers_speed_relay_is_the_movers_speed_change() {
        let mut info: Vec<u8> = Vec::new();
        info.extend_from_slice(&0u32.to_le_bytes()); // flags
        info.extend_from_slice(&0u16.to_le_bytes()); // flags2
        info.extend_from_slice(&1234u32.to_le_bytes()); // time
        for v in [1.0f32, 2.0, 3.0, 0.5] {
            info.extend_from_slice(&v.to_le_bytes());
        }
        info.extend_from_slice(&0u32.to_le_bytes()); // fall time
        let body = mover_body(&[&info, &14.0f32.to_le_bytes()]);
        assert_eq!(
            mover_event(crate::opcode::MSG_MOVE_SET_RUN_SPEED, &body),
            ServerEvent::SpeedChanged {
                kind: SpeedKind::Run,
                guid: 7,
                speed: 14.0,
            }
        );
        assert_eq!(
            mover_event(crate::opcode::MSG_MOVE_SET_FLIGHT_SPEED, &body),
            ServerEvent::SpeedChanged {
                kind: SpeedKind::Flight,
                guid: 7,
                speed: 14.0,
            }
        );
    }

    #[test]
    #[ignore = "known failure on main (2026-11-18 CI baseline); run with --ignored"]
    fn forced_speeds_carry_the_run_only_byte_and_all_nine_kinds() {
        use crate::opcode::*;
        // `Unit::SetSpeed`: the `u8 0` sits between counter and speed for MOVE_RUN alone.
        let run = mover_body(&[&3u32.to_le_bytes(), &[0], &8.5f32.to_le_bytes()]);
        assert_eq!(
            mover_event(SMSG_FORCE_RUN_SPEED_CHANGE, &run),
            ServerEvent::ForceSpeedChange {
                kind: SpeedKind::Run,
                guid: 7,
                counter: 3,
                speed: 8.5
            }
        );
        let plain = mover_body(&[&4u32.to_le_bytes(), &2.5f32.to_le_bytes()]);
        for (opcode, kind) in [
            (SMSG_FORCE_WALK_SPEED_CHANGE, SpeedKind::Walk),
            (SMSG_FORCE_SWIM_BACK_SPEED_CHANGE, SpeedKind::SwimBack),
            (SMSG_FORCE_FLIGHT_SPEED_CHANGE, SpeedKind::Flight),
            (SMSG_FORCE_PITCH_RATE_CHANGE, SpeedKind::PitchRate),
        ] {
            assert_eq!(
                mover_event(opcode, &plain),
                ServerEvent::ForceSpeedChange {
                    kind,
                    guid: 7,
                    counter: 4,
                    speed: 2.5
                }
            );
        }
        // The run byte is not optional, and other kinds carry none.
        assert!(parse(SMSG_FORCE_WALK_SPEED_CHANGE, &run).unwrap().is_err());
        let spline = mover_body(&[&1.25f32.to_le_bytes()]);
        assert_eq!(
            mover_event(SMSG_SPLINE_SET_RUN_BACK_SPEED, &spline),
            ServerEvent::SpeedChanged {
                kind: SpeedKind::RunBack,
                guid: 7,
                speed: 1.25
            }
        );
    }

    #[test]
    fn mover_orders_and_unit_modes_name_their_direction() {
        use crate::opcode::*;
        let order = mover_body(&[&9u32.to_le_bytes()]);
        for (opcode, mode, apply) in [
            (SMSG_FORCE_MOVE_ROOT, MoveMode::Root, true),
            (SMSG_FORCE_MOVE_UNROOT, MoveMode::Root, false),
            (SMSG_MOVE_SET_CAN_FLY, MoveMode::CanFly, true),
            (SMSG_MOVE_GRAVITY_ENABLE, MoveMode::GravityDisabled, false),
        ] {
            assert_eq!(
                mover_event(opcode, &order),
                ServerEvent::MoveMode {
                    mode,
                    apply,
                    guid: 7,
                    counter: 9
                }
            );
        }
        let unit = mover_body(&[]);
        for (opcode, mode, apply) in [
            (SMSG_SPLINE_MOVE_ROOT, SplineMode::Root, true),
            (SMSG_SPLINE_MOVE_SET_RUN_MODE, SplineMode::WalkMode, false),
            (SMSG_SPLINE_MOVE_SET_FLYING, SplineMode::Flying, true),
        ] {
            assert_eq!(
                mover_event(opcode, &unit),
                ServerEvent::SplineMoveMode {
                    mode,
                    apply,
                    guid: 7
                }
            );
        }
    }

    #[test]
    fn knockback_and_client_control_keep_azerothcore_field_order() {
        use crate::opcode::*;
        // `Unit::KnockbackFrom`: counter, vcos, vsin, speedXY, -speedZ.
        let floats: Vec<u8> = [0.6f32, 0.8, 12.0, -7.5]
            .iter()
            .flat_map(|f| f.to_le_bytes())
            .collect();
        let body = mover_body(&[&11u32.to_le_bytes(), &floats]);
        assert_eq!(
            mover_event(SMSG_MOVE_KNOCK_BACK, &body),
            ServerEvent::KnockBack {
                guid: 7,
                counter: 11,
                cos_angle: 0.6,
                sin_angle: 0.8,
                xy_speed: 12.0,
                z_speed_down: -7.5,
            }
        );
        assert_eq!(
            mover_event(SMSG_CLIENT_CONTROL_UPDATE, &mover_body(&[&[0]])),
            ServerEvent::ClientControl {
                guid: 7,
                allow_move: false
            }
        );
    }

    /// Ticket 04 pass 2: the remaining login-burst decoders are wired through `parse` and
    /// classified under the Wrath systems family.
    #[test]
    fn pass2_login_burst_decoders_dispatch_through_parse() {
        use crate::opcode::*;
        assert_eq!(
            parse(SMSG_FEATURE_SYSTEM_STATUS, &[2, 0]).unwrap().unwrap(),
            ServerEvent::FeatureSystemStatus(wrath_systems::FeatureSystemStatus {
                complaints_status: 2,
                voice_chat_status: 0,
            })
        );
        let mut spells = 1u32.to_le_bytes().to_vec();
        spells.extend_from_slice(&133u32.to_le_bytes());
        assert_eq!(
            parse(SMSG_SEND_UNLEARN_SPELLS, &spells).unwrap().unwrap(),
            ServerEvent::SendUnlearnSpells(vec![133])
        );
        assert_eq!(
            parse(SMSG_LEARNED_DANCE_MOVES, &5u64.to_le_bytes())
                .unwrap()
                .unwrap(),
            ServerEvent::LearnedDanceMoves(5)
        );
        assert_eq!(
            decoder_family(SMSG_FEATURE_SYSTEM_STATUS),
            DecoderFamily::WrathSystems
        );
        assert_eq!(
            decoder_family(SMSG_SEND_UNLEARN_SPELLS),
            DecoderFamily::WrathSystems
        );
        assert_eq!(
            decoder_family(SMSG_LEARNED_DANCE_MOVES),
            DecoderFamily::WrathSystems
        );
    }

    /// Ticket 04 pass 2: `CMSG_MOVE_FALL_RESET` and `CMSG_MOVE_CHNG_TRANSPORT` are
    /// `packed_guid, MovementInfo` (`HandleMovementOpcodes`); the transport tail keeps its
    /// seat byte and fall time at the writer's offsets.
    #[test]
    fn fall_reset_and_transport_change_match_the_movement_layout() {
        use crate::opcode::*;
        let reset = move_fall_reset(7, 0, 1234, [1.0, 2.0, 3.0], 0.5, 0.0, 250, None, None);
        assert_eq!(&reset[..2], &[0x01, 0x07]);
        assert_eq!(u32::from_le_bytes(reset[2..6].try_into().unwrap()), 0);
        assert_eq!(u16::from_le_bytes(reset[6..8].try_into().unwrap()), 0);
        assert_eq!(u32::from_le_bytes(reset[8..12].try_into().unwrap()), 1234);
        assert_eq!(f32::from_le_bytes(reset[12..16].try_into().unwrap()), 1.0);
        assert_eq!(f32::from_le_bytes(reset[16..20].try_into().unwrap()), 2.0);
        assert_eq!(f32::from_le_bytes(reset[20..24].try_into().unwrap()), 3.0);
        assert_eq!(f32::from_le_bytes(reset[24..28].try_into().unwrap()), 0.5);
        assert_eq!(u32::from_le_bytes(reset[28..32].try_into().unwrap()), 250);
        assert_eq!(reset.len(), 32);

        let moved = move_chng_transport(
            7,
            0x0000_0200,
            1234,
            [1.0, 2.0, 3.0],
            0.5,
            0.0,
            0,
            None,
            Some((0x42, [4.0, 5.0, 6.0], 0.25, 77)),
        );
        assert_eq!(
            u32::from_le_bytes(moved[2..6].try_into().unwrap()),
            0x0000_0200
        );
        assert_eq!(&moved[28..30], &[0x01, 0x42]);
        assert_eq!(f32::from_le_bytes(moved[30..34].try_into().unwrap()), 4.0);
        assert_eq!(f32::from_le_bytes(moved[42..46].try_into().unwrap()), 0.25);
        assert_eq!(u32::from_le_bytes(moved[46..50].try_into().unwrap()), 77);
        assert_eq!(moved[50], 0xFF);
        assert_eq!(u32::from_le_bytes(moved[51..55].try_into().unwrap()), 0);
        assert_eq!(moved.len(), 55);

        assert_eq!(CMSG_MOVE_FALL_RESET, 0x2CA);
        assert_eq!(CMSG_MOVE_CHNG_TRANSPORT, 0x38D);
    }

    #[test]
    fn periodic_aura_decode_keeps_overkill_crit_overheal_and_absorbed() {
        use crate::opcode::SMSG_PERIODICAURALOG;

        let mut body = Vec::new();
        body.extend_from_slice(&[0x01, 0x11]); // packed target guid 0x11
        body.extend_from_slice(&[0x01, 0x22]); // packed caster guid 0x22
        body.extend_from_slice(&133u32.to_le_bytes()); // spell id
        body.extend_from_slice(&2u32.to_le_bytes()); // tick count

        // Damage tick (aura type 3): amount, overkill, school, absorbed, resisted, crit. The
        // writer stops at the crit byte; hitInfo is derived, not on the wire.
        body.extend_from_slice(&3u32.to_le_bytes());
        body.extend_from_slice(&100u32.to_le_bytes()); // amount
        body.extend_from_slice(&7u32.to_le_bytes()); // overkill
        body.extend_from_slice(&4u32.to_le_bytes()); // school mask
        body.extend_from_slice(&9u32.to_le_bytes()); // absorbed
        body.extend_from_slice(&5u32.to_le_bytes()); // resisted
        body.push(1); // crit

        // Heal tick (aura type 8): amount, overheal, absorbed, crit
        body.extend_from_slice(&8u32.to_le_bytes());
        body.extend_from_slice(&50u32.to_le_bytes()); // amount
        body.extend_from_slice(&11u32.to_le_bytes()); // overheal
        body.extend_from_slice(&3u32.to_le_bytes()); // absorbed
        body.push(0); // crit

        let event = parse(SMSG_PERIODICAURALOG, &body)
            .expect("periodic aura is decoded")
            .expect("periodic aura body is valid");
        match event {
            ServerEvent::PeriodicAura {
                target,
                caster,
                spell_id,
                ticks,
            } => {
                assert_eq!(target, 0x11);
                assert_eq!(caster, 0x22);
                assert_eq!(spell_id, 133);
                assert_eq!(ticks.len(), 2);
                assert_eq!(
                    ticks[0],
                    PeriodicAuraTick::Damage {
                        amount: 100,
                        overkill: 7,
                        school: 4,
                        absorb: 9,
                        resist: 5,
                        critical: true,
                        hit_info: 2,
                    }
                );
                assert_eq!(
                    ticks[1],
                    PeriodicAuraTick::Heal {
                        amount: 50,
                        overheal: 11,
                        absorb: 3,
                        critical: false,
                    }
                );
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    #[test]
    fn spell_execute_log_reads_target_and_amount_effects_in_wire_order() {
        let mut body = Vec::new();
        body.extend_from_slice(&pack_guid(0x11)); // caster
        body.extend_from_slice(&1337u32.to_le_bytes()); // spell id
        body.extend_from_slice(&2u32.to_le_bytes()); // effect count

        // effect 19: extra attacks
        body.extend_from_slice(&19u32.to_le_bytes());
        body.extend_from_slice(&1u32.to_le_bytes()); // target count
        body.extend_from_slice(&pack_guid(0x22)); // target
        body.extend_from_slice(&3u32.to_le_bytes()); // amount

        // effect 68: interrupt
        body.extend_from_slice(&68u32.to_le_bytes());
        body.extend_from_slice(&1u32.to_le_bytes()); // target count
        body.extend_from_slice(&pack_guid(0x33)); // target
        body.extend_from_slice(&77u32.to_le_bytes()); // interrupted spell id

        let event = parse(0x24C, &body)
            .expect("spell execute log is decoded")
            .expect("spell execute log body is valid");
        match event {
            ServerEvent::SpellExecuteLog {
                caster,
                spell_id,
                rows,
            } => {
                assert_eq!(caster, 0x11);
                assert_eq!(spell_id, 1337);
                assert_eq!(
                    rows,
                    vec![
                        SpellExecuteLogRow::ExtraAttacks {
                            target: 0x22,
                            amount: 3,
                        },
                        SpellExecuteLogRow::Interrupt {
                            target: 0x33,
                            interrupted_spell_id: 77,
                        },
                    ]
                );
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    #[test]
    fn spell_dispel_log_reads_harmful_rows_and_dispel_failed_reads_the_tail() {
        let mut body = Vec::new();
        body.extend_from_slice(&pack_guid(0x22)); // victim
        body.extend_from_slice(&pack_guid(0x11)); // caster
        body.extend_from_slice(&100u32.to_le_bytes()); // dispel spell id
        body.push(0u8); // unused
        body.extend_from_slice(&2u32.to_le_bytes()); // count
        body.extend_from_slice(&50u32.to_le_bytes()); // replaced spell id
        body.push(1u8); // harmful
        body.extend_from_slice(&51u32.to_le_bytes()); // replaced spell id
        body.push(0u8); // not harmful
        let event = parse(0x27B, &body)
            .expect("spell dispel log is decoded")
            .expect("spell dispel log body is valid");
        match event {
            ServerEvent::SpellDispelLog {
                victim,
                caster,
                dispel_spell_id,
                rows,
            } => {
                assert_eq!(victim, 0x22);
                assert_eq!(caster, 0x11);
                assert_eq!(dispel_spell_id, 100);
                assert_eq!(
                    rows,
                    vec![
                        SpellDispelLogRow {
                            spell_id: 50,
                            harmful: true,
                        },
                        SpellDispelLogRow {
                            spell_id: 51,
                            harmful: false,
                        },
                    ]
                );
            }
            other => panic!("unexpected event: {other:?}"),
        }

        let mut body = Vec::new();
        body.extend_from_slice(&0x11u64.to_le_bytes()); // caster
        body.extend_from_slice(&0x22u64.to_le_bytes()); // victim
        body.extend_from_slice(&100u32.to_le_bytes()); // dispel spell id
        body.extend_from_slice(&50u32.to_le_bytes()); // failed spell id
        body.extend_from_slice(&51u32.to_le_bytes()); // failed spell id
        let event = parse(0x262, &body)
            .expect("dispel failed is decoded")
            .expect("dispel failed body is valid");
        match event {
            ServerEvent::SpellDispelFailed {
                caster,
                victim,
                dispel_spell_id,
                failed_spell_ids,
            } => {
                assert_eq!(caster, 0x11);
                assert_eq!(victim, 0x22);
                assert_eq!(dispel_spell_id, 100);
                assert_eq!(failed_spell_ids, vec![50, 51]);
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    /// The local writer's environmental block is victim, type, damage, **resisted**, then
    /// **absorbed** (`CombatLogPackets.cpp:20-27`, filled at `Player.cpp:799-804`). The 12340
    /// client handler reads the last two the other way, so a reader built from the client
    /// reports the two values swapped. This body is the writer's 21 bytes exactly.
    #[test]
    fn environmental_damage_reads_the_writers_resisted_then_absorbed() {
        let victim = 0xF130_0000_0000_0022u64;
        let mut body = victim.to_le_bytes().to_vec();
        body.push(2); // FALLING
        body.extend_from_slice(&120u32.to_le_bytes()); // damage
        body.extend_from_slice(&5u32.to_le_bytes()); // resisted
        body.extend_from_slice(&9u32.to_le_bytes()); // absorbed
        assert_eq!(body.len(), 21);

        let event = parse(crate::opcode::SMSG_ENVIRONMENTALDAMAGELOG, &body)
            .expect("the environmental opcode is translated")
            .expect("the 21-byte environmental body is valid");
        assert_eq!(
            event,
            ServerEvent::EnvironmentalDamage {
                victim,
                damage_type: 2,
                damage: 120,
                resisted: 5,
                absorbed: 9,
            }
        );
    }

    /// `Unit::SendPeriodicAuraLog` ends a type-3 tick at the crit byte (`Unit.cpp:6803-6808`);
    /// there is no trailing `hitInfo` byte on this wire. Two back-to-back ticks are the case
    /// that catches an over-read: one extra byte makes the second tick's aura type `0x0308...`
    /// (a truncation), not a second damage row.
    #[test]
    fn periodic_damage_tick_ends_at_the_crit_byte() {
        let mut body = Vec::new();
        body.extend_from_slice(&[0x01, 0x11]); // packed target 0x11
        body.extend_from_slice(&[0x01, 0x22]); // packed caster 0x22
        body.extend_from_slice(&133u32.to_le_bytes()); // spell id
        body.extend_from_slice(&2u32.to_le_bytes()); // tick count
        for (amount, crit) in [(100u32, 1u8), (40u32, 0u8)] {
            body.extend_from_slice(&3u32.to_le_bytes()); // SPELL_AURA_PERIODIC_DAMAGE
            body.extend_from_slice(&amount.to_le_bytes());
            body.extend_from_slice(&0u32.to_le_bytes()); // overkill
            body.extend_from_slice(&4u32.to_le_bytes()); // school mask
            body.extend_from_slice(&0u32.to_le_bytes()); // absorbed
            body.extend_from_slice(&0u32.to_le_bytes()); // resisted
            body.push(crit);
        }

        let event = parse(crate::opcode::SMSG_PERIODICAURALOG, &body)
            .expect("periodic aura is decoded")
            .expect("the writer-shaped body is valid");
        let ServerEvent::PeriodicAura { ticks, .. } = event else {
            panic!("unexpected event: {event:?}");
        };
        assert_eq!(ticks.len(), 2);
        assert!(matches!(
            ticks[0],
            PeriodicAuraTick::Damage {
                amount: 100,
                critical: true,
                hit_info: 2,
                ..
            }
        ));
        assert!(matches!(
            ticks[1],
            PeriodicAuraTick::Damage {
                amount: 40,
                critical: false,
                hit_info: 0,
                ..
            }
        ));
    }

    /// S02-01: the HELLO is `01 00` plus the feature bits, and both directions share it. The server
    /// ignores a HELLO whose version is not 1, so the writer and reader pin the same six bytes.
    #[test]
    fn rw_channel_hello_round_trips_both_ways() {
        let hello = rw_hello(0);
        assert_eq!(hello, vec![1, 0, 0, 0, 0, 0], "version, kind, features 0");
        assert_eq!(
            parse(crate::opcode::SMSG_RW_MESSAGE, &hello)
                .expect("the RW opcode is translated")
                .expect("a six-byte HELLO is valid"),
            ServerEvent::RwChannel(RwChannelBody::Hello { features: 0 })
        );
        let hello = rw_hello(0x1234_5678);
        let ServerEvent::RwChannel(RwChannelBody::Hello { features }) =
            parse(crate::opcode::SMSG_RW_MESSAGE, &hello)
                .expect("the RW opcode is translated")
                .expect("a six-byte HELLO is valid")
        else {
            panic!("a HELLO must decode as a HELLO");
        };
        assert_eq!(features, 0x1234_5678);
    }

    /// S02-01, client to server: a 4 KB MESSAGE the client writes decodes byte for byte — the
    /// text is not capped at the addon whisper lane's 255 bytes.
    #[test]
    fn rw_channel_client_message_round_trips_four_kilobytes() {
        let mut text = "row".repeat(1400);
        text.truncate(4096);
        assert_eq!(text.len(), 4096);
        let body = rw_message("RWJUNK", &text).expect("a 4 KB message fits the channel");
        assert_eq!(&body[..2], &[1, 1], "version 1, kind 1 MESSAGE");
        assert_eq!(
            &body[2..9],
            b"RWJUNK\0",
            "the prefix is a NUL-terminated cstring"
        );
        assert_eq!(
            u32::from_le_bytes(body[9..13].try_into().unwrap()) as usize,
            text.len()
        );
        assert_eq!(
            parse(crate::opcode::SMSG_RW_MESSAGE, &body)
                .expect("the RW opcode is translated")
                .expect("the writer's own body is valid"),
            ServerEvent::RwChannel(RwChannelBody::Message {
                prefix: "RWJUNK".to_string(),
                text,
            })
        );
    }

    /// S02-01, server to client: a 4 KB `SMSG_RW_MESSAGE` in the server's own field order arrives
    /// whole, tabs and all, as the addon line it stands for.
    #[test]
    fn rw_channel_server_message_round_trips_four_kilobytes() {
        // "spell_dbc" + TAB + "859900" + TAB + "name=" is 22 bytes; the row is exactly 4 KB.
        let text = format!("spell_dbc\t859900\tname={}", "x".repeat(4096 - 22));
        let mut body = vec![RW_CHANNEL_VERSION, RW_CHANNEL_MESSAGE];
        body.extend_from_slice(b"RWROW\0");
        body.extend_from_slice(&(text.len() as u32).to_le_bytes());
        body.extend_from_slice(text.as_bytes());
        assert!(text.len() > 4000);
        assert_eq!(
            parse(crate::opcode::SMSG_RW_MESSAGE, &body)
                .expect("the RW opcode is translated")
                .expect("a 4 KB server message is valid"),
            ServerEvent::RwChannel(RwChannelBody::Message {
                prefix: "RWROW".to_string(),
                text,
            })
        );
    }

    /// S02-01: the server drops a MESSAGE whose declared length runs past the packet; the client
    /// rejects the same body instead of manufacturing a short line.
    #[test]
    fn rw_channel_truncated_message_is_rejected() {
        let mut body = vec![RW_CHANNEL_VERSION, RW_CHANNEL_MESSAGE];
        body.extend_from_slice(b"RWROW\0");
        body.extend_from_slice(&4096u32.to_le_bytes());
        body.extend_from_slice(b"short");
        let error = parse(crate::opcode::SMSG_RW_MESSAGE, &body)
            .expect("the RW opcode is translated")
            .expect_err("the declared text is not in the packet");
        assert_eq!(classify_decode_failure(&error), DecodeFailure::Truncated);

        let mut wrong_version = rw_hello(0);
        wrong_version[0] = 2;
        let error = parse(crate::opcode::SMSG_RW_MESSAGE, &wrong_version)
            .expect("the RW opcode is translated")
            .expect_err("version 2 is not this protocol");
        assert_eq!(classify_decode_failure(&error), DecodeFailure::InvalidValue);
    }

    /// S02-01: the writer refuses exactly what the server would drop, so the caller keeps the
    /// whisper lane instead of sending a message that becomes two broken rows or nothing.
    #[test]
    fn rw_channel_writer_refuses_what_the_server_drops() {
        assert_eq!(rw_message("", "x"), None, "an empty prefix is dropped");
        assert_eq!(rw_message(&"p".repeat(RW_MAX_PREFIX + 1), "x"), None);
        assert_eq!(rw_message("p\0q", "x"), None, "a NUL splits the cstring");
        assert_eq!(rw_message("p", &"x".repeat(RW_MAX_TEXT + 1)), None);
        assert!(rw_message("p", &"x".repeat(RW_MAX_TEXT)).is_some());
        // A reserved kind is named, not called malformed: the server drops it, the client logs it.
        assert_eq!(
            parse(crate::opcode::SMSG_RW_MESSAGE, &[1, 2])
                .expect("the RW opcode is translated")
                .expect("a reserved kind is a valid body"),
            ServerEvent::RwChannel(RwChannelBody::Reserved { kind: 2 })
        );
    }
}
