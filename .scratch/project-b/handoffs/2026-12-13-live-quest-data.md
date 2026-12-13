# Quest data live on the running server

Status: built and tested on a throwaway copy of the server; not yet loaded on BridgeLab
Verification: see "Checks"
Owner: Claude (live quest data session), 2026-12-13
Branch: none (worktree quest-live, pushed straight to main)
Issue: none (owner request, 2026-12-13)
Next: load rw_native_8 on BridgeLab with the owner's yes, then the live proof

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

Not tested there: a real client receiving the pushed quest text.
