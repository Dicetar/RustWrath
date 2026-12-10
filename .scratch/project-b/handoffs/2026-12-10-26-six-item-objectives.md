# Ticket 26 — multi-item collection quests

Superseded at publication by `fix/26-quest-objectives`; this original local branch stays
unpushed. See `2026-12-10-26-quest-objectives.md` for the combined repair and current handoff.

Status: ready to merge
Owner: Codex / Sol
Branch: fix/26-six-item-objectives
Issue: 26
Next: Integrator combines local quest branches; owner verifies a real six-item quest.

Local only: `D:/Projects/wow/worktrees/26-six-item-objectives`, from fetched origin/main
`f56c518a1`. No push, Cargo or CI command. This branch is independent of the local PvP
branch; combine both fields/consumers when resolving their shared quest files.

The full six-slot Wrath collect block survives query→shared template→UI projection,
including empty wire slots. Four creature rows can coexist with all six required items.
Required-item enumeration backs completion, item leaderboard text/count, POI indices 4..9,
held inventory feeds, item-add toasts/QUEST_LOG_UPDATE and abandon-item warnings. Donor
records and old synthetic fixtures still use their four objective quads via a fallback.
The four-slot projection remains for compatibility; it is no longer the collect-item owner.

Reference: preserved 12340 checkout `D:/Projects/wow/reference/wowdecomp-reference`,
pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a, QuestLog.cpp IsQuestCompleteEx 0x005E0EA0
and ComputeBlobQuestObjectives 0x005E2950: six collect slots versus four creature counters.
The existing Wrath query decoder already reads six pairs; no packet format or game data changed.

Three focused cases added: sixth item toast; all-six completion and final POI bit; four
creatures plus sparse item-slot indices. The existing query-layout fixture now has nonzero
slots 5/6 and checks holes. Rust cases are not run. rustfmt --check and diff whitespace
checks only; methods/types and constructors reread against source. required_item_pairs
is a public iterator over (u32,u32), no borrowed return escapes its template; full vectors
preserve indices. UiScript model_ref/model_mut, run/eval, set_quest_item_counts and existing
fixture/POI helpers are reused. Every QuestTemplate initializer and both app adapters updated.

Owner checks: a real multi-item quest (dungeon/world-event variant where available) shows
every requirement, slots 5/6 update from bags, completion/turn-in waits for all six, item
rewards persist after reconnect, and abandon warns only for quest-bound items not needed
by another quest. This does not prove dungeon/raid/reset/calendar or vehicle lifecycles.
Intermediate drop items, exact completion text and other inventory-type gaps remain.
DeepSeek fishing/cooking scripts and Forge.xml, and ticket 27, are untouched.
