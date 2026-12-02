# H01-07 - RustWrath drops cached data on a live-template notice

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/h01-07-client-cache-refresh
Issue: 7
Next: land on main; then the owner's client run with a real RWNATIVE item notice.

## Scope

Client-only. The server's `RWNATIVE <table> <entry>` addon whisper (H01-02 contract,
`integrations/native/rw_native/CONTRACT.md`) tells the client a template changed. This ticket
makes the client forget its cached copy so the next use asks the server again.

## What exists now

- `crates/benilla-app/src/live_templates.rs`:
  - parses `prefix TAB message`, accepts exactly the five contract table names and one positive
    integer entry, rejects unknown prefixes/tables/trailing words;
  - evicts the record from the ask-once caches: `Items` + `ItemNames` for `item_template`,
    `NameCache` (creature store, keyed by entry) for `creature_template_model`,
    `GameObjectTemplates` (keyed by entry) for `gameobject_template`;
  - marks the matching persisted store for an immediate write (`WdbFile::write_soon`), so the
    eviction reaches `benilla-config/cache/<realm>` on the next save tick instead of waiting out
    the ten-second debounce and never leaving a stale record for a relog to load;
  - registers a second `SessionEventKind::Chat` handler beside the chat window's own; the stock
    `CHAT_MSG_ADDON` firing for Lua addons is untouched.
- `crates/benilla-app/src/wdb.rs`: `WdbFile::write_soon` (three lines) and the doc for why.
- `crates/benilla-app/src/lib.rs`: `mod live_templates;`.
- `crates/benilla-app/src/ui_chat/net.rs`: one registration call.
- Unit tests: the parser's five table names, the rejection cases, item-name eviction, an uncached
  entry not reported as evicted, a game-object template eviction, and a DBC notice evicting nothing.

## Known gap (named, not hidden)

`spell_dbc` and `spellitemenchantment_dbc` notices are parsed and logged but change nothing.
This client reads spell and enchant data only from the local `Spell.dbc` and
`SpellItemEnchantment.dbc`; there is no server-fed row to drop or refresh. H01-05/H01-06's client
half must ship the row (or a payload the client can apply) before a live spell/enchant can be
shown. The acceptance for this ticket is the item tooltip, which this path covers.

## Verification

- Source: written; no local Cargo run (owner rule / this campaign's skip-verification instruction).
- Compilation: not run locally; the one CI run on the landing push is the compile gate.
- Focused check: the unit tests above run in that CI run.
- Live server: not run; the server half (H01-03..H01-06) is not built yet.
- In game: not run.

## Remaining after landing

- The owner/client run with a real `RWNATIVE item_template <entry>` notice, once the server half
  exists.
- H01-05/H01-06 client-side spell/enchant rows, as above.
