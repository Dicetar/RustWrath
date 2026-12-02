# LFGTeleport: the Dungeon Finder's teleport verb

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-lfg-teleport
Issue: none
Next: implement Script_LFGTeleport's guards and CMSG_LFG_TELEPORT
Files: crates/benilla-protocol-wrath/src/opcode.rs, crates/benilla-protocol-wrath/src/gameplay/wrath_systems.rs, crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/net.rs, crates/benilla-app/src/net/io.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-lfg-role-boot`, whose note lists `LFGTeleport` and
`CMSG_LFG_TELEPORT` as absent: the LFD frame's Teleport button calls a nil global today.
The reference body (`LFGInfo_Scripts.cpp`, `Script_LFGTeleport`) is a guard ladder over the
active player — combat, dead or ghost, falling, on a transport,!`EXHAUSTION` — then
`CMSG_LFG_TELEPORT` with one byte and `true`; the throttle and the first failure paths answer
`false`, and no active player answers no values. Claimed before any code.
