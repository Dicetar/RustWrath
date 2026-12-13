//! Transcript opcodes, values taken verbatim from the local `Opcodes.h` (build 12340 table).

#![allow(dead_code)]

pub const CMSG_CHAR_ENUM: u32 = 0x037;
pub const CMSG_REALM_SPLIT: u32 = 0x38C;
pub const SMSG_REALM_SPLIT: u16 = 0x38B;
pub const CMSG_CHAR_CREATE: u32 = 0x036;
pub const CMSG_CHAR_DELETE: u32 = 0x038;
pub const SMSG_CHAR_CREATE: u16 = 0x03A;
pub const SMSG_CHAR_DELETE: u16 = 0x03C;
pub const SMSG_CHAR_ENUM: u16 = 0x03B;
pub const CMSG_PLAYER_LOGIN: u32 = 0x03D;
pub const SMSG_CHARACTER_LOGIN_FAILED: u16 = 0x041;
pub const SMSG_LOGIN_SETTIMESPEED: u16 = 0x042;
pub const CMSG_CHAR_RENAME: u32 = 0x2C7;
pub const SMSG_CHAR_RENAME: u16 = 0x2C8;
/// The empty handler: the stock client never sends it (Astra F04; MiscHandler.cpp:485).
pub const CMSG_PLAYER_LOGOUT: u32 = 0x04A;
/// The real logout request -> HandleLogoutRequestOpcode (MiscHandler.cpp:425).
pub const CMSG_LOGOUT_REQUEST: u32 = 0x04B;
pub const SMSG_LOGOUT_RESPONSE: u16 = 0x04C;
pub const SMSG_LOGOUT_COMPLETE: u16 = 0x04D;
pub const CMSG_LOGOUT_CANCEL: u32 = 0x04E;
pub const SMSG_LOGOUT_CANCEL_ACK: u16 = 0x04F;
pub const CMSG_SET_ACTIVE_MOVER: u32 = 0x26A;
pub const CMSG_GAMEOBJ_USE: u32 = 0x0B1;
/// World-session auth success code (SharedDefines.h:3586); not 0 (Astra F01).
pub const AUTH_OK: u8 = 0x0C;
pub const SMSG_UPDATE_OBJECT: u16 = 0x0A9;
/// Object destruction outside the update-block path (`Object.cpp:278-286`):
/// full u64 GUID + u8 on-death flag.
pub const SMSG_DESTROY_OBJECT: u16 = 0x0AA;
/// Far-teleport sequence, step 1 (`Player.cpp:1593`): u32 mapid, optionally u32 transport
/// entry + u32 current map when on a transport. The player is still in the old world.
pub const SMSG_TRANSFER_PENDING: u16 = 0x03F;
/// Far-teleport sequence, step 2 (`Player.cpp:1613`): u32 mapid + f32 x/y/z/o destination.
/// Receiving this begins the new world scope; the old world's replicated state is discarded.
pub const SMSG_NEW_WORLD: u16 = 0x03E;
/// The announced transfer is off (`Player.cpp:11685-11702`, `SendTransferAborted`): u32 mapid +
/// u8 reason, then one u8 argument only for reasons 7/8/9 (expansion, difficulty, unique message).
pub const SMSG_TRANSFER_ABORTED: u16 = 0x040;
/// Near teleport, server to client (`Unit.cpp:16198`): packed GUID + standalone movement
/// payload (no update-flags prefix). Same world scope.
pub const MSG_MOVE_TELEPORT: u16 = 0x0C5;
/// Near teleport, server to the CONTROLLED player (`Player.cpp:1375`,
/// `SendTeleportAckPacket`): packed GUID + u32 order counter + standalone movement payload.
/// The client replies with the same opcode carrying packed GUID + u32 flags + u32 time
/// (`MovementHandler.cpp:277-282` — the ack handler reads exactly those three fields).
pub const MSG_MOVE_TELEPORT_ACK: u16 = 0x0C7;
/// Worldport acknowledgment, client to server (`MovementHandler.cpp:44`): empty payload,
/// processed only while a far teleport is outstanding.
pub const CMSG_WORLD_MOVE_WORLDPORT_ACK: u32 = 0x0DC;

