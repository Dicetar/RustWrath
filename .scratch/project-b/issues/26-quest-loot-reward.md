# 26 — Complete a quest, loot and preserve the reward

**Auto lifecycle source slice (2026-12-10):** `fix/26-quest-auto-lifecycle` exercises
the existing slot-free auto-complete command flow and fixes fixed-item reward messages
for automatic completion without a panel. Absent packet item lists now resolve four
template reward slots through the quest/item caches; no inventory or credit is invented.
Three focused Rust cases are added, unrun locally; standalone rustfmt passes. Owner must
verify a real method-0 turn-in, AUTO_REWARDED grant, duplicate prevention and reconnect.
Cache-miss chain teardown and honor/talent/arena reward presentation remain source gaps.
See `.scratch/project-b/handoffs/2026-12-10-26-quest-auto-lifecycle.md`; all live boxes stay open.

**Combined pre-push repair (2026-12-10):** `fix/26-quest-objectives` starts from fresh
origin/main and combines the local PvP and six-item slices below. Both requirement fields
reach every full constructor/adapter; turn-in requires player credit and all collected items.
Leaderboard order is event, creatures, collected items, players, reputation. The test-scope
errors reported in pre-push-review.md are fixed (`super::lines`, `super::poi_line`, `Line`
and `HashMap`); main's current `is_complete` helper is retained unchanged. Seven focused
Rust cases plus the expanded combined decoder fixture remain unrun (no Cargo); standalone
rustfmt checks pass. The original two local branches are superseded and will not be pushed.
See `.scratch/project-b/handoffs/2026-12-10-26-quest-objectives.md` for the combined handoff.

**Status (2026-12-10 source continuation):** `fix/26-quest-types` covers the next
escort/exploration event-completion and daily/repeatable money-hand-in source decisions.
Eight focused Rust cases were added in the existing UI/app test modules; none was run
locally (no Cargo authorization). The updated inventory and in-game checks are below.
All live acceptance boxes remain open; this branch does not claim complete quest-type support.

**Status (2026-12-04 audit):** Partly done — the gossip→accept→objective→loot→turn-in→reward source path is covered, the uncovered-quest-type inventory landed (`efdbf2a75`), and later fixes are in (`71374b9be`, `a82a94b34`, `1eef78f60`, `f755f93ac`). Open: every live-only check (slot add, loot window/bag, single reward, reconnect persistence).

**Status:** ready-for-agent

**Plan reference:** C11. Owner approved ticket sizes and blockers on 2026-10-25. See [the approved completion queue](../completion-index.md).

**Implementation state:** Acceptance open — existing code may cover part of this slice; inspect the current checkpoint before starting.

**What to build:** The player accepts a real quest, completes its objective, loots and turns it in, then reconnects with the correct reward and inventory.

**Blocked by:** [25 — Perform normal attacks and one real spell](25-ordinary-combat-slice.md)

**Related existing issues:** [09](09-b007-gameplay-loop-slice.md). These are traceability links, not additional blocking edges; existing issues and evidence are preserved.

**Suggested owner:** GLM.

## Acceptance

- [ ] Pin an existing nearby quest and initial character/inventory state.
- [ ] Implement the narrow gossip, quest log, objective, loot, inventory and reward UI/protocol path.
- [ ] Show objective and reward state come from the server; failed/repeated interactions do not duplicate reward or loot.
- [ ] Reconnect after the reward and confirm inventory/quest state persists.
- [ ] Record protocol correctness, UI completeness and gameplay outcome separately; list uncovered quest types.

## Boundaries and handoff

Do not construct a client-only demo quest or modify production content merely to make the test pass.

Keep the slice within one fresh implementation context. If exploration reveals additional independent behavior, identify the smallest complete child slices before expanding scope. Read the current project context, relevant skill/rules and source checkpoint. Preserve unrelated edits and existing ownership.

Execution checks described above are acceptance requirements, not authorization. Follow explicit permissions applicable to the executing agent. Report source implementation, compilation and runtime evidence separately. An unexecuted required check remains UNKNOWN. Do not commit, deploy, start services or mutate live state merely because this published ticket exists.

Handoff: exact source identity and changed paths; externally visible behavior; evidence actually collected; unresolved acceptance; next dependent slice. Close only after acceptance is supported. See [the completion plan](D:/WOW/PROJECT_B_COMPLETION_PLAN.md) for the mandatory full stock-client replacement release gate.


