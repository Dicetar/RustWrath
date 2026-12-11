## Where things stand (round 1, 2026-12-10)

- **Animation.** 96 of 104 skills play their own real Elden Ring clip, from every kit; Endure,
  Twinblade and fist Ashes use the weapon-type versions where the TAE has them. Parry plays the
  ER Parry clip on the Souls parry row.
- **Elden Ring effects and sounds: none yet.** The session "Elden Ring effects, projectiles and
  sounds for every Ash" owns them: FXR particles, bullets, sound banks. Everything in the VFX and
  sound columns is a stock 3.3.5 stand-in, chosen by spell name and unseen in game:
  - burst and buff flashes and glows (`W.VFX`);
  - per-element hit flashes (`W.HIT_VFX`);
  - missile models (`W.MISSILES`).
  Each one is a DUMMY-effect spell with no body animation in its kits (one would cut off the Ash
  clip) and no script, condition or spell fix in AzerothCore.
- **No cooldowns** (owner 2026-12-10, as in ER). Mana (FP) is the only gate, besides the open
  hit window ("busy"). Every class pays mana: mod-rustwrath gives warriors, rogues and death
  knights a real mana pool (power 0, `RustWrath.Mana.Enable = 1` on the live server). Only with
  that module off would a class have no mana; it then keeps the old cooldowns.
- **Projectiles always fly.** With nothing in the line, the missile flies at an invisible marker
  at full range.

### Fixed this round

- No skill cooldowns.
- Vacuum Slice and Storm Blade fly visibly: a missile now flies with no target in line.
- 8 stand-in missiles whose kits played a cast animation (which would cut off the ER clip) were
  replaced with animation-free ones at the spell's own speed. They cover Ice Spear, Glintstone
  Pebble, Storm Blade, Thunderbolt, Vacuum Slice, Blood Blade, Blinkbolt and Flame Spear.
- Every elemental, blood or poison skill hit flashes on the unit struck.
- A buff pressed again keeps its glow to the second press's end.
- Round 2: Flame Spear's missile was a ranged shot (needs a bow); now a scriptless fire trail.
- Round 3: the hit flash goes off before the blow, so a killing blow flashes too; a class
  with no mana pool keeps cooldowns (above).

### Handed off

- **er-skill-anims** answered:
  - Blind Spot (4090) hits in the kits, so it plays its own Ash now.
  - Flame Slash, Bloodletting and Venom Sweep play another Ash by design; their own Ashes hit too.
  - Raptor of the Mists (802): no clip has an attack event (the plunge is not a melee hit in ER's
    data), so it keeps Storm Assault's clip.
  - Dryleaf Whirlwind (2000) and Wings (2001) come from the DLC pack (1851f581c) and play their
    own Ash since the kit import on 555eade71.
- **Effects session:** every "no ER effect" and "no ER sound" cell. The 39 skills with no visual
  at all are mostly physical Ashes; ER draws theirs with FXR trails.

### Unverified (data only, not seen in game)

- Every stand-in visual, its size and look.
- The marker missile on an empty line.
- The Blood Blade orb (66425 targets enemies only, so it may not fly at the friendly marker).
- How the 35-frame Parry clip fills its 40-frame row.
- Bulwark has no Elden Ring Ash: it plays the kit's `GuardCounter`.
