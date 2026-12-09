# H01-07 — RustWrath drops cached data on a live-template notice

Status: accepted live 2026-12-07; `server_rows.rs` and the `RWROW` handler are landed on `origin/main`, with item/enchant/spell refresh evidence in `handoffs/2026-12-03-h01-finish.md`. Priority: P0 (series H01, see H01-01).
Blocked by: owner follow-up only for additional server-fed table kinds. Doesn't need the DLL; runs in parallel with
H01-01 and H01-03 to H01-06. Client-only work in `crates/`.

## Goal

When the server whispers `RWNATIVE <table> <entry>` (H01-02), the RustWrath client forgets what it
cached for that entry and asks again on next use:

- items: the item query response (name, icon, tooltip data);
- game objects and creatures: their query responses;
- spells and enchants: wherever RustWrath gets their name, icon and text. If that's only the
  local `Spell.dbc` and `SpellItemEnchantment.dbc`, add a server-provided override for entries
  the server announces.

## Notes

- Find where the client keeps these caches and whether it writes a disk cache like the stock
  WDB. A stale disk entry must not win over a notice.
- Stock clients don't understand the notice. Document clearing their `Cache\WDB` instead.
- Owner builds and launches in batches: no Cargo run unless the owner asks.

## Acceptance

With the server sending a notice for an item already shown in a bag, the RustWrath tooltip
shows the new name and icon without a relog.
