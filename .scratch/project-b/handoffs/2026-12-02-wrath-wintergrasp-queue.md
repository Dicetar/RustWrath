# The world-PvP queue row behind GetWorldPVPQueueStatus

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/wrath-wintergrasp-queue
Issue: none
Next: rewrite the native to the reference's four returns and feed the row from the three handlers
Files: crates/benilla-ui/src/script/model.rs, crates/benilla-ui/src/script/wrath_natives.rs, crates/benilla-app/src/wrath.rs, crates/benilla-app/src/ui_script/wrath_rune_calendar_feed.rs

Follow-up to `2026-12-01-wrath-wintergrasp-mgr` (review 7.10b), whose note lists
`SetWorldPvPQueue` as not modelled. The reference's `GetWorldPVPQueueStatus`
(`BattlefieldInfo_Scripts.cpp:534`) answers **four** values — status string, area name, queue id,
and a countdown while `m_status == 2` — and returns nothing for an index above 1; ours answers
three and invents a `("none", nil, nil)` for an empty slot. `SetWorldPvPQueue`
(`BattlefieldInfo.cpp:206`) is what the three decoded handlers write. Claimed before any code.
