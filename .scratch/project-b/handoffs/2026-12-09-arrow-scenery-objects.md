# Server objects in the arrow's scenery

Status: ready to merge
Owner: OpenCode / SubQ Savant
Branch: fix/arrow-scenery-objects
Issue: none
Next: owner review; nothing left on this branch.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 4, revalidated against `origin/main`
(`5788a3648`): it was still open.

## Finding

Server-spawned GameObjects **do** have physics colliders, and the spatial query already sees
them:

- The GameObject entity itself gets `(RigidBody::Static, Collider)` (Kinematic for an anchored
  transport) from its display model's collision hull: `entities/attach/mod.rs`, the
  `EntityKind::GameObject` arm. Doors, buttons and chests are that lane too, and a door's
  collider follows its state (`go_anim.rs` disables it while open).
- WMO cargo/prop hulls are separate `Collider` children (`entities/wmo_props.rs`), so a WMO
  transport's deck and cargo have hulls of their own.
- They sit on `CollisionLayer::Default`, which `WorldCollision::body_filter()` already includes,
  so `Scenery`'s `cast_ray_predicate` could hit them.
- They were excluded only by `Scenery`'s own predicate, which accepted just entities marked
  `PickOccluder`. `PickOccluder` is the mouse pick's set (terrain, WMO walk faces, static
  doodad hulls), and `collision.rs` says net/GameObject hulls are deliberately not in it: they
  are the object trace.

So the fix is the filter, not the query.

## What changed

`crates/benilla-app/src/souls/bolts.rs` only.

- `Scenery` gains an `objects: Query<(), With<Collider>>`, and the cast predicate accepts its
  entities alongside the `PickOccluder` set. Every collider outside the terrain streamer is a
  GameObject hull or a WMO prop child today: units carry no physics `Collider` (the player's
  capsule is the `PlayerCapsule` resource, used as a shape by the mover), and liquid is filtered
  out by the layer mask.
- What it does for the shot: the reticle's sight, the hip pick's line, the homing line, manual
  aim and the arrow flight now stop at doors and transports, and arrows stick in them.

Not done here: a stuck arrow in a moving object stays at its world point (it is not parented to
the hull); the 12-07 handoff names that as the next, larger change.

## Checks

- `rustfmt --edition 2021 --check crates/benilla-app/src/souls/bolts.rs`: clean.
- Source review against `origin/main`: the GameObject collider insert (`attach/mod.rs`), the WMO
  prop hull child (`wmo_props.rs`), the door state gate (`go_anim.rs`), the layer mask
  (`collision.rs` `body_filter`) and `PickOccluder`'s doc.
- No focused test: `Scenery` needs avian's spatial-query resources; the change is a predicate.
- Not compiled, not run: no Cargo, client or server in this loop.
- CI 48287809979: compiles; tests pass (benilla-app: 6994 passed, 0 failed, 52 ignored).
