You are working on RustWrath ticket SK01, in this worktree (branch feat/sk01-skinning-cut).

Read first, in order:
1. .scratch/project-b/issues/SK01-skinning-cut.md (your ticket; follow its Rules exactly)
2. docs/architecture/skinning-and-leatherworking.md (the design)
3. docs/architecture/fishing-and-cooking.md (the pair before this one, whose code you follow)
4. .scratch/project-b/issues/S01-00-how-server-tickets-work.md
5. The code the ticket names before changing anything.

Another agent works on the other ticket (SK01 Skinning / LW01 Leatherworking) at the same time in
another worktree: stay inside your ticket's files. Commit in this worktree as you go. Do not push.
Hard rules: no cargo, CMake, MSBuild, cl, worldserver or DB writes; nothing under
D:/WOW/WM_BridgeLab except reading its src; no Cheat Engine folders or DLLs; Lua tests with lupa
(Lua 5.2) only. Item ids and spell ids you rely on: say where you read them (and do not trust a
test mock for real game data: the last ticket's mock gave dishes the wrong food spell). Write the
handoff note the ticket names: what was done, files and functions, test results, what could not be
checked, the in-game checks for the owner.
