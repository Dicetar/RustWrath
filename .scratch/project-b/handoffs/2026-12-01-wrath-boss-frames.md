# Wrath boss frames

Status: landed; CI passed (`46705166888` on `deec7a815`)
Owner: Pi / ClaudeJR
Branch: `feat/wrath-boss-frames`
Issue: none
Next: owner runtime check of `Boss1TargetFrame` through `Boss4TargetFrame`; no local Cargo or game-client validation was run

## Scope

Implement the stock 3.3.5a `Boss1TargetFrame` through `Boss4TargetFrame` data path in `Dicetar/RustWrath`.

The change is isolated to the worktree `D:/Projects/wow/worktrees/wrath-boss-frames`. The integration checkout was not edited or built.

## Implementation

- `crates/benilla-app/src/wrath.rs`
  - Adds `WrathFeedEvent::EncounterFrame` and routes decoded `EncounterFrame` gameplay messages from the IO and recorded-session paths into the world view.
  - Adds the scoped ordered encounter owner: `(guid, priority)` rows, a revision counter, 16-unit capacity, engage/disengage/priority/refresh handling, stale entity teardown, and world/session reset.
  - Sorts by priority with stable insertion order for equal priorities, matching `ENCOUNTER_UNIT::operator<` and `SortUnits` in the reference.
- `crates/benilla-app/src/ui_unit.rs`
  - Resolves `boss1..boss4` from the live `WrathWorldView` encounter rows, with the existing token resource retained as a standalone harness fallback.
  - Keeps boss tokens Wrath-only and adds a resolver test for a live engaged unit.
- `crates/benilla-app/src/ui_aura/units.rs`
  - Adds the ordered boss rows to the aura resolver's `UnitGuids` projection and includes them in the held-unit walk.
- `crates/benilla-app/src/ui_aura.rs`
  - Supplies live encounter rows to the aura projection, retaining the existing token fallback when no live rows exist.
- `crates/benilla-app/src/ui_script/wrath_encounter_feed.rs`
  - Fires `INSTANCE_ENCOUNTER_ENGAGE_UNIT` with no arguments once per changed nonzero encounter revision in an active Wrath world.
  - Adds a focused event deduplication test.
- `crates/benilla-app/src/ui_script/mod.rs`
  - Registers the encounter event feed after `UnitFeed`, so handlers see the current boss token bindings.

## Reference anchors

Reference checkout: `D:/Projects/wow/reference/wowdecomp-reference`, pin `e67b6ffef23655dc7da061cb2d36b7963f6ef71a`.

- `WoW/Source/Ui/InstanceEncounter_C.cpp:20-48`: encounter ordering compares priority, then the stored index for equal priorities.
- `WoW/Source/Ui/InstanceEncounter_C.cpp:81-93`: `SortUnits` sorts the fixed 16-slot array and refreshes indices.
- `WoW/Source/Ui/InstanceEncounter_C.cpp:95-142`: engage and disengage are duplicate-safe, sort, and signal `INSTANCE_ENCOUNTER_ENGAGE_UNIT`.
- `WoW/Source/Ui/InstanceEncounter_C.cpp:144-160`: priority updates affect an existing unit, then sort and signal.
- `WoW/Source/Ui/InstanceEncounter_C.cpp:264-287`: packet kinds 0/1/2 update units; kind 7 refreshes and signals; timer/objective state is separate.
- `WoW/Source/Ui/InstanceEncounter_C.cpp:164-172`: leaving the world clears encounter units and timers.

## Deliberate limits

Timer and objective updates are decoded and consumed by the packet path but are not modelled in `WrathWorldView`; this change only owns the boss unit rows required by `boss1..boss4`.

The world view removes an encounter unit when its object leaves the replicated digest, matching the reference unit teardown behavior. The aura and resolver projections expose only the first four rows because the stock tokens stop at `boss4`.

## Focused checks

- `WrathWorldView` ordering, priority update, disengage, refresh, and revision test.
- Encounter Lua event fires once for the first revision, stays quiet on a repeated feed pass, and fires again after refresh.
- App resolver test prefers a live encounter unit for `boss1` while preserving Wrath-only token gating.

Validation completed without Cargo, the game client, or the server, per task constraints:

- `rustfmt --edition 2021 --check` passed for every touched Rust file.
- `git diff --check` passed.

## Final synchronization

Landed through synchronization merge `deec7a81555ba6b93931637e62bba573969f0e75` pushed to `origin/main`. CI run `46705166888` passed for that exact SHA; both `windows` and `gates` succeeded, including formatting, compilation, clippy, focused and changed-package tests, reference checks, player tests, and live-code checks. The post-CI handoff update was recorded locally after the successful run; no local Cargo or game-client validation was performed.