/// `SMSG_COMPRESSED_UPDATE_OBJECT` (`WorldSocket.cpp:97-119`): the payload is
/// `[u32 uncompressed_size][zlib(update-object payload)]` — no inner opcode; the decompressed
/// bytes are the plain update body. (The fixture first misled us into reading an inner opcode;
/// the "0x0016" was a 22-block world snapshot's count field.)
pub const SMSG_COMPRESSED_UPDATE_OBJECT: u16 = 0x1F6;
pub const MSG_MOVE_START_FORWARD: u32 = 0x0B5;
pub const MSG_MOVE_START_BACKWARD: u32 = 0x0B6;
pub const MSG_MOVE_STOP: u32 = 0x0B7;
pub const MSG_MOVE_START_STRAFE_LEFT: u32 = 0x0B8;
pub const MSG_MOVE_START_STRAFE_RIGHT: u32 = 0x0B9;
pub const MSG_MOVE_STOP_STRAFE: u32 = 0x0BA;
pub const MSG_MOVE_JUMP: u32 = 0x0BB;
pub const SMSG_MONSTER_MOVE: u16 = 0x0DD;
pub const SMSG_MONSTER_MOVE_TRANSPORT: u16 = 0x2AE;
pub const SMSG_PLAYER_VEHICLE_DATA: u16 = 0x4A7;
pub const MSG_MOVE_START_TURN_LEFT: u32 = 0x0BC;
pub const MSG_MOVE_START_TURN_RIGHT: u32 = 0x0BD;
pub const MSG_MOVE_STOP_TURN: u32 = 0x0BE;
pub const MSG_MOVE_START_PITCH_UP: u32 = 0x0BF;
pub const MSG_MOVE_START_PITCH_DOWN: u32 = 0x0C0;
pub const MSG_MOVE_STOP_PITCH: u32 = 0x0C1;
pub const MSG_MOVE_FALL_LAND: u32 = 0x0C9;
pub const MSG_MOVE_SET_FACING: u32 = 0x0DA;
pub const MSG_MOVE_HEARTBEAT: u32 = 0x0EE;
pub const CMSG_SET_SELECTION: u32 = 0x13D;
/// Chat (`ChatHandler.cpp:59-300`, `Chat.cpp:374-443`): 12340 has a uniform body; the
/// GM variant adds an inline sender name.
/// Item use and bag movement (`ItemHandler.cpp`). 12340 `CMSG_USE_ITEM` carries the item guid
/// and spell id; the other verbs carry only wire bag/slot positions.
pub const CMSG_USE_ITEM: u32 = 0x0AB;
pub const CMSG_OPEN_ITEM: u32 = 0x0AC;
pub const CMSG_AUTOEQUIP_ITEM: u32 = 0x10A;
pub const CMSG_AUTOSTORE_BAG_ITEM: u32 = 0x10B;
pub const CMSG_SWAP_ITEM: u32 = 0x10C;
pub const CMSG_SWAP_INV_ITEM: u32 = 0x10D;
pub const CMSG_SPLIT_ITEM: u32 = 0x10E;
pub const CMSG_DESTROYITEM: u32 = 0x111;
pub const CMSG_SET_AMMO: u32 = 0x268;
pub const CMSG_MESSAGECHAT: u32 = 0x095;
pub const SMSG_MESSAGECHAT: u16 = 0x096;
pub const SMSG_GM_MESSAGECHAT: u16 = 0x3B3;
/// Chat-adjacent notices (MiscHandler/ChatHandler): one cstring each.
pub const SMSG_CHAT_PLAYER_NOT_FOUND: u16 = 0x2A9;
pub const SMSG_NOTIFICATION: u16 = 0x1CB;
pub const SMSG_AI_REACTION: u16 = 0x13C;
pub const CMSG_ATTACKSWING: u32 = 0x141;
pub const CMSG_ATTACKSTOP: u32 = 0x142;
pub const SMSG_ATTACKSTART: u16 = 0x143;
pub const SMSG_ATTACKSTOP: u16 = 0x144;
pub const SMSG_ATTACKSWING_NOTINRANGE: u16 = 0x145;
pub const SMSG_ATTACKSWING_BADFACING: u16 = 0x146;
pub const SMSG_ATTACKSWING_DEADTARGET: u16 = 0x148;
pub const SMSG_ATTACKSWING_CANT_ATTACK: u16 = 0x149;
pub const SMSG_ATTACKERSTATEUPDATE: u16 = 0x14A;
pub const SMSG_CANCEL_COMBAT: u16 = 0x14E;
pub const SMSG_PLAY_SPELL_VISUAL: u16 = 0x1F3;
pub const SMSG_PARTYKILLLOG: u16 = 0x1F5;
/// `SMSG_ENCHANTMENTLOG`: packed target, packed caster, item id, enchant id.
pub const SMSG_ENCHANTMENTLOG: u16 = 0x1D7;
/// `SMSG_ENVIRONMENTALDAMAGELOG`: victim, damage type, damage, absorbed, resisted.
pub const SMSG_ENVIRONMENTALDAMAGELOG: u16 = 0x1FC;
pub const SMSG_SPELL_MISS_LOG: u16 = 0x24B;
pub const SMSG_PERIODICAURALOG: u16 = 0x24E;
/// `SMSG_SPELLDAMAGESHIELD`: victim, caster, spell, damage, overkill, school mask.
pub const SMSG_SPELLDAMAGESHIELD: u16 = 0x24F;
pub const SMSG_SPELLNONMELEEDAMAGELOG: u16 = 0x250;
/// `SMSG_SPELL_INSTAKILL_LOG`: caster, victim, spell.
pub const SMSG_SPELL_INSTAKILL_LOG: u16 = 0x32F;
pub const SMSG_CANCEL_AUTO_REPEAT: u16 = 0x29C;
pub const CMSG_CAST_SPELL: u32 = 0x12E;
pub const SMSG_CAST_FAILED: u16 = 0x130;
pub const SMSG_SPELL_START: u16 = 0x131;
pub const SMSG_SPELL_GO: u16 = 0x132;
pub const SMSG_SPELL_FAILURE: u16 = 0x133;
/// Server-pushed cooldowns: raw caster, a 12340-only flags byte, then `(spell, ms)` pairs
/// (`Unit::BuildCooldownPacket`, `Unit.cpp:17017-17036`).
pub const SMSG_SPELL_COOLDOWN: u16 = 0x134;
/// `(u32 spell, u64 caster)` (`Player.cpp:11052-11055`).
pub const SMSG_COOLDOWN_EVENT: u16 = 0x135;
/// Release spirit (`MiscHandler.cpp:58-86`); the handler reads one byte.
pub const CMSG_REPOP_REQUEST: u32 = 0x15A;
/// A resurrect offer (`Spell.cpp:5191-5200`): raw caster, name length, name + NUL, sickness,
/// and a u32 delay override only for `SPELL_ATTR3_NO_RES_TIMER`.
pub const SMSG_RESURRECT_REQUEST: u16 = 0x15B;
/// `(u64 caster, u8 accept)` (`MiscHandler.cpp:677-698`).
pub const CMSG_RESURRECT_RESPONSE: u32 = 0x15C;
/// The corpse's raw guid (`MiscHandler.cpp:642-645`).
pub const CMSG_RECLAIM_CORPSE: u32 = 0x1D2;
/// The corpse query, both ways (`QueryHandler.cpp:226-266`): the request is empty, the answer
/// is found byte, map, position and corpse map.
pub const MSG_CORPSE_QUERY: u16 = 0x216;
/// The spirit healer's confirm guid (`NPCHandler.cpp:233-253`, `spell_generic.cpp:2735`).
pub const SMSG_SPIRIT_HEALER_CONFIRM: u16 = 0x222;
/// `(i32 map, f32 x, f32 y, f32 z)` (`Player.cpp:4860-4872`): the graveyard the release
/// teleports to, shown as the minimap spirit healer; `Player::ResurrectPlayer` clears it with
/// map `-1` and a zero position (`Player.cpp:4380-4385`).
pub const SMSG_DEATH_RELEASE_LOC: u16 = 0x378;
/// Packed guid of the body turning ghost (`Player.cpp:4327-4331`).
pub const SMSG_PRE_RESURRECT: u16 = 0x494;
/// `UnitCombat_C.cpp:860` (`CGGameUI::ClearTarget`): one raw u64 guid whose selection is
/// forcibly cleared (`SpellEffects.cpp::EffectForceDeselect`).
pub const SMSG_CLEAR_TARGET: u16 = 0x3BF;
/// Empty body: the instance entrance refused a ghost whose corpse lies elsewhere
/// (`MapMgr.cpp:207`; the client shows `ERR_CORPSE_IS_NOT_IN_INSTANCE`, `GameUI.cpp:6821`).
pub const SMSG_AREA_TRIGGER_NO_CORPSE: u16 = 0x506;
/// `(u64 healer, u32 ms)` (`Battlefield.cpp:617-625`, `BattlegroundMgr.cpp:667-674`).
pub const SMSG_AREA_SPIRIT_HEALER_TIME: u16 = 0x2E4;
/// The healer's raw guid (`NPCHandler.cpp:233-252`).
pub const CMSG_SPIRIT_HEALER_ACTIVATE: u32 = 0x21C;
/// Empty body (`SpellHandler.cpp:705-719`).
pub const CMSG_SELF_RES: u32 = 0x2B3;
/// `u32` milliseconds (`Player.cpp:13007-13012`).
pub const SMSG_CORPSE_RECLAIM_DELAY: u16 = 0x269;
/// `(u32 spell, u64 caster)` (`Player.cpp:14778-14781`).
pub const SMSG_CLEAR_COOLDOWN: u16 = 0x1DE;
/// `(u64 item, u32 spell)` (`Player.cpp:11787-11790`).
pub const SMSG_ITEM_COOLDOWN: u16 = 0x0B0;
/// Packed target + every visible aura block (`Player.cpp:12053-12063`).
pub const SMSG_AURA_UPDATE_ALL: u16 = 0x495;
/// Packed target + one aura block (`SpellAuras.cpp:187-235`).
pub const SMSG_AURA_UPDATE: u16 = 0x496;
/// Packed caster, u32 spell, u32 duration (`Spell.cpp:5158-5177`).
pub const MSG_CHANNEL_START: u16 = 0x139;
/// Packed caster, u32 time left (`Spell.cpp:5143-5156`).
pub const MSG_CHANNEL_UPDATE: u16 = 0x13A;
/// The 1.12 seam's observed-interruption edge (`Spell.cpp:5126-5141` sends it with 0x133).
pub const SMSG_SPELL_FAILED_OTHER: u16 = 0x2A6;
/// Cast pushback: packed caster + u32 milliseconds (`Spell.cpp:7824-7828`).
pub const SMSG_SPELL_DELAYED: u16 = 0x1E2;
pub const SMSG_ACTION_BUTTONS: u16 = 0x129;
pub const SMSG_INITIAL_SPELLS: u16 = 0x12A;
pub const SMSG_LEARNED_SPELL: u16 = 0x12B;
pub const SMSG_QUEST_QUERY_RESPONSE: u16 = 0x05D;
pub const CMSG_GOSSIP_HELLO: u32 = 0x17B;
pub const CMSG_GOSSIP_SELECT_OPTION: u32 = 0x17C;
pub const SMSG_GOSSIP_MESSAGE: u16 = 0x17D;
pub const SMSG_GOSSIP_COMPLETE: u16 = 0x17E;
pub const CMSG_NPC_TEXT_QUERY: u32 = 0x17F;
pub const SMSG_NPC_TEXT_UPDATE: u16 = 0x180;
pub const SMSG_QUESTGIVER_STATUS: u16 = 0x183;
pub const SMSG_QUESTGIVER_STATUS_MULTIPLE: u16 = 0x418;
pub const CMSG_QUESTGIVER_HELLO: u32 = 0x184;
pub const SMSG_QUESTGIVER_QUEST_LIST: u16 = 0x185;
pub const CMSG_QUESTGIVER_QUERY_QUEST: u32 = 0x186;
pub const SMSG_QUESTGIVER_QUEST_DETAILS: u16 = 0x188;
pub const CMSG_QUESTGIVER_ACCEPT_QUEST: u32 = 0x189;
pub const CMSG_QUESTGIVER_COMPLETE_QUEST: u32 = 0x18A;
pub const SMSG_QUESTGIVER_REQUEST_ITEMS: u16 = 0x18B;
pub const CMSG_QUESTGIVER_REQUEST_REWARD: u32 = 0x18C;
pub const SMSG_QUESTGIVER_OFFER_REWARD: u16 = 0x18D;
pub const CMSG_QUESTGIVER_CHOOSE_REWARD: u32 = 0x18E;
pub const CMSG_QUESTGIVER_STATUS_QUERY: u32 = 0x182;
pub const SMSG_QUESTGIVER_QUEST_INVALID: u16 = 0x18F;
pub const SMSG_QUESTGIVER_QUEST_COMPLETE: u16 = 0x191;
pub const SMSG_QUESTGIVER_QUEST_FAILED: u16 = 0x192;
pub const SMSG_QUESTLOG_FULL: u16 = 0x195;
pub const SMSG_QUESTUPDATE_FAILED: u16 = 0x196;
pub const SMSG_QUESTUPDATE_FAILEDTIMER: u16 = 0x197;
pub const SMSG_QUESTUPDATE_COMPLETE: u16 = 0x198;
pub const SMSG_QUESTUPDATE_ADD_KILL: u16 = 0x199;
pub const SMSG_QUESTUPDATE_ADD_ITEM: u16 = 0x19A;
pub const CMSG_QUEST_QUERY: u32 = 0x05C;
pub const CMSG_NAME_QUERY: u32 = 0x050;
pub const SMSG_NAME_QUERY_RESPONSE: u16 = 0x051;
pub const CMSG_ITEM_QUERY_SINGLE: u32 = 0x056;
pub const CMSG_CREATURE_QUERY: u32 = 0x060;
pub const SMSG_CREATURE_QUERY_RESPONSE: u16 = 0x061;
pub const CMSG_GAMEOBJECT_QUERY: u32 = 0x05E;
pub const SMSG_GAMEOBJECT_QUERY_RESPONSE: u16 = 0x05F;
pub const SMSG_ITEM_QUERY_SINGLE_RESPONSE: u16 = 0x058;
pub const CMSG_LOOT: u32 = 0x15D;
pub const CMSG_LOOT_MONEY: u32 = 0x15E;
pub const CMSG_LOOT_RELEASE: u32 = 0x15F;
/// Group-loot roll family (`Opcodes.h:700-704`). The roll guid is the server's allocated item
/// guid, not the looted creature, and every guid in this family is a raw `u64`.
pub const SMSG_LOOT_ALL_PASSED: u16 = 0x29E;
pub const SMSG_LOOT_ROLL_WON: u16 = 0x29F;
pub const CMSG_LOOT_ROLL: u32 = 0x2A0;
pub const SMSG_LOOT_START_ROLL: u16 = 0x2A1;
pub const SMSG_LOOT_ROLL: u16 = 0x2A2;
/// The player's pass-on-loot preference: one u32 flag (`GroupHandler.cpp:1082`).
pub const CMSG_OPT_OUT_OF_LOOT: u32 = 0x409;
/// The client's dungeon-difficulty selection: one u32 mode (`MiscHandler.cpp:1264`,
/// `SetDungeonDifficultyClient::Read`). The server echoes the same opcode with the accepted mode.
pub const MSG_SET_DUNGEON_DIFFICULTY: u32 = 0x329;
/// The raid selection: one u32 mode (`MSG_SET_RAID_DIFFICULTY`), echoed the same way.
pub const MSG_SET_RAID_DIFFICULTY: u32 = 0x4EB;
/// The server's form of [`MSG_SET_DUNGEON_DIFFICULTY`]: `u32 difficulty, u32 player, u32
/// in_group` (`InstancePackets.cpp:35`; client `GameUI.cpp:6671`).
pub const MSG_SET_DUNGEON_DIFFICULTY_SERVER: u16 = 0x329;
/// The server's form of [`MSG_SET_RAID_DIFFICULTY`], the same three words
/// (`InstancePackets.cpp:56`; client `GameUI.cpp:6796`).
pub const MSG_SET_RAID_DIFFICULTY_SERVER: u16 = 0x4EB;
/// The instance's difficulty after every map add: `u32 difficulty, u32 dynamic`
/// (`Player.cpp:11685`; client `GameUI.cpp:6682`).
pub const SMSG_INSTANCE_DIFFICULTY: u16 = 0x33B;
pub const SMSG_LOOT_RESPONSE: u16 = 0x160;
pub const SMSG_LOOT_RELEASE_RESPONSE: u16 = 0x161;
pub const SMSG_LOOT_REMOVED: u16 = 0x162;
pub const SMSG_LOOT_MONEY_NOTIFY: u16 = 0x163;
pub const SMSG_LOOT_CLEAR_MONEY: u16 = 0x165;
pub const SMSG_ITEM_PUSH_RESULT: u16 = 0x166;
pub const CMSG_AUTOSTORE_LOOT_ITEM: u32 = 0x108;
/// Vendor window (ItemHandler.cpp:844 / :854): the 12340 row carries the extended cost
/// (8th word) that 1.12 does not.
pub const CMSG_LIST_INVENTORY: u32 = 0x19E;
pub const SMSG_LIST_INVENTORY: u16 = 0x19F;
pub const CMSG_SELL_ITEM: u32 = 0x1A0;
pub const SMSG_SELL_ITEM: u16 = 0x1A1;
/// 12340 BuyItem::Read (ItemPackets.cpp:94): guid, item, 1-based slot, u32 count, u8 unk.
pub const CMSG_BUY_ITEM: u32 = 0x1A2;
pub const CMSG_BUY_ITEM_IN_SLOT: u32 = 0x1A3;
pub const SMSG_BUY_ITEM: u16 = 0x1A4;
pub const SMSG_BUY_FAILED: u16 = 0x1A5;
pub const CMSG_BUYBACK_ITEM: u32 = 0x290;
pub const CMSG_REPAIR_ITEM: u32 = 0x2A8;
/// Trainer window (`NPCHandler.cpp:81-135`, `NPCPackets.cpp:25-58`): 12340 rows carry two
/// point-cost words and three required abilities, where 1.12 carries two booleans.
/// Bank window (`BankHandler.cpp:44-190`, `BankPackets.cpp:20-47`): the stock owner's bag
/// indices 63-68 are rebased to 12340's 67-73 by the tap.
pub const CMSG_BANKER_ACTIVATE: u32 = 0x1B7;
pub const SMSG_SHOW_BANK: u16 = 0x1B8;
pub const CMSG_BUY_BANK_SLOT: u32 = 0x1B9;
pub const SMSG_BUY_BANK_SLOT_RESULT: u16 = 0x1BA;
pub const CMSG_AUTOSTORE_BANK_ITEM: u32 = 0x282;
pub const CMSG_AUTOBANK_ITEM: u32 = 0x283;
pub const CMSG_TRAINER_LIST: u32 = 0x1B0;
pub const SMSG_TRAINER_LIST: u16 = 0x1B1;
pub const CMSG_TRAINER_BUY_SPELL: u32 = 0x1B2;
pub const SMSG_TRAINER_BUY_SUCCEEDED: u16 = 0x1B3;
pub const SMSG_TRAINER_BUY_FAILED: u16 = 0x1B4;
/// Cancel verbs (`SpellHandler.cpp:552-660`): 12340 `CMSG_CANCEL_CAST` leads with an ignored
/// counter byte, the others carry only the spell id or nothing.
pub const CMSG_CANCEL_CAST: u32 = 0x12F;
pub const CMSG_CANCEL_AURA: u32 = 0x136;
pub const CMSG_CANCEL_CHANNELLING: u32 = 0x13B;
pub const CMSG_CANCEL_AUTO_REPEAT_SPELL: u32 = 0x26D;
/// Posture and presentation verbs (`MiscHandler.cpp:569`, `CombatHandler.cpp:73`,
/// `MovementHandler.cpp:803`): stand/sit state and sheathe are u32, mount special empty,
/// action-bar toggles one byte.
pub const CMSG_STANDSTATECHANGE: u32 = 0x101;
pub const CMSG_SET_SHEATHED: u32 = 0x1E0;
pub const CMSG_MOUNTSPECIAL_ANIM: u32 = 0x171;
pub const CMSG_SET_ACTIONBAR_TOGGLES: u32 = 0x2BF;
/// One-shot service and query verbs (`MiscHandler`/`NPCHandler`/`SkillHandler`/`QueryHandler`).
pub const CMSG_BINDER_ACTIVATE: u32 = 0x1B5;
pub const SMSG_BINDER_CONFIRM: u16 = 0x2EB;
pub const CMSG_SUMMON_RESPONSE: u32 = 0x2AC;
pub const SMSG_SUMMON_REQUEST: u16 = 0x2AB;
pub const MSG_TALENT_WIPE_CONFIRM: u16 = 0x2AA;
pub const CMSG_PLAYED_TIME: u32 = 0x1CC;
pub const SMSG_PLAYED_TIME: u16 = 0x1CD;
pub const SMSG_QUERY_TIME_RESPONSE: u16 = 0x1CF;
pub const MSG_RANDOM_ROLL: u16 = 0x1FB;

