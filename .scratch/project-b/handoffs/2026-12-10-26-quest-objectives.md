# Combined quest objectives

Status: ready for integrator
Owner: Sol
Branch: fix/26-quest-objectives
Worktree: C:\Users\Qraag\.codex\worktrees\26-quest-objectives\client
Base: freshly fetched origin/main ee3684f91
Issue: 26; ledger F10 remains PARTIAL

Combines local 484e0311c (PvP objectives) and 64141043a (six item requirements).
The original fix/26-pvp-objectives and fix/26-six-item-objectives branches stay unpushed.
Both query/shared/view fields survive together in every full constructor and adapter;
donor constructors seed zero/empty and defaulted view fixtures retain both defaults.
Wrath progress retains 16 bits; only the donor packed projection clamps at 63.
Completion requires the player-count gate, four creature gates and all six item gates.
Leaderboard order: event, creatures, collect_items items, player, reputation. line_parts
keeps both Player and the item lookup independent of the four creature slots. Full item
lists still feed POIs, held counts, item toasts and abandon warnings.

Resolves the pre-push review's test errors with super::lines/super::poi_line, HashMap
and Line imports. Main's is_complete helper is unchanged, with all four new UI cases
after it. The mixed ordering case includes a sixth-slot item before the player row; the
six-item completion case independently checks missing item and missing player credit.
All seven source cases and the decoder fixture's combined 70-kill / slots-5-and-6
assertions are retained. The source/API review includes every QuestTemplate initializer,
defaulted QuestRecordView fixtures, u16 counters and explicit integer conversions,
public required_item_pairs iterator, view helpers and all Line/LineText match arms.

Changed Rust paths (standalone rustfmt --edition 2021 --check passes for all seven):
crates/benilla-protocol/src/messages/quest/log.rs;
crates/benilla-protocol-wrath/src/gameplay.rs;
crates/benilla-app/src/wrath.rs;
crates/benilla-app/src/ui_quest_log.rs;
crates/benilla-app/src/ui_quest/lines.rs;
crates/benilla-dev/src/capture/fixtures.rs;
crates/benilla-ui/src/script/quest_log.rs.
git diff --check passes. Rust compilation/tests are NOT RUN: no Cargo/rustc/build
authorization. No CI commands or monitoring, process inspection, game/server/database
launch or deployment. The final branch incorporates origin/main before its one push.

Reference behavior and owner checklists remain in the two original source notes.
Open: real PvP credit including totals above 63 where available, all six item slots,
mixed completion, failure, shared-item abandon behavior, one reward and reconnect.
Remaining source: intermediate drop items, exact completion-log text, vehicle control/
objective integration and auto-complete/auto-reward lifecycle; dungeon/raid/world-event
lifecycles still require separate coverage. No gameplay acceptance is closed.

No changes to fishing/cooking/ALE/Forge.xml, ticket 27 or ledger D05/D08/D09. The only
issue-18 edits are F10's source checkpoints, preserved together. Integrator owns merging
into main and reading CI. Do not republish either superseded local quest branch.
