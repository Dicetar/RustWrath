# Ashes of War: Elden Ring effects, bullets and sounds in the client

Owner request (2026-12-10): "i want this to be fixed AND for good AND for all ER skills. Use ER
effects/projectiles/sound and all that". Every Ash of War shows its own Elden Ring particles,
flies its own Elden Ring bullet and plays its own Elden Ring sounds, drawn by the Rust client at
the times its TAE gives. The server's stand-in stock 3.3.5 spells (`W.VFX`, the `spell` of the
`W.MISSILES` rows) step aside for a client that draws them. Damage stays the server's.

Related: [Ash of War catalogue](2026-12-10-ash-of-war-catalogue.md), [TAE list](2026-12-10-ash-of-war-tae-list.md),
[animations](2026-12-10-ash-of-war-animations-design.md).

## 1. Research: where an Ash's effects live

Everything below was read from the owner's game files on 2026-12-10 (regulation in the donor's
`er-files/regulation-bin`, archives in `D:/SteamLibrary/steamapps/common/ELDEN RING/Game`).

### 1.1 The TAE events

An Ash's clips are in TAE `a(600 + swordArtsTypeNew)` (see the TAE list). Its effects are TAE
events on those clips. Surveyed over every a600..a899 file:

| Event | Count | Params (s32) | Meaning, as used here |
|---|---|---|---|
| 96 | 1317 | fx, dmy, -1, flags | One-shot effect `f<fx>.fxr` at dummy poly `dmy` for the event's span. |
| 118 | 492 | fx, packed, ... | Effect on the weapon for the event's span (Vacuum Slice's `401002` blade glow). |
| 138 | 3 | fx, dmy | One-shot effect (rare). |
| 129 | 19473 | type, id, ... | Sound: type 5 = effect sound `Play_s<id:09>`, 1 = character/weapon `Play_c<id>`, 8 floor, 15 armour. |
| 133/134 | 29 | type, id, ... | Sound, the same pair (at a dummy poly). |
| 2 | 426 | dmy, 0, judge | **Bullet**: BehaviorParam_PC row for judge `J`, `refType` 1, `refId` = BulletParam row. |
| 304 | 5 | dmy, judge | Bullet with its own dummy poly (Lifesteal Fist). |
| 66/67 | 2506 | SpEffect id | SpEffect on the player; its `vfxId` names a SpEffectVfx row (weapon/body glows). |
| 1 | 1637 | 0, 0, judge | Melee hit (BehaviorParam refType 0, AtkParam): the server's. |

Judge rows: `J >= 3000` calls BehaviorParam_PC `(J // 1000) * 1e8 + variation * 1000 + J % 1000`
(the weapon's variation, its class's, then 0), as `scripts/er-skill-arts.py` already reads them.

