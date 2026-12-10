# Every Ash of War as a weapon skill (2026-12-10)

The owner asked for two things: find where the animations live for the arts the first animation
pass could not resolve (Square Off 115, the halberd's 105, the greatsword's 106, and arts ≥ 1000),
and turn every other Elden Ring Ash of War into a RustWrath weapon skill. The animation pipeline
is the er-skill-anims thread's (`docs/superpowers/specs/2026-12-10-ash-of-war-animations-design.md`);
this note covers the data and the catalogue.

## Sources

- Params: the donor's `param.rows(...)` on `er-files/regulation-bin`.
- Row names and field layouts: WitchyBND's Paramdex,
  `D:/Projects/er-unpack-tools/witchy/Assets/Paramdex/ER/{Names,Defs}`. It names every
  SwordArtsParam, EquipParamGem, EquipParamWeapon and BehaviorParam_PC row, so no wiki list was
  needed. Its Defs are packed without alignment, so offsets past a bitfield can be off by a byte:
  the offsets below were checked against known rows.

## Which TAE an art uses

- SwordArtsParam rows are 32 bytes. `u16 swordArtsTypeNew` is at **0x18**.
- An art's TAE is **`a(100 + swordArtsTypeNew)`**: the file in `c0000.anibnd` and the clip prefix
  `a<file>_<anim>`.
- That equals `a<art id>` only for arts 100..125. Examples where it differs: 200 Glintblade
  Phalanx → a150, 201 Sacred Blade → a151, 224 Blood Blade → a172, 503 Kick → a212, 651 War Cry →
  a241, 700 Endure → a250, 800 Quickstep → a255.
- The weapon's own moveset TAE is `a<wepmotionCategory>` (EquipParamWeapon byte 0xE7, which the
  donor calls `category`; weaponCategory is 0xE6). Its 305xx are the heavy attacks, 306xx the jump
  attacks and 39000/39010 the guard counters. It holds no skills.

## The arts the first pass could not resolve

- **115 Square Off, 105 Charge Forth, 106 Stamp (Upward Cut):** the TAE files a115, a105 and a106
  are absent from c0000.anibnd (not empty), and no `a115_*`, `a105_*` or `a106_*` clip exists in
  any unpacked pack: c0000_a00_*, a0x..a6x, a9x, dlc01, dlc02. Their behaviour rows do exist
  (BehaviorParam_PC 300000700/701/705/706 "Shared [AOW] Square Off", 300000270..281 and
  301701900..911 Charge Forth, 300000290/295 Stamp (Upward Cut)).
- About 30 more base-game Ashes are missing the same way (the table below marks them).
- **Found (2026-12-10): the second layout is `a(600 + swordArtsTypeNew)`, with ids 40000 and up.**
  Ashes come in two layouts, both in `c0000.anibnd` (TAE) and `c0000_a9x` (clips):
  - `a(100+t)` with 305xx (one hand) and 325xx (two hands): press, release, follow, follow release;
  - `a(600+t)` with 40xxx: 40000 the press, 40001/40005/40010/40020 follow-ups or holds, 402xx/403xx
    variants, 4005x..40070 stances (40050 enter, 40051..40053 hold, 40060/40070 the two attacks,
    as in Square Off a615 and Overhead and Wing Stance), 4008x steps (Quickstep a755), and 42xxx..45xxx
    extras (4590x/4580x look like the two-handed or charged form).
  Of the 68 Ashes with no 305xx/325xx clip in `a(100+t)`, 60 have clips in `a(600+t)`: Charge
  Forth a605, Stamp a606/a607, Square Off a615, Dynast's Finesse a771, Quickstep a755, and others.
  The 8 with neither are Repeating Thrust 109, Thops's Barrier 309, Waves of Darkness 508,
  Royal Knight's Resolve 601, Shared Order 605, Shriek of Sorrow 4190, Igon's Drake Hunt 4210
  and Shield Strike 8000. (`c0000_a7x`/`a8x` do not exist in Elden Ring; they are Dark Souls packs.)
