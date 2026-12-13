# The twelve checks of all 104 Ashes (2026-12-13)

Owner: "recheck all ashes like 12 times for different issues, and only then fix all issues". Each
check went over every Ash against Elden Ring's own files (`scripts/ash-audit/er_facts.py`: each
clip's hits, bullets, effects given and windows) and ours (the kits, the effects bake, the server
rows). `scripts/ash-audit/recheck.py` repeats the parts a script can do. Findings first; what was
done about each is the last section. Nothing here was seen in game.

## 1. Is it the right clip?

- Every Ash but Bulwark (ours, not Elden Ring's) has its own Elden Ring clip in all 94 kits, with
  the twinblade, fist, dagger and shield versions where the game has them.
- Flame Slash and Flaming Strike skip their first half: the press is the spray of fire (40000), the
  lunge cut (40010) is its second press. Ours starts at the cut, so no fire is ever sprayed.
- Troll's Roar skips its roar (40000) and starts at the slam that follows it (40010).
- Stamp starts at the cut, not the stamp before it. Kept: one press, one blow.
- Raptor of the Mists plays Storm Assault: its own clip is a dodge with no blow. Kept.

## 2. Does the whole Ash play?

- **The kits call an early release a second press.** 40001 is the tapped version of a charge, let go
  inside the press's release window (SpEffect 100285; 100286 for 40002). Ours plays it after the
  full charge. Charge Forth, Black Flame Tornado, Swift Slash, Flame Spear.
- **No tap at all, always the full charge:** Carian Grandeur (2 releases), Carian Greatsword, Carian
  Sovereignty, Palm Blast, Divine Beast Frost Stomp.
- **The end is missing:** Ground Slam and Golden Slam leap and never land (the landing, with the
  blow, is 40004). Prelate's Charge and Charging Rush stop mid-run (loop 40003, finish 40004).
- **A second press does nothing** (projectile Ashes refuse a follow-up): Glintblade Phalanx,
  Glintstone Pebble, Golden Land, Storm Blade, Sacred Ring of Light, Blood Blade, Thunderbolt,
  Lightning Ram, Hoarah Loux's Earthshaker, Carian Sovereignty.
- **Follow-up never extracted:** Flame Skewer, Raging Beast, Thunderbolt, Lightning Ram, Earthshaker.
- **Chains stop at two** (40020 unused): Double Slash, Stormcaller, Storm Blade, Sacred Ring of
  Light, Blood Blade, Bloodletting. Storm Blade, Sacred Ring and Blood Blade go round for ever.
- Wild Strikes and Spinning Strikes have later variants of their finisher (40062, 40063…), the same
  blows from another pose. Left out.

## 3. Does it land when the blade is seen to?

- Ground Slam and Golden Slam strike at 0.7 s, in the middle of the leap.
- Black Flame Tornado lands everything on the first cut (1.2 s); the tornado bursts at 4.3 s.
- Ashes with a swing and a projectile land as one blow at the projectile: Ice Spear (the thrust is
  at 0.5 s), Storm Blade, Golden Land, Vacuum Slice, Sacred Ring, Blood Blade, Flame Spear.
- Everything else is within 0.1 s of Elden Ring.

## 4. Does it reach as far as it looks?

Yards; an Elden Ring metre is 1.09. Too short: Glintblade Phalanx 8 (game 25+), Spectral Lance 12
(30), Flame Spear 12 (24), Beast's Roar 6 (16), Sacred Ring 10 (15), Carian Sovereignty 6 (13),
Ice Spear 10 (13), Glintstone Pebble 12 (15), Blood Blade 8 (11), Hoarfrost Stomp 6 (10).
Divine Beast Frost Stomp is a ring here; the game's frost runs forward in a fan. Ground Slam is 5
where the game's shock is 2.5 m: kept, a ring of 3 yards would miss large creatures.

## 5. Who does it strike?

- A frontal melee Ash adds only hostile or fighting units of its area, so a neutral creature in the
  fire of a Flaming Strike is untouched unless the blade itself meets it (the Vacuum Slice fault
  again): 13 Ashes.
- The rest hold: line of sight, the selection, services and critters left alone.

## 6. Does it hit as hard as it should?

A charged heavy swing is 1.73 times the weapon here, straight from Elden Ring, but the Ashes were
set by hand at 0.8 to 1.8, so the slowest and dearest Ash was weaker than a held heavy. Motion value
of the press, ours against the game's (flat damage counted as 100 = 1.0): Lion's Claw 1.7 / 2.4,
Carian Grandeur 2.7 / 4.0, Palm Blast 1.5 / 4.6, Spinning Weapon 1.4 / 4.3, Dryleaf Whirlwind 1.3 /
4.4, Savage Claws 1.2 / 4.9, Bloody Slash 1.4 / 3.2, Repeating Thrust 1.5 / 3.3, Storm Assault 1.2 /
3.8, and some 45 more. Stronger here than there: Glintblade Phalanx, Thunderbolt, Glintstone Pebble,
Hoarfrost Stomp, Storm Stomp, Lightning Ram, Blinkbolt, Lifesteal Fist. Sacred Blade and Cragblade
strike in the game (2.5 and 1.8) and only buff here.

Every Ash costs the same mana. The game's FP runs from 0 (Kick, Parry) through 14 (the usual) to 30
(Black Flame Tornado, Sovereignty) and 40 (Golden Vow).

## 7. What does it do to you and to them?

- Blood Tax drains life in the game; Prayerful Strike and Lifesteal Fist heal. None do here.
- Bloody Slash, Blood Blade and Seppuku cut their user; here they are free.
- Gravitas pulls everything near towards you. Not here.
- Quickstep and Bloodhound's Step are dodges; the text speaks only of footing.

## 8. Does it look right?

- Drawn by the native effects engine from the game's own files. Open there, not here: emitters of
  type 2202 (16 Ashes), proxies (10), node motions 106/120/83 (22), distortion and radial blur (44).
- Effects 400, 410, 420 that the bake reports missing are in no Elden Ring bank: not a gap.
- The release, follow-up and landing clips have their own cues, already baked, that never played.
- 103 and 104 have no events in the game's files.

## 9. Projectiles

- Beast's Roar is a projectile in the game, a still burst here.
- Golden Land, Waves of Darkness, Eruption, Lightning Slash, Storm Assault, Stormcaller, Gravitas,
  Swift Slash: the swing lands here, the bullet after it only shows. Its damage is in check 6.

## 10. Sounds

- **The character never shouts:** 22 Ashes cue a voice (the roars, War Cry, Lion's Claw, the thrusts,
  Seppuku…) that is in the voice bank `vcmain.bnk`, which the bake does not read.
- 103 and 104 have none in the game's files.

## 11. Pressing it

- **A missed Ash locks the next one.** The server holds "busy" for 3 s or more after a press until it
  lands, so whiffing and pressing again is refused. In the live log: Overhead Stance, Whirlwind,
  Flame Skewer, Stamp.
- No projectile or burst can be cancelled before its blow.
- Charges ignore the key (check 2).

## 12. Text, weapons, log

- Texts that say something else than the Ash does: Quickstep, Bloodhound's Step (no word of the
  step), Flame Slash and Flaming Strike (the spray), the charges (no word of holding), all changed
  reaches.