// --- Movement force/speed/mode/spline & client acks (build 12340) ---
pub const MSG_MOVE_SET_RUN_MODE: u16 = 0x0C2;
pub const MSG_MOVE_SET_WALK_MODE: u16 = 0x0C3;
pub const MSG_MOVE_START_SWIM: u16 = 0x0CA;
pub const MSG_MOVE_STOP_SWIM: u16 = 0x0CB;
pub const MSG_MOVE_SET_PITCH: u16 = 0x0DB;
/// The ascend/descend relays are outside the 0x0B5-0x0EE block: `Opcodes.h:887-888` and
/// `:965` register them with `HandleMovementOpcodes`, which broadcasts the same opcode
/// and body to observers.
pub const MSG_MOVE_START_ASCEND: u16 = 0x359;
pub const MSG_MOVE_STOP_ASCEND: u16 = 0x35A;
pub const MSG_MOVE_START_DESCEND: u16 = 0x3A7;
pub const SMSG_MOVE_WATER_WALK: u16 = 0x0DE;
pub const SMSG_MOVE_LAND_WALK: u16 = 0x0DF;
pub const SMSG_FORCE_RUN_SPEED_CHANGE: u16 = 0x0E2;
pub const CMSG_FORCE_RUN_SPEED_CHANGE_ACK: u16 = 0x0E3;
pub const SMSG_FORCE_RUN_BACK_SPEED_CHANGE: u16 = 0x0E4;
pub const CMSG_FORCE_RUN_BACK_SPEED_CHANGE_ACK: u16 = 0x0E5;
pub const SMSG_FORCE_SWIM_SPEED_CHANGE: u16 = 0x0E6;
pub const CMSG_FORCE_SWIM_SPEED_CHANGE_ACK: u16 = 0x0E7;
pub const SMSG_FORCE_MOVE_ROOT: u16 = 0x0E8;
pub const CMSG_FORCE_MOVE_ROOT_ACK: u16 = 0x0E9;
pub const SMSG_FORCE_MOVE_UNROOT: u16 = 0x0EA;
pub const CMSG_FORCE_MOVE_UNROOT_ACK: u16 = 0x0EB;
pub const MSG_MOVE_ROOT: u16 = 0x0EC;
pub const MSG_MOVE_UNROOT: u16 = 0x0ED;
pub const SMSG_MOVE_KNOCK_BACK: u16 = 0x0EF;
pub const CMSG_MOVE_KNOCK_BACK_ACK: u16 = 0x0F0;
pub const MSG_MOVE_KNOCK_BACK: u16 = 0x0F1;
pub const SMSG_MOVE_FEATHER_FALL: u16 = 0x0F2;
pub const SMSG_MOVE_NORMAL_FALL: u16 = 0x0F3;
pub const SMSG_MOVE_SET_HOVER: u16 = 0x0F4;
pub const SMSG_MOVE_UNSET_HOVER: u16 = 0x0F5;
pub const CMSG_MOVE_HOVER_ACK: u16 = 0x0F6;
pub const SMSG_TRIGGER_CINEMATIC: u16 = 0x0FA;
pub const SMSG_TUTORIAL_FLAGS: u16 = 0x0FD;
pub const SMSG_EMOTE: u16 = 0x103;
pub const SMSG_TEXT_EMOTE: u16 = 0x105;
pub const SMSG_INITIALIZE_FACTIONS: u16 = 0x122;
pub const SMSG_SET_FACTION_VISIBLE: u16 = 0x123;
pub const SMSG_SET_FACTION_STANDING: u16 = 0x124;
pub const SMSG_SET_PROFICIENCY: u16 = 0x127;
pub const SMSG_SUPERCEDED_SPELL: u16 = 0x12C;
pub const SMSG_PET_CAST_FAILED: u16 = 0x138;
/// The speed opcodes are not in the 0x0E0 block: 0x13A-0x13D are MSG_CHANNEL_UPDATE,
/// CMSG_CANCEL_CHANNELLING, SMSG_AI_REACTION and CMSG_SET_SELECTION (Opcodes.h:344-347).
/// The swim-back and turn-rate forms sit next to the walk form at 0x2DC-0x2DF
/// (Opcodes.h:762-765).
pub const SMSG_FORCE_SWIM_BACK_SPEED_CHANGE: u16 = 0x2DC;
pub const CMSG_FORCE_SWIM_BACK_SPEED_CHANGE_ACK: u16 = 0x2DD;
pub const SMSG_FORCE_TURN_RATE_CHANGE: u16 = 0x2DE;
pub const CMSG_FORCE_TURN_RATE_CHANGE_ACK: u16 = 0x2DF;
pub const SMSG_SPELLHEALLOG: u16 = 0x150;
pub const SMSG_SPELLENERGIZELOG: u16 = 0x151;
pub const SMSG_BINDPOINTUPDATE: u16 = 0x155;
pub const SMSG_PLAYERBOUND: u16 = 0x158;
pub const SMSG_CLIENT_CONTROL_UPDATE: u16 = 0x159;
pub const SMSG_MOUNTRESULT: u16 = 0x16E;
pub const SMSG_DISMOUNTRESULT: u16 = 0x16F;
pub const SMSG_MOUNTSPECIAL_ANIM: u16 = 0x172;
pub const SMSG_PET_TAME_FAILURE: u16 = 0x173;
pub const SMSG_PET_NAME_INVALID: u16 = 0x178;
pub const SMSG_PET_SPELLS: u16 = 0x179;
pub const SMSG_PET_MODE: u16 = 0x17A;
pub const SMSG_SHOWTAXINODES: u16 = 0x1A9;
pub const SMSG_TAXINODE_STATUS: u16 = 0x1AB;
pub const SMSG_ACTIVATETAXIREPLY: u16 = 0x1AE;
pub const SMSG_NEW_TAXI_PATH: u16 = 0x1AF;
pub const SMSG_LOG_XPGAIN: u16 = 0x1D0;
pub const SMSG_LEVELUP_INFO: u16 = 0x1D4;
pub const SMSG_START_MIRROR_TIMER: u16 = 0x1D9;
pub const SMSG_PAUSE_MIRROR_TIMER: u16 = 0x1DA;
pub const SMSG_STOP_MIRROR_TIMER: u16 = 0x1DB;
pub const SMSG_EXPLORATION_EXPERIENCE: u16 = 0x1F8;
pub const SMSG_REMOVED_SPELL: u16 = 0x203;
pub const SMSG_SET_FLAT_SPELL_MODIFIER: u16 = 0x266;
pub const SMSG_SET_PCT_SPELL_MODIFIER: u16 = 0x267;
pub const SMSG_PLAY_MUSIC: u16 = 0x277;
pub const SMSG_PLAY_OBJECT_SOUND: u16 = 0x278;
pub const SMSG_STANDSTATE_UPDATE: u16 = 0x29D;
pub const SMSG_SET_FORCED_REACTIONS: u16 = 0x2A5;
pub const SMSG_PET_BROKEN: u16 = 0x2AF;
pub const CMSG_MOVE_FEATHER_FALL_ACK: u16 = 0x2CF;
pub const CMSG_MOVE_WATER_WALK_ACK: u16 = 0x2D0;
pub const CMSG_MOVE_NOT_ACTIVE_MOVER: u16 = 0x2D1;
pub const SMSG_PLAY_SOUND: u16 = 0x2D2;
pub const SMSG_FORCE_WALK_SPEED_CHANGE: u16 = 0x2DA;
pub const CMSG_FORCE_WALK_SPEED_CHANGE_ACK: u16 = 0x2DB;
pub const MSG_PVP_LOG_DATA: u16 = 0x2E0;
/// CMSG_MOVE_SPLINE_DONE is 0x2C9 (Opcodes.h:743); 0x2E9 is the unrelated
/// MSG_BATTLEGROUND_PLAYER_POSITIONS.
pub const CMSG_MOVE_SPLINE_DONE: u16 = 0x2C9;
pub const SMSG_WEATHER: u16 = 0x2F4;
pub const SMSG_SPLINE_SET_RUN_SPEED: u16 = 0x2FE;
pub const SMSG_SPLINE_SET_RUN_BACK_SPEED: u16 = 0x2FF;
pub const SMSG_SPLINE_SET_SWIM_SPEED: u16 = 0x300;
pub const SMSG_SPLINE_SET_WALK_SPEED: u16 = 0x301;
pub const SMSG_SPLINE_SET_SWIM_BACK_SPEED: u16 = 0x302;
pub const SMSG_SPLINE_SET_TURN_RATE: u16 = 0x303;
pub const SMSG_SPLINE_MOVE_UNROOT: u16 = 0x304;
pub const SMSG_SPLINE_MOVE_FEATHER_FALL: u16 = 0x305;
pub const SMSG_SPLINE_MOVE_NORMAL_FALL: u16 = 0x306;
pub const SMSG_SPLINE_MOVE_SET_HOVER: u16 = 0x307;
pub const SMSG_SPLINE_MOVE_UNSET_HOVER: u16 = 0x308;
pub const SMSG_SPLINE_MOVE_WATER_WALK: u16 = 0x309;
pub const SMSG_SPLINE_MOVE_LAND_WALK: u16 = 0x30A;
pub const SMSG_SPLINE_MOVE_START_SWIM: u16 = 0x30B;
pub const SMSG_SPLINE_MOVE_STOP_SWIM: u16 = 0x30C;
pub const SMSG_SPLINE_MOVE_SET_RUN_MODE: u16 = 0x30D;
pub const SMSG_SPLINE_MOVE_SET_WALK_MODE: u16 = 0x30E;
pub const SMSG_SET_FACTION_ATWAR: u16 = 0x313;
/// CMSG_MOVE_TIME_SKIPPED is 0x2CE (Opcodes.h:748); 0x319 is MSG_MOVE_TIME_SKIPPED.
pub const CMSG_MOVE_TIME_SKIPPED: u16 = 0x2CE;
pub const SMSG_INIT_WORLD_STATES: u16 = 0x2C2;
pub const SMSG_UPDATE_WORLD_STATE: u16 = 0x2C3;
pub const SMSG_ITEM_NAME_QUERY_RESPONSE: u16 = 0x2C5;
pub const SMSG_PET_ACTION_FEEDBACK: u16 = 0x2C6;
pub const SMSG_DURABILITY_DAMAGE_DEATH: u16 = 0x2BD;
pub const SMSG_PET_ACTION_SOUND: u16 = 0x324;
pub const SMSG_PET_DISMISS_SOUND: u16 = 0x325;
pub const MSG_MOVE_TIME_SKIPPED: u16 = 0x319;
pub const CMSG_PAGE_TEXT_QUERY: u32 = 0x05A;
pub const SMSG_PAGE_TEXT_QUERY_RESPONSE: u16 = 0x05B;
/// `SMSG_INVENTORY_CHANGE_FAILURE` (`PlayerStorage.cpp:4113-4154`).
pub const SMSG_INVENTORY_CHANGE_FAILURE: u16 = 0x112;
/// Item inscription text (`ItemHandler.cpp:1463-1483`): request by item guid, reply with a
/// present/absent byte, the guid and the text.
pub const CMSG_ITEM_TEXT_QUERY: u32 = 0x243;
pub const SMSG_ITEM_TEXT_QUERY_RESPONSE: u16 = 0x244;
/// Area triggers (`MiscHandler.cpp:700`) and quest-log/share verbs (`QuestHandler.cpp:400-635`).
pub const CMSG_AREATRIGGER: u32 = 0x0B4;
pub const SMSG_AREA_TRIGGER_MESSAGE: u16 = 0x2B8;
pub const CMSG_QUESTLOG_REMOVE_QUEST: u32 = 0x194;
pub const CMSG_QUEST_CONFIRM_ACCEPT: u32 = 0x19B;
pub const SMSG_QUEST_CONFIRM_ACCEPT: u16 = 0x19C;
pub const CMSG_PUSHQUESTTOPARTY: u32 = 0x19D;
pub const MSG_QUEST_PUSH_RESULT: u16 = 0x276;
pub const CMSG_QUERY_TIME: u32 = 0x1CE;
pub const CMSG_PING: u32 = 0x1DC;
pub const SMSG_PONG: u16 = 0x1DD;
pub const SMSG_AUTH_CHALLENGE: u16 = 0x1EC;
pub const CMSG_AUTH_SESSION: u32 = 0x1ED;
pub const SMSG_AUTH_RESPONSE: u16 = 0x1EE;
pub const SMSG_LOGIN_VERIFY_WORLD: u16 = 0x236;
pub const SMSG_ADDON_INFO: u16 = 0x2EF;
/// The uncompressed form of `SMSG_COMPRESSED_MOVES`: length-prefixed sub-messages, each one
/// processed as if it had arrived alone (12340 `Packet_SMSG_MULTIPLE_MOVES` `0x00716AF0`).
/// AzerothCore sends it once after the add to map with the mover's root, feather fall, water
/// walk and hover orders (`Player.cpp:11602`); [`crate::world::unpack_moves`] splits it.
pub const SMSG_MULTIPLE_MOVES: u16 = 0x51E;

