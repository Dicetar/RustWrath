# S01-00 — How a server C++ ticket is worked (read first)

Plan: `docs/architecture/server-rebuild-1.md`. Layout: `integrations/server/README.md`.

1. **Where you edit.** Never `D:\WOW\WM_BridgeLab\src` (the live server source). Make your own
   git worktree of the dev clone your ticket changes, on a branch named after the ticket:
   - mod-ale: `git -C D:/Projects/wow/server/rw-dev/mod-ale worktree add D:/Projects/wow/server/rw-dev/wt/S01-NN -b s01-NN rw/base`
   - core: `git -C D:/Projects/wow/server/rw-dev/azerothcore worktree add D:/Projects/wow/server/rw-dev/wt/S01-NN-core -b s01-NN rw/base`
   - mod-rustwrath and Lua and client code: a RustWrath worktree under `D:/Projects/wow/worktrees/`,
     branch `feat/s01-NN-<name>` from `origin/main`.
   If the ticket names a later base branch (for example `s01-02`), branch from that instead.
2. **Do not build or run anything server-side.** No CMake, no MSBuild, no worldserver, no DB
   writes. The coordinator compiles the merged batch. Read the code you call: every core function,
   field and enum you use must exist in this tree (cite file:line in your note). Keep to the
   existing style (AzerothCore C++17, 4-space indent; ALE method docs in the `/** ... */` form
   ALE uses, since its docs are generated from them).
3. **Commit** in your worktree with a clear message. Then export your patch:
   `git -C <your worktree> format-patch rw/base --stdout > <RustWrath worktree>/integrations/server/patches/<mod-ale|core>/S01-NN-<name>.patch`
   (or from your base branch if you branched from one).
4. **Lua face and checks.** Every C++ feature gets the Lua (ALE) call that uses it. Where the rule
   lives in Lua, write a lupa lua52 test with a mock like `integrations/ale/audit/forge_test.lua`.
   Never load anything from a Cheat Engine folder.
5. **Note.** Write `.scratch/project-b/handoffs/2026-12-09-S01-NN-<name>.md` in your RustWrath
   worktree: what changed (files, functions, cited core lines), what was not compiled or run, open
   questions, how to check it in game after deploy. Commit it there; do not push. The coordinator
   reviews, merges and pushes.
6. Stop and write the open question in the note if the ticket's design does not fit the code.
