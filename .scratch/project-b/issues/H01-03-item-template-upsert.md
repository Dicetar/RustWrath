# H01-03 — Live `item_template` upsert

Status: accepted live 2026-12-07; BridgeLab v5 item upsert and later WM quest-reward proof are recorded in `handoffs/2026-12-03-h01-finish.md` and `integrations/native/rw_native/README.md`. Priority: P0 (series H01, see H01-01).
Blocked by: H01-01 (loader skeleton and symbol resolution), H01-02 (contract).
Runs in parallel with H01-04, H01-05 and H01-06. It owns one DLL file, `item_template.cpp`, and
its registration line.

## Goal

`rw_native.item_template.upsert(entry)` makes a new `item_template` row usable on the running
server: it can be added to bags, looted, traded, mailed and used, and `RegisterItemEvent` works on
it.

## Notes

- Store: `ObjectMgr::_itemTemplateStore` plus the fast index `_itemTemplateStoreFast`, which has
  to grow when an entry is past its end. Follow exactly what `ObjectMgr::LoadItemTemplates` does
  for a row, including the post-load fixups other loaders run for items: item set and spell
  links, and any `ItemTemplate::InitializeQueryData`-style precomputed packet data.
- Pointers to templates are kept by live `Item` objects. Insertion must never move existing
  templates. `unordered_map` keeps its nodes in place on rehash; check what the fast index holds.
- Replace (an entry already loaded): follow H01-02's rule. The first useful case is renaming a
  dummy-pool item (`integrations/sql/DUMMY_POOLS.md`, 800000–809999) before anyone holds one.

## Acceptance

On BridgeLab, with the owner present: insert a brand-new entry, give it to a character
(`player:AddItem`), use, trade and mail it, and get a correct tooltip on the RustWrath client
(after H01-07) and on a stock client with a cleared cache. Nothing restarts.
