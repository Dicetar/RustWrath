# Mounted combat (Souls mode), 2026-12-14

Owner, 2026-12-14: "mounted combat?", then "Yes, build it" to four parts: melee, speed, bow and
casts, and a mount that can be lost. Design: `docs/superpowers/specs/2026-12-14-mounted-combat-design.md`.

## What it does

- **Where.** Any ground mount, and a flyer standing on the ground. Not in the air. No roll, guard or
  crouch in the saddle.
- **Melee.** Light swings down the right side, heavy down the left (hold it to charge); the guard
  bind or the left hand's bind swings the light chain down the left. `[live]` `ride_heavy_right = true`
  puts the heavy on the right. Elden Ring's own horseback clips and timings, per weapon type; the
  upper body swings, the legs hold the saddle, the mount goes where the movement keys point.
- **Reach.** A swing meets its own side, from 25 degrees past the nose to 135 behind, plus
  `[live]` `ride_reach` (1.5 yd) for the lean.
- **Sprint.** A hit at the mounted sprint: damage x1.3, stance x1.5 (server).
- **Bow, wand, staff.** As on foot; the waist turns to the aim, up to 110 degrees.
- **The mount's health.** Half the rider's most. A blow on the rider is also taken by the mount. At
  zero: dismounted and knocked down for 2 s. It mends after 8 s without a blow. A brown bar beside
  the equip load meter, red under 30 %.

## What it needs

1. The client code (hot-patchable: function bodies and one `live::run` line).
2. `rustwrath_souls.lua` on the server.
3. New kits and a new `player_anims.bin`: `scripts/er-skill-arts.py extract`, `bake`, then
   `scripts/import-kits.ps1` with an `import_kit` built from this change. An older importer skips
   the horseback rows without a word. Until the kits are in, a mounted press does nothing
   and the client logs "the kit has no horseback swings".

`D:/Projects/wow/reference` was not written to. The extraction ran on a copy of the donor with
`ER_DONOR` set to it.

## Known limits

- Spells the server casts itself (instants and channels on a unit, buffs, heals without a tappable
  cast time) are refused from the saddle with the stock error line: the core takes no mounted cast.
  Bolts, thrown spells, the wand and the bow go.
- Guns, crossbows and thrown weapons shoot, but the waist does not turn to the aim: they have no
  Elden Ring clips. Ranged Arts (the skill key with a bow) stay on foot.
- Nothing works from a flight master's taxi.
- Another player's rider still shows stowed weapons while it swings.
- The numbers (reach, arcs, waist, mount health, sprint bonus) are estimates and need play.
