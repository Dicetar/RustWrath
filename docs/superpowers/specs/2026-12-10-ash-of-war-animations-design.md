# Ash of War animations for weapon skills

Design, 2026-12-10, built the same day. The owner chose the feature on 2026-12-10. It follows
[weapon skills and attunements](2026-12-09-weapon-skills-attunements-design.md), whose first skills
borrow clips every kit already has (`JumpHeavy`, `Heavy2Charge`, …) and whose non-goals said "a real
import comes later". This is that import.

## Intent

A weapon skill should look like an Elden Ring Ash of War: Leaping Strike plays Lion's Claw's flip
and slam, Whirlwind plays Spinning Slash, and Lunge plays Impaling Thrust. Each uses the
game's own timing, root motion and hit windows, posed on our rig by the existing retarget.

## What already existed

- The donor's extractor (`tools/extract.py` in the local clone of
  Funny-Bones/ELDEN-RING-Combat-Rewrite) writes `src/sim/extracted.rs`. Its bake
  (`tools/bake_anims.py`) writes `assets/player_anims.bin`. Neither reads the skill pack
  `chr/c0000_a9x.anibnd.dcx`, which the owner has unpacked into `er-files`.
- An Ash's TAE file is `a(600 + swordArtsTypeNew)`, where swordArtsTypeNew is a u16 at
  SwordArtsParam offset 0x18. The ash-catalogue session found it and lists every Ash's file and
  ids in [the TAE list](2026-12-10-ash-of-war-tae-list.md). Blood Blade (224) is `a672`. The
  script reads the file from the param.
  - 40000 is the usual press. Stamp's strike is 40010, and stance Ashes attack with 40060.
    40001/40010/40020 are follow-ups, 40050..40053 a stance's enter and hold, and 4008x are steps.
  - Attack judge J calls a BehaviorParam_PC skill row, such as 300000000 + (J − 3000), "Shared
    [AOW] <Ash>" (the rule is under decision 3). The motion value and stamina come from there;
    timing and the blade come from the clip and the weapon.
  - `a(100 + t)` is not an Ash. It holds a weapon moveset's light and heavy attacks (305xx is a
    heavy attack). An earlier draft of this design read the skills from it, and was wrong.
- The kit importer (`crates/benilla-combat-core/src/kit_import.rs`) reads `extracted.rs` as text.
- A skill's catalog row (`RWROW weapon_skill … clip=…`) names the kit action the skill key plays.

## Decisions

1. **The donor's tools stay unedited.** A RustWrath script, `scripts/er-skill-arts.py`, imports
   them, adds the skill pack, and:
   - `extract` appends a generated `fn skill` table to the end of the donor's `extracted.rs`,
     between `BEGIN`/`END` marker comments, replacing any table an earlier run appended;
   - `bake` runs the donor's bake with the skill clips added to `wanted_clips`.

   *Why:* the donor clone already carries uncommitted local edits (the Light Greatsword
   rows). A RustWrath file is versioned and reviewable; another uncommitted edit would not be.
   Re-running the donor's `extract.py` drops the table, so the owner runs both, in order.
2. **A separate table, not new `fn attack` arms.** The table is
   `fn skill(weapon, two_hand, art: u32, step: u32) -> Option<ActionDef>`, with numeric arms
   `(index, grip, art, one-handed step id)`. The donor's `AttackKind` enum is untouched, so the
   donor crate still compiles with the table in place.
