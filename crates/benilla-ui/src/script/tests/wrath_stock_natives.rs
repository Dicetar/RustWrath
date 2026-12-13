//! Every native the stock 3.3.5a interface calls is defined in the Wrath VM, or is listed here with
//! the reason it is not.
//!
//! `wrath_stock_natives.tsv` holds the names: each global the FrameXML and the Blizzard addons of a
//! 12340 install call and no stock Lua file defines, with the first call's place. It is written by
//! `scripts/stock-natives.py`, which reads the install; the names alone are committed.

use super::common::wrath_script;

const STOCK_NATIVES: &str = include_str!("wrath_stock_natives.tsv");

/// The names left out on purpose, by reason. A name that gains its native leaves this list: the
/// test fails for a listed name that is defined as it does for a missing one that is not listed.
const LEFT_OUT: &[(&str, &[&str])] = &[
    (
        "Battle.net: 12340's account friends and conversations. The server has no such service.",
        &[
            "BNAcceptFriendInvite",
            "BNConnected",
            "BNCreateConversation",
            "BNDeclineFriendInvite",
            "BNGetBlockedInfo",
            "BNGetBlockedToonInfo",
            "BNGetConversationInfo",
            "BNGetConversationMemberInfo",
            "BNGetCustomMessageTable",
            "BNGetFOFInfo",
            "BNGetFriendInfo",
            "BNGetFriendInfoByID",
            "BNGetFriendInviteInfo",
            "BNGetFriendToonInfo",
            "BNGetInfo",
            "BNGetMatureLanguageFilter",
            "BNGetNumConversationMembers",
            "BNGetNumFOF",
            "BNGetNumFriendToons",
            "BNGetSelectedBlock",
            "BNGetSelectedFriend",
            "BNGetSelectedToonBlock",
            "BNGetToonInfo",
            "BNInviteToConversation",
            "BNIsFriend",
            "BNIsSelf",
            "BNIsToonBlocked",
            "BNLeaveConversation",
            "BNListConversation",
            "BNRemoveFriend",
            "BNReportPlayer",
            "BNRequestFOFInfo",
            "BNSendConversationMessage",
            "BNSendFriendInvite",
            "BNSendFriendInviteByID",
            "BNSendWhisper",
            "BNSetAFK",
            "BNSetBlocked",
            "BNSetCustomMessage",
            "BNSetDND",
            "BNSetFriendNote",
            "BNSetMatureLanguageFilter",
            "BNSetSelectedBlock",
            "BNSetSelectedFriend",
            "BNSetSelectedToonBlock",
            "BNSetToonBlocked",
            "GetAutoCompletePresenceID",
        ],
    ),
    (
        "The knowledge base of the help window. The server answers none of its queries.",
        &[
            "KBArticle_BeginLoading",
            "KBArticle_GetData",
            "KBQuery_BeginLoading",
            "KBQuery_GetArticleHeaderCount",
            "KBQuery_GetTotalArticleCount",
            "KBSetup_BeginLoading",
            "KBSetup_GetArticleHeaderCount",
            "KBSetup_GetCategoryCount",
            "KBSetup_GetCategoryData",
            "KBSetup_GetSubCategoryCount",
            "KBSetup_GetSubCategoryData",
            "KBSetup_GetTotalArticleCount",
            "KBSetup_IsLoaded",
            "KBSystem_GetMOTD",
            "KBSystem_GetServerNotice",
        ],
    ),
    (
        "Voice chat and its mute lists. The client has no voice.",
        &[
            "AddMute",
            "AddOrDelMute",
            "ChannelSilenceVoice",
            "ChannelUnSilenceVoice",
            "DelMute",
            "GetMuteName",
            "GetMuteStatus",
            "GetNumMutes",
            "GetSelectedMute",
            "GetVoiceCurrentSessionID",
            "IsMuted",
            "IsSilenced",
            "SetActiveVoiceChannel",
            "SetActiveVoiceChannelBySessionID",
            "SetSelectedMute",
            "Sound_ChatSystem_GetInputDriverNameByIndex",
            "Sound_ChatSystem_GetOutputDriverNameByIndex",
            "UnitIsSilenced",
            "VoiceChat_GetCurrentMicrophoneSignalLevel",
            "VoiceChat_IsPlayingLoopbackSound",
            "VoiceChat_IsRecordingLoopbackSound",
            "VoiceChat_StopPlayingLoopbackSound",
            "VoiceEnumerateCaptureDevices",
            "VoiceEnumerateOutputDevices",
            "VoiceIsDisabledByClient",
            "VoiceSelectCaptureDevice",
            "VoiceSelectOutputDevice",
        ],
    ),
    (
        "Movie recording and the music player keys: the Mac client's alone.",
        &[
            "MovieRecording_Cancel",
            "MovieRecording_DataRate",
            "MovieRecording_DeleteMovie",
            "MovieRecording_GetAspectRatio",
            "MovieRecording_GetMovieFullPath",
            "MovieRecording_GetProgress",
            "MovieRecording_GetViewportWidth",
            "MovieRecording_IsCodecSupported",
            "MovieRecording_IsCompressing",
            "MovieRecording_IsCursorRecordingSupported",
            "MovieRecording_IsRecording",
            "MovieRecording_IsSupported",
            "MovieRecording_MaxLength",
            "MovieRecording_QueueMovieToCompress",
            "MovieRecording_SearchUncompressedMovie",
            "MovieRecording_Toggle",
            "MovieRecording_ToggleGUI",
            "MusicPlayer_BackTrack",
            "MusicPlayer_NextTrack",
            "MusicPlayer_PlayPause",
            "MusicPlayer_VolumeDown",
            "MusicPlayer_VolumeUp",
        ],
    ),
    (
        "Creating, editing and answering calendar events. The calendar reads its events only; a feature of its own.",
        &[
            "CalendarAddEvent",
            "CalendarCanAddEvent",
            "CalendarCanSendInvite",
            "CalendarContextEventCanComplain",
            "CalendarContextEventCanEdit",
            "CalendarContextEventClipboard",
            "CalendarContextEventComplain",
            "CalendarContextEventCopy",
            "CalendarContextEventGetCalendarType",
            "CalendarContextEventPaste",
            "CalendarContextEventRemove",
            "CalendarContextEventSignUp",
            "CalendarContextGetEventIndex",
            "CalendarContextInviteAvailable",
            "CalendarContextInviteDecline",
            "CalendarContextInviteRemove",
            "CalendarContextInviteTentative",
            "CalendarContextSelectEvent",
            "CalendarDefaultGuildFilter",
            "CalendarEventAvailable",
            "CalendarEventCanEdit",
            "CalendarEventClearAutoApprove",
            "CalendarEventClearLocked",
            "CalendarEventClearModerator",
            "CalendarEventDecline",
            "CalendarEventGetCalendarType",
            "CalendarEventGetInviteSortCriterion",
            "CalendarEventGetRepeatOptions",
            "CalendarEventGetSelectedInvite",
            "CalendarEventGetStatusOptions",
            "CalendarEventGetTextures",
            "CalendarEventGetTypes",
            "CalendarEventHasPendingInvite",
            "CalendarEventHaveSettingsChanged",
            "CalendarEventInvite",
            "CalendarEventRemoveInvite",
            "CalendarEventSelectInvite",
            "CalendarEventSetAutoApprove",
            "CalendarEventSetDate",
            "CalendarEventSetDescription",
            "CalendarEventSetLocked",
            "CalendarEventSetModerator",
            "CalendarEventSetRepeatOption",
            "CalendarEventSetTextureID",
            "CalendarEventSetTime",
            "CalendarEventSetTitle",
            "CalendarEventSetType",
            "CalendarEventSortInvites",
            "CalendarEventTentative",
            "CalendarGetHolidayInfo",
            "CalendarGetMaxCreateDate",
            "CalendarGetMinDate",
            "CalendarGetRaidInfo",
            "CalendarIsActionPending",
            "CalendarMassInviteArenaTeam",
            "CalendarMassInviteGuild",
            "CalendarNewEvent",
            "CalendarNewGuildAnnouncement",
            "CalendarNewGuildEvent",
            "CalendarRemoveEvent",
            "CalendarUpdateEvent",
        ],
    ),
    (
        "The gem socketing window, with the refund and bind-on-trade warnings it ends. A feature of its own.",
        &[
            "AcceptSockets",
            "ClickSocketButton",
            "CloseSocketInfo",
            "EndBoundTradeable",
            "EndRefund",
            "GetContainerItemGems",
            "GetExistingSocketInfo",
            "GetExistingSocketLink",
            "GetInventoryItemGems",
            "GetNewSocketInfo",
            "GetNewSocketLink",
            "GetNumSockets",
            "GetSocketItemBoundTradeable",
            "GetSocketItemInfo",
            "GetSocketItemRefundable",
            "GetSocketTypes",
            "SocketInventoryItem",
        ],
    ),
    (
        "Moving guild bank items and editing rank and tab rights: the cursor carries no guild bank item yet. A feature of its own.",
        &[
            "GetGuildBankWithdrawLimit",
            "PickupGuildBankItem",
            "PickupGuildBankMoney",
            "SetGuildBankTabInfo",
            "SetGuildBankTabPermissions",
            "SetGuildBankTabWithdraw",
            "SetGuildBankWithdrawLimit",
            "SplitGuildBankItem",
        ],
    ),
    (
        "The channel window's member list. The channel roster is not kept.",
        &[
            "CollapseChannelHeader",
            "ExpandChannelHeader",
            "GetChannelRosterInfo",
            "GetNumChannelMembers",
            "IsDisplayChannelModerator",
            "IsDisplayChannelOwner",
            "SetSelectedDisplayChannel",
        ],
    ),
    (
        "Arena charter and guild charter vendors. The petition vendor's offer is not read.",
        &[
            "BuyPetition",
            "ClosePetitionVendor",
            "GetPetitionItemInfo",
            "HasFilledPetition",
            "TurnInArenaPetition",
        ],
    ),
    (
        "Recruit-a-friend. The server links no accounts.",
        &[
            "AcceptLevelGrant",
            "CanGrantLevel",
            "CanSummonFriend",
            "DeclineLevelGrant",
            "GrantLevel",
            "SummonFriend",
        ],
    ),
    (
        "Reporting a chat line as spam needs the line's own id, which chat lines do not carry here.",
        &[
            "CanComplainChat",
            "ComplainChat",
        ],
    ),
    (
        "The game master's written answers and survey. Their packets are not read.",
        &[
            "GMReportLag",
            "GMResponseNeedMoreHelp",
            "GMResponseResolve",
            "GMSurveyAnswer",
        ],
    ),
    (
        "Vehicle seats other than our own, and the aim of a vehicle's guns. Neither is tracked.",
        &[
            "CanEjectPassengerFromSeat",
            "EjectPassengerFromSeat",
            "UnitVehicleSeatInfo",
            "VehicleAimDecrement",
            "VehicleAimIncrement",
        ],
    ),
    (
        "Battleground and arena reads whose packets are parsed without these fields.",
        &[
            "GetBattlefieldTeamInfo",
            "GetBattlefieldVehicleInfo",
            "GetHolidayBGHonorCurrencyBonuses",
            "GetInspectArenaTeamData",
        ],
    ),
    (
        "Pet family and creature modifier tables that are not loaded.",
        &[
            "GetPetTalentTree",
            "GetUnitHealthModifier",
            "GetUnitPowerModifier",
        ],
    ),
    (
        "Friend notes: the friend list here keeps none.",
        &[
            "SetFriendNotes",
        ],
    ),
    (
        "Not needed to play: a key bound to interact, an override binding to a spell, item or macro, a mail lock prompt and a console line.",
        &[
            "ConsoleAddMessage",
            "DeclineInvite",
            "InteractUnit",
            "RespondMailLockSendItem",
            "SetOverrideBindingItem",
            "SetOverrideBindingMacro",
            "SetOverrideBindingSpell",
        ],
    ),
    (
        "Developer tools of the stock interface.",
        &[
            "ClickLandmark",
            "DetectWowMouse",
            "GameMovieFinished",
            "GetDebugZoneMap",
            "GetMapDebugObjectInfo",
            "SetTaxiBenchmarkMode",
            "TeleportToDebugObject",
            "TogglePerformancePause",
        ],
    ),
    (
        "Called by the stock files, registered by no 12340 client.",
        &[
            "AchievementMicroButton_Update",
            "AddSendMailCOD",
            "AddSendMailMoney",
            "CalendarNewArenaTeamEvent",
            "CalendarViewEventFrame_OnUpdate",
            "MultiCastSummonSpellButtonFlyoutButton_OnClick",
            "MultiCastSummonSpellButtonFlyoutButton_OnLeave",
            "MutedList_Update",
            "PickupSendMailCOD",
            "PickupSendMailMoney",
            "ToggleCommentatorMode",
            "VoiceChatButton_OnEvent",
            "WorldMapQuestPOIPulser_OnUpdate",
        ],
    ),
];

