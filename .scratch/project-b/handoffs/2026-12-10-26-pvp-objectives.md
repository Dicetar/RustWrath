# Ticket 26 — PvP quest objectives

Superseded at publication by `fix/26-quest-objectives`; this original local branch stays
unpushed. See `2026-12-10-26-quest-objectives.md` for the combined repair and current handoff.

Status: ready to merge
Owner: Codex / Sol
Branch: fix/26-pvp-objectives
Issue: 26
Next: Integrator merges this local branch; owner verifies real PvP credit and reward persistence.

Local only: `D:/Projects/wow/worktrees/26-pvp-objectives`, from fetched origin/main
`9fc18d1ce`. No push authorized or performed; integrator owns the single publication.

The previously discarded required-player-kill query word now reaches the shared template,
app adapter and UI record. The first server counter gates completion and supplies a
QUEST_PLAYERS_KILLED leaderboard row of kind `player`, after normal objectives and before
reputation. PvP-only quests no longer pass objective-free POI completion with zero credit.
Wrath counters retain all 16 bits; the donor descriptor projection alone caps them at 63.
Donor decoding seeds no PvP requirement and widens its existing 6-bit counts losslessly.
The WDB cache retains raw query bodies, so no cache wire/schema change is introduced.

Reference: preserved 12340 pin e67b6ffef23655dc7da061cb2d36b7963f6ef71a at
`D:/Projects/wow/reference/wowdecomp-reference`, `WoW/Source/Ui/QuestLog.cpp`,
IsQuestCompleteEx 0x005E0EA0 and the QUEST_PLAYERS_KILLED leaderboard branch; four
16-bit counters are the existing 12340 five-dword quest-slot layout. No source copied.

Four focused Rust cases added (counter width, template→UI projection, PvP text/completion/
failure, mixed line ordering); existing query-layout test now uses a nonzero 70-kill word.
Not run locally. Standalone rustfmt checks and diff whitespace check only. New API uses
were reread: counters u16→u32/i64 explicit conversions; ScriptValue flag remains 1/nil;
UiScript model_ref/model_mut, run/eval and existing seat/slot helpers; all QuestTemplate
constructors and the raw→shared→view adapters updated. No Cargo or CI commands.

Owner checks: qualifying PvP kills update the real `player` row, completion waits for the
required total (including >63 if available), failure wins, turn-in grants once and reconnect
retains state/reward. Vehicle, six-item/intermediate objectives and exact completion text
remain separate source work. DeepSeek fishing/cooking/ALE/Forge.xml files and ticket 27
are untouched. No owner-run acceptance is closed by this source slice.
