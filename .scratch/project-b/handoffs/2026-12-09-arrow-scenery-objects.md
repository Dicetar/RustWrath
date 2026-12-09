# Server objects in the arrow's scenery

Status: in progress
Owner: OpenCode / SubQ Savant
Branch: fix/arrow-scenery-objects
Issue: none
Next: accept the GameObject hulls in `bolts::Scenery`'s filter.

Queue: `docs/2026-12-07-deepseek-queue-2.md`, item 4, revalidated against `origin/main`
(`5788a3648`): still open.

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
  so `Scenery`'s `cast_ray_predicate` can hit them today.
- They were excluded only by `Scenery`'s own predicate, which accepts just entities marked
  `PickOccluder`. `PickOccluder` is the mouse pick's set (terrain, WMO walk faces, static
  doodad hulls), and `collision.rs` says net/GameObject hulls are deliberately not in it: they
  are the object trace.

So the fix is the filter, not the query.

## Plan

- Add a `Collider` query to `Scenery` and accept its entities alongside the `PickOccluder` set.
- Arrows that strike one stay fixed in the world for now (parenting a stuck arrow to a moving
  transport is the larger change the 12-07 handoff names, not this item).
