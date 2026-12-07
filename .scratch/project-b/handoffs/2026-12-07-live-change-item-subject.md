# A live-change subject for tickets 10 and 30

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/live-change-item-subject
Issue: none
Next: Owner decides the subject and the sanctioned WM selector; then tickets 10 and 30 can be run.

## What this is

Queue item 8 of the 2026-12-07 ticket run: tickets 10 and 30 lost their subject when Spellwright
was scrapped on 2026-12-05 and need a live-changeable behaviour to prove A→B→rollback. This is a
design note only — **proposed, for owner decision** — under
`docs/architecture/live-change-item-subject.md`.

## The proposal

An `item_template` row replace on spare entry `861000`: A (name + a +5 stat) → B (name + the
same stat at +8) → rollback to A. It is the only H01 table that allows in-place replace
(`CONTRACT.md`: live `Item` objects read the new values), the H01-07 `RWNATIVE` notice drops the
client's cached record (proven 2026-12-03 on item 810900 without a relog), and WM's H01-08 lane
(`wm.items.live_publish --mode apply`) already published an item live on 2026-12-03 — so WM owns
the selection and the rollback, which is ticket 30's requirement.

The note includes the owner run sheet (before/after PID and exe SHA-256, A/B/rollback hovers, a
deleted-row refusal proving A stays usable) and an explicit statement of the limit: an item row
is read-through, so it cannot prove Spellwright's "running A instance completes on A" in-flight
pin. If the owner needs that semantic it belongs to the client content revision path (ticket 32).

## Changes

- New `docs/architecture/live-change-item-subject.md` (proposal, run sheet, limits, decision).
- Dated status lines on tickets 10 and 30 pointing at it.

## Checks run

- Read `integrations/native/rw_native/CONTRACT.md` (item replace semantics, refusals, notice
  lane, id bands), the 2026-12-03 H01 finish note's live-run evidence, and H01-03/H01-06.
- No Cargo, client, server or database command; no file outside this worktree was written.
  Markdown-only push, so no CI run is expected.

## What is left

The owner's decision (accept the item subject, name another, and pick the sanctioned WM command),
then the owner-run proof itself for tickets 10 and 30. No agent-doable code follows from this note.
