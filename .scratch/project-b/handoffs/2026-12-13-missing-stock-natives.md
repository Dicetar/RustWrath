# Natives the stock interface calls and the client lacked

Status: done, landed on main as edaded761; nothing checked in game
Verification: CI 49147937174: compiles; tests pass
Owner: Claude (stock natives session), 2026-12-13
Branch: fix/missing-stock-natives, landed on main
Issue: none (follows 2026-12-13-micro-menu-issecurevariable.md)
Next: play the paths under "Try in game"; the three features under "Left out" that are work of their own
Reference: wowdecomp-reference, pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a

## The check

`scripts/stock-natives.py <mpqx.exe> <Data dir>` reads the FrameXML and the Blizzard addons of the
install, load-on-demand ones included, and lists each global they call that no stock Lua defines,
with the first call's place. Only that list is committed
(`crates/benilla-ui/src/script/tests/wrath_stock_natives.tsv`, 1725 names); `--check` compares it.

The test `every_native_the_stock_interface_calls_is_defined_or_left_out_for_a_reason` builds the
3.3.5a VM and looks every name up. A name that is neither defined nor on `LEFT_OUT` fails it, and so
does a listed name that has become defined. 364 names were missing before this task, 262 are left
out now.

Of the 229 names in the earlier note, four are Lua functions of the stock files and never were
natives: AchievementFrameAchievements_ForceUpdate, ArenaEnemyBackground_SetOpacity,
FrameStackTooltip_Toggle and UpdateArenaEnemyBackground.

## Added

Each is in the owner of its area under `crates/benilla-ui/src/script/`; its comment holds the
reference address.

- party: InviteUnit, UninviteUnit, PromoteToLeader, GetRealNumPartyMembers, GetRealNumRaidMembers,
  UnitIsRaidOfficer, UnitInRange, Get/Set/ClearPartyAssignment, CanChangePlayerDifficulty
- guild: GuildInvite, GuildUninvite, GuildPromote, GuildDemote, GuildSetLeader, CanEditGuildEvent,
  UnitIsInMyGuild; guild bank money both ways, BuyGuildBankTab, AutoStoreGuildBankItem
- character: GetManaRegen, GetMaxCombatRatingBonus, GetSpellCritChanceFromIntellect,
  GetUnitManaRegenRateFromSpirit, GetPetSpellBonusDamage, SetCurrentTitle,
  GetInventoryItemDurability, IsEquippedItem, IsDressableItem
- items and quests: PickupItem, EquipItemByName, UseItemByName, SpellTargetItem, CancelItemTempEnchantment; the
  quest item button (cooldown, range, use), quest spell links, GetQuestResetTime, quest item drops
- spells and pet: CastSpellByID, IsCurrentSpell, Enable/DisableSpellAutocast, CancelShapeshiftForm,
  GetPetActionSlotUsable, PetCanBeDismissed
- targeting: TargetNearestEnemyPlayer, TargetNearestFriendPlayer, TargetLastFriend, StartAttack
- vehicles and PvP: UnitControllingVehicle, UnitUsingVehicle, UnitVehicleSkin, VehicleCameraZoom*,
  Dismount, SetPVP, GetPVPDesired, ReportPlayerIsPVPAFK, HearthAndResurrectFromArea,
  IsSubZonePVPPOI, CanQueueForWintergrasp, SortBGList, RequestBattlegroundInstanceInfo, the score
  board's and the arena roster's sorting, IsInArenaTeam
- chat and social: JoinPermanentChannel, the chat windows' saved place and their reset,
  SetChatColorNameByClass, GetAutoCompleteResults, SendSystemMessage, AddOrRemoveFriend
- the rest: mail senders and the spam report, CancelSummon, SetOverrideBinding, the tutorial
  history, macro item icons, trainer and recipe links, achievement chains, GetCoinText, strlenutf8

Verbs whose whole effect is one message file it in `wrath_outbox.rs`; the app's `wrath_outbox.rs`
sends it after the UI tick and pushes the few facts that natives only report. The raid roster's
flag byte now also carries the main tank and main assist bits, so the subgroup is read under
0x07, not 0x7f.

