# Wrath guild bank: transaction logs and tab text

Status: landed
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-guild-bank-logs
Issue: none
Next: none; the owner checks below need a live guild vault. Follow-up: the guild event log (see Not modelled).
Files: crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-protocol-wrath/src/gameplay/guild_bank.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_guild_bank.rs, crates/benilla-ui/src/script/host.rs, crates/benilla-ui/src/script/mod.rs, crates/benilla-app/src/wrath_guild_bank.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/script_calls.rs, crates/benilla-app/src/ui_items/calls.rs

Follow-up to `2026-12-01-wrath-guild-bank-read` (landed), whose out-of-scope list names
transaction logs, tab text and the money log. The protocol decoders already exist
(`read_bank_log`, `read_bank_text`), but `wrath.rs` drops both events and the UI installs
no log/text natives, so the stock Log tab and the tab-text edit box call nil globals. This is
review task 7.1b, the first of the two remaining P1 tasks in area 7. Claimed before any code.

## Reference survey

Client pin `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`.

- `Packet_MSG_GUILD_BANK_LOG_QUERY` (`GuildBankFrame.cpp:446`): `u8 tab, u8 count`, then
  `i8 type, u64 player`, item id + count for types 1/2, the same plus `u8 otherTab` for 3/7, a
  `u32 copper` for 4/5/6/8/9, then `u32 secondsAgo`. It stores `m_numLogEntries[tab]`, ties the
  name/item caches to `GUILDBANKLOG_UPDATE`, and signals that event once they settle.
- `Packet_MSG_QUERY_GUILD_BANK_TEXT` (`:530`): `u8 tab, cstring text`; stores the scrubbed text
  and signals `GUILDBANK_UPDATE_TEXT` with `tab + 1`.
- `CGGuildBankInfo::QueryGuildBankLog` (`:581`): `MSG_GUILD_BANK_LOG_QUERY` with the raw
  `u8 tab`; the money log is `GUILD_BANK_MAX_TABS` (6).
- `CGGuildBankInfo::QueryGuildBankText` (`:595`): with no banker or a clean tab it signals
  `GUILDBANK_UPDATE_TEXT(tab + 1)` without a packet; otherwise it sends `MSG_QUERY_GUILD_BANK_TEXT`
  and clears `m_tabContentsDirty[tab]`. Every tab is dirty when the vault opens (`:331-338`).
- `CGGuildBankInfo::SetGuildBankText` (`:667`): requires the banker and `tab < m_numTabs`, then
  sends `CMSG_SET_GUILD_BANK_TEXT` with `u8 tab, cstring text`. AzerothCore's
  `Guild::SetBankTabText` broadcasts the stored text back (`Guild.cpp` `SendText(this, nullptr)`),
  so the local copy waits for that reply.
- Natives: `GetNumGuildBankTransactions` (`GuildBankFrame_Scripts.cpp:153`),
  `GetGuildBankText` (`:166`), `GetGuildBankMoneyTransaction` (`:220`),
  `GetNumGuildBankMoneyTransactions` (`:59`), `QueryGuildBankLog` (`:701`),
  `GetGuildBankTransaction` (`:713`), `QueryGuildBankText` (`:791`), `SetGuildBankText`
  (`:803`). The transaction is ten values (`type, name|nil, link, count, tabFrom|nil,
  tabTo|nil, years, months, days, hours`), the money transaction seven (`type, name|nil,
  copper, years, months, days, hours`); the age is `now - receipt` split into 8760-hour years,
  720-hour months, 24-hour days and hours.
- AzerothCore `5e741c37364f`: `GuildBankLogQuery::Read` / `GuildBankTextQuery::Read` /
  `GuildBankSetTabText::Read` are the one/two-word bodies above; `SendBankLog` accepts
  `tab < purchasedTabs || tab == GUILD_BANK_MAX_TABS`; `SendBankTabText` answers only a purchased
  tab.

## Change

- **Protocol**: `query_log`, `query_text`, `set_text` and `CMSG_SET_GUILD_BANK_TEXT` (0x40B);
  one test reads both reply layouts and the three client bodies.
- **App owner**: `BankPacket::Log`/`Text`, per-tab `logs`/`texts` in the vault snapshot,
  `logs` and `text[6]` revisions, and the three sends in `GuildBank::request`.
- **UI**: `BankLogEntry`, the two snapshot fields, `QueryLog`/`QueryText`/`SignalText`/`SetText`
  actions, the four log natives and the four text natives. A log row's age keeps counting from
  its receipt stamp; names and template links come from the existing name and item caches through
  two new `CallHost` methods.
- **Feed**: `GUILDBANKLOG_UPDATE` when the rows, the item cache or the name cache change while
  the vault is open; `GUILDBANK_UPDATE_TEXT(tab)` per changed tab, and the clean-tab signal is
  posted from the command drain without a packet.

## Not modelled

- The reference's scrub of the tab text (`ScrubString(..., 2048, ...)`) is only a 2048-character
  truncation; the stock edit box sends clean locale text.
- The log's name/item re-signal is generation-based: it can repaint the open tab for a landing in
  an unrelated row, which only costs a redraw.
- The event log (guild joins/promotions) stays out; it is a separate reply already decoded but
  has no UI frame in this slice.

## Tests (three)

- `guild_bank::tests::the_log_and_text_layouts_match_their_client_readers` (protocol).
- `wrath_guild_bank::tests::log_and_text_natives_read_the_open_vault` (UI): counts, ten/seven
  value shapes, name, link, age split, the 1-based tab rules, the dirty-flag sequence and the
  four queued actions.
- `wrath_guild_bank::tests::log_and_text_replies_replace_their_tab_and_signal_every_reply`
  (app owner): the three packets' bodies, an identical repeat reply still signalling (the stock
  frame clears its message frame before it queries) and the close bump.

No local Cargo, client or server run; `rustfmt --edition 2021 --check` on every touched file is
clean; CI is the first compile.

## Owner checks

1. Open a guild vault with at least one purchased tab and some history. The Log tab lists the
   deposits/withdrawals/moves with the actor names, item links, counts and ages, and the Money Log
   lists the gold movements.
2. Switch tabs and back. The rows redraw; an item or name that was still loading fills in.
3. As an officer, edit a tab's text, press Enter, and reselect the tab: the new text persists.

## Landing

Landed on `main` as `5d793cc50` (the branch merge; the code is `fb07b9fc8`). CI 46894680388:
**success** (`gates` and `windows`); the protocol, UI and app tests all ran green there.
`c8b54166d` then fixes the reply signalling: the stock frame clears its message frame before a
log query and repaints the tab text only from `GUILDBANK_UPDATE_TEXT`, so a reply identical to
the cached rows or text must still signal. CI 46903121525: **success** (`gates` and `windows`),
the app test green in `gates`, `player-tests` and `windows`.
