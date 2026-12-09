# Queue 3 summary - DeepSeek (OpenCode): S02-02, S02-03, S02-04

Date: 2026-12-09. Queue: `docs/2026-12-09-queue-3.md`. Rules: S01-00. All three branches are
stacked in order (S02-03 on S02-02, S02-04 on S02-03) because each uses the previous one's
server API, as the roadmap's order says. Each has its own RustWrath worktree and its own
handoff under `.scratch/project-b/handoffs/`.

| Ticket | Branch | Server patches | State |
|---|---|---|---|
| S02-02 Item instance data | `feat/s02-02-item-instance-data` | `core/S02-02-item-instance-data.patch`, `mod-ale/S02-02-item-instance-data.patch` | written, not compiled |
| S02-03 Custom stats | `feat/s02-03-custom-stats` | `core/S02-03-custom-stats.patch`, `mod-ale/S02-03-custom-stats.patch` | written, not compiled |
| S02-04 Souls server checks | `feat/s02-04-souls-server-checks` | `core/S02-04-souls-server-checks.patch`, `mod-ale/S02-04-souls-server-checks.patch` | written, not compiled |

Server branches: core `s02-02` -> `s02-03` -> `s02-04` and mod-ale `s02-02` -> `s02-03` ->
`s02-04` in the rw-dev clones; each patch is exported against the previous ticket's branch.
Apply in that order after the current `rw/batch1`.

## What is done

- S02-02: `item_instance_data` (grade, maker, item level bonus) beside the affix table, loaded
  once at startup, saved/deleted with the item; `Item:GetData/SetData`; `item_data` rows from
  mod-rustwrath over the RW channel (or the whisper fallback); the forge writes grade and maker
  and sends mail data; the client stores the row, uses it for the quality, the "Made by" line
  and a `+N Item Level` tooltip line.
- S02-03: `RustWrath::Stats` (base + named modifiers, Poise/Souls Stamina/Craft Focus);
  `Unit:GetRWStat/AddRWStatMod/RemoveRWStatMod`; the three stat columns in the item data; the
  equipped-item source and `rwstat` rows in mod-rustwrath; the client row store and the
  `GetRWStat` Lua global for the character sheet.
- S02-04: `RustWrath::Souls` (stamina pool and regen, roll i-frames, attack window, poise
  buffer), tuned from Lua; the RWSouls player methods; the core tick, rows and HUD stamina in
  mod-rustwrath/client; `rustwrath_souls.lua` now validates hits, rolls, dodges and poise
  against the server.

## What is left (for the coordinator / a later ticket)

1. **Design notes need the coordinator's check** (the roadmap asks for it before code): the
   choices are written up in each handoff - fixed item-data columns, core-side stat/souls tables
   because mod-ale and mod-rustwrath cannot link, and the stamina + i-frames first slice.
2. **No compilation.** No C++ was compiled (the batch build is the first), no cargo, no
   worldserver or client. The Lua only passed lupa `load`, the Rust only rustfmt.
3. **Deploy order:** S02-02 SQL, then S02-03's ALTER, then the worldserver exe.
4. **In game:** the checks are in the handoffs; the owner drives combat.
5. **Known gaps:** no automatic aura -> stat source (scripts call `AddRWStatMod`), Craft
   Focus has no HUD surface, the i-frame verdict check is at verdict time rather than the
   strike's deadline, and only the nearest target of a hit is validated.
6. S02-05, S02-06 and S02-07 are ClaudeJr's; no file of theirs was touched. The shared risk is
   `integrations/server/mod-rustwrath/src/mod_rustwrath_loader.cpp` and the RWROW table names,
   which both queues extend; the rows are additive per table name.

## Ticket status lines fixed in passing

S01-02, S01-03/04/07, S01-05, C01 and S02-01 are marked done in their issue files (they were
already on main).