/// Talents (`TalentHandler.cpp:27`): `[u32 talent_id, u32 requested_rank]`.
pub const CMSG_LEARN_TALENT: u32 = 0x251;
pub const CMSG_LEARN_PREVIEW_TALENTS: u32 = 0x4C1;
pub const CMSG_LEARN_PREVIEW_TALENTS_PET: u32 = 0x4C2;

/// Pet orders, spellbook and stable verbs (`PetHandler.cpp`, `NPCHandler.cpp`).
pub const CMSG_PET_SET_ACTION: u32 = 0x174;
pub const CMSG_PET_ACTION: u32 = 0x175;
pub const CMSG_PET_ABANDON: u32 = 0x176;
pub const CMSG_PET_RENAME: u32 = 0x177;
pub const CMSG_PET_CAST_SPELL: u32 = 0x1F0;
pub const CMSG_PET_CANCEL_AURA: u32 = 0x26B;
pub const CMSG_REQUEST_PET_INFO: u32 = 0x279;
pub const CMSG_PET_STOP_ATTACK: u32 = 0x2EA;
pub const CMSG_PET_UNLEARN: u32 = 0x2F0;
pub const CMSG_PET_SPELL_AUTOCAST: u32 = 0x2F3;
pub const MSG_LIST_STABLED_PETS: u32 = 0x26F;
pub const CMSG_STABLE_PET: u32 = 0x270;
pub const CMSG_UNSTABLE_PET: u32 = 0x271;
pub const CMSG_BUY_STABLE_SLOT: u32 = 0x272;
pub const CMSG_STABLE_SWAP_PET: u32 = 0x275;

/// Queries, emotes, inspection, skills, factions, flags, tutorials, and cinematics.
pub const CMSG_PET_NAME_QUERY: u32 = 0x052;
pub const CMSG_GUILD_QUERY: u32 = 0x054;
pub const CMSG_ITEM_NAME_QUERY: u32 = 0x2C4;
pub const CMSG_NEXT_CINEMATIC_CAMERA: u32 = 0x0FB;
pub const CMSG_COMPLETE_CINEMATIC: u32 = 0x0FC;
pub const CMSG_OPENING_CINEMATIC: u32 = 0x0F9;
pub const CMSG_TUTORIAL_FLAG: u32 = 0x0FE;
pub const CMSG_TUTORIAL_CLEAR: u32 = 0x0FF;
pub const CMSG_TUTORIAL_RESET: u32 = 0x100;
pub const CMSG_EMOTE: u32 = 0x102;
pub const CMSG_TEXT_EMOTE: u32 = 0x104;
pub const CMSG_INSPECT: u32 = 0x114;
pub const MSG_INSPECT_HONOR_STATS: u32 = 0x2D6;
pub const CMSG_SET_FACTION_ATWAR: u32 = 0x125;
pub const CMSG_UNLEARN_SKILL: u32 = 0x202;
pub const CMSG_TOGGLE_PVP: u32 = 0x253;
pub const CMSG_WRAP_ITEM: u32 = 0x1D3;
pub const CMSG_FARSIGHT: u32 = 0x27A;
pub const CMSG_SHOWING_HELM: u32 = 0x2B9;
pub const CMSG_SHOWING_CLOAK: u32 = 0x2BA;
pub const CMSG_REQUEST_RAID_INFO: u32 = 0x2CD;
pub const CMSG_SET_FACTION_INACTIVE: u32 = 0x317;
pub const CMSG_SET_WATCHED_FACTION: u32 = 0x318;
pub const CMSG_RESET_INSTANCES: u32 = 0x31D;

/// Social, group, raid, duel, taxi, trade, mail, auction, channel, guild and petition verbs.
pub const CMSG_WHO: u32 = 0x062;
pub const CMSG_WHOIS: u32 = 0x064;
pub const CMSG_CONTACT_LIST: u32 = 0x066;
pub const CMSG_ADD_FRIEND: u32 = 0x069;
pub const CMSG_DEL_FRIEND: u32 = 0x06A;
pub const CMSG_ADD_IGNORE: u32 = 0x06C;
pub const CMSG_DEL_IGNORE: u32 = 0x06D;
pub const CMSG_CHAT_IGNORED: u32 = 0x225;

pub const CMSG_GROUP_INVITE: u32 = 0x06E;
pub const CMSG_GROUP_ACCEPT: u32 = 0x072;
pub const CMSG_GROUP_DECLINE: u32 = 0x073;
pub const CMSG_GROUP_UNINVITE: u32 = 0x075;
pub const CMSG_GROUP_UNINVITE_GUID: u32 = 0x076;
pub const CMSG_GROUP_SET_LEADER: u32 = 0x078;
pub const CMSG_LOOT_METHOD: u32 = 0x07A;
pub const CMSG_GROUP_DISBAND: u32 = 0x07B;
pub const MSG_MINIMAP_PING: u32 = 0x1D5;
pub const CMSG_GROUP_CHANGE_SUB_GROUP: u32 = 0x27E;
pub const CMSG_REQUEST_PARTY_MEMBER_STATS: u32 = 0x27F;
pub const CMSG_GROUP_SWAP_SUB_GROUP: u32 = 0x280;
pub const CMSG_GROUP_RAID_CONVERT: u32 = 0x28E;
pub const CMSG_GROUP_ASSISTANT_LEADER: u32 = 0x28F;
pub const CMSG_LOOT_MASTER_GIVE: u32 = 0x2A3;
pub const MSG_RAID_TARGET_UPDATE: u32 = 0x321;
pub const MSG_RAID_READY_CHECK: u32 = 0x322;