## Narrower than the reference

- Not kept through a relog: a chat window's saved place and size, and colouring names by class. The
  chat cache writes the 1.12 record, which has no such fields.
- GetAutoCompleteResults offers friends, the guild and the group; not players only spoken to.
- GetLatestThreeSenders names players; a shop's or a creature's mail adds no name.
- In a battleground GetRealNum* answer the group shown: SMSG_REAL_GROUP_UPDATE is not read.
- UseItemByName and CastSpellByID act on ourselves or the target; another unit argument is refused.
- StartAttack on a unit that is not the target selects it first.
- Another player's vehicle shows only while they steer it; UnitVehicleSkin knows only our seat.
- PetCanBeDismissed always answers 1 (SummonProperties.dbc is not loaded).
- IsDressableItem answers nil for a recipe. SpellTargetItem searches the bags, not worn items.
- The tutorial history pages by number: the order tutorials were completed in is not stored.
- The score board's damage and healing columns leave the order to the next one: the rows do not
  carry the totals.
- CanChangePlayerDifficulty never reports the cooldown.
- A friend's note given to AddOrRemoveFriend is dropped.

## Try in game

After patching, `/reload`. The targeting names and the quest drops change stored layouts, so those
need a client restart.

- `/invite`, the party menu's Promote, Uninvite and Main Tank; `/ginvite`, `/gkick`
- the character page for a mana class, and the title list
- `/equip`, `/use` and `/cast` by name, `/cancelform`, `/dismount`, `/startattack`, the watch
  frame's quest item button
- the PvP menu's flag, the battleground list, a score board header
- an inbox with new mail, the tutorial window's arrows, guild bank deposit and withdraw

## Left out

### Battle.net

Battle.net: 12340's account friends and conversations. The server has no such service.

BNAcceptFriendInvite, BNConnected, BNCreateConversation, BNDeclineFriendInvite, BNGetBlockedInfo,
BNGetBlockedToonInfo, BNGetConversationInfo, BNGetConversationMemberInfo, BNGetCustomMessageTable,
BNGetFOFInfo, BNGetFriendInfo, BNGetFriendInfoByID, BNGetFriendInviteInfo, BNGetFriendToonInfo,
BNGetInfo, BNGetMatureLanguageFilter, BNGetNumConversationMembers, BNGetNumFOF,
BNGetNumFriendToons, BNGetSelectedBlock, BNGetSelectedFriend, BNGetSelectedToonBlock,
BNGetToonInfo, BNInviteToConversation, BNIsFriend, BNIsSelf, BNIsToonBlocked, BNLeaveConversation,
BNListConversation, BNRemoveFriend, BNReportPlayer, BNRequestFOFInfo, BNSendConversationMessage,
BNSendFriendInvite, BNSendFriendInviteByID, BNSendWhisper, BNSetAFK, BNSetBlocked,
BNSetCustomMessage, BNSetDND, BNSetFriendNote, BNSetMatureLanguageFilter, BNSetSelectedBlock,
BNSetSelectedFriend, BNSetSelectedToonBlock, BNSetToonBlocked, GetAutoCompletePresenceID.

### The knowledge base of the help window

The knowledge base of the help window. The server answers none of its queries.

KBArticle_BeginLoading, KBArticle_GetData, KBQuery_BeginLoading, KBQuery_GetArticleHeaderCount,
KBQuery_GetTotalArticleCount, KBSetup_BeginLoading, KBSetup_GetArticleHeaderCount,
KBSetup_GetCategoryCount, KBSetup_GetCategoryData, KBSetup_GetSubCategoryCount,
KBSetup_GetSubCategoryData, KBSetup_GetTotalArticleCount, KBSetup_IsLoaded, KBSystem_GetMOTD,
KBSystem_GetServerNotice.

### Voice chat and its mute lists

Voice chat and its mute lists. The client has no voice.