## Source gap table (2026-11-22)

Read-only source audit on branch `oc/gap-26-quest-loot` (HEAD 52749c0f). Every symbol below was
confirmed by grep against the working tree; no file, function or field is invented. "Covered" means
the source path exists, not that it was exercised. Runtime proof is called out as Blocked.

| Acceptance / behavior | Status | Source owner (file:function) | Gap or ticket |
|---|---|---|---|
| Pin an existing nearby quest and initial character/inventory state | Blocked: needs owner run | crates/benilla-app/src/ui_quest/net.rs:quest_giver_status; crates/benilla-app/src/quest_markers/query.rs (marker query) | No client "pin" feature exists; choosing a real giver/quest is a live setup act. Owner must walk to a giver in the client and record the quest id + starting inventory. |
| Gossip / questgiver window opens and lists the quest | Covered | crates/benilla-app/src/ui_gossip/mod.rs:GossipState; crates/benilla-app/src/ui_quest/net.rs:quest_greeting / quest_detail | Live open needs owner run. |
| Accept quest sends the accept command and fills a quest-log slot | Covered | crates/benilla-app/src/ui_quest/verbs.rs:QuestVerbs::accept; crates/benilla-app/src/ui_quest_log.rs (slot watch) | Slot-add confirmation is runtime (quest_trace Stage::QuestSlotAdded). |
| Objective progress (kill / item / complete) updates counters | Covered | crates/benilla-app/src/ui_quest/net.rs:quest_objective_kill / quest_objective_item / quest_objectives_complete; crates/benilla-ui/src/script/quest_log.rs:QuestSlotView.counters | Kill credit depends on issue 25 (ordinary combat); cross-slice dependency, not a gap here. |
| Loot window opens on the corpse / chest | Covered | crates/benilla-app/src/ui_loot/net.rs:on_response; crates/benilla-app/src/ui_loot/mod.rs:LootState::open | Live window paint needs owner run. |
| Take a loot item (CMSG_AUTOSTORE_LOOT_ITEM) and it lands in a bag | Covered | crates/benilla-app/src/ui_loot/calls.rs (take dispatcher); crates/benilla-app/src/wrath.rs:ActionIntent::LootTake → ClientCommand::AutostoreLootItem | Item-in-bag confirmation is runtime. |
| Group / party loot roll window and RollOnLoot vote | Covered | crates/benilla-app/src/ui_loot_roll.rs:LootRolls | Only the party-loot branch; solo loot uses the take path above. |
| Reward choice selected at turn-in | Covered | crates/benilla-app/src/ui_quest/verbs.rs:QuestVerbs::reward (chosen_reward latch) | — |
| Turn-in sends CMSG_QUESTGIVER_CHOOSE_REWARD and the reward item is pushed to a bag | Covered | crates/benilla-app/src/ui_quest/verbs.rs:QuestVerbs::complete; crates/benilla-app/src/ui_quest/net.rs:on_complete / quest_complete; crates/benilla-app/src/wrath.rs (ItemPushResult → RewardItemPushed) | Reward-in-bag confirmation is runtime. |
| Objective and reward state come from the server | Covered | crates/benilla-app/src/field_watch.rs (FieldNotice::QuestLog); crates/benilla-app/src/ui_quest/net.rs:quest_complete; crates/benilla-app/src/wrath_inventory.rs:WrathInventory::apply | Slots and counters are read from PLAYER_QUEST_LOG; reward via QuestComplete. |
| Failed / repeated interactions do not duplicate reward or loot | Covered | crates/benilla-app/src/ui_quest/verbs.rs (acted latch, pending_accepts dedup, pending_selection); crates/benilla-app/src/ui_loot/mod.rs:LootState::remove_slot; crates/benilla-app/src/ui_loot_roll.rs:LootRolls::start (duplicate roll ignored) | Source guards exist and are unit-tested; duplicate-free live behavior is Blocked: needs owner run. |
| Reconnect after the reward and confirm inventory/quest state persists | Blocked: needs owner run | crates/benilla-app/src/ui_quest_log.rs:QuestLog::clear_session (templates kept); crates/benilla-app/src/ui_quest/net.rs:on_login / on_worldport / world_enter_reset; crates/benilla-app/src/wrath_inventory.rs | Persistence is server-authoritative; the client re-reads on reconnect. Must confirm quest log + bags in a live reconnect. |
| Record protocol correctness, UI completeness and gameplay outcome separately | Covered | crates/benilla-app/src/quest_trace.rs:quest_ui_correlations / turn_in_correlations / slot_correlations / loot_vendor_correlations | Diagnostics exist; a run must collect and file the three records. |
| List uncovered quest types | Missing | (none) | No source or doc enumerates which quest types the narrow slice does not cover (escort, dungeon, raid, daily, world, auto-complete). Small doc ticket below. |

