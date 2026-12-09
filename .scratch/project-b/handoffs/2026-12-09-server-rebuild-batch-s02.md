# Server rebuild batch: the unbuilt S02 patches listed in order

Status: written, not built or run. `server-rebuild-batch.md` now opens with "Next owner build:
the S02 batch (2026-12-09)".

- Unbuilt patches, in order: core and mod-ale S02-02, then S02-03, then S02-04, then core-only
  S02-05. Dependencies are named (S02-03 after S02-02, S02-04 after S02-03 and S01-02).
- Batch 1 (S01-02, S01-03 with S01-07, S01-04, S01-05, S02-01) is recorded as built and
  deployed on 2026-12-09 12:37, per `integrations/server/README.md`, so it is not repeated.
- Characters-DB SQL before the exe: `2026_12_09_01_rustwrath_item_data.sql` (S02-02 table)
  then `2026_12_09_02_rustwrath_item_data_stats.sql` (S02-03 ALTER). The S01-05 affix table
  went in with batch 1.
- S02-06 and S02-07 are named as not server-exe work (ALE Lua; S02-07 also a client build).

What needs a server build: everything above - nothing was compiled, no server or DB touched.
