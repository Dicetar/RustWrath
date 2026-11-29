# Nightly: candidate receipt and relog evidence

Status: ready to merge (tools/docs; one final CI run)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/alpha-run-evidence
Issue: none
Next: the owner assembles the first candidate with the receipt; the runtime route remains the gate

Base: `origin/main` `0663f1fc5fcbbca34a20fec5d106dc21bbbeb2cd`.

## Problem

The first owner run needs two things the tools did not produce:

1. A copy-ready identity for the candidate. The manifest had the hashes, but the owner had to
   compute the manifest SHA-256 and hand-edit the tester command from the docs.
2. A relog reading. The snapshot retained `SessionEnded`, journal and item rows, but the
   collector printed only header summaries; the tester had to infer whether the client recorded
   a post-reconnect re-read.

## Change

### Candidate receipt (assembly)

- `assemble-windows-release.ps1` prints a candidate receipt after a verified assembly: version,
  directory, manifest SHA-256, all six file hashes, the tester command and the collector command.
- `-ReceiptPath <absolute path>` writes the same receipt outside the candidate. A path inside
  the candidate is refused, so the six-file inventory stays exact; an existing receipt is never
  overwritten. The receipt path is validated before the destination is created.
- The receipt states the `dev`-feature snapshot requirement so a log-only player build is not
  mistaken for a diagnostic-capable candidate.

### Relog evidence (collector)

- `collect-diagnostics.ps1` reads up to 2,048 retained snapshot rows and finds the last
  `SessionEnded`.
- When one exists, the report carries a bounded `Relog / Reconnect Evidence` section: the end's
  sequence/elapsed/kind, then counts and first sequences of post-end `LoginMilestone`,
  `SessionPhase`, `WorldTransfer`, `JournalProjection`, `JournalRowInModel`,
  `QuestSlotAdded`, `QuestSlotProgressed`, `ItemPushResult`, `RewardItemPushed` and
  `LootSlotRemoved` rows. The JSON carries the same lines as `relogEvidence`.
- It says explicitly that rows are recorded evidence, not a passed reconnect, and that the tester
  must still compare the visible quest log, bags and reward. With no end row it says a reconnect
  cannot be identified; with no post-end rows it says the evidence is missing or evicted.

## Changed

- `tools/assemble-windows-release.ps1`; new `tools/assemble-windows-release.tests.ps1`.
- `tools/collect-diagnostics.ps1`; `tools/collect-diagnostics.tests.ps1` extended.
- `docs/architecture/windows-release-assembly.md`, `docs/diagnostics.md`, `docs/launching.md`.

## Verification

- `tools/assemble-windows-release.tests.ps1`: **23 passed, 0 failed** (success, receipt contents,
  manifest still six files, existing destination, receipt inside the candidate, existing receipt,
  relative receipt path, missing binary).
- `tools/collect-diagnostics.tests.ps1`: **22 passed, 0 failed** (the existing 15 plus relog
  section, end kind, journal/item counts and JSON).
- `tools/release-set.tests.ps1`: **73 passed, 0 failed**.
- `scripts/doc-links.py`: clean.
- No Cargo, client, server, game data or package assembly was run beyond the test's synthetic
  files under `F:\AI\tmp\opencode`.
- CI 46265440681 (main 39920ad54): **success**, `gates` and `windows`.

## Boundaries

The receipt is identity, not authenticity. The relog section is retained-row evidence, not a
runtime proof. No gameplay, protocol or server behavior changes.