Example, Vacuum Slice (art 220, a668_040000): 96 `440560`/`440561` on dmy 20 (the charge on the
blade) at frame 20, 96 `440562` on dmy 10100 at frame 44 (the slash's trail), 118 `401002` on the
weapon, sounds `s440560..s440562`, and bullet judge 3415 at frame 45 →
BehaviorParam_PC 300000415 → Bullet 2061: `sfxId_Bullet` 440563, 40.5 m/s, 0.44 s, piercing,
child bullet 2062 along the way. That bullet is the projectile the owner said is missing.

### 1.2 Params

Layouts come from WitchyBND's Paramdex (`witchy/Assets/Paramdex/ER/Defs`); fields with a
`RemovedVersion` are not in the current regulation, and `dummy8` bit padding shares the byte of
the flags before it (`scripts/er_vfx/paramdef.py`; sizes match: BulletParam 272, SpEffect 912,
SpEffectVfx 164, BehaviorParam 32).

- **BulletParam** (`Bullet.param`): `sfxId_Bullet` (flight), `sfxId_Hit` (impact), `sfxId_Flick`,
  `life` (s, -1 none), `dist`, `initVellocity`, `maxVellocity`, `accelTime`, `gravityInRange`,
  `numShoot`, `shootAngle`, `shootAngleInterval`, `shootAngleXInterval`, `homingAngle`,
  `hitRadius`, `isPenetrateChr`, `HitBulletID` (spawned on impact or expiry),
  `intervalCreateBulletId` (spawned along the flight).
- **SpEffect** `vfxId0..7` → **SpEffectVfx**: `midstSfxId`/`midstDmyId` (loop while the
  effect lasts), `initSfxId`/`initDmyId` (start), `transformProtectorId` etc.
- **SfxParam** does not exist in ER; effects are named by id (`f<9 digits>.fxr`).

### 1.3 Dummy polys

`dmy` is a dummy poly of the player model `chr/c0000.chrbnd.dcx` (c0000.flver: 513 dummies, 488
bones; dummy struct 0x40 at 0x80, bones after the materials, attach bone at +0x2C). Read there:
1 R_Hand, 2 L_Hand, 7 Head, 8 Spine2, 9 Pelvis, 16..29 R/L_Weapon, 20 R_Weapon, 80 the model root
(no bone), 220 Spine2, 901 R_Weapon. Ids 10000+ are the right weapon model's own dummies
(`10000 + n`), 11000+ the left weapon's; weapon models are not read, so those take the blade.

### 1.4 Effects: `sfx/sfxbnd_commoneffects.ffxbnd.dcx`

Not unpacked by UXM here. `scripts/er_vfx/unpack.py` reads it straight from `Data0..3.bdt`: the
BHD5 headers are RSA-decrypted with the public keys inside the owner's UXM executable (read at run
time, both UTF-16 alignments: 28 keys, of which Data0 6, Data1 21, Data2 7, Data3 22, DLC/sd 8),
paths hashed with ER's 64-bit `h = h * 0x85 + c`, AES-128-ECB ranges per file. The bank is a BND4
of 14,997 files: 7,157 `effect/f*.fxr`, their `ResourceList/*.ffxreslist` (the textures each
uses, `s26041_a.tif`), 452 `tex/*.tpf`, 221 `model/*.flver`, 10 anibnd. Every fx id the Ashes
reference is in it (DLC Ashes also look in `_dlc01`/`_dlc02`).

### 1.5 The FXR format (version 5)

From the open-source `@cccode/fxr` library (EvenTorset/fxr); `scripts/er_vfx/fxr.py` reads all
7,157 files without error.

- Header: `FXR\0`, version 5 at 0x06, id at 0x0C, state list at 0x10, states at 0x18, root node
  at 0x28. Pointers inside are 64-bit, relative to `statesPtr - statesOffset`.
- Node (48 bytes): type (2000 Root, 2001 Proxy, 2002 LevelsOfDetail, 2200 Basic, 2202
  NodeEmitter), configs, actions, children. Config (32): type (1002 LOD, 1004 Basic, 1005
  NodeEmitter) and its actions in slots: 128 NodeAttributes (delay, attachment, duration), 35/36
  node transforms, node movement (1, 15, 34, ...), 75 sound, emitter (300 periodic, 301 equal
  distance, 399 one-time), shape (400 point, 401 disk, 402 rectangle, 403 sphere, 404 box, 405
  cylinder), spread (500..503), 131 ParticleModifier, 129 ParticleAttributes (particle life),
  **appearance**, particle movement (55 acceleration, 60, 64, 65, 84, 105), forces.
- Action (64): type, fields1/fields2 (4-byte ints or floats), properties1/properties2, section10.
- Property (40): value type (scalar..vec4), function (0 zero, 1 one, 2 constant, 3 stepped, 4
  linear, 5 bezier, 6 hermite), keyframes `[n, min.., max.., times[n], values[n*c]]`.
- Appearance counts over the bank: 603 BillboardEx 9,565, 604 MultiTextureBillboardEx 7,629,
  10012 Tracer 3,335, 609 PointLight 2,973, 600 PointSprite 2,113, 10015 RichModel 1,590,
  602 QuadLine 1,229, 605 Model 838, 608 RadialBlur 834, 607 Distortion 704, 10000/10008 GPU
  particles 26.
