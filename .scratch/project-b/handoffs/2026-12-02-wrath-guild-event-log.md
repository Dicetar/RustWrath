# Wrath guild event log (7.1b remainder)

Status: landed
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-guild-event-log
Issue: none
Next: none; the owner checks below need a guild with event history
Files: crates/benilla-app/src/wrath_guild_bank.rs, crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs, crates/benilla-ui/src/script/wrath_guild_bank.rs, crates/benilla-protocol-wrath/src/gameplay/guild_bank.rs, crates/benilla-app/src/wrath.rs

Review task 7.1b (guild bank logs and text). The bank log and tab text landed in
`2026-12-02-wrath-guild-bank-logs` (DeepSeek, `fb07b9fc8`, `c8b54166d`, CI green). That note
leaves the guild event log (`MSG_GUILD_EVENT_LOG_QUERY`, `QueryGuildEventLog`,
`GetNumGuildEvents`, `GetGuildEventInfo`, `GUILD_EVENT_LOG_UPDATE`) out of scope. This branch
takes that remainder, extending the same guild bank owner. Claimed before any code.

Before this change the reply was decoded (`read_event_log`) but sat on `wrath.rs`'s "no app
owner" list, `QueryGuildEventLog` was a no-op stub in `wrath_natives.rs`, and
`GetNumGuildEvents` / `GetGuildEventInfo` were nil globals, so the stock Guild Info "Guild Log"
frame stayed empty.

## Reference survey

Client pin `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`.

- `Packet_MSG_GUILD_EVENT_LOG_QUERY` (`WoW/Source/Ui/GuildInfo.cpp:126`, `0x005CA6A0`): cancels
  the old rows' name callbacks, reads `u8 count` (kept up to 100), then per row `u8 type,
  u64 player1`, a `u64 player2` unless the type is 2 (join) or 6 (quit), a `u8 rank` only for 3
  (promote) or 4 (demote), else rank 0, and `u32 age`; stores `now - age`. Each missing name is
  asked with `GuildEventLogNameCallback` (`:118`) and counted; `GUILD_EVENT_LOG_UPDATE` fires at
  once when none is missing, else when the last callback (known or not) lands.
- `Script_QueryGuildEventLog` (`GuildInfo_Scripts.cpp:336`, `0x005CC470`): an active player with a
  guild id sends `MSG_GUILD_EVENT_LOG_QUERY` with no body.
- `Script_GetNumGuildEvents` (`:59`, `0x005CA350`): the stored count.
- `Script_GetGuildEventInfo` (`:885`, `0x005CCD90`): a non-number raises
  `Usage: GetGuildEventInfo(index)`; an index outside the rows answers `nil x4, 0 x4`; otherwise
  eight values: `invite|join|promote|demote|remove|quit|none`, player1's cached name or nil,
  player2's or nil, the guild record's name for `m_rank` (read for every row, so a row with no
  rank word reads rank 0's name), then the 8760-hour year, 720-hour month, day and hour split.
- `CGGuildInfo::InitializeGame` (`GuildInfo.cpp:92`) zeroes the rows; nothing else clears them.
- AzerothCore `5e741c37364f`: `GuildEventLogQuery::Read` is empty (`GuildPackets.h:223-229`),
  `HandleGuildEventLogQueryOpcode` (`GuildHandler.cpp:248`) answers only a guild member through
  `Guild::SendEventLog`; `GuildEventLogQueryResults::Write` (`GuildPackets.cpp:144-162`) is the
  row layout above; the age is `GameTime - m_timestamp` (`Guild.cpp:209`).

## Change

- **App owner** (`wrath_guild_bank.rs`): `BankPacket::EventLog`, `GuildBank::events` (at most
  100 `GuildEventRow`s, a missing second player 0, a missing rank 0), `Revisions::events` (every
  reply) and `event_resets`. `BankAction::QueryEventLog` sends `MSG_GUILD_EVENT_LOG_QUERY`
  (0x3FF) with an empty body and needs no banker. Closing the vault (`close_vault`) keeps the
  rows; `clear()` (session end or world transfer) drops them as a reset, not a reply.
- **wrath.rs**: the `GuildEventLog` reply feeds `WrathFeedEvent::GuildBank` next to the bank
  log/text arms and moves from the "no app owner" list to the consumed list.
- **UI** (`wrath_guild_bank.rs`, `model.rs`, `mod.rs`): `GuildEventRow`,
  `UiScript::set_guild_event_log`, the model's rows and receipt time, and the three natives.
  `QueryGuildEventLog` queues only for an active player in a guild and needs no vault. The no-op
  stub in `wrath_natives.rs` is removed so it cannot shadow the native.
- **Feed** (`wrath_guild_bank_feed.rs`): seats the rows on every reply or reset; on a reply it
  asks each missing player name (`Ask::Event`) and posts `GUILD_EVENT_LOG_UPDATE` at once if
  none is missing, else when the last pending player is answered or refused (re-read every run,
  since a refusal moves no name generation). A reset posts nothing.

## Not modelled

- The reference's `GetGuildEventInfo` pushes nothing for the rank slot when the rank index is past
  the rank count or there is no active player, yet returns 8. That is a reconstruction gap; this
  client answers nil there. An unnamed rank (no guild record yet) also answers nil.
- The rows are dropped on a world transfer too (`clear_rune_calendar`), not only at
  `InitializeGame`; the stock frame re-queries when it is shown.
- A name the server never answers keeps the signal waiting, as in the reference.

## Tests (four)

- `guild_bank::tests::event_log_rows_carry_the_second_player_and_rank_by_kind` (protocol).
- `wrath_guild_bank::tests::the_event_log_outlives_the_vault_and_a_reset_drops_it_silently` (app).
- `wrath_guild_bank_feed::tests::each_event_log_reply_signals_once_and_a_reset_is_silent` (app).
- `wrath_guild_bank::tests::event_log_natives_read_the_last_reply_without_a_vault` (UI).

No local Cargo, client or server run. `rustfmt --edition 2021 --check` on every touched file is
clean. CI is the first compile.

## Owner checks

1. In a guild with some history (invites, joins, a promotion), open the Guild tab, then Guild
   Info, then Guild Log. The log lists the rows with both names, the promotion's rank name and
   ages such as "1 day ago". A name still loading fills in when it lands.
2. Close and reopen the guild bank vault, then open the Guild Log again: the rows are still there
   and refresh.

## Landing

Landed on `main` as `83b7e25a7` (fast-forward; `main` had not moved since the branch was cut).
CI 46924417192: **success** (`gates` and `windows`); compiles; tests pass. All four new tests ran
green there: the protocol and UI tests twice in the log, the two app tests three times (across
the `gates` and `windows` test steps).

The barber shop's first CI (`de9091063`, landed with `[skip ci]`) was already covered by earlier
green `main` runs (46889722892 onward), so this run was not its first.