3. **Every kit carries every catalogue art.** The script reads the arts from the server script:
   every `er_art` (the ash-catalogue session's 104 skills) and every `W.SKILL_ARTS` pick. The client
   picks one by name. Any weapon can then play any skill its moveset group allows, with hit
   windows and blade from that weapon's own behaviour rows and span.
   - **Layouts.** Each art's `a(600 + t)` is read in one of three layouts. For each step, the
     first candidate clip that exists is taken; where the step must hit, the candidate must also
     have a hit for that weapon.
     - A stance (it has 40050): `Enter` 40050, `Hold` 40051 (the loop), the press 40060 (the
       light attack, must hit), `Follow` 40070 (the heavy attack, must hit).
     - A step (40080..40083 and no 40000): the press 40080, then `Back` 40081, `Left` 40082 and
       `Right` 40083. Their root motion (+z forward, +x left, the donor's convention) gives the
       directions.
     - Else a strike: the press is 40000, else 40010 (Stamp's 40000 has no hit), and must hit.
       `Follow` is the next strike, never the press itself: 40010, else 40001, else 40020.
   - **Poses.** If no weapon has a press with a hit, the art is a pose or buff Ash (War Cry,
     Golden Vow, Endure). Its press is then written with no hit. Ashes that deal their damage
     through bullets (Ground Slam, the roars, Carian Greatsword) come out the same way.
   - **Weapon types.** A weapon's own version of a clip is the base id + 100 × wepmotionCategory
     (EquipParamWeapon byte 0xE7) when the TAE has it, else the base id. Examples: twinblade
     42400 (category 24), fists 44200 (42), shields 44800 (48), and Parry's dagger and curved
     sword versions 42000 and 42800. Blocks 2, 3 and 59 (40200, 40300, 45900) are unexplained;
     no RustWrath weapon has those categories. Ash ids carry no two-handed offset (42000 is the
     dagger's), so both grips play the same clip.
   - **Behaviour rows.** Judges below 3000 are the weapon's own (the donor's rule). An Ash's
     judge J (3000 and up) reads (J ÷ 1000) × 100000000 + var × 1000 + J mod 1000. var is tried as
     the weapon's variation, then its class's, then 0 (shared):
     - 3700 → 300000700;
     - 4011 (Spinning Strikes) → 400000011;
     - 6060 (DLC) → 600000060;
     - Loretta's Slash's 3441 has only class rows (301000441, …).

     The weapon rule would land on another variation's row, so it is not tried for these judges.

     A weapon with no row for a judge, under either rule, borrows the row of the first weapon (in
     the donor's `WEAPONS` order) that has one, that is, a weapon type the Ash is native to.
     Loretta's Slash takes the Short Spear's class row 301600441. Prayerful Strike's judge 2 takes
     the Greatsword's 100400002, a marker with no motion value. It is no hit on any weapon, so
     nothing was missing there except the warning.
   - Measured: see [the arts](#the-arts).
4. **Names and kinds.** The table's step ids and the kit names the importer gives them
   (agreed with the weapon-skills session, which handles the keys for follow-ups and holds):

   | step | kit action | what |
   |---|---|---|
   | 30500 | `Skill<art>` | the press, a stance's light attack, a pose, a step forward |
   | 30510 | `Skill<art>Follow` | the next strike, a stance's heavy attack |
   | 30502 | `Skill<art>Enter` | a stance's enter |
   | 30501 | `Skill<art>Hold` | a stance's hold loop |
   | 30581..30583 | `Skill<art>Back`, `…Left`, `…Right` | a step's other directions |

   - A step with a hit is `MeleeHeavy`. A step with no hit but with i-frames (Quickstep 800,
     Bloodhound's Step 801, Blinkbolt 4130) is a `Dodge` that costs a backstep, as the parry
     does; the engine refuses a dodge that costs nothing. Any other step is a **pose**: `ActionKind::Guard`,
     written `pose` in the kit file. A pose has no contact window and no i-frames, costs nothing,
     and is interruptible throughout. Kit validation and compile accept it, and the importer
     keeps it rather than skipping "an attack without a hit".
   - The kit's authored `Parry` (a `Dodge`, costing a backstep, window frames 6 to 14) plays the
     Parry Ash's clip: `Skill302`'s source, so 42000, 42800 or 44800 where the weapon type has its
     own version. Its timing and window stay authored, because the donor reads no parry window
     from the TAE. A kit file without the skill table keeps `authored_parry`, and the client
     plays the rig's `Parry1H`. Skill 59 (the Parry Ash) sends `clip = "Parry"`, so both keys
     play this row.
   - An art that only projectile skills play (`W.MISSILES`, through `W.SKILL_ARTS` or
     `er_art`) presses with its cast, 40000, hit or not, and keeps 40010 as its follow-up
     (`missile_arts`, layout `MISSILE`). Glintblade Phalanx 200 and Glintstone Pebble 203 cue
     their bullets in 40000; before this, their press was the 40010 strike, so no blades flew.
     Flaming Strike 214 is shared with melee skills and keeps its hitting 40010.
   - Some projectile Ashes' strikes charge no stamina in their own rows: Sacred Blade 201, Storm
     Blade 210, Vacuum Slice 220, Sacred Ring of Light 222, Blood Blade 224, and the mists 227
     and 228. The importer gives the first hit of such a strike the weapon's `Heavy1` cost.
     Without that cost, the strike was skipped as "costs no stamina" and the skill played its
     fallback clip.
   - `Skill<art>.next_light` is `Skill<art>Follow` when the art has one. A skill-key press in the
     press's input window buffers into it. No other skill action continues. Skill actions come
     after every other action, so the kit's other ids do not move. The light key must not follow
     a skill's `next_light`; the weapon-skills session guards that on the client.
   - The importer still names 30505 and 30515 (`…Release`, `…FollowRelease`) for a table that
     has them; the script writes none.
   - The skill key plays `Skill<art>` in full. A pose skill does not report hits
     (`ActiveSkill.reported = info.pose`).
5. **The hook is the catalog row's `clip`, now a list.**
   - The server sends `clip=Skill100,JumpHeavy`, and the client plays the first name its kit has,
     else `Heavy1`.
   - The art per skill lives in the server's `W.SKILL_ARTS`, so it is live-tunable with no client
     change.
   - A kit imported before the skill clips still plays the old borrowed clip.
   - The client needs no new field, static or system, so it is hot-patchable.
   - The skill session had ended when this landed. Its server checks are untouched:
     `K.SKILL_HIT_WINDOW_MS` (3 s) covers every press's first hit (2.17 s at the latest, art 653).

## The arts

The picks for the first 13 skills, which had borrowed clips. Skills 14 and up each play their own
`er_art` ([the catalogue](2026-12-10-ash-of-war-catalogue.md)). Names come from WitchyBND's
Paramdex, through that session's `er-ashes.json`. Measured on the owner's files:
- all 95 arts are extracted, giving 7,540 steps (both grips). 2000 and 2001 (Dryleaf Whirlwind's
  a858, Wings of the Crucible's a856) have their clips in c0000_dlc01. The donor does not read
  that pack, so `SKILL_PACKS` adds it. Both presses hit; the bake has 1,703 clips;
- 57 arts (59 with the two DLC01 Ashes) have a press with a hit, and 36 are poses (bullets, buffs, parries and steps without
  a hit). The 6 stances (110, 111, 114, 115, 4110, 4120) carry `Enter`, `Hold` and `Follow`,
  and 18 strikes carry a `Follow`;
- `extracted.rs` grows from 3.2 MB to 24.3 MB, and the extract takes about 80 s;
- every press hits within 2.17 s (the slowest is 653; `K.SKILL_HIT_WINDOW_MS` is 3 s);
- every hitting step reaches all 26 weapons. Loretta's Slash (118) gets there through the Short
  Spear's row (decision 3). There are 7,540 steps, and the extract prints no "no behaviour row".

Ground Slam (506) does its damage through bullets and has no attack event, so 12 Earthshaker
plays Earthshaker (212) instead (a9e86befb).

| art | TAE | Elden Ring | Played by |
|---|---|---|---|
| 100 | a600 | Lion's Claw | 1 Leaping Strike, 8 Thunder Leap |
| 101 | a601 | Impaling Thrust | 5 Lunge, 7 Frost Lunge |
| 103 | a603 | Spinning Slash | 2 Whirlwind |
| 110 | a610 | Wild Strikes | (spare) |
| 111 | a611 | Spinning Strikes | 11 Venom Sweep |
| 113 | a613 | Prelate's Charge | 13 Charging Rush |
| 114 | a614 | Unsheathe | (spare) |
| 214 | a663 | Flaming Strike | 6 Flame Slash |
| 224 | a672 | Blood Blade | 9 Bloodletting |
| 212 | a661 | Earthshaker | 12 Earthshaker (Ground Slam, 506, has no attack event) |

- Thunder Leap stays on Lion's Claw. Lightning Slash (217) is a slash, and the skill is a leap.
- The pose skills (3 Bulwark, 4 War Cry, 10 Sacred Blade) keep the `GuardCounter` brace. War Cry
  (651) and Sacred Blade (201) do have clips with hits, but a pose skill sends no `SKILL_HIT`.

## Not now (gaps found)

- Bullet Ashes are poses in the kit, with their own clip and no hit:
  204 216 218 219 226 302 501..507 509 650 652 654 4010 4130 4160 4180 4190 5050.
  - Since a9e86befb, `W.SKILL_ARTS` gives each attack skill among them the closest Ash that has
    a press with a hit: Ground Slam plays Earthshaker 212, the stomps play Stamp, and the roars
    play Troll's Roar 653.
  - An attack skill must not list a pose's name before a hitting one. The client would play the
    pose and never send the `SKILL_HIT` the server waits for.
  - Since 87efd5983 the ranged Ashes in `W.MISSILES` are `pose = 1` and the server lands their
    projectile. They play their own clip, and the server ignores the client's hits for them.
- Arts ≥ 1000: 1034 is `a334` and 1041 is `a341`. Both deal their damage through bullets and have
  no melee hits. 1171's `a271` does not exist.
- Only one follow-up per strike: 40020 (Storm Blade's third strike, Double Slash's) and the
  variant ids 40003..40005 are not extracted. A stance's 40052/40053 are not extracted either.
- Unexplained weapon-type blocks 2, 3 and 59 (40200, 40300, 45900) are never picked.

## Owner run order

All of this is game-derived and stays on the owner's machine.

1. In the donor's `tools` folder, with `ER_GAME_DIR` and `ER_FILES` set, run `python extract.py`,
   then `python <client>/scripts/er-skill-arts.py extract`.
2. Run `python <client>/scripts/er-skill-arts.py bake`. Copy the donor's `assets/player_anims.bin`
   to `benilla-config/combat/player_anims.bin`.
3. Build `import_kit`, then run `scripts/import-kits.ps1`.
4. Rebuild and restart the client. The clip file and the kits are read at start-up.
