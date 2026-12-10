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
- A skill's TAE file is `a(100 + swordArtsTypeNew)`, where swordArtsTypeNew is a u16 at
  SwordArtsParam offset 0x18 (found by the ash-catalogue session). It equals `a<art>` only for
  arts 100..125; Blood Blade, 224, is `a172`. The script reads the file from the param. Its steps
  follow the heavy attack's ids:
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
3. **Every kit carries every catalogue art.** The script reads the arts from the server script:
   every `er_art` (the ash-catalogue session's 104 skills) and every `W.SKILL_ARTS` pick. The client
   picks one by name. Any weapon can then play any skill its moveset group allows, with hit
   windows and blade from that weapon's own behaviour rows and span. Measured: 32 of the 95 arts have
   a clip with a hit, giving 6,257 steps. `extracted.rs` grows from 3.2 MB to 19.7 MB, and the
   extract takes 84 s. An art with no such clip plays its skill's fallback clip.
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

The picks for the first 13 skills, which had borrowed clips. Skills 14 and up each play their own
`er_art` ([the catalogue](2026-12-10-ash-of-war-catalogue.md)). Names come from WitchyBND's
Paramdex, through that session's `er-ashes.json`. Of the 32 arts extracted, every press hits
within 2.0 s (`K.SKILL_HIT_WINDOW_MS` is 3 s). 31 of them reach all 26 weapon rows in both grips;
Endure (700) reaches only 12 weapon-and-grip pairs.

| art | TAE | Elden Ring | Played by |
|---|---|---|---|
| 100 | a100 | Lion's Claw | 1 Leaping Strike, 8 Thunder Leap |
| 101 | a101 | Impaling Thrust | 5 Lunge, 7 Frost Lunge |
| 103 | a103 | Spinning Slash | 2 Whirlwind |
| 110 | a110 | Wild Strikes | (spare) |
| 111 | a111 | Spinning Strikes | 11 Venom Sweep |
| 113 | a113 | Prelate's Charge | 13 Charging Rush |
| 114 | a114 | Unsheathe | (spare) |
| 214 | a163 | Flaming Strike | 6 Flame Slash |
| 224 | a172 | Blood Blade | 9 Bloodletting |
| 506 | a215 | Ground Slam | 12 Earthshaker |

- Thunder Leap stays on Lion's Claw. Lightning Slash (217) is a slash, and the skill is a leap.
- The pose skills (3 Bulwark, 4 War Cry, 10 Sacred Blade) keep the `GuardCounter` brace. War Cry
  (651) and Sacred Blade (201) do have clips with hits, but a pose skill sends no `SKILL_HIT`.
- Ground Slam has one-handed clips only, so the two-handed grip borrows them.

## Not now (gaps found)

- Clips for the pose skills. Playing War Cry's clip needs the pose skill to keep its buff and send
  no hit.
- Arts with no clips: Square Off (115), Charge Forth (105), Stamp (106), Piercing Fang, Giant
  Hunt, Ice Spear, Storm Assault, Bloody Slash and about 25 more.
  - None of Elden Ring's 14 player packs in `er-files/chr` has a TAE or clips for them. The game
    has no `c0000_a7x` or `a8x` pack.
  - The next lead (ash-catalogue session) is the player HKS (`action/script/c0000.hks`) and
    `chr/c0000.behbnd.dcx`, neither of them unpacked yet.
  - Once their clips are found, the pack goes in `SKILL_PACK`. The arts are picked up from the
    catalogue by themselves.
- Arts ≥ 1000: 1034 is `a334` and 1041 is `a341`. Both deal their damage through bullets and have
  no melee hits. 1171's `a271` does not exist.
- Follow-ups and holds: the kit has `Skill<art>Follow` and the `…Release` tails, but the skill key
  plays only the full press (no tap/hold choice). The server takes one `SKILL_HIT` per start, so a
  multi-hit art lands once, at the catalogue's motion value.

## Owner run order

All of this is game-derived and stays on the owner's machine.

1. In the donor's `tools` folder, with `ER_GAME_DIR` and `ER_FILES` set, run `python extract.py`,
   then `python <client>/scripts/er-skill-arts.py extract`.
2. Run `python <client>/scripts/er-skill-arts.py bake`. Copy the donor's `assets/player_anims.bin`
   to `benilla-config/combat/player_anims.bin`.
3. Build `import_kit`, then run `scripts/import-kits.ps1`.
4. Rebuild and restart the client. The clip file and the kits are read at start-up.
