# RustWrath server C++ (S01 and later)

The owner lifted the hotpatch-only rule for a while on 2026-12-09. Server C++ is planned in
batches and built once per batch; the plan is `docs/architecture/server-rebuild-1.md`.

## What lives here

- `mod-rustwrath/` — our AzerothCore module (scripts, commands, custom packets). Linked into the
  server's `modules` folder as `mod-rustwrath`.
- `patches/mod-ale/*.patch` — our changes to mod-ale (new Lua methods and hooks), in apply order,
  against mod-ale `1ab53ba`.
- `patches/core/*.patch` — our changes to the AzerothCore core, in apply order, against branch
  `rw/base` of the dev clone (core `5e741c3` plus the live BridgeLab local edits).

## The dev tree (not the live server)

`D:\Projects\wow\server\rw-dev\` holds the working copies agents edit:

- `azerothcore\` — a clone of the live core. Branch `rw/base` = `5e741c3` + a commit with the
  live checkout's uncommitted local edits (snapshot 2026-12-09). Its `modules\` folder links to
  the live modules, except `mod-ale` (the clone next to it) and `mod-rustwrath` (this folder).
- `mod-ale\` — a clone of the live mod-ale, branch `rw/base` at `1ab53ba`.

Each ticket works on its own branch in a `git worktree` of the clone it changes (for example
`git -C D:\Projects\wow\server\rw-dev\mod-ale worktree add ..\wt\S01-02 -b s01-02 rw/base`),
commits there, and exports its patch into `patches/`. Agents never edit
`D:\WOW\WM_BridgeLab\src` (the live source) and never build; the coordinator merges the ticket
branches, compiles the batch in its own build folder, and deploys only when the owner picks the
time.

## Building a batch (owner rule: at most 2 compilers, low priority, owner's OK first)

- Merge the ticket branches into `rw/batch<N>` in both clones (`azerothcore`, `mod-ale`).
- Build from short paths: `D:\ac` links to `rw-dev\azerothcore`, `D:\acb` to `rw-dev\b1`. From
  the long dev path the worldserver resource step overflows the 32,000-character command line
  (459 include folders).
- `rw-dev\b1-configure.bat` and `rw-dev\b1-build.bat` hold the exact commands. The build sets
  `_CL_=/MP2` (the core's own `/MP` would use every core), passes `/m:1` to MSBuild, and is
  started with `start /low` so every compiler runs at Idle priority.
- Batch 1 (S01-02, -03, -04, -05, -07, S02-01, junk-to-gold off) built on 2026-12-09:
  `D:\acb\bin\RelWithDebInfo\worldserver.exe`. Two compile fixes went into S01-03/S01-07
  (SummonGuardian's current core names; a `CollectGarbage` specialization for `AuraEffect`).
- Deployed 2026-12-09 12:37: affix table first (characters DB), then the exe and PDB into
  `run\bin`, the Lua into `lua_scripts`. Backups (old exe, PDB, forge Lua, characters dump) are in
  `D:\WOW\WM_BridgeLab\backups\2026-12-09-batch1`. rw_native verified the new PDB and loaded
  (S01-09 needed no rebuild). Wait for the old process to release `worldserver.exe` before
  copying: the first copy failed on the lock.
- Waiting for the next batch: S03-01 walk-cast (`patches/core/S03-01-walk-cast.patch`,
  `patches/mod-ale/S03-01-walk-cast.patch`; dev branches `s03-walkcast` in both clones, worktrees
  `rw-dev\wt\S03-01-core` and `rw-dev\wt\S03-01-ale`). Not built. Without it the Souls cast keeps
  the feet planted; with it the server sends `WALKCAST 1` and the client walks while casting.