## Small tickets

No source gap blocks the core slice; the path (gossip → accept → objective → loot → turn-in →
reward push → inventory) has owners and unit tests. The remaining work is one documentation gap
and the live-only checks below.

- **Enumerate uncovered quest types (doc-only).** Files: `.scratch/project-b/issues/26-quest-loot-reward.md` (this note) or a linked note. Acceptance: a short list names the quest types the narrow path does not cover (escort, dungeon, raid, daily, world, auto-complete) and points each at a future ticket. Check: review finds every named type with a one-line rationale. No source gap, so no new owner.
- **Live-only check — accept + slot add (owner run).** Files: none (runtime). Acceptance: after accepting the pinned quest, the quest-log slot appears with the server's objective text. Check: quest_trace Stage::QuestSlotAdded recorded with no telemetry gap; screenshot of the open quest log.
- **Live-only check — loot window + item in bag (owner run).** Files: none (runtime). Acceptance: killing/ opening the pinned source shows a loot window; taking the item removes the row (Stage::LootSlotRemoved) and the item appears in a bag. Check: LootSlotRemoved and RewardItemPushed/ItemPushResult both observed; bag shows the item.
- **Live-only check — turn-in reward, no duplicate (owner run).** Files: none (runtime). Acceptance: choosing the reward fires one CMSG_QUESTGIVER_CHOOSE_REWARD, the reward lands once in a bag, and a repeated turn-in click does not add a second copy. Check: QuestCompletePacket + one RewardItemPushed; turn_in_correlations names a single ChooseReward write; bag count is one.
- **Live-only check — reconnect persistence (owner run).** Files: none (runtime). Acceptance: after the reward, reconnecting shows the same quest-log state and the reward item still in bags. Check: post-reconnect quest log and bag match the pre-reconnect snapshot; no client error.

## Uncovered quest types (2026-11-23)

The narrow gossip → accept → objective → loot → turn-in → reward path covers one outdoor, solo,
one-shot, kill/item quest. The types below are outside it. `TBD-*` values are placeholders for
future tickets, not assigned issue numbers; no runtime behavior is claimed for any row.

| Quest type | Why the narrow path misses it | Source hint | Future ticket |
|---|---|---|---|
| Escort / party-accept | Accept needs the party verdict and `SMSG_QUEST_CONFIRM_ACCEPT`; the narrow path accepts solo and never escorts. | `quest_flags::PARTY_ACCEPT`; `ui_quest_share.rs` | `TBD-ESCORT` |
| Dungeon | Instance map, reset and dungeon-group objectives; the route is one outdoor giver. | `QuestInfo.dbc` tag 81 "Dungeon" | `TBD-DUNGEON` |
| Raid | Raid group, instance and raid loot rules; the narrow path is solo with party-loot only. | `QuestInfo.dbc` tag 62 "Raid"; `quest_flags::RAID` | `TBD-RAID` |
| Daily | Daily flag, cap and reset; the narrow path has one accept/turn-in and no replay. | `ui_quest_log.rs` `flags & 0x1000`; `PLAYER_FIELD_DAILY_QUESTS_1` | `TBD-DAILY` |
| World (world event) | Zone/world-state and calendar-driven objectives, not one giver's kill/item row. | `QuestInfo.dbc` tag 82 "World Event"; `CalendarHoliday` | `TBD-WORLD` |
| Auto-complete | Granted and completed in one step, never in the log; the narrow path needs a log slot and turn-in. | `quest_flags::AUTO_REWARDED`; `_REWARD_REP` | `TBD-AUTOCOMPLETE` |
| Exploration | Completes on an area trigger; no kill/item counter to update. | `quest_flags::EXPLORATION` | `TBD-EXPLORATION` |
| Stay-alive | Survival objective with no kill/item counter. | `quest_flags::STAY_ALIVE` | `TBD-STAYALIVE` |
| Hidden rewards | Rewards ship only in `SMSG_QUESTGIVER_OFFER_REWARD`; the turn-in choice/push path is not exercised. | `quest_flags::HIDDEN_REWARDS` | `TBD-HIDDENREWARD` |
| Group / Elite | Suggested party size and party coordination; the narrow path is one character. | `QuestInfo.dbc` tag 1 "Elite"; `suggested_players` | `TBD-GROUP` |
| PvP | PvP-event/flag objectives, not creature kills or item collection. | `QuestInfo.dbc` tag 41 "PvP" | `TBD-PVP` |
| Repeatable / weekly | Replay and reset semantics; the narrow path's acted latch assumes one-shot. | giver `repeatable`; reset machinery | `TBD-REPEATABLE` |
| Vehicle | Vehicle seat/control objectives; the client currently boards no vehicle. | `gameplay.rs` "This client boards no vehicle" | `TBD-VEHICLE` |

