# Wrath raid browser (LFR): the list and its eight natives

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-lfr-browser
Issue: none
Next: survey LFGInfo_Scripts.cpp's eight SearchLFG bodies and the LFR frames' calls
Files: crates/benilla-protocol-wrath/src/gameplay/raid_browser.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_lfr.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs

Review area 7, task 10a (P2). `SMSG_UPDATE_LFG_LIST` (0x360) is decoded in
`gameplay/raid_browser.rs` (`RaidBrowserList`) and maps to `Vec::new()` in `translate_gameplay`.
None of the `SearchLFG*` natives exist, so the stock `LFRFrame`/raid browser has no list to draw
and no join/leave actions.

Claimed before any code.
