# benilla's `bevy_light` fork: what differs from upstream

Upstream: `bevyengine/bevy`, MIT or Apache-2.0, `bevy_light` `0.18.1`, the version the workspace
lock resolves to. Wired in through `[patch.crates-io]` in the workspace root. Copied from the cargo
registry as published (`src/`, `Cargo.toml`, the licences); the one patched file is `src/lib.rs`.

## Why a fork exists

`check_dir_light_mesh_visibility` queues a command every frame that marks the shadow casters
visible, and that command builds its query with `World::query`. A new `QueryState` tests every
archetype in the world. The client's world has thousands of them, and the build cost 3.9 % of the
main thread in a sample of the owner's session (2026-12-13).

## The patch

The query state is kept in a private resource, `DeferredVisibilityQuery`, between frames.
`iter_many_mut` then tests only archetypes added since the last frame. What it marks is unchanged.

To drop the fork: check that upstream no longer builds the query inside the queued command, then
remove this folder and its `[patch.crates-io]` line.