pub const CMSG_GUILD_CREATE: u32 = 0x081;
pub const CMSG_GUILD_INVITE: u32 = 0x082;
pub const CMSG_GUILD_ACCEPT: u32 = 0x084;
pub const CMSG_GUILD_DECLINE: u32 = 0x085;
pub const CMSG_GUILD_INFO: u32 = 0x087;
pub const CMSG_GUILD_ROSTER: u32 = 0x089;
pub const CMSG_GUILD_PROMOTE: u32 = 0x08B;
pub const CMSG_GUILD_DEMOTE: u32 = 0x08C;
pub const CMSG_GUILD_LEAVE: u32 = 0x08D;
pub const CMSG_GUILD_REMOVE: u32 = 0x08E;
pub const CMSG_GUILD_DISBAND: u32 = 0x08F;
pub const CMSG_GUILD_LEADER: u32 = 0x090;
pub const CMSG_GUILD_MOTD: u32 = 0x091;
pub const CMSG_SAVE_GUILD_EMBLEM: u32 = 0x1F1;
pub const CMSG_GUILD_RANK: u32 = 0x231;
pub const CMSG_GUILD_ADD_RANK: u32 = 0x232;
pub const CMSG_GUILD_DEL_RANK: u32 = 0x233;
pub const CMSG_GUILD_SET_PUBLIC_NOTE: u32 = 0x234;
pub const CMSG_GUILD_SET_OFFICER_NOTE: u32 = 0x235;
pub const CMSG_GUILD_INFO_TEXT: u32 = 0x2FC;

pub const CMSG_JOIN_CHANNEL: u32 = 0x097;
pub const CMSG_LEAVE_CHANNEL: u32 = 0x098;
pub const CMSG_CHANNEL_LIST: u32 = 0x09A;
pub const CMSG_CHANNEL_PASSWORD: u32 = 0x09C;
pub const CMSG_CHANNEL_SET_OWNER: u32 = 0x09D;
pub const CMSG_CHANNEL_OWNER: u32 = 0x09E;
pub const CMSG_CHANNEL_MODERATOR: u32 = 0x09F;
pub const CMSG_CHANNEL_UNMODERATOR: u32 = 0x0A0;
pub const CMSG_CHANNEL_MUTE: u32 = 0x0A1;
pub const CMSG_CHANNEL_UNMUTE: u32 = 0x0A2;
pub const CMSG_CHANNEL_INVITE: u32 = 0x0A3;
pub const CMSG_CHANNEL_KICK: u32 = 0x0A4;
pub const CMSG_CHANNEL_BAN: u32 = 0x0A5;
pub const CMSG_CHANNEL_UNBAN: u32 = 0x0A6;
pub const CMSG_CHANNEL_ANNOUNCEMENTS: u32 = 0x0A7;
pub const CMSG_CHANNEL_MODERATE: u32 = 0x0A8;

pub const CMSG_INITIATE_TRADE: u32 = 0x116;
pub const CMSG_BEGIN_TRADE: u32 = 0x117;
pub const CMSG_BUSY_TRADE: u32 = 0x118;
pub const CMSG_IGNORE_TRADE: u32 = 0x119;
pub const CMSG_ACCEPT_TRADE: u32 = 0x11A;
pub const CMSG_UNACCEPT_TRADE: u32 = 0x11B;
pub const CMSG_CANCEL_TRADE: u32 = 0x11C;
pub const CMSG_SET_TRADE_ITEM: u32 = 0x11D;
pub const CMSG_CLEAR_TRADE_ITEM: u32 = 0x11E;
pub const CMSG_SET_TRADE_GOLD: u32 = 0x11F;

pub const CMSG_DUEL_ACCEPTED: u32 = 0x16C;
pub const CMSG_DUEL_CANCELLED: u32 = 0x16D;

pub const CMSG_TAXINODE_STATUS_QUERY: u32 = 0x1AA;
pub const CMSG_TAXIQUERYAVAILABLENODES: u32 = 0x1AC;
pub const CMSG_ACTIVATETAXI: u32 = 0x1AD;
pub const CMSG_ACTIVATETAXIEXPRESS: u32 = 0x312;

pub const CMSG_PETITION_SHOWLIST: u32 = 0x1BB;
pub const CMSG_PETITION_BUY: u32 = 0x1BD;
pub const CMSG_PETITION_SHOW_SIGNATURES: u32 = 0x1BE;
pub const CMSG_PETITION_SIGN: u32 = 0x1C0;
pub const MSG_PETITION_DECLINE: u32 = 0x1C2;
pub const CMSG_OFFER_PETITION: u32 = 0x1C3;
pub const CMSG_TURN_IN_PETITION: u32 = 0x1C4;
pub const CMSG_PETITION_QUERY: u32 = 0x1C6;
pub const MSG_PETITION_RENAME: u32 = 0x2C1;

pub const CMSG_SEND_MAIL: u32 = 0x238;
pub const CMSG_GET_MAIL_LIST: u32 = 0x23A;
pub const CMSG_MAIL_TAKE_MONEY: u32 = 0x245;
pub const CMSG_MAIL_TAKE_ITEM: u32 = 0x246;
pub const CMSG_MAIL_MARK_AS_READ: u32 = 0x247;
pub const CMSG_MAIL_RETURN_TO_SENDER: u32 = 0x248;
pub const CMSG_MAIL_DELETE: u32 = 0x249;
pub const CMSG_MAIL_CREATE_TEXT_ITEM: u32 = 0x24A;
pub const MSG_QUERY_NEXT_MAIL_TIME: u32 = 0x284;

pub const MSG_AUCTION_HELLO: u32 = 0x255;
pub const CMSG_AUCTION_REMOVE_ITEM: u32 = 0x257;
pub const CMSG_AUCTION_SELL_ITEM: u32 = 0x256;
pub const CMSG_AUCTION_LIST_ITEMS: u32 = 0x258;
pub const CMSG_AUCTION_LIST_OWNER_ITEMS: u32 = 0x259;
pub const CMSG_AUCTION_PLACE_BID: u32 = 0x25A;
pub const CMSG_AUCTION_LIST_BIDDER_ITEMS: u32 = 0x264;

/// Tabard vendor, battleground / spirit healer, and GM ticket / survey verbs (`NPCHandler.cpp`,
/// `BattleGroundHandler.cpp`, `TicketHandler.cpp`).
pub const MSG_TABARDVENDOR_ACTIVATE: u32 = 0x1F2;
pub const CMSG_GMTICKET_CREATE: u32 = 0x205;
pub const CMSG_GMTICKET_UPDATETEXT: u32 = 0x207;
pub const CMSG_GMTICKET_GETTICKET: u32 = 0x211;
pub const CMSG_GMTICKET_DELETETICKET: u32 = 0x217;
pub const CMSG_GMTICKET_SYSTEMSTATUS: u32 = 0x21A;
pub const CMSG_BATTLEFIELD_STATUS: u32 = 0x2D3;
pub const CMSG_BATTLEMASTER_HELLO: u32 = 0x2D7;
/// CMSG_BATTLEFIELD_LIST is 0x23C (Opcodes.h:602); 0x2D8 is
/// CMSG_MOVE_START_SWIM_CHEAT.
pub const CMSG_BATTLEFIELD_LIST: u32 = 0x23C;
pub const CMSG_LEAVE_BATTLEFIELD: u32 = 0x2E1;
pub const CMSG_AREA_SPIRIT_HEALER_QUERY: u32 = 0x2E2;
pub const CMSG_AREA_SPIRIT_HEALER_QUEUE: u32 = 0x2E3;
pub const MSG_BATTLEGROUND_PLAYER_POSITIONS: u32 = 0x2E9;
pub const CMSG_GMSURVEY_SUBMIT: u32 = 0x32A;

/// Negotiated WM_Multiclass extension opcodes (`MulticlassProtocol.h`: WMC1 v3, 28-byte request on
/// `0x51B`, reply capped at 4096 bytes on `0x51A`). Never emitted in stock baseline without an
/// explicit `MulticlassRequest` call.
pub const SMSG_MULTICLASS_REPLY: u16 = 0x51A;
pub const CMSG_MULTICLASS_REQUEST: u32 = 0x51B;

/// 12340 pet, talent, stable and progression replies (`Opcodes.h`; producers named beside the
/// decoders in `gameplay/pet_talent.rs`). The pet bar is a whole-state packet with the Wrath-only
/// creature-family word; talent info carries both player dual-spec groups and pet talents.
pub const SMSG_PET_LEARNED_SPELL: u16 = 0x499;
pub const SMSG_PET_REMOVED_SPELL: u16 = 0x49A;
pub const SMSG_PET_GUIDS: u16 = 0x4AA;
/// `MSG_LIST_STABLED_PETS` is bidirectional. The client verb keeps the `u32` constant above; the
/// server reply arm matches this `u16` constant so `gameplay::parse` can type-check it directly.
pub const SMSG_LIST_STABLED_PETS: u16 = 0x26F;
pub const SMSG_STABLE_RESULT: u16 = 0x273;
pub const SMSG_TALENTS_INFO: u16 = 0x4C0;
pub const SMSG_TALENTS_INVOLUNTARILY_RESET: u16 = 0x4FA;

/// 12340 economy replies: trade, mail and auction (`Opcodes.h`; layouts in
/// `gameplay/economy.rs`). `MSG_QUERY_NEXT_MAIL_TIME` and `MSG_AUCTION_HELLO` are bidirectional,
/// so the server-reply arms get distinct `u16` names for the same numeric opcodes.
pub const SMSG_TRADE_STATUS: u16 = 0x120;
pub const SMSG_TRADE_STATUS_EXTENDED: u16 = 0x121;
pub const SMSG_SEND_MAIL_RESULT: u16 = 0x239;
pub const SMSG_MAIL_LIST_RESULT: u16 = 0x23B;
pub const MSG_QUERY_NEXT_MAIL_TIME_SERVER: u16 = 0x284;
pub const SMSG_RECEIVED_MAIL: u16 = 0x285;
pub const MSG_AUCTION_HELLO_SERVER: u16 = 0x255;
pub const SMSG_AUCTION_COMMAND_RESULT: u16 = 0x25B;
pub const SMSG_AUCTION_LIST_RESULT: u16 = 0x25C;
pub const SMSG_AUCTION_OWNER_LIST_RESULT: u16 = 0x25D;
pub const SMSG_AUCTION_BIDDER_LIST_RESULT: u16 = 0x265;

