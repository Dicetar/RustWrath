# Wrath guild bank: transaction logs and tab text

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-guild-bank-logs
Issue: none
Next: wire the decoded log/text replies into the vault snapshot and the six frame natives
Files: crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-protocol-wrath/src/gameplay/guild_bank.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_guild_bank.rs, crates/benilla-ui/src/script/host.rs, crates/benilla-app/src/wrath_guild_bank.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_guild_bank_feed.rs, crates/benilla-app/src/script_calls.rs, crates/benilla-app/src/ui_items/calls.rs

Follow-up to \`2026-12-01-wrath-guild-bank-read\` (landed), whose out-of-scope list names
transaction logs, tab text and the money log. The protocol decoders already exist
(\`read_bank_log\`, \`read_bank_text\`), but \`wrath.rs\` drops both events and the UI installs
no log/text natives, so the stock Log tab and the tab-text edit box call nil globals. This is
review task 7.1b, the first of the two remaining P1 tasks in area 7. Claimed before any code.