#[test]
fn every_native_the_stock_interface_calls_is_defined_or_left_out_for_a_reason() {
    let s = wrath_script();
    let left_out: Vec<&str> = LEFT_OUT
        .iter()
        .flat_map(|(_, names)| *names)
        .copied()
        .collect();
    let mut missing = Vec::new();
    let mut stale = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for line in STOCK_NATIVES.lines().skip(1) {
        let (name, place) = line.split_once('\t').expect("name, first call");
        seen.insert(name);
        let defined: bool = s
            .eval(&format!("return type(_G['{name}']) ~= 'nil'"))
            .expect("the lookup runs");
        match (defined, left_out.contains(&name)) {
            (false, false) => missing.push(format!("{name} ({place})")),
            (true, true) => stale.push(name),
            _ => {}
        }
    }
    assert!(seen.len() > 1_000, "the list was read: {}", seen.len());
    assert!(
        missing.is_empty(),
        "the stock interface calls natives the Wrath VM lacks: {missing:#?}"
    );
    assert!(
        stale.is_empty(),
        "defined now, drop from LEFT_OUT: {stale:?}"
    );
    let unknown: Vec<_> = left_out
        .iter()
        .filter(|name| !seen.contains(*name))
        .collect();
    assert!(unknown.is_empty(), "no stock file calls these: {unknown:?}");
}
