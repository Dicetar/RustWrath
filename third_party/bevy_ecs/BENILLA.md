# benilla's `bevy_ecs` fork: what differs from upstream

Upstream: `bevyengine/bevy`, MIT or Apache-2.0, `bevy_ecs` `0.18.1`, the version the workspace lock
resolves to. Wired in through `[patch.crates-io]` in the workspace root. Copied from the cargo
registry as published (`src/`, `Cargo.toml` without its example targets, the licences). Every change
is marked `benilla:` in `src/archetype.rs`, `src/query/state.rs` and `src/world/mod.rs`.

## Why a fork exists

An archetype is a set of components some entity has had. Bevy never frees one. A unit of ours gains
some forty components one at a time, in the order its model, textures, spline and state happen to
arrive, and each set on the way is a new archetype.

In the owner's session of 2026-12-13, three hours in, the world held 10,800 archetypes and 59 of
them had an entity. Every query steps over each archetype it ever matched, empty or not, each time
it runs. The same session ran at 136 to 154 FPS in its first minutes and at 24 to 37 later, and a
third of a login-screen frame was new queries testing all 10,800.

## The patch

`World::retire_empty_archetypes` marks the empty archetypes retired and starts a new epoch.

- A query cache of an older epoch is rebuilt from the archetypes in use the next time it updates
  (`QueryState::follow_retirement`).
- An entity entering a retired archetype revives it: `Archetype::allocate`, the only way in, logs
  its id, and each query adds it at its next update, as it adds a newly created archetype.
- Ids, edges, tables and entity locations do not move, so nothing else has to know.

A query used through a `_manual` method without an update after entities moved can miss a revived
archetype, as it can miss a new one upstream.

`QueryState::update_archetypes` also walks the new archetypes themselves when they are fewer than
the component index's entry, which upstream walks whole for each one made.

The client calls it from `benilla_app::live_pass` when enough archetypes were made or revived since
the last time; that module's tests cover it.

To drop the fork: check that upstream frees empty archetypes or skips them in queries, then remove
this folder, its `[patch.crates-io]` line and the call.
