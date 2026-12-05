# Route model and liquid census (C05/C06 blockers)

Status: ready to merge
Owner: OpenCode / DeepSeek V4.1 Flash (free-model subagent audits)
Branch: audit/p0-route
Issue: 19 (ticket 3, `oc/c05-c06-blocker-record`)
Next: issue 20 / issue 21 source slices; the visible route gate still needs the owner's run

Base: `41a435e90` (the route-pin and provenance docs tip).

## Problem

Issue 19's acceptance line 6 needs the still-unresolved route model and liquid dependencies
recorded as the C05/C06 blockers. Issue 05's OPEN children were stale, and nothing said which
route assets the stock `base` profile can and cannot serve.

## Change

- New record: `.scratch/project-b/checkpoints/2026-12-01-route-model-liquid-census.md`.
- Issue 19: line 6 ticked with the record link, plus a ticket-3 result section.
- Issue 05: status refreshed against HEAD; three stale OPEN children closed with source
  pointers, the owner-run load-order item kept open.
- Completion index: the C05/C06 sentence now links the same record.

## Evidence

Read-only, no Cargo/client/game-data write. Resolution through `benilla_formats::Chain::open`
via the existing `mpqx` binary over two chains: the live `wm-hd` Data dir, and a hardlinked
`base` dir naming exactly the sixteen `docs/profiles/base.mpqlist` archives.

- 75 `MMDX` models + 8 `MWMO` roots on tile `(32,48)`; all resolve in `base`; all 75 M2s are
  `MD20` v264 in both profiles; 75/75 external `{stem}00.skin`; 0/75 need external `.anim`.
- 76 of 83 roots byte-identical across profiles; 7 `wm-hd` HD M2 replacements; all 8 WMO roots
  identical with identical group sets (326 group files, all present in both).
- Nine-tile liquid: 2304 `MCNK`, 313 active `MH2O` subchunks over seven tiles, all `LiquidType` 5,
  zero `MCLQ`, zero `MCSE`; two tiles carry no liquid chunk at all.
- Sixteen terrain textures: `base` serves stock `common.mpq` art for all; `wm-hd` overrides 15
  from `patch-6.mpq`.
- `CreatureModelData.dbc` differs by profile (1490 vs 1331 rows) and `CreatureDisplayInfo.dbc`
  too (8034 rows); `LiquidType.dbc`, the 22 human-male external animations and the six route
  NPC displays' model/skin/textures resolve in both profiles.

## Boundaries

No pixels, scale, orientation, collision or liquid-height query were exercised; those stay the
owner-run half of issue 19 acceptance line 4 and become C05/C06 acceptance work. The record does
not close the route gate.
