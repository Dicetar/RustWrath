# Caster and archer polish, second pass

Status: source complete, live on the owner's server and client; not seen in game
Owner: Claude Code / Opus 5.5
Branch: feat/caster-archer-polish
Issue: none
Next: the owner plays it (list below); then tune the ESTIMATE numbers

Owner, 2026-12-12: "Staff now shoots glintstone instead of selected spell, in effect and sound.
Damage lags and range is too low, increase range of all spells casted from catalyst to x3", then
"these archetypes is still rough. Polish them more and bring new features".

## The three spell faults

- **Glintstone in every spell's place**: the cast motion's own clip cues (effects and sounds) fired
  for spells too. They are the wand's alone now (`Cast::er_cue`).
- **Late damage**: the server was told of a hit when the missile arrived, and then flew its own.
  A bolt with a unit is now named at the release with its flight time (`HIT <token> <guid> <ms>`).
- **Range**: aura 857610 (+200 % range) is worn around a cast, as the core range-checks even
  triggered spells; the client's reach and the lock are three times as far.
- Critters were missed by every landing cast ("bolt found nobody"): the search leaves them out, so
  it looks through creatures too.

Left: a bolt with no unit that strikes someone still waits for the core's own second flight. That
needs server patch S03-02 (a C++ build and a restart).

## New

| What | Where | Numbers |
|---|---|---|
| Mighty Shot: skill key, bow slower than 2.4 s, crossbow, gun | `bow_art.rs`, `ranged.rs`, `RUSTWRATH_SOULS.ARTS` | x1.6 damage, x4 stance, arrow x1.35 as fast, falls x0.35 |
| Barrage: skill key, bow of 2.4 s or less | the same | 5 arrows, x0.6 damage each, half stamina each |
| Terra Magica: skill key, catalyst with no weapon skill | `bow_art.rs`, `C.lay_sigil` | +25 % spell damage within 5 yd, 20 s |
| Perfect release, within 0.25 s of whole | `bow_art::perfect`, `Cast::perfect` | shot x1.15, spell x1.25 |
| A caster's reticle: charge, perfect moment, unit, hits | `ranged::crosshair` (late pass, from this frame's camera `Transform`: in `Update` the camera's `GlobalTransform` is a frame old and the reticle jumped while running), `Cast::charge` | `[live]` `crosshair` |
| Out of a roll: draw from the roll's cancel frame, draws and cast starts faster | `bow_art` | x1.5 |
| Cast start | `[live]` `cast_start_speed` | 1.35 (was 1) |
| A press during a cast is kept for the next one | `input.rs`, `catalyst::holds` | 1 s |
| Flurry: skill key, thrown weapon | `bow_art.rs`, `ARTS.flurry` | 3 throws, x0.9 damage each, half stamina each |
| A shot from the hip: lock, then the reticle's enemy, then the selected one (the selected one came second, and the last enemy struck is selected by itself) | `ranged::hip_target` | |
| The aiming reticle's red is sighted on the camera's own line, as the shot is sent; it was a line beside it | `ranged::sight_from` | |
| A bar under the aiming reticle: where the shot falls to at that range | `ranged::falls_to` | |
| Reticle from the hip: the dot is red with an enemy to home on; the ticks keep showing the draw | `ranged::crosshair` | |
| A press during a gun's, crossbow's or thrown weapon's recovery is kept, as a bow's is | `ranged_stance` | 1 s |
| Empty spell slots take the attack spells the caster knows; one taken out stays out | `C.fill_empty`, `rw_spell_slots_out` | |
| The cycle key (`T`) held goes back to the first spell | `catalyst.rs` | 0.45 s |

Arts and the sigil cost mana as a weapon skill does, with no cooldown. Fixed on the way: with a bow
drawn the skill key played the melee weapon's skill.

## Checks

- `souls_shot_test.lua`, `weapon_skills_play_test.lua`: pass. `souls_catalysts_test.py`: 59 pass.
- The client compiled and hot-patched the running game. Rust tests run in CI only.

## To check in game

1. A spell from a staff shows and sounds as itself, hits as it arrives, and reaches far.
2. Hold the heavy: the ticks close, turn green at the perfect moment, then gold, then orange.
3. Tap the heavy again during a cast: the next one follows by itself.
4. Skill key with a slow bow, a fast bow, and a staff with no skill of its own. A roll ends a Barrage.
5. Roll, then shoot or cast at once.
6. Two enemies side by side, with a bow or a thrown weapon and no lock: the shot takes the one the
   reticle is on, not the last one hit.
7. Skill key with a thrown weapon: three quick throws. The stock clips play up to 5 times as fast.
8. Aim a thrown weapon (right button) at something 40 yd away: the bar under the reticle is where
   it lands.
9. The sigil's look: gameobject 182590 may be the wrong size for 5 yd (`K.SIGIL_OBJECT`).
