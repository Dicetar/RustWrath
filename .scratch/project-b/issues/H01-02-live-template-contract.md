# H01-02 — The live-template contract (Lua API and guarantees)

Status: active and landed 2026-12-07; contract is present at `integrations/native/rw_native/CONTRACT.md` and is cited by the landed H01 implementation. Priority: P0 (series H01, see H01-01).
Blocked by: owner live follow-up for any contract changes. Runs in parallel with H01-01. H01-03 to H01-08 code against this contract.

## Goal

One short document, `integrations/native/rw_native/CONTRACT.md`, that every H01 worker codes
against, so they can work at the same time without stepping on each other. Changes after it lands
go through this ticket's owner.

## What it fixes

- **Calls**, one per table, all of the same shape: `rw_native.<table>.upsert(entry)` reads that
  entry's row from the world DB and inserts it into the running server's store, or replaces it.
  Tables: `item_template`, `gameobject_template`, `creature_template_model`, `spell_dbc`,
  `spellitemenchantment_dbc`. Batch form: `upsert_range(first, last)`. Returns `true` or
  `nil, "<reason>"`. Never throws into the caller.
- **Insert vs replace.** Insert (a new entry) is the main use and must be safe. Replace (an
  entry that's already loaded) has to say what happens to objects already using the old row:
  items in bags, spawned objects and creatures, auras that are running. Define it per table:
  allowed fields, fields that are refused, or "replace refused while in use".
- **Validation:** the same checks the core's own loader applies to that row (as in
  `ObjectMgr::LoadItemTemplates` and the other loaders). A row the loader would reject is refused
  with the loader's reason.
- **Thread and timing:** world update thread only, called from ALE. Upserts don't happen during
  a map update.
- **Telling clients:** after a successful upsert the server tells connected RustWrath clients
  that `<table> <entry>` changed, over an addon whisper with the prefix `RWNATIVE`, so they drop
  cached data and query again (H01-07). Stock clients keep their WDB cache: document clearing it.
- **Logging:** one `[rw_native]` server log line per upsert, with table, entry and result.
- **Who may call it:** ALE scripts and WM's publisher (H01-08). There is no GM command at first.

## Acceptance

`CONTRACT.md` is landed and covers every table above, with insert and replace rules, refusal
reasons and the client notice. H01-03 to H01-08 cite it.