/// 12340 social, group, raid, channel and guild replies (`Opcodes.h`; layouts in
/// `gameplay/social.rs`). The MSG_* raid verbs are bidirectional, so server-reply arms use
/// distinct `u16` names while the client verbs above keep their `u32` constants.
pub const SMSG_GROUP_INVITE: u16 = 0x06F;
pub const SMSG_GROUP_CANCEL: u16 = 0x071;
pub const SMSG_GROUP_DECLINE: u16 = 0x074;
pub const SMSG_GROUP_UNINVITE: u16 = 0x077;
pub const SMSG_GROUP_SET_LEADER: u16 = 0x079;
pub const SMSG_GROUP_DESTROYED: u16 = 0x07C;
pub const SMSG_GROUP_LIST: u16 = 0x07D;
pub const SMSG_PARTY_COMMAND_RESULT: u16 = 0x07F;
pub const SMSG_PARTY_MEMBER_STATS: u16 = 0x07E;
pub const SMSG_PARTY_MEMBER_STATS_FULL: u16 = 0x2F2;
pub const SMSG_WHO: u16 = 0x063;
pub const SMSG_WHOIS: u16 = 0x065;
pub const SMSG_CONTACT_LIST: u16 = 0x067;
pub const SMSG_FRIEND_STATUS: u16 = 0x068;
pub const SMSG_CHANNEL_NOTIFY: u16 = 0x099;
pub const SMSG_CHANNEL_LIST: u16 = 0x09B;
pub const SMSG_GUILD_INFO: u16 = 0x088;
pub const SMSG_GUILD_ROSTER: u16 = 0x08A;
pub const SMSG_GUILD_EVENT: u16 = 0x092;
pub const SMSG_GUILD_COMMAND_RESULT: u16 = 0x093;
pub const SMSG_GUILD_INVITE: u16 = 0x083;
pub const SMSG_GUILD_DECLINE: u16 = 0x086;
pub const MSG_RAID_TARGET_UPDATE_SERVER: u16 = 0x321;
pub const MSG_RAID_READY_CHECK_SERVER: u16 = 0x322;
/// MSG_RAID_READY_CHECK_CONFIRM is 0x3AE (Opcodes.h:972); 0x323 is CMSG_LUA_USAGE.
pub const MSG_RAID_READY_CHECK_CONFIRM_SERVER: u16 = 0x3AE;

/// 12340 Dungeon Finder, battleground/arena, calendar, rune and vehicle wire (`Opcodes.h`;
/// layouts in `gameplay/wrath_systems.rs`). `MSG_PVP_LOG_DATA` is bidirectional, so its reply
/// arm gets a distinct `u16` name.
pub const CMSG_LFG_JOIN: u32 = 0x35C;
pub const CMSG_LFG_LEAVE: u32 = 0x35D;
/// 12340 Looking for Raid browser join/leave, distinct from Dungeon Finder above.
pub const CMSG_LFG_LFR_JOIN: u32 = 0x35E;
pub const CMSG_LFG_LFR_LEAVE: u32 = 0x35F;
pub const SMSG_UPDATE_LFG_LIST: u16 = 0x360;
pub const SMSG_LFG_PROPOSAL_UPDATE: u16 = 0x361;
pub const CMSG_LFG_PROPOSAL_RESULT: u32 = 0x362;
pub const SMSG_LFG_JOIN_RESULT: u16 = 0x364;
pub const SMSG_LFG_QUEUE_STATUS: u16 = 0x365;
pub const CMSG_SET_LFG_COMMENT: u32 = 0x366;
pub const SMSG_LFG_UPDATE_PLAYER: u16 = 0x367;
pub const SMSG_LFG_UPDATE_PARTY: u16 = 0x368;
pub const CMSG_LFG_SET_ROLES: u32 = 0x36A;
pub const CMSG_LFG_SET_BOOT_VOTE: u32 = 0x36C;
pub const CMSG_LFG_PLAYER_LOCK_INFO_REQUEST: u32 = 0x36E;
pub const SMSG_LFG_PLAYER_INFO: u16 = 0x36F;
pub const CMSG_LFG_PARTY_LOCK_INFO_REQUEST: u32 = 0x371;
pub const SMSG_LFG_PARTY_INFO: u16 = 0x372;
pub const SMSG_LFG_PLAYER_REWARD: u16 = 0x1FF;
pub const SMSG_BATTLEFIELD_LIST: u16 = 0x23D;
pub const SMSG_BATTLEFIELD_STATUS: u16 = 0x2D4;
pub const CMSG_BATTLEFIELD_PORT: u32 = 0x2D5;
pub const MSG_PVP_LOG_DATA_SERVER: u16 = 0x2E0;
pub const CMSG_BATTLEMASTER_JOIN: u32 = 0x2EE;
pub const CMSG_BATTLEMASTER_JOIN_ARENA: u32 = 0x358;
pub const CMSG_CALENDAR_GET_CALENDAR: u32 = 0x429;
pub const CMSG_CALENDAR_GET_EVENT: u32 = 0x42A;
pub const CMSG_CALENDAR_EVENT_RSVP: u32 = 0x432;
pub const SMSG_CALENDAR_SEND_CALENDAR: u16 = 0x436;
pub const SMSG_CALENDAR_COMMAND_RESULT: u16 = 0x43D;
pub const CMSG_DISMISS_CONTROLLED_VEHICLE: u32 = 0x46D;
pub const CMSG_REQUEST_VEHICLE_EXIT: u32 = 0x476;
pub const CMSG_REQUEST_VEHICLE_PREV_SEAT: u32 = 0x477;
pub const CMSG_REQUEST_VEHICLE_NEXT_SEAT: u32 = 0x478;
pub const CMSG_REQUEST_VEHICLE_SWITCH_SEAT: u32 = 0x479;
pub const SMSG_UPDATE_COMBO_POINTS: u16 = 0x39D;
pub const SMSG_TOTEM_CREATED: u16 = 0x3C4;
pub const CMSG_TOTEM_DESTROYED: u32 = 0x414;
pub const SMSG_CONVERT_RUNE: u16 = 0x486;
pub const SMSG_RESYNC_RUNES: u16 = 0x487;
pub const SMSG_ADD_RUNE_POWER: u16 = 0x488;
pub const CMSG_CALENDAR_EVENT_SIGNUP: u32 = 0x4BA;

// The rest of the mover-control family 12340 registers (`Unit_C.cpp` `0x00732450`
// `Packet_MoveMode`, `0x00741C30` `Packet_SplineMoveEffect`, `0x00741BC0`
// `Packet_SplineSpeedChange`), values from the local `Opcodes.h`.
pub const SMSG_COMPRESSED_MOVES: u16 = 0x2FB;
pub const SMSG_SPLINE_MOVE_ROOT: u16 = 0x31A;
pub const SMSG_MOVE_SET_CAN_FLY: u16 = 0x343;
pub const SMSG_MOVE_UNSET_CAN_FLY: u16 = 0x344;
pub const CMSG_MOVE_SET_CAN_FLY_ACK: u16 = 0x345;
pub const CMSG_MOVE_SET_FLY: u16 = 0x346;
pub const SMSG_FORCE_FLIGHT_SPEED_CHANGE: u16 = 0x381;
pub const CMSG_FORCE_FLIGHT_SPEED_CHANGE_ACK: u16 = 0x382;
pub const SMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE: u16 = 0x383;
pub const CMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE_ACK: u16 = 0x384;
pub const SMSG_SPLINE_SET_FLIGHT_SPEED: u16 = 0x385;
pub const SMSG_SPLINE_SET_FLIGHT_BACK_SPEED: u16 = 0x386;
pub const SMSG_SPLINE_MOVE_SET_FLYING: u16 = 0x422;
pub const SMSG_SPLINE_MOVE_UNSET_FLYING: u16 = 0x423;
pub const SMSG_FORCE_PITCH_RATE_CHANGE: u16 = 0x45C;
pub const CMSG_FORCE_PITCH_RATE_CHANGE_ACK: u16 = 0x45D;
pub const SMSG_SPLINE_SET_PITCH_RATE: u16 = 0x45E;
pub const SMSG_MOVE_GRAVITY_DISABLE: u16 = 0x4CE;
pub const SMSG_MOVE_GRAVITY_ENABLE: u16 = 0x4D0;
pub const SMSG_SPLINE_MOVE_GRAVITY_DISABLE: u16 = 0x4D3;
pub const SMSG_SPLINE_MOVE_GRAVITY_ENABLE: u16 = 0x4D4;

/// Equipment manager (`WoW/Source/Net/Types.h:319-1246`; AzerothCore `Opcodes.h:341-1268` names
/// them `SMSG_EQUIPMENT_SET_SAVED`, `CMSG_DELETEEQUIPMENT_SET`, `SMSG_EQUIPMENT_SET_LIST`,
/// `CMSG_EQUIPMENT_SET_SAVE` and `SMSG_EQUIPMENT_SET_USE_RESULT`). Bodies:
/// [`crate::gameplay::equipment_set`].
pub const SMSG_EQUIPMENT_SET_ID: u16 = 0x137;
pub const CMSG_EQUIPMENT_SET_DELETE: u32 = 0x13E;
pub const SMSG_LOAD_EQUIPMENT_SET: u16 = 0x4BC;
pub const CMSG_SAVE_EQUIPMENT_SET: u32 = 0x4BD;
pub const CMSG_EQUIPMENT_SET_USE: u32 = 0x4D5;
pub const SMSG_USE_EQUIPMENT_SET_RESULT: u16 = 0x4D6;

/// The speed relays an observer receives when a mover acks a forced change
/// (`HandleForceSpeedChangeAck`'s `ACK_RESPONSE` column, `Unit.h:650-661`).
pub const MSG_MOVE_SET_RUN_SPEED: u16 = 0x0CD;
pub const MSG_MOVE_SET_RUN_BACK_SPEED: u16 = 0x0CF;
pub const MSG_MOVE_SET_WALK_SPEED: u16 = 0x0D1;
pub const MSG_MOVE_SET_SWIM_SPEED: u16 = 0x0D3;
pub const MSG_MOVE_SET_SWIM_BACK_SPEED: u16 = 0x0D5;
pub const MSG_MOVE_SET_TURN_RATE: u16 = 0x0D8;
pub const MSG_MOVE_SET_FLIGHT_SPEED: u16 = 0x37E;
pub const MSG_MOVE_SET_FLIGHT_BACK_SPEED: u16 = 0x380;
pub const MSG_MOVE_SET_PITCH_RATE: u16 = 0x45B;

