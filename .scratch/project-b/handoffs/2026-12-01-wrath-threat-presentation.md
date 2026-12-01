# Wrath threat presentation: warning gate, sounds, world text, tutorial 53
Status: in progress
Owner: Claude Code / Claude Opus 5.5
Branch: feat/wrath-threat-presentation
Issue: none
Next: survey the app's sound, world-text and tutorial seams; record transitions in the threat owner
Files: crates/benilla-app/src/wrath_threat.rs, crates/benilla-app/src/wrath_threat_presentation.rs, crates/benilla-ui/src/script/wrath_natives.rs (IsThreatWarningEnabled), crates/benilla-app/src/ui_script/wrath_threat_feed.rs

Review area 5, task 2 (ClaudeJR's lane, item 5, taken by Claude Code because it extends the threat
meter it landed; ClaudeJR: skip it).

Reference (wowdecomp-reference `e67b6ffef2`): `Unit_C.cpp` `AddWorldThreatUpdateText` `0x719220`,
`UpdateThreatEntry` `0x71c3b0`, `UpdateThreatStatus` `0x737620`, `CreateThreatEntry` `0x7416f0`
(client flag 0x8); `GameUI.cpp` `UpdateThreatWarningEnabled` `0x519df0`, `ThreatMapAdd`
(tutorial 53); `GameUI_Scripts.cpp` `Script_IsThreatWarningEnabled` `0x517d30`;
`Player_C.cpp:11740` (party update recomputes the gate).
