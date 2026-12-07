# H01-08 — WM publishes items and spells through the live upsert

Status: accepted live and landed on `origin/main` 2026-12-07; source branch was `feat/h01-08-wm-live-publisher`, and the typed ALE lane plus item/spell/link/quest-reward proof are recorded in `handoffs/2026-12-03-h01-finish.md`. Priority: P0 (series H01, see H01-01). Work happens in wm-project
(`D:\Projects\wow\server\wm-project`, `Dicetar/wow-wm-project`).
Blocked by: H01-02 (contract). Live proof is blocked by H01-03 (items) and H01-05 (spells).

## Goal

WM's managed item publishing (`wm.items.live_publish`, `docs/ITEM_SLOT_PIPELINE_V1.md`) and its
spell slot publishing stop depending on a server start or `.reload item_template` (which this
core doesn't have). After writing the row, they ask the server to call
`rw_native.<table>.upsert(entry)` and treat the result as the publish outcome.

## Notes

- WM's boundary: the DB is the seam, and the LLM never mutates directly (wm-project `AGENTS.md`,
  "no freeform SQL / GM-command / direct LLM mutation lanes"). The upsert request has to go
  through an existing typed lane, for example a small ALE handler that WM triggers through the
  native action bus or a request row it watches. Pick the one that matches WM's current action
  contracts. Don't add a raw command lane.
- Rollback (`wm.items.rollback`) has to use the same upsert, after restoring the snapshot row.
- Keep WM's outcome labels: `WORKING` only after a live proof.

## Acceptance

`wm.items.live_publish --mode apply` puts a new managed item into the running server. A
character can receive it as a quest reward right away, with no restart.
