# Saved raid instances (Wrath layout)

Status: in progress
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-saved-instances
Issue: none
Next: survey the 12340 SMSG_RAID_INSTANCE_INFO handler and GetSavedInstanceInfo
Files: crates/benilla-protocol-wrath/src/gameplay/instance.rs, crates/benilla-app/src/wrath.rs, crates/benilla-ui/src/script/party.rs

Follow-up from `2026-12-01-wrath-instance-binds.md`: `SMSG_RAID_INSTANCE_INFO` (`0x2CC`) is on the
shared-1.12 opcode list, but 12340 rows are 22 bytes (`map, difficulty, u64 instance, u8 locked,
u8 extended, reset`; AzerothCore `PlayerStorage.cpp:6641-6646`) against 1.12's 12, so
`GetSavedInstanceInfo` and `UPDATE_INSTANCE_INFO` misread every saved raid in a Wrath session.
Claimed before any code.
