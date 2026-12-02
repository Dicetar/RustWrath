# Wrath guild event log (7.1b remainder)

Status: in progress
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-guild-event-log
Issue: none
Next: read the 12340 event-log natives and the AzerothCore handler, then wire the reply to the UI
Files: crates/benilla-app/src/wrath_guild_bank.rs, crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs, crates/benilla-ui/src/script/wrath_guild_bank.rs, crates/benilla-protocol-wrath/src/gameplay/guild_bank.rs, crates/benilla-app/src/wrath.rs

Review task 7.1b (guild bank logs and text). The bank log and tab text landed in
`2026-12-02-wrath-guild-bank-logs` (DeepSeek, `fb07b9fc8`, `c8b54166d`, CI green). That note
leaves the guild event log (`MSG_GUILD_EVENT_LOG_QUERY`, `QueryGuildEventLog`,
`GetNumGuildEvents`, `GetGuildEventInfo`, `GUILD_EVENT_LOG_UPDATE`) out of scope. This branch
takes that remainder, extending the same guild bank owner. Claimed before any code.
