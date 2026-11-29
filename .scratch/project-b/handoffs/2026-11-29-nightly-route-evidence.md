# Nightly: route evidence index

Status: ready to merge (collector/docs; one final CI run)
Owner: OpenCode / DeepSeek V4.1 Flash
Branch: feat/alpha-route-evidence
Issue: none
Next: the owner run; the index is an index, not a passed route

Base: `origin/main` `39920ad544c20cb50f89c83fa2360df717d20425` (candidate receipt and relog rows).

## Problem

The collector printed the contract's evidence as separate sections. A tester or owner had to scan
the whole report to see which steps had any recorded rows, and an empty section could be mistaken
for a failure or skipped entirely.

## Change

- The report now opens with a `Private-alpha route evidence` table: candidate identity, login /
  roster / world, quest accept / journal, loot to bag, turn-in / reward, reconnect, frame stalls
  and reply-queue overflow.
- Each row is a recorded-row count or a retained-row flag, not a pass/fail verdict. The table says
  that a zero row can be a quiet run, an evicted row or an uninstrumented path, and that the tester
  must still confirm the visible quest log, bags, reward and post-relog state.
- The counts come from the existing snapshot header arrays and the relog rows; no new producer or
  stage is added.

## Changed

- `tools/collect-diagnostics.ps1`: the index before the flight-recorder summary.
- `tools/collect-diagnostics.tests.ps1`: the synthetic snapshot now carries a transition, a frame
  stall and an overflow row; the test asserts every index row and the caveat.
- `docs/diagnostics.md`, `docs/launching.md`: the index and its limit.

## Verification

- `tools/collect-diagnostics.tests.ps1`: **29 passed, 0 failed**.
- `tools/release-set.tests.ps1`: **73 passed, 0 failed** (unchanged scripts).
- `scripts/doc-links.py`: clean.
- No Cargo, client, server, game data or package run.
- CI 46266508353 (main 9e064de5f): **success**, `gates` and `windows`.

## Boundaries

The index does not turn a recorded row into a successful step, and a missing row is not proof the
step was not attempted. No gameplay, protocol or server behavior changes.
