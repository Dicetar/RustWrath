# Early-enchant tooltip value

Status: in progress
Owner: OpenCode / SubQ Savant
Branch: fix/early-enchant-tooltip
Issue: none
Next: mirror R.scale in Rust with a test pinned to the Lua table, and record the missing data.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 2, revalidated against `origin/main`
(`5788a3648`): still open. `aaf2f23fe` gave early rows their levels and loot windows, but no
client tooltip value.

## Finding

- The tooltip's enchant line is built in `crates/benilla-ui/src/script/tooltip_item/render.rs`
  (the slot loop). It prints `EnchantView.name` (or a temporary countdown) plus charges, and
  already knows the viewer's level (`req.level`, used for the red requirement line).
- `EnchantView` is built in `crates/benilla-app/src/items.rs` (`enchant_lines_quiet`) from
  `EnchantCatalog` (`crates/benilla-formats/src/item_visuals.rs`): name, flags, min level,
  glow. The catalog comes from the client's DBC plus live `RWENCH` rows, and those carry only
  ID, Flags, MinLevel and Name (`rw_native_bridge.lua`).
- The early rows are inserted with no effects (`rustwrath_enchant_rows.lua`,
  `insert_enchants`); their full value and label live only in the server scripts' family
  tables. So the client has the level and can have the curve, but not "450" or "Shadow".
