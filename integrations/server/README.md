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
