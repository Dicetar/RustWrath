# H01-03 — Live `item_template` upsert

Status: ready to merge; source-verified; native build and live acceptance remain owner-only
Owner: Pi / Claude Opus 5.5
Branch: feat/h01-03-item-template-upsert
Issue: 8
Next: owner builds the implementation DLL and performs the BridgeLab H01-03 acceptance sequence.

## Delivered

- Added `integrations/native/rw_native/item_template.cpp`.
- Registered `rw_native.item_template.upsert(entry)` and `upsert_range(first, last)` through the
  implementation DLL export seam.
- Calls the verified BridgeLab `ObjectMgr::LoadItemTemplates` method so the running core performs
  the complete 137-column read, validation/correction pass, price-rate application, spell-category
  maintenance, and `_itemTemplateStoreFast` rebuild.
- Confirms the deployed loader does not clear `_itemTemplateStore`: it writes through
  `_itemTemplateStore[entry]`. The module snapshots the store/category index, clears only target
  nodes before the verified parse, restores unrelated values, keeps the parsed target prefix, and
  rebuilds the fast/category indexes. Existing `unordered_map` nodes therefore keep their address;
  a pointer mismatch stops that entry rather than silently replacing a live node.
- `upsert_range` follows the contract's stop-at-first-missing-row behavior and preserves the
  successful prefix.
- Returns the contract's `true, info` or `nil, reason` shape and reports item name, class,
  subclass, quality, display id, and inventory type.

## Verification

- Read-only BridgeLab source inspection confirmed the loader's full 137-column mapping, no
  `_itemTemplateStore.clear()`, in-place `unordered_map` assignment, rate application, category
  links, and fast-index rebuild.
- Read-only PDB inspection confirmed the deployed executable contains `ObjectMgr::LoadItemTemplates`
  and `ObjectMgr::GetItemTemplate` symbols used by the module.
- Solo Z.A.E.B.A.L. audit caught and corrected two issues before commit: repeated loader calls
  would otherwise compound prices and category links; range failure must retain the successful
  prefix. The implementation now snapshots/restores unrelated state and follows the range contract.
- `git diff --check` passed.
- Source registration and ownership checks passed; the module is listed only in the implementation
  target and only the implementation loader registers its export.
- Compilation: not run; repository workflow reserves native DLL builds for the owner.
- Live server/database/in-game acceptance: not run; owner presence and DB backup are required.

## Owner follow-up

Build against the exact BridgeLab source/build tree, back up the world database, deploy the stable
shim plus the new versioned implementation DLL, then run the guarded first ALE load and H01-03
acceptance: insert a brand-new item, give it to a character, use, trade, mail, and verify the
RustWrath and cleared-cache stock-client tooltips without restarting the server.