- Square Off: the owner asked for it on more than one-handed blades (2026-12-13).
- The live log has no script error from an Ash.

## What was done (2026-12-13)

On the server, live as soon as `rustwrath_weapon_skills.lua` is deployed:

- Check 6: every Ash hits at Elden Ring's motion value, and its mana follows the game's FP cost.
- Check 3: an Ash with a swing and a projectile, or with several strikes, lands each at its own time
  (`W.PLAYS`). Black Flame Tornado bursts at the end; the slams land at the landing.
- Checks 4, 9: reaches of the projectiles and of the frost fan are the game's; Beast's Roar flies.
- Check 5: the creature you aim at is struck even when neutral.
- Check 7: Blood Tax, Prayerful Strike and Lifesteal Fist heal; Bloody Slash, Blood Blade and Seppuku
  cost health; Gravitas pulls (not bosses).
- Check 11: a missed Ash no longer locks the next; only a 300 ms guard against a double press.
- Check 12: texts match.

In the client and the kits, which **need a client build and a kit import together**:

- Check 2: a tap releases early (both stages of Carian Grandeur), a hold charges; second and third
  presses go on through the chain; Ground Slam and Golden Slam land; Charging Rush and Prelate's
  Charge run while held and finish on release.
- Check 1: Flame Slash and Flaming Strike spray fire first, the lunge cut is the second press; Troll's
  Roar roars first, the slam is the second press.
