# G06 session-delivery capacity contracts

Status: in progress
Owner: Pi / ClaudeJr
Branch: docs/g06-capacity-contracts
Issue: G06-01 through G06-13
Next: Write and review one owner decision note covering each channel's bound, overload outcome, drop/coalesce policy, and observation surface.

## Basis

This is a proposal for owner approval, grounded in the 2026-11-03 channel inventory and current
`origin/main` source. No implementation is included. The current production constructions remain
unbounded in the Wrath app boundary; existing bounded paths are retained as observations rather
than treated as approved contracts.

## Checks

No Cargo, Rust compiler, client, server, database, network service, or stress test was run.
`git diff --check` will be run before commit.