AddMute, AddOrDelMute, ChannelSilenceVoice, ChannelUnSilenceVoice, DelMute, GetMuteName,
GetMuteStatus, GetNumMutes, GetSelectedMute, GetVoiceCurrentSessionID, IsMuted, IsSilenced,
SetActiveVoiceChannel, SetActiveVoiceChannelBySessionID, SetSelectedMute,
Sound_ChatSystem_GetInputDriverNameByIndex, Sound_ChatSystem_GetOutputDriverNameByIndex,
UnitIsSilenced, VoiceChat_GetCurrentMicrophoneSignalLevel, VoiceChat_IsPlayingLoopbackSound,
VoiceChat_IsRecordingLoopbackSound, VoiceChat_StopPlayingLoopbackSound,
VoiceEnumerateCaptureDevices, VoiceEnumerateOutputDevices, VoiceIsDisabledByClient,
VoiceSelectCaptureDevice, VoiceSelectOutputDevice.

### Movie recording and the music player keys

Movie recording and the music player keys: the Mac client's alone.

MovieRecording_Cancel, MovieRecording_DataRate, MovieRecording_DeleteMovie,
MovieRecording_GetAspectRatio, MovieRecording_GetMovieFullPath, MovieRecording_GetProgress,
MovieRecording_GetViewportWidth, MovieRecording_IsCodecSupported, MovieRecording_IsCompressing,
MovieRecording_IsCursorRecordingSupported, MovieRecording_IsRecording, MovieRecording_IsSupported,
MovieRecording_MaxLength, MovieRecording_QueueMovieToCompress,
MovieRecording_SearchUncompressedMovie, MovieRecording_Toggle, MovieRecording_ToggleGUI,
MusicPlayer_BackTrack, MusicPlayer_NextTrack, MusicPlayer_PlayPause, MusicPlayer_VolumeDown,
MusicPlayer_VolumeUp.

### Creating, editing and answering calendar events

Creating, editing and answering calendar events. The calendar reads its events only; a feature of
its own.

CalendarAddEvent, CalendarCanAddEvent, CalendarCanSendInvite, CalendarContextEventCanComplain,
CalendarContextEventCanEdit, CalendarContextEventClipboard, CalendarContextEventComplain,
CalendarContextEventCopy, CalendarContextEventGetCalendarType, CalendarContextEventPaste,
CalendarContextEventRemove, CalendarContextEventSignUp, CalendarContextGetEventIndex,
CalendarContextInviteAvailable, CalendarContextInviteDecline, CalendarContextInviteRemove,
CalendarContextInviteTentative, CalendarContextSelectEvent, CalendarDefaultGuildFilter,
CalendarEventAvailable, CalendarEventCanEdit, CalendarEventClearAutoApprove,
CalendarEventClearLocked, CalendarEventClearModerator, CalendarEventDecline,
CalendarEventGetCalendarType, CalendarEventGetInviteSortCriterion, CalendarEventGetRepeatOptions,
CalendarEventGetSelectedInvite, CalendarEventGetStatusOptions, CalendarEventGetTextures,
CalendarEventGetTypes, CalendarEventHasPendingInvite, CalendarEventHaveSettingsChanged,
CalendarEventInvite, CalendarEventRemoveInvite, CalendarEventSelectInvite,
CalendarEventSetAutoApprove, CalendarEventSetDate, CalendarEventSetDescription,
CalendarEventSetLocked, CalendarEventSetModerator, CalendarEventSetRepeatOption,
CalendarEventSetTextureID, CalendarEventSetTime, CalendarEventSetTitle, CalendarEventSetType,
CalendarEventSortInvites, CalendarEventTentative, CalendarGetHolidayInfo,
CalendarGetMaxCreateDate, CalendarGetMinDate, CalendarGetRaidInfo, CalendarIsActionPending,
CalendarMassInviteArenaTeam, CalendarMassInviteGuild, CalendarNewEvent,
CalendarNewGuildAnnouncement, CalendarNewGuildEvent, CalendarRemoveEvent, CalendarUpdateEvent.

### The gem socketing window, with the refund and bind-on-trade warnings it ends

The gem socketing window, with the refund and bind-on-trade warnings it ends. A feature of its
own.