## Evidence refresh (2026-11-24)

The issue 26 source gap table and uncovered-type inventory remain current. The landed evidence
reviewed for this refresh is `5c4786a91`, which merges the landed issue-27 ledger ancestry into the
branch, and `efdbf2a75`, which enumerates the uncovered quest types. No later landed commit supplies
new quest, loot, reward, duplicate-prevention, or reconnect runtime evidence. The existing Covered,
Missing, and Blocked classifications are therefore preserved; connected behavior remains UNKNOWN
without the prohibited live client/server run.

## Evidence refresh (2026-11-30)

Read-only source audit at `origin/main` `e63c67f06` (docs `80dd7292d`). The gap table above
remains current: the quest/loot/reward/reconnect path's later commits are fixes —
`e8596f764` (reconnect session entry), `71374b9be` (loot row, push and bag arrival separated),
`a82a94b34` (quest item push progress lines), `1eef78f60` (coin row naming) and
`f755f93ac` (title names). None adds or removes a quest, loot, reward, duplicate-prevention or
reconnect source gap. `WrathQuestSlots` still reads 12340's five-dword 25-slot
`PLAYER_QUEST_LOG` block, and the reward trace still requires `from_npc` for
`RewardItemPushed`, so a looted item cannot be counted as the turn-in reward.

The owner-run tooling tests were re-run at this checkpoint: `release-set.tests.ps1` 73 passed /
0 failed, `collect-diagnostics.tests.ps1` 29 passed / 0 failed and
`assemble-windows-release.tests.ps1` 23 passed / 0 failed. No Cargo, client, server or game data
run occurred. The Covered / Missing / Blocked classifications are unchanged; the live-only checks
still require the owner's package run.

## Queue 5 type coverage (2026-12-10)

Base `fd0929b7c`, branch `fix/26-quest-types`. This supersedes the older inventory's
implication that every row has no source path. Coverage here is a bounded client contract,
not instance, server-script, combat, reset or visible-gameplay acceptance.

New source: `benilla-ui/src/script/quest_log.rs` now treats money as a Wrath completion
constraint; a money-only daily/repeatable can complete with sufficient funds. Wrath POIs
use the reference's relaxed completion test for quests without objectives, reject expired
quests and keep escort/exploration item/count/reputation/money requirements after the
server's event-complete bit arrives. Donor 1.12 decisions are preserved.

Reference: preserved 12340 pin `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`,
`WoW/Source/Ui/QuestLog.cpp`, `IsQuestCompleteEx` (`0x005E0EA0`) and
`ComputeBlobQuestObjectives` (`0x005E2950`), both manual VERIFY. The former's argument 2
distinguishes journal completion from objective-free POI turn-in eligibility.

