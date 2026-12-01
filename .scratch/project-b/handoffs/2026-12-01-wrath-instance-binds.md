# Instance binds and lockout dialogs

Status: in progress
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-instance-binds
Issue: none
Next: survey ui_instance.rs, the decoded instance messages and the 12340 handlers
Files: crates/benilla-app/src/ui_instance.rs, crates/benilla-app/src/wrath.rs, crates/benilla-protocol-wrath/src/gameplay

Review area 7, task 5 (P1): `InstanceLockWarning` → the `INSTANCE_LOCK_*` popup flow;
`InstanceSaveCreated`, `InstanceReset`, `InstanceResetFailed`, `UpdateLastInstance`,
`UpdateInstanceOwnership` → `UPDATE_INSTANCE_INFO` and chat lines; `RaidGroupOnly` → the
"raid group only" countdown. Extends the existing lockout owner in `ui_instance.rs`. Taken from
ClaudeJR's lane with the parent session's go-ahead (ClaudeJR is on the LFR browser). Claimed
before any code.