/// A mount's collision height for our mover (`Unit::Mount`/`Dismount`, `Unit.cpp:10749-10774`)
/// and its ack, which `HandleForceSpeedChangeAck` takes with a speed ack's body.
pub const SMSG_MOVE_SET_COLLISION_HGT: u16 = 0x516;
pub const CMSG_MOVE_SET_COLLISION_HGT_ACK: u16 = 0x517;

/// The RustWrath channel (S02-01): our own pair past the 3.3.5a table, server -> client and
/// client -> server. The server only sends the first to a session that said HELLO, so a stock
/// client never sees it; `Server/Protocol/RWChannel.h` owns the body format.
pub const SMSG_RW_MESSAGE: u16 = 0x51F;
pub const CMSG_RW_MESSAGE: u32 = 0x520;

/// `Unit::SendClearTarget` (`Unit.cpp:16457`): a unit leaving its observers' selection
/// (Vanish, a vehicle boarding).
pub const SMSG_BREAK_TARGET: u16 = 0x152;

/// `Unit::SendSpellOrDamageImmune` (`Unit.cpp:7070`): caster, target, spell, debug flag.
pub const SMSG_SPELLORDAMAGE_IMMUNE: u16 = 0x263;
/// `Unit::SendProcResist` (`Unit.cpp:7060`), the same body.
pub const SMSG_PROCRESIST: u16 = 0x260;

/// Achievement packets (`Opcodes.h`; `AchievementMgr.cpp`).
pub const SMSG_ACHIEVEMENT_EARNED: u16 = 0x468;
pub const CMSG_QUERY_INSPECT_ACHIEVEMENTS: u32 = 0x46B;
pub const SMSG_CRITERIA_UPDATE: u16 = 0x46A;
pub const SMSG_RESPOND_INSPECT_ACHIEVEMENTS: u16 = 0x46C;
pub const SMSG_ALL_ACHIEVEMENT_DATA: u16 = 0x47D;
pub const SMSG_CRITERIA_DELETED: u16 = 0x49E;
pub const SMSG_ACHIEVEMENT_DELETED: u16 = 0x49F;
/// `AchievementMgr::CompletedAchievement` (`AchievementMgr.cpp:723-751`): a realm-first broadcast.
pub const SMSG_SERVER_FIRST_ACHIEVEMENT: u16 = 0x498; // Opcodes.h:1206

/// Dungeon finder messages beyond the join/queue/proposal set above (`LFGHandler.cpp:390-616`,
/// `LFGMgr.cpp:1050-1433`).
pub const SMSG_LFG_TELEPORT_DENIED: u16 = 0x200; // Opcodes.h:542
/// The LFD frame's Teleport button: one byte, 1 to leave the dungeon.
pub const CMSG_LFG_TELEPORT: u32 = 0x370; // Opcodes.h:920
pub const SMSG_LFG_ROLE_CHECK_UPDATE: u16 = 0x363; // Opcodes.h:897
pub const SMSG_LFG_BOOT_PROPOSAL_UPDATE: u16 = 0x36D; // Opcodes.h:907

/// Threat lists (`ThreatManager.cpp:861-895`). Bodies: [`crate::gameplay::threat`].
pub const SMSG_HIGHEST_THREAT_UPDATE: u16 = 0x482; // Opcodes.h:1184
pub const SMSG_THREAT_UPDATE: u16 = 0x483; // Opcodes.h:1185
pub const SMSG_THREAT_REMOVE: u16 = 0x484; // Opcodes.h:1186
pub const SMSG_THREAT_CLEAR: u16 = 0x485; // Opcodes.h:1187

/// Arena teams (`ArenaTeam.cpp:441-605`, `ArenaTeamHandler.cpp:160-163`, `:406-414`). Bodies:
/// [`crate::gameplay::arena_team`].
pub const SMSG_ARENA_TEAM_COMMAND_RESULT: u16 = 0x349; // Opcodes.h:871
pub const SMSG_ARENA_TEAM_QUERY_RESPONSE: u16 = 0x34C; // Opcodes.h:874
pub const SMSG_ARENA_TEAM_ROSTER: u16 = 0x34E; // Opcodes.h:876
pub const SMSG_ARENA_TEAM_INVITE: u16 = 0x350; // Opcodes.h:878
pub const SMSG_ARENA_TEAM_EVENT: u16 = 0x357; // Opcodes.h:885
pub const SMSG_ARENA_TEAM_STATS: u16 = 0x35B; // Opcodes.h:889

/// Arena team outbound commands (`ArenaTeamHandler.cpp:64-380`, `Player_C.cpp:0x6d4840`).
/// Bodies: [`crate::gameplay::arena_team`].
pub const CMSG_ARENA_TEAM_ROSTER: u32 = 0x34D; // Opcodes.h:875
pub const CMSG_ARENA_TEAM_INVITE: u32 = 0x34F; // Opcodes.h:877
pub const CMSG_ARENA_TEAM_ACCEPT: u32 = 0x351; // Opcodes.h:879
pub const CMSG_ARENA_TEAM_DECLINE: u32 = 0x352; // Opcodes.h:880
pub const CMSG_ARENA_TEAM_LEAVE: u32 = 0x353; // Opcodes.h:881
pub const CMSG_ARENA_TEAM_REMOVE: u32 = 0x354; // Opcodes.h:882
pub const CMSG_ARENA_TEAM_DISBAND: u32 = 0x355; // Opcodes.h:883
pub const CMSG_ARENA_TEAM_LEADER: u32 = 0x356; // Opcodes.h:884

/// Guild bank, permission and event-log replies (`GuildPackets.cpp:144-432`). The `MSG_*` ones
/// are bidirectional, so their reply arms get distinct `u16` names. Bodies:
/// [`crate::gameplay::guild_bank`].
pub const CMSG_GUILD_BANKER_ACTIVATE: u32 = 0x3E6; // Opcodes.h:1028
pub const CMSG_GUILD_BANK_QUERY_TAB: u32 = 0x3E7; // Opcodes.h:1029
pub const SMSG_GUILD_BANK_LIST: u16 = 0x3E8; // Opcodes.h:1030
pub const MSG_GUILD_BANK_LOG_QUERY_SERVER: u16 = 0x3EE; // Opcodes.h:1036
pub const MSG_GUILD_PERMISSIONS_SERVER: u16 = 0x3FD; // Opcodes.h:1051
pub const MSG_GUILD_BANK_MONEY_WITHDRAWN_SERVER: u16 = 0x3FE; // Opcodes.h:1052
pub const MSG_GUILD_EVENT_LOG_QUERY_SERVER: u16 = 0x3FF; // Opcodes.h:1053
pub const MSG_QUERY_GUILD_BANK_TEXT_SERVER: u16 = 0x40A; // Opcodes.h:1064
/// The officer's tab text answer; the client's `CGGuildBankInfo::SetGuildBankText` sends
/// `u8 tab, cstring text` (0x40B in the client's own table, `GuildBankFrame.cpp:667`).
pub const CMSG_SET_GUILD_BANK_TEXT: u32 = 0x40B; // Opcodes.h:1065

/// Calendar event messages beyond the list and command result above (`CalendarMgr.cpp:503-685`,
/// `CalendarHandler.cpp:765-774`). Bodies: [`crate::gameplay::calendar`].
pub const SMSG_CALENDAR_SEND_EVENT: u16 = 0x437; // Opcodes.h:1109
pub const SMSG_CALENDAR_FILTER_GUILD: u16 = 0x438; // Opcodes.h:1110
pub const SMSG_CALENDAR_ARENA_TEAM: u16 = 0x439; // Opcodes.h:1111
pub const SMSG_CALENDAR_EVENT_INVITE: u16 = 0x43A; // Opcodes.h:1112
pub const SMSG_CALENDAR_EVENT_INVITE_REMOVED: u16 = 0x43B; // Opcodes.h:1113
pub const SMSG_CALENDAR_EVENT_STATUS: u16 = 0x43C; // Opcodes.h:1114
pub const SMSG_CALENDAR_EVENT_INVITE_ALERT: u16 = 0x440; // Opcodes.h:1118
pub const SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT: u16 = 0x441; // Opcodes.h:1119
pub const SMSG_CALENDAR_EVENT_REMOVED_ALERT: u16 = 0x443; // Opcodes.h:1121
pub const SMSG_CALENDAR_EVENT_UPDATED_ALERT: u16 = 0x444; // Opcodes.h:1122
pub const SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT: u16 = 0x445; // Opcodes.h:1123
pub const SMSG_CALENDAR_SEND_NUM_PENDING: u16 = 0x448; // Opcodes.h:1126
pub const SMSG_CALENDAR_CLEAR_PENDING_ACTION: u16 = 0x4BB;

/// Instance binds, resets and the boss frame. Bodies: [`crate::gameplay::instance`].
pub const SMSG_INSTANCE_LOCK_WARNING_QUERY: u16 = 0x147; // Opcodes.h:357
/// The bind warning's answer: one `u8`, accept (`Script_RespondInstanceLock`,
/// `ScriptEvents_Scripts.cpp:4217`; AzerothCore `InstanceLockResponse::Read`,
/// `InstancePackets.cpp:70`).
pub const CMSG_INSTANCE_LOCK_RESPONSE: u32 = 0x13F; // Opcodes.h:349
/// A raid lockout's countdown, welcome or expiry. 12340 adds a difficulty word and the welcome's
/// two lock bytes to the 1.12 body, so the shared 1.12 decoder must not read it.
pub const SMSG_RAID_INSTANCE_MESSAGE: u16 = 0x2FA; // Opcodes.h:792
/// The saved raid list, `RequestRaidInfo`'s answer. 12340 rows are 22 bytes where 1.12's are 12,
/// so the shared 1.12 decoder must not read it either.
pub const SMSG_RAID_INSTANCE_INFO: u16 = 0x2CC; // Opcodes.h:746
/// `SetSavedInstanceExtend(index, extend)`: `u32 map, u32 difficulty, u8 extend`
/// (`ChatFrame_Scripts.cpp:2391-2395`; AzerothCore `HandleSetSavedInstanceExtend`,
/// `CalendarHandler.cpp:776`).
pub const CMSG_SET_SAVED_INSTANCE_EXTEND: u32 = 0x292; // Opcodes.h:688
pub const SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT: u16 = 0x214; // Opcodes.h:562
pub const SMSG_RAID_GROUP_ONLY: u16 = 0x286; // Opcodes.h:676
pub const SMSG_INSTANCE_SAVE_CREATED: u16 = 0x2CB; // Opcodes.h:745
pub const SMSG_INSTANCE_RESET: u16 = 0x31E; // Opcodes.h:828
pub const SMSG_INSTANCE_RESET_FAILED: u16 = 0x31F; // Opcodes.h:829
pub const SMSG_UPDATE_LAST_INSTANCE: u16 = 0x320; // Opcodes.h:830
pub const SMSG_UPDATE_INSTANCE_OWNERSHIP: u16 = 0x32B; // Opcodes.h:841

