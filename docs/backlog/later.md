# Later

The owner's "do it later" list. Nothing here is being built. An item moves out only when the
owner asks for it.

Each entry says when it was parked, who sent it and why it waits.

## Classes

- **Martial classes and spell slots.** What warriors, rogues and death knights do with staves
  and spell slots once every class has Intellect-based mana.
  Parked 2026-12-09, brainstorm. Waits: the owner wants to think about it later.

## Combat

- **Status buildup bars.** Bleed, frost, poison and madness meters that fill, then burst, on the
  player and on creatures.
  Parked 2026-12-09, brainstorm. Waits: the owner likes it, but it doesn't fit right now.
- **Bow movesets.** Light bow, bow and greatbow as a moveset group.
  Parked 2026-12-09, brainstorm. Waits: the ranged system handles bows today.
- **Shadow of the Erdtree movesets.** Light Greatsword, Backhand Blade, Great Katana, Beast Claw,
  Hand-to-Hand, Thrusting Shield, Throwing Blade, Perfume Bottle.
  Parked 2026-12-09, brainstorm. Waits: only needed if their data can't be imported.
  Update 2026-12-09, from the weapon-movesets session: the weapon rows (Milady 67500000, animation
  categories 60–68) are in er-files/regulation.bin and the a60.. TAEs are in c0000.anibnd.dcx.
  Missing is the animation pack `chr/c0000_a6x.anibnd.dcx`, which is in the game's DLC.bdt.
  To unlock: the owner unpacks it with UXM Selective Unpack (Unpack only, never Patch) into
  er-files/chr. Then add ("Light Greatsword", 67500000) to WEAPONS in tools/extract.py, before
  "Shield", which stays last, with WEAPON_LENGTH/WEAPON_PARTS/BLADES entries. Add "c0000_a6x" to
  PACKS, regenerate extracted.rs, and add a `light-greatsword` row to
  scripts/combat-movesets.csv.

## World

- **Rest sites.** Sites of Grace style: refill flasks, set a respawn point, respawn enemies, fast
  travel. With it, losing what you carry on death: drop the XP and gold earned since your last
  rest, recoverable at the spot.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.
- **Messages on the ground.** Written by the WM brain from real events.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.

## Alchemy

- **Summoned helpers.** Spirit-ash style summons, made by alchemy.
  Parked 2026-12-09, brainstorm. Waits: deferred in the brainstorm.
