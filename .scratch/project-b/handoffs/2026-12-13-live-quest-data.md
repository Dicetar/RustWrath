# Quest data live on the running server

Status: live on BridgeLab since 2026-12-14 00:21, no restart
Verification: see "Checks"
Owner: Claude (live quest data session), 2026-12-13
Branch: none (worktree quest-live, pushed straight to main)
Issue: none (owner request, 2026-12-13)
Next: see one changed quest text in the game client

Design and limits: [live quest data](../../../docs/architecture/live-quest-data.md).

## Checks

- `quest_links_test`: named cases and 36,000 random link changes against a full recomputation.
- `integrations/ale/audit/quest_apply_test.lua`: the bridge in a mock world.
- A second worldserver (same exe and PDB, copied databases, own ports, 80 bots): 250 random quest
  changes applied live, then a restart. All 9722 quests in memory before the restart equal what
  startup loads, query packets included; 251 of them had changed; no quest had moved address.
- Same server: unknown item, `QuestType` 7, `RewardXPDifficulty` 12 and a missing row refused with the
  old quest intact; two new quests added; a range of 202 quests in 813 ms; version 8 dropped into a
  server already running version 7.

- BridgeLab, with the owner's yes: quest 8325's `SuggestedGroupNum` 0 -> 3 in the DB; memory still
  said 0; after the apply 3; restored and applied, 0 again. Same address throughout, 375 and
  390 ms per apply, server still up.

Not tested: a real client showing the pushed quest text. The server sends it without an error.
Installed with it: `rw_native.symbols`, made on the copy, so the load took under a second.
