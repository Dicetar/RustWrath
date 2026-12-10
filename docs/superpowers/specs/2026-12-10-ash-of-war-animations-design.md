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
   - **The press only.** Per weapon and grip, the press is the first of 40000, 40010 or 40060
     in `a(600 + t)` whose events give a hit. It is stored as step 30500. Follow-ups, holds and
     stance loops are left for later.
   - **Behaviour rows.** Judges below 3000 are the weapon's own (the donor's rule). An Ash's
     judge J (3000 and up) reads (J ÷ 1000) × 100000000 + var × 1000 + J mod 1000. var is tried as
     the weapon's variation, then its class's, then 0 (shared):
     - 3700 → 300000700;
     - 4011 (Spinning Strikes) → 400000011;
     - 6060 (DLC) → 600000060;
     - Loretta's Slash's 3441 has only class rows (301000441, …).

     The weapon rule would land on another variation's row, so it is not tried for these judges.
   - Measured: see [the arts](#the-arts). An art with no press clip with a hit plays its
     skill's fallback clip.
4. **Names.** Kit action `Skill<art>`, the press:
   - `MeleeHeavy`, with no chain continuations, added after every other action so the kit's
     other ids do not move;
   - a press without a hit is left out, as any attack without one is.

   The importer also names steps 30505, 30510 and 30515 (`Skill<art>Release`, `…Follow`,
   `…FollowRelease`), so later steps need no importer change. The script writes none yet.

   A grip with no clip of its own borrows the other grip's (an Ash's 40xxx ids carry no
   two-handed offset, so both grips mostly play the same clip). The skill key plays `Skill<art>`
   in full.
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
- 56 of the 95 arts have a press with a hit, giving 2,870 steps;
- `extracted.rs` grows from 3.2 MB to 13.0 MB, and the extract takes about 2 minutes;
- every press hits within 2.17 s (the slowest is 653; `K.SKILL_HIT_WINDOW_MS` is 3 s);
- all but one reach all 26 weapon rows in both grips. Loretta's Slash (118) has class rows only
  for halberds, so it reaches 10 weapon-and-grip pairs; the others play the skill's fallback
  clip.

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

- Clips for the pose skills. Playing War Cry's clip needs the pose skill to keep its buff and send
  no hit.
- 39 arts have no press with an attack event:
  204 216 218 219 226 302 501 502 503 504 505 506 507 509 600 601 602 603 604 605 606 650 651
  652 654 700 800 801 802 850 2000 2001 4010 4090 4130 4160 4180 4190 5050.
  - Most deal their damage through bullets (Ground Slam, the stomps, the roars, Carian
    Greatsword and Grandeur) or are buffs, steps and parries.
  - Since a9e86befb, `W.SKILL_ARTS` gives each of the 26 attack skills among them the closest
    Ash that has a press with a hit. For example, Ground Slam plays Earthshaker 212, the stomps
    play Stamp, and the roars play Troll's Roar 653. Only the pose and buff skills still play
    their fallback clip.
  - Their own clips need the donor's extractor to read bullet events as hits, or the skill to
    send its hit some other way.
- Arts ≥ 1000: 1034 is `a334` and 1041 is `a341`. Both deal their damage through bullets and have
  no melee hits. 1171's `a271` does not exist.
- Follow-ups, holds and stances: only the press is extracted. Ashes with a second press
  (40010/40020: Spinning Slash, Double Slash, Storm Blade) and stance loops (40050..40053) need
  the skill key to chain, which it does not do yet.

## Owner run order

All of this is game-derived and stays on the owner's machine.

1. In the donor's `tools` folder, with `ER_GAME_DIR` and `ER_FILES` set, run `python extract.py`,
   then `python <client>/scripts/er-skill-arts.py extract`.
2. Run `python <client>/scripts/er-skill-arts.py bake`. Copy the donor's `assets/player_anims.bin`
   to `benilla-config/combat/player_anims.bin`.
3. Build `import_kit`, then run `scripts/import-kits.ps1`.
4. Rebuild and restart the client. The clip file and the kits are read at start-up.