- The field indices used (ER): BillboardEx p1 0 texture, 1 blend, 5/6 width/height, 7/8/9
  color1..3, 11..13 rotation, 18 angular speed Z, 21 frame; f1 6 columns, 7 total frames.
  PointSprite p1 0 texture, 1 blend, 2 size, 3..5 colors. QuadLine p1 0 blend, 1 width, 2 length,
  3/4/9 colors. Tracer p1 0 texture, 1 blend, 2 width, 6/7/8 colors; f1 3 segment duration.
  PointLight p1 0 diffuse, 2 radius. MultiTextureBillboardEx is read with BillboardEx's first
  properties (texture, blend, size, color) and is checked by the bake (a texture id must name a
  texture in the effect's resource list).

### 1.6 Textures

TPF (`TPF\0`, entries of 20 bytes at 0x10: offset, size, format, ...), one DDS per texture.
Formats in the bank: DXT1/BC1 (162), BC7 (200), BC1 sRGB (46), ATI1/BC4 (31), BC4 (13). The client
uploads them as compressed GPU images (no decoding): Bevy `Image` with
`Bc1RgbaUnorm[Srgb]`/`Bc4RUnorm`/`Bc7RgbaUnorm[Srgb]`, all desktop GPUs.

### 1.7 Sounds

`sd/enus/cs_main.bnk` (75 MB) and `sd/cs_smain.bnk` hold the events: `Play_s000440560` and the
rest resolve with the donor's `tools/wwise.py` to a choice tree of media ids. Media in the bank or
loose in `sd/wem/<2 digits>/<id>.wem`, Wwise Vorbis, converted to Ogg by the donor's `tools/wem.py`
and then to 16-bit WAV with ffmpeg: the client's kira has no Vorbis decoder (`mp3`, `wav`, `pcm`,
`adpcm` only), and adding one is a new dependency.

### 1.8 What the client could draw before this

- `crates/benilla-app/src/creature_anim/spell_visual.rs` and `aura_visual.rs` draw stock WoW spell
  visuals (M2 models, SpellVisualKit) from SMSG_SPELL_GO and auras: what the server's stand-ins use.
- `crates/benilla-souls/src/sfx.rs` draws server-described gizmo shapes (rings, strands, bursts).
- Nothing read ER effects, bullets or sounds.

## 2. Design

### 2.1 Pipeline (owner-run; writes only to the owner's disk)

`scripts/er_vfx/` beside `scripts/er-skill-arts.py`, using the donor's tools unedited:

- `unpack.py`: single files from the BHD5/BDT archives (keys from UXM, never committed).
- `paramdef.py`: params by Paramdex field name.
- `fxr.py`: the FXR reader.
- `bake.py`: `python scripts/er_vfx/bake.py` reads the Ash TAEs (a600..a899 in c0000.anibnd),
  BehaviorParam_PC, Bullet, SpEffect, SpEffectVfx, c0000.flver's dummies, the effect banks and the
  sound banks, and writes `benilla-config/combat/er_fx/` (ignored, like `player_anims.bin`):
  - `cues.txt`: per ER clip (`a668_040000`, the kit row's `source`), the cues in clip seconds:
    `fx`, `sound`, `bullet` lines.
  - `effects.txt`: per fx id, its emitters reduced to what the client draws (below).
  - `bullets.txt`: per BulletParam row the client needs: flight fx, impact fx, speed, life,
    count, spread, homing, child bullets.
  - `tex/<name>.dds`, `sound/<event>.wav` + `sounds.txt` (variants, volume, pitch range).
  The text files are line records, one keyword per line, read by the client's own parser (no new
  dependency); the bake prints what it left out and why.

Coordination: the er-skill-anims session owns `er-skill-arts.py`, `extract.py`, `bake_anims.py`
and `kit_import.rs`; none is edited. The cues are keyed by the clip name the kit rows already
carry, so any clip the kits import (Skill<art>, Follow, Enter, Hold, the stance strikes) finds
its cues with no kit change.

### 2.2 The emitter record

Each FXR is flattened into emitters. One emitter = one Basic config with an appearance the client
draws:

```
emitter <kind> tex=<name> blend=<add|alpha> delay=<s> life=<s> dur=<s>
        rate=<interval s> per=<count> total=<count|-1> shape=<point|disk|sphere|box|...> r=<m>
        speed=<m/s> spread=<deg> gravity=<m/s2> cols=<n> frames=<n> attach=<0|1>
        size=<t:w,h ...> color=<t:r,g,b,a ...>   (keys over the particle's life)
```

Kinds: `billboard` (600, 603, 604), `quad` (602), `trail` (10012, a ribbon between two points of
the anchor over time), `light` (609, a world point light). Distortion, radial blur, models and GPU
particles are left out and counted.

