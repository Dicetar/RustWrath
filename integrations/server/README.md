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
- Batch 2 built and deployed 2026-12-10 (owner: 8 compilers, normal priority, no CI wait):
  `rw/batch2` in both clones = `rw/batch1` + `s02-04-iframe` (which carries S02-02 and S02-03),
  `s02-05` (core only) and `s03-walkcast`; mod-rustwrath from main (mana for every class, item
  data, stats, Souls state). The module junction `rw-dev\azerothcore\modules\mod-rustwrath` now
  points at the worktree `D:\Projects\wow\worktrees\server-batch2`, not `server-batch1`. Build
  scripts `rw-dev\b2-configure.bat`, `b2-build.bat`, `b2-all.bat` (`/MP8`).
  - With `/MP8` six mod-playerbots files failed with C1060 (compiler out of heap; free commit was
    ~11 GB), and the next link failed with LNK1201 on the PDB while a stale `mspdbsrv` held it.
    Rerunning the build finished the files; stopping our own idle `mspdbsrv` and moving the old
    PDB aside let the link pass. Prefer `/MP4` when other builds or games are running.
  - Deploy: `item_instance_data` (S02-02 update `_01`, then the S02-03 `ALTER` `_02`) into the
    characters DB, `mod_rustwrath.conf(.dist)` into `run\configs\modules`, then the exe and PDB
    into `run\bin` (old ones kept there as `*.batch1`). Backups: old exe, PDB and a characters
    dump in `D:\WOW\WM_BridgeLab\backups\2026-12-10-batch2`. Restart: SaveAllPlayers from a
    temporary Lua script, `Stop-Process`, the WMI Create recipe; port 8095 in ~20 s, 52 Lua
    scripts executed with no errors, rw_native verified the new PDB and its upserts work.

## Planned for the next batch

- **Mana for every class (`mod-rustwrath/src/mod_rustwrath_mana.cpp`), polish 2026-12-10.** Live in
  batch 2 and correct as deployed; these do not ship until a batch is built.
  - Guard `_ticks` with a `std::mutex` (or keep the regen state on the player). `OnPlayerUpdate`
    runs on the map update threads, `OnPlayerLogout` on the world thread; the live
    `MapUpdate.Threads = 1` makes this safe today, a second map thread would race the map.
    `mod_rustwrath_souls.cpp`'s `_lastRows` has the same pattern.
  - The martial regen tick ignores `Rate.Mana` (`RATE_POWER_MANA`) and the low-level regen boost
    that `Player::Regenerate` applies to casters; multiply the tick's gain by the same rate.