- Check 11: an Ash that the game lets be cancelled can be.
- Check 10: the roars shout, in a man's or a woman's voice after the character (`bake.py` reads
  `vcmain.bnk`; the voices' names are in `WwiseValueToStrParam_Switch_PlayerVoiceType`). Baked into the
  effects folder; the client part hot-patches. The other cues are silent in the game too: the attack
  grunt `c100008600` is empty for every voice, `c103463100` (Gravitas) is in no bank, `c100050300` is
  a silence.

Checked: both Lua tests pass; the extract ran over the whole game and all 94 kits import from it with
the previous importer, which skips only the third pieces it has no name for.

2026-12-13, with the owner's go-ahead to build: the client builds (`live_code`), all combat-core and
souls tests pass, and all 94 kits import with the new importer, third pieces included. Four
`benilla-world` tests fail that count the liquids and sky parts of the installed game data; the
same four fail with this work's changes to that crate taken out. **Nothing was seen in game.**

Check 8, the effects, done on 2026-12-13: distortion and radial blur (44 Ashes) are drawn; particles
make their random turns (half of the effects set them); Phantom Slash's knight swings and the Wings of
the Crucible beat (`fxr/m<id>_<animation>.poses`); all 44 effect models have their texture (14 drew
white). None of the 546 baked effects has a GPU particle. dx patched the last batch (dc0f47e15) into
the owner's running client at 14:55 without an error.

Open, for the owner's eyes: nothing here was seen in game. How far a distortion bends is judged, not
read from the files; `[live] er_fxr_distortion` and `er_fxr_blur` scale it. Not made, and too small to
see: wind on particles (732, 734). A legacy tracer (606) is in one effect that no Ash plays.

The owner's first look in game (2026-12-13) found four more, fixed the same day:

- **Parts of effects stood at odd angles, in most Ashes.** Three causes. The engine turned nodes the
  wrong way about X and Y (+X lifts an effect's north, +Y swings it left; the evidence is on
  `euler_zxy`). Effects on a hand or weapon bone kept the direction that bone has in the rest pose;
  they now turn with the weapon as drawn. The orientation modes of models were numbered wrongly.
- **Spinning Slash drew loops of wind.** The trail followed blade samples that exist only inside hit
  windows and jumped between them. It now follows the drawn weapon (`weapon_trail::drawn_blades`).
- **Thrust trails zigzagged.** The ribbon turned to the camera when the blade moved along itself.
- **No walking in Unsheathe or Square Off.** The movement keys now walk the body while the key holds
  the stance; its upper body stays over the walking legs.

A trail with a normal map bends the view behind it in Elden Ring. That bending is not drawn yet; the
white ones are left out, because drawn plainly they were a pale plate (Vacuum Slice's crescent).

Kept different on purpose, each as its text in the catalogue says: Stamp starts at the cut (its stamp
strikes nothing), Raptor of the Mists strikes (the game's is a dodge with no blow), and the finishers
of Wild Strikes and the stances play one of the game's several poses for the same blows.