- **Arts ≥ 1000** are weapon-unique skills, not Ashes, and follow the same rule:
  - 1034 Bloodboon Ritual (Mohgwyn's Sacred Spear) → a334;
  - 1041 Onyx Lords' Repulsion → a341.

  Both use anim ids 90100..90332, not 305xx. They have no melee hit events: their damage is
  bullets.
  - 1171 Dynast's Finesse (Bloody Helice) → its clips are in a771 (40000, 40010, 40020), not a271. Its behaviour rows are 300602900..908.

## Ash list and weapon types

- EquipParamGem: the real Ashes are the rows with id = art × 100 (10000 Lion's Claw …). Rows
  below 10000 are test or duplicate rows.
- The mount flags are bits at bytes **56..61**:
  - 56: Dagger, SwordNormal, SwordLarge, SwordGigantic, SaberNormal, SaberLarge, katana,
    SwordDoubleEdge;
  - 57: SwordPierce, RapierHeavy, AxeNormal, AxeLarge, HammerNormal, HammerLarge, Flail,
    SpearNormal;
  - 58: SpearLarge, SpearHeavy, SpearAxe, Sickle, Knuckle, Claw, Whip, AxhammerLarge;
  - 59: the bows, crossbow, ballista, staff and seal;
  - 60: the small, medium and great shields, Torch, HandToHand, PerfumeBottle, ThrustingShield,
    ThrowingWeapon;
  - 61: ReverseHandSword, LightGreatsword, GreatKatana, BeastClaw.
- Some names mislead: SwordDoubleEdge = twinblade, SpearHeavy = great spear, SpearAxe = halberd,
  AxhammerLarge = colossal weapon. Checked against Ice Spear (twinblades, spears, great spears,
  halberds) and Lion's Claw.
- ER type → RustWrath group:
  - blades-1h: SwordNormal, SaberNormal, katana, SwordPierce, LightGreatsword;
  - blades-2h: SwordLarge, SwordGigantic, SaberLarge, RapierHeavy, GreatKatana;
  - poles: SwordDoubleEdge, SpearNormal, SpearHeavy, SpearAxe, Sickle;
  - blunt-2h: HammerLarge, AxhammerLarge;
  - fists: Knuckle, Claw, HandToHand, BeastClaw;
  - dagger: Dagger, ReverseHandSword;
  - axe-1h: AxeNormal;
  - axe-2h: AxeLarge;
  - mace-1h: HammerNormal, Flail;
  - held-offhand: Torch.

  Bow, staff, seal, shield, whip, perfume and throwing types have no group.
- 115 Ashes; 94 fit a group. War Cry, Sacred Blade and Earthshaker were already skills 4, 10 and
  12 and only gained `er_art`. The other 91 became skills 14 and up.

## Owner steps (not done by agents)

1. Nothing to unpack: the missing Ashes are in `a(600+t)` (above). The er-skill-anims pipeline
   needs a second step table for the 40xxx layout.
2. After the er-skill-anims pipeline lands:
   - run its extract and bake;
   - run `scripts/import-kits.ps1`;
   - rebuild and restart the client.

   Until then each skill plays its `clip` fallback.

## The catalogue

Two subagents designed the entries: one for the attack Ashes, one for the stances, buffs and
steps. The coordinator merged them and checked them against the param data: groups, keys,
fields, and a stone pool for every named skill. Mana cost is the shared `W.skill_cost`. The full
data, with every Ash's ER weapon types, is in the session's `er-ashes.json` (not committed: game
derived).

Server changes made for the catalogue to work:
- a skill with both a `buff` and a hit (`mv > 0`, the stance Ashes) applies the buff and still
  opens its hit;
- stone-lore codes attunements as 1000 + id, because skill ids now pass 100;
- the "Ask about a stone" list and the Common Skill Stone options are paged by 20, since a 3.3.5
  gossip menu holds about 32 items;
- `W.skill_clips` falls back to the skill's own `er_art` when `W.SKILL_ARTS` has no pick and the
  skill has a hit.

"Real hit clip extracted" means the art's TAE has 305xx/325xx steps with hit windows in the
packs unpacked today. Without one the skill plays its `clip` fallback.

| id | skill | kind | er_art | TAE | real hit clip extracted |
|---|---|---|---|---|---|
| 1 | Leaping Strike | common | 100 | a100 | yes |
| 2 | Whirlwind | common | 103 | a103 | yes |
| 3 | Bulwark | common | - | - | - |
| 4 | War Cry | common | 651 | a241 | yes |
| 5 | Lunge | common | 101 | a101 | yes |
| 6 | Flame Slash | named | 117 | - | - |
| 7 | Frost Lunge | named | 101 | a101 | yes |
| 8 | Thunder Leap | named | 100 | a100 | yes |
| 9 | Bloodletting | named | 110 | a110 | yes |
| 10 | Sacred Blade | named | 201 | a151 | yes |
| 11 | Venom Sweep | named | 103 | a103 | yes |
| 12 | Earthshaker | named | 212 | a161 | no |
| 13 | Charging Rush | named | 113 | a113 | yes |
| 14 | Lion's Claw | common | 100 | a100 | yes |
| 15 | Impaling Thrust | common | 101 | a101 | yes |
| 16 | Piercing Fang | common | 102 | a102 (missing) | no |
| 17 | Spinning Slash | common | 103 | a103 | yes |
| 18 | Charge Forth | common | 105 | a105 (missing) | no |
| 19 | Stamp (Upward Cut) | common | 106 | a106 (missing) | no |
| 20 | Stamp (Sweep) | common | 107 | a107 | no |
| 21 | Blood Tax | named | 108 | a108 (missing) | no |
| 22 | Repeating Thrust | common | 109 | a109 (missing) | no |
| 23 | Wild Strikes | common | 110 | a110 | yes |
| 24 | Spinning Strikes | common | 111 | a111 | yes |
| 25 | Double Slash | common | 112 | a112 | yes |
| 26 | Prelate's Charge | named | 113 | a113 | yes |
| 27 | Unsheathe | common | 114 | a114 | yes |
| 28 | Square Off | common | 115 | a115 (missing) | no |
| 29 | Giant Hunt | common | 116 | a116 (missing) | no |
| 30 | Loretta's Slash | named | 118 | a118 (missing) | no |
| 31 | Poison Moth Flight | named | 119 | a119 (missing) | no |
| 32 | Spinning Weapon | common | 120 | a120 | yes |
| 33 | Storm Assault | common | 122 | a122 (missing) | no |
| 34 | Stormcaller | common | 123 | a123 (missing) | no |
| 35 | Sword Dance | common | 124 | a124 (missing) | no |
| 36 | Glintblade Phalanx | named | 200 | a150 | yes |
| 37 | Ice Spear | named | 202 | a152 (missing) | no |
| 38 | Glintstone Pebble | named | 203 | a153 | no |
| 39 | Bloody Slash | named | 204 | a154 (missing) | no |
| 40 | Lifesteal Fist | named | 205 | a155 | yes |
| 41 | Eruption | named | 207 | a156 | no |
| 42 | Prayerful Strike | named | 208 | a157 | yes |
| 43 | Gravitas | named | 209 | a158 | yes |
| 44 | Storm Blade | common | 210 | a159 | yes |
| 45 | Golden Land | named | 213 | a162 (missing) | no |
| 46 | Flaming Strike | named | 214 | a163 | yes |
| 47 | Thunderbolt | named | 216 | a164 | no |
| 48 | Lightning Slash | named | 217 | a165 | yes |
| 49 | Carian Grandeur | named | 218 | a166 | yes |
| 50 | Carian Greatsword | named | 219 | a167 | yes |
| 51 | Vacuum Slice | common | 220 | a168 (missing) | no |
| 52 | Black Flame Tornado | named | 221 | a169 (missing) | no |
| 53 | Sacred Ring of Light | named | 222 | a170 | no |
| 54 | Blood Blade | named | 224 | a172 | yes |
| 55 | Phantom Slash | named | 225 | a173 | no |
| 56 | Spectral Lance | named | 226 | a174 (missing) | no |
| 57 | Chilling Mist | named | 227 | a175 | yes |
| 58 | Poisonous Mist | named | 228 | a176 | yes |
| 59 | Parry | common | 302 | a192 (missing) | no |
| 60 | Hoarfrost Stomp | named | 501 | a210 | no |
| 61 | Storm Stomp | common | 502 | a211 | yes |
| 62 | Kick | common | 503 | a212 | no |
| 63 | Lightning Ram | named | 504 | a213 | yes |
| 64 | Flame of the Redmanes | named | 505 | a214 (missing) | no |
| 65 | Ground Slam | common | 506 | a215 | yes |
| 66 | Golden Slam | named | 507 | a216 | yes |
| 67 | Waves of Darkness | named | 508 | a217 (missing) | no |
| 68 | Hoarah Loux's Earthshaker | named | 509 | a218 | no |
| 69 | Determination | common | 600 | a230 (missing) | no |
| 70 | Royal Knight's Resolve | named | 601 | a231 | no |
| 71 | Assassin's Gambit | named | 602 | a232 (missing) | no |
| 72 | Golden Vow | named | 603 | a233 | no |
| 73 | Sacred Order | named | 604 | a234 | no |
| 74 | Shared Order | named | 605 | a235 | no |
| 75 | Seppuku | named | 606 | a236 | no |
| 76 | Cragblade | common | 607 | a237 (missing) | no |
| 77 | Barbaric Roar | common | 650 | a240 | no |
| 78 | Beast's Roar | common | 652 | a242 (missing) | no |
| 79 | Troll's Roar | common | 653 | a243 (missing) | no |
| 80 | Braggart's Roar | common | 654 | a244 (missing) | no |
| 81 | Endure | common | 700 | a250 | no |
| 82 | Quickstep | common | 800 | a255 | yes |
| 83 | Bloodhound's Step | named | 801 | a256 | yes |
| 84 | Raptor of the Mists | named | 802 | a257 | yes |
| 85 | White Shadow's Lure | named | 850 | a260 (missing) | no |
| 86 | Dryleaf Whirlwind | named | 2000 | a358 | no |
| 87 | Aspects of the Crucible: Wings | named | 2001 | a356 | no |
| 88 | Spinning Gravity Thrust | named | 4000 | a360 | no |
| 89 | Palm Blast | named | 4010 | a361 | no |
| 90 | Raging Beast | named | 4060 | a373 | no |
| 91 | Savage Claws | named | 4070 | a374 | no |
| 92 | Blind Spot | named | 4090 | a376 | no |
| 93 | Swift Slash | named | 4100 | a377 | no |
| 94 | Overhead Stance | named | 4110 | a378 | no |
| 95 | Wing Stance | named | 4120 | a379 | no |
| 96 | Blinkbolt | named | 4130 | a380 | no |
| 97 | Flame Skewer | named | 4140 | a381 | no |
| 98 | Savage Lion's Claw | named | 4150 | a382 (missing) | no |
| 99 | Divine Beast Frost Stomp | named | 4160 | a383 (missing) | no |
| 100 | Flame Spear | named | 4170 | a384 (missing) | no |
| 101 | Carian Sovereignty | named | 4180 | a385 (missing) | no |
| 102 | Shriek of Sorrow | named | 4190 | a386 (missing) | no |
| 103 | Ghostflame Call | named | 4220 | a464 (missing) | no |
| 104 | The Poison Flower Blooms Twice | named | 5050 | a405 | no |

## Ashes that need a custom effect

The server has no dash, i-frames, teleport, taunt, invisibility, guard break, self-damage,
lifesteal, pull or delayed second hit. These skills use the nearest effect it does have:

- Piercing Fang ignores the target's guard
- Giant Hunt hoists the target into the air before throwing it down
- Bloody Slash costs the user a share of their own health
- Lifesteal Fist heals the user for part of the damage dealt
- Prayerful Strike also heals the user
- Gravitas pulls enemies in toward the user
- Thunderbolt strikes the target at range, not in melee
- Black Flame burns a share of the target's max health
- Blood Blade costs the user a share of their own health
- Phantom Slash summons a spectral double that swings a second, delayed sweep
- Kick breaks the target's guard
- Hoarah Loux's Earthshaker shakes the ground three times
- Blind Spot sidesteps behind the target before the stab
- Blinkbolt teleports the user through the target
- Parry: a real deflect window that negates the incoming hit and staggers the attacker.
- Determination: the boost is consumed by the next attack only.
- Royal Knight's Resolve: a much larger (about +50%) boost consumed by the next attack only.
- Assassin's Gambit: invisibility at range and silent footsteps (lose the target's attention).
- Golden Vow: a party aura for nearby allies and a damage-negation bonus.
- Sacred Order: extra damage against undead only.
- Shared Order: share the blessing with nearby allies' weapons; extra damage against undead only.
- Seppuku: self-damage on cast and +blood counter on every hit while the buff lasts.
- Barbaric Roar: heavy attacks become a barbaric chained combo.
- War Cry: charged heavy attacks become a running forward swing.
- Braggart's Roar: lowered damage negation while the roar lasts; heavy attacks become a chained combo.
- Endure: a damage-negation bonus while enduring.
- Quickstep: a fast directional dash with invincibility frames.
- Bloodhound's Step: a long blurred dash with invincibility frames that leaves an afterimage.
- Raptor of the Mists: a crouch that, when struck, vanishes into mist and lifts the user into the air (evade, then optional plunge).
- White Shadow's Lure: a whistle that lures enemies' attention to the user (taunt/aggro pull).
