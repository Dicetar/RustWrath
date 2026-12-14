# Mounted Combat Implementation Plan

> Executed natively in one session; the spec is the authority.

**Goal:** Fight from the saddle of any ground mount: melee, bow, staff and wand, with a mount that
can be lost.

**Spec:** docs/superpowers/specs/2026-12-14-mounted-combat-design.md

## Global Constraints

- Client changes hot-patch: bodies, `live::run` lines, live store, `[live]`; no new fields.
- Generated Elden Ring data stays on the owner's machine.
- No animation stops mid-action; only the bow's full draw holds.
- CI once, at the end; at most two compilers; server scripts only (no C++).

## Tasks

- [ ] 1. Importer and script: `fn ride` rows (`kit_import::ride_name(step) -> Option<&str>`, steps =
      the clip id 38000..39110), chains, test `ride_rows_come_last_and_chain`.
- [ ] 2. `riding.rs`: `riding()`, `ride_action`, `ride_side`, `ride_struck`, with unit tests; input,
      drive, hit test, weapon kept in the hand.
- [ ] 3. Pose: upper body over the seated stock pose, for us and for other riders.
- [ ] 4. Server: sprint bonus, strike and shots from the saddle (`souls_ride_test.lua`).
- [ ] 5. Bow, staff and wand: lift the mounted ban, chest to the aim.
- [ ] 6. Mount health: server, HUD bar, thrown off.
- [ ] 7. Extract, bake and import; deploy the scripts; review; one push.

## Review Focus

- Mounting or dismounting in the middle of a swing, a draw or a cast.
- A kit without the ride rows (older import): the presses do nothing and say so.
- A flyer on the ground and then taking off with a swing in flight.
- Dying, or the server script reloading, while mounted.
- The mount bar after a dismount, a logout and a link drop.