/// Barber shop (`GameObject.cpp:2031`, `CharacterHandler.cpp:1525-1559`). Bodies:
/// [`crate::gameplay::barber`].
/// The barber chair's answer; `u32` like every other `CMSG` here, which is what
/// `wrath_tap_commands`' `Option<(u32, Vec<u8>)>` requires.
pub const CMSG_ALTER_APPEARANCE: u32 = 0x426; // Opcodes.h:1092
pub const SMSG_ENABLE_BARBER_SHOP: u16 = 0x427; // Opcodes.h:1093
pub const SMSG_BARBER_SHOP_RESULT: u16 = 0x428; // Opcodes.h:1094

/// Item refunds (`Player.cpp:15658-15774`). Bodies: [`crate::gameplay::item_refund`]. The client
/// never sends `CMSG_ITEM_REFUND_INFO` (0x4B3): the server pushes the receipt when it stores a
/// refundable purchase (`PlayerStorage.cpp:3819`). The 12340 binary calls 0x4B4
/// `CMSG_ITEM_PURCHASE_REFUND` (`ContainerFrame_Scripts.cpp:1139`).
pub const SMSG_ITEM_REFUND_INFO_RESPONSE: u16 = 0x4B2; // Opcodes.h:1232
pub const CMSG_ITEM_REFUND: u32 = 0x4B4; // Opcodes.h:1234
pub const SMSG_ITEM_REFUND_RESULT: u16 = 0x4B5; // Opcodes.h:1235

/// The world PvP battlefield manager, Wintergrasp in 3.3.5a (`BattlefieldHandler.cpp:31-86`).
/// AzerothCore never writes `SMSG_BATTLEFIELD_MGR_EJECT_PENDING` or `_STATE_CHANGE`; their
/// decoders follow the client's handlers anyway. Bodies: [`crate::gameplay::battlefield_mgr`].
pub const SMSG_BATTLEFIELD_MGR_ENTRY_INVITE: u16 = 0x4DE; // Opcodes.h:1276
pub const CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE: u32 = 0x4DF; // Opcodes.h:1277
pub const SMSG_BATTLEFIELD_MGR_ENTERED: u16 = 0x4E0; // Opcodes.h:1278
pub const SMSG_BATTLEFIELD_MGR_QUEUE_INVITE: u16 = 0x4E1; // Opcodes.h:1279
pub const CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE: u32 = 0x4E2; // Opcodes.h:1280
/// AzerothCore answers this with `Handle_NULL` (`STATUS_NEVER`, `Opcodes.cpp:0x4E3`): the client
/// still sends it.
pub const CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST: u32 = 0x4E3; // Opcodes.h:1281
pub const SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE: u16 = 0x4E4; // Opcodes.h:1282
pub const SMSG_BATTLEFIELD_MGR_EJECT_PENDING: u16 = 0x4E5; // Opcodes.h:1283
pub const SMSG_BATTLEFIELD_MGR_EJECTED: u16 = 0x4E6; // Opcodes.h:1284
pub const CMSG_BATTLEFIELD_MGR_EXIT_REQUEST: u32 = 0x4E7; // Opcodes.h:1285
pub const SMSG_BATTLEFIELD_MGR_STATE_CHANGE: u16 = 0x4E8; // Opcodes.h:1286

/// Ticket 04 pass 2 (`docs/baseline/opcode-ledger-v0.md` §5): the login-burst and movement
/// messages that had no probed wire id. Values are the local AC `Opcodes.h` lines in the
/// comments. Only `SMSG_INSTANCE_DIFFICULTY` has a decoder today
/// (`crate::gameplay::wrath_systems::read_instance_difficulty`); the rest are pinned here so a
/// later decode or a capture check cannot pick a neighbouring id. `SMSG_FEATURE_SYSTEM_STATUS`,
/// `SMSG_LEARNED_DANCE_MOVES` and `SMSG_SEND_UNLEARN_SPELLS` arrive in the login burst and are
/// safe to ignore until decoded; the two `CMSG_MOVE_*` probes are server-bound and are not sent
/// by this client yet.
pub const SMSG_FEATURE_SYSTEM_STATUS: u16 = 0x3C9; // Opcodes.h:999
pub const SMSG_SEND_UNLEARN_SPELLS: u16 = 0x41E; // Opcodes.h:1084
pub const SMSG_LEARNED_DANCE_MOVES: u16 = 0x455; // Opcodes.h:1139
pub const CMSG_MOVE_FALL_RESET: u32 = 0x2CA; // Opcodes.h:744
pub const CMSG_MOVE_CHNG_TRANSPORT: u32 = 0x38D; // Opcodes.h:939
/// The `MSG_` member of the collision-height pair; the server sends `SMSG_MOVE_SET_COLLISION_HGT`
/// (0x516) and the answer is `CMSG_MOVE_SET_COLLISION_HGT_ACK` (0x517).
pub const MSG_MOVE_SET_COLLISION_HGT: u32 = 0x518; // Opcodes.h:1334

#[cfg(test)]
mod tests {
    use super::*;

    /// Values taken from the local `Opcodes.h` table, line by line. These four blocks were
    /// once filled with the neighbouring 0x13A-0x13D and `MSG_*` entries: the collisions made
    /// an AI reaction share a value with the turn-rate order and sent spline/time-skip/list
    /// requests under another message's opcode.
    #[test]
    fn speed_ack_and_server_opcodes_match_the_azerothcore_table() {
        assert_eq!(SMSG_FORCE_SWIM_BACK_SPEED_CHANGE, 0x2DC); // Opcodes.h:762
        assert_eq!(CMSG_FORCE_SWIM_BACK_SPEED_CHANGE_ACK, 0x2DD); // Opcodes.h:763
        assert_eq!(SMSG_FORCE_TURN_RATE_CHANGE, 0x2DE); // Opcodes.h:764
        assert_eq!(CMSG_FORCE_TURN_RATE_CHANGE_ACK, 0x2DF); // Opcodes.h:765
        assert_eq!(CMSG_MOVE_SPLINE_DONE, 0x2C9); // Opcodes.h:743
        assert_eq!(CMSG_MOVE_TIME_SKIPPED, 0x2CE); // Opcodes.h:748
        assert_eq!(CMSG_BATTLEFIELD_LIST, 0x23C); // Opcodes.h:602
        assert_eq!(MSG_RAID_READY_CHECK_CONFIRM_SERVER, 0x3AE); // Opcodes.h:972
        assert_eq!(SMSG_UPDATE_COMBO_POINTS, 0x39D); // Opcodes.h:955
        assert_eq!(SMSG_TOTEM_CREATED, 0x3C4); // Opcodes.h:994
        assert_eq!(CMSG_TOTEM_DESTROYED, 0x414); // Opcodes.h:1084

        // The neighbours the block previously collided with.
        assert_ne!(SMSG_FORCE_SWIM_BACK_SPEED_CHANGE, MSG_CHANNEL_UPDATE);
        assert_ne!(SMSG_FORCE_TURN_RATE_CHANGE, SMSG_AI_REACTION);
        assert_ne!(
            u32::from(CMSG_FORCE_TURN_RATE_CHANGE_ACK),
            CMSG_SET_SELECTION
        );
        assert_ne!(
            u32::from(CMSG_MOVE_SPLINE_DONE),
            MSG_BATTLEGROUND_PLAYER_POSITIONS
        );
        assert_ne!(CMSG_MOVE_TIME_SKIPPED, MSG_MOVE_TIME_SKIPPED);
    }

    /// Arena team outbound ids from the local `Opcodes.h` table (`0x34D`-`0x356`), pinned so a
    /// later writer cannot drift onto the neighbouring `SMSG_*` or LFG ids.
    #[test]
    fn arena_team_opcodes_match_the_azerothcore_table() {
        assert_eq!(CMSG_ARENA_TEAM_ROSTER, 0x34D); // Opcodes.h:875
        assert_eq!(CMSG_ARENA_TEAM_INVITE, 0x34F); // Opcodes.h:877
        assert_eq!(CMSG_ARENA_TEAM_ACCEPT, 0x351); // Opcodes.h:879
        assert_eq!(CMSG_ARENA_TEAM_DECLINE, 0x352); // Opcodes.h:880
        assert_eq!(CMSG_ARENA_TEAM_LEAVE, 0x353); // Opcodes.h:881
        assert_eq!(CMSG_ARENA_TEAM_REMOVE, 0x354); // Opcodes.h:882
        assert_eq!(CMSG_ARENA_TEAM_DISBAND, 0x355); // Opcodes.h:883
        assert_eq!(CMSG_ARENA_TEAM_LEADER, 0x356); // Opcodes.h:884
    }

    /// Ticket 04 pass 2: the messages the pass-1 ledger left unprobed. Values are `Opcodes.h`
    /// lines in the local AC tree; `SMSG_INSTANCE_DIFFICULTY` is the one with a decoder
    /// (`read_instance_difficulty`), the others are pinned so a later decode cannot drift onto a
    /// neighbouring id.
    #[test]
    fn pass2_opcode_probes_match_the_azerothcore_table() {
        assert_eq!(SMSG_INSTANCE_DIFFICULTY, 0x33B); // Opcodes.h:857
        assert_eq!(CMSG_MOVE_FALL_RESET, 0x2CA); // Opcodes.h:744
        assert_eq!(CMSG_MOVE_TIME_SKIPPED, 0x2CE); // Opcodes.h:748
        assert_eq!(CMSG_MOVE_NOT_ACTIVE_MOVER, 0x2D1); // Opcodes.h:751
        assert_eq!(CMSG_MOVE_CHNG_TRANSPORT, 0x38D); // Opcodes.h:939
        assert_eq!(SMSG_FEATURE_SYSTEM_STATUS, 0x3C9); // Opcodes.h:999
        assert_eq!(SMSG_SEND_UNLEARN_SPELLS, 0x41E); // Opcodes.h:1084
        assert_eq!(SMSG_LEARNED_DANCE_MOVES, 0x455); // Opcodes.h:1139
        assert_eq!(SMSG_MOVE_SET_COLLISION_HGT, 0x516); // Opcodes.h:1332
        assert_eq!(CMSG_MOVE_SET_COLLISION_HGT_ACK, 0x517); // Opcodes.h:1333
        assert_eq!(MSG_MOVE_SET_COLLISION_HGT, 0x518); // Opcodes.h:1334

        // The ids these blocks sit beside: a probe must not share one with a neighbour.
        assert_ne!(
            u32::from(SMSG_FEATURE_SYSTEM_STATUS),
            MSG_MOVE_SET_COLLISION_HGT
        );
        assert_ne!(
            u32::from(SMSG_LEARNED_DANCE_MOVES),
            CMSG_MOVE_CHNG_TRANSPORT
        );
        assert_ne!(
            u32::from(SMSG_INSTANCE_DIFFICULTY),
            u32::from(SMSG_MOVE_SET_COLLISION_HGT)
        );
    }
}
