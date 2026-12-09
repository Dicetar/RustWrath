# Early-enchant tooltip value

Status: parked
Owner: OpenCode / SubQ Savant
Branch: fix/enchant-early-tooltip
Issue: none
Next: yielded to the parallel session's `fix/early-enchant-tooltip`; owner picks a data route
      for the visible line (see below).

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 2, revalidated against `origin/main`
(`5788a3648`): still open. The 2026-12-07 polish handoff's gap list says tooltips show an early
row's name ("grows to 450"), not the number at the wearer's level.

## Why parked

A second OpenCode / SubQ Savant session is working the same queue on this machine: it has
branches for all five items (`fix/ranged-bow-hand-origin`, `fix/early-enchant-tooltip`,
`fix/wand-timing-fallback`, `fix/arrow-scenery-objects`, `docs/aim-while-locked`), two of them
CI-green by 12:17. One owner per ticket: this branch yields to its `fix/early-enchant-tooltip`.

## What changed here (local only, not pushed)

`crates/benilla-app/src/items.rs`, `ui_char.rs`, `ui_inspect.rs`, `ui_items/feed.rs`.

- `early_scale(level)`: the Rust mirror of `RW_ENCHANT_ROWS.scale`
  (`integrations/ale/rustwrath_enchant_rows.lua`), the curve the server applies at proc time.
- `early_now_name`: for the early rows (100658-100681), the name's full number (the one after
  the last "to") is replaced by the value at the wearer's level: "Seam Breaker: 8% Shadow,
  grows to 450" reads "Seam Breaker: 8% Shadow, now: 14" at level 10.
- The wearer's level is threaded into `enchant_lines` from the item tooltip, character pane and
  inspect surfaces; the load-time random-property table passes 0 and keeps the plain names.

This is the client-only route the other note calls not sane: it parses the server-authored
names. It works for all eight scripted early names today and is covered by tests, but a server
name change breaks it silently. The other branch's route (a machine-readable server field, or a
restart-needed `RWENCH` field) is the sturdier one; the owner should pick.

## Checks

- `rustfmt --edition 2021 --check` on the four files: clean.
- Focused tests added: the curve against the Lua table read from the file, and the name rewrite.
- Not compiled, not run: no Cargo, client or server in this loop. No CI was started for this
  branch (the code is local).