| Type | Current source coverage / remaining source boundary | Owner's in-game check |
|---|---|---|
| Escort / party-accept | Confirm/verdict transport already exists in `ui_quest_share.rs`. This slice fixes event-plus-other-objective POIs; metadata test preserves PARTY_ACCEPT's complete-bit gate. | Party member accepts a real escort; confirm popup names sender/quest, Yes adds the right quest. Complete escort while another item requirement is unmet; POI stays on that objective until ready. Check failure and reconnect too. |
| Exploration | Existing EXPLORATION metadata gate plus this slice's POI/funds/reputation checks; no invented kill/item credit. | Cross the real trigger; event line completes from server state, other requirements remain live, then turn in once. Reconnect preserves progress. |
| Daily | Existing daily flag, 25-slot completed-daily projection and reset clock; money-only completion is fixed here. Cap/reset enforcement stays with the server. | Observe daily marker/count, accept a real money hand-in with insufficient then sufficient funds, turn in once, verify cap/refusal and daily reset/reconnect. |
| Repeatable / weekly | Existing fresh-panel latch reset is covered by a new isolated state test; a per-panel guard is not a permanent per-quest guard. Money hand-ins share the fix. Weekly availability is server-owned. | Finish a repeatable, obtain a fresh server offer and complete a second legitimate turn-in; a repeated click on one panel gives one reward. Weekly remains unavailable until its server reset. |
| Hidden rewards | Existing DETAILS→OFFER_REWARD source path gets a focused two-panel snapshot test: no rewards before offer, real choices/rewards/money after it. | Accept hidden-reward quest, verify hidden log/detail, reveal rewards at turn-in, choose one and confirm one item push after reconnect. |
| Stay-alive | Failure/expired state already exists; new POI tests reject failed/expired event quests. STAY_ALIVE alone is not a new completion-bit gate in the 12340 reference (`flags & 6`). | Owner performs the real survival event, then a failure/death route if available; server decides success/failure, timer and retry, with no turn-in marker on failure. |
| Auto-complete / auto-reward | Objective-free POI eligibility now has the relaxed reference check. AUTO_REWARDED (flag 0x400, server grants reward without a log slot) is distinct from method-0 auto-complete and is not implemented by synthesizing slot credit. Neither lifecycle is fully covered here. | A real objective-free or auto-complete offer uses its actual server flow; an auto-rewarded quest grants once without a phantom log slot; reconnect preserves reward/state. |
| Dungeon | Generic log/tag/reward path exists; instance objectives, transfer and reset remain unproven. | Complete a real instance objective across a map transfer; verify credit, loot rules and reset/reconnect. |
| Raid | Generic RAID/tag/log path exists; raid eligibility and raid loot/instance rules remain unproven. | Use a real raid group; verify eligibility, shared credit, reward and lockout/reset behavior. |
| World event | Generic event/POI path exists; calendar/world-state-driven availability and event scripts remain unproven. | Accept during the real event, observe world-state objective changes, then check event end and reconnect. |
| Group / Elite | Suggested party size and tag are projected; PARTY_ACCEPT event coverage above does not prove group credit generally. | Verify group/elite tag and size, shared objective credit and each member's own turn-in/reward. |
| PvP | Local source slice `fix/26-pvp-objectives` retains the required-player-kill field through both templates and the UI view; full 16-bit server counters drive a `player` leaderboard line and completion. Four new focused cases and the existing decoder fixture cover the path at source only, unrun. | Perform qualifying PvP credit and verify player-count progress above 63 where available, incomplete→complete and failed states, one reward and reconnect persistence. |
| Vehicle | Still requires vehicle control/seat and objective integration; generic quest decoding is insufficient. | After that source slice, board/control the required vehicle, earn real objective credit, exit, turn in and reconnect. |

Local continuation `fix/26-six-item-objectives` retains all six collect-item wire slots,
including holes and requirements alongside four creature objectives. UI leaderboard,
completion, POI bits 4..9, held-count feeds, item toasts and abandon-item checks use the
full block. Three new cases and the expanded query fixture are unrun locally. This covers
the multi-item collection part of dungeon/raid/world-event quests; their instance/event
lifecycle still needs source-specific integration and the owner checks above.

Remaining cross-type source limits include intermediate items, exact completion-log text
and the vehicle/auto-reward lifecycles. PvP kill requirements are retained by the PvP
slice above. Do not use this
slice as evidence for those variants, even when their general quest tag is supported. The
combined branch updates the shared `wrath.rs` adapter and F10's source checkpoint only.
The original `TBD-*` labels remain future-slice placeholders, not filed issue numbers.

Added cases (unrun locally): five UI completion/POI/donor cases, one app metadata projection
case, one hidden-reward snapshot case and one repeatable panel-latch case. No Cargo,
client/server/database start, deploy, game-data mutation or process inspection was performed.
See `.scratch/project-b/handoffs/2026-12-10-26-quest-types.md` for CI and integration handoff.

Local continuation (no push, 2026-12-10):
`.scratch/project-b/handoffs/2026-12-10-26-pvp-objectives.md` records source identity,
counter width, API review, unrun Rust tests and remaining owner acceptance.
Local-only six-item handoff: `.scratch/project-b/handoffs/2026-12-10-26-six-item-objectives.md`.


