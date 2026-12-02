# H01-02 - The live-template contract (Lua API and guarantees)

Status: in progress
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: docs/h01-02-live-template-contract
Issue: 6
Next: write integrations/native/rw_native/CONTRACT.md from the deployed server's own loaders.

## Scope

One document, `integrations/native/rw_native/CONTRACT.md`: the Lua API and the per-table
insert/replace/refusal rules that H01-03 to H01-08 code against. No loader source, no server
tree, no build, no live run.

`CONTRACT.md` belongs to this ticket after landing. Other tickets comment on issue #6 instead
of editing it.

## Inputs read

- Tickets H01-01..H01-08.
- Deployed server source `D:/WOW/WM_BridgeLab/src/azerothcore` (read-only): the five loaders,
  `DBCStorage::SetEntry`/`DBCDatabaseLoader`, `ALE::OnWorldUpdate` and `World::Update` order,
  `Player:SendAddonMessage`, `CreatureData.h`, `GameObject.h`.
- `integrations/sql/DUMMY_POOLS.md`, `integrations/ale/rustwrath_random_enchants.lua`,
  wm-project `data/specs/reserved_id_ranges.json`.
- `docs/DEVIATIONS.md` (the client's `benilla-config/cache` store, not WDB).

## Verification

- Source: contract written against the deployed loader code.
- Compilation: not applicable; no code.
- Focused check: not run.
- Live server: not run; the contract's live claims come from the loader source, and every table
  ticket keeps its own live acceptance with the owner.
- In game: not run.

## Remaining

- Land `CONTRACT.md` on main.
- Comment on #4 (H01-01) with the loader-side surface the contract needs; comment on #6 with the
  landed commit.
