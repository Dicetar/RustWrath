# Quest auto-complete and auto-reward lifecycle

Status: ready for integrator; source coverage, owner acceptance open
Owner: Sol
Branch: fix/26-quest-auto-lifecycle
Worktree: C:\Users\Qraag\.codex\worktrees\26-quest-auto-lifecycle\client
Base: freshly fetched origin/main 850d68d0f

Method-0 auto-complete and flag-0x400 auto-reward remain distinct. The existing active /
one-click selection sends CompleteQuest without requiring a log slot; progress and reward
panels provide their own per-panel duplicate guard. No synthetic AcceptQuest, log slot,
objective credit, item or money mutation is introduced. Automatic completion packets already
reach completion messages/fanfare without a panel. A new focused hosted-VM case exercises
active selection, request reward and choose reward with a Wrath VM and an empty log.

Closed source gap: Wrath completion packets omit fixed reward items. The existing completion
handler now queues four lazy fixed-item slots when no item list is supplied; each resolves
through the existing QuestLog query cache, then Items cache. Empty slots drop, cache misses
wait, newly discovered item ids query once, and resolved lines retire. Donor packets carrying
an explicit item list keep that list, followed by the chosen reward. This is presentation of
the server's completion, never client inventory mutation. AUTO_REWARDED works without a
giver/detail/offer panel; flags alone never manufacture completion.

Reference: preserved 12340 pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a,
Object/ObjectClient/Player_C.cpp QuestCompleteCallback 0x006D0E10 and
OnQuestGiverQuestComplete 0x006D1110. The callback reads four fixed rewards from QuestCache
after the completion packet, then the chosen reward. QuestFrame.cpp QueryQuest 0x0058CC20
and CompleteQuest 0x0058CCB0 select by menu state. No reference source or game data copied.

Three focused Rust cases added: slot-free hosted auto-complete command sequence with
per-panel dedup; automatic completion without a panel/accept; late quest/item caches,
fourth reward slot and no replay. Existing donor message-order test adjusted for lazy
fixed slots when no packet items exist. Tests and compilation NOT RUN (no Cargo/rustc).
Standalone rustfmt --check and git diff --check pass. API reread includes Client helpers
new/open/run/sent, with_target(Wrath335), World run_system_once_with, Resource initialization,
QuestTemplate rewards [(u32,u32);4], Items::insert_template(u32,Option<ItemInfo>), Ask::at's
New/Event behavior, all QuestLine match arms and ClientCommand query field names.

Owner checks: a real method-0 offer turns in without acceptance/log insertion; repeated
clicks produce one reward. A real AUTO_REWARDED grant needs no phantom panel/log slot;
fixed/chosen rewards, currency and XP agree with authoritative inventory/fields. Repeat
through reload/reconnect and a chained offer. F10 remains PARTIAL. The existing chain
panel-close decision still uses the template present at packet arrival (cache-miss chain
handling remains source work); honor/talent/arena reward presentation and exact completion
text are separate gaps. Vehicle, intermediate objective items and all live acceptance remain.

Only ui_quest/lines.rs, net.rs, verb_tests.rs plus issue/ledger/handoff documentation changed.
No reserved files, launches, process inspection, build, deploy or CI watch/rerun commands.
Merge origin/main and rustfmt checks precede the single final push; integrator reads CI.