AcceptSockets, ClickSocketButton, CloseSocketInfo, EndBoundTradeable, EndRefund,
GetContainerItemGems, GetExistingSocketInfo, GetExistingSocketLink, GetInventoryItemGems,
GetNewSocketInfo, GetNewSocketLink, GetNumSockets, GetSocketItemBoundTradeable, GetSocketItemInfo,
GetSocketItemRefundable, GetSocketTypes, SocketInventoryItem.

### Moving guild bank items and editing rank and tab rights

Moving guild bank items and editing rank and tab rights: the cursor carries no guild bank item
yet. A feature of its own.

GetGuildBankWithdrawLimit, PickupGuildBankItem, PickupGuildBankMoney, SetGuildBankTabInfo,
SetGuildBankTabPermissions, SetGuildBankTabWithdraw, SetGuildBankWithdrawLimit,
SplitGuildBankItem.

### The channel window's member list

The channel window's member list. The channel roster is not kept.

CollapseChannelHeader, ExpandChannelHeader, GetChannelRosterInfo, GetNumChannelMembers,
IsDisplayChannelModerator, IsDisplayChannelOwner, SetSelectedDisplayChannel.

### Arena charter and guild charter vendors

Arena charter and guild charter vendors. The petition vendor's offer is not read.

BuyPetition, ClosePetitionVendor, GetPetitionItemInfo, HasFilledPetition, TurnInArenaPetition.

### Recruit-a-friend

Recruit-a-friend. The server links no accounts.

AcceptLevelGrant, CanGrantLevel, CanSummonFriend, DeclineLevelGrant, GrantLevel, SummonFriend.

### Reporting a chat line as spam needs the line's own id, which chat lines do not carry here

Reporting a chat line as spam needs the line's own id, which chat lines do not carry here.

CanComplainChat, ComplainChat.

### The game master's written answers and survey

The game master's written answers and survey. Their packets are not read.

GMReportLag, GMResponseNeedMoreHelp, GMResponseResolve, GMSurveyAnswer.

### Vehicle seats other than our own, and the aim of a vehicle's guns

Vehicle seats other than our own, and the aim of a vehicle's guns. Neither is tracked.

CanEjectPassengerFromSeat, EjectPassengerFromSeat, UnitVehicleSeatInfo, VehicleAimDecrement,
VehicleAimIncrement.

### Battleground and arena reads whose packets are parsed without these fields

Battleground and arena reads whose packets are parsed without these fields.

GetBattlefieldTeamInfo, GetBattlefieldVehicleInfo, GetHolidayBGHonorCurrencyBonuses,
GetInspectArenaTeamData.

### Pet family and creature modifier tables that are not loaded

Pet family and creature modifier tables that are not loaded.

GetPetTalentTree, GetUnitHealthModifier, GetUnitPowerModifier.

### Friend notes

Friend notes: the friend list here keeps none.

SetFriendNotes.

### Not needed to play

Not needed to play: a key bound to interact, an override binding to a spell, item or macro, a mail
lock prompt and a console line.

ConsoleAddMessage, DeclineInvite, InteractUnit, RespondMailLockSendItem, SetOverrideBindingItem,
SetOverrideBindingMacro, SetOverrideBindingSpell.

### Developer tools of the stock interface

Developer tools of the stock interface.

ClickLandmark, DetectWowMouse, GameMovieFinished, GetDebugZoneMap, GetMapDebugObjectInfo,
SetTaxiBenchmarkMode, TeleportToDebugObject, TogglePerformancePause.

### Called by the stock files, registered by no 12340 client

Called by the stock files, registered by no 12340 client.

AchievementMicroButton_Update, AddSendMailCOD, AddSendMailMoney, CalendarNewArenaTeamEvent,
CalendarViewEventFrame_OnUpdate, MultiCastSummonSpellButtonFlyoutButton_OnClick,
MultiCastSummonSpellButtonFlyoutButton_OnLeave, MutedList_Update, PickupSendMailCOD,
PickupSendMailMoney, ToggleCommentatorMode, VoiceChatButton_OnEvent,
WorldMapQuestPOIPulser_OnUpdate.
