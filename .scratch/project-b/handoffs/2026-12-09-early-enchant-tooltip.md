# Early-enchant tooltip value

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: fix/early-enchant-tooltip
Issue: none
Next: owner picks the data route for the tooltip line (a machine-readable name suffix, or a new RWENCH field, which needs a restart); the curve is ready.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 2, revalidated against `origin/main`
(`5788a3648`): it was still open. `aaf2f23fe` gave early rows their levels and loot windows, but
no client tooltip value.

## Finding: where the line is built

- The tooltip's enchant line is `crates/benilla-ui/src/script/tooltip_item/render.rs`, the slot
  loop: it prints `EnchantView.name` (or a temporary countdown) plus charges, and already knows
  the viewer's level (`req.level`, used for the red requirement line).
- `EnchantView` is built in `crates/benilla-app/src/items.rs` (`enchant_lines_quiet`) from
  `EnchantCatalog` (`crates/benilla-formats/src/item_visuals.rs`): name, flags, min level, glow.
  The catalog comes from the client's DBC plus live `RWENCH` rows, and those carry only ID,
  Flags, MinLevel and Name (`rw_native_bridge.lua`).
- The early rows are inserted with no effects (`rustwrath_enchant_rows.lua`,
  `insert_enchants`); their full value and label live only in the server scripts' family
  tables. So the client has the level and can have the curve, but not "450" or "Shadow".

## What changed

`crates/benilla-app/src/items.rs` only.

- `early_enchant_scale(level)`: the Rust mirror of `R.scale`, the same nine breakpoints and
  straight lines (3 % at 10, 18 % at 40, 33 % at 60, 100 % at 80).
- The test `the_early_enchant_curve_matches_the_server_table` reads
  `integrations/ale/rustwrath_enchant_rows.lua` with `include_str!`, parses its `SCALE` table,
  and checks every breakpoint, every midpoint between them, and both ends. A Lua change that the
  Rust does not follow fails the test.

## What is still needed for the visible line

The value and its label have to reach the client, then `render.rs` can append
`"now: {round(full * early_enchant_scale(level))} {label}"` to an early row's line (hot-patchable
once the data exists). The cheapest routes, for the owner:

1. **No client restart:** make the early rows' names machine-readable on the server (Lua only),
   e.g. a fixed `... | now <full> <label>` suffix the tooltip parses and strips. The current
   names carry the number in free text ("grows to 450", "to 700", "5th hit grows to 900, 4% HP"),
   so parsing them as they are is not sane.
2. **Clean but needs a restart:** add the full value and label to the `RWENCH` payload
   (`rw_native_bridge.lua` sends only four fields today) and read them in `EnchantCatalog`;
   that is a new field on a type held in memory, so it is a restart change under ADR-0002.

## Checks

- The curve was checked against the real Lua: the `R.scale` chunk run under lupa and compared
  with the Rust logic over levels 0-89 and 200: no mismatch. `scale(10) = 0.03`, so 450 gives
  13.5, shown as 14.
- `rustfmt --edition 2021 --check crates/benilla-app/src/items.rs`: clean.
- Source review against `origin/main` for `EnchantCatalog`'s fields, `EnchantView`, and the
  tooltip slot loop.
- Not compiled, not run: no Cargo, client or server in this loop.
- CI 48289554657: compiles; tests pass (benilla-app: 6995 passed, 0 failed, 52 ignored; `the_early_enchant_curve_matches_the_server_table` among them).
