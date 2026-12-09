# Early-enchant tooltip value

Status: in progress
Owner: OpenCode / SubQ Savant
Branch: fix/enchant-early-tooltip
Issue: none
Next: mirror `R.scale` in Rust and show an early row's value at the wearer's level.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 2, revalidated against `origin/main`
(`5788a3648`): still open. The 2026-12-07 polish handoff's gap list says tooltips show an early
row's name ("grows to 450"), not the number at the wearer's level.

## What changed

`crates/benilla-app/src/items.rs` and the tooltip call sites.

- `early_scale(level)`: the Rust mirror of `RW_ENCHANT_ROWS.scale`
  (`integrations/ale/rustwrath_enchant_rows.lua`), the curve the server applies at proc time.
- `early_now_name`: for the early rows (100658-100681), the name's full number (the one after
  the last "to") is replaced by the value at the wearer's level: "Seam Breaker: 8% Shadow,
  grows to 450" reads "Seam Breaker: 8% Shadow, now: 14" at level 10.
- The wearer's level is threaded into `enchant_lines` from the item tooltip, character pane and
  inspect surfaces; the load-time random-property table passes 0 and keeps the plain names.

## Checks

- Source review against `origin/main`.
- Focused tests added: the curve against the Lua table read from the file, and the name rewrite.
- Not compiled, not run: no Cargo, client or server in this loop.
- CI: not run yet.
