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
- A skill's TAE file is `a<SwordArtsParam id>` (Lion's Claw is `a100`). Its steps follow the heavy
  attack's ids:
  - 30500 is the press (wind-up, charge window, hit), 30501 the hold loop, 30505 the tail an early
    release swaps in, as `Heavy1Charge` → `Heavy1` does for the heavy attack;
  - 30510 and 30515 are the follow-up's;
  - two-handed ids are 2000 higher.
  - Hits come from BehaviorParam with the weapon's own variation, so every weapon has its own
    windows and blade.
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
3. **Every kit carries every curated art.** The client picks one by name. Any weapon can then
   play any skill its moveset group allows, with hit windows and blade from that weapon's own
   behaviour rows and span. There are nine arts × 26 weapon rows × both grips × up to four steps:
   1,872 steps. Measured: `extracted.rs` grows from 3.2 MB to 7.8 MB, and the extract takes 35 s.
4. **Names.** Kit actions:
   - `Skill<art>` (30500, the press), `Skill<art>Release` (30505, the release tail);
   - `Skill<art>Follow` (30510), `Skill<art>FollowRelease` (30515);
   - `MeleeHeavy`, with no chain continuations, added after every other action so the kit's
     other ids do not move;
   - a step without a hit is left out, as any attack without one is.

   A grip with no clip of its own borrows the other grip's (Lion's Claw has only two-handed
   ones). The skill key plays `Skill<art>` in full. The charge release is the heavy key's alone,
   so the charged version always plays out, wind-up and all. 30505 starts mid-swing (its first
   hit is at 0.2–0.4 s), so on its own it would look cut off. The press's first hit is at
   0.9–1.7 s.
5. **The hook is the catalog row's `clip`, now a list.**
   - The server sends `clip=Skill100,JumpHeavy`, and the client plays the first name its kit has,
     else `Heavy1`.
   - The art per skill lives in the server's `W.SKILL_ARTS`, so it is live-tunable with no client
     change.
   - A kit imported before the skill clips still plays the old borrowed clip.
   - The client needs no new field, static or system, so it is hot-patchable.
   - The skill session had ended when this landed. Its server checks are untouched:
     `K.SKILL_HIT_WINDOW_MS` (3 s) covers every press's first hit (1.7 s at the latest).

## The arts

The names are the weapons' default skills, which tell us what each art is. 172 is a guess, from
its motion: 5.3 m forward, moving while held.

| art | Elden Ring | Played by |
|---|---|---|
| 100 | Lion's Claw | 1 Leaping Strike, 8 Thunder Leap |
| 101 | Impaling Thrust | 5 Lunge, 7 Frost Lunge |
| 103 | Spinning Slash | 2 Whirlwind, 11 Venom Sweep |
| 110 | Wild Strikes | 9 Bloodletting |
| 113 | the colossal weapon's skill | 12 Earthshaker |
| 114 | Unsheathe | (spare) |
| 117 | the torch's skill (a flame sweep) | 6 Flame Slash |
| 125 | the flail's skill | (spare) |
| 172 | a running charge (estimate: Charge Forth) | 13 Charging Rush |

The pose skills (3 Bulwark, 4 War Cry, 10 Sacred Blade) keep the `GuardCounter` brace.

## Not now (gaps found)

- The arts with no hit: war cries, Quickstep and the other buffs and steps (503, 650, 700, 800).
  The engine refuses an attack with no hit. A pose skill could play one, once the importer has a
  "pose" kind.
- Square Off (115), the halberd's 105 and the greatsword's 106 have empty TAE tables, and their
  clips live elsewhere.
- Arts ≥ 1000 (1034, 1041, 1171) have no `a<id>` TAE.
- Follow-ups and holds: the kit has `Skill<art>Follow` and the `…Release` tails, but the skill key
  plays only the full press (no tap/hold choice). The server takes one `SKILL_HIT` per start, so a
  multi-hit art lands once, at the catalogue's motion value.
- Names of the arts beyond the default skills. The game's text (FMG) is not unpacked.
- Closer matches. The weapon-skills session named these as nearer to its own picks:
  - Flaming Strike for Flame Slash;
  - Lightning Slash for Thunder Leap;
  - Bloody Slash for Bloodletting;
  - Ground Slam for Earthshaker;
  - Barricade Shield, War Cry and Sacred Blade for the three pose skills.

  Their art ids are unknown here. Once they are found, add them to `ARTS` in
  `scripts/er-skill-arts.py` and to `W.SKILL_ARTS` in the server script.

## Owner run order

All of this is game-derived and stays on the owner's machine.

1. In the donor's `tools` folder, with `ER_GAME_DIR` and `ER_FILES` set, run `python extract.py`,
   then `python <client>/scripts/er-skill-arts.py extract`.
2. Run `python <client>/scripts/er-skill-arts.py bake`. Copy the donor's `assets/player_anims.bin`
   to `benilla-config/combat/player_anims.bin`.
3. Build `import_kit`, then run `scripts/import-kits.ps1`.
4. Rebuild and restart the client. The clip file and the kits are read at start-up.
