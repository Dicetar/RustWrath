# Ticket 21 remaining liquid variants in the C03 ledger

Status: ready to merge
Owner: OpenCode / DeepSeek
Branch: docs/21-liquid-variant-ledger
Issue: 21
Next: Integrator merges; rendered water/collision and the base-vs-owner profile comparison stay owner-run.

## What exists now

Ticket 21's source tickets (LiquidType.dbc resolution, named MH2O drop diagnostics, exterior-WMO
ground type) are landed on `origin/main`. Its last source-closable acceptance line was recording
the remaining unsupported liquid/material/structure variants in C03's ledger.

## Changes

- `.scratch/project-b/issues/18-stock-replacement-inventory.md`: appended the 2026-12-10
  variant table for `LiquidKind::Rapids` (WMO nibble 8 only; no shipped cell), MH2O liquid types
  with no usable `LiquidType.dbc` row (named and left dry), and the ADT MDDF doodad set (the
  record carries none, so set 0 is the only value).
- `.scratch/project-b/issues/21-route-water-and-collision.md`: status note pointing at this
  branch.

## Checks

Source read at `origin/main` `4ad3299c1`. No Cargo, Rust compiler, client, server or database
command was run; this is documentation only. `git diff --check` covers whitespace.

## Not done / not proven

Visible water extent/height/transitions, no-fall-through, and the base-profile versus
owner-profile collision/visibility comparison still need the owner's live run.