### 2.3 Client (`crates/benilla-souls/src/er_fx/`)

- Loaded on a worker thread the first time Souls combat turns on, and again when `cues.txt` is
  newer (looked at every 3 s). State in the live store, no new fields or resources: `step` runs
  from `combat_pass`, `draw` from `effect_pass`, a new `PostUpdate` dispatcher after the effect
  stream's clear. That dispatcher and the new files need one client restart; changes after that
  are hot-patchable.
- **Cues**: each frame, the running kit action's `source` and frame give the clip seconds; the
  cues crossed since the last frame fire. Only our own actions: other Souls players' Ashes show
  no ER effects yet.
- **Anchors**: a dummy on a hand, finger, forearm or weapon bone → that side's hand attachment;
  any other dummy → its model-space point (feet, turned with the facing); a weapon-model dummy
  (10000s) → the kit's blade tip while a hit window is open, else the right hand; 11000+ → the
  left hand.
- **Particles**: billboards, streaks and trails are pushed each frame into the world's effect
  stream (`benilla_world::particles::buffer`, the lane the M2 particles and the weapon trail use),
  one batch per texture and blend, turned to the camera, sized and coloured from the emitter's
  keys over each particle's life; sprite sheets step the UV. Over-bright colours (ER's bloom)
  keep their hue and spend the excess on their weight. Lights are the world's own point lights
  (`terrain_stream::point_light`, the ones terrain and models take), at most 4. Budget: at most
  1200 live particles.
- **Bullets**: a bullet cue spawns `numShoot` bullets from the dummy, along the body's facing
  (the locked target's direction when locked), spread by `shootAngleInterval`; each carries its
  flight effect, flies `initVellocity` (to `maxVellocity`) for `life` s or `dist` m, turns toward
  the locked target by `homingAngle` deg/s, spawns `intervalCreateBulletId` along the way and its
  impact effect and `HitBulletID` where it stops (a unit it reaches or the end of its life).
  Purely visual: damage stays the server's.
- **Sounds**: `sound` cues queue `(file, position, volume, pitch)` in the live store; the core's
  sound module plays them on its kira mixer as 3D one-shots on the SFX category, from a body
  of an existing per-frame system (no new system).

### 2.4 The server steps aside

The client says `ERFX 1` or `ERFX 0` to the Souls script with every `MODE 1` announcement and
at once when the value changes (the bake finishes loading just after the mode turns on); `MODE 0`
clears it. The script hands it to the weapon-skills script (`W.on_er_fx`), which then skips
`W.play_vfx` (casts and glows) and the `spell` of `W.MISSILES`, including the marker missile on
an empty line, for that player. The damage path (missile flight time, bursts, buffs) is
unchanged. A client without the bake, with `er_fx = false` in `[live]`, or another player's
stock client still gets the stand-ins. `W.HIT_VFX` (per-element flashes on the struck unit)
stays for everyone: the client draws no hit effect on the target yet.

## 3. What is left out

Counted and printed by the bake; the list for the owner's data is in
`docs/souls/ash-effects-coverage.md` (`scripts/er_vfx/coverage.py`, from the Ash audit and the bake).

- Ashes with no TAE clip (catalogue: Repeating Thrust's own clips, Chilling/Poisonous Mist, ...)
  borrow another Ash's clip and so its cues.
- Model (605/10015) and GPU particles, distortion (607) and radial blur (608) appearances.
- Dummies on weapon models (10000+) take the blade or the hand, not the exact point.
- Sounds that need the floor or armour material (types 8, 15) are not baked.
- Effect ids below 1000 (400, 410, 420, 430) and a few others (440130, 440510, 450643–450658,
  525813) are in none of the three common banks (the only `sfxbnd_common*` the game has); the
  low ones look weapon-relative (an offset the weapon or its element adds) and are not resolved.
- Hit effects on the struck unit (AtkParam hit SFX by element) are not baked; the server's
  `W.HIT_VFX` flashes stay.
- Other players' Ashes: only our own running action fires cues.
- Glintblade Phalanx's kit row plays `a650_040010`, a clip without its bullet event (the blades
  are cued in `a650_040000`); a kit choice for the animation pipeline.
