# The two battlefield-manager messages AzerothCore never sends

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-battlefield-mgr-rest
Issue: none
Next: add the EJECT_PENDING and STATE_CHANGE decoders, events and feed arms
Files: crates/benilla-protocol-wrath/src/gameplay/battlefield_mgr.rs, crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-protocol-wrath/src/gameplay.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-wintergrasp-mgr`. The 12340 client handles seven
`BATTLEFIELD_MGR` messages; AzerothCore writes five, so the earlier slice decoded those and left
`SMSG_BATTLEFIELD_MGR_EJECT_PENDING` (0x4E5) and `SMSG_BATTLEFIELD_MGR_STATE_CHANGE` (0x4E8)
out. The client's handlers are known (`BattlefieldInfo.cpp:1123` and `:1145`), so the family's
contract should be complete even with no producer. Claimed before any code.
