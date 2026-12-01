# Wrath guild bank: read path
Status: landed
Owner: Codex / Sol
Branch: feat/wrath-guild-bank-read
Issue: none
Next: open a guild vault in the owner’s client and compare the tabs, items, money and permissions with the server.

## Reference survey

Client pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a. GameObject_C.cpp type-34 Use (0x70ECB0) calls Player_C.cpp TalkToGuildBanker (0x6D23C0). The request sets a pending GUID. GuildBankFrame.cpp Packet_SMSG_GUILD_BANK_LIST (0x5A7250) promotes it and fires GUILDBANKFRAME_OPENED only after processing the reply. A list without an active or pending banker cannot open a window. SetGuildBanker (0x5A4270) clears the interaction on close.

GuildPackets.cpp and Guild.cpp at AzerothCore 5e741c37364f4ec5e3bc2860bcf21f13812fb66d write purchased tab names/icons only on full tab zero. A full tab omits empty slots. Deltas name changed slots, including explicit zero entries. The list supplies copper and remaining stack withdrawals. The separate signed money-withdrawn reply supplies remaining copper. GuildInfo.cpp Packet_MSG_GUILD_PERMISSIONS (0x5CB9F0) records all six rights/stack rows for the named rank and signals GUILD_ROSTER_UPDATE.

GuildBankFrame_Scripts.cpp exposes one-based tab and slot arguments. Current tab accepts 1–6. Tab info returns name, icon, view/deposit flags, daily stacks and remaining stacks. Item info returns texture, count, lock flag (nil, zero, nil for empty). Links require cached item metadata and preserve enchant, gems, random property and seed. GetGuildBankMoney returns bank copper and GetGuildBankWithdrawMoney returns the separate signed allowance. GuildInfo_Scripts.cpp indexes GetGuildBankTabPermissions by the guild-control rank and returns three flags plus daily stacks. GetGuildBankBonusDepositMoney is absent from the registration tables. QueryGuildBankTab (0x5A5CE0) uses the per-tab full-update flag. CloseGuildBankFrame (0x5A4500) closes locally.

GuildHandler.cpp and GuildPackets.cpp confirm activate (0x3E6, little-endian u64 GUID + u8 full), query tab (0x3E7, GUID + zero-based u8 tab + u8 full), bodyless permissions (0x3FD) and remaining money (0x3FE). Both bank handlers validate guild-vault interaction server-side.

Read the installed enUS stock archives directly. UIParent.lua (patch-enus-3) loads the bank on OPENED and hides it on CLOSED. Blizzard_GuildBankUI.lua (patch-enus-2) registers GUILDBANKBAGSLOTS_CHANGED, GUILDBANK_UPDATE_TABS, GUILDBANK_UPDATE_MONEY, GUILDBANK_UPDATE_WITHDRAWMONEY and GUILD_ROSTER_UPDATE. The reference list handler raises tabs, opened or slots events, and the item-cache callback raises slots again. UPDATE_MONEY also has a cursor-money producer. The stock display calls GetGuildBankTabCost, CanWithdrawGuildBankMoney, CanEditGuildTabInfo and GetGuildTabardFileNames.

The app owner belongs in a dedicated module held on WrathWorldView so the net drain and world teardown share the same lifetime. Item metadata stays in the existing query cache.

Out of scope: item moves, deposits, withdrawals, transaction/event logs, tab text and purchases.

## Implementation

- Protocol: `opcode.rs` and `gameplay/guild_bank.rs` define the activation and tab-query packets.
- App: `target/cursor_mode.rs` and `target/click.rs` recognize the vault and route the click. The click requests member permissions and remaining copper before activation so the stock frame can paint on its first list.
- App: `lib.rs`, `net.rs`, `net/io.rs`, `wrath.rs` and `wrath_guild_bank.rs` connect scoped commands, replies, cache ownership and teardown. The six tab maps hold occupied seats in the 98-slot range.
- App: `script_calls.rs`, `ui_items/calls.rs`, `ui_script/mod.rs`, `ui_script/wrath_guild_bank_feed.rs` and `ui_script/wrath_rune_calendar_feed.rs` supply item metadata, refresh on cache arrival, deliver events and drain Lua requests.
- UI: `script/mod.rs`, `script/model.rs`, `script/host.rs` and `script/wrath_guild_bank.rs` install the in-game natives and hold the bank snapshot. Slot locks from local moves and permissions for other guild-control ranks without a server row are outside this read path.

Six focused tests cover the vault click, full and incremental lists, permissions and allowance, frame events across repeated system runs, slot native arity, and tab selection/query arguments. Formatting checked on all touched Rust files.

No local Cargo, client or server run.

CI 46679329319: compilation and changed-crate tests passed on Linux and Windows for commit `2bbfa7403`.
